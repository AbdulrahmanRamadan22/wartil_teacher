import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:waratel_app/core/logging/app_logger.dart';
import 'package:waratel_app/core/networking/api_constants.dart';

/// نموذج بيانات المكالمة المستلمة من الـ API عند الانضمام
class JoinCallData {
  final String channelName;
  final String agoraToken;
  final int uid;

  JoinCallData({
    required this.channelName,
    required this.agoraToken,
    required this.uid,
  });

  factory JoinCallData.fromJson(Map<String, dynamic> json) {
    return JoinCallData(
      channelName: json['channel_name'] as String,
      agoraToken: json['agora_token'] as String,
      uid: json['uid'] as int,
    );
  }
}

/// خدمة API للمكالمات — join و end
class CallApiService {
  final Dio _dio;

  CallApiService(this._dio);

  /// POST /api/teacher/call/{callId}/join
  /// يُعيد توكن Agora + channelName + uid للانضمام لغرفة الصوت/الفيديو
  Future<JoinCallData?> joinCall(int callId) async {
    try {
      final response = await _dio.post(ApiConstants.teacherJoinCall(callId));
      final body = response.data as Map<String, dynamic>;
      if (body['status'] == true) {
        AppLogger.instance.log('CALL_API', 'join($callId) -> 200 OK');
        return JoinCallData.fromJson(body['data'] as Map<String, dynamic>);
      }
      AppLogger.instance
          .log('CALL_API', 'join($callId) -> status=false: ${body['message']}');
      debugPrint('❌ joinCall: status=false → ${body['message']}');
      return null;
    } catch (e) {
      AppLogger.instance.log('CALL_API', 'join($callId) ERROR: $e');
      debugPrint('❌ joinCall error: $e');
      return null;
    }
  }

  /// POST /api/teacher/call/{callId}/end
  /// ينهي المكالمة ويُعيد مدتها وأرصدة الطالب.
  /// [reason] اختياري: 'timeout' لو انتهى الرنين بدون رد، null لو المعلم رفض أو أنهى يدوياً.
  Future<bool> endCall(int callId, {String? reason}) async {
    try {
      final Map<String, dynamic> body = {};
      if (reason != null && reason.isNotEmpty) body['reason'] = reason;
      final response = await _dio.post(
        ApiConstants.teacherEndCall(callId),
        data: body.isEmpty ? null : body,
      );
      final respBody = response.data as Map<String, dynamic>;
      AppLogger.instance.log(
          'CALL_API', 'end($callId, reason=$reason) -> ${respBody['status']}');
      return respBody['status'] == true;
    } catch (e) {
      AppLogger.instance.log('CALL_API', 'end($callId) ERROR: $e');
      debugPrint('❌ endCall error: $e');
      return false;
    }
  }

  /// POST /api/teacher/voip-token
  /// يسجل VoIP PushKit token لجهاز المعلم على iOS لاستقبال المكالمات في الخلفية
  Future<bool> registerVoipToken({
    required String voipToken,
    required String environment,
  }) async {
    try {
      final response = await _dio.post(
        ApiConstants.teacherVoipToken,
        data: {
          'voip_token': voipToken,
          'platform': 'ios',
          'environment': environment,
          'bundle_id': 'com.wartilteacher.app',
        },
      );
      final respBody = response.data as Map<String, dynamic>;
      final ok = respBody['status'] == true;
      AppLogger.instance.log(
        'VOIP_API',
        'POST voip-token ($environment) -> status=${response.statusCode}, body=$respBody',
      );
      return ok;
    } catch (e) {
      AppLogger.instance.log('VOIP_API', 'POST voip-token ERROR: $e');
      debugPrint('❌ registerVoipToken error: $e');
      return false;
    }
  }

  /// DELETE /api/teacher/voip-token
  /// يحذف VoIP token عند تسجيل الخروج أو حذف الحساب
  Future<bool> deleteVoipToken({String? voipToken}) async {
    try {
      final response = await _dio.delete(
        ApiConstants.teacherVoipToken,
        data: (voipToken != null && voipToken.isNotEmpty)
            ? {'voip_token': voipToken}
            : null,
      );
      final respBody = response.data as Map<String, dynamic>;
      return respBody['status'] == true;
    } catch (e) {
      debugPrint('❌ deleteVoipToken error: $e');
      return false;
    }
  }
}
