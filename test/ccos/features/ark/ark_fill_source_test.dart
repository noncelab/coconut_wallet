import 'package:coconut_wallet/ccos/features/ark/ark_fill_source.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:flutter_test/flutter_test.dart';

class _Wallets extends Fake implements WalletProvider {
  _Wallets(this.utxos);

  final List<UtxoState> utxos;

  @override
  List<UtxoState> getUtxoList(int walletId) => utxos;
}

class _Node extends Fake implements NodeProvider {}

class _Utxos extends Fake implements UtxoRepository {}

UtxoState _utxo(int index, int amount, UtxoStatus status) => UtxoState(
  transactionHash: 'a' * 64,
  index: index,
  amount: amount,
  derivationPath: "m/84'/1'/0'/0/$index",
  blockHeight: status == UtxoStatus.incoming ? 0 : 100,
  to: 'bcrt1qaddress$index',
  timestamp: DateTime(2026),
  status: status,
);

void main() {
  test('the hot wallet can fill only with coins it can spend now', () {
    final source = HotWalletFillSource(
      _Wallets([
        _utxo(0, 500304, UtxoStatus.unspent),
        _utxo(1, 45774, UtxoStatus.locked),
        _utxo(2, 1000, UtxoStatus.outgoing),
        _utxo(3, 49848, UtxoStatus.incoming),
      ]),
      _Node(),
      _Utxos(),
      1,
    );

    expect(source.spendableSats, 500304);
  });
}
