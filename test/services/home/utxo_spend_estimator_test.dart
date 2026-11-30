import 'package:coconut_wallet/extensions/wallet_list_item_extension.dart';
import 'package:coconut_wallet/services/home/utxo_spend_estimator.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../mock/wallet_mock.dart';

void main() {
  test('single-sig input size follows the library estimator and merge grows by one input each', () {
    final wallet = WalletMock.createSingleSigWalletItem(id: 1);
    final estimator = UtxoSpendEstimator(wallet);
    // P2WPKH 입력 하나는 약 68 vB(앱의 inputVSize 상수와 같은 범위)
    expect(estimator.inputVBytes, closeTo(wallet.inputVSize.toDouble(), 1));
    expect(estimator.mergeTxVBytes(3) - estimator.mergeTxVBytes(2), closeTo(estimator.inputVBytes, 1e-9));
    expect(estimator.mergeTxVBytes(12), greaterThan(estimator.mergeTxVBytes(2)));
  });

  test('multisig inputs are larger than single-sig, never the single-sig constant', () {
    final single = UtxoSpendEstimator(WalletMock.createSingleSigWalletItem(id: 1));
    final multisigWallet = WalletMock.createMultiSigWalletItem(id: 2);
    final multi = UtxoSpendEstimator(multisigWallet);
    expect(multi.inputVBytes, greaterThan(single.inputVBytes + 20));
    expect(multi.inputVBytes, closeTo(multisigWallet.inputVSize.toDouble(), 2));
  });

  test('taproot wallets are estimated too', () {
    final wallet = WalletMock.createTaprootWalletItem(id: 3);
    final estimator = UtxoSpendEstimator(wallet);
    expect(estimator.inputVBytes, greaterThan(0));
    expect(estimator.mergeTxVBytes(2), greaterThan(estimator.inputVBytes));
  });
}
