import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:waratel_app/core/call/call_api_service.dart';
import 'package:waratel_app/core/call/call_service.dart';
import 'package:waratel_app/core/di/dependency_injection.dart';
import 'package:waratel_app/core/logging/app_logger.dart';
import 'package:waratel_app/core/theming/colors.dart';

class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key});

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  String _report = 'جاري تحميل السجل...';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadReport();
  }

  Future<void> _loadReport({bool resyncVoip = false}) async {
    setState(() => _loading = true);
    if (resyncVoip && Platform.isIOS) {
      await getIt<CallService>().syncIosVoipToken(
        getIt<CallApiService>(),
        force: true,
      );
    }

    String? tokenPreview;
    if (Platform.isIOS) {
      try {
        final raw = await FlutterCallkitIncoming.getDevicePushTokenVoIP();
        final t = (raw?.toString() ?? '').trim();
        if (t.isEmpty) {
          tokenPreview = 'EMPTY (لم يتم استلام VoIP Token من أبل بعد)';
        } else {
          final prefix = t.length > 14 ? '${t.substring(0, 14)}...' : t;
          tokenPreview = 'OK ($prefix, len=${t.length})';
        }
      } catch (e) {
        tokenPreview = 'ERROR ($e)';
      }
    }

    final report = await AppLogger.instance.buildDiagnosticsReport(
      voipTokenPreview: tokenPreview,
    );
    if (!mounted) return;
    setState(() {
      _report = report;
      _loading = false;
    });
  }

  Future<void> _copyReport() async {
    await Clipboard.setData(ClipboardData(text: _report));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('تم نسخ السجل — يمكنك لصقه وإرساله للمطور الآن'),
        backgroundColor: ColorsManager.primaryColor,
      ),
    );
  }

  Future<void> _clearLogs() async {
    await AppLogger.instance.clear();
    await _loadReport();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('سجل التشخيص (Logs)'),
        backgroundColor: ColorsManager.primaryColor,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'نسخ السجل',
            icon: const Icon(Icons.copy_rounded),
            onPressed: _loading ? null : _copyReport,
          ),
          IconButton(
            tooltip: 'مسح السجل',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: _loading ? null : _clearLogs,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.all(12.w),
            child: Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ColorsManager.primaryColor,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _loading ? null : _copyReport,
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('نسخ السجل'),
                  ),
                ),
                SizedBox(width: 8.w),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _loading
                        ? null
                        : () => _loadReport(resyncVoip: Platform.isIOS),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(Platform.isIOS ? 'فحص VoIP وتحديث' : 'تحديث'),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : Container(
                    width: double.infinity,
                    margin: EdgeInsets.fromLTRB(12.w, 0, 12.w, 12.h),
                    padding: EdgeInsets.all(12.w),
                    decoration: BoxDecoration(
                      color: const Color(0xFF111827),
                      borderRadius: BorderRadius.circular(10.r),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        _report,
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          color: const Color(0xFFE5E7EB),
                          fontFamily: 'monospace',
                          fontSize: 11.sp,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
