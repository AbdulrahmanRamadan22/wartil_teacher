import 'package:waratel_app/core/networking/base_repository.dart';
import '../api/notifications_api.dart';
import '../models/notifications_model.dart';

class NotificationsRepo extends BaseRepository {
  final NotificationsApi _api;

  NotificationsRepo(this._api);

  Future<NotificationsResponse> getNotifications({
    int page = 1,
    int perPage = 15,
    bool unreadOnly = false,
  }) async {
    return handleApiCall(
      () => _api.getNotifications(
        page: page,
        perPage: perPage,
        unreadOnly: unreadOnly,
      ),
    );
  }

  Future<void> markOneAsRead(String notificationId) async {
    await handleApiCall(() => _api.markOneAsRead(notificationId));
  }

  Future<void> markAsRead() async {
    await handleApiCall(() => _api.markAsRead());
  }

  Future<DeleteNotificationResponse> deleteNotification(
      String notificationId) async {
    return handleApiCall(() => _api.deleteNotification({
          'notification_id': notificationId,
        }));
  }

  Future<dynamic> deleteAllNotifications() async {
    return handleApiCall(() => _api.deleteAllNotifications());
  }
}
