import 'package:dio/dio.dart';
import 'package:waratel_app/core/networking/api_constants.dart';
import '../models/notifications_model.dart';

class NotificationsApi {
  final Dio _dio;

  NotificationsApi(this._dio);

  Future<NotificationsResponse> getNotifications({
    int page = 1,
    int perPage = 15,
    bool unreadOnly = false,
  }) async {
    final response = await _dio.get(
      ApiConstants.v1Notifications,
      queryParameters: <String, dynamic>{
        'page': page,
        'per_page': perPage,
        'unread_only': unreadOnly ? 1 : 0,
      },
    );
    return NotificationsResponse.fromJson(_asMap(response.data));
  }

  Future<dynamic> markOneAsRead(String notificationId) async {
    final encodedId = Uri.encodeComponent(notificationId);
    final response = await _dio.post(
      ApiConstants.v1NotificationRead(encodedId),
    );
    return response.data;
  }

  Future<dynamic> markAsRead() async {
    final response = await _dio.post(ApiConstants.v1NotificationsReadAll);
    return response.data;
  }

  Future<DeleteNotificationResponse> deleteNotification(
    Map<String, dynamic> body,
  ) async {
    final response = await _dio.post(
      ApiConstants.notificationsDelete,
      data: body,
    );
    return DeleteNotificationResponse.fromJson(_asMap(response.data));
  }

  Future<dynamic> deleteAllNotifications() async {
    final response = await _dio.post(ApiConstants.notificationsDeleteAll);
    return response.data;
  }

  Map<String, dynamic> _asMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    return <String, dynamic>{};
  }
}
