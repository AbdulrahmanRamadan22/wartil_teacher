import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:waratel_app/core/cache/shared_preferences.dart';
import 'package:waratel_app/core/di/dependency_injection.dart';
import 'package:waratel_app/core/routing/routers.dart';
import 'package:waratel_app/core/call/call_api_service.dart';
import 'package:waratel_app/core/call/call_keepalive_service.dart';
import 'package:waratel_app/core/agora/agora_service.dart';
import 'package:waratel_app/core/networking/api_client.dart';
import 'package:waratel_app/features/call/logic/cubit/call_cubit.dart';
import 'package:waratel_app/features/notifications/logic/cubit/notifications_cubit.dart';
import 'package:waratel_app/features/bookings/logic/cubit/bookings_cubit.dart';
import 'package:waratel_app/features/home/logic/cubit/home_cubit.dart';
import 'package:waratel_app/core/notifications/local_notification_service.dart';
import 'package:flutter_callkit_incoming/entities/call_event.dart';
import 'package:pusher_channels_flutter/pusher_channels_flutter.dart';
import 'package:flutter_callkit_incoming/entities/android_params.dart';
import 'package:flutter_callkit_incoming/entities/ios_params.dart';
import 'package:flutter_callkit_incoming/entities/call_kit_params.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_callkit_incoming/entities/notification_params.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

// ────────────────────────────────────────────────────────────
//  navigatorKey — يُستخدم للتنقل بين الشاشات من خارج الـ context
// ────────────────────────────────────────────────────────────
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// خدمة Pusher + CallKit للمعلم
/// - تستمع لقناة teacher.{teacherId} وتُظهر شاشة رنين مكالمة
/// - عند القبول: تستدعي /join → تنتقل لـ CallScreen بـ Agora
/// - عند الرفض/انتهاء الوقت: تستدعي /end لإلغاء المكالمة
class CallService {
  PusherChannelsFlutter? _pusherInstance;

  // Lazy getter for Pusher instance
  Future<PusherChannelsFlutter> get _pusher async {
    if (_pusherInstance == null) {
      debugPrint('🔌 [PUSHER] Getting PusherChannelsFlutter instance...');
      _pusherInstance = PusherChannelsFlutter.getInstance();
    }
    return _pusherInstance!;
  }

  // ✅ حارس التهيئة — يمنع استدعاء init() مرتين
  bool _isInitialized = false;
  int? _currentTeacherId;
  String _connectionState = 'DISCONNECTED';

  // ───────────────── 1. تهيئة Pusher ─────────────────────
  /// يُستدعى بعد نجاح تسجيل الدخول أو عند إعادة فتح التطبيق
  Future<void> initPusher(int teacherId) async {
    try {
      debugPrint('🔌 [PUSHER] Starting initPusher for teacher: $teacherId');

      // Skip if already initialized for the same teacher
      if (_isInitialized && _currentTeacherId == teacherId) {
        debugPrint('✅ [PUSHER] Already initialized for teacher: $teacherId');
        return;
      }

      // 1. Disconnect previous connection if any with timeout
      if (_isInitialized) {
        debugPrint(' [PUSHER] Disconnecting existing connection...');
        try {
          final pusher = await _pusher;
          await pusher.disconnect().timeout(
                const Duration(seconds: 3),
                onTimeout: () => debugPrint(
                    '⚠️ [PUSHER] Disconnect timed out, proceeding...'),
              );
        } catch (e) {
          debugPrint('⚠️ [PUSHER] Disconnect error: $e');
        }
      }

      // 2. Initialize
      debugPrint('🔌 [PUSHER] Initializing Pusher...');
      final pusher = await _pusher;
      await pusher
          .init(
            apiKey: '59ebef9ba8db4e38530b',
            cluster: 'eu',
            useTLS: true,
            activityTimeout: 20000,
            pongTimeout: 10000,
            maxReconnectionAttempts: 10,
            maxReconnectGapInSeconds: 5,
            onAuthorizer: _onAuthorizer,
            onError: (message, code, error) {
              debugPrint(
                  '❌ [PUSHER ERROR] message: $message, code: $code, error: $error');
            },
            onSubscriptionSucceeded: (channelName, data) {
              debugPrint('✅ [PUSHER] Subscribed: $channelName');
            },
            onEvent: _onPusherEvent,
            onConnectionStateChange: (currentState, previousState) {
              _connectionState = currentState.toUpperCase();
              debugPrint('🔌 [PUSHER] State: $previousState → $currentState');
            },
          )
          .timeout(
            const Duration(seconds: 15),
            onTimeout: () => throw Exception('Pusher init timed out'),
          );

      // 3. Subscribe
      final channelName = 'private-teacher.$teacherId';
      debugPrint('🔌 [PUSHER] Subscribing to $channelName');
      await pusher.subscribe(channelName: channelName).timeout(
            const Duration(seconds: 5),
            onTimeout: () => throw Exception('Pusher subscribe timed out'),
          );

      final groupChannelName = 'private-group.teachers';
      debugPrint('🔌 [PUSHER] Subscribing to $groupChannelName');
      await pusher.subscribe(channelName: groupChannelName).timeout(
            const Duration(seconds: 5),
            onTimeout: () =>
                throw Exception('Pusher group subscribe timed out'),
          );

      // 4. Connect
      debugPrint('🔌 [PUSHER] Connecting...');
      await pusher.connect().timeout(
            const Duration(seconds: 15),
            onTimeout: () => throw Exception('Pusher connect timed out'),
          );

      _isInitialized = true;
      _currentTeacherId = teacherId;
      debugPrint('✅ [PUSHER] Pusher setup completed successfully');

      // ── بدء Foreground Service لإبقاء الـ WebSocket حياً في الخلفية ──
      await CallKeepaliveService.start();
    } catch (e) {
      _isInitialized = false;
      debugPrint('❌ [PUSHER SETUP FAILED] $e');
    }
  }

  /// يُستدعى عند عودة التطبيق للواجهة (AppLifecycleState.resumed)
  /// للتحقق من أن اتصال Pusher ما زال حياً وإعادة وصله فوراً إذا انقطع.
  Future<void> ensureConnected() async {
    if (!_isInitialized || _currentTeacherId == null) return;
    if (_connectionState == 'CONNECTED' ||
        _connectionState == 'CONNECTING' ||
        _connectionState == 'RECONNECTING') {
      return;
    }
    debugPrint(
        '🔄 [PUSHER] App resumed & state=$_connectionState — reconnecting...');
    try {
      final pusher = await _pusher;
      await pusher.connect().timeout(
            const Duration(seconds: 10),
            onTimeout: () => debugPrint('⚠️ [PUSHER] Reconnect timed out'),
          );
    } catch (e) {
      debugPrint('⚠️ [PUSHER] Reconnect error ($e) — re-initializing...');
      _isInitialized = false;
      await initPusher(_currentTeacherId!);
    }
  }

