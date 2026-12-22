import 'package:dio/dio.dart';
import '../api/profile_api.dart';
import '../models/profile_models.dart';

import '../../../../core/cache/shared_preferences.dart';
import '../../../../core/call/call_api_service.dart';
import '../../../../core/call/call_service.dart';
import '../../../../core/di/dependency_injection.dart';
import '../../../../core/notifications/fcm_service.dart';

class ProfileRepo {
  final ProfileApi _profileApi;

  ProfileRepo(this._profileApi);

  /// Fetch teacher profile from API
  Future<ProfileResponse> getProfile() async {
    try {
      return await _profileApi.getProfile();
    } on DioException catch (e) {
      final serverMessage = e.response?.data?['message'];
      throw Exception(serverMessage ?? 'فشل جلب بيانات الملف الشخصي');
    } catch (e) {
      throw Exception('حدث خطأ غير متوقع');
    }
  }

  /// Logout — clear saved token and user data
  Future<void> logout() async {
    try {
      if (getIt.isRegistered<FcmService>()) {
        await getIt<FcmService>().unregisterDevice();
      }
    } catch (_) {}
    try {
      await getIt<CallService>().unregisterVoipToken(getIt<CallApiService>());
    } catch (_) {}
    try {
      await _profileApi.logout();
    } catch (_) {
      // Even if API call fails, clear local data
    } finally {
      try {
        await getIt<CallService>().dispose();
      } catch (_) {}
      await SharedPreferencesService.clearSessionPreservingDevice();
    }
  }

  /// Delete account permanently — call API and clear local cache/services
  Future<String> deleteAccount() async {
    try {
      try {
        if (getIt.isRegistered<FcmService>()) {
          await getIt<FcmService>().unregisterDevice();
        }
      } catch (_) {}
      try {
        await getIt<CallService>().unregisterVoipToken(getIt<CallApiService>());
      } catch (_) {}
      final response = await _profileApi.deleteAccount();
      final message =
          response['message']?.toString() ?? 'Account deleted successfully.';
      try {
        await getIt<CallService>().dispose();
      } catch (_) {}
      await SharedPreferencesService.clearSessionPreservingDevice();
      return message;
    } on DioException catch (e) {
      final serverMessage = e.response?.data?['message'];
      throw Exception(serverMessage ?? 'فشل حذف الحساب');
    } catch (e) {
      if (e is Exception) rethrow;
      throw Exception('حدث خطأ غير متوقع أثناء حذف الحساب');
    }
  }
}
