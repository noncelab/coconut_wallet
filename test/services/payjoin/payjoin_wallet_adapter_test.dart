import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/transaction_address.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/payjoin_session_repository.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_wallet_adapter.dart';
import 'package:coconut_wallet/services/security/hot_wallet_signing_service.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:convert/convert.dart';
import 'package:flutter_test/flutter_test.dart';

class _Wallets extends Fake implements WalletProvider {
  _Wallets(this.addresses, [this.wallet, this.history = const []]);

  final Set<String> addresses;
  final WalletItemBase? wallet;
  final List<TransactionRecord> history;

  @override
  List<TransactionRecord> getTransactionRecordList(int walletId) => history;

  @override
  bool containsAddress(int walletId, String address, {bool? isChange}) => addresses.contains(address);

  @override
  WalletItemBase getWalletById(int id) => wallet!;
}

class _Signer extends Fake implements HotWalletSigningService {
  final requests = <HotWalletSigningRequest>[];

  @override
  Future<String> signAndFinalize(
    HotWalletSigningRequest request, {
    required bool allowFinalizedForeignInputs,
    required bool keepDerivations,
    bool verifyForeignInputs = true,
  }) async {
    requests.add(request);
    return 'signed';
  }
}

const _wpkh =
    "wpkh([D45AA182/84'/1'/0']vpub5YtEovN9MqeUZxWqdpUKngsiaLCPFY34KpWGQVk9Tjq8G5SYcRFj9s5aCKeAQYGunG7LrFkA5obtH8kPJiv92JtWHfRvnir6PDvhd4p93Pp/<0;1>/*)#rcn2hj6y";

SinglesigWalletItem _hotWallet({required bool passphraseAtSigning}) => SinglesigWalletItem(
  id: 1,
  name: 'w',
  colorIndex: 0,
  iconIndex: 0,
  descriptor: _wpkh,
  walletImportSource: WalletImportSource.coconutVault,
  hotWalletMetadata: HotWalletMetadata(
    walletId: 1,
    secureStorageKey: 'k',
    masterFingerprint: 'D45AA182',
    derivationPath: "m/84'/1'/0'",
    accountIndex: 0,
    backupVerified: true,
    enterPassphraseWhenSigning: passphraseAtSigning,
    createdAt: DateTime(2026),
  ),
);

