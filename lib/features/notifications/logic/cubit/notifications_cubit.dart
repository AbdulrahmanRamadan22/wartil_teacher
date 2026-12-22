import 'package:flutter_bloc/flutter_bloc.dart';
import '../../data/repos/notifications_repo.dart';
import '../../data/models/notifications_model.dart';
import 'notifications_state.dart';

class NotificationsCubit extends Cubit<NotificationsState> {
  final NotificationsRepo _repo;

  NotificationsCubit(this._repo) : super(NotificationsInitial());

  int unreadCount = 0;

  Future<void> loadNotifications({int page = 1}) async {
    try {
      if (state is! NotificationsLoaded) {
        emit(NotificationsLoading());
      }

      final response = await _repo.getNotifications(page: page);
      if (response.status) {
        unreadCount = response.data.unreadCount;
        emit(NotificationsLoaded(
          response.data.notifications.data,
          unreadCount,
        ));
      } else {
        emit(NotificationsError(response.message));
      }
    } catch (e) {
      emit(NotificationsError(e.toString()));
    }
  }

  Future<void> markOneAsRead(String notificationId) async {
    if (notificationId.trim().isEmpty) return;

    // Optimistic local update
    if (state is NotificationsLoaded) {
      final currentState = state as NotificationsLoaded;
      bool changed = false;
      final updatedList = currentState.notifications.map((item) {
        if (item.id == notificationId && !item.isRead) {
          changed = true;
          return item.copyWith(isRead: true);
        }
        return item;
      }).toList();

      if (changed) {
        unreadCount = unreadCount > 0 ? unreadCount - 1 : 0;
        emit(NotificationsLoaded(updatedList, unreadCount));
      }
    } else if (unreadCount > 0) {
      unreadCount = unreadCount - 1;
    }

    try {
      await _repo.markOneAsRead(notificationId);
    } catch (_) {
      // Keep optimistic state silently; next refresh syncs with server
    }
  }

  Future<void> markAsRead() async {
    try {
      await _repo.markAsRead();
      unreadCount = 0;
      if (state is NotificationsLoaded) {
        final currentState = state as NotificationsLoaded;
        final updatedList = currentState.notifications
            .map((item) => item.copyWith(isRead: true))
            .toList();
        emit(NotificationsLoaded(updatedList, 0));
      }
    } catch (_) {
      // Keep current state
    }
  }

  Future<bool> deleteNotification(String notificationId) async {
    try {
      final response = await _repo.deleteNotification(notificationId);
      if (response.status) {
        if (response.data?.unreadCount != null) {
          unreadCount = response.data!.unreadCount!;
        }
        if (state is NotificationsLoaded) {
          final currentState = state as NotificationsLoaded;
          final updatedList = currentState.notifications
              .where((item) => item.id != notificationId)
              .toList();
          emit(NotificationsLoaded(updatedList, unreadCount));
        }
        return true;
      }
      return false;
    } catch (e) {
      return false;
    }
  }

  Future<bool> deleteAllNotifications() async {
    try {
      await _repo.deleteAllNotifications();
      unreadCount = 0;
      if (state is NotificationsLoaded) {
        emit(NotificationsLoaded(const [], 0));
      }
      return true;
    } catch (e) {
      return false;
    }
  }

  void addRealTimeNotification(Map<String, dynamic> data) {
    unreadCount++;
    if (state is NotificationsLoaded) {
      final currentState = state as NotificationsLoaded;

      final String id = data['id']?.toString() ??
          DateTime.now().millisecondsSinceEpoch.toString();
      final String title = data['title']?.toString() ?? 'إشعار جديد';
      final String message =
          (data['message'] ?? data['body'] ?? '').toString();
      final String type = data['type']?.toString() ?? 'admin_broadcast';
      final dynamic payload = data['payload'] ?? data['data'];

      final newNotification = NotificationModel(
        id: id,
        title: title,
        message: message,
        type: type,
        payload: payload,
        isRead: false,
        createdAt: 'الآن',
        date: DateTime.now().toString().split(' ').first,
        time: '${DateTime.now().hour}:${DateTime.now().minute}',
        actionUrl: data['action_url']?.toString(),
        imageUrl: data['image_url']?.toString(),
      );

      final updatedList = [newNotification, ...currentState.notifications];
      emit(NotificationsLoaded(updatedList, unreadCount));
    } else {
      loadNotifications();
    }
  }
}