  // Authorizer extracted for clarity
  Future<dynamic> _onAuthorizer(
      String channelName, String socketId, dynamic options) async {
    final token = SharedPreferencesService.getToken();
    debugPrint('🔐 [PUSHER AUTH] Requesting auth for channel: $channelName');
    try {
      final response = await getIt<Dio>().post(
        'https://wartil.com/api/broadcasting/auth',
        data: {
          'socket_id': socketId,
          'channel_name': channelName,
        },
        options: Options(
          headers: {
            'Authorization': 'Bearer $token',
            'Accept': 'application/json',
          },
          sendTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 12),
        ),
      );
      final raw = response.data;
      if (raw is Map &&
          raw['auth'] is String &&
          (raw['auth'] as String).isNotEmpty) {
        // iOS plugin casts authData as [String: String] and force-unwraps ["auth"]!
        final result = <String, String>{
          'auth': raw['auth'] as String,
        };
        if (raw['channel_data'] != null) {
          result['channel_data'] = raw['channel_data'].toString();
        }
        if (raw['shared_secret'] != null) {
          result['shared_secret'] = raw['shared_secret'].toString();
        }
        debugPrint('✅ [PUSHER AUTH] Auth successful for channel: $channelName');
        return result;
      }
      debugPrint(
          '⚠️ [PUSHER AUTH] Invalid auth response for $channelName: $raw');
      return null;
    } catch (e) {
      debugPrint(
          '❌ [PUSHER AUTH ERROR] Auth failed for channel $channelName: $e');
      return null;
    }
  }

  // Callback when a call-ended/cancelled event is received via Pusher
  static void Function(int callId)? onCallEndedByPeer;

  // ───────────────── 2. استقبال الحدث ────────────────────
  void _onPusherEvent(PusherEvent event) async {
    final name = event.eventName;
    final dynamic rawData = event.data;
    final String dataString = rawData.toString();

    debugPrint('🔔 [PUSHER EVENT] ============================');
    debugPrint('🔔 [PUSHER EVENT] القناة : "${event.channelName}"');
    debugPrint('🔔 [PUSHER EVENT] الحدث  : "$name"');
    debugPrint('🔔 [PUSHER EVENT] البيانات: $dataString');
    debugPrint('🔔 [PUSHER EVENT] ============================');

    // تجاهل أحداث Pusher الداخلية
    if (name.startsWith('pusher:') || name.startsWith('pusher_internal:')) {
      return;
    }

    // أسماء الأحداث حسب دليل Pusher الرسمي (مع إزالة النقطة البادئة لو وُجدت)
    final nameLower = name.toLowerCase().replaceFirst(RegExp(r'^\.'), '');

    // فك تشفير البيانات مسبقاً للتحقق من الحالة
    Map<String, dynamic>? data;
    try {
      if (rawData is String && rawData.trim().startsWith('{')) {
        data = jsonDecode(rawData) as Map<String, dynamic>;
      } else if (rawData is Map<String, dynamic>) {
        data = rawData;
      }
    } catch (e) {
      debugPrint('⚠️ [PUSHER] فشل فك بيانات JSON: $e');
    }

    final statusStr = (data?['status'] ?? data?['call_status'] ?? '')
        .toString()
        .toLowerCase();

    // 0. حدث إنهاء الجلسة الفوري من السيرفر عند تسجيل الدخول من جهاز آخر
    if (nameLower == 'session.terminated' ||
        nameLower == 'force.logout' ||
        nameLower == 'teacher.logged_out') {
      unawaited(ApiClient.forceLogout(
        reason: 'Pusher event "$name" — forcing single-device logout',
      ));
      return;
    }

    // 1. أحداث انتهاء المكالمة — بأسماء دقيقة فقط (لا contains).
    //    call.ended على private-teacher.{teacherId}: {call_id, status: ended|cancelled|rejected|missed}
    //    (يُبث عند إنهاء الطالب أو إلغائه أو انتهاء مهلة الرنين 35ث على السيرفر).
    //    updated.status.call على قناة الطالب فقط — إبقاؤه كاحتياط لا أكثر.
    //    SlotBookingCancelled ليس إنهاء مكالمة (يُعالج أسفل).
    final bool isStatusEnded = nameLower == 'call.ended' ||
        (nameLower == 'updated.status.call' && statusStr == 'ended');
    final bool isStudentLeft = nameLower == 'studentleft';

    if (isStatusEnded || isStudentLeft) {
      // StudentLeft: {teacherId, data: {call_session_id, ...}} — خصائص مباشرة بدون broadcastWith
      final dynamic innerRaw = data?['data'];
      final Map<String, dynamic>? inner =
          innerRaw is Map ? Map<String, dynamic>.from(innerRaw) : null;
      final String callIdStr = (data?['call_id'] ??
              inner?['call_session_id'] ??
              data?['call_session_id'] ??
              '')
          .toString();
      final int callIdInt = int.tryParse(callIdStr) ?? 0;

      // ممنوع نبلّغ الـ Cubit بـ 0 (كان بيطابق أي مكالمة)
      if (callIdInt <= 0) {
        debugPrint(
            '⚠️ [PUSHER] تجاهل "$name": لا يوجد call_id صالح — البيانات: $dataString');
        return;
      }

      debugPrint(
          '🛑 [PUSHER] ✅ انتهاء المكالمة (حدث: "$name", callId: $callIdInt)');
      // call.ended بس (StudentLeft مش نهاية — الطالب ممكن يرجع لجلسة مجدولة)
      // وبنسجّله قبل أي await عشان CallScreen اللي بتتفتح دلوقتي تلحق تشوفه
      if (isStatusEnded) _markCallEnded(callIdInt);
      _dismissInAppDialog();
      if (isStatusEnded) {
        final serverUuid =
            (data?['call_uuid'] ?? data?['uuid'] ?? '').toString().trim();
        final uuid = serverUuid.isNotEmpty ? serverUuid : callUuid(callIdStr);
        markLocallyDismissed(
            callIdStr); // Decline/Ended اللي هيطلع بعدها مش من المعلم
        await FlutterCallkitIncoming.endCall(uuid);
        _uuidToCallId.remove(uuid);
      }

      // إخطار شاشة المكالمة الحالية لإنهائها فوراً
      onCallEndedByPeer?.call(callIdInt);
      return;
    }

    // 2. مكالمة واردة: incoming.call → {call_id, channel_name, student_name}
    final bool isIncomingCall = nameLower == 'incoming.call';

    if (isIncomingCall) {
      debugPrint('🚀 [PUSHER] ✅ تم التعرف على مكالمة واردة! (حدث: "$name")');
      try {
        final Map<String, dynamic> callData = data ??
            ((rawData is String)
                ? jsonDecode(rawData) as Map<String, dynamic>
                : rawData as Map<String, dynamic>);

        debugPrint('🔔 [PUSHER] بيانات المكالمة المفككة: $callData');

        final String callId =
            (callData['call_id'] ?? callData['id'] ?? '').toString();
        final String studentName =
            (callData['student_name'] ?? callData['caller_name'] ?? 'طالب')
                .toString();
        final String channelName = (callData['channel_name'] ?? '').toString();

        if (callId.isEmpty) {
          debugPrint(
              '⚠️ [PUSHER] لم نجد call_id في البيانات — مفاتيح البيانات: ${callData.keys.toList()}');
          return;
        }

        final int callIdInt = int.tryParse(callId) ?? 0;
        if (callIdInt > 0 && wasCallRecentlyEnded(callIdInt)) {
          debugPrint(
              '⚠️ [PUSHER] تجاهل incoming.call لمكالمة منتهية مسبقاً: $callId');
          return;
        }
        if (activeCallId != null) {
          debugPrint(
              '⚠️ [PUSHER] تجاهل incoming.call ($callId): المعلم داخل مكالمة نشطة حالياً ($activeCallId)');
          return;
        }
        if (_isDuplicateIncomingCall(callId)) {
          debugPrint('⚠️ [PUSHER] تجاهل incoming.call مكرر للمكالمة: $callId');
          return;
        }

        final String studentIdStr = (callData['student_id'] ??
                callData['caller_id'] ??
                callData['user_id'] ??
                '')
            .toString();
        final int? studentId = int.tryParse(studentIdStr);
        final String serverCallUuid =
            (callData['call_uuid'] ?? callData['uuid'] ?? '').toString().trim();

        debugPrint(
            '📞 [PUSHER] جاري إظهار شاشة الرنين: callId=$callId, student=$studentName, channel=$channelName, studentId=$studentId');

        await _showIncomingCall(
          callId: callId,
          studentName: studentName,
          channelName: channelName,
          studentId: studentId,
          serverCallUuid: serverCallUuid,
        );
      } catch (e) {
        debugPrint('❌ [PUSHER] فشل فك تشفير بيانات الحدث: $e');
        debugPrint('❌ [PUSHER] البيانات الخام: $rawData');
      }
    } else if (nameLower == 'adminbroadcast') {
      debugPrint(
          '🚀 [PUSHER] ✅ تم التعرف على إشعار من الإدارة! (حدث: "$name")');
      try {
        final Map<String, dynamic> data = (rawData is String)
            ? jsonDecode(rawData) as Map<String, dynamic>
            : rawData as Map<String, dynamic>;

        debugPrint(
            '🔔 [PUSHER] الإشعار: ${data['title']} - ${data['message']}');

        getIt<NotificationsCubit>().addRealTimeNotification(data);

        // عرض الإشعار في نظام الموبايل
        LocalNotificationService.showNotification(
          id: DateTime.now().millisecondsSinceEpoch ~/ 1000,
          title: data['title']?.toString() ?? 'إشعار جديد',
          body: data['message']?.toString() ?? '',
          payload: jsonEncode(data),
        );
      } catch (e) {
        debugPrint('❌ [PUSHER] فشل فك إشعار الإدارة: $e');
      }
    } else if (nameLower == 'studentjoined') {
      debugPrint('🎓 [PUSHER] ✅ انضمام طالب للجلسة المجدولة! (حدث: "$name")');
      try {
        final Map<String, dynamic> eventData = data ??
            ((rawData is String)
                ? jsonDecode(rawData) as Map<String, dynamic>
                : rawData as Map<String, dynamic>);

        final callDetails = eventData['call_details'] as Map<String, dynamic>?;
        final studentName = callDetails?['student_name']?.toString() ?? 'طالب';

        // تحديث الحجوزات والشاشة الرئيسية
        try {
          getIt<BookingsCubit>().loadBookings();
          getIt<HomeCubit>().loadSoon();
        } catch (_) {}

        // إشعار محلي للمعلم
        LocalNotificationService.showNotification(
          id: DateTime.now().millisecondsSinceEpoch ~/ 1000,
          title: 'انضمام طالب للجلسة المجدولة',
          body: 'الطالب $studentName انضم وبانتظارك لبدء الجلسة',
          payload: jsonEncode(eventData),
        );
      } catch (e) {
        debugPrint('⚠️ [PUSHER] خطأ معالجة حدث StudentJoined: $e');
      }
    } else if (nameLower == 'newslotbooked' ||
        nameLower == 'slotbookingcancelled') {
      // حجز جديد / إلغاء حجز من الطالب → تحديث القوائم فقط (بدون إشعار محلي لتفادي التكرار مع FCM)
      debugPrint('📅 [PUSHER] تحديث الحجوزات بسبب الحدث: "$name"');
      try {
        getIt<BookingsCubit>().loadBookings();
        getIt<HomeCubit>().loadSoon();
      } catch (_) {}
    } else {
      debugPrint('ℹ️ [PUSHER] حدث غير معروف تم تجاهله: "$name"');
    }
  }

  // ───────────────── 3. إظهار شاشة الرنين ────────────────
  static int? activeCallId;
  static CallCubit? activeCallCubit;
  static CallCubit? _pendingCallCubit;
  static int? _pendingCallCubitId;

  static final Map<String, DateTime> _locallyDismissedCallIds = {};

  static void markLocallyDismissed(String callId) {
    if (callId.isNotEmpty) {
      final now = DateTime.now();
      _locallyDismissedCallIds[callId] = now;
      _locallyDismissedCallIds
          .removeWhere((_, t) => now.difference(t) > const Duration(seconds: 15));
    }
  }

  static bool _isLocallyDismissed(String callId) {
    if (callId.isEmpty) return false;
    final t = _locallyDismissedCallIds[callId];
    if (t == null) return false;
    return DateTime.now().difference(t) <= const Duration(seconds: 5);
  }

  /// يأخذ CallCubit الذي بدأ الاتصال مسبقاً في الخلفية عند قبول CallKit
  static CallCubit? takePendingCallCubit(int callId) {
    if (_pendingCallCubit != null && _pendingCallCubitId == callId) {
      final cubit = _pendingCallCubit;
      _pendingCallCubit = null;
      _pendingCallCubitId = null;
      return cubit;
    }
    return null;
  }
  static final Map<String, DateTime> _recentIncomingCalls = {};
  static DateTime? _lastIncomingCallTime;
  static BuildContext? _inAppDialogContext;
  static bool _inAppDialogVisible = false;
  static final Map<int, DateTime> _recentlyEndedOnServer = {};

  static bool _isDuplicateIncomingCall(String callId) {
    final now = DateTime.now();
    _recentIncomingCalls
        .removeWhere((_, t) => now.difference(t) > const Duration(minutes: 2));
    final prev = _recentIncomingCalls[callId];
    if (prev != null && now.difference(prev) < const Duration(seconds: 45)) {
      return true;
    }
    _recentIncomingCalls[callId] = now;
    return false;
  }

  /// مدة الرنين — مشتركة بين CallKit والديالوج الداخلي (الرجاء مطابقتها لمهلة السيرفر أو أكبر شوية)
  static const Duration _ringDuration = Duration(seconds: 30);
  static Timer? _inAppDialogTimer;

  /// خريطة UUID بتاع CallKit → call_id الحقيقي على السيرفر.
  /// بتُستخدم كـ fallback لما الـ event ما يحملش extra (زي CallEventActionCallTimeout).
  static final Map<String, String> _uuidToCallId = {};

  /// يستخرج call_id الحقيقي (رقم > 0) من extra أو من الخريطة.
  /// يرجّع '' لو ما قدرش — وساعتها ممنوع نبعت endCall للسيرفر.
  static String _resolveCallId({dynamic extraCallId, String? uuid}) {
    final fromExtra = extraCallId?.toString().trim() ?? '';
    if ((int.tryParse(fromExtra) ?? 0) > 0) return fromExtra;

    if (uuid != null && uuid.isNotEmpty) {
      final mapped = _uuidToCallId[uuid] ??
          _uuidToCallId[uuid.toLowerCase()] ??
          _uuidToCallId[uuid.toUpperCase()];
      if (mapped != null && (int.tryParse(mapped) ?? 0) > 0) return mapped;
    }
    return '';
  }

  /// يبعت endCall للسيرفر فقط لو call_id صالح (> 0). ما يبعتش 0 أبداً.
  static Future<void> _endCallOnServer(
    CallApiService api,
    String callId, {
    String source = '',
  }) async {
    final id = int.tryParse(callId) ?? 0;
    if (id <= 0) {
      debugPrint(
          '⚠️ [CALLKIT] تجاهل endCall($source): call_id غير صالح ("$callId")');
      return;
    }
    final now = DateTime.now();
    _recentlyEndedOnServer
        .removeWhere((_, t) => now.difference(t) > const Duration(seconds: 30));
    final prev = _recentlyEndedOnServer[id];
    if (prev != null && now.difference(prev) < const Duration(seconds: 10)) {
      debugPrint('⚠️ [CALLKIT] تجاهل endCall مكرر ($source) للمكالمة $id');
      return;
    }
    _recentlyEndedOnServer[id] = now;
    try {
      await api.endCall(id);
    } catch (e) {
      debugPrint('⚠️ [CALLKIT] فشل endCall($source) للمكالمة $id: $e');
    }
  }

  /// مكالمات أنهينا رنينها محلياً (call.ended من السيرفر / زر الرفض أو القبول في الديالوج / انتهاء المهلة).
  /// لما نستدعي FlutterCallkitIncoming.endCall()/endAllCalls() الـ plugin بيطلق حدث Decline أو Ended بنفسه،
  /// وده مش قرار المعلم — فلازم نتجاهله وما نبعتش /end تاني للسيرفر (كان بيعلّمها rejected للطالب).

  /// مكالمات وصل لها call.ended مؤخراً. الشاشة والـ Cubit بيستخدموها لتفادي فتح مكالمة منتهية
  /// (race بين وصول call.ended وفتح CallScreen أو قبول متأخر من المعلم).
  static final Map<int, DateTime> _recentlyEndedCalls = {};

  static void _markCallEnded(int callId) {
    final now = DateTime.now();
    _recentlyEndedCalls[callId] = now;
    _recentlyEndedCalls
        .removeWhere((_, t) => now.difference(t) > const Duration(minutes: 5));
  }

  /// هل انتهت المكالمة [callId] (وصلنا call.ended) خلال آخر [within]؟
  static bool wasCallRecentlyEnded(
    int callId, {
    Duration within = const Duration(seconds: 90),
  }) {
    final t = _recentlyEndedCalls[callId];
    if (t == null) return false;
    return DateTime.now().difference(t) <= within;
  }

  static void _dismissInAppDialog() {
    _inAppDialogVisible = false;
    _inAppDialogTimer?.cancel();
    _inAppDialogTimer = null;
    if (_inAppDialogContext != null && _inAppDialogContext!.mounted) {
      try {
        final route = ModalRoute.of(_inAppDialogContext!);
        if (route != null && route.isActive) {
          Navigator.of(_inAppDialogContext!, rootNavigator: true)
              .removeRoute(route);
        }
      } catch (_) {}
      _inAppDialogContext = null;
    }
  }

  /// إظهار شاشة / نافذة رنين داخل التطبيق في حال كان المعلم فاتح التطبيق
  static void _showInAppCallDialog({
    required String callId,
    required String studentName,
    required String channelName,
    int? studentId,
  }) {
    // لا نفتح الديالوج إلا إذا كان التطبيق في المقدمة فعلياً (resumed)
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final context = navigatorKey.currentContext;
    if (context == null || !context.mounted) return;

    final int callIdInt = int.tryParse(callId) ?? 0;
    if (activeCallId != null ||
        (_lastAcceptedCallId == callId &&
            _lastAcceptTime != null &&
            DateTime.now().difference(_lastAcceptTime!).inSeconds < 15) ||
        (callIdInt > 0 && wasCallRecentlyEnded(callIdInt))) {
      return;
    }

    _dismissInAppDialog();
    _inAppDialogVisible = true;

    showDialog(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      routeSettings: const RouteSettings(name: 'in_app_call_dialog'),
      builder: (dialogCtx) {
        if (!_inAppDialogVisible ||
            activeCallId != null ||
            (callIdInt > 0 && wasCallRecentlyEnded(callIdInt))) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (dialogCtx.mounted) {
              final route = ModalRoute.of(dialogCtx);
              if (route != null && route.isActive) {
                Navigator.of(dialogCtx, rootNavigator: true).removeRoute(route);
              }
            }
          });
          return const SizedBox.shrink();
        }
        _inAppDialogContext = dialogCtx;
        return PopScope(
          canPop: false,
          child: AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                CircleAvatar(
                  radius: 36,
                  backgroundColor: const Color(0xFF0D9488),
                  child: Text(
                    studentName.isNotEmpty ? studentName[0] : 'ط',
                    style: const TextStyle(
                        fontSize: 28,
                        color: Colors.white,
                        fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  studentName,
                  style: const TextStyle(
                      fontSize: 20, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                const Text(
                  'مكالمة واردة...',
                  style: TextStyle(fontSize: 14, color: Colors.grey),
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    // زر الرفض
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 10),
                      ),
                      onPressed: () async {
                        _dismissInAppDialog();
                        markLocallyDismissed(
                            callId); // نبعت /end هنا بس، مش مرتين
                        await FlutterCallkitIncoming.endCall(callUuid(callId));
                        await _endCallOnServer(
                          getIt<CallApiService>(),
                          callId,
                          source: 'in-app decline',
                        );
                      },
                      icon: const Icon(Icons.call_end, size: 20),
                      label: const Text('رفض'),
                    ),
                    // زر القبول
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0D9488),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 10),
                      ),
                      onPressed: () async {
                        _dismissInAppDialog();
                        markLocallyDismissed(
                            callId); // تجاهل CallDecline/CallEnded الناتجين عن إخفاء CallKit
                        await FlutterCallkitIncoming.endCall(callUuid(callId));
                        try {
                          final api = getIt<CallApiService>();
                          await _handleAccept(
                            callId: callId,
                            channelName: channelName,
                            studentName: studentName,
                            studentId: studentId,
                            api: api,
                          );
                        } catch (_) {}
                      },
                      icon: const Icon(Icons.call, size: 20),
                      label: const Text('قبول'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    // Fallback: لو حدث Timeout/End من CallKit ما وصلش، الديالوج يتقفل لوحده بعد مدة الرنين.
    // (إبلاغ السيرفر بيتم من حدث Timeout بتاع CallKit أو من مهلة السيرفر نفسه)
    _inAppDialogTimer?.cancel();
    _inAppDialogTimer = Timer(_ringDuration, () {
      debugPrint('⏱️ [IN-APP] انتهت مدة الرنين — إغلاق الديالوج الداخلي');
      _dismissInAppDialog();
    });
  }

  /// UUID ثابت وموثوق مشتق من callId باستخدام RFC 4122 v5 (مطابق للسيرفر: Uuid.NAMESPACE_URL + call_id)
  static String callUuid(String callId) {
    if (callId.isEmpty) return '00000000-0000-4000-8000-000000000000';
    return _uuid.v5('6ba7b811-9dad-11d1-80b4-00c04fd430c8', callId);
  }

  Future<void> _showIncomingCall({
    required String callId,
    required String studentName,
    required String channelName,
    int? studentId,
    String serverCallUuid = '',
  }) async {
    _lastIncomingCallTime = DateTime.now();

    // ⚡ أول شيء: نلغي أي Timer أو ديالوج قديم من المكالمة السابقة.
    // هذا يمنع race condition حيث Timer من مكالمة قديمة ينتهي أثناء إعداد المكالمة الجديدة
    // ويُغلق ديالوج المكالمة الجديدة قبل أن يظهر للمعلم.
    _dismissInAppDialog();

    // تسخين محرك Agora أثناء الرنين: التهيئة ممكن تاخد وقت طويل على الأجهزة/المحاكيات البطيئة،
    // فلو بدأت بعد القبول الطالب بيخلّص مهلته قبل ما المعلم يدخل القناة. (آمنة لو متكررة)
    unawaited(getIt<AgoraService>().initialize());

    // 1. إظهار نافذة الرنين داخل التطبيق للمعلم إذا كان التطبيق مفتوحاً
    _showInAppCallDialog(
      callId: callId,
      studentName: studentName,
      channelName: channelName,
      studentId: studentId,
    );

    // 2. إظهار شاشة رنين CallKit للنظام
    final String uuid =
        serverCallUuid.isNotEmpty ? serverCallUuid : callUuid(callId);
    _uuidToCallId[uuid] = callId; // ربط UUID → call_id الحقيقي (لحدث Timeout)

    // على iOS، PushKit (في AppDelegate) يعرض CallKit دائماً لكل مكالمة واردة.
    // إذا كان الديالوج الداخلي معروضاً بالفعل في المقدمة، نتجنب عرض CallKit مرتين لنفس الـ UUID.
    if (Platform.isIOS && _inAppDialogContext != null) {
      return;
    }
    final params = CallKitParams(
      id: uuid,
      nameCaller: studentName,
      appName: 'Wartil',
      avatar:
          'https://ui-avatars.com/api/?name=$studentName&background=0d9488&color=fff',
      handle: 'مكالمة واردة',
      type: 0, // 0 = صوت فقط (زر القبول يظهر أيقونة هاتف)
      duration: _ringDuration.inMilliseconds, // 30 ثانية ثم يُلغى تلقائياً
      missedCallNotification: const NotificationParams(
        showNotification: true,
        isShowCallback: false,
        subtitle: 'مكالمة فائتة من طالب',
        callbackText: 'رد',
      ),
      extra: <String, dynamic>{
        'channel_name': channelName,
        'call_id': callId,
        if (studentId != null && studentId > 0) 'student_id': studentId,
      },
      android: const AndroidParams(
        isCustomNotification: false,
        isShowLogo: false,
        ringtonePath: 'system_ringtone_default',
        backgroundColor: '#0d9488',
        backgroundUrl: '',
        actionColor: '#4CAF50',
        textColor: '#ffffff',
        incomingCallNotificationChannelName: "Incoming Call",
        missedCallNotificationChannelName: "Missed Call",
        textAccept: 'قبول',
        textDecline: 'رفض',
      ),
      ios: const IOSParams(
        handleType: 'generic',
        supportsVideo: false,
        maximumCallGroups: 1,
        maximumCallsPerCallGroup: 1,
        audioSessionMode: 'videoChat',
        audioSessionActive: true,
        audioSessionPreferredSampleRate: 44100.0,
        audioSessionPreferredIOBufferDuration: 0.005,
        supportsDTMF: true,
        supportsHolding: false,
        supportsGrouping: false,
        supportsUngrouping: false,
        ringtonePath: 'system_ringtone_default',
      ),
    );

    if (!Platform.isIOS) {
      if (await _hasActiveCallKitEntry(callId: callId, uuid: uuid)) {
        debugPrint(
            '⚠️ [CALLKIT] المكالمة $callId معروضة بالفعل في CallKit — تخطي التكرار');
        return;
      }
    }

    await FlutterCallkitIncoming.showCallkitIncoming(params);

    // التحقق من أن المكالمة تم تسجيلها بالفعل في CallKit
    try {
      final activeCalls = await FlutterCallkitIncoming.activeCalls();
      if (activeCalls.isNotEmpty) {
        debugPrint(
            '✅ [CALLKIT] تم إظهار شاشة رنّ المكالمة بنجاح (UUID: $uuid) | النشطة: ${activeCalls.length}');
      } else {
        debugPrint(
            '⚠️ [CALLKIT] showCallkitIncoming تم استدعاؤه ولكن لا توجد مكالمة نشطة (طبيعي على أجهزة Simulator)');
      }
    } catch (_) {}
  }

  // ───────────────── 3B. دعم FCM للمكالمات في الأندرويد (خلفي/مغلق/أمامي) ────────────
  static const String _endedCallsPrefsKey = 'wartil_ended_calls_cache';
  static const Duration _fcmRingDuration = Duration(seconds: 35);

  /// حفظ call_id كمنتهٍ في SharedPreferences (آمن داخل isolate الخلفية).
  static Future<void> markCallEndedInPrefs(String callId) async {
    final trimmed = callId.trim();
    if (trimmed.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final raw = prefs.getString(_endedCallsPrefsKey);
      final Map<String, dynamic> map =
          raw != null && raw.isNotEmpty ? Map<String, dynamic>.from(jsonDecode(raw) as Map) : {};
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      map.removeWhere((_, v) => v is int && (nowMs - v) > 120000);
      map[trimmed] = nowMs;
      await prefs.setString(_endedCallsPrefsKey, jsonEncode(map));
    } catch (e) {
      debugPrint('⚠️ [CALL_FCM] markCallEndedInPrefs error: $e');
    }
  }

  /// التحقق مما إذا كانت المكالمة أُلغيت/انتهت مؤخراً في SharedPreferences.
  static Future<bool> isCallEndedInPrefs(String callId) async {
    final trimmed = callId.trim();
    if (trimmed.isEmpty) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final raw = prefs.getString(_endedCallsPrefsKey);
      if (raw == null || raw.isEmpty) return false;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final ts = map[trimmed];
      if (ts is int) {
        return (DateTime.now().millisecondsSinceEpoch - ts) <= 120000;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _hasActiveCallKitEntry({
    required String callId,
    required String uuid,
  }) async {
    try {
      final active = await FlutterCallkitIncoming.activeCalls();
      for (final call in active) {
        final existingId = call.id.toLowerCase();
        final existingCallId = (call.extra?['call_id'] ?? '').toString();
        if (existingId == uuid.toLowerCase() ||
            (existingCallId.isNotEmpty && existingCallId == callId)) {
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  /// يفحص عند تشغيل التطبيق هل توجد مكالمة مقبولة مسبقاً عبر CallKit (لتخطي انتظار الـ Splash).
  static Future<bool> hasAcceptedCallOnStartup() async {
    try {
      final calls = await FlutterCallkitIncoming.activeCalls();
      for (final call in calls) {
        if (call.isAccepted == true) {
          final cid = (call.extra?['call_id'] ?? '').toString();
          if (cid.isNotEmpty && await isCallEndedInPrefs(cid)) {
            continue;
          }
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  /// عرض شاشة الرنين من إشعار FCM data-only على أندرويد (يصلح في الخلفية والإغلاق التام والأمام).
  static Future<void> showAndroidIncomingCallFromFcm(
    Map<String, dynamic> data, {
    bool isBackground = false,
  }) async {
    if (!Platform.isAndroid) return;

    final String callId = (data['call_id'] ?? '').toString().trim();
    if (callId.isEmpty) return;

    if (await isCallEndedInPrefs(callId)) {
      debugPrint('⚠️ [CALL_FCM] تجاهل incoming_call ($callId): منتهية في الكاش');
      return;
    }

    final int callIdInt = int.tryParse(callId) ?? 0;
    if (!isBackground) {
      if (callIdInt > 0 && wasCallRecentlyEnded(callIdInt)) return;
      if (activeCallId != null) return;
      if (_isDuplicateIncomingCall(callId)) return;
    }

    final String rawUuid = (data['call_uuid'] ?? '').toString().trim();
    final String uuid = rawUuid.isNotEmpty ? rawUuid : callUuid(callId);
    final String channelName = (data['channel_name'] ?? '').toString().trim();
    final String callerNameRaw =
        (data['caller_name'] ?? data['student_name'] ?? 'طالب').toString().trim();
    final String callerName = callerNameRaw.isNotEmpty ? callerNameRaw : 'طالب';
    final String callerIdStr =
        (data['caller_id'] ?? data['student_id'] ?? '').toString().trim();
    final String callerAvatar =
        (data['caller_avatar'] ?? data['student_photo'] ?? '').toString().trim();

    if (await _hasActiveCallKitEntry(callId: callId, uuid: uuid)) {
      debugPrint(
          '⚠️ [CALL_FCM] المكالمة $callId معروضة بالفعل في CallKit — تجاهل التكرار');
      return;
    }

    if (!isBackground) {
      _uuidToCallId[uuid] = callId;
      _uuidToCallId[uuid.toLowerCase()] = callId;
      _uuidToCallId[uuid.toUpperCase()] = callId;
    }

    final String fallbackAvatar =
        'https://ui-avatars.com/api/?name=${Uri.encodeComponent(callerName)}&background=0d9488&color=fff';

    final params = CallKitParams(
      id: uuid,
      nameCaller: callerName,
      appName: 'Wartil',
      avatar: callerAvatar.isNotEmpty ? callerAvatar : fallbackAvatar,
      handle: 'مكالمة واردة',
      type: 0,
      duration: _fcmRingDuration.inMilliseconds,
      missedCallNotification: const NotificationParams(
        showNotification: true,
        isShowCallback: false,
        subtitle: 'مكالمة فائتة من طالب',
        callbackText: 'رد',
      ),
      extra: <String, dynamic>{
        'call_id': callId,
        'call_uuid': uuid,
        'channel_name': channelName,
        'caller_name': callerName,
        if (callerIdStr.isNotEmpty) 'student_id': callerIdStr,
        if (callerIdStr.isNotEmpty) 'caller_id': callerIdStr,
        'source': 'fcm',
      },
      android: const AndroidParams(
        isCustomNotification: false,
        isShowLogo: false,
        ringtonePath: 'system_ringtone_default',
        backgroundColor: '#0d9488',
        backgroundUrl: '',
        actionColor: '#4CAF50',
        textColor: '#ffffff',
        incomingCallNotificationChannelName: 'Incoming Call',
        missedCallNotificationChannelName: 'Missed Call',
        textAccept: 'قبول',
        textDecline: 'رفض',
      ),
      ios: const IOSParams(
        handleType: 'generic',
        supportsVideo: false,
      ),
    );

    await FlutterCallkitIncoming.showCallkitIncoming(params);
    debugPrint('✅ [CALL_FCM] تم تشغيل رنين CallKit للمكالمة $callId (bg=$isBackground)');
  }

  /// إنهاء رنين CallKit وتحديث الحالة عند وصول `call_ended` / `cancel` عبر FCM.
  static Future<void> handleAndroidCallEndedFromFcm(
    Map<String, dynamic> data, {
    bool isBackground = false,
  }) async {
    if (!Platform.isAndroid) return;

    final String callId = (data['call_id'] ?? '').toString().trim();
    final String rawUuid = (data['call_uuid'] ?? '').toString().trim();

    if (callId.isNotEmpty) {
      await markCallEndedInPrefs(callId);
    }

    if (!isBackground && callId.isNotEmpty) {
      markLocallyDismissed(callId);
      final int idInt = int.tryParse(callId) ?? 0;
      if (idInt > 0) {
        _markCallEnded(idInt);
      }
      _dismissInAppDialog();
      if (idInt > 0) {
        onCallEndedByPeer?.call(idInt);
      }
    }

    final Set<String> uuidsToEnd = <String>{};
    if (rawUuid.isNotEmpty) uuidsToEnd.add(rawUuid);
    if (callId.isNotEmpty) uuidsToEnd.add(callUuid(callId));

    try {
      final active = await FlutterCallkitIncoming.activeCalls();
      for (final call in active) {
        final existingId = call.id;
        final existingCallId = (call.extra?['call_id'] ?? '').toString();
        if ((callId.isNotEmpty && existingCallId == callId) ||
            (rawUuid.isNotEmpty &&
                existingId.toLowerCase() == rawUuid.toLowerCase())) {
          if (existingId.isNotEmpty) uuidsToEnd.add(existingId);
        }
      }
    } catch (_) {}

    for (final id in uuidsToEnd) {
      try {
        await FlutterCallkitIncoming.endCall(id);
      } catch (_) {}
      if (!isBackground) {
        _uuidToCallId.remove(id);
      }
    }
  }

  /// معالجة FCM incoming_call في الواجهة الأمامية (Android فقط).
  static Future<void> handleFcmIncomingCall(Map<String, dynamic> data) async {
    if (!Platform.isAndroid) return;
    if (!SharedPreferencesService.isLoggedIn()) return;
    await showAndroidIncomingCallFromFcm(data, isBackground: false);
  }

  /// معالجة FCM call_ended / cancel في الواجهة الأمامية (Android فقط).
  static Future<void> handleFcmCallEnded(Map<String, dynamic> data) async {
    if (!Platform.isAndroid) return;
    await handleAndroidCallEndedFromFcm(data, isBackground: false);
  }

  // ───────────────── 4. الاستماع لقرار المعلم ────────────
  static bool _callPermissionsRequested = false;

  /// يطلب أذونات الإشعارات وشاشة الرنين بعد فتح التطبيق (عند دخول HomeLayout).
  static Future<void> requestCallPermissions() async {
    if (_callPermissionsRequested) return;
    _callPermissionsRequested = true;
    if (Platform.isIOS) {
      await LocalNotificationService.requestPermissions();
      return;
    }
    if (!Platform.isAndroid) return;
    try {
      // أندرويد 13+: إذن الإشعارات
      await FlutterCallkitIncoming.requestNotificationPermission({
        'rationaleMessagePermission':
            'نحتاج إذن الإشعارات لعرض المكالمات الواردة',
        'postNotificationMessageRequired':
            'فعّل الإشعارات من الإعدادات لاستقبال المكالمات',
      });

      // أندرويد 14+: إذن Full-screen intent (يفتح شاشة الإعدادات لو مش ممنوح)
      final canFullScreen =
          await FlutterCallkitIncoming.canUseFullScreenIntent();
      if (canFullScreen != true) {
        await FlutterCallkitIncoming.requestFullIntentPermission();
      }
    } catch (e) {
      debugPrint('⚠️ [CALLKIT] فشل طلب أذونات المكالمات: $e');
    }
  }

  static StreamSubscription<CallEvent?>? _callKitSub;
  static String? _lastAcceptedCallId;
  static DateTime? _lastAcceptTime;

  /// يُستدعى في HomeLayout (وآمن ضد التكرار)
  static void listenToCallEvents(CallApiService api) {
    _callKitSub?.cancel();
    _callKitSub =
        FlutterCallkitIncoming.onEvent.listen((CallEvent? event) async {
      if (event == null) return;

      debugPrint(
          '🔔 [CALLKIT EVENT] class: ${event.runtimeType} | name: ${event.eventName} | details: $event');

      switch (event) {
        // ✅ المعلم ضغط "قبول"
        case CallEventActionCallAccept(:final callKitParams):
          final String callId = _resolveCallId(
            extraCallId: callKitParams.extra?['call_id'],
            uuid: callKitParams.id,
          );
          final String studentName = (callKitParams.nameCaller ??
                  callKitParams.extra?['caller_name'] ??
                  '')
              .toString();
          final String channelName =
              (callKitParams.extra?['channel_name'] ?? '').toString();
          final int studentId = int.tryParse(
                  (callKitParams.extra?['student_id'] ??
                          callKitParams.extra?['caller_id'] ??
                          '')
                      .toString()) ??
              0;

          debugPrint(
              '✅ [CALLKIT] قبول المكالمة: $callId | الطالب: $studentName | قناة: $channelName | studentId: $studentId');
          _dismissInAppDialog();
          await _handleAccept(
            callId: callId,
            uuid: callKitParams.id,
            channelName: channelName,
            studentName: studentName,
            studentId: studentId,
            api: api,
          );
          break;

        // ❌ المعلم ضغط "رفض"
        case CallEventActionCallDecline(:final callKitParams):
          final String callId = _resolveCallId(
            extraCallId: callKitParams.extra?['call_id'],
            uuid: callKitParams.id,
          );

          // Decline ناتج عن إنهاء محلي (call.ended / زر الرفض أو القبول في الديالوج) — مش ضغطة من المعلم
          if (_isLocallyDismissed(callId)) {
            debugPrint(
                '⚠️ [CALLKIT] تجاهل Decline: ناتج عن إنهاء محلي للمكالمة $callId (مش قرار المعلم)');
            _uuidToCallId.remove(callKitParams.id);
            return;
          }

          // إذا تم قبول هذه المكالمة للتو (مثلاً عبر الديالوج داخل التطبيق ثم استُدعي endAllCalls)،
          // فلا نرسل endCall للخادم حتى لا تُرفض المكالمة عند الطالب!
          if (_lastAcceptedCallId == callId &&
              _lastAcceptTime != null &&
              DateTime.now().difference(_lastAcceptTime!).inSeconds < 15) {
            debugPrint(
                '⚠️ [CALLKIT] تم تجاهل حدث الرفض لأن المكالمة $callId قُبلت للتو');
            return;
          }

          // حماية من الإغلاق التلقائي الخاطئ (مثل خطأ عتاد الصوت في Simulator):
          // لو جاء حدث الرفض خلال أقل من 1.5 ثانية من ظهور المكالمة، فهو صادر عن النظام وليس المعلم
          final elapsed = _lastIncomingCallTime != null
              ? DateTime.now().difference(_lastIncomingCallTime!).inMilliseconds
              : 99999;
          if (elapsed < 1500) {
            debugPrint(
                '⚠️ [CALLKIT] تم تجاهل رفض المكالمة التلقائي (خلال $elapsed ms — إغلاق من النظام أو محاكي)');
            return;
          }

          if (callId.isEmpty) {
            return;
          }
          debugPrint('❌ [CALLKIT] المعلم ضغط رفض: $callId');
          _dismissInAppDialog();
          await _endCallOnServer(api, callId, source: 'decline');
          _uuidToCallId.remove(callKitParams.id);
          break;

        // 📴 المعلم أنهى المكالمة من شاشة CallKit (في الخلفية أو شاشة القفل)
        case CallEventActionCallEnded(:final callKitParams):
          String callId = _resolveCallId(
            extraCallId: callKitParams.extra?['call_id'],
            uuid: callKitParams.id,
          );
          if (callId.isEmpty && activeCallId != null) {
            callId = activeCallId.toString();
          }

          if (_isLocallyDismissed(callId)) {
            debugPrint(
                '⚠️ [CALLKIT] تجاهل Ended: ناتج عن إنهاء محلي للمكالمة $callId');
            _uuidToCallId.remove(callKitParams.id);
            break;
          }

          debugPrint('📴 [CALLKIT] المعلم أنهى المكالمة من CallKit: $callId');
          _dismissInAppDialog();

          if (activeCallCubit != null &&
              (callId.isEmpty ||
                  activeCallCubit!.callId?.toString() == callId)) {
            await activeCallCubit!.endCall(notifyExternalEnd: true);
          } else if (callId.isNotEmpty) {
            await getIt<AgoraService>().leaveChannel();
            await _endCallOnServer(api, callId, source: 'callkit_ended');
          }
          _uuidToCallId.remove(callKitParams.id);
          break;

        // ⏱️ انتهى وقت الرنين (30 ثانية) بدون رد
        // الـ id هنا هو UUID بتاع CallKit، مش رقم المكالمة — نحوّله من الخريطة.
        case CallEventActionCallTimeout(:final id):
          final String callId = _resolveCallId(uuid: id);

          if (_lastAcceptedCallId != null &&
              _lastAcceptTime != null &&
              DateTime.now().difference(_lastAcceptTime!).inSeconds < 15 &&
              (callId == _lastAcceptedCallId ||
                  id == _lastAcceptedCallId ||
                  id == callUuid(_lastAcceptedCallId!))) {
            debugPrint(
                '⚠️ [CALLKIT] تم تجاهل انتهاء الوقت لأن المكالمة قُبلت للتو');
            return;
          }
          // ما نبعتش /end: السيرفر بيعلّمها missed بعد 35ث (و/end من المعلم بيعلّمها rejected = الطالب يشوف "رفض")
          debugPrint(
              '⏱️ [CALLKIT] انتهى وقت الرنين: uuid=$id → callId=$callId — السيرفر هيعلّمها missed');
          _dismissInAppDialog();
          if (callId.isNotEmpty) markLocallyDismissed(callId);
          _uuidToCallId.remove(id);
          break;

        // 📲 تم تحديث VoIP PushKit token على iOS → نرفعه فوراً للسيرفر
        case CallEventActionDidUpdateDevicePushTokenVoip():
          getIt<CallService>().syncIosVoipToken(api);
          break;

        default:
          debugPrint('ℹ️ [CALLKIT] حدث غير معالج: ${event.eventName}');
          break;
      }
    });

    // 🔄 iOS Cold-Start: لو التطبيق كان مغلقاً تماماً والمعلم ضغط "قبول" من CallKit،
    // قد يكون حدث Accept أُطلق قبل اشتراك onEvent — نفحص activeCalls للتحقق.
    _checkAcceptedCallOnStartup(api);
  }

  static Future<void> _checkAcceptedCallOnStartup(CallApiService api) async {
    try {
      final activeCalls = await FlutterCallkitIncoming.activeCalls();
      for (final call in activeCalls) {
        if (call.isAccepted == true) {
          final String callId = _resolveCallId(
            extraCallId: call.extra?['call_id'],
            uuid: call.id,
          );
          if (callId.isEmpty) continue;
          if (await isCallEndedInPrefs(callId)) {
            if (call.id.isNotEmpty) {
              await FlutterCallkitIncoming.endCall(call.id);
            }
            continue;
          }
          final String studentName = (call.nameCaller ??
                  call.extra?['caller_name'] ??
                  'طالب')
              .toString();
          final String channelName =
              (call.extra?['channel_name'] ?? '').toString();
          final int studentId = int.tryParse(
                  (call.extra?['student_id'] ??
                          call.extra?['caller_id'] ??
                          '')
                      .toString()) ??
              0;
          debugPrint(
              '🚀 [CALLKIT] استرجاع مكالمة مقبولة عند فتح التطبيق: callId=$callId');
          await _handleAccept(
            callId: callId,
            uuid: call.id,
            channelName: channelName,
            studentName: studentName,
            studentId: studentId,
            api: api,
          );
          break;
        }
      }
    } catch (e) {
      debugPrint('⚠️ [CALLKIT] _checkAcceptedCallOnStartup error: $e');
    }
  }

  // ───────────────── 5. معالجة القبول ────────────────────
  static Future<void> _handleAccept({
    required String callId,
    String? uuid,
    required String channelName,
    required String studentName,
    int? studentId,
    required CallApiService api,
  }) async {
    final now = DateTime.now();
    if (_lastAcceptedCallId == callId &&
        _lastAcceptTime != null &&
        now.difference(_lastAcceptTime!).inSeconds < 5) {
      debugPrint('⚠️ [CALLKIT] تجاهل قبول مكرر للمكالمة: $callId');
      return;
    }
    _lastAcceptedCallId = callId;
    _lastAcceptTime = now;

    _dismissInAppDialog();
    // على Android نقفل شاشة رنين CallKit، أما على iOS فـ CallKit يدير جلسة الصوت وشريط المكالمة
    if (!Platform.isIOS) {
      markLocallyDismissed(callId);
      await FlutterCallkitIncoming.endCall(callUuid(callId));
      if (uuid != null && uuid.isNotEmpty && uuid != callUuid(callId)) {
        await FlutterCallkitIncoming.endCall(uuid);
      }
    }

    final int id = int.tryParse(callId) ?? 0;
    if (id == 0) {
      debugPrint('❌ [CALLKIT] callId غير صالح: "$callId"');
      return;
    }

    // المكالمة انتهت (call.ended) قبل ما المعلم يقبل → لا /join ولا شاشة مكالمة
    if (wasCallRecentlyEnded(id) || await isCallEndedInPrefs(callId)) {
      debugPrint('⚠️ [CALLKIT] المكالمة $id انتهت قبل القبول — تجاهل');
      final ctx = navigatorKey.currentContext;
      if (ctx != null && ctx.mounted) {
        ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
          const SnackBar(
            content: Text('المكالمة انتهت قبل الانضمام'),
            backgroundColor: Colors.orange,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    // بدء /join والانضمام لـ Agora فوراً حتى لو الهاتف مقفول أو التطبيق في الخلفية
    // لأن Flutter لا يبني CallScreen (BlocProvider.create) إلا عند فتح الواجهة
    if (_pendingCallCubit != null && _pendingCallCubitId != id) {
      try {
        await _pendingCallCubit?.close();
      } catch (_) {}
      _pendingCallCubit = null;
      _pendingCallCubitId = null;
    }
    if (_pendingCallCubit == null) {
      final cubit = getIt<CallCubit>();
      _pendingCallCubit = cubit;
      _pendingCallCubitId = id;
      unawaited(cubit.joinAndStartCall(id, studentId: studentId));
    }

    // انتظر حتى يصبح الـ Navigator جاهزاً
    int retryCount = 0;
    while (navigatorKey.currentState == null && retryCount < 50) {
      await Future.delayed(const Duration(milliseconds: 100));
      retryCount++;
    }

    if (navigatorKey.currentState == null) {
      debugPrint('❌ [NAV] فشل الوصول للـ Navigator حتى بعد الانتظار!');
      return;
    }

    // الانتقال فوراً لـ CallScreen — يتبنّى نفس الـ CallCubit النشط فور بناء الشاشة
    debugPrint('🚀 [NAV] الانتقال الفوري لـ CallScreen للطالب "$studentName"...');
    navigatorKey.currentState?.pushNamed(
      Routes.call,
      arguments: {
        'token': '',
        'channelName': channelName,
        'uid': 0,
        'studentName': studentName,
        'callId': id,
        'studentId': studentId,
        'hasPreloadedToken': false,
        'reportableType': 'call',
      },
    );
  }

  // ───────────────── 6. مزامنة VoIP Token على iOS ────────
  String? _lastSyncedVoipToken;

  /// يجلب VoIP PushKit token على iOS ويرفعه للسيرفر مرة واحدة لكل جلسة/تغيير
  Future<void> syncIosVoipToken(CallApiService api, {bool force = false}) async {
    if (!Platform.isIOS) return;
    try {
      final dynamic raw = await FlutterCallkitIncoming.getDevicePushTokenVoIP();
      final String token = (raw?.toString() ?? '').trim();
      if (token.isEmpty) {
        return;
      }
      if (!force && token == _lastSyncedVoipToken) return;

      final String env = kDebugMode ? 'sandbox' : 'production';
      final ok = await api.registerVoipToken(
        voipToken: token,
        environment: env,
      );
      if (ok) {
        _lastSyncedVoipToken = token;
        debugPrint('✅ [VOIP] Synced iOS VoIP token ($env)');
      }
    } catch (e) {
      debugPrint('⚠️ [VOIP] Failed to sync iOS VoIP token: $e');
    }
  }

  /// يحذف VoIP token من السيرفر عند تسجيل الخروج
  Future<void> unregisterVoipToken(CallApiService api) async {
    if (!Platform.isIOS) return;
    try {
      await api.deleteVoipToken(voipToken: _lastSyncedVoipToken);
      _lastSyncedVoipToken = null;
      debugPrint('✅ [VOIP] Unregistered iOS VoIP token');
    } catch (e) {
      debugPrint('⚠️ [VOIP] Failed to unregister iOS VoIP token: $e');
    }
  }

  // ───────────────── 7. قطع الاتصال عند الخروج ────────────
  Future<void> dispose() async {
    // ── إيقاف Foreground Service ──
    await CallKeepaliveService.stop();

    try {
      final pusher = await _pusher;
      await pusher.disconnect().timeout(
            const Duration(seconds: 2),
            onTimeout: () =>
                debugPrint('⚠️ [PUSHER] Disconnect timeout in dispose'),
          );
      _isInitialized = false;
      _currentTeacherId = null;
      debugPrint('🔌 [PUSHER] تم قطع الاتصال');
    } catch (e) {
      debugPrint('⚠️ [PUSHER] خطأ عند قطع الاتصال: $e');
    }
  }
}
