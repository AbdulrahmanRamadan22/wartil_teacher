import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:waratel_app/core/theming/colors.dart';
import 'package:waratel_app/features/localization/data/app_localizations.dart';
import 'package:waratel_app/features/ratings/data/models/session_model.dart';

class MaqraaAttendanceDialog extends StatefulWidget {
  final List<AttendanceStudent> students;
  final String sessionTitle;
  final Function(Map<int, bool> attendance, String notes) onSave;

  const MaqraaAttendanceDialog({
    super.key,
    required this.students,
    required this.sessionTitle,
    required this.onSave,
  });

  @override
  State<MaqraaAttendanceDialog> createState() => _MaqraaAttendanceDialogState();
}

class _MaqraaAttendanceDialogState extends State<MaqraaAttendanceDialog> {
  final Map<int, bool> _attendance = {};
  final TextEditingController _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    for (var student in widget.students) {
      _attendance[student.id] = student.isPresent ?? true;
    }
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  int get _presentCount => _attendance.values.where((v) => v).length;
  bool get _allSelected =>
      widget.students.isNotEmpty && _presentCount == widget.students.length;

  void _toggleAll() {
    final target = !_allSelected;
    setState(() {
      for (var student in widget.students) {
        _attendance[student.id] = target;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: EdgeInsets.symmetric(horizontal: 18.w, vertical: 24.h),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24.r)),
      clipBehavior: Clip.antiAlias,
      child: Container(
        color: Colors.white,
        width: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(20.w, 20.h, 20.w, 16.h),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    ColorsManager.primaryColor,
                    Color(0xFF0F766E),
                  ],
                  begin: Alignment.topRight,
                  end: Alignment.bottomLeft,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: EdgeInsets.all(8.w),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12.r),
                        ),
                        child: Icon(
                          Icons.fact_check_rounded,
                          color: Colors.white,
                          size: 22.sp,
                        ),
                      ),
                      SizedBox(width: 12.w),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'attendance_report'.tr(context),
                              style: TextStyle(
                                fontSize: 17.sp,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            SizedBox(height: 2.h),
                            Text(
                              widget.sessionTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.sp,
                                color: Colors.white.withValues(alpha: 0.85),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 12.h),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        padding: EdgeInsets.symmetric(
                            horizontal: 10.w, vertical: 5.h),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(20.r),
                        ),
                        child: Text(
                          'حاضر: $_presentCount / ${widget.students.length}',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12.sp,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: _toggleAll,
                        borderRadius: BorderRadius.circular(20.r),
                        child: Container(
                          padding: EdgeInsets.symmetric(
                              horizontal: 10.w, vertical: 5.h),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20.r),
                          ),
                          child: Text(
                            _allSelected ? 'إلغاء الكل' : 'تحديد الكل',
                            style: TextStyle(
                              color: ColorsManager.primaryColor,
                              fontSize: 11.5.sp,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Students list
            Padding(
              padding: EdgeInsets.fromLTRB(16.w, 14.h, 16.w, 0),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: 270.h),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: widget.students.length,
                  separatorBuilder: (_, __) => SizedBox(height: 8.h),
                  itemBuilder: (context, index) {
                    final student = widget.students[index];
                    final bool isPresent = _attendance[student.id] ?? false;
                    final String displayName = student.displayName ??
                        '${'student_label'.tr(context)} ${student.effectiveUid}';
                    final String? photo = student.displayPhoto;
                    final info = student.studentInfo;
                    final List<String> metaParts = [];
                    if (info?.readingTrack != null &&
                        info!.readingTrack!.isNotEmpty) {
                      metaParts.add(info.readingTrack!);
                    }
                    if (student.durationMinutes != null) {
                      metaParts.add('${student.durationMinutes} د');
                    } else if (student.joinedAt != null) {
                      metaParts.add('انضم ${student.joinedAt}');
                    }

                    return InkWell(
                      onTap: () {
                        setState(() {
                          _attendance[student.id] = !isPresent;
                        });
                      },
                      borderRadius: BorderRadius.circular(14.r),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: EdgeInsets.symmetric(
                            horizontal: 12.w, vertical: 10.h),
                        decoration: BoxDecoration(
                          color: isPresent
                              ? ColorsManager.primaryColor
                                  .withValues(alpha: 0.06)
                              : Colors.grey.shade50,
                          borderRadius: BorderRadius.circular(14.r),
                          border: Border.all(
                            color: isPresent
                                ? ColorsManager.primaryColor
                                    .withValues(alpha: 0.4)
                                : Colors.grey.shade200,
                          ),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 20.r,
                              backgroundColor: ColorsManager.primaryColor
                                  .withValues(alpha: 0.14),
                              backgroundImage:
                                  photo != null ? NetworkImage(photo) : null,
                              child: photo == null
                                  ? Text(
                                      displayName.isNotEmpty
                                          ? displayName.characters.first
                                          : 'ط',
                                      style: TextStyle(
                                        color: ColorsManager.primaryColor,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 15.sp,
                                      ),
                                    )
                                  : null,
                            ),
                            SizedBox(width: 10.w),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5.sp,
                                      fontWeight: FontWeight.bold,
                                      color: const Color(0xFF1E293B),
                                    ),
                                  ),
                                  if (metaParts.isNotEmpty) ...[
                                    SizedBox(height: 2.h),
                                    Text(
                                      metaParts.join(' • '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.sp,
                                        color: Colors.grey.shade600,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Checkbox(
                              value: isPresent,
                              activeColor: ColorsManager.primaryColor,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(5.r)),
                              onChanged: (val) {
                                setState(() {
                                  _attendance[student.id] = val ?? false;
                                });
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),

            // Notes & Actions
            Padding(
              padding: EdgeInsets.all(16.w),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'notes_label'.tr(context),
                    style: TextStyle(
                      fontSize: 13.sp,
                      fontWeight: FontWeight.bold,
                      color: ColorsManager.primaryColor,
                    ),
                  ),
                  SizedBox(height: 8.h),
                  TextFormField(
                    controller: _notesController,
                    maxLines: 2,
                    decoration: InputDecoration(
                      hintText: 'no_notes'.tr(context),
                      hintStyle: TextStyle(fontSize: 12.sp, color: Colors.grey),
                      filled: true,
                      fillColor: Colors.grey.shade50,
                      contentPadding: EdgeInsets.symmetric(
                          horizontal: 12.w, vertical: 10.h),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12.r),
                        borderSide: BorderSide(color: Colors.grey.shade200),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12.r),
                        borderSide: const BorderSide(
                            color: ColorsManager.primaryColor),
                      ),
                    ),
                  ),
                  SizedBox(height: 16.h),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(context),
                          style: OutlinedButton.styleFrom(
                            padding: EdgeInsets.symmetric(vertical: 12.h),
                            side: BorderSide(color: Colors.grey.shade300),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12.r)),
                          ),
                          child: Text(
                            'cancel'.tr(context),
                            style: TextStyle(
                              color: Colors.grey.shade700,
                              fontSize: 13.sp,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(width: 10.w),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton(
                          onPressed: () =>
                              widget.onSave(_attendance, _notesController.text),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: ColorsManager.primaryColor,
                            padding: EdgeInsets.symmetric(vertical: 12.h),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12.r)),
                          ),
                          child: Text(
                            'save_and_end'.tr(context),
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 13.5.sp,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
