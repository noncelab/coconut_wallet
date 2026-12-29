import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_wallet/ccos/features/ark/ark_balance.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ark_test_fakes.dart';

void main() {
  late FakeArkBackend backend;
  late ArkWalletProvider wallet;

  Future<void> restore() async {
    wallet = await fakeArkWalletProvider(backend: backend);
    await wallet.restore(Uint8List.fromList(utf8.encode('${'abandon ' * 11}about')));
  }

  setUp(() => backend = FakeArkBackend());

  test('the scan runs once per launch, even when it fails', () async {
    backend.feeWalletScanError = StateError('esplora down');
    await restore();
    await wallet.syncNow();
    await wallet.syncNow();
    expect(backend.feeWalletScans, 1);
    expect(wallet.state, ArkWalletState.open);
  });

  test('the balance shows before a slow scan ends', () async {
    backend.feeWalletScanGate = Completer<void>();
    await restore();
    backend.currentBalance = const ArkBalance(
      spendable: 5000,
      pendingInRound: 0,
      pendingBoard: 0,
      pendingExit: 0,
      pendingLightningSend: 0,
      claimableLightningReceive: 0,
    );
    final sync = wallet.syncNow();
    await pumpEventQueue();
    expect(backend.feeWalletScans, 1);
    expect(wallet.balance.spendable, 5000);
    backend.feeWalletScanGate!.complete();
    await sync;
  });
}
