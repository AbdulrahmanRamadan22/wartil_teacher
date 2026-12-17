import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:waratel_app/core/theming/colors.dart';
import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:waratel_app/core/agora/agora_service.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:waratel_app/core/di/dependency_injection.dart';
import 'package:waratel_app/features/ratings/logic/cubit/ratings_state.dart';
import 'package:waratel_app/features/ratings/logic/cubit/ratings_cubit.dart';
import 'package:waratel_app/features/ratings/data/models/session_model.dart';
import 'package:waratel_app/features/localization/data/app_localizations.dart';
import 'package:waratel_app/features/ratings/ui/widgets/maqraa_attendance_dialog.dart';
import 'package:waratel_app/core/routing/routers.dart';

class MaqraaRoomScreen extends StatefulWidget {
  final SessionItem session;
  final StartSessionData agoraData;

  const MaqraaRoomScreen(
      {super.key, required this.session, required this.agoraData});

  @override
  State<MaqraaRoomScreen> createState() => _MaqraaRoomScreenState();
}

class _MaqraaRoomScreenState extends State<MaqraaRoomScreen> {
  late Timer _timer;
  Duration _timeLeft = Duration.zero;
  bool _isMuted = false;
  bool _isCameraOff = false;
  bool _isSpeakerOn = true;

  final List<int> _remoteUsers = [];
  final Map<int, bool> _remoteVideoEnabled = {};
  final AgoraService _agoraService = getIt<AgoraService>();
  bool _hadPositiveTimeLeft = false;
  bool _hasTriggeredTimeoutEnd = false;

  AttendanceResponse? _attendanceData;

