import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:waratel_app/core/app_update/app_update_service.dart';
import 'package:waratel_app/core/call/call_keepalive_service.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:waratel_app/core/di/dependency_injection.dart';
import 'package:waratel_app/core/notifications/fcm_service.dart';
import 'package:waratel_app/core/notifications/notification_navigation_helper.dart';
import 'package:waratel_app/core/routing/routers.dart';
import 'package:waratel_app/core/theming/colors.dart';
import 'package:waratel_app/core/call/call_service.dart';
import 'package:waratel_app/core/call/call_api_service.dart';
import 'package:waratel_app/core/widgets/custom_drawer.dart';
import 'package:waratel_app/features/ads/logic/cubit/ads_cubit.dart';
import 'package:waratel_app/features/home/logic/cubit/home_cubit.dart';
import 'package:waratel_app/features/home/logic/cubit/home_state.dart';
import 'package:waratel_app/features/home/ui/home_screen.dart';
import 'package:waratel_app/features/localization/data/app_localizations.dart';
import 'package:waratel_app/features/profile/logic/cubit/profile_cubit.dart';
import 'package:waratel_app/features/profile/logic/cubit/profile_state.dart';
import 'package:waratel_app/features/ratings/ui/ratings_screen.dart';
import 'package:waratel_app/features/bookings/ui/bookings_screen.dart';
import 'package:waratel_app/features/schedule/ui/schedule_screen.dart';
import 'package:waratel_app/features/wallet/ui/wallet_screen.dart';
import 'package:waratel_app/features/bookings/logic/cubit/bookings_cubit.dart';
import 'package:waratel_app/features/notifications/logic/cubit/notifications_cubit.dart';

class HomeLayout extends StatefulWidget {
  const HomeLayout({super.key});

  @override
  State<HomeLayout> createState() => _HomeLayoutState();
}

class _HomeLayoutState extends State<HomeLayout> with WidgetsBindingObserver {
  // ── Lazy Tab Loading ────────────────────────────────────────────────────────
  // Only tab 0 (HomeScreen) is mounted on launch. Other tabs are mounted only when visited,
  // preventing all background screens from firing their APIs simultaneously on boot.
  // Once mounted, they stay in memory preserving their state and scroll position.
  final Set<int> _visitedTabs = {0};
  DateTime? _lastResumeRefresh;

  @override
  void initState() {
    super.initState();
    NotificationNavigationHelper.isHomeMounted = true;
    WidgetsBinding.instance.addObserver(this);
    // 📞 Start listening to calls only after the layout is initialized
    WidgetsBinding.instance.addPostFrameCallback((_) {
      debugPrint(
          '🏠 [HOME LAYOUT] Deferring CallService listeners and data load...');
      // 1. Listen for calls using the DI instance
      CallService.listenToCallEvents(getIt<CallApiService>());
      CallService.requestCallPermissions();
      getIt<CallService>().syncIosVoipToken(getIt<CallApiService>());

      // تسجيل/تحديث توكن FCM وتنفيذ أي ضغطة إشعار واردة من الإغلاق التام
      if (getIt.isRegistered<FcmService>()) {
        unawaited(getIt<FcmService>().requestPermissionAndSyncDevice());
        unawaited(getIt<FcmService>().consumePendingNotificationTap());
      }

      // 2. Load essential initial data first, then secondary data with staggered delays
      // نؤجل البيانات الثانوية قليلاً حتى ينتهي اشتراك Pusher (/broadcasting/auth) بدون تزاحم
      Future.delayed(const Duration(milliseconds: 250), () async {
        if (!mounted) return;
        debugPrint('🏠 [HOME LAYOUT] Starting essential data load (Profile & Next Booking)...');

        // Priority 1: Profile & Soon Booking (Essential for Home UI)
        getIt<ProfileCubit>().getProfile();
        getIt<HomeCubit>().loadSoon();
        getIt<HomeCubit>().getInitialOnlineStatus();

        // Priority 2: Secondary data (Ads & Notifications) after Pusher & Home are settled
        await Future.delayed(const Duration(milliseconds: 2500));
        if (!mounted) return;
        debugPrint('🏠 [HOME LAYOUT] Loading secondary data (Ads & Notifications)...');
        getIt<AdsCubit>().getAds();
        getIt<NotificationsCubit>().loadNotifications();
        unawaited(
          AppUpdateService.instance.checkAndPromptIfNeeded(forceNetwork: false),
        );
      });
    });
  }

