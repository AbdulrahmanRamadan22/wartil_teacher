import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'constants.dart';

/// خدمة إدارة التخزين المحلي
class SharedPreferencesService {
  static SharedPreferences? _preferences;

  /// تهيئة SharedPreferences (استدعِها مرة في main)
  static Future<void> init() async {
    _preferences = await SharedPreferences.getInstance();
  }

  /// الحصول على instance بشكل آمن — يُهيّئ تلقائياً إذا لم يكن مُهيّأ
  static Future<SharedPreferences> _getInstance() async {
    _preferences ??= await SharedPreferences.getInstance();
    return _preferences!;
  }

  /// الحصول على instance المتزامن (يتطلب init() مسبقاً)
  static SharedPreferences get instance {
    if (_preferences == null) {
      throw Exception('SharedPreferences not initialized. Call init() first.');
    }
    return _preferences!;
  }

  // ========== حفظ البيانات ==========

  /// حفظ التوكن
  static Future<bool> saveToken(String token) async {
    final prefs = await _getInstance();
    return prefs.setString(AppConstants.tokenKey, token);
  }

  /// حفظ بيانات المستخدم
  static Future<bool> saveUserData(String userData) async {
    final prefs = await _getInstance();
    return prefs.setString(AppConstants.userDataKey, userData);
  }

  /// حفظ معرف المعلم
  static Future<bool> saveTeacherId(int teacherId) async {
    final prefs = await _getInstance();
    return prefs.setInt(AppConstants.teacherIdKey, teacherId);
  }

  /// حفظ حالة تسجيل الدخول
  static Future<bool> setLoggedIn(bool isLoggedIn) async {
    final prefs = await _getInstance();
    return prefs.setBool(AppConstants.isLoggedInKey, isLoggedIn);
  }

  /// حفظ حالة عرض الـ Onboarding
  static Future<bool> setHasSeenOnboarding(bool hasSeen) async {
    final prefs = await _getInstance();
    return prefs.setBool(AppConstants.hasSeenOnboardingKey, hasSeen);
  }

  /// حفظ حالة الموافقة على الشروط
  static Future<bool> setHasAgreedToTerms(bool hasAgreed) async {
    final prefs = await _getInstance();
    return prefs.setBool(AppConstants.hasAgreedToTermsKey, hasAgreed);
  }

  /// حفظ اللغة
  static Future<bool> saveLanguage(String languageCode) async {
    final prefs = await _getInstance();
    return prefs.setString(AppConstants.languageKey, languageCode);
  }

  /// جلب أو إنشاء معرف فريد ثابت للجهاز لتسجيل FCM v1
  static Future<String> getOrCreateDeviceId() async {
    final prefs = await _getInstance();
    final existing = prefs.getString(AppConstants.deviceIdKey)?.trim();
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    final generated = const Uuid().v4();
    await prefs.setString(AppConstants.deviceIdKey, generated);
    return generated;
  }

  /// حفظ آخر توكن FCM تم تسجيله محلياً
  static Future<bool> saveLastFcmToken(String token) async {
    final prefs = await _getInstance();
    return prefs.setString(AppConstants.lastFcmTokenKey, token);
  }

  /// استرجاع آخر توكن FCM مسجل
  static String? getLastFcmToken() {
    return _preferences?.getString(AppConstants.lastFcmTokenKey);
  }

  /// حذف آخر توكن FCM محفوظ
  static Future<bool> removeLastFcmToken() async {
    final prefs = await _getInstance();
    return prefs.remove(AppConstants.lastFcmTokenKey);
  }

  // ========== استرجاع البيانات ==========

  /// الحصول على التوكن
  static String? getToken() {
    return _preferences?.getString(AppConstants.tokenKey);
  }

  /// الحصول على بيانات المستخدم
  static String? getUserData() {
    return _preferences?.getString(AppConstants.userDataKey);
  }

  /// التحقق من حالة تسجيل الدخول
  static bool isLoggedIn() {
    return _preferences?.getBool(AppConstants.isLoggedInKey) ?? false;
  }

  /// الحصول على معرف المعلم المحفوظ
  static int? getTeacherId() {
    return _preferences?.getInt(AppConstants.teacherIdKey);
  }

  /// التحقق من عرض الـ Onboarding
  static bool hasSeenOnboarding() {
    return _preferences?.getBool(AppConstants.hasSeenOnboardingKey) ?? false;
  }

  /// التحقق من الموافقة على الشروط
  static bool hasAgreedToTerms() {
    return _preferences?.getBool(AppConstants.hasAgreedToTermsKey) ?? false;
  }

  /// الحصول على اللغة المحفوظة
  static String getLanguage() {
    return _preferences?.getString('app_locale') ??
        _preferences?.getString(AppConstants.languageKey) ??
        AppConstants.defaultLanguage;
  }

  // ========== حذف البيانات ==========

  /// حذف التوكن
  static Future<bool> removeToken() async {
    final prefs = await _getInstance();
    return prefs.remove(AppConstants.tokenKey);
  }

  /// حذف بيانات المستخدم
  static Future<bool> removeUserData() async {
    final prefs = await _getInstance();
    return prefs.remove(AppConstants.userDataKey);
  }

  /// تسجيل الخروج (حذف جميع البيانات مع الإبقاء على معرف الجهاز واللغة)
  static Future<bool> logout() async {
    await removeToken();
    await removeUserData();
    await removeLastFcmToken();
    return setLoggedIn(false);
  }

  /// مسح بيانات الجلسة عند الخروج مع الحفاظ على معرف الجهاز واللغة
  static Future<void> clearSessionPreservingDevice() async {
    final prefs = await _getInstance();
    final deviceId = prefs.getString(AppConstants.deviceIdKey);
    final language = prefs.getString(AppConstants.languageKey);
    final appLocale = prefs.getString('app_locale');
    final agreedTerms = prefs.getBool(AppConstants.hasAgreedToTermsKey);

    await prefs.clear();

    if (deviceId != null && deviceId.isNotEmpty) {
      await prefs.setString(AppConstants.deviceIdKey, deviceId);
    }
    if (language != null && language.isNotEmpty) {
      await prefs.setString(AppConstants.languageKey, language);
    }
    if (appLocale != null && appLocale.isNotEmpty) {
      await prefs.setString('app_locale', appLocale);
    }
    if (agreedTerms != null) {
      await prefs.setBool(AppConstants.hasAgreedToTermsKey, agreedTerms);
    }
  }

  /// مسح جميع البيانات
  static Future<bool> clearAll() async {
    final prefs = await _getInstance();
    return prefs.clear();
  }
}
