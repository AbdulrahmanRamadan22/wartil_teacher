import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:waratel_app/core/cache/shared_preferences.dart';
import 'package:waratel_app/core/call/call_service.dart';
import 'package:waratel_app/core/networking/api_constants.dart';
import 'package:waratel_app/core/notifications/device_api_service.dart';
import 'package:waratel_app/core/notifications/local_notification_service.dart';
import 'package:waratel_app/core/notifications/notification_navigation_helper.dart';
import 'package:waratel_app/features/notifications/data/models/notifications_model.dart';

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

  test('NotificationsResponse parses v1 list + pagination + read_at/body format',
      () {
    final json = <String, dynamic>{
      'status': true,
      'message': 'تم جلب الإشعارات',
      'data': {
        'unread_count': 2,
        'notifications': [
          {
            'id': 401,
            'type': 'booking_confirmed',
            'title': 'حجز جديد',
            'body': 'تم تأكيد جلسة مع الطالب أحمد',
            'image_url': 'https://wartil.com/img.png',
            'action_url': 'wartil://bookings/401',
            'data': {'booking_id': 88},
            'read_at': null,
            'created_at': 'منذ دقيقتين',
          },
          {
            'id': '402',
            'type': 'withdrawal_approved',
            'title': 'تمت الموافقة على السحب',
            'message': 'تم تحويل المبلغ لحسابك',
            'is_read': true,
            'created_at': '2026-12-21T14:30:00Z',
          },
        ],
        'pagination': {
          'current_page': 1,
          'last_page': 3,
          'total': 45,
        },
      },
    };

    final parsed = NotificationsResponse.fromJson(json);

    expect(parsed.status, isTrue);
    expect(parsed.data.unreadCount, 2);
    expect(parsed.data.notifications.currentPage, 1);
    expect(parsed.data.notifications.lastPage, 3);
    expect(parsed.data.notifications.total, 45);
    expect(parsed.data.notifications.data.length, 2);

    final first = parsed.data.notifications.data[0];
    expect(first.id, '401');
    expect(first.type, 'booking_confirmed');
    expect(first.message, 'تم تأكيد جلسة مع الطالب أحمد');
    expect(first.imageUrl, 'https://wartil.com/img.png');
    expect(first.actionUrl, 'wartil://bookings/401');
    expect(first.isRead, isFalse);

    final second = parsed.data.notifications.data[1];
    expect(second.id, '402');
    expect(second.isRead, isTrue);
    expect(second.date, isNotEmpty);
    expect(second.time, isNotEmpty);
  });

  test('NotificationsResponse stays compatible with legacy paginator shape',
      () {
    final json = <String, dynamic>{
      'status': true,
      'message': 'ok',
      'data': {
        'unread_count': 1,
        'notifications': {
          'current_page': 1,
          'last_page': 1,
          'total': 1,
          'data': [
            {
              'id': 'uuid-1',
              'title': 'تنبيه',
              'message': 'رسالة قديمة',
              'type': 'reminder',
              'is_read': false,
              'created_at': 'منذ ساعة',
              'date': '2026-12-21',
              'time': '10:00',
            }
          ],
        },
      },
    };

    final parsed = NotificationsResponse.fromJson(json);
    expect(parsed.data.unreadCount, 1);
    expect(parsed.data.notifications.data.single.id, 'uuid-1');
    expect(parsed.data.notifications.data.single.message, 'رسالة قديمة');
    expect(parsed.data.notifications.data.single.isRead, isFalse);
  });

  test(
      'DeviceApiService posts expected v1/devices/register & unregister payloads',
      () async {
    final requests = <RequestOptions>[];
    final dio = Dio(BaseOptions(baseUrl: ApiConstants.baseUrl));
    dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
      requests.add(options);
      return _jsonResponse({'status': true}, 200);
    });

    final service = DeviceApiService(dio);
    final registered = await service.registerDevice(
      token: 'fcm-tok-123',
      deviceId: 'dev-uuid-1',
      deviceName: 'Pixel 8',
      locale: 'ar',
    );
    final unregistered = await service.unregisterDevice(token: 'fcm-tok-123');

    expect(registered, isTrue);
    expect(unregistered, isTrue);
    expect(requests.length, 2);

    expect(requests[0].path, ApiConstants.devicesRegister);
    expect(requests[0].data['token'], 'fcm-tok-123');
    expect(requests[0].data['app_type'], 'teacher');
    expect(requests[0].data['device_id'], 'dev-uuid-1');
    expect(requests[0].data['device_name'], 'Pixel 8');
    expect(requests[0].data['locale'], 'ar');
    expect(requests[0].data['platform'], anyOf('android', 'ios'));

    expect(requests[1].path, ApiConstants.devicesUnregister);
    expect(requests[1].data, {'token': 'fcm-tok-123'});
  });

  test('LocalNotificationService maps notification types to the 5 channels',
      () {
    expect(
      LocalNotificationService.channelForType('booking_confirmed'),
      LocalNotificationService.channelBookings,
    );
    expect(
      LocalNotificationService.channelForType('maqraa_started'),
      LocalNotificationService.channelMaqraa,
    );
    expect(
      LocalNotificationService.channelForType('withdrawal_approved'),
      LocalNotificationService.channelFinance,
    );
    expect(
      LocalNotificationService.channelForType('incoming_call'),
      LocalNotificationService.channelCalls,
    );
    expect(
      LocalNotificationService.channelForType('missed_call'),
      LocalNotificationService.channelCalls,
    );
    expect(
      LocalNotificationService.channelForType('new_ad'),
      LocalNotificationService.channelGeneral,
    );
    expect(
      LocalNotificationService.channelForType('new_rating'),
      LocalNotificationService.channelGeneral,
    );
    expect(
      LocalNotificationService.channelForType('new_report'),
      LocalNotificationService.channelGeneral,
    );
    expect(
      LocalNotificationService.channelForType('admin_broadcast'),
      LocalNotificationService.channelGeneral,
    );
  });

  test('CallService tracks recently ended calls in SharedPreferences', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await CallService.isCallEndedInPrefs('991'), isFalse);

    await CallService.markCallEndedInPrefs('991');
    expect(await CallService.isCallEndedInPrefs('991'), isTrue);
    expect(await CallService.isCallEndedInPrefs('992'), isFalse);
  });

  test(
      'SharedPreferencesService preserves persistent device_id across logout/clear',
      () async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferencesService.init();

    final deviceId1 = await SharedPreferencesService.getOrCreateDeviceId();
    await SharedPreferencesService.saveToken('auth-token');
    await SharedPreferencesService.saveLastFcmToken('fcm-1');
    await SharedPreferencesService.setLoggedIn(true);

    await SharedPreferencesService.clearSessionPreservingDevice();

    final deviceId2 = await SharedPreferencesService.getOrCreateDeviceId();
    expect(deviceId2, deviceId1);
    expect(SharedPreferencesService.getToken(), isNull);
    expect(SharedPreferencesService.getLastFcmToken(), isNull);
    expect(SharedPreferencesService.isLoggedIn(), isFalse);
  });

  test('NotificationNavigationHelper decodes serialized local payloads', () {
    final decoded = NotificationNavigationHelper.decodePayloadString(
      '{"type":"withdrawal_approved","notification_id":"55"}',
    );
    expect(decoded['type'], 'withdrawal_approved');
    expect(decoded['notification_id'], '55');
  });
}
