import 'package:json_annotation/json_annotation.dart';

part 'session_model.g.dart';

// ─────────────────────────────────────────────
// Response: GET /teacher/sessions/my-sessions
// ─────────────────────────────────────────────

@JsonSerializable(createToJson: false)
class SessionsResponse {
  final bool status;
  final String message;
  final SessionsPaginatedData data;

  SessionsResponse({
    required this.status,
    required this.message,
    required this.data,
  });

  factory SessionsResponse.fromJson(Map<String, dynamic> json) =>
      _$SessionsResponseFromJson(json);
}

@JsonSerializable(createToJson: false)
class SessionsPaginatedData {
  @JsonKey(name: 'data')
  final List<SessionItem> sessions;
  final int? total;

  SessionsPaginatedData({required this.sessions, this.total});

  factory SessionsPaginatedData.fromJson(Map<String, dynamic> json) =>
      _$SessionsPaginatedDataFromJson(json);
}

@JsonSerializable(createToJson: false)
class SessionItem {
  final int id;
  final String title;
  final String? description;

  @JsonKey(name: 'channel_name')
  final String channelName;

  @JsonKey(name: 'start_at')
  final String startAt;

  @JsonKey(name: 'end_at')
  final String endAt;

  @JsonKey(name: 'duration_minutes')
  final int durationMinutes;

  @JsonKey(name: 'max_participants')
  final int maxParticipants;

  /// scheduled | ongoing | ended
  final String status;

  @JsonKey(name: 'is_teacher_joined')
  final int isTeacherJoined;

  final SessionTeacher? teacher;

  SessionItem({
    required this.id,
    required this.title,
    this.description,
    required this.channelName,
    required this.startAt,
    required this.endAt,
    required this.durationMinutes,
    required this.maxParticipants,
    required this.status,
    required this.isTeacherJoined,
    this.teacher,
  });

  factory SessionItem.fromJson(Map<String, dynamic> json) =>
      _$SessionItemFromJson(json);

  DateTime get startTime => DateTime.parse(startAt);
  DateTime get endTime => DateTime.parse(endAt);
  bool get isActive => status == 'ongoing' || status == 'scheduled';
  bool get isEnded => status == 'ended';
}

@JsonSerializable(createToJson: false)
class SessionTeacher {
  final int id;

  @JsonKey(name: 'profile_photo_path')
  final String? profilePhotoPath;

  final SessionUser? user;

  SessionTeacher({required this.id, this.profilePhotoPath, this.user});

  factory SessionTeacher.fromJson(Map<String, dynamic> json) =>
      _$SessionTeacherFromJson(json);
}

@JsonSerializable(createToJson: false)
class SessionUser {
  final int id;
  final String name;
  final String email;
  final String role;

  SessionUser({
    required this.id,
    required this.name,
    required this.email,
    required this.role,
  });

  factory SessionUser.fromJson(Map<String, dynamic> json) =>
      _$SessionUserFromJson(json);
}

// ─────────────────────────────────────────────
// Response: POST /teacher/sessions/{id}/start
// ─────────────────────────────────────────────

@JsonSerializable(createToJson: false)
class StartSessionResponse {
  final bool status;
  final String message;
  final StartSessionData data;

  StartSessionResponse({
    required this.status,
    required this.message,
    required this.data,
  });

  factory StartSessionResponse.fromJson(Map<String, dynamic> json) =>
      _$StartSessionResponseFromJson(json);
}

@JsonSerializable(createToJson: false)
class StartSessionData {
  @JsonKey(name: 'agora_token')
  final String agoraToken;

  @JsonKey(name: 'channel_name')
  final String channelName;

  @JsonKey(name: 'app_id')
  final String appId;

  final int uid;
  final String role;

  @JsonKey(name: 'is_recording')
  final bool isRecording;

  @JsonKey(defaultValue: <AttendanceStudent>[])
  final List<AttendanceStudent> attendees;

  StartSessionData({
    required this.agoraToken,
    required this.channelName,
    required this.appId,
    required this.uid,
    required this.role,
    required this.isRecording,
    this.attendees = const [],
  });

  factory StartSessionData.fromJson(Map<String, dynamic> json) =>
      _$StartSessionDataFromJson(json);
}

// ─────────────────────────────────────────────
// Response: POST /teacher/sessions/{id}/end
// ─────────────────────────────────────────────

@JsonSerializable(createToJson: false)
class EndSessionResponse {
  final bool status;
  final String message;
  final EndSessionSummary? summary;

  EndSessionResponse(
      {required this.status, required this.message, this.summary});

  factory EndSessionResponse.fromJson(Map<String, dynamic> json) =>
      _$EndSessionResponseFromJson(json);
}

@JsonSerializable(createToJson: false)
class EndSessionSummary {
  @JsonKey(name: 'ended_at')
  final String? endedAt;