  @override
  void dispose() {
    NotificationNavigationHelper.isHomeMounted = false;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      getIt<CallService>().ensureConnected();
      getIt<CallService>().syncIosVoipToken(getIt<CallApiService>());
      if (getIt.isRegistered<FcmService>()) {
        unawaited(getIt<FcmService>().syncDeviceToken());
      }
      if (!AppUpdateService.instance.isForceDialogOpen) {
        unawaited(
          AppUpdateService.instance.checkAndPromptIfNeeded(
            allowOptional: false,
            forceNetwork: false,
          ),
        );
      }
      final now = DateTime.now();
      if (_lastResumeRefresh == null ||
          now.difference(_lastResumeRefresh!) > const Duration(seconds: 15)) {
        _lastResumeRefresh = now;
        getIt<ProfileCubit>().refreshProfile();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider.value(value: getIt<HomeCubit>()),
        BlocProvider.value(value: getIt<ProfileCubit>()),
        BlocProvider.value(value: getIt<NotificationsCubit>()),
        BlocProvider.value(value: getIt<AdsCubit>()),
        BlocProvider.value(value: getIt<BookingsCubit>()),
      ],
      child: BlocListener<ProfileCubit, ProfileState>(
        listener: (context, state) {
          if (state is ProfileLoaded) {
            final serverOnline = state.profileResponse.profile?.isOnline;
            if (serverOnline != null) {
              getIt<HomeCubit>().syncOnlineStatus(serverOnline);
            }
          } else if (state is LogoutSuccess) {
            // إيقاف خدمة الخلفية عند تسجيل الخروج
            CallKeepaliveService.stop();
            Navigator.pushNamedAndRemoveUntil(
              context,
              Routes.login,
              (route) => false,
            );
          } else if (state is LogoutError) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(state.error),
                backgroundColor: ColorsManager.errorColor,
              ),
            );
          }
        },
        child: BlocBuilder<HomeCubit, HomeState>(
          buildWhen: (_, curr) => curr is HomeChangeBottomNavState,
          builder: (context, _) {
            final cubit = context.read<HomeCubit>();
            _visitedTabs.add(cubit.currentIndex);

            return Stack(
              children: [
                Scaffold(
                  backgroundColor: ColorsManager.backgroundColor,
                  drawer: const CustomDrawer(),
                  body: IndexedStack(
                    index: cubit.currentIndex,
                    children: [
                      const RepaintBoundary(child: HomeScreen()), // 0 — الرئيسية
                      _visitedTabs.contains(1)
                          ? const RepaintBoundary(child: ScheduleScreen()) // 1 — جدولي
                          : const SizedBox.shrink(),
                      _visitedTabs.contains(2)
                          ? const RepaintBoundary(child: BookingsScreen()) // 2 — جلساتي
                          : const SizedBox.shrink(),
                      _visitedTabs.contains(3)
                          ? const RepaintBoundary(child: RatingsScreen()) // 3 — المقرأة
                          : const SizedBox.shrink(),
                      _visitedTabs.contains(4)
                          ? const RepaintBoundary(child: WalletScreen()) // 4 — المحفظة
                          : const SizedBox.shrink(),
                    ],
                  ),
                  bottomNavigationBar: _BottomNav(cubit: cubit),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

// ── Sub-widgets extracted so they never participate in unrelated rebuilds ───

class _BottomNav extends StatelessWidget {
  const _BottomNav({required this.cubit});
  final HomeCubit cubit;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.07),
            blurRadius: 12,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: BottomNavigationBar(
        currentIndex: cubit.currentIndex,
        onTap: cubit.changeBottomNav,
        type: BottomNavigationBarType.fixed,
        backgroundColor: Colors.white,
        selectedItemColor: ColorsManager.primaryColor,
        unselectedItemColor: ColorsManager.textSecondaryColor,
        elevation: 0,
        selectedLabelStyle: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 11.sp,
          fontFamily: 'Cairo',
        ),
        unselectedLabelStyle: TextStyle(
          fontSize: 11.sp,
          fontFamily: 'Cairo',
        ),
        items: [
          BottomNavigationBarItem(
            icon: const Icon(Icons.home_outlined),
            activeIcon: const Icon(Icons.home_rounded),
            label: 'home'.tr(context),
          ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.calendar_today_outlined),
            activeIcon: const Icon(Icons.calendar_today),
            label: 'schedule'.tr(context),
          ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.assignment_outlined),
            activeIcon: const Icon(Icons.assignment),
            label: 'sessions'.tr(context),
          ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.menu_book_outlined),
            activeIcon: const Icon(Icons.menu_book),
            label: 'maqraa'.tr(context),
          ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.account_balance_wallet_outlined),
            activeIcon: const Icon(Icons.account_balance_wallet),
            label: 'wallet'.tr(context),
          ),
        ],
      ),
    );
  }
}

