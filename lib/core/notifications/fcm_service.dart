import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:waratel_app/core/cache/constants.dart';
import 'package:waratel_app/core/cache/shared_preferences.dart';
import 'package:waratel_app/core/call/call_service.dart';
import 'package:waratel_app/core/di/dependency_injection.dart';
import 'package:waratel_app/core/notifications/device_api_service.dart';
import 'package:waratel_app/core/notifications/local_notification_service.dart';
import 'package:waratel_app/core/notifications/notification_navigation_helper.dart';
import 'package:waratel_app/features/notifications/logic/cubit/notifications_cubit.dart';

/// Top-level background/killed FCM handler (runs in its own isolate).
/// MUST stay top-level with `@pragma('vm:entry-point')` and MUST NOT touch `getIt`.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp();
  } catch (e) {
    debugPrint('⚠️ [FCM_BG] Firebase.initializeApp error: $e');
  }

  final Map<String, dynamic> data = Map<String, dynamic>.from(message.data);
  if (data.isEmpty) return;

  final String type = (data['type'] ?? '').toString().trim().toLowerCase();
  final String action = (data['action'] ?? '').toString().trim().toLowerCase();

  if (!Platform.isAndroid) return;

  // تحقق سريع من حالة تسجيل الدخول من SharedPreferences بدون استخدام getIt
  bool isLoggedIn = false;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final token = prefs.getString(AppConstants.tokenKey);
    final flag = prefs.getBool(AppConstants.isLoggedInKey) ?? false;
    isLoggedIn = flag && token != null && token.isNotEmpty;
  } catch (_) {}

  if (!isLoggedIn) {
    debugPrint('⚠️ [FCM_BG] تجاهل إشعار في الخلفية: المعلم غير مسجل الدخول');
    return;
  }

  if (type == 'incoming_call' || type == 'incoming.call') {
    await CallService.showAndroidIncomingCallFromFcm(data, isBackground: true);
  } else if (type == 'call_ended' ||
      type == 'call.ended' ||
      type == 'call.cancelled' ||
      action == 'cancel') {
    await CallService.handleAndroidCallEndedFromFcm(data, isBackground: true);
  }
}

/// خدمة Firebase Cloud Messaging الرئيسية لتطبيق المعلم:
/// - تهيئة Firebase والمستمعات
/// - تسجيل/تحديث توكن الجهاز (`POST v1/devices/register`) مع `app_type: "teacher"`
/// - إلغاء التسجيل عند تسجيل الخروج (`POST v1/devices/unregister`)
/// - معالجة الإشعارات بالواجهة الأمامية (Rich Push + 5 قنوات) ومكالمات أندرويد
/// - توجيه المستخدم عند الضغط على الإشعار سواء كان التطبيق مغلقاً أو بالخلفية
class FcmService {
  FcmService(this._deviceApi);

  final DeviceApiService _deviceApi;

  bool _earlyInitialized = false;
  bool _listenersAttached = false;
  bool _permissionRequested = false;
  bool _isSyncing = false;
  String? _lastSyncedSignature;
  Timer? _retryTimer;
  int _retryAttempt = 0;
  static const List<Duration> _retryDelays = [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
  ];
  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<RemoteMessage>? _onMessageSub;
  StreamSubscription<RemoteMessage>? _onMessageOpenedSub;

  /// هل يوجد إشعار ضغط عليه المستخدم عند فتح التطبيق من الإغلاق التام؟
  bool get hasPendingNotificationTap =>
      NotificationNavigationHelper.hasPendingTap;

