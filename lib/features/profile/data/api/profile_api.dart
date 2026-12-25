import 'package:dio/dio.dart';
import '../../../../core/networking/api_constants.dart';
import '../models/profile_models.dart';

class ProfileApi {
  final Dio _dio;

  ProfileApi(this._dio);

  /// GET /teacher/profile — requires Bearer token (added by auth interceptor)
  Future<ProfileResponse> getProfile() async {
    final response = await _dio.get(ApiConstants.teacherProfile);
    return ProfileResponse.fromJson(response.data as Map<String, dynamic>);
  }

  /// POST /teacher/profile/update — update profile photo only (`profile_photo_path`)
  Future<Map<String, dynamic>> updateProfilePhoto(String filePath) async {
    final fileName = filePath.split(RegExp(r'[\\/]')).last;
    final formData = FormData.fromMap({
      'profile_photo_path': await MultipartFile.fromFile(
        filePath,
        filename: fileName.isNotEmpty ? fileName : 'profile_photo.jpg',
      ),
    });
    final response = await _dio.post(
      ApiConstants.teacherProfileUpdate,
      data: formData,
      options: Options(contentType: 'multipart/form-data'),
    );
    final raw = response.data;
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return {'status': true, 'message': ''};
  }

  /// POST /teacher/logout — requires Bearer token
  Future<Map<String, dynamic>> logout() async {
    final response = await _dio.post(ApiConstants.teacherLogout);
    return response.data as Map<String, dynamic>;
  }

  /// DELETE /account — permanently deletes the user account
  Future<Map<String, dynamic>> deleteAccount() async {
    final response = await _dio.delete(ApiConstants.deleteAccount);
    return response.data as Map<String, dynamic>;
  }
}
