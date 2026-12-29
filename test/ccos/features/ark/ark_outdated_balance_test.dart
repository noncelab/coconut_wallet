import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_wallet/ccos/features/ark/ark_balance.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_backend.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/providers/view_model/ccos/ark/ark_send_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ark_test_fakes.dart';

const _spent = 'bad user input: vtxo ab:0 is not spendable (state: spent)';

ArkBalance _balance(int spendable, {int pendingBoard = 0}) => ArkBalance(
  spendable: spendable,
  pendingInRound: 0,
  pendingBoard: pendingBoard,
  pendingExit: 0,
  pendingLightningSend: 0,
  claimableLightningReceive: 0,
);

ArkMovement _receive(int id, int day) => ArkMovement(
  id: id,
  status: ArkMovementStatus.successful,
  subsystemName: 'bark.arkoor',
  subsystemKind: 'receive',
  metadataJson: '{}',
  effectiveBalanceSats: 1000 * id,
  offchainFeeSats: 0,
  sentTo: const [],
  receivedOn: const ['tark1mine'],
  inputVtxoIds: const [],
  outputVtxoIds: const [],
  createdAt: DateTime.utc(2026, 12, day),
);

void main() {
  late FakeArkBackend backend;
  late FakeArkSecrets secrets;
  late ArkWalletProvider wallet;

  setUp(() async {
    backend = FakeArkBackend()..currentBalance = _balance(60000);
    secrets = FakeArkSecrets();
    wallet = await fakeArkWalletProvider(backend: backend, secrets: secrets);
    await wallet.restore(Uint8List.fromList(utf8.encode('${'abandon ' * 11}about')));
    await wallet.syncNow();
  });

  Future<ArkSendResult> sendRejected([Object error = _spent]) {
    backend.sendError = error;
    return wallet.send(ArkPaymentRail.ark, 'tark1x', 1000);
  }

  test('only an input spent elsewhere counts as an outdated balance', () {
    for (final state in ['spent', 'ln-spent', 'round-forfeit', 'offboard-forfeit']) {
      expect(isArkBalanceOutdatedError('vtxo ab:0 is not spendable (state: $state)'), isTrue, reason: state);
    }
    expect(isArkBalanceOutdatedError('vtxo ab:0 has exited onchain'), isTrue);
    for (final other in [
      'vtxo ab:0 is not spendable (state: unregistered)',
      'vtxo ab:0 is not spendable as a round, offboard or arkoor input (policy: htlc)',
      'Insufficient money available',
      null,
    ]) {
      expect(isArkBalanceOutdatedError(other), isFalse, reason: '$other');
    }
    expect(ArkSendViewModel.failureOf(StateError(_spent)), ArkSendFailure.outdatedBalance);
  });

  test('a rejected send and a rejected export both mark the balance, other failures do not', () async {
    await sendRejected('no route');
    expect(wallet.isBalanceOutdated, isFalse);
    await sendRejected();
    expect(wallet.isBalanceOutdated, isTrue);

    expect(await wallet.updateOutdatedBalance(), ArkBalanceUpdate.done);
    expect(wallet.isBalanceOutdated, isFalse);
    backend.exportError = StateError(_spent);
    await expectLater(wallet.export('bcrt1q', amountSats: 1000), throwsStateError);
    expect(wallet.isBalanceOutdated, isTrue);
  });

  test('the mark survives a relaunch', () async {
    await sendRejected();
    final relaunched = await fakeArkWalletProvider(backend: backend, secrets: secrets, keepPrefs: true);
    expect(relaunched.isBalanceOutdated, isTrue);
  });

  test('updating shows the new balance and keeps past activity and memos off the reused ids', () async {
    backend.movements = [_receive(1, 1), _receive(2, 2)];
    await wallet.setMemo(1, 'rent');
    await sendRejected();
    backend.onRebuild = () {
      backend
        ..currentBalance = _balance(55000)
        ..movements = [_receive(1, 20)];
    };

    expect(await wallet.updateOutdatedBalance(), ArkBalanceUpdate.done);

    expect(wallet.balance.spendable, 55000);
    final days = [for (final movement in wallet.movements.where((m) => !m.isFailed)) movement.createdAt.day];
    expect(days, [20, 2, 1]);
    expect(wallet.movements.map((movement) => movement.id).toSet(), hasLength(wallet.movements.length));
    expect(wallet.memoOf(1), isNull);
    expect(wallet.memoOf(wallet.movements.firstWhere((m) => m.createdAt.day == 1).id), 'rent');
  });

  test('updating twice does not duplicate past activity', () async {
    backend.movements = [_receive(1, 1)];
    backend.onRebuild = () => backend.movements = [];
    await wallet.updateOutdatedBalance();
    await wallet.updateOutdatedBalance();
    expect(wallet.movements, hasLength(1));
  });

  test('a rejected send bark also recorded stays hidden after updating', () async {
    await sendRejected();
    final rejected = wallet.movements.single;
    backend.movements = [
      ArkMovement(
        id: 1,
        status: ArkMovementStatus.failed,
        subsystemName: 'bark.arkoor',
        subsystemKind: 'send',
        metadataJson: '{}',
        effectiveBalanceSats: 0,
        intendedBalanceSats: -1000,
        offchainFeeSats: 0,
        sentTo: rejected.sentTo,
        receivedOn: const [],
        inputVtxoIds: const [],
        outputVtxoIds: const [],
        createdAt: rejected.createdAt,
      ),
    ];
    await wallet.syncNow();
    final before = wallet.movements.length;
    backend.onRebuild = () => backend.movements = [];
    await wallet.updateOutdatedBalance();
    expect(wallet.movements, hasLength(before));
  });

  test('a failed update keeps the balance, the mark and the 12 words', () async {
    await sendRejected();
    backend.rebuildError = StateError('server gone');

    expect(await wallet.updateOutdatedBalance(), ArkBalanceUpdate.failed);

    expect(wallet.isBalanceOutdated, isTrue);
    expect(wallet.balance.spendable, 60000);
    expect(wallet.hasWallet, isTrue);
    expect(secrets.stored, hasLength(1));
  });

  test('a pending transaction or an unpaid invoice blocks the update', () async {
    backend.currentBalance = _balance(60000, pendingBoard: 5000);
    expect(await wallet.updateOutdatedBalance(), ArkBalanceUpdate.busy);
    backend.currentBalance = _balance(60000);
    await wallet.createInvoice(1000);
    expect(await wallet.updateOutdatedBalance(), ArkBalanceUpdate.busy);
    expect(backend.rebuilds, 0);
  });

  test('no exit without the server is suggested for an outdated balance', () async {
    backend.vtxoList = [fakeVtxo('a', expiry: 1100)];
    Future<void> goDown() async {
      backend
        ..serverReachable = false
        ..serverTimesOut = true;
      await wallet.syncNow();
      await wallet.syncNow();
      expect(wallet.serverStatus, ArkServerStatus.down);
    }

    await goDown();
    expect(wallet.exitSuggestionBlocksLeft, 100);

    backend
      ..serverReachable = true
      ..serverTimesOut = false;
    await wallet.retryServer();
    await sendRejected();
    await goDown();
    expect(wallet.exitSuggestionBlocksLeft, isNull);
  });

  test('deleting the wallet forgets the mark', () async {
    await sendRejected();
    await wallet.wipe();
    expect(wallet.isBalanceOutdated, isFalse);
    expect((await fakeArkWalletProvider(backend: backend, keepPrefs: true)).isBalanceOutdated, isFalse);
  });
}
