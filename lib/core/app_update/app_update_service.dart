import 'dart:async';
import 'dart:io' show Platform;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:waratel_app/core/app_update/app_update_dialog.dart';
import 'package:waratel_app/core/app_update/app_update_model.dart';
import 'package:waratel_app/core/call/call_service.dart';
import 'package:waratel_app/core/di/dependency_injection.dart';
import 'package:waratel_app/core/networking/api_constants.dart';

/// خدمة التحقق من تحديثات التطبيق (الإجباري والاختياري) على Google Play وApp Store.
/// تدعم:
/// - فحص `GET v1/app-version` عند بدء التطبيق والعودة من الخلفية
/// - إرسال هيدرز `X-App-Type`, `X-Platform`, `X-App-Build` مع كل طلب API
/// - اعتراض استجابة `HTTP 426 Upgrade Required` وعرض نافذة التحديث الإجباري فوراً
class AppUpdateService {
  AppUpdateService._();

  static final AppUpdateService instance = AppUpdateService._();

  String _version = '';
  int _buildNumber = 0;
  bool _packageInfoLoaded = false;

  String? _platformOverride;
  Dio? _dioOverride;

  bool _isChecking = false;
  bool _isDialogOpen = false;
  bool _dialogIsForce = false;
  bool _optionalDismissedInSession = false;
  DateTime? _lastSuccessfulCheckAt;
  AppUpdateDecision? _pendingOptionalDecision;

  String get currentVersion => _version;
  int get currentBuildNumber => _buildNumber;
  String get currentPlatform =>
      _platformOverride ?? (Platform.isIOS ? 'ios' : 'android');
  bool get isForceDialogOpen => _isDialogOpen && _dialogIsForce;

  /// تهيئة بيانات الإصدار من المنصة وتخزينها في الذاكرة لتجنب أي تأخير مع الطلبات.
  Future<void> initPackageInfo() async {
    if (_packageInfoLoaded) return;
    try {
      final info = await PackageInfo.fromPlatform();
      _version = info.version.trim();
      _buildNumber = int.tryParse(info.buildNumber.trim()) ?? 0;
      _packageInfoLoaded = true;
    } catch (e) {
      debugPrint('⚠️ [APP_UPDATE] PackageInfo.fromPlatform failed: $e');
    }
  }

  /// للاستخدام في الاختبارات الوحدوية فقط.
  @visibleForTesting
  void setTestConfig({
    required String version,
    required int buildNumber,
    String? platform,
    Dio? dio,
  }) {
    _version = version;
    _buildNumber = buildNumber;
    _packageInfoLoaded = true;
    _platformOverride = platform;
    _dioOverride = dio;
    _isChecking = false;
    _isDialogOpen = false;
    _dialogIsForce = false;
    _optionalDismissedInSession = false;
    _lastSuccessfulCheckAt = null;
    _pendingOptionalDecision = null;
  }

  /// الهيدرز المرسلة مع كل Request في `ApiClient`.
  Future<Map<String, String>> getRequestHeaders() async {
    if (!_packageInfoLoaded) {
      await initPackageInfo();
    }
    return <String, String>{
      'X-App-Type': 'teacher',
      'X-Platform': currentPlatform,
      if (_buildNumber > 0) 'X-App-Build': _buildNumber.toString(),
    };
  }

  Dio _resolveDio() {
    if (_dioOverride != null) return _dioOverride!;
    if (getIt.isRegistered<Dio>()) return getIt<Dio>();
    return Dio(BaseOptions(baseUrl: ApiConstants.baseUrl));
  }

  /// فحص حالة الإصدار عبر `GET v1/app-version`.
  Future<AppUpdateDecision> checkForUpdate({bool forceNetwork = true}) async {
    if (!_packageInfoLoaded) {
      await initPackageInfo();
    }

    if (!forceNetwork &&
        _lastSuccessfulCheckAt != null &&
        DateTime.now().difference(_lastSuccessfulCheckAt!) <
            const Duration(seconds: 45)) {
      return const AppUpdateDecision.none();
    }

    if (_isChecking) {
      return const AppUpdateDecision.none();
    }
    _isChecking = true;

    try {
      final dio = _resolveDio();
      final response = await dio
          .get(
            ApiConstants.appVersion,
            queryParameters: <String, dynamic>{
              'app_type': 'teacher',
              'platform': currentPlatform,
              if (_buildNumber > 0) 'current_build': _buildNumber,
              if (_version.isNotEmpty) 'current_version': _version,
            },
            options: Options(
              extra: const {'no_auth': true},
              sendTimeout: const Duration(seconds: 4),
              receiveTimeout: const Duration(seconds: 4),
              validateStatus: (status) =>
                  status != null &&
                  ((status >= 200 && status < 300) || status == 426),
            ),
          )
          .timeout(const Duration(seconds: 4));

      final dynamic raw = response.data;
      if (raw is! Map) {
        return const AppUpdateDecision.none();
      }

      final Map<String, dynamic> map = Map<String, dynamic>.from(raw);
      final info = AppUpdateInfo.fromResponseMap(
        map,
        fallbackPlatform: currentPlatform,
      );

      _lastSuccessfulCheckAt = DateTime.now();

      final decision = info.evaluate(
        currentBuild: _buildNumber,
        currentVersion: _version,
        isHttp426: response.statusCode == 426,
      );
      return decision;
    } catch (e) {
      // في حالة انقطاع الشبكة لا نحجب المستخدم عن العمل
      debugPrint('⚠️ [APP_UPDATE] checkForUpdate error: $e');
      return const AppUpdateDecision.none();
    } finally {
      _isChecking = false;
    }
  }