  @override
  void initState() {
    super.initState();
    _calculateTimeLeft();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _calculateTimeLeft();
    });

    if (!widget.session.title.contains('فيديو')) {
      _isCameraOff = true;
    }

    // تجهيز بيانات الطلاب المتصلين فوراً من استجابة /start عند الدخول أو Rejoin
    if (widget.agoraData.attendees.isNotEmpty) {
      _attendanceData = AttendanceResponse(
        status: true,
        message: '',
        sessionTitle: widget.session.title,
        summary: AttendanceSummary(
          totalStudents: widget.agoraData.attendees.length,
          activeNow: widget.agoraData.attendees.length,
        ),
        data: widget.agoraData.attendees,
      );
    }

    _setupAgoraHandlers();

    // مزامنة كشف الحضور الكامل من السيرفر
    context.read<RatingsCubit>().loadAttendance(widget.session.id);
  }

  void _setupAgoraHandlers() {
    if (_agoraService.isInitialized) {
      _setSpeakerSafe(true);
    }
    _agoraService.onUserJoined = (uid) {
      if (!mounted) return;
      setState(() {
        if (!_remoteUsers.contains(uid)) {
          _remoteUsers.add(uid);
        }
      });
      context.read<RatingsCubit>().loadAttendance(widget.session.id);
    };

    _agoraService.onUserLeft = (uid, dropped) {
      if (!mounted) return;
      if (dropped) return;
      setState(() {
        _remoteUsers.remove(uid);
        _remoteVideoEnabled.remove(uid);
      });
      // لا نفتح تقرير الحضور عند خروج طالب — يظهر فقط عند إنهاء المعلم أو انتهاء وقت المقرأة
      context.read<RatingsCubit>().loadAttendance(widget.session.id);
    };

    _agoraService.onRemoteVideoChanged = (uid, enabled) {
      if (!mounted) return;
      setState(() {
        _remoteVideoEnabled[uid] = enabled;
      });
    };
  }

  void _setSpeakerSafe(bool enable) {
    try {
      _agoraService.setEnableSpeakerphone(enable);
    } catch (_) {}
  }

  void _calculateTimeLeft() {
    final now = DateTime.now();
    final difference = widget.session.endTime.difference(now);
    if (!mounted) return;
    if (difference > Duration.zero) {
      _hadPositiveTimeLeft = true;
      setState(() {
        _timeLeft = difference;
      });
    } else {
      setState(() {
        _timeLeft = Duration.zero;
      });
      if (_hadPositiveTimeLeft && !_hasTriggeredTimeoutEnd) {
        _hasTriggeredTimeoutEnd = true;
        _showEndSessionDialog(context);
      }
    }
  }

  @override
  void dispose() {
    _timer.cancel();
    _agoraService.onUserJoined = null;
    _agoraService.onUserLeft = null;
    _agoraService.onRemoteVideoChanged = null;
    super.dispose();
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    String twoDigitMinutes = twoDigits(duration.inMinutes.remainder(60));
    String twoDigitSeconds = twoDigits(duration.inSeconds.remainder(60));
    return "${twoDigits(duration.inHours)}:$twoDigitMinutes:$twoDigitSeconds";
  }

  AttendanceStudent? _findStudentByUid(int uid) {
    final list = _attendanceData?.data;
    if (list == null) return null;
    for (final s in list) {
      if (s.effectiveUid == uid) return s;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<RatingsCubit, RatingsState>(
      listener: (context, state) {
        if (state is RatingsAttendanceLoaded) {
          setState(() {
            _attendanceData = state.attendance;
          });
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        endDrawer: _buildAttendanceDrawer(context),
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xFF0F172A),
                Color(0xFF132238),
                Color(0xFF0B1120),
              ],
            ),
          ),
          child: SafeArea(
            child: Column(
              children: [
                // Top Header (لا يتداخل مع الكاردات نهائياً)
                Container(
                  padding: EdgeInsets.fromLTRB(14.w, 10.h, 14.w, 14.h),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.22),
                    border: Border(
                      bottom: BorderSide(
                          color: Colors.white.withValues(alpha: 0.06)),
                    ),
                  ),
                  child: Row(
                    children: [
                      _headerIconButton(
                        icon: Icons.arrow_back_ios_new_rounded,
                        onTap: () => Navigator.pop(context),
                      ),
                      SizedBox(width: 10.w),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.session.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16.sp,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                                letterSpacing: 0.2,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            SizedBox(height: 6.h),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (widget.agoraData.isRecording) ...[
                                  Container(
                                    padding: EdgeInsets.symmetric(
                                        horizontal: 8.w, vertical: 3.h),
                                    decoration: BoxDecoration(
                                      color: Colors.red.withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(20.r),
                                      border: Border.all(
                                          color: Colors.red
                                              .withValues(alpha: 0.55)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                          width: 6.w,
                                          height: 6.w,
                                          decoration: const BoxDecoration(
                                            color: Colors.red,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        SizedBox(width: 4.w),
                                        Text(
                                          'REC',
                                          style: TextStyle(
                                            fontSize: 10.sp,
                                            color: Colors.red.shade200,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  SizedBox(width: 8.w),
                                ],
                                Container(
                                  padding: EdgeInsets.symmetric(
                                      horizontal: 10.w, vertical: 3.h),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(20.r),
                                    border: Border.all(
                                        color: Colors.white
                                            .withValues(alpha: 0.08)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.timer_outlined,
                                        size: 13.sp,
                                        color: _timeLeft.inMinutes < 5
                                            ? Colors.red.shade300
                                            : Colors.tealAccent.shade100,
                                      ),
                                      SizedBox(width: 4.w),
                                      Text(
                                        _formatDuration(_timeLeft),
                                        style: TextStyle(
                                          fontSize: 12.sp,
                                          color: _timeLeft.inMinutes < 5
                                              ? Colors.red.shade300
                                              : Colors.white,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      SizedBox(width: 10.w),
                      Builder(
                        builder: (context) => InkWell(
                          onTap: () => Scaffold.of(context).openEndDrawer(),
                          borderRadius: BorderRadius.circular(14.r),
                          child: Container(
                            padding: EdgeInsets.symmetric(
                                horizontal: 11.w, vertical: 8.h),
                            decoration: BoxDecoration(
                              color: ColorsManager.primaryColor
                                  .withValues(alpha: 0.28),
                              borderRadius: BorderRadius.circular(14.r),
                              border: Border.all(
                                color: ColorsManager.primaryColor
                                    .withValues(alpha: 0.6),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.people_alt_rounded,
                                    color: Colors.white, size: 17.sp),
                                SizedBox(width: 5.w),
                                Text(
                                  '${_remoteUsers.length}',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 12.5.sp,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Grid of Teacher + Connected Students (أسفل الهيدر بمسافة مريحة)
                Expanded(
                  child: GridView.builder(
                    padding: EdgeInsets.fromLTRB(16.w, 22.h, 16.w, 18.h),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      childAspectRatio: 0.80,
                      crossAxisSpacing: 14.w,
                      mainAxisSpacing: 14.h,
                    ),
                    itemCount: _remoteUsers.length + 1,
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return _buildLocalUserTile(context);
                      }
                      final remoteUid = _remoteUsers[index - 1];
                      return _buildRemoteUserTile(context, remoteUid);
                    },
                  ),
                ),

                // Bottom Floating Controls Dock
                Padding(
                  padding: EdgeInsets.fromLTRB(16.w, 4.h, 16.w, 16.h),
                  child: Container(
                    padding:
                        EdgeInsets.symmetric(vertical: 12.h, horizontal: 8.w),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B).withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(26.r),
                      border: Border.all(
                          color: Colors.white.withValues(alpha: 0.12)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.45),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _buildControlBtn(
                          icon: _isMuted ? Icons.mic_off : Icons.mic,
                          label: _isMuted ? 'مكتوم' : 'المايك',
                          color: Colors.white,
                          bgColor: _isMuted
                              ? Colors.red
                              : Colors.white.withValues(alpha: 0.14),
                          onTap: () {
                            setState(() => _isMuted = !_isMuted);
                            context.read<RatingsCubit>().toggleMic(_isMuted);
                          },
                        ),
                        _buildControlBtn(
                          icon: Icons.menu_book_rounded,
                          label: 'المصحف',
                          color: Colors.white,
                          bgColor: Colors.white.withValues(alpha: 0.14),
                          onTap: () {
                            Navigator.pushNamed(context, Routes.quran);
                          },
                        ),
                        _buildControlBtn(
                          icon:
                              _isSpeakerOn ? Icons.volume_up : Icons.volume_off,
                          label: 'السماعة',
                          color: Colors.white,
                          bgColor: _isSpeakerOn
                              ? ColorsManager.primaryColor
                              : Colors.white.withValues(alpha: 0.14),
                          onTap: () {
                            setState(() => _isSpeakerOn = !_isSpeakerOn);
                            _setSpeakerSafe(_isSpeakerOn);
                          },
                        ),
                        _buildControlBtn(
                          icon: Icons.call_end_rounded,
                          label: 'إنهاء',
                          color: Colors.white,
                          bgColor: Colors.red,
                          size: 24.sp,
                          onTap: () {
                            _showEndSessionDialog(context);
                          },
                        ),
                        _buildControlBtn(
                          icon: Icons.exit_to_app_rounded,
                          label: 'خروج',
                          color: Colors.white,
                          bgColor: Colors.white.withValues(alpha: 0.14),
                          onTap: () {
                            _showExitConfirmation(context);
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _headerIconButton({
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12.r),
      child: Container(
        padding: EdgeInsets.all(8.w),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12.r),
        ),
        child: Icon(icon, color: Colors.white, size: 18.sp),
      ),
    );
  }

  Widget _buildAttendanceDrawer(BuildContext context) {
    final students = _attendanceData?.data ?? const <AttendanceStudent>[];
    final unregisteredUids = _remoteUsers
        .where((uid) => !students.any((s) => s.effectiveUid == uid))
        .toList();

    return Drawer(
      width: 295.w,
      backgroundColor: const Color(0xFFF8FAFC),
      child: Column(
        children: [
          Container(
            padding: EdgeInsets.only(
                top: 48.h, bottom: 18.h, left: 16.w, right: 16.w),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [ColorsManager.primaryColor, Color(0xFF0F766E)],
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
              ),
            ),
            width: double.infinity,
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.refresh_rounded,
                          color: Colors.white),
                      onPressed: () => context
                          .read<RatingsCubit>()
                          .loadAttendance(widget.session.id),
                    ),
                    Expanded(
                      child: Text(
                        'attendance_list'.tr(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 17.sp,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    SizedBox(width: 40.w),
                  ],
                ),
                SizedBox(height: 12.h),
                Row(
                  children: [
                    Expanded(
                      child: _drawerStatPill(
                        label: 'إجمالي المسجلين',
                        value:
                            '${_attendanceData?.summary.totalStudents ?? students.length}',
                      ),
                    ),
                    SizedBox(width: 8.w),
                    Expanded(
                      child: _drawerStatPill(
                        label: 'متصل الآن',
                        value:
                            '${_attendanceData?.summary.activeNow ?? _remoteUsers.length}',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_attendanceData == null)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (students.isEmpty && unregisteredUids.isEmpty)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.people_outline_rounded,
                        size: 46.sp, color: Colors.grey.shade400),
                    SizedBox(height: 8.h),
                    Text(
                      'no_attendance_now'.tr(context),
                      style: TextStyle(color: Colors.grey, fontSize: 14.sp),
                    ),
                  ],
                ),
              ),
            )
          else
            Expanded(
              child: ListView(
                padding: EdgeInsets.all(14.w),
                children: [
                  ...students.map((student) {
                    final bool isOnline =
                        _remoteUsers.contains(student.effectiveUid) ||
                            student.leftAt == 'متصل حالياً';
                    final String name = student.displayName ??
                        '${'student_label'.tr(context)} ${student.effectiveUid}';
                    final String? photo = student.displayPhoto;
                    final info = student.studentInfo;

                    return Container(
                      margin: EdgeInsets.only(bottom: 10.h),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14.r),
                        border: Border.all(
                          color: isOnline
                              ? Colors.green.withValues(alpha: 0.35)
                              : Colors.grey.shade200,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.03),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Material(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14.r),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                        onTap: info != null
                            ? () => _showStudentInfoSheet(context, student)
                            : null,
                        contentPadding: EdgeInsets.symmetric(
                            horizontal: 12.w, vertical: 4.h),
                        leading: Stack(
                          children: [
                            CircleAvatar(
                              radius: 22.r,
                              backgroundColor: isOnline
                                  ? ColorsManager.primaryColor
                                      .withValues(alpha: 0.14)
                                  : Colors.grey.withValues(alpha: 0.12),
                              backgroundImage:
                                  photo != null ? NetworkImage(photo) : null,
                              child: photo == null
                                  ? Text(
                                      name.isNotEmpty
                                          ? name.characters.first
                                          : 'ط',
                                      style: TextStyle(
                                        color: isOnline
                                            ? ColorsManager.primaryColor
                                            : Colors.grey.shade700,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    )
                                  : null,
                            ),
                            Positioned(
                              bottom: 0,
                              right: 0,
                              child: Container(
                                width: 11.w,
                                height: 11.w,
                                decoration: BoxDecoration(
                                  color: isOnline ? Colors.green : Colors.grey,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                      color: Colors.white, width: 1.5),
                                ),
                              ),
                            ),
                          ],
                        ),
                        title: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5.sp,
                            fontWeight: FontWeight.bold,
                            color: const Color(0xFF1E293B),
                          ),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (info?.readingTrack != null ||
                                info?.readingLevel != null)
                              Text(
                                [info?.readingTrack, info?.readingLevel]
                                    .where((e) => e != null && e.isNotEmpty)
                                    .join(' • '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 11.sp,
                                    color: Colors.grey.shade600),
                              ),
                            Text(
                              [
                                if (student.joinedAt != null)
                                  'دخول ${student.joinedAt}',
                                if (student.durationMinutes != null)
                                  '${student.durationMinutes} د',
                              ].join(' • '),
                              style: TextStyle(
                                fontSize: 10.5.sp,
                                color: isOnline
                                    ? Colors.green.shade700
                                    : Colors.grey.shade500,
                              ),
                            ),
                          ],
                        ),
                        trailing: info != null
                            ? Icon(Icons.info_outline_rounded,
                                color: ColorsManager.primaryColor, size: 19.sp)
                            : Icon(
                                isOnline
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked,
                                color: isOnline ? Colors.green : Colors.grey,
                                size: 19.sp,
                              ),
                        ),
                      ),
                    );
                  }),
                  ...unregisteredUids.map((uid) {
                    return Container(
                      margin: EdgeInsets.only(bottom: 10.h),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14.r),
                        border: Border.all(
                            color: Colors.green.withValues(alpha: 0.35)),
                      ),
                      child: Material(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14.r),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: Colors.green.withValues(alpha: 0.12),
                          child: const Icon(Icons.person, color: Colors.green),
                        ),
                        title: Text(
                          '${'student_label'.tr(context)} $uid',
                          style: TextStyle(
                              fontSize: 13.5.sp, fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          'unregistered'.tr(context),
                          style: TextStyle(fontSize: 11.sp, color: Colors.grey),
                        ),
                        trailing: Icon(Icons.check_circle_rounded,
                            color: Colors.green, size: 19.sp),
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _drawerStatPill({required String label, required String value}) {
    return Container(
      padding: EdgeInsets.symmetric(vertical: 8.h, horizontal: 10.w),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(12.r),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              color: Colors.white,
              fontSize: 16.sp,
              fontWeight: FontWeight.bold,
            ),
          ),
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: 10.5.sp,
            ),
          ),
        ],
      ),
    );
  }

  void _showStudentInfoSheet(BuildContext context, AttendanceStudent student) {
    final info = student.studentInfo;
    final String name = student.displayName ??
        '${'student_label'.tr(context)} ${student.effectiveUid}';
    final String? photo = student.displayPhoto;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24.r)),
      ),
      builder: (sheetCtx) {
        final rows = <MapEntry<String, String>>[
          if (info?.country != null && info!.country!.isNotEmpty)
            MapEntry('الدولة', info.country!),
          if (info?.age != null) MapEntry('العمر', '${info!.age} سنة'),
          if (info?.readingTrack != null && info!.readingTrack!.isNotEmpty)
            MapEntry('المسار', info.readingTrack!),
          if (info?.readingLevel != null && info!.readingLevel!.isNotEmpty)
            MapEntry('المستوى', info.readingLevel!),
          if (info?.readingType != null && info!.readingType!.isNotEmpty)
            MapEntry('الرواية / القراءة', info.readingType!),
          if (info?.memorizedAmount != null &&
              info!.memorizedAmount!.isNotEmpty)
            MapEntry('مقدار الحفظ', info.memorizedAmount!),
          if (info?.planName != null && info!.planName!.isNotEmpty)
            MapEntry('الخطة', info.planName!),
          if (info?.qualification != null && info!.qualification!.isNotEmpty)
            MapEntry('المؤهل', info.qualification!),
          if (student.joinedAt != null)
            MapEntry('وقت الدخول', student.joinedAt!),
          if (student.durationMinutes != null)
            MapEntry('مدة الحضور', '${student.durationMinutes} دقيقة'),
        ];

        return Padding(
          padding: EdgeInsets.fromLTRB(20.w, 14.h, 20.w, 24.h),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40.w,
                height: 4.h,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(10.r),
                ),
              ),
              SizedBox(height: 16.h),
              Row(
                children: [
                  CircleAvatar(
                    radius: 28.r,
                    backgroundColor:
                        ColorsManager.primaryColor.withValues(alpha: 0.14),
                    backgroundImage:
                        photo != null ? NetworkImage(photo) : null,
                    child: photo == null
                        ? Text(
                            name.isNotEmpty ? name.characters.first : 'ط',
                            style: TextStyle(
                              fontSize: 20.sp,
                              fontWeight: FontWeight.bold,
                              color: ColorsManager.primaryColor,
                            ),
                          )
                        : null,
                  ),
                  SizedBox(width: 14.w),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: TextStyle(
                            fontSize: 16.sp,
                            fontWeight: FontWeight.bold,
                            color: const Color(0xFF0F172A),
                          ),
                        ),
                        if (info?.professionalStatus != null &&
                            info!.professionalStatus!.isNotEmpty)
                          Text(
                            info.professionalStatus!,
                            style: TextStyle(
                              fontSize: 12.sp,
                              color: Colors.grey.shade600,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: 16.h),
              if (rows.isEmpty)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 12.h),
                  child: Text(
                    'لا توجد بيانات إضافية للطالب',
                    style: TextStyle(color: Colors.grey, fontSize: 13.sp),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: rows.length,
                    separatorBuilder: (_, __) => Divider(
                        height: 14.h, color: Colors.grey.shade100),
                    itemBuilder: (_, idx) {
                      final entry = rows[idx];
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            entry.key,
                            style: TextStyle(
                              fontSize: 12.5.sp,
                              color: Colors.grey.shade600,
                            ),
                          ),
                          Flexible(
                            child: Text(
                              entry.value,
                              textAlign: TextAlign.end,
                              style: TextStyle(
                                fontSize: 13.sp,
                                fontWeight: FontWeight.w600,
                                color: const Color(0xFF1E293B),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  void _showExitConfirmation(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('exit_room'.tr(context)),
        content: Text('exit_room_confirm'.tr(context)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text('cancel'.tr(context)),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(dialogContext);
              await _agoraService.leaveChannel();
              if (context.mounted) Navigator.pop(context);
            },
            child: Text('exit'.tr(context),
                style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  void _showEndSessionDialog(BuildContext context) {
    List<AttendanceStudent> studentsToTakeAttendance = [];

    if (_attendanceData != null && _attendanceData!.data.isNotEmpty) {
      studentsToTakeAttendance = _attendanceData!.data;
    } else {
      studentsToTakeAttendance = _remoteUsers
          .map((uid) => AttendanceStudent(
              id: uid,
              uid: uid,
              studentName: '${'student_label'.tr(context)} $uid'))
          .toList();
    }

    if (studentsToTakeAttendance.isEmpty) {
      _showSimpleEndDialog(context);
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => MaqraaAttendanceDialog(
        students: studentsToTakeAttendance,
        sessionTitle: widget.session.title,
        onSave: (attendance, notes) {
          Navigator.pop(dialogContext);
          Navigator.pop(context);
          context.read<RatingsCubit>().endMaqraaWithReport(
                attendance: attendance,
                notes: notes,
              );
        },
      ),
    );
  }

  void _showSimpleEndDialog(BuildContext context) {
    final ratingsCubit = context.read<RatingsCubit>();
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('end_maqraa'.tr(context)),
        content: Text('end_session_only_confirm'.tr(context)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text('cancel'.tr(context)),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              Navigator.pop(context);
              ratingsCubit.endMaqraa();
            },
            child: Text('end_session'.tr(context),
                style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  Widget _badge(String text, {bool isOnline = false}) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 5.h),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(12.r),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (isOnline) ...[
            Container(
              width: 6.w,
              height: 6.w,
              decoration: const BoxDecoration(
                color: Colors.greenAccent,
                shape: BoxShape.circle,
              ),
            ),
            SizedBox(width: 5.w),
          ],
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: 11.sp,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocalUserTile(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1A2942), Color(0xFF0F172A)],
        ),
        borderRadius: BorderRadius.circular(20.r),
        border: Border.all(color: ColorsManager.primaryColor, width: 1.8),
        boxShadow: [
          BoxShadow(
            color: ColorsManager.primaryColor.withValues(alpha: 0.18),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(18.r),
            child: !_isCameraOff
                ? AgoraVideoView(
                    controller: VideoViewController(
                      rtcEngine: _agoraService.engine,
                      canvas: const VideoCanvas(uid: 0),
                    ),
                  )
                : Center(
                    child: Container(
                      padding: EdgeInsets.all(3.w),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: ColorsManager.primaryColor
                              .withValues(alpha: 0.6),
                          width: 2,
                        ),
                      ),
                      child: CircleAvatar(
                        radius: 30.r,
                        backgroundColor:
                            ColorsManager.primaryColor.withValues(alpha: 0.25),
                        child: Text(
                          'you'.tr(context),
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16.sp,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
          Positioned(
            bottom: 10.h,
            left: 8.w,
            right: 8.w,
            child: Center(
              child: _badge('you_teacher'.tr(context), isOnline: true),
            ),
          ),
          if (_isMuted)
            Positioned(
              top: 10.h,
              right: 10.w,
              child: Container(
                padding: EdgeInsets.all(6.w),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.88),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.mic_off, color: Colors.white, size: 14.sp),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRemoteUserTile(BuildContext context, int uid) {
    final student = _findStudentByUid(uid);
    final String studentName =
        student?.displayName ?? '${'student_label'.tr(context)} $uid';
    final String? photo = student?.displayPhoto;
    final info = student?.studentInfo;
    final bool hasVideo = _remoteVideoEnabled[uid] == true;

    return GestureDetector(
      onTap: student?.studentInfo != null
          ? () => _showStudentInfoSheet(context, student!)
          : null,
      child: Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1E293B), Color(0xFF0F172A)],
          ),
          borderRadius: BorderRadius.circular(20.r),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.12),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.25),
              blurRadius: 12,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Stack(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(19.r),
              child: hasVideo
                  ? AgoraVideoView(
                      controller: VideoViewController.remote(
                        rtcEngine: _agoraService.engine,
                        canvas: VideoCanvas(uid: uid),
                        connection: RtcConnection(
                            channelId: widget.agoraData.channelName),
                      ),
                    )
                  : Center(
                      child: Padding(
                        padding: EdgeInsets.only(
                            left: 10.w, right: 10.w, bottom: 26.h),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: EdgeInsets.all(3.w),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.tealAccent
                                      .withValues(alpha: 0.45),
                                  width: 1.8,
                                ),
                              ),
                              child: CircleAvatar(
                                radius: 32.r,
                                backgroundColor: ColorsManager.primaryColor
                                    .withValues(alpha: 0.22),
                                backgroundImage:
                                    photo != null ? NetworkImage(photo) : null,
                                child: photo == null
                                    ? Text(
                                        studentName.isNotEmpty
                                            ? studentName.characters.first
                                            : 'ط',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 22.sp,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      )
                                    : null,
                              ),
                            ),
                            if (info?.readingTrack != null &&
                                info!.readingTrack!.isNotEmpty) ...[
                              SizedBox(height: 8.h),
                              Container(
                                padding: EdgeInsets.symmetric(
                                    horizontal: 8.w, vertical: 2.h),
                                decoration: BoxDecoration(
                                  color: ColorsManager.primaryColor
                                      .withValues(alpha: 0.22),
                                  borderRadius: BorderRadius.circular(10.r),
                                ),
                                child: Text(
                                  info.readingTrack!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.tealAccent.shade100,
                                    fontSize: 10.sp,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
            ),
            if (student?.studentInfo != null)
              Positioned(
                top: 10.h,
                right: 10.w,
                child: Container(
                  padding: EdgeInsets.all(5.w),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.45),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.info_outline_rounded,
                      color: Colors.white70, size: 14.sp),
                ),
              ),
            Positioned(
              bottom: 10.h,
              left: 8.w,
              right: 8.w,
              child: Center(
                child: _badge(studentName, isOnline: true),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildControlBtn({
    required IconData icon,
    required String label,
    required Color color,
    required Color bgColor,
    required VoidCallback onTap,
    double? size,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18.r),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: EdgeInsets.all(11.w),
            decoration: BoxDecoration(
              color: bgColor,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: size ?? 22.sp),
          ),
          SizedBox(height: 4.h),
          Text(
            label,
            style: TextStyle(
              color: Colors.white70,
              fontSize: 10.sp,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
