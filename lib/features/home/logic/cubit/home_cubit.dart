import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:waratel_app/core/di/dependency_injection.dart';
import 'package:waratel_app/features/home/data/repos/home_repo.dart';
import 'package:waratel_app/features/home/logic/cubit/home_state.dart';
import 'package:waratel_app/features/bookings/data/models/booking_model.dart'; // Contains BookingModel & SoonResponse
import 'package:waratel_app/features/bookings/domain/repos/i_bookings_repo.dart';

import 'package:waratel_app/features/ratings/data/repos/ratings_repo.dart';
import 'package:waratel_app/features/call/data/models/call_model.dart';
import 'package:waratel_app/features/call/data/repos/calls_repo.dart';

/// HomeCubit — manages Home screen state only.
/// Follows SRP: does NOT cancel, delete or modify bookings.
class HomeCubit extends Cubit<HomeState> {
  final HomeRepo _homeRepo;
  final RatingsRepo _ratingsRepo;
  final CallsRepo _callsRepo;

  HomeCubit(
    this._homeRepo,
    this._ratingsRepo,
    this._callsRepo,
  ) : super(HomeInitial());

  bool isOnline = false;
  double averageRating = 4.5; // Default fallback

  Future<void> getInitialOnlineStatus() async {
    isOnline = await _homeRepo.getLocalOnlineStatus();
    if (!isClosed) emit(HomeOnlineStatusLoaded(isOnline));
  }

  /// Syncs local online status with the authoritative value from `/teacher/profile`.
  Future<void> syncOnlineStatus(bool serverIsOnline) async {
    await _homeRepo.saveLocalOnlineStatus(serverIsOnline);
    if (isOnline == serverIsOnline) return;
    isOnline = serverIsOnline;
    if (!isClosed) emit(HomeOnlineStatusLoaded(isOnline));
  }

  Future<void> getAverageRating() async {
    try {
      final response = await _ratingsRepo.getRatings(type: 'call');
      if (response.status) {
        averageRating = response.data.summary.averageRating.toDouble();
        if (!isClosed) emit(HomeOnlineStatusLoaded(isOnline));
      }
    } catch (e) {
      debugPrint('❌ [HOME CUBIT] Error fetching average rating: $e');
    }
  }

  Future<void> toggleOnline() async {
    if (!isClosed) emit(ToggleOnlineLoading());
    try {
      final response = await _homeRepo.toggleOnline();
      isOnline = response.data.isOnline;
      if (!isClosed) emit(ToggleOnlineSuccess(isOnline, response.message));
    } catch (e) {
      if (!isClosed) emit(ToggleOnlineError(e.toString()));
    }
  }

  BookingModel? soonBooking;

  Future<void> loadSoon() async {
    if (isClosed) return;
    if (!isClosed) emit(HomeSoonLoading());

    // Defer non-critical background loads so they don't compete with the upcoming booking query
    Future.delayed(const Duration(milliseconds: 600), () {
      if (!isClosed) {
        _safeBackground(getAverageRating);
        _safeBackground(loadRecentCalls);
      }
    });

    try {
      // Direct call to teacher/soon endpoint (fast and lightweight)
      final response = await _homeRepo.getSoon();

      // Parse using SoonResponse model (if response is null, fallback below will check /bookings)
      final soonResponse = SoonResponse.fromJson(
          response is Map<String, dynamic> ? response : {});

      BookingModel? booking = soonResponse.booking;
      final now = DateTime.now();

      bool isDisplayable(BookingModel? b) {
        if (b == null) return false;
        final status = b.bookingStatus.toLowerCase();
        if (status == 'cancelled' || b.isPast) {
          return false;
        }
        return now.isBefore(b.endDateTime);
      }

      // Fallback: إذا لم يرجع /teacher/soon جلسة، نجلب أقرب جلسة قادمة من /teacher/bookings
      if (!isDisplayable(booking)) {
        try {
          final bookingsRes = await getIt<IBookingsRepo>().getBookings();
          for (final item in bookingsRes.upcoming) {
            if (isDisplayable(item)) {
              booking = item;
              break;
            }
          }
        } catch (e) {
          debugPrint('⚠️ [HOME CUBIT] Fallback getBookings error: $e');
        }
      }

      if (!isDisplayable(booking)) {
        soonBooking = null;
        if (!isClosed) emit(HomeSoonLoaded(null));
        return;
      }

      soonBooking = booking;
      debugPrint(
          '✅ [HOME CUBIT] Soon session loaded from /teacher/soon: booking_id=${soonBooking!.bookingId}, slot_id=${soonBooking!.slotId}, date=${soonBooking!.date}, time=${soonBooking!.startTime}, can_start=${soonBooking!.callDetails?.canStart}');
      if (!isClosed) emit(HomeSoonLoaded(soonBooking));
    } catch (e) {
      debugPrint('❌ [HOME CUBIT] Error loading soon booking: $e');
      if (!isClosed) emit(HomeSoonError(e.toString()));
    }
  }

  void _safeBackground(Future<void> Function() fn) {
    fn().catchError((e) {
      debugPrint('❌ [HOME CUBIT] Background task error: $e');
    });
  }

  // ── Recent Calls ──────────────────────────────────────────────
  List<CallModel> recentCalls = [];

  Future<void> loadRecentCalls() async {
    if (isClosed) return;
    try {
      final response = await _callsRepo.getCalls(page: 1);
      if (response.status) {
        recentCalls = response.data.data.take(10).toList();
        if (!isClosed) emit(HomeRecentCallsUpdated());
      }
    } catch (e) {
      debugPrint('❌ [HOME CUBIT] Error loading recent calls: $e');
    }
  }

  void addCall(CallModel call) {
    recentCalls.insert(0, call);
    if (recentCalls.length > 10) recentCalls.removeLast();
    if (!isClosed) emit(HomeRecentCallsUpdated());
  }

  // ── Navigation ────────────────────────────────────────────────
  int currentIndex = 0;

  void changeBottomNav(int index) {
    if (currentIndex == index) return;
    currentIndex = index;
    if (!isClosed) emit(HomeChangeBottomNavState());
  }
}