  /// فحص التحديث وعرض النافذة المناسبة من الشاشة الحالية (Home / Resume).
  Future<void> checkAndPromptIfNeeded({
    bool allowOptional = true,
    bool forceNetwork = false,
  }) async {
    if (isForceDialogOpen) return;
    if (CallService.activeCallId != null) return;

    final decision = await checkForUpdate(forceNetwork: forceNetwork);
    if (!decision.hasUpdate || decision.info == null) return;

    if (decision.isForce) {
      await showUpdateDialog(decision);
      return;
    }

    if (allowOptional && decision.isOptional && !_optionalDismissedInSession) {
      await showUpdateDialog(decision);
    }
  }

  /// تخزين التحديث الاختياري ليُعرض فور الانتقال من شاشة البداية.
  void queueOptionalPrompt(AppUpdateDecision decision) {
    if (decision.isOptional && !_optionalDismissedInSession) {
      _pendingOptionalDecision = decision;
    }
  }

  /// عرض التحديث الاختياري المؤجل إن وُجد.
  Future<void> showPendingOptionalIfReady() async {
    final pending = _pendingOptionalDecision;
    if (pending == null || _optionalDismissedInSession || _isDialogOpen) {
      return;
    }
    _pendingOptionalDecision = null;
    await showUpdateDialog(pending);
  }

  /// معالجة استجابة `HTTP 426 Upgrade Required` القادمة من أي API Request.
  Future<void> handleHttp426(dynamic responseData) async {
    if (isForceDialogOpen) return;

    AppUpdateInfo? info;
    if (responseData is Map) {
      info = AppUpdateInfo.fromResponseMap(
        Map<String, dynamic>.from(responseData),
        fallbackPlatform: currentPlatform,
      );
    }

    info ??= AppUpdateInfo(
      appType: 'teacher',
      platform: currentPlatform,
      minVersion: '',
      minBuildNumber: _buildNumber + 1,
      latestVersion: '',
      latestBuildNumber: _buildNumber + 1,
      forceUpdateFlag: true,
      updateAvailableFlag: true,
      storeUrl: AppUpdateInfo.defaultStoreUrlForPlatform(currentPlatform),
      titleAr: 'يتوفر تحديث جديد',
      titleEn: 'New Update Available',
      messageAr:
          'هذا الإصدار قديم ولم يعد مدعوماً. يرجى تحديث التطبيق من المتجر للمتابعة.',
      messageEn:
          'This version is no longer supported. Please update the app from the store to continue.',
      serverMessage: '',
    );

    final decision = AppUpdateDecision(
      requirement: AppUpdateRequirement.force,
      info: info,
    );

    await showUpdateDialog(decision);
  }

  /// عرض نافذة التحديث (الإجباري أو الاختياري).
  Future<void> showUpdateDialog(
    AppUpdateDecision decision, {
    BuildContext? contextOverride,
    VoidCallback? onForceCleared,
  }) async {
    final info = decision.info;
    if (!decision.hasUpdate || info == null) return;

    if (decision.isForce) {
      if (isForceDialogOpen) return;
      // إذا كانت نافذة التحديث الاختياري مفتوحة نستبدلها بالإجباري فوراً
      if (_isDialogOpen && !_dialogIsForce) {
        final ctx = contextOverride ?? navigatorKey.currentContext;
        if (ctx != null && ctx.mounted) {
          Navigator.of(ctx, rootNavigator: true).maybePop();
        }
        _isDialogOpen = false;
      }
    } else {
      if (_isDialogOpen || _optionalDismissedInSession) return;
    }

    BuildContext? targetCtx = contextOverride ?? navigatorKey.currentContext;
    if (targetCtx == null || !targetCtx.mounted) {
      for (int i = 0; i < 20; i++) {
        await Future.delayed(const Duration(milliseconds: 100));
        targetCtx = contextOverride ?? navigatorKey.currentContext;
        if (targetCtx != null && targetCtx.mounted) break;
      }
    }
    if (targetCtx == null || !targetCtx.mounted) return;

    _isDialogOpen = true;
    _dialogIsForce = decision.isForce;

    try {
      await showDialog<void>(
        context: targetCtx,
        barrierDismissible: !decision.isForce,
        useRootNavigator: true,
        builder: (_) => AppUpdateDialog(
          info: info,
          isForce: decision.isForce,
          currentVersion: _version,
          onUpdatePressed: () => openStoreUrl(info.storeUrl),
          onRecheckOnResume: decision.isForce
              ? () async {
                  final recheck = await checkForUpdate(forceNetwork: true);
                  return recheck.isForce;
                }
              : null,
          onLaterPressed: () {
            _optionalDismissedInSession = true;
          },
          onDismissedAfterRecheck: onForceCleared,
        ),
      );
    } finally {
      _isDialogOpen = false;
      _dialogIsForce = false;
    }
  }

  /// فتح صفحة التطبيق الرسمية على Google Play أو App Store.
  Future<void> openStoreUrl(String rawUrl) async {
    final String candidate = rawUrl.trim().isNotEmpty
        ? rawUrl.trim()
        : AppUpdateInfo.defaultStoreUrlForPlatform(currentPlatform);
    final Uri? uri = Uri.tryParse(candidate);
    if (uri != null) {
      try {
        final launched = await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
        if (launched) return;
      } catch (e) {
        debugPrint('⚠️ [APP_UPDATE] launchUrl primary failed: $e');
      }
    }

    if (currentPlatform == 'android') {
      final marketUri = Uri.parse('market://details?id=com.wartilteacher.app');
      try {
        await launchUrl(marketUri, mode: LaunchMode.externalApplication);
      } catch (e) {
        debugPrint('⚠️ [APP_UPDATE] market fallback failed: $e');
      }
    }
  }
}
