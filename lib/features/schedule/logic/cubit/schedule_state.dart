import 'package:flutter/material.dart';
import '../../data/models/schedule_models.dart';

@immutable
abstract class ScheduleState {}

class ScheduleInitial extends ScheduleState {}

class ScheduleLoading extends ScheduleState {}

class ScheduleLoaded extends ScheduleState {
  final Map<String, List<SlotModel>> calendar;
  final SlotsPagination? pagination;
  ScheduleLoaded(this.calendar, this.pagination);
}

class ScheduleError extends ScheduleState {
  final String error;
  ScheduleError(this.error);
}

// Add Slots States
class AddSlotsLoading extends ScheduleState {
  final int completed;
  final int total;
  AddSlotsLoading({this.completed = 0, this.total = 0});
}

class AddSlotsSuccess extends ScheduleState {
  final String message;
  AddSlotsSuccess(this.message);
}

class AddSlotsPartialSuccess extends ScheduleState {
  final int succeededCount;
  final List<Map<String, String>> failedSlots;
  final String errorMessage;

  AddSlotsPartialSuccess({
    required this.succeededCount,
    required this.failedSlots,
    required this.errorMessage,
  });
}

class AddSlotsError extends ScheduleState {
  final String error;
  AddSlotsError(this.error);
}

// Delete Slot States
class DeleteSlotLoading extends ScheduleState {}

class DeleteSlotSuccess extends ScheduleState {
  final String message;
  DeleteSlotSuccess(this.message);
}

class DeleteSlotError extends ScheduleState {
  final String error;
  DeleteSlotError(this.error);
}