  /// تهيئة مبكرة في `main()` قبل `runApp()` حتى لا يفوت `getInitialMessage()`
  /// أو `firebaseMessagingBackgroundHandler`.
  Future<void> initializeEarly() async {
    if (_earlyInitialized) return;
    _earlyInitialized = true;

    try {
      await Firebase.initializeApp();
    } catch (e) {
      debugPrint('⚠️ [FCM] Firebase.initializeApp failed: $e');
      return;
    }

    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

    if (Platform.isIOS) {
      try {
        await FirebaseMessaging.instance
            .setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
      } catch (e) {
        debugPrint('⚠️ [FCM] iOS foreground options error: $e');
      }
    }

    _attachListeners();

    // التحقق من فتح التطبيق عبر إشعار FCM من الإغلاق التام (Terminated)
    try {
      final initialMessage =
          await FirebaseMessaging.instance.getInitialMessage();
      if (initialMessage != null) {
        debugPrint(
            '🚀 [FCM] تم فتح التطبيق من إشعار FCM (Terminated): ${initialMessage.data}');
        await _queueOrNavigateNotificationTap(initialMessage);
      }
    } catch (e) {
      debugPrint('⚠️ [FCM] getInitialMessage error: $e');
    }

    // التحقق من فتح التطبيق عبر إشعار محلي (Android/iOS) من الإغلاق التام
    try {
      final localPayload = await LocalNotificationService.getLaunchPayload();
      if (localPayload != null && localPayload.isNotEmpty) {
        debugPrint(
            '🚀 [FCM] تم فتح التطبيق من إشعار محلي (Terminated): $localPayload');
        final decoded =
            NotificationNavigationHelper.decodePayloadString(localPayload);
        if (decoded.isNotEmpty) {
          NotificationNavigationHelper.setPendingTap(decoded);
        }
      }
    } catch (e) {
      debugPrint('⚠️ [FCM] getLaunchPayload error: $e');
    }
  }

  void _attachListeners() {
    if (_listenersAttached) return;
    _listenersAttached = true;

    _onMessageSub = FirebaseMessaging.onMessage.listen(_handleForegroundMessage);
    _onMessageOpenedSub =
        FirebaseMessaging.onMessageOpenedApp.listen((message) {
      debugPrint('📲 [FCM] الضغط على الإشعار من الخلفية: ${message.data}');
      unawaited(_queueOrNavigateNotificationTap(message));
    });
    _tokenRefreshSub = FirebaseMessaging.instance.onTokenRefresh.listen((token) {
      debugPrint('🔄 [FCM] تحديث تلقائي للتوكن (onTokenRefresh)');
      unawaited(syncDeviceToken(overrideToken: token, force: true));
    });
  }

  Future<void> _handleForegroundMessage(RemoteMessage message) async {
    final Map<String, dynamic> data = Map<String, dynamic>.from(message.data);
    final String type = (data['type'] ?? '').toString().trim().toLowerCase();
    final String action = (data['action'] ?? '').toString().trim().toLowerCase();

    debugPrint('📩 [FCM_FG] وصل إشعار بالواجهة الأمامية: type=$type data=$data');

    // مكالمات أندرويد فقط (آيفون يستخدم APNs VoIP + PushKit)
    if (type == 'incoming_call' || type == 'incoming.call') {
      if (Platform.isAndroid) {
        await CallService.handleFcmIncomingCall(data);
      }
      return;
    }

    if (type == 'call_ended' ||
        type == 'call.ended' ||
        type == 'call.cancelled' ||
        action == 'cancel') {
      if (Platform.isAndroid) {
        await CallService.handleFcmCallEnded(data);
      }
      return;
    }

    // تحديث قائمة الإشعارات والشارة الحمراء إن أمكن
    try {
      if (getIt.isRegistered<NotificationsCubit>()) {
        unawaited(getIt<NotificationsCubit>().loadNotifications());
      }
    } catch (_) {}

    // استخراج العنوان والنص والصورة
    final String title =
        (message.notification?.title ?? data['title'] ?? 'ورتّل للمعلم')
            .toString()
            .trim();
    final String body =
        (message.notification?.body ?? data['body'] ?? data['message'] ?? '')
            .toString()
            .trim();
    final String? imageUrl = _extractImageUrl(message, data);

    if (title.isEmpty && body.isEmpty) return;

    // على iOS: إذا احتوى الإشعار على notification payload فسيعرضه النظام أصلاً عبر
    // setForegroundNotificationPresentationOptions؛ أما إذا كان data-only فنعرضه محلياً
    if (Platform.isIOS && message.notification != null) {
      return;
    }

    final int notifId =
        message.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch;
    final String? serverChannelId = data['channel_id']?.toString().trim();
    final String resolvedChannelId =
        (serverChannelId != null && serverChannelId.isNotEmpty)
            ? serverChannelId
            : LocalNotificationService.channelForType(
                type.isNotEmpty ? type : 'general',
              );

    await LocalNotificationService.showNotification(
      id: notifId & 0x7FFFFFFF,
      title: title,
      body: body,
      channelId: resolvedChannelId,
      imageUrl: imageUrl,
      payload: jsonEncode(<String, dynamic>{
        ...data,
        if (!data.containsKey('title') && title.isNotEmpty) 'title': title,
        if (!data.containsKey('body') && body.isNotEmpty) 'body': body,
      }),
    );
  }

