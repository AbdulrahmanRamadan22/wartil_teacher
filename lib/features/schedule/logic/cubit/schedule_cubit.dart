import 'package:flutter_bloc/flutter_bloc.dart';
import '../../data/repos/schedule_repo.dart';
import '../../data/models/schedule_models.dart';
import 'schedule_state.dart';

class ScheduleCubit extends Cubit<ScheduleState> {
  final ScheduleRepo scheduleRepo;

  ScheduleCubit(this.scheduleRepo) : super(ScheduleInitial());

  Map<String, List<SlotModel>> calendar = {};

  Future<void> loadSchedule({
    int page = 1,
    int perPage = 15,
    bool showLoading = true,
  }) async {
    if (showLoading && !isClosed) emit(ScheduleLoading());
    try {
      final response =
          await scheduleRepo.getMySlots(page: page, perPage: perPage);

      if (response.status && response.data != null) {
        calendar = response.data!.calendar;
        if (!isClosed) {
          emit(ScheduleLoaded(calendar, response.data!.pagination));
        }
      } else if (response.status && response.data == null) {
        calendar = {};
        if (!isClosed) emit(ScheduleLoaded(calendar, null));
      } else {
        if (!isClosed) emit(ScheduleError(response.message));
      }
    } catch (e) {
      if (!isClosed) {
        emit(ScheduleError(e.toString().replaceFirst('Exception: ', '')));
      }
    }
  }

  Future<void> addSlots({
    required String date,
    required List<Map<String, String>> slots,
  }) async {
    final total = slots.length;
    if (!isClosed) emit(AddSlotsLoading(completed: 0, total: total));
    try {
      final result = await scheduleRepo.addBatchSlots(
        date: date,
        slots: slots,
        onProgress: (completed, totalCount) {
          if (!isClosed) {
            emit(AddSlotsLoading(completed: completed, total: totalCount));
          }
        },
      );

      if (result.isFullSuccess) {
        final msg = result.succeededCount == 1
            ? 'تم إضافة الموعد بنجاح'
            : 'تم إضافة ${result.succeededCount} موعد بنجاح';
        if (!isClosed) emit(AddSlotsSuccess(msg));
        await loadSchedule(showLoading: false);
        return;
      }

      if (result.isPartialSuccess) {
        if (!isClosed) {
          emit(
            AddSlotsPartialSuccess(
              succeededCount: result.succeededCount,
              failedSlots: result.failedSlots,
              errorMessage:
                  result.firstErrorMessage ?? 'تعذر حفظ بعض المواعيد',
            ),
          );
        }
        await loadSchedule(showLoading: false);
        return;
      }

      if (!isClosed) {
        emit(
          AddSlotsError(
            result.firstErrorMessage ?? 'فشل في إضافة المواعيد. حاول مجدداً',
          ),
        );
      }
    } catch (e) {
      if (!isClosed) {
        emit(AddSlotsError(e.toString().replaceFirst('Exception: ', '')));
      }
    }
  }

  Future<void> deleteSlot(int slotId) async {
    if (!isClosed) emit(DeleteSlotLoading());
    try {
      final response = await scheduleRepo.deleteSlot(slotId);

      if (response.status) {
        if (!isClosed) emit(DeleteSlotSuccess(response.message));
        // Reload schedule after deleting
        await loadSchedule();
      } else {
        if (!isClosed) emit(DeleteSlotError(response.message));
      }
    } catch (e) {
      if (!isClosed) {
        emit(DeleteSlotError(e.toString().replaceFirst('Exception: ', '')));
      }
    }
  }

  Future<void> deleteSlotsByDay(String date) async {
    if (!isClosed) emit(DeleteSlotLoading());
    try {
      final response = await scheduleRepo.deleteSlotsByDay(date);

      if (response.status) {
        if (!isClosed) emit(DeleteSlotSuccess(response.message));
        // Reload schedule after deleting
        await loadSchedule();
      } else {
        if (!isClosed) emit(DeleteSlotError(response.message));
      }
    } catch (e) {
      if (!isClosed) {
        emit(DeleteSlotError(e.toString().replaceFirst('Exception: ', '')));
      }
    }
  }
}
