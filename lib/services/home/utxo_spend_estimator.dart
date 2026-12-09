import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/wallet/taproot_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';

/// 지갑 하나의 입력·합치기 거래 크기 추정기.
/// UTXO 나누기(UtxoSplitTransactionBuilder._initOutputVBytes)와 같은 라이브러리 경로를 쓴다:
/// 주소 유형(P2WPKH/P2TR/P2WSH)과 다중서명 m/n, 탭루트 정책·리프 수를 모두 반영한다.
class UtxoSpendEstimator {
  final WalletItemBase _wallet;
  final Policy? _scriptPathPolicy;
  final Map<int, double> _cache = {};

  UtxoSpendEstimator(this._wallet)
    : _scriptPathPolicy =
          _wallet is TaprootWalletItem && _wallet.defaultSpendType == TaprootSpendType.scriptPath
              ? _wallet.defaultPolicy
              : null;

  double _estimate(int inputCount, int outputCount) {
    return _cache.putIfAbsent(inputCount * 1000 + outputCount, () {
      final addressType = _wallet.walletType.addressType;
      final dummyAddress = _wallet.walletBase.getAddress(0);
      final tx = Transaction.withInputsAndOutputs(
        List.generate(inputCount, (index) => TransactionInput.forPayment('00' * 32, index)),
        List.generate(outputCount, (_) => TransactionOutput.forPayment(0, dummyAddress)),
        addressType,
      );
      if (_scriptPathPolicy != null) tx.setPolicy(_scriptPathPolicy);
      return tx.estimateVirtualByte(
        addressType,
        requiredSignature: _wallet.multisigConfig?.requiredSignature,
        totalSigner: _wallet.multisigConfig?.totalSigner,
        leafCount: _scriptPathPolicy != null ? (_wallet.walletBase as TaprootWallet).policyList.length : null,
      );
    });
  }

  /// 입력 하나를 쓸 때 늘어나는 가상 크기(vB)
  double get inputVBytes => _estimate(2, 1) - _estimate(1, 1);

  /// 입력 [inputCount]개를 출력 1개로 모으는 거래의 가상 크기(vB)
  double mergeTxVBytes(int inputCount) => _estimate(inputCount < 1 ? 1 : inputCount, 1);
}
