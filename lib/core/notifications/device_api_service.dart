import 'dart:io' show Platform;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:waratel_app/core/networking/api_constants.dart';

/// خدمة تسجيل وإلغاء تسجيل جهاز المعلم لتلقي إشعارات FCM v1
class DeviceApiService {
  final Dio _dio;

  DeviceApiService(this._dio);

  Future<bool> registerDevice({
    required String token,
    required String deviceId,
    required String deviceName,
    required String locale,
  }) async {
    try {
      final response = await _dio.post(
        ApiConstants.devicesRegister,
        data: {
          'token': token,
          'platform': Platform.isIOS ? 'ios' : 'android',
          'app_type': 'teacher',
          'device_id': deviceId,
          'device_name': deviceName,
          'locale': locale,
        },
      );
      final data = response.data;
      if (data is Map<String, dynamic>) {
        return data['status'] == true || response.statusCode == 200;
      }
      return response.statusCode != null &&
          response.statusCode! >= 200 &&
          response.statusCode! < 300;
    } catch (e) {
      debugPrint('⚠️ [DEVICE_API] registerDevice failed: $e');
      return false;
    }
  }

  Future<bool> unregisterDevice({required String token}) async {
    try {
      final response = await _dio
          .post(
            ApiConstants.devicesUnregister,
            data: {'token': token},
          )
          .timeout(const Duration(seconds: 5));
      final data = response.data;
      if (data is Map<String, dynamic>) {
        return data['status'] == true || response.statusCode == 200;
      }
      return response.statusCode != null &&
          response.statusCode! >= 200 &&
          response.statusCode! < 300;
    } catch (e) {
      debugPrint('⚠️ [DEVICE_API] unregisterDevice failed: $e');
      return false;
    }
  }
}
