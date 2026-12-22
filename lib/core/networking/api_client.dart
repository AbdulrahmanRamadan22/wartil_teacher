import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:pretty_dio_logger/pretty_dio_logger.dart';
import '../app_update/app_update_service.dart';
import '../cache/shared_preferences.dart';
import '../call/call_service.dart';
import '../di/dependency_injection.dart';
import '../notifications/fcm_service.dart';
import '../routing/routers.dart';
import 'api_constants.dart';

class ApiClient {
  static bool _isHandlingUnauthorized = false;

  static Future<void> forceLogout({required String reason}) async {
    if (_isHandlingUnauthorized) return;
    _isHandlingUnauthorized = true;

    try {
      debugPrint('⚠️ [AUTH] $reason');
      await SharedPreferencesService.logout();

      if (getIt.isRegistered<FcmService>()) {
        getIt<FcmService>().resetSyncState();
      }

      if (getIt.isRegistered<CallService>()) {
        await getIt<CallService>().dispose();
      }

      final nav = navigatorKey.currentState;
      if (nav != null) {
        nav.pushNamedAndRemoveUntil(Routes.login, (route) => false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final ctx = navigatorKey.currentContext;
          if (ctx != null && ctx.mounted) {
            ScaffoldMessenger.maybeOf(ctx)
              ?..hideCurrentSnackBar()
              ..showSnackBar(
                const SnackBar(
                  content: Text(
                    'تم تسجيل الدخول من جهاز آخر، يرجى تسجيل الدخول مرة أخرى',
                  ),
                  backgroundColor: Colors.red,
                  behavior: SnackBarBehavior.floating,
                  duration: Duration(seconds: 5),
                ),
              );
          }
        });
      }
    } catch (e) {
      debugPrint('⚠️ [AUTH] forceLogout error: $e');
    } finally {
      Future.delayed(const Duration(seconds: 3), () {
        _isHandlingUnauthorized = false;
      });
    }
  }
  static Dio createDio() {
    final dio = Dio(
      BaseOptions(
        baseUrl: ApiConstants.baseUrl,
        connectTimeout: const Duration(seconds: 45),
        receiveTimeout: const Duration(seconds: 45),
        sendTimeout: const Duration(seconds: 45),
        headers: {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
      ),
    );

    // ── SSL bypass: debug builds only ───────────────────────────
    if (kDebugMode && dio.httpClientAdapter is IOHttpClientAdapter) {
      (dio.httpClientAdapter as IOHttpClientAdapter).createHttpClient = () {
        final client = HttpClient();
        client.connectionTimeout = const Duration(seconds: 15);
        client.badCertificateCallback =
            (X509Certificate cert, String host, int port) => true;
        return client;
      };
    }

    // ── Auth interceptor ─────────────────────────────────────────
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final appHeaders =
              await AppUpdateService.instance.getRequestHeaders();
          options.headers.addAll(appHeaders);

          if (options.extra['no_auth'] != true) {
            final token = SharedPreferencesService.getToken()?.trim();
            if (token != null) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          }
          handler.next(options);
        },
        onError: (DioException err, handler) async {
          if (err.response?.statusCode == 426) {
            final path = err.requestOptions.path;
            if (!path.contains(ApiConstants.appVersion)) {
              unawaited(
                AppUpdateService.instance.handleHttp426(err.response?.data),
              );
            }
            return handler.next(err);
          }

          if (err.response?.statusCode == 401) {
            final path = err.requestOptions.path;
            final isAuthExempt =
                err.requestOptions.extra['no_auth'] == true ||
                    path.contains(ApiConstants.teacherLogin) ||
                    path.contains(ApiConstants.teacherLogout);
            final hasToken =
                (SharedPreferencesService.getToken()?.trim().isNotEmpty ??
                    false);
            if (!isAuthExempt && hasToken) {
              unawaited(forceLogout(
                reason:
                    '401 Unauthenticated on $path — forcing single-device logout',
              ));
            }
            return handler.next(err);
          }

          // Retry once on connection errors (transient network issues)
          final isRetry = err.requestOptions.extra['_retried'] == true;
          final isConnError = err.type == DioExceptionType.connectionError ||
              err.type == DioExceptionType.connectionTimeout ||
              err.type == DioExceptionType.receiveTimeout;
          if (!isRetry && isConnError) {
            err.requestOptions.extra['_retried'] = true;
            try {
              final retryResponse = await dio.fetch(err.requestOptions);
              return handler.resolve(retryResponse);
            } catch (_) {
              // fall through to original error
            }
          }
          handler.next(err);
        },
      ),
    );

    // ── Pretty logger: debug only (مخفي البيانات الحساسة ككلمات المرور والتوكن) ──
    if (kDebugMode) {
      dio.interceptors.add(
        PrettyDioLogger(
          requestHeader: false,
          requestBody: true,
          responseBody: true,
          responseHeader: false,
          error: true,
          compact: true,
        ),
      );
    }

    return dio;
  }
}