void main() {
  const ours = 'bcrt1qk5cdgrs5s5atu2ttnmkm9mpplwmyztvtt8zm4d';
  const theirs = 'bcrt1quc5vu9lyf8kd68r6nlhg0dvht7pl4jz2dy0d9j';

  setUp(() => NetworkType.setNetworkType(NetworkType.regtest));
  tearDown(() => NetworkType.setNetworkType(NetworkType.testnet));

  Uint8List scriptOf(String address) =>
      Uint8List.fromList(hex.decode(TransactionOutput.forPayment(1000, address).scriptPubKey.rawSerialize()));

  test('recognises our output from the bare script payjoin passes', () {
    final adapter = WalletPayjoinReceiver(
      walletId: 1,
      sessionId: 's',
      wallets: _Wallets({ours}),
      node: _Node(),
      sessions: _Sessions(),
    );
    expect(adapter.isOwnedScript(scriptOf(ours)), isTrue);
    expect(adapter.isOwnedScript(scriptOf(theirs)), isFalse);
  });

  test('looks up only transactions to the address that the wallet saw after the session started', () async {
    final startedAt = DateTime(2026, 12, 1);
    TransactionRecord record(String txid, String to, DateTime seen, {int blockHeight = 0}) => TransactionRecord(
      txid,
      seen,
      blockHeight,
      TransactionType.received,
      null,
      1000,
      0,
      const [],
      [TransactionAddress(to, 1000)],
      0,
      seen,
    );
    final node = _Node();
    final adapter = WalletPayjoinReceiver(
      walletId: 1,
      sessionId: 's',
      wallets: _Wallets(
        {ours},
        null,
        [
          record('before', ours, startedAt.subtract(const Duration(minutes: 1))),
          record('elsewhere', theirs, startedAt.add(const Duration(minutes: 1))),
          record('settled', ours, startedAt.add(const Duration(minutes: 1))),
          record('mined', ours, startedAt.add(const Duration(minutes: 2)), blockHeight: 120),
        ],
      ),
      node: node,
      sessions: _Sessions(startedAt),
    );

    final found = await adapter.transactionsPayingTo(ours);

    expect(found.map((tx) => tx.txid), ['settled', 'mined']);
    expect(found.first.rawTx, [0x02, 0x00]);
    expect(found.map((tx) => tx.isConfirmed), [false, true]);
    expect(node.fetched, ['settled', 'mined']);
  });

  WalletPayjoinReceiver receiverOf(SinglesigWalletItem wallet, _Signer signer, {bool appLocked = false}) =>
      WalletPayjoinReceiver(
        walletId: 1,
        sessionId: 's',
        wallets: _Wallets({}, wallet),
        node: _Node(),
        sessions: _Sessions(),
        signer: signer,
        isAppLocked: () => appLocked,
      );

  // 받는 쪽이 Original을 보낼 때도 지갑을 알려야 노드가 전송한다(PR #797의 전송 기록)
  test('broadcasts the Original with the receiving wallet', () async {
    final node = _Node();
    final adapter = WalletPayjoinReceiver(
      walletId: 3,
      sessionId: 's',
      wallets: _Wallets({}),
      node: node,
      sessions: _Sessions(),
    );

    await adapter.broadcast(
      Uint8List.fromList(
        hex.decode(
          '0100000001d06050454abde3bdd947312b9f54439acb097608a47b0b36a23d76820a3a4044000000006a4730440220360e6c5348a85270a3b14b84780ad56cd189bd12848b125c488a678f5e0d95be022011e51cfd849e5d005fc5352885a954c756f6073de633545f6045c4ad96ac9be0012102742148dd2f73733ce36202798298e8294b42b5aabf1ba87a9bb9b0167abfb8dfffffffff01277c5d000000000016001424b3e9491f3eadd9862389d98480acf89bdab07800000000',
        ),
      ),
    );

    expect(node.broadcastWalletIds, [3]);
  });

  test('a hot wallet that keeps its passphrase signs the proposal at once', () async {
    final signer = _Signer();
    expect(await receiverOf(_hotWallet(passphraseAtSigning: false), signer).signProposal('psbt'), 'signed');
    expect(signer.requests.single.passphrase, isNull);
  });

  test('a hot wallet behind the app lock leaves the proposal for the user', () async {
    final signer = _Signer();
    expect(
      await receiverOf(_hotWallet(passphraseAtSigning: false), signer, appLocked: true).signProposal('psbt'),
      isNull,
    );
    expect(signer.requests, isEmpty);
  });

  test('a hot wallet that asks for its passphrase leaves the proposal for the user', () async {
    final signer = _Signer();
    expect(await receiverOf(_hotWallet(passphraseAtSigning: true), signer).signProposal('psbt'), isNull);
    expect(signer.requests, isEmpty);
  });

  test('the passphrase the user typed signs the proposal', () async {
    final signer = _Signer();
    final passphrase = Uint8List.fromList([0x31]);
    final signed = await signReceiverProposal(
      _hotWallet(passphraseAtSigning: true),
      'psbt',
      passphrase: passphrase,
      signer: signer,
    );
    expect(signed, 'signed');
    expect(signer.requests.single.passphrase, passphrase);
    expect(signer.requests.single.unsignedPsbt, 'psbt');
  });
}

class _Node extends Fake implements NodeProvider {
  final fetched = <String>[];
  final broadcastWalletIds = <int>[];

  @override
  Future<Result<String>> broadcast(Transaction signedTx, {required int walletId}) async {
    broadcastWalletIds.add(walletId);
    return Result.success(signedTx.transactionHash);
  }

  @override
  Future<Result<String>> getTransaction(String txHash) async {
    fetched.add(txHash);
    return Result.success('0200');
  }
}

class _Sessions extends Fake implements PayjoinSessionRepository {
  _Sessions([this.startedAt]);

  final DateTime? startedAt;

  @override
  RealmPayjoinSession? find(String id) =>
      startedAt == null ? null : RealmPayjoinSession(id, 1, PayjoinRole.receive.name, startedAt!);
}