  @JsonKey(name: 'recording_url')
  final String? recordingUrl;

  EndSessionSummary({this.endedAt, this.recordingUrl});

  factory EndSessionSummary.fromJson(Map<String, dynamic> json) =>
      _$EndSessionSummaryFromJson(json);
}

// ─────────────────────────────────────────────
// Response: GET /teacher/sessions/{id}/attendance
// ─────────────────────────────────────────────

@JsonSerializable(createToJson: false)
class AttendanceResponse {
  final bool status;
  final String message;

  @JsonKey(name: 'session_title')
  final String? sessionTitle;

  final AttendanceSummary summary;

  final List<AttendanceStudent> data;

  AttendanceResponse({
    required this.status,
    required this.message,
    this.sessionTitle,
    required this.summary,
    required this.data,
  });

  factory AttendanceResponse.fromJson(Map<String, dynamic> json) =>
      _$AttendanceResponseFromJson(json);
}

@JsonSerializable(createToJson: false)
class AttendanceSummary {
  @JsonKey(name: 'total_students')
  final int totalStudents;

  @JsonKey(name: 'active_now')
  final int activeNow;

  AttendanceSummary({required this.totalStudents, required this.activeNow});

  factory AttendanceSummary.fromJson(Map<String, dynamic> json) =>
      _$AttendanceSummaryFromJson(json);
}

@JsonSerializable(createToJson: false)
class StudentInfo {
  @JsonKey(name: 'user_id')
  final int? userId;
  @JsonKey(name: 'student_id')
  final int? studentId;
  final String? name;
  final String? email;
  final String? phone;
  final String? photo;
  final String? gender;
  final int? age;
  final String? country;
  @JsonKey(name: 'country_code')
  final String? countryCode;
  final String? qualification;
  @JsonKey(name: 'professional_status')
  final String? professionalStatus;
  @JsonKey(name: 'reading_level')
  final String? readingLevel;
  @JsonKey(name: 'reading_track')
  final String? readingTrack;
  @JsonKey(name: 'memorized_amount')
  final String? memorizedAmount;
  @JsonKey(name: 'preferred_teacher_language')
  final String? preferredTeacherLanguage;
  @JsonKey(name: 'plan_name')
  final String? planName;
  @JsonKey(name: 'reading_type')
  final String? readingType;

  StudentInfo({
    this.userId,
    this.studentId,
    this.name,
    this.email,
    this.phone,
    this.photo,
    this.gender,
    this.age,
    this.country,
    this.countryCode,
    this.qualification,
    this.professionalStatus,
    this.readingLevel,
    this.readingTrack,
    this.memorizedAmount,
    this.preferredTeacherLanguage,
    this.planName,
    this.readingType,
  });

  factory StudentInfo.fromJson(Map<String, dynamic> json) =>
      _$StudentInfoFromJson(json);
}

@JsonSerializable(createToJson: false)
class AttendanceStudent {
  final int id;
  @JsonKey(name: 'user_id')
  final int? userId;
  final int? uid;
  final String? name;
  @JsonKey(name: 'student_name')
  final String? studentName;
  @JsonKey(name: 'student_email')
  final String? studentEmail;
  @JsonKey(name: 'student_photo')
  final String? studentPhoto;
  @JsonKey(name: 'student_info')
  final StudentInfo? studentInfo;
  @JsonKey(name: 'joined_at')
  final String? joinedAt;
  @JsonKey(name: 'left_at')
  final String? leftAt;
  @JsonKey(name: 'duration_minutes')
  final int? durationMinutes;
  @JsonKey(name: 'is_present')
  final bool? isPresent;

  AttendanceStudent({
    required this.id,
    this.userId,
    this.uid,
    this.name,
    this.studentName,
    this.studentEmail,
    this.studentPhoto,
    this.studentInfo,
    this.joinedAt,
    this.leftAt,
    this.durationMinutes,
    this.isPresent,
  });

  int get effectiveUid => uid ?? userId ?? id;

  String? get displayName {
    if (studentName != null && studentName!.trim().isNotEmpty) {
      return studentName!.trim();
    }
    if (studentInfo?.name != null && studentInfo!.name!.trim().isNotEmpty) {
      return studentInfo!.name!.trim();
    }
    if (name != null && name!.trim().isNotEmpty) {
      return name!.trim();
    }
    return null;
  }

  String? get displayPhoto {
    if (studentPhoto != null && studentPhoto!.trim().isNotEmpty) {
      return studentPhoto!.trim();
    }
    if (studentInfo?.photo != null && studentInfo!.photo!.trim().isNotEmpty) {
      return studentInfo!.photo!.trim();
    }
    return null;
  }

  factory AttendanceStudent.fromJson(Map<String, dynamic> json) =>
      _$AttendanceStudentFromJson(json);
}
