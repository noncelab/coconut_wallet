import 'package:bark_bitcoin/bark_bitcoin.dart' as bark;
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ark_test_fakes.dart';

ArkMovement _lightningSend(String status) => ArkMovement.fromBark(
  bark.Movement(
    id: 99,
    status: status,
    subsystemName: 'bark.lightning_send',
    subsystemKind: 'send',
    metadataJson: '{}',
    intendedBalanceSats: -1000,
    effectiveBalanceSats: 0,
    offchainFeeSats: 0,
    sentToAddresses: const [],
    receivedOnAddresses: const [],
    inputVtxoIds: const [],
    outputVtxoIds: const [],
    exitedVtxoIds: const [],
    createdAt: '2026-12-01T10:00:00Z',
    updatedAt: '2026-12-01T10:00:00Z',
  ),
);

void main() {
  test(
    'a Lightning payment that failed after starting reads as failed and stays in history as a failed send',
    () async {
      final backend = FakeArkBackend()..movements = [_lightningSend('failed')];
      final wallet = await fakeArkWalletProvider(backend: backend);
      await wallet.createNew();

      final result = await wallet.send(ArkPaymentRail.lightningInvoice, 'lnbcrt1invoice', 1000);

      expect(result.outcome, ArkSendOutcome.failed);
      expect(wallet.statusOf(99), ArkMovementStatus.failed);
      final failed = wallet.movements.single;
      expect(failed.isFailedSend, isTrue);
      expect(failed.displaySats, -1000);
    },
  );

  test('a payment still on its way reads as pending', () async {
    final backend = FakeArkBackend()..movements = [_lightningSend('pending')];
    final wallet = await fakeArkWalletProvider(backend: backend);
    await wallet.createNew();

    final result = await wallet.send(ArkPaymentRail.lightningInvoice, 'lnbcrt1invoice', 1000);

    expect(result.outcome, ArkSendOutcome.pending);
  });

  test('a send bark refuses before it starts still shows in history as a failed send with its memo', () async {
    final backend = FakeArkBackend()..sendError = StateError('Invoice has already been paid');
    final wallet = await fakeArkWalletProvider(backend: backend);
    await wallet.createNew();

    final result = await wallet.send(ArkPaymentRail.lightningInvoice, 'lnbcrt1paid', 2000, memo: 'twice');

    expect(result.outcome, ArkSendOutcome.failed);
    final failed = wallet.movements.single;
    expect(failed.id, isNegative);
    expect(failed.isFailedSend, isTrue);
    expect(failed.kind, ArkMovementKind.lightningSend);
    expect(failed.displaySats, -2000);
    expect(wallet.memoOf(failed.id), 'twice');

    await wallet.syncNow();
    expect(wallet.movements.single.id, failed.id);
  });
}
