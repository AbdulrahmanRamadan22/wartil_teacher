import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:waratel_app/core/call/call_service.dart';
import 'package:waratel_app/core/di/dependency_injection.dart';
import 'package:waratel_app/core/routing/routers.dart';
import 'package:waratel_app/features/ads/logic/cubit/ads_cubit.dart';
import 'package:waratel_app/features/bookings/logic/cubit/bookings_cubit.dart';
import 'package:waratel_app/features/home/logic/cubit/home_cubit.dart';
import 'package:waratel_app/features/notifications/data/models/notifications_model.dart';
import 'package:waratel_app/features/notifications/logic/cubit/notifications_cubit.dart';
import 'package:waratel_app/features/profile/logic/cubit/profile_cubit.dart';

/// منسّق التوجيه والربط العميق (Deep Linking) عند الضغط على أي إشعار
/// سواء من Push خارج التطبيق / شريط النظام أو من قائمة الإشعارات داخل التطبيق.
class NotificationNavigationHelper {
  NotificationNavigationHelper._();

  /// Triggers incremented when notifications require mounted tabs to reload.
  static final ValueNotifier<int> maqraaRefreshTrigger = ValueNotifier<int>(0);
  static final ValueNotifier<int> walletRefreshTrigger = ValueNotifier<int>(0);

  /// Set true while HomeLayout is alive in the widget tree.
  static bool isHomeMounted = false;

  static Map<String, dynamic>? _pendingTapData;
  static bool _pendingMarkRead = true;

  static bool get hasPendingTap => _pendingTapData != null;

  static void setPendingTap(
    Map<String, dynamic> data, {
    bool markRead = true,
  }) {
    _pendingTapData = Map<String, dynamic>.from(data);
    _pendingMarkRead = markRead;
  }

