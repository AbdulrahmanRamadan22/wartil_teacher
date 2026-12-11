import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:waratel_app/core/cache/shared_preferences.dart';

/// سجل تشخيصي خفيف يعمل في Debug و Release / TestFlight
/// لحفظ أحداث المكالمات و PushKit و Pusher و Agora وتمكين العميل من نسخها وإرسالها.
class AppLogger {
  AppLogger._();
  static final AppLogger instance = AppLogger._();

  static const int _maxEntries = 300;
  static const String _prefsKey = 'app_diagnostic_logs_v1';
  static const MethodChannel _iosDiagChannel =
      MethodChannel('com.wartilteacher.app/diagnostics');

  final List<String> _entries = [];
  bool _loadedFromPrefs = false;
  Timer? _saveTimer;

  void log(String tag, String message) {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    final ms = now.millisecond.toString().padLeft(3, '0');
    final line = '[$hh:$mm:$ss.$ms] [$tag] $message';

    if (kDebugMode) {
      debugPrint(line);
    }

    _entries.add(line);
    if (_entries.length > _maxEntries) {
      _entries.removeRange(0, _entries.length - _maxEntries);
    }
    _scheduleSave();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), () {
      unawaited(_persistNow());
    });
  }

  Future<void> _persistNow() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsKey, List<String>.from(_entries));
    } catch (_) {}
  }

  Future<void> _ensureLoaded() async {
    if (_loadedFromPrefs) return;
    _loadedFromPrefs = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_prefsKey) ?? const [];
      if (saved.isNotEmpty) {
        final seen = _entries.toSet();
        final uniqueSaved = saved.where((e) => !seen.contains(e)).toList();
        _entries.insertAll(0, uniqueSaved);
        if (_entries.length > _maxEntries) {
          _entries.removeRange(0, _entries.length - _maxEntries);
        }
      }
    } catch (_) {}
  }

  Future<List<String>> _getIosNativeLogs() async {
    if (!Platform.isIOS) return const [];
    try {
      final res =
          await _iosDiagChannel.invokeMethod<List<dynamic>>('getNativeVoipLogs');
      return res?.map((e) => e.toString()).toList() ?? const [];
    } catch (e) {
      return ['[NativeLogError] $e'];
    }
  }

  Future<String> buildDiagnosticsReport({String? voipTokenPreview}) async {
    await _ensureLoaded();
    await _persistNow();

    final buf = StringBuffer();
    buf.writeln('=== WARTIL TEACHER DIAGNOSTICS ===');
    buf.writeln('Time: ${DateTime.now().toIso8601String()}');
    buf.writeln(
        'Platform: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}');
    buf.writeln(
        'BuildMode: ${kReleaseMode ? "Release" : (kProfileMode ? "Profile" : "Debug")}');
    buf.writeln('TeacherId: ${SharedPreferencesService.getTeacherId()}');
    if (voipTokenPreview != null) {
      buf.writeln('VoIP Token: $voipTokenPreview');
    }

    if (Platform.isIOS) {
      buf.writeln('');
      buf.writeln('--- iOS Native PushKit Logs ---');
      final nativeLogs = await _getIosNativeLogs();
      if (nativeLogs.isEmpty) {
        buf.writeln('(لا توجد سجلات Native PushKit بعد)');
      } else {
        for (final line in nativeLogs) {
          buf.writeln(line);
        }
      }
    }

    buf.writeln('');
    buf.writeln('--- Flutter Call / Pusher / Agora Logs (${_entries.length}) ---');
    if (_entries.isEmpty) {
      buf.writeln('(لا توجد سجلات)');
    } else {
      for (final line in _entries) {
        buf.writeln(line);
      }
    }
    return buf.toString();
  }

  Future<void> clear() async {
    _entries.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } catch (_) {}
    if (Platform.isIOS) {
      try {
        await _iosDiagChannel.invokeMethod('clearNativeVoipLogs');
      } catch (_) {}
    }
  }
}
