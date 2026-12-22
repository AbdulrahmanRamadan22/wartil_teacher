class NotificationsResponse {
  final bool status;
  final String message;
  final NotificationsData data;

  NotificationsResponse({
    required this.status,
    required this.message,
    required this.data,
  });

  factory NotificationsResponse.fromJson(Map<String, dynamic> json) {
    final dynamic rawData = json['data'];
    final Map<String, dynamic> dataMap = rawData is Map<String, dynamic>
        ? rawData
        : (rawData is Map
            ? Map<String, dynamic>.from(rawData)
            : <String, dynamic>{});

    // بعض استجابات v1 قد تضع pagination في الجذر بجانب data.notifications
    if (!dataMap.containsKey('pagination') && json['pagination'] is Map) {
      dataMap['pagination'] = json['pagination'];
    }

    return NotificationsResponse(
      status: _parseBool(json['status'], defaultValue: true),
      message: (json['message'] ?? '').toString(),
      data: NotificationsData.fromJson(dataMap),
    );
  }
}

class NotificationsData {
  final int unreadCount;
  final NotificationsPagination notifications;

  NotificationsData({
    required this.unreadCount,
    required this.notifications,
  });

  factory NotificationsData.fromJson(Map<String, dynamic> json) {
    final int unread = _parseInt(json['unread_count']);
    final dynamic rawNotifs = json['notifications'];
    final dynamic rawPagination = json['pagination'];

    // الشكل الجديد v1: data.notifications عبارة عن List و data.pagination اختياري
    if (rawNotifs is List) {
      final items = rawNotifs
          .whereType<Map>()
          .map((e) => NotificationModel.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final Map<String, dynamic> pageMap = rawPagination is Map
          ? Map<String, dynamic>.from(rawPagination)
          : <String, dynamic>{};
      return NotificationsData(
        unreadCount: unread,
        notifications: NotificationsPagination(
          currentPage: _parseInt(pageMap['current_page'], defaultValue: 1),
          data: items,
          lastPage: _parseInt(pageMap['last_page'], defaultValue: 1),
          total: _parseInt(pageMap['total'], defaultValue: items.length),
        ),
      );
    }

    // الشكل القديم: data.notifications كائن Paginator يحتوي data[]
    if (rawNotifs is Map) {
      return NotificationsData(
        unreadCount: unread,
        notifications: NotificationsPagination.fromJson(
          Map<String, dynamic>.from(rawNotifs),
        ),
      );
    }

    // احتياطي إذا رجعت data.data[] مباشرة
    if (json['data'] is List) {
      final items = (json['data'] as List)
          .whereType<Map>()
          .map((e) => NotificationModel.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      return NotificationsData(
        unreadCount: unread,
        notifications: NotificationsPagination(
          currentPage: _parseInt(json['current_page'], defaultValue: 1),
          data: items,
          lastPage: _parseInt(json['last_page'], defaultValue: 1),
          total: _parseInt(json['total'], defaultValue: items.length),
        ),
      );
    }

    return NotificationsData(
      unreadCount: unread,
      notifications: NotificationsPagination(
        currentPage: 1,
        data: const [],
        lastPage: 1,
        total: 0,
      ),
    );
  }
}

class NotificationsPagination {
  final int currentPage;
  final List<NotificationModel> data;
  final int lastPage;
  final int total;

  NotificationsPagination({
    required this.currentPage,
    required this.data,
    required this.lastPage,
    required this.total,
  });

  factory NotificationsPagination.fromJson(Map<String, dynamic> json) {
    final rawList = json['data'];
    final items = rawList is List
        ? rawList
            .whereType<Map>()
            .map((e) => NotificationModel.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <NotificationModel>[];

    return NotificationsPagination(
      currentPage: _parseInt(json['current_page'], defaultValue: 1),
      data: items,
      lastPage: _parseInt(json['last_page'], defaultValue: 1),
      total: _parseInt(json['total'], defaultValue: items.length),
    );
  }
}

class NotificationModel {
  final String id;
  final String title;
  final String message;
  final String type;
  final dynamic payload;
  final bool isRead;
  final String createdAt;
  final String date;
  final String time;
  final String? actionUrl;
  final String? imageUrl;

  NotificationModel({
    required this.id,
    required this.title,
    required this.message,
    required this.type,
    this.payload,
    required this.isRead,
    required this.createdAt,
    required this.date,
    required this.time,
    this.actionUrl,
    this.imageUrl,
  });

  NotificationModel copyWith({
    bool? isRead,
  }) {
    return NotificationModel(
      id: id,
      title: title,
      message: message,
      type: type,
      payload: payload,
      isRead: isRead ?? this.isRead,
      createdAt: createdAt,
      date: date,
      time: time,
      actionUrl: actionUrl,
      imageUrl: imageUrl,
    );
  }

  factory NotificationModel.fromJson(Map<String, dynamic> json) {
    final dynamic payload = json['payload'] ?? json['data'];
    final Map<String, dynamic>? payloadMap = payload is Map
        ? Map<String, dynamic>.from(payload)
        : null;

    final String createdAt = (json['created_at_human'] ??
            json['created_at'] ??
            json['time_ago'] ??
            '')
        .toString();

    String date = (json['date'] ?? '').toString();
    String time = (json['time'] ?? '').toString();
    if ((date.isEmpty || time.isEmpty) && createdAt.contains('T')) {
      final parsed = DateTime.tryParse(createdAt)?.toLocal();
      if (parsed != null) {
        if (date.isEmpty) {
          date =
              '${parsed.year}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}';
        }
        if (time.isEmpty) {
          time =
              '${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}';
        }
      }
    }

    final bool read = json.containsKey('is_read')
        ? _parseBool(json['is_read'])
        : (json['read_at'] != null &&
            json['read_at'].toString().trim().isNotEmpty);

    final String? actionUrl = _nullableString(
      json['action_url'] ?? payloadMap?['action_url'],
    );
    final String? imageUrl = _nullableString(
      json['image_url'] ?? json['image'] ?? payloadMap?['image_url'],
    );

    return NotificationModel(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      message: (json['message'] ?? json['body'] ?? '').toString(),
      type: (json['type'] ?? 'general').toString(),
      payload: payload,
      isRead: read,
      createdAt: createdAt,
      date: date,
      time: time,
      actionUrl: actionUrl,
      imageUrl: imageUrl,
    );
  }
}

class DeleteNotificationResponse {
  final bool status;
  final String message;
  final DeleteNotificationData? data;

  DeleteNotificationResponse({
    required this.status,
    required this.message,
    this.data,
  });

  factory DeleteNotificationResponse.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    return DeleteNotificationResponse(
      status: _parseBool(json['status'], defaultValue: true),
      message: (json['message'] ?? '').toString(),
      data: rawData is Map
          ? DeleteNotificationData.fromJson(Map<String, dynamic>.from(rawData))
          : null,
    );
  }
}

class DeleteNotificationData {
  final int? unreadCount;

  DeleteNotificationData({this.unreadCount});

  factory DeleteNotificationData.fromJson(Map<String, dynamic> json) {
    return DeleteNotificationData(
      unreadCount:
          json['unread_count'] == null ? null : _parseInt(json['unread_count']),
    );
  }
}

bool _parseBool(dynamic value, {bool defaultValue = false}) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final v = value.trim().toLowerCase();
    if (v == 'true' || v == '1' || v == 'yes') return true;
    if (v == 'false' || v == '0' || v == 'no') return false;
  }
  return defaultValue;
}

int _parseInt(dynamic value, {int defaultValue = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? defaultValue;
  return defaultValue;
}

String? _nullableString(dynamic value) {
  if (value == null) return null;
  final str = value.toString().trim();
  return str.isEmpty ? null : str;
}