  /// فك تشفير String payload من LocalNotificationService بأمان
  static Map<String, dynamic> decodePayloadString(String? rawPayload) {
    if (rawPayload == null || rawPayload.trim().isEmpty) {
      return const <String, dynamic>{};
    }
    try {
      final decoded = jsonDecode(rawPayload);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return <String, dynamic>{'type': 'general', 'message': rawPayload};
  }

  /// استدعاء مباشر من LocalNotificationService عند النقر على إشعار محلي
  static Future<void> handleSerializedPayload(String? rawPayload) async {
    final data = decodePayloadString(rawPayload);
    if (data.isEmpty) return;
    await handleNotificationTap(data);
  }

  /// استهلاك أي ضغطة إشعار معلّقة فور وصول المستخدم إلى HomeLayout.
  static Future<void> consumePendingTap() async {
    final data = _pendingTapData;
    if (data == null || !isHomeMounted) return;
    final markRead = _pendingMarkRead;
    _pendingTapData = null;
    await handleNotificationTap(data, markRead: markRead);
  }

  /// التنقل الذكي بناءً على بيانات الإشعار (`type` و `action_url` و `notification_id`).
  static Future<void> handleNotificationTap(
    Map<String, dynamic> rawData, {
    bool markRead = true,
    bool fromNotificationsScreen = false,
  }) async {
    final data = Map<String, dynamic>.from(rawData);
    final String type = (data['type'] ?? '').toString().trim().toLowerCase();

    // إشعارات المكالمات تُعالج عبر CallKit / CallService وليس عبر شاشة الإشعارات
    if (type == 'incoming_call' ||
        type == 'incoming.call' ||
        type == 'call_ended' ||
        type == 'call.ended' ||
        type == 'call.cancelled') {
      return;
    }

    // تعليم الإشعار كمقروء إن وُجد معرفه
    if (markRead) {
      final String? notificationId = _extractNotificationId(data);
      if (notificationId != null && notificationId.isNotEmpty) {
        unawaited(_markOneAsReadSafe(notificationId));
      }
    }

    // إذا لم يكن التطبيق قد دخل HomeLayout بعد، خزّن الضغطة للتنفيذ فور الدخول
    if (!isHomeMounted || navigatorKey.currentState == null) {
      setPendingTap(data, markRead: false);
      return;
    }

    final String actionUrl = (data['action_url'] ?? '').toString().trim();
    if (actionUrl.isNotEmpty) {
      final handled = await _handleActionUrl(
        actionUrl,
        fromNotificationsScreen: fromNotificationsScreen,
      );
      if (handled) return;
    }

    // توجيه بناءً على نوع الإشعار
    if (_isBookingType(type)) {
      _switchHomeTab(2);
      unawaited(_safeReloadBookings());
      return;
    }

    if (_isMaqraaType(type)) {
      _switchHomeTab(3);
      maqraaRefreshTrigger.value++;
      return;
    }

    if (_isWalletType(type)) {
      _switchHomeTab(4);
      walletRefreshTrigger.value++;
      return;
    }

    if (_isScheduleType(type)) {
      _switchHomeTab(1);
      return;
    }

    if (_isStatisticsType(type)) {
      _openStatisticsScreen();
      return;
    }

    if (_isAdType(type)) {
      _switchHomeTab(0);
      unawaited(_safeReloadAds());
      return;
    }

    if (_isProfileType(type)) {
      _switchHomeTab(0);
      unawaited(_safeReloadProfile());
      return;
    }

    // إشعار عام / admin_broadcast بدون رابط خارجي:
    if (fromNotificationsScreen) {
      _showBroadcastDetailsDialog(data);
    } else {
      navigatorKey.currentState?.pushNamed(Routes.notifications);
    }
  }

  /// استدعاء من عنصر داخل شاشة الإشعارات نفسها.
  static Future<void> handleInAppNotificationItemTap(
    NotificationModel notification,
  ) async {
    final Map<String, dynamic> map = <String, dynamic>{
      'notification_id': notification.id,
      'id': notification.id,
      'type': notification.type,
      'title': notification.title,
      'message': notification.message,
      'body': notification.message,
      'created_at': notification.createdAt,
      if (notification.actionUrl != null && notification.actionUrl!.isNotEmpty)
        'action_url': notification.actionUrl,
      if (notification.payload is Map)
        ...Map<String, dynamic>.from(notification.payload as Map),
    };

    if (!notification.isRead) {
      unawaited(_markOneAsReadSafe(notification.id));
    }

    await handleNotificationTap(
      map,
      markRead: false,
      fromNotificationsScreen: true,
    );
  }

  static String? _extractNotificationId(Map<String, dynamic> data) {
    final raw = data['notification_id'] ?? data['id'];
    if (raw == null) return null;
    final str = raw.toString().trim();
    return str.isEmpty ? null : str;
  }

  static Future<void> _markOneAsReadSafe(String id) async {
    try {
      await getIt<NotificationsCubit>().markOneAsRead(id);
    } catch (e) {
      debugPrint('⚠️ [NOTIF_NAV] markOneAsRead error: $e');
    }
  }

  static void _switchHomeTab(int index) {
    try {
      getIt<HomeCubit>().changeBottomNav(index);
    } catch (e) {
      debugPrint('⚠️ [NOTIF_NAV] changeBottomNav error: $e');
    }
    try {
      navigatorKey.currentState?.popUntil((route) => route.isFirst);
    } catch (_) {}
  }

  static Future<void> _safeReloadBookings() async {
    try {
      await getIt<BookingsCubit>().loadBookings();
    } catch (_) {}
    try {
      await getIt<HomeCubit>().loadSoon();
    } catch (_) {}
  }

  static Future<void> _safeReloadProfile() async {
    try {
      await getIt<ProfileCubit>().getProfile();
    } catch (_) {}
  }

  static Future<void> _safeReloadAds() async {
    try {
      await getIt<AdsCubit>().getAds();
    } catch (_) {}
  }

  static void _openStatisticsScreen() {
    try {
      navigatorKey.currentState?.pushNamed(Routes.statistics);
    } catch (e) {
      debugPrint('⚠️ [NOTIF_NAV] openStatisticsScreen error: $e');
    }
  }

  static bool _isBookingType(String type) {
    return type.startsWith('booking') ||
        type == 'session_reminder' ||
        type == 'new_booking' ||
        type == 'scheduled_call';
  }

  static bool _isMaqraaType(String type) {
    return type.startsWith('maqraa') ||
        type.startsWith('session_') ||
        type.contains('group_session');
  }

  static bool _isWalletType(String type) {
    return type.startsWith('withdrawal') ||
        type.startsWith('wallet') ||
        type.startsWith('payment') ||
        type == 'gift_received' ||
        type == 'low_balance' ||
        type == 'earning_added' ||
        type == 'salary_transferred';
  }

  static bool _isScheduleType(String type) {
    return type.startsWith('schedule') || type.startsWith('slot');
  }

  static bool _isStatisticsType(String type) {
    return type == 'missed_call' ||
        type == 'new_rating' ||
        type == 'new_report' ||
        type.startsWith('rating') ||
        type.startsWith('report');
  }

  static bool _isAdType(String type) {
    return type == 'new_ad' || type.startsWith('ad_');
  }

  static bool _isProfileType(String type) {
    return type.startsWith('teacher') ||
        type.startsWith('profile') ||
        type == 'account_verified';
  }

  static Future<bool> _handleActionUrl(
    String rawUrl, {
    required bool fromNotificationsScreen,
  }) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return false;

    if (uri.scheme == 'http' || uri.scheme == 'https') {
      try {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return true;
      } catch (e) {
        debugPrint('⚠️ [NOTIF_NAV] launchUrl error: $e');
        return false;
      }
    }

    if (uri.scheme == 'wartil') {
      final target =
          '${uri.host}${uri.path}'.toLowerCase().replaceAll('/', ' ').trim();
      if (target.contains('booking')) {
        _switchHomeTab(2);
        unawaited(_safeReloadBookings());
        return true;
      }
      if (target.contains('maqraa') || target.contains('session')) {
        _switchHomeTab(3);
        maqraaRefreshTrigger.value++;
        return true;
      }
      if (target.contains('wallet') ||
          target.contains('withdrawal') ||
          target.contains('finance')) {
        _switchHomeTab(4);
        walletRefreshTrigger.value++;
        return true;
      }
      if (target.contains('schedule') || target.contains('slot')) {
        _switchHomeTab(1);
        return true;
      }
      if (target.contains('call') ||
          target.contains('rating') ||
          target.contains('report') ||
          target.contains('stat')) {
        _openStatisticsScreen();
        return true;
      }
      if (target.contains('ad')) {
        _switchHomeTab(0);
        unawaited(_safeReloadAds());
        return true;
      }
      if (target.contains('profile') || target.contains('home')) {
        _switchHomeTab(0);
        unawaited(_safeReloadProfile());
        return true;
      }
      if (target.contains('notification')) {
        if (!fromNotificationsScreen) {
          navigatorKey.currentState?.pushNamed(Routes.notifications);
        }
        return true;
      }
    }

    return false;
  }

  static void _showBroadcastDetailsDialog(Map<String, dynamic> data) {
    final ctx = navigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    final String title =
        (data['title'] ?? 'إشعار إداري').toString().trim();
    final String body =
        (data['message'] ?? data['body'] ?? '').toString().trim();
    final String createdAt = (data['created_at'] ?? '').toString().trim();

    showDialog<void>(
      context: ctx,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          title.isNotEmpty ? title : 'إشعار',
          style: const TextStyle(
            fontFamily: 'Cairo',
            fontWeight: FontWeight.bold,
            fontSize: 16,
          ),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (body.isNotEmpty)
                Text(
                  body,
                  style: const TextStyle(
                    fontFamily: 'Cairo',
                    fontSize: 14,
                    height: 1.6,
                  ),
                ),
              if (createdAt.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  createdAt,
                  style: TextStyle(
                    fontFamily: 'Cairo',
                    fontSize: 12,
                    color: Colors.grey.shade600,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text(
              'إغلاق',
              style: TextStyle(
                fontFamily: 'Cairo',
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
