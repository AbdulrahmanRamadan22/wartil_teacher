import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:waratel_app/core/app_update/app_update_model.dart';
import 'package:waratel_app/core/theming/colors.dart';

class AppUpdateDialog extends StatefulWidget {
  final AppUpdateInfo info;
  final bool isForce;
  final String currentVersion;
  final Future<void> Function() onUpdatePressed;
  final Future<bool> Function()? onRecheckOnResume;
  final VoidCallback? onLaterPressed;
  final VoidCallback? onDismissedAfterRecheck;

  const AppUpdateDialog({
    super.key,
    required this.info,
    required this.isForce,
    required this.currentVersion,
    required this.onUpdatePressed,
    this.onRecheckOnResume,
    this.onLaterPressed,
    this.onDismissedAfterRecheck,
  });

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog>
    with WidgetsBindingObserver {
  bool _openingStore = false;
  bool _checkingAfterReturn = false;

  @override
  void initState() {
    super.initState();
    if (widget.isForce && widget.onRecheckOnResume != null) {
      WidgetsBinding.instance.addObserver(this);
    }
  }

  @override
  void dispose() {
    if (widget.isForce && widget.onRecheckOnResume != null) {
      WidgetsBinding.instance.removeObserver(this);
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        widget.isForce &&
        widget.onRecheckOnResume != null &&
        !_checkingAfterReturn) {
      _recheckStatus();
    }
  }

  Future<void> _recheckStatus() async {
    _checkingAfterReturn = true;
    try {
      final stillForced = await widget.onRecheckOnResume!();
      if (!stillForced && mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        widget.onDismissedAfterRecheck?.call();
      }
    } catch (_) {
      // في حالة بقاء القيد أو فشل الشبكة، تظل النافذة الإجبارية معروضة
    } finally {
      _checkingAfterReturn = false;
    }
  }

  Future<void> _handleUpdateTap() async {
    if (_openingStore) return;
    setState(() => _openingStore = true);
    try {
      await widget.onUpdatePressed();
    } finally {
      if (mounted) {
        setState(() => _openingStore = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final String lang = Localizations.localeOf(context).languageCode;
    final bool isEn = lang.toLowerCase().startsWith('en');
    final String title = widget.info.resolvedTitle(lang);
    final String message =
        widget.info.resolvedMessage(lang, isForce: widget.isForce);
    final String newVersion = widget.info.latestVersion.isNotEmpty
        ? widget.info.latestVersion
        : widget.info.minVersion;

    return PopScope(
      canPop: !widget.isForce,
      child: Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24.r),
        ),
        insetPadding: EdgeInsets.symmetric(horizontal: 24.w, vertical: 24.h),
        child: SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.fromLTRB(22.w, 24.h, 22.w, 20.h),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
              // أيقونة التحديث العلوية بتدرج هوية ورتل
              Container(
                width: 72.w,
                height: 72.w,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [
                      ColorsManager.primaryColor,
                      ColorsManager.primaryLight,
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(20.r),
                  boxShadow: [
                    BoxShadow(
                      color: ColorsManager.primaryColor.withValues(alpha: 0.28),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Icon(
                  widget.isForce
                      ? Icons.system_update_rounded
                      : Icons.rocket_launch_rounded,
                  color: Colors.white,
                  size: 36.sp,
                ),
              ),
              SizedBox(height: 18.h),

              // العنوان
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Cairo',
                  fontSize: 19.sp,
                  fontWeight: FontWeight.w800,
                  color: ColorsManager.textPrimaryColor,
                ),
              ),

              if (newVersion.isNotEmpty) ...[
                SizedBox(height: 8.h),
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: 12.w,
                    vertical: 4.h,
                  ),
                  decoration: BoxDecoration(
                    color: ColorsManager.lightMint,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: ColorsManager.primaryColor.withValues(alpha: 0.22),
                    ),
                  ),
                  child: Text(
                    isEn
                        ? 'Version $newVersion'
                        : 'الإصدار الجديد $newVersion',
                    style: TextStyle(
                      fontFamily: 'Cairo',
                      fontSize: 12.sp,
                      fontWeight: FontWeight.w700,
                      color: ColorsManager.primaryDark,
                    ),
                  ),
                ),
              ],

              SizedBox(height: 12.h),

              // الرسالة التوضيحية
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Cairo',
                  fontSize: 14.sp,
                  height: 1.65,
                  color: ColorsManager.textSecondaryColor,
                ),
              ),

              SizedBox(height: 22.h),

              // زر التحديث الرئيسي
              SizedBox(
                width: double.infinity,
                height: 48.h,
                child: ElevatedButton.icon(
                  onPressed: _openingStore ? null : _handleUpdateTap,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: ColorsManager.primaryColor,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14.r),
                    ),
                  ),
                  icon: _openingStore
                      ? SizedBox(
                          width: 18.w,
                          height: 18.w,
                          child: const CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Icon(Icons.download_rounded, size: 20.sp),
                  label: Text(
                    isEn ? 'Update Now' : 'تحديث الآن',
                    style: TextStyle(
                      fontFamily: 'Cairo',
                      fontSize: 15.sp,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),

              // زر "لاحقاً" يظهر فقط في التحديث الاختياري
              if (!widget.isForce) ...[
                SizedBox(height: 8.h),
                SizedBox(
                  width: double.infinity,
                  height: 42.h,
                  child: TextButton(
                    onPressed: () {
                      Navigator.of(context, rootNavigator: true).pop();
                      widget.onLaterPressed?.call();
                    },
                    style: TextButton.styleFrom(
                      foregroundColor: ColorsManager.textSecondaryColor,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12.r),
                      ),
                    ),
                    child: Text(
                      isEn ? 'Later' : 'لاحقاً',
                      style: TextStyle(
                        fontFamily: 'Cairo',
                        fontSize: 14.sp,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      ),
    );
  }
}
