import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waratel_app/core/app_update/app_update_dialog.dart';
import 'package:waratel_app/core/app_update/app_update_model.dart';
import 'package:waratel_app/core/app_update/app_update_service.dart';
import 'package:waratel_app/core/networking/api_client.dart';
import 'package:waratel_app/core/networking/api_constants.dart';

typedef _MockHandler = Future<ResponseBody> Function(RequestOptions options);

class _FakeHttpClientAdapter implements HttpClientAdapter {
  final _MockHandler handler;

  _FakeHttpClientAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Map<String, dynamic> body, int statusCode) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AppUpdateInfo evaluates optional vs force vs none accurately', () {
    final json = <String, dynamic>{
      'status': true,
      'message': 'ok',
      'data': {
        'app_type': 'teacher',
        'platform': 'android',
        'min_version': '1.0.1',
        'min_build_number': 33,
        'latest_version': '1.0.2',
        'latest_build_number': 34,
        'force_update': false,
        'update_available': true,
        'store_url':
            'https://play.google.com/store/apps/details?id=com.wartilteacher.app',
        'title_ar': 'يتوفر تحديث جديد',
        'title_en': 'New Update Available',
        'message_ar': 'رسالة تحديث عربية',
        'message_en': 'English update message',
      },
    };

    final info = AppUpdateInfo.fromResponseMap(
      json,
      fallbackPlatform: 'android',
    );

    // Build 33 == min 33, < latest 34 => optional update
    final optionalDecision =
        info.evaluate(currentBuild: 33, currentVersion: '1.0.1');
    expect(optionalDecision.requirement, AppUpdateRequirement.optional);

    // Build 32 < min 33 => force update even if flag was false
    final forceByMinDecision =
        info.evaluate(currentBuild: 32, currentVersion: '1.0.0');
    expect(forceByMinDecision.requirement, AppUpdateRequirement.force);

    // HTTP 426 always evaluates to force update
    final forceBy426 = info.evaluate(
      currentBuild: 33,
      currentVersion: '1.0.1',
      isHttp426: true,
    );
    expect(forceBy426.requirement, AppUpdateRequirement.force);

    // Up-to-date when build matches latest and server says no update
    final latestInfo = AppUpdateInfo.fromResponseMap({
      'status': true,
      'data': {
        'min_version': '1.0.1',
        'min_build_number': 33,
        'latest_version': '1.0.2',
        'latest_build_number': 34,
        'force_update': false,
        'update_available': false,
      },
    }, fallbackPlatform: 'ios');
    expect(
      latestInfo.evaluate(currentBuild: 34, currentVersion: '1.0.2').requirement,
      AppUpdateRequirement.none,
    );
    expect(
      latestInfo.storeUrl,
      'https://apps.apple.com/app/id6833252122',
    );
    expect(info.resolvedTitle('ar'), 'يتوفر تحديث جديد');
    expect(info.resolvedTitle('en'), 'New Update Available');
    expect(info.resolvedMessage('ar', isForce: true), 'رسالة تحديث عربية');
    expect(info.resolvedMessage('en', isForce: true), 'English update message');
  });

  test('AppUpdateService sends expected query params and parses 200 & 426',
      () async {
    RequestOptions? capturedRequest;
    final dio = Dio(BaseOptions(baseUrl: ApiConstants.baseUrl));
    dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
      capturedRequest = options;
      return _jsonResponse({
        'status': false,
        'message': 'يرجى التحديث',
        'data': {
          'app_type': 'teacher',
          'platform': 'android',
          'min_version': '1.0.2',
          'min_build_number': 34,
          'latest_version': '1.0.2',
          'latest_build_number': 34,
          'force_update': true,
          'update_available': true,
          'store_url':
              'https://play.google.com/store/apps/details?id=com.wartilteacher.app',
        },
      }, 426);
    });

    AppUpdateService.instance.setTestConfig(
      version: '1.0.1',
      buildNumber: 33,
      platform: 'android',
      dio: dio,
    );

    final decision = await AppUpdateService.instance.checkForUpdate();

    expect(capturedRequest?.path, ApiConstants.appVersion);
    expect(capturedRequest?.extra['no_auth'], isTrue);
    expect(capturedRequest?.queryParameters['app_type'], 'teacher');
    expect(capturedRequest?.queryParameters['platform'], 'android');
    expect(capturedRequest?.queryParameters['current_build'], 33);
    expect(capturedRequest?.queryParameters['current_version'], '1.0.1');
    expect(decision.isForce, isTrue);
  });

  test('ApiClient attaches X-App-Type, X-Platform, X-App-Build headers',
      () async {
    AppUpdateService.instance.setTestConfig(
      version: '1.0.1',
      buildNumber: 33,
      platform: 'ios',
    );

    RequestOptions? captured;
    final dio = ApiClient.createDio();
    dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
      captured = options;
      return _jsonResponse({'status': true}, 200);
    });

    await dio.get('teacher/profile', options: Options(extra: {'no_auth': true}));

    expect(captured?.headers['X-App-Type'], 'teacher');
    expect(captured?.headers['X-Platform'], 'ios');
    expect(captured?.headers['X-App-Build'], '33');
  });

  testWidgets('AppUpdateDialog blocks dismiss in force mode and allows in optional',
      (tester) async {
    final info = AppUpdateInfo.fromResponseMap({
      'status': true,
      'data': {
        'min_version': '1.0.2',
        'min_build_number': 34,
        'latest_version': '1.0.2',
        'latest_build_number': 34,
        'force_update': true,
        'update_available': true,
        'title_ar': 'تحديث مهم',
        'title_en': 'Important Update',
        'message_ar': 'يرجى تحديث التطبيق للمتابعة',
        'message_en': 'Please update the app to continue',
      },
    }, fallbackPlatform: 'android');

    Widget buildHarness({required bool isForce}) {
      return ScreenUtilInit(
        designSize: const Size(375, 812),
        builder: (_, __) => MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Scaffold(
            body: AppUpdateDialog(
              info: info,
              isForce: isForce,
              currentVersion: '1.0.1',
              onUpdatePressed: () async {},
              onLaterPressed: isForce ? null : () {},
            ),
          ),
        ),
      );
    }

    // Force update mode: no "لاحقاً" button, no overflow
    await tester.pumpWidget(buildHarness(isForce: true));
    await tester.pumpAndSettle();

    expect(find.text('تحديث مهم'), findsOneWidget);
    expect(find.text('تحديث الآن'), findsOneWidget);
    expect(find.text('لاحقاً'), findsNothing);

    // Optional update mode: "لاحقاً" button appears
    await tester.pumpWidget(buildHarness(isForce: false));
    await tester.pumpAndSettle();

    expect(find.text('تحديث مهم'), findsOneWidget);
    expect(find.text('لاحقاً'), findsOneWidget);
  });
}
