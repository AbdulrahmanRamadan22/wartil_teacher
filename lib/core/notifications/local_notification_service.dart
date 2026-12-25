import 'dart:io' show Platform;
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class _NotificationChannelSpec {
  final String id;
  final String name;
  final String description;
  final Importance importance;
  final Priority priority;
  final AudioAttributesUsage audioUsage;

  const _NotificationChannelSpec({
    required this.id,
    required this.name,
    required this.description,
    required this.importance,
    required this.priority,
    this.audioUsage = AudioAttributesUsage.notification,
  });
}

class LocalNotificationService {
  static final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  static bool _isInitialized = false;
  static void Function(String? payload)? _onNotificationTap;

  // ── القنوات الخمس الرسمية المطابقة للباك إند ───────────────
  static const String channelGeneral = 'wartil_general';
  static const String channelBookings = 'wartil_bookings';
  static const String channelMaqraa = 'wartil_maqraa';
  static const String channelFinance = 'wartil_finance';
  static const String channelCalls = 'wartil_calls';

  static const Color _brandColor = Color(0xFF1A4D2E);

  static const Map<String, _NotificationChannelSpec> _channels = {
    channelGeneral: _NotificationChannelSpec(
      id: channelGeneral,
      name: 'الإشعارات العامة',
      description: 'الإشعارات العامة وإعلانات الإدارة وحالة الحساب',
      importance: Importance.high,
      priority: Priority.high,
    ),
    channelBookings: _NotificationChannelSpec(
      id: channelBookings,
      name: 'الحجوزات والمواعيد',
      description: 'تأكيد وإلغاء الحجوزات وتذكيرات ما قبل الجلسة',
      importance: Importance.max,
      priority: Priority.max,
    ),
    channelMaqraa: _NotificationChannelSpec(
      id: channelMaqraa,
      name: 'المقرأة والحلقات',
      description: 'تذكيرات المقرأة وإشعارات بدء الحلقات الجماعية',
      importance: Importance.max,
      priority: Priority.max,
    ),
    channelFinance: _NotificationChannelSpec(
      id: channelFinance,
      name: 'المالية والمحفظة',
      description: 'تحديثات المحفظة وطلبات السحب والهدايا',
      importance: Importance.high,
      priority: Priority.high,
    ),
    channelCalls: _NotificationChannelSpec(
      id: channelCalls,
      name: 'المكالمات الواردة',
      description: 'إشعارات المكالمات الواردة للأندرويد',
      importance: Importance.max,
      priority: Priority.max,
      audioUsage: AudioAttributesUsage.notificationRingtone,
    ),
  };

  /// تحديد القناة المناسبة تلقائياً في حال لم يرسل السيرفر `channel_id`
  static String channelForType(String? type) {
    final normalized = (type ?? '').trim().toLowerCase();
    switch (normalized) {
      case 'booking_confirmed':
      case 'booking_cancelled':
      case 'booking_reminder':
        return channelBookings;
      case 'maqraa_reminder':
      case 'maqraa_started':
        return channelMaqraa;
      case 'gift_received':
      case 'wallet_recharged':
      case 'low_balance':
      case 'withdrawal_approved':
      case 'withdrawal_rejected':
        return channelFinance;
      case 'incoming_call':
      case 'call_ended':
      case 'missed_call':
        return channelCalls;
      case 'new_ad':
      case 'new_rating':
      case 'new_report':
      default:
        return channelGeneral;
    }
  }

  static void setTapHandler(void Function(String? payload) handler) {
    _onNotificationTap = handler;
  }

  static Future<void> initialize({
    void Function(String? payload)? onNotificationTap,
  }) async {
    if (onNotificationTap != null) {
      _onNotificationTap = onNotificationTap;
    }
    if (_isInitialized) return;

    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/launcher_icon');

    const DarwinInitializationSettings initializationSettingsIOS =
        DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    const InitializationSettings initializationSettings =
        InitializationSettings(
      android: initializationSettingsAndroid,
      iOS: initializationSettingsIOS,
    );

    await _notificationsPlugin.initialize(
      settings: initializationSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) {
        debugPrint(
            '🔔 [LOCAL NOTIFICATION] Notification clicked: ${response.payload}');
        _onNotificationTap?.call(response.payload);
      },
    );

    if (Platform.isAndroid) {
      final androidImpl =
          _notificationsPlugin.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      if (androidImpl != null) {
        for (final spec in _channels.values) {
          await androidImpl.createNotificationChannel(
            AndroidNotificationChannel(
              spec.id,
              spec.name,
              description: spec.description,
              importance: spec.importance,
              playSound: true,
              enableVibration: true,
              audioAttributesUsage: spec.audioUsage,
            ),
          );
        }
      }
    }

    _isInitialized = true;
  }

  /// إذا فُتح التطبيق من إشعار محلي وهو مغلق يعيد payload الخاص به
  static Future<String?> getLaunchPayload() async {
    try {
      final details =
          await _notificationsPlugin.getNotificationAppLaunchDetails();
      if (details != null && details.didNotificationLaunchApp) {
        return details.notificationResponse?.payload;
      }
    } catch (e) {
      debugPrint('⚠️ [LOCAL NOTIFICATION] getLaunchPayload error: $e');
    }
    return null;
  }

  static Future<void> requestPermissions() async {
    try {
      if (Platform.isIOS) {
        await _notificationsPlugin
            .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            );
      } else if (Platform.isAndroid) {
        await _notificationsPlugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      }
    } catch (e) {
      debugPrint('⚠️ [LOCAL NOTIFICATION] requestPermissions error: $e');
    }
  }

  static Future<Uint8List?> _downloadImageBytes(String url) async {
    try {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 4),
        ),
      );
      final response = await dio.get<List<int>>(
        url,
        options: Options(responseType: ResponseType.bytes),
      );
      final data = response.data;
      if (data != null && data.isNotEmpty) {
        return Uint8List.fromList(data);
      }
    } catch (e) {
      debugPrint('⚠️ [LOCAL NOTIFICATION] Image download failed ($url): $e');
    }
    return null;
  }

  static Future<void> showNotification({
    required int id,
    required String title,
    required String body,
    String? channelId,
    String? payload,
    String? imageUrl,
  }) async {
    final resolvedChannelId = _channels.containsKey(channelId)
        ? channelId!
        : channelGeneral;
    final spec = _channels[resolvedChannelId]!;

    StyleInformation? androidStyle;
    if (Platform.isAndroid) {
      if (imageUrl != null && imageUrl.trim().isNotEmpty) {
        final bytes = await _downloadImageBytes(imageUrl.trim());
        if (bytes != null) {
          final bitmap = ByteArrayAndroidBitmap(bytes);
          androidStyle = BigPictureStyleInformation(
            bitmap,
            largeIcon: bitmap,
            contentTitle: title,
            summaryText: body,
            hideExpandedLargeIcon: false,
          );
        }
      }
      androidStyle ??= BigTextStyleInformation(body);
    }

    final AndroidNotificationDetails androidDetails =
        AndroidNotificationDetails(
      spec.id,
      spec.name,
      channelDescription: spec.description,
      importance: spec.importance,
      priority: spec.priority,
      icon: '@mipmap/launcher_icon',
      color: _brandColor,
      styleInformation: androidStyle,
    );

    const DarwinNotificationDetails iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    final NotificationDetails platformDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );

    await _notificationsPlugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: platformDetails,
      payload: payload,
    );
  }
}
