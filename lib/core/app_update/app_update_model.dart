enum AppUpdateRequirement { none, optional, force }

class AppUpdateInfo {
  final String appType;
  final String platform;
  final String minVersion;
  final int minBuildNumber;
  final String latestVersion;
  final int latestBuildNumber;
  final bool forceUpdateFlag;
  final bool updateAvailableFlag;
  final String storeUrl;
  final String titleAr;
  final String titleEn;
  final String messageAr;
  final String messageEn;
  final String serverMessage;

  const AppUpdateInfo({
    required this.appType,
    required this.platform,
    required this.minVersion,
    required this.minBuildNumber,
    required this.latestVersion,
    required this.latestBuildNumber,
    required this.forceUpdateFlag,
    required this.updateAvailableFlag,
    required this.storeUrl,
    required this.titleAr,
    required this.titleEn,
    required this.messageAr,
    required this.messageEn,
    required this.serverMessage,
  });

  factory AppUpdateInfo.fromResponseMap(
    Map<String, dynamic> root, {
    required String fallbackPlatform,
  }) {
    final dynamic rawData = root['data'];
    final Map<String, dynamic> data = rawData is Map<String, dynamic>
        ? rawData
        : (rawData is Map
            ? Map<String, dynamic>.from(rawData)
            : root);

    final platform = _asNonEmptyString(data['platform']) ?? fallbackPlatform;

    return AppUpdateInfo(
      appType: _asNonEmptyString(data['app_type']) ?? 'teacher',
      platform: platform,
      minVersion: _asNonEmptyString(data['min_version']) ?? '',
      minBuildNumber: _parseInt(data['min_build_number']),
      latestVersion: _asNonEmptyString(data['latest_version']) ?? '',
      latestBuildNumber: _parseInt(data['latest_build_number']),
      forceUpdateFlag: _parseBool(data['force_update']),
      updateAvailableFlag: _parseBool(data['update_available']),
      storeUrl: _asNonEmptyString(data['store_url']) ??
          defaultStoreUrlForPlatform(platform),
      titleAr: _asNonEmptyString(data['title_ar']) ?? '',
      titleEn: _asNonEmptyString(data['title_en']) ?? '',
      messageAr: _asNonEmptyString(data['message_ar']) ?? '',
      messageEn: _asNonEmptyString(data['message_en']) ?? '',
      serverMessage: _asNonEmptyString(root['message']) ?? '',
    );
  }

  static String defaultStoreUrlForPlatform(String platform) {
    if (platform.toLowerCase() == 'ios') {
      return 'https://apps.apple.com/app/id6833252122';
    }
    return 'https://play.google.com/store/apps/details?id=com.wartilteacher.app';
  }

  /// تقييم حالة التحديث بمقارنة `currentBuild` (و`currentVersion` احتياطياً)
  /// مع الحفاظ على التفعيل الصريح عند HTTP 426 أو `force_update: true`.
  AppUpdateDecision evaluate({
    required int currentBuild,
    required String currentVersion,
    bool isHttp426 = false,
  }) {
    final bool buildBelowMin = minBuildNumber > 0 &&
        currentBuild > 0 &&
        currentBuild < minBuildNumber;
    final bool versionBelowMin = minBuildNumber <= 0 &&
        minVersion.isNotEmpty &&
        compareSemanticVersions(currentVersion, minVersion) < 0;

    final bool isForce =
        isHttp426 || forceUpdateFlag || buildBelowMin || versionBelowMin;

    if (isForce) {
      return AppUpdateDecision(
        requirement: AppUpdateRequirement.force,
        info: this,
      );
    }

    final bool buildBelowLatest = latestBuildNumber > 0 &&
        currentBuild > 0 &&
        currentBuild < latestBuildNumber;
    final bool versionBelowLatest = latestBuildNumber <= 0 &&
        latestVersion.isNotEmpty &&
        compareSemanticVersions(currentVersion, latestVersion) < 0;

    final bool isOptional =
        updateAvailableFlag || buildBelowLatest || versionBelowLatest;

    return AppUpdateDecision(
      requirement: isOptional
          ? AppUpdateRequirement.optional
          : AppUpdateRequirement.none,
      info: this,
    );
  }

  String resolvedTitle(String languageCode) {
    if (languageCode.toLowerCase().startsWith('en')) {
      if (titleEn.isNotEmpty) return titleEn;
      return 'New Update Available';
    }
    if (titleAr.isNotEmpty) return titleAr;
    return 'يتوفر تحديث جديد';
  }

  String resolvedMessage(String languageCode, {required bool isForce}) {
    if (languageCode.toLowerCase().startsWith('en')) {
      if (messageEn.isNotEmpty) return messageEn;
      if (isForce) {
        return 'A required update is available. Please update the app to continue.';
      }
      return 'A new version with improvements is available on the store.';
    }
    if (messageAr.isNotEmpty) return messageAr;
    if (serverMessage.isNotEmpty && serverMessage.toLowerCase() != 'ok') {
      return serverMessage;
    }
    if (isForce) {
      return 'يتوفر تحديث إجباري جديد يتضمن تحسينات مهمة. يرجى التحديث للمتابعة.';
    }
    return 'يتوفر إصدار جديد يتضمن تحسينات على الأداء والمكالمات.';
  }

  /// مقارنة إصدارات نصية مثل `1.0.1` و `1.0.2` (يرجع -1 لو a < b، و0 لو تساويا، و1 لو a > b).
  static int compareSemanticVersions(String a, String b) {
    final List<int> partsA = _parseVersionParts(a);
    final List<int> partsB = _parseVersionParts(b);
    if (partsA.isEmpty || partsB.isEmpty) return 0;

    final int maxLen =
        partsA.length > partsB.length ? partsA.length : partsB.length;
    for (int i = 0; i < maxLen; i++) {
      final int va = i < partsA.length ? partsA[i] : 0;
      final int vb = i < partsB.length ? partsB[i] : 0;
      if (va < vb) return -1;
      if (va > vb) return 1;
    }
    return 0;
  }

  static List<int> _parseVersionParts(String version) {
    final cleaned = version.split('+').first.split('-').first.trim();
    if (cleaned.isEmpty) return const [];
    return cleaned
        .split('.')
        .map((s) => int.tryParse(s.trim()) ?? 0)
        .toList();
  }
}

class AppUpdateDecision {
  final AppUpdateRequirement requirement;
  final AppUpdateInfo? info;

  const AppUpdateDecision({
    required this.requirement,
    this.info,
  });

  const AppUpdateDecision.none()
      : requirement = AppUpdateRequirement.none,
        info = null;

  bool get isForce => requirement == AppUpdateRequirement.force;
  bool get isOptional => requirement == AppUpdateRequirement.optional;
  bool get hasUpdate => requirement != AppUpdateRequirement.none;
}

int _parseInt(dynamic value, {int defaultValue = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? defaultValue;
  return defaultValue;
}

bool _parseBool(dynamic value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final v = value.trim().toLowerCase();
    return v == 'true' || v == '1' || v == 'yes';
  }
  return false;
}

String? _asNonEmptyString(dynamic value) {
  if (value == null) return null;
  final s = value.toString().trim();
  return s.isEmpty ? null : s;
}
