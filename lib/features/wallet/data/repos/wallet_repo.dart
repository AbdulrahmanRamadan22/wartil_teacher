import '../../../../core/networking/base_repository.dart';
import '../api/wallet_api.dart';
import '../models/wallet_models.dart';

class WalletRepo extends BaseRepository {
  final WalletApi _walletApi;

  WalletRepo(this._walletApi);

  Future<WalletResponse> getWalletData() =>
      handleApiCall(() => _walletApi.getWalletData());

  Future<WithdrawRequestResponse> withdraw({
    required String amount,
    String? notes,
    String? accountNumber,
  }) =>
      handleApiCall(() => _walletApi.withdraw(
            amount: amount,
            notes: notes,
            accountNumber: accountNumber,
          ));

  Future<WithdrawalHistoryResponse> getWithdrawalRequests({int page = 1}) =>
      handleApiCall(() => _walletApi.getWithdrawalRequests(page: page));

  Future<CancelWithdrawalResponse> cancelWithdrawalRequest(int requestId) =>
      handleApiCall(() => _walletApi.cancelWithdrawalRequest(requestId));
}
