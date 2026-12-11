import 'dart:convert';
import 'dart:typed_data';

import 'package:bark_bitcoin/bark_bitcoin.dart' as bark;
import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_balance.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_server_config.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_backend.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_service.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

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

  test('the movement a payment created is the newest id not seen before', () {
    expect(newestCreatedMovementId({1, 2, 3}, [1, 2, 3, 5, 4]), 5);
    expect(newestCreatedMovementId({1, 2}, [1, 2]), isNull);
  });

  test('a receive invoice nets the server fee', () {
    const invoice = ArkLightningInvoice(invoice: 'lnbcrt1', paymentHash: 'h', amountSats: 1000, feeSats: 30);

    expect(invoice.netAmountSats, 970);
  });
}