  String? _extractImageUrl(RemoteMessage message, Map<String, dynamic> data) {
    final String? fromAndroid = message.notification?.android?.imageUrl;
    if (fromAndroid != null && fromAndroid.isNotEmpty) return fromAndroid;
    final String? fromApple = message.notification?.apple?.imageUrl;
    if (fromApple != null && fromApple.isNotEmpty) return fromApple;
    final String fromData =
        (data['image_url'] ?? data['image'] ?? '').toString().trim();
    return fromData.isNotEmpty ? fromData : null;
  }

  Future<void> _queueOrNavigateNotificationTap(RemoteMessage message) async {
    final Map<String, dynamic> data = <String, dynamic>{
      ...message.data,
      if (!message.data.containsKey('title') &&
          (message.notification?.title ?? '').isNotEmpty)
        'title': message.notification!.title!,
      if (!message.data.containsKey('body') &&
          (message.notification?.body ?? '').isNotEmpty)
        'body': message.notification!.body!,
    };
    if (data.isEmpty) return;

    final String type = (data['type'] ?? '').toString().trim().toLowerCase();
    if (type == 'incoming_call' ||
        type == 'incoming.call' ||
        type == 'call_ended' ||
        type == 'call.ended') {
      return;
    }

    await NotificationNavigationHelper.handleNotificationTap(data);
  }

  /// استهلاك أي ضغطة إشعار معلّقة فور استقرار HomeLayout.
  Future<void> consumePendingNotificationTap() async {
    await NotificationNavigationHelper.consumePendingTap();
  }

  /// طلب صلاحية الإشعارات (iOS + Android 13+) ثم مزامنة التوكن مع السيرفر.
  Future<void> requestPermissionAndSyncDevice({bool force = false}) async {
    if (!_earlyInitialized) {
      await initializeEarly();
    }

    if (!_permissionRequested) {
      _permissionRequested = true;
      try {
        await FirebaseMessaging.instance.requestPermission(
          alert: true,
          badge: true,
          sound: true,
          provisional: false,
        );
      } catch (e) {
        debugPrint('⚠️ [FCM] requestPermission error: $e');
      }
      await LocalNotificationService.requestPermissions();
    }

    await syncDeviceToken(force: force);
  }

  /// تسجيل أو تحديث توكن FCM الحالي في `POST v1/devices/register`.
  /// يعيد المحاولة تلقائياً بعد (5 ثم 15 ثم 30 ثانية) إذا تعذر جلب التوكن أو فشل الإرسال.
  Future<void> syncDeviceToken({
    String? overrideToken,
    bool force = false,
  }) async {
    final String? authToken = SharedPreferencesService.getToken()?.trim();
    if (!SharedPreferencesService.isLoggedIn() ||
        authToken == null ||
        authToken.isEmpty) {
      _cancelRetry();
      return;
    }
    if (_isSyncing) return;
    _isSyncing = true;

    try {
      if (!_earlyInitialized) {
        await initializeEarly();
      }

      String? fcmToken = overrideToken;
      if (fcmToken == null || fcmToken.trim().isEmpty) {
        try {
          if (Platform.isIOS) {
            // على iOS ننتظر قليلاً لحصول APNs على التوكن إذا لم يكن جاهزاً بعد
            String? apnsToken = await FirebaseMessaging.instance.getAPNSToken();
            if (apnsToken == null) {
              await Future.delayed(const Duration(milliseconds: 600));
              apnsToken = await FirebaseMessaging.instance.getAPNSToken();
            }
          }
          fcmToken = await FirebaseMessaging.instance.getToken();
        } catch (e) {
          debugPrint('⚠️ [FCM] getToken error: $e');
        }
      }

      if (fcmToken == null || fcmToken.trim().isEmpty) {
        debugPrint('⚠️ [FCM] تعذر الحصول على FCM token حتى الآن — جدولة إعادة المحاولة');
        _scheduleRetry();
        return;
      }

      final String locale = SharedPreferencesService.getLanguage();
      final String deviceId = await _resolveDeviceId();
      final String deviceName = await _resolveDeviceName();
      final String signature = '$authToken|$fcmToken|$locale|$deviceId';

      if (!force &&
          _lastSyncedSignature == signature &&
          SharedPreferencesService.getLastFcmToken() == fcmToken) {
        _cancelRetry();
        return;
      }

      final ok = await _deviceApi.registerDevice(
        token: fcmToken,
        deviceId: deviceId,
        deviceName: deviceName,
        locale: locale,
      );

      if (ok) {
        _lastSyncedSignature = signature;
        _cancelRetry();
        await SharedPreferencesService.saveLastFcmToken(fcmToken);
      } else {
        _scheduleRetry();
      }
    } catch (e) {
      debugPrint('⚠️ [FCM] syncDeviceToken error: $e');
      _scheduleRetry();
    } finally {
      _isSyncing = false;
    }
  }

