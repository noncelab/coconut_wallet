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
  test('a Lightning payment that failed after starting reads as failed, though history hides it', () async {
    final backend = FakeArkBackend()..movements = [_lightningSend('failed')];
    final wallet = await fakeArkWalletProvider(backend: backend);
    await wallet.createNew();

    final result = await wallet.send(ArkPaymentRail.lightningInvoice, 'lnbcrt1invoice', 1000);

    expect(result.outcome, ArkSendOutcome.failed);
    expect(wallet.movements, isEmpty);
    expect(wallet.statusOf(99), ArkMovementStatus.failed);
  });

  test('a payment still on its way reads as pending', () async {
    final backend = FakeArkBackend()..movements = [_lightningSend('pending')];
    final wallet = await fakeArkWalletProvider(backend: backend);
    await wallet.createNew();

    final result = await wallet.send(ArkPaymentRail.lightningInvoice, 'lnbcrt1invoice', 1000);

    expect(result.outcome, ArkSendOutcome.pending);
  });
}
