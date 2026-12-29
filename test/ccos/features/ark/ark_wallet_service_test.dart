import 'dart:convert';
import 'dart:typed_data';

import 'package:bark_bitcoin/bark_bitcoin.dart' as bark;
import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_balance.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_server_config.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_backend.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_service.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ark_test_fakes.dart';

class _OfflineFeeWallet extends Fake implements bark.OnchainWalletInterface {
  final history = <bark.WalletTransaction>[];
  int syncAttempts = 0;

  @override
  Future<int> sync_() async {
    syncAttempts++;
    throw StateError('chain source offline');
  }

  @override
  Future<List<bark.WalletTransaction>> transactions() async => history;
}

void main() {
  test('a failed fee wallet sync still checks every local transaction for confirmation', () async {
    final feeWallet = _OfflineFeeWallet();
    final confirmed = bark.WalletTransaction(
      txid: 'funding',
      txHex: '',
      balanceChangeSats: 20000,
      isCpfp: false,
      confirmation: bark.BlockRef(height: 100, hash: 'block'),
    );
    final pending = bark.WalletTransaction(txid: 'return', txHex: '', balanceChangeSats: -20000, isCpfp: false);
    feeWallet.history.addAll([confirmed, pending]);
    expect(await feeWalletHasUnconfirmedTransactions(feeWallet, syncFirst: true), isTrue);
    expect(feeWallet.syncAttempts, 1);
    feeWallet.history.remove(pending);
    expect(await feeWalletHasUnconfirmedTransactions(feeWallet, syncFirst: false), isFalse);
    expect(feeWallet.syncAttempts, 1);
  });

  test('the total adds spendable, what needs a refresh and every pending part', () {
    final balance = ArkBalance.fromBark(
      bark.Balance(
        spendableSats: 1000,
        pendingInRoundSats: 1,
        pendingExitSats: 2,
        pendingLightningSendSats: 3,
        claimableLightningReceiveSats: 4,
        pendingBoardSats: 5,
        needsRefreshSats: 100,
        pendingArkoorSendSats: 6,
        pendingOffboardSats: 7,
      ),
    );

    expect(balance.spendable, 1000);
    expect(balance.needsRefresh, 100);
    expect(balance.pending, 28);
    expect(balance.total, 1128);
  });

  test('the fingerprint is the BIP32 master fingerprint without a passphrase', () async {
    NetworkType.setNetworkType(NetworkType.regtest);
    final mnemonic = Uint8List.fromList(utf8.encode('${'abandon ' * 11}about'));

    expect(await ArkWalletService().fingerprintOf(mnemonic), '73c5da0a');
  });

  test('the Ark server addresses come from the flavor .env when the build passes none', () {
    dotenv.testLoad(
      fileInput: 'ARK_SERVER_URL=https://ark.second.tech\nARK_ESPLORA_URL=https://mempool.second.tech/api',
    );
    addTearDown(() => dotenv.testLoad(fileInput: ''));

    expect(ArkServerConfig.serverUrl, 'https://ark.second.tech');
    expect(ArkServerConfig.esploraUrl, 'https://mempool.second.tech/api');
    expect(ArkServerConfig.isConfigured, isTrue);
  });

  test('without a server address the server counts as reachable', () async {
    expect(ArkServerConfig.serverUrl, isEmpty);
    expect(await ArkWalletService().canReachServer(), isTrue);
  });

  test('an Ark send uses the movement ID returned by bark', () async {
    final wallet = FakeBarkSendWallet()..arkMovementId = 5;
    wallet.createdDuringSend.add(fakePaymentMovement(9, subsystem: 'bark.arkoor'));
    expect(await sendArkPayment(wallet, ArkPaymentRail.ark, 'tark1dest', 30000), 5);
  });

  test('an Ark payment error matches the new send by rail, recipient and intended amount', () async {
    const destination = 'tark1dest';
    bark.Movement outgoing(int id, String address, int sats) => fakePaymentMovement(
      id,
      subsystem: 'bark.arkoor',
      intendedSats: -sats,
      sentTo: [
        jsonEncode({'type': 'ark', 'value': address}),
      ],
    );
    final wallet = FakeBarkSendWallet()..sendError = StateError('interrupted');
    wallet.movements.add(outgoing(3, destination, 30000));
    wallet.createdDuringSend.addAll([
      outgoing(8, 'tark1other', 30000),
      outgoing(7, destination, 30100),
      fakePaymentMovement(9),
      outgoing(5, destination, 30000),
    ]);
    await expectLater(
      sendArkPayment(wallet, ArkPaymentRail.ark, destination, 30000),
      throwsA(isA<ArkPaymentException>().having((e) => e.movementId, 'movement', 5)),
    );
  });

  test('an invoice payment matches its hash and intended amount even before it changes the balance', () async {
    final wallet = FakeBarkSendWallet()..sendError = StateError('interrupted');
    final hash = ArkPaymentRequest.bolt11PaymentHash(testArkLightningInvoice)!;
    wallet.createdDuringSend.addAll([
      fakePaymentMovement(5, paymentHash: hash),
      fakePaymentMovement(6, paymentHash: '00' * 32),
      fakePaymentMovement(7, paymentHash: hash, intendedSats: -29900),
      fakePaymentMovement(8, kind: 'receive', paymentHash: hash),
    ]);
    await expectLater(
      sendArkPayment(wallet, ArkPaymentRail.lightningInvoice, testArkLightningInvoice, 30000),
      throwsA(isA<ArkPaymentException>().having((e) => e.movementId, 'movement', 5)),
    );
  });

  test('a Lightning address uses the returned payment hash to identify the settled movement', () async {
    final wallet =
        FakeBarkSendWallet()..lightningResult = bark.PaidLightningSendStatus(paymentHash: 'aaa', preimage: '');
    wallet.createdDuringSend.addAll([
      fakePaymentMovement(5, paymentHash: 'aaa'),
      fakePaymentMovement(7, paymentHash: 'bbb'),
    ]);
    expect(await sendArkPayment(wallet, ArkPaymentRail.lightningAddress, 'user@example.com', 30000), 5);
  });

  test('an in-progress Lightning send uses its own new ID even before it appears in history', () async {
    final wallet =
        FakeBarkSendWallet()
          ..lightningResult = bark.InProgressLightningSendStatus(
            bark.LightningSend(
              invoice: testArkLightningInvoice,
              paymentHash: 'aaa',
              movementId: 5,
              amountSats: 30000,
              feeSats: 0,
              htlcVtxoCount: 1,
              hasFailedRevocation: false,
            ),
          );
    wallet.createdDuringSend.add(fakePaymentMovement(9));
    expect(await sendArkPayment(wallet, ArkPaymentRail.lightningInvoice, testArkLightningInvoice, 30000), 5);
    wallet.movements.add(fakePaymentMovement(5));
    expect(await sendArkPayment(wallet, ArkPaymentRail.lightningInvoice, testArkLightningInvoice, 30000), isNull);
  });

  test('a Lightning address error matches the original address when there is no resolved payment hash', () async {
    final wallet = FakeBarkSendWallet()..sendError = StateError('interrupted');
    wallet.createdDuringSend.addAll([
      fakePaymentMovement(5, sentTo: ['{"type":"lightning-address","value":"user@example.com"}']),
      fakePaymentMovement(7, sentTo: ['{"type":"lightning-address","value":"other@example.com"}']),
    ]);
    await expectLater(
      sendArkPayment(wallet, ArkPaymentRail.lightningAddress, 'user@example.com', 30000),
      throwsA(isA<ArkPaymentException>().having((e) => e.movementId, 'movement', 5)),
    );
  });

  test('unavailable history after a payment error keeps the original error without a movement ID', () async {
    final cause = StateError('interrupted');
    final wallet =
        FakeBarkSendWallet()
          ..sendError = cause
          ..historyFailsAfterSend = true;
    await expectLater(
      sendArkPayment(wallet, ArkPaymentRail.ark, 'tark1dest', 30000),
      throwsA(
        isA<ArkPaymentException>()
            .having((e) => e.cause, 'cause', cause)
            .having((e) => e.movementId, 'movement', isNull),
      ),
    );
  });

  test('a successful native call has no inferred movement when there is no unique matching send', () async {
    final wallet = FakeBarkSendWallet();
    wallet.createdDuringSend.add(fakePaymentMovement(7, subsystem: 'bark.lightning_receive', kind: 'receive'));
    expect(await sendArkPayment(wallet, ArkPaymentRail.lightningAddress, 'user@example.com', 30000), isNull);
    wallet.createdDuringSend
      ..clear()
      ..addAll([fakePaymentMovement(8), fakePaymentMovement(9)]);
    expect(await sendArkPayment(wallet, ArkPaymentRail.lightningAddress, 'user@example.com', 30000), isNull);
  });

  test('a receive invoice nets the server fee', () {
    const invoice = ArkLightningInvoice(invoice: 'lnbcrt1', paymentHash: 'h', amountSats: 1000, feeSats: 30);

    expect(invoice.netAmountSats, 970);
  });
}