  void _scheduleRetry() {
    if (!SharedPreferencesService.isLoggedIn()) return;
    if (_retryAttempt >= _retryDelays.length) return;
    if (_retryTimer?.isActive ?? false) return;

    final delay = _retryDelays[_retryAttempt];
    _retryAttempt++;
    debugPrint(
        '⏳ [FCM] إعادة محاولة تسجيل التوكن خلال ${delay.inSeconds} ثوانٍ (محاولة $_retryAttempt/${_retryDelays.length})');
    _retryTimer = Timer(delay, () {
      unawaited(syncDeviceToken(force: true));
    });
  }

  void _cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryAttempt = 0;
  }

  /// إلغاء تسجيل توكن الجهاز قبل تسجيل الخروج أو حذف الحساب.
  Future<void> unregisterDevice() async {
    _cancelRetry();
    String? token = SharedPreferencesService.getLastFcmToken();
    if (token == null || token.isEmpty) {
      try {
        token = await FirebaseMessaging.instance.getToken();
      } catch (_) {}
    }

    if (token != null && token.isNotEmpty) {
      await _deviceApi.unregisterDevice(token: token);
    }

    await SharedPreferencesService.removeLastFcmToken();
    _lastSyncedSignature = null;
  }

  /// تصفير حالة التزامن عند انتهاء الجلسة قسرياً (401 / session.terminated).
  void resetSyncState() {
    _cancelRetry();
    _lastSyncedSignature = null;
  }

  Future<String> _resolveDeviceId() async {
    try {
      if (Platform.isIOS) {
        final iosInfo = await DeviceInfoPlugin().iosInfo;
        final vendorId = iosInfo.identifierForVendor;
        if (vendorId != null && vendorId.isNotEmpty) {
          return vendorId;
        }
      }
    } catch (_) {}
    return SharedPreferencesService.getOrCreateDeviceId();
  }

  Future<String> _resolveDeviceName() async {
    try {
      final plugin = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final android = await plugin.androidInfo;
        final combined = '${android.manufacturer} ${android.model}'.trim();
        if (combined.isNotEmpty) return combined;
      } else if (Platform.isIOS) {
        final ios = await plugin.iosInfo;
        final modelName = ios.modelName.trim();
        if (modelName.isNotEmpty) return modelName;
        final model = ios.model.trim();
        if (model.isNotEmpty) return model;
      }
    } catch (e) {
      debugPrint('⚠️ [FCM] _resolveDeviceName error: $e');
    }
    return Platform.isIOS ? 'iPhone' : 'Android Device';
  }

  Future<void> dispose() async {
    _cancelRetry();
    await _tokenRefreshSub?.cancel();
    await _onMessageSub?.cancel();
    await _onMessageOpenedSub?.cancel();
    _tokenRefreshSub = null;
    _onMessageSub = null;
    _onMessageOpenedSub = null;
  }
}
