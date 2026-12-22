import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:waratel_app/core/di/dependency_injection.dart';
import 'package:waratel_app/core/notifications/notification_navigation_helper.dart';
import 'package:waratel_app/core/theming/colors.dart';
import 'package:waratel_app/core/widgets/custom_app_header.dart';
import 'package:waratel_app/features/wallet/data/models/wallet_models.dart';
import 'package:waratel_app/features/wallet/logic/cubit/wallet_cubit.dart';
import 'package:waratel_app/features/wallet/logic/cubit/wallet_state.dart';
import 'package:waratel_app/features/wallet/ui/withdrawal_bottom_sheet.dart';
import '../../localization/data/app_localizations.dart';

enum _WalletFilter { all, pending, approved, rejected, cancelled }

class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key});

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  late final WalletCubit _cubit;
  _WalletFilter _selectedFilter = _WalletFilter.all;

  @override
  void initState() {
    super.initState();
    _cubit = getIt<WalletCubit>()..getWalletData();
    NotificationNavigationHelper.walletRefreshTrigger
        .addListener(_onExternalRefresh);
  }

  void _onExternalRefresh() {
    if (mounted) {
      _cubit.getWalletData();
    }
  }

  @override
  void dispose() {
    NotificationNavigationHelper.walletRefreshTrigger
        .removeListener(_onExternalRefresh);
    _cubit.close();
    super.dispose();
  }

  _WalletFilter _normalizeStatus(String? rawStatus) {
    final s = (rawStatus ?? '').trim().toLowerCase();
    if (s.contains('pending') || s.contains('قيد الانتظار') || s.contains('معلق')) {
      return _WalletFilter.pending;
    }
    if (s.contains('approved') ||
        s.contains('accept') ||
        s.contains('completed') ||
        s.contains('paid') ||
        s.contains('مواف') ||
        s.contains('مكتمل') ||
        s.contains('تم')) {
      return _WalletFilter.approved;
    }
    if (s.contains('reject') || s.contains('مرفوض')) {
      return _WalletFilter.rejected;
    }
    if (s.contains('cancel') || s.contains('ملغ')) {
      return _WalletFilter.cancelled;
    }
    return _WalletFilter.all;
  }

  String _localizedStatus(BuildContext context, String? rawStatus) {
    switch (_normalizeStatus(rawStatus)) {
      case _WalletFilter.pending:
        return 'status_pending'.tr(context);
      case _WalletFilter.approved:
        return 'status_approved'.tr(context);
      case _WalletFilter.rejected:
        return 'status_rejected'.tr(context);
      case _WalletFilter.cancelled:
        return 'status_cancelled'.tr(context);
      case _WalletFilter.all:
        return rawStatus ?? '';
    }
  }

  Color _statusColor(_WalletFilter status) {
    switch (status) {
      case _WalletFilter.pending:
        return const Color(0xFFD97706);
      case _WalletFilter.approved:
        return const Color(0xFF059669);
      case _WalletFilter.rejected:
        return const Color(0xFFDC2626);
      case _WalletFilter.cancelled:
        return const Color(0xFF64748B);
      case _WalletFilter.all:
        return ColorsManager.primaryColor;
    }
  }

  IconData _statusIcon(_WalletFilter status) {
    switch (status) {
      case _WalletFilter.pending:
        return Icons.hourglass_top_rounded;
      case _WalletFilter.approved:
        return Icons.check_circle_rounded;
      case _WalletFilter.rejected:
        return Icons.cancel_rounded;
      case _WalletFilter.cancelled:
        return Icons.block_rounded;
      case _WalletFilter.all:
        return Icons.arrow_upward_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider.value(
      value: _cubit,
      child: BlocListener<WalletCubit, WalletState>(
        listener: (context, state) {
          if (state is CancelRequestSuccess) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(state.message),
                backgroundColor: Colors.green,
                behavior: SnackBarBehavior.floating,
              ),
            );
          } else if (state is CancelRequestError) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(state.message),
                backgroundColor: Colors.red,
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        },
        child: BlocBuilder<WalletCubit, WalletState>(
          buildWhen: (previous, current) =>
              current is WalletLoading ||
              current is WalletSuccess ||
              current is WalletError,
          builder: (context, state) {
            if (state is WalletLoading) {
              return Column(
                children: [
                  CustomAppHeader(title: 'wallet_title'.tr(context)),
                  const Expanded(
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ],
              );
            } else if (state is WalletError) {
              return Column(
                children: [
                  CustomAppHeader(title: 'wallet_title'.tr(context)),
                  Expanded(
                    child: Center(
                      child: Padding(
                        padding: EdgeInsets.all(24.w),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.error_outline_rounded,
                                size: 48.sp, color: Colors.red.shade300),
                            SizedBox(height: 12.h),
                            Text(
                              state.message,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 14.sp,
                                color: ColorsManager.textSecondaryColor,
                              ),
                            ),
                            SizedBox(height: 16.h),
                            ElevatedButton.icon(
                              onPressed: () =>
                                  context.read<WalletCubit>().getWalletData(),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: ColorsManager.primaryColor,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12.r)),
                              ),
                              icon: const Icon(Icons.refresh_rounded),
                              label: Text('retry'.tr(context)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            } else if (state is WalletSuccess) {
              final wallet = state.walletData.wallet;
              final allWithdrawals = state.walletData.recentWithdrawals;
              final filteredWithdrawals = _selectedFilter == _WalletFilter.all
                  ? allWithdrawals
                  : allWithdrawals
                      .where((w) => _normalizeStatus(w.status) == _selectedFilter)
                      .toList();

              return Column(
                children: [
                  CustomAppHeader(title: 'wallet_title'.tr(context)),
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: () =>
                          context.read<WalletCubit>().getWalletData(),
                      child: SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 28.h),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildLuxuryBalanceCard(context, wallet),
                            SizedBox(height: 22.h),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'transaction_history'.tr(context),
                                  style: TextStyle(
                                    fontSize: 17.sp,
                                    fontWeight: FontWeight.bold,
                                    color: ColorsManager.textPrimaryColor,
                                  ),
                                ),
                                Container(
                                  padding: EdgeInsets.symmetric(
                                      horizontal: 10.w, vertical: 4.h),
                                  decoration: BoxDecoration(
                                    color: ColorsManager.primaryColor
                                        .withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(20.r),
                                  ),
                                  child: Text(
                                    '${filteredWithdrawals.length}',
                                    style: TextStyle(
                                      fontSize: 12.sp,
                                      fontWeight: FontWeight.bold,
                                      color: ColorsManager.primaryColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: 12.h),
                            _buildFilterChips(context, allWithdrawals),
                            SizedBox(height: 14.h),
                            if (allWithdrawals.isEmpty)
                              _buildEmptyState(
                                context,
                                'no_transactions'.tr(context),
                              )
                            else if (filteredWithdrawals.isEmpty)
                              _buildEmptyState(
                                context,
                                'no_filtered_transactions'.tr(context),
                              )
                            else
                              ...filteredWithdrawals.map(
                                (withdrawal) => _buildTransactionItem(
                                    context, withdrawal),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            }
            return const SizedBox.shrink();
          },
        ),
      ),
    );
  }

  Widget _buildLuxuryBalanceCard(BuildContext context, Wallet wallet) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [
            Color(0xFF064E3B),
            Color(0xFF0D9488),
            Color(0xFF14B8A6),
          ],
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ),
        borderRadius: BorderRadius.circular(24.r),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0D9488).withValues(alpha: 0.32),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24.r),
        child: Stack(
          children: [
            Positioned(
              top: -30.h,
              left: -30.w,
              child: Container(
                width: 130.w,
                height: 130.w,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.08),
                ),
              ),
            ),
            Positioned(
              bottom: -45.h,
              right: -25.w,
              child: Container(
                width: 160.w,
                height: 160.w,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.06),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.all(20.w),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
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
                              Icons.account_balance_wallet_rounded,
                              color: Colors.white,
                              size: 20.sp,
                            ),
                          ),
                          SizedBox(width: 10.w),
                          Text(
                            'current_balance'.tr(context),
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.88),
                              fontSize: 14.sp,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                      Container(
                        padding: EdgeInsets.symmetric(
                            horizontal: 10.w, vertical: 4.h),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(20.r),
                        ),
                        child: Text(
                          wallet.currency,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11.5.sp,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 16.h),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        '${wallet.currentBalance}',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 34.sp,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5,
                        ),
                      ),
                      SizedBox(width: 6.w),
                      Text(
                        wallet.currency,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: 15.sp,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 16.h),
                  _buildStatPill(
                    icon: Icons.timer_outlined,
                    label: 'minutes'.tr(context).replaceAll(':', ''),
                    value: '${wallet.totalMinutes}',
                  ),
                  SizedBox(height: 18.h),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () => showWithdrawalSheet(
                          context, context.read<WalletCubit>()),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF065F46),
                        elevation: 0,
                        padding: EdgeInsets.symmetric(vertical: 12.h),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14.r),
                        ),
                      ),
                      icon: Icon(Icons.arrow_outward_rounded, size: 19.sp),
                      label: Text(
                        'withdraw'.tr(context),
                        style: TextStyle(
                          fontSize: 14.5.sp,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatPill({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 9.h),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: Row(
        children: [
          Icon(icon, color: Colors.white, size: 17.sp),
          SizedBox(width: 8.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.8),
                    fontSize: 10.5.sp,
                  ),
                ),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5.sp,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChips(
    BuildContext context,
    List<WithdrawalRequest> allWithdrawals,
  ) {
    final filters = [
      (_WalletFilter.all, 'all'.tr(context)),
      (_WalletFilter.pending, 'status_pending'.tr(context)),
      (_WalletFilter.approved, 'status_approved'.tr(context)),
      (_WalletFilter.rejected, 'status_rejected'.tr(context)),
      (_WalletFilter.cancelled, 'status_cancelled'.tr(context)),
    ];

    int countFor(_WalletFilter f) {
      if (f == _WalletFilter.all) return allWithdrawals.length;
      return allWithdrawals
          .where((w) => _normalizeStatus(w.status) == f)
          .length;
    }

    return SizedBox(
      height: 38.h,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: filters.length,
        separatorBuilder: (_, __) => SizedBox(width: 8.w),
        itemBuilder: (context, index) {
          final (filter, label) = filters[index];
          final bool isSelected = _selectedFilter == filter;
          final int count = countFor(filter);

          return InkWell(
            onTap: () => setState(() => _selectedFilter = filter),
            borderRadius: BorderRadius.circular(20.r),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 7.h),
              decoration: BoxDecoration(
                color: isSelected
                    ? ColorsManager.primaryColor
                    : Colors.white,
                borderRadius: BorderRadius.circular(20.r),
                border: Border.all(
                  color: isSelected
                      ? ColorsManager.primaryColor
                      : Colors.grey.shade300,
                ),
                boxShadow: isSelected
                    ? [
                        BoxShadow(
                          color: ColorsManager.primaryColor
                              .withValues(alpha: 0.25),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12.sp,
                      fontWeight: FontWeight.w600,
                      color: isSelected
                          ? Colors.white
                          : ColorsManager.textPrimaryColor,
                    ),
                  ),
                  SizedBox(width: 6.w),
                  Container(
                    padding:
                        EdgeInsets.symmetric(horizontal: 6.w, vertical: 1.h),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? Colors.white.withValues(alpha: 0.22)
                          : Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(10.r),
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 10.5.sp,
                        fontWeight: FontWeight.bold,
                        color: isSelected
                            ? Colors.white
                            : ColorsManager.textSecondaryColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, String message) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(vertical: 42.h, horizontal: 20.w),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18.r),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        children: [
          Icon(
            Icons.receipt_long_rounded,
            size: 46.sp,
            color: Colors.grey.shade400,
          ),
          SizedBox(height: 10.h),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.grey.shade600,
              fontSize: 13.5.sp,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTransactionItem(
    BuildContext context,
    WithdrawalRequest withdrawal,
  ) {
    final normalized = _normalizeStatus(withdrawal.status);
    final bool isPending = normalized == _WalletFilter.pending;
    final Color statusColor = _statusColor(normalized);
    final String statusLabel = _localizedStatus(context, withdrawal.status);

    return Container(
      margin: EdgeInsets.only(bottom: 12.h),
      padding: EdgeInsets.all(15.w),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18.r),
        border: Border.all(
          color: isPending
              ? statusColor.withValues(alpha: 0.3)
              : Colors.grey.shade200,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: EdgeInsets.all(11.w),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14.r),
                ),
                child: Icon(
                  _statusIcon(normalized),
                  color: statusColor,
                  size: 22.sp,
                ),
              ),
              SizedBox(width: 12.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'balance_withdrawal'.tr(context),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14.sp,
                        color: ColorsManager.textPrimaryColor,
                      ),
                    ),
                    SizedBox(height: 4.h),
                    if (withdrawal.accountNumber != null &&
                        withdrawal.accountNumber!.trim().isNotEmpty)
                      Padding(
                        padding: EdgeInsets.only(bottom: 2.h),
                        child: Text(
                          '${'account_num_short'.tr(context)}: ${withdrawal.accountNumber}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.grey.shade600,
                            fontSize: 11.sp,
                          ),
                        ),
                      ),
                    Text(
                      withdrawal.createdAt ?? '',
                      style: TextStyle(
                        color: Colors.grey.shade500,
                        fontSize: 11.sp,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '- ${withdrawal.amount ?? '0'} ${withdrawal.currency ?? ''}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15.sp,
                      color: statusColor,
                    ),
                  ),
                  if (statusLabel.isNotEmpty) ...[
                    SizedBox(height: 6.h),
                    Container(
                      padding: EdgeInsets.symmetric(
                          horizontal: 9.w, vertical: 3.h),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20.r),
                      ),
                      child: Text(
                        statusLabel,
                        style: TextStyle(
                          color: statusColor,
                          fontSize: 10.5.sp,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          if (isPending && withdrawal.id != null) ...[
            SizedBox(height: 10.h),
            Divider(height: 1, color: Colors.grey.shade200),
            SizedBox(height: 6.h),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                BlocBuilder<WalletCubit, WalletState>(
                  builder: (context, state) {
                    final bool isCancelling = state is CancelRequestLoading &&
                        state.requestId == withdrawal.id;
                    return TextButton.icon(
                      onPressed: isCancelling
                          ? null
                          : () => context
                              .read<WalletCubit>()
                              .cancelWithdrawalRequest(withdrawal.id!),
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.red,
                        padding: EdgeInsets.symmetric(
                            horizontal: 12.w, vertical: 6.h),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10.r),
                        ),
                      ),
                      icon: isCancelling
                          ? SizedBox(
                              width: 13.w,
                              height: 13.w,
                              child: const CircularProgressIndicator(
                                  strokeWidth: 2),
                            )
                          : Icon(Icons.close_rounded,
                              color: Colors.red, size: 16.sp),
                      label: Text(
                        'cancel_request'.tr(context),
                        style: TextStyle(
                          color: Colors.red,
                          fontSize: 12.sp,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
