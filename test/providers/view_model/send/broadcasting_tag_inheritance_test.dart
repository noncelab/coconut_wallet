import 'dart:async';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/error/app_error.dart';
import 'package:coconut_wallet/model/security/yubikey_gate_result.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/transaction_draft.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/view_model/send/broadcasting_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/screens/wallet_detail/transaction_fee_bumping_screen.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../mock/transaction_mock.dart';
import '../../../mock/utxo_mock.dart';
import '../../../repository/realm/test_realm_manager.dart';

const _inputHash = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _previousHash = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

class _WalletProvider extends Fake implements WalletProvider {
  WalletItemBase wallet;
  final Set<String> ownedAddresses = {};

  _WalletProvider(this.wallet);

  @override
  WalletItemBase getWalletById(int id) => wallet;

  @override
  bool containsAddress(int walletId, String address, {bool? isChange}) =>
      walletId == wallet.id && ownedAddresses.contains(address);
}

class _NodeProvider extends Fake implements NodeProvider {
  int broadcasts = 0;
  int reconnects = 0;
  bool fails = false;
  bool connected = true;
  Completer<bool>? reconnecting;
  void Function()? duringBroadcast;

  @override
  String host = 'localhost';

  @override
  Future<Result<BlockTimestamp>> getLatestBlock() async =>
      connected ? Result.success(BlockTimestamp(100, DateTime(2026))) : Result.failure(ErrorCodes.nodeConnectionError);

  @override
  Future<Result<bool>> reconnect() => throw StateError('broadcast must not wait for wallet subscription');

  @override
  Future<bool> reconnectWithoutWaitingForSync() {
    reconnects++;
    return reconnecting?.future ?? Future.value(true);
  }

  /// 앞에서부터 차례로 쓰는 전송 결과 (비면 [fails]를 따름)
  final List<AppError?> broadcastErrors = [];
  int lookups = 0;
  bool transactionFound = false;
  late String submittedRaw;
  Completer<void>? lookingUp;
  Completer<void>? resending;

  @override
  Future<Result<String>> broadcast(Transaction signedTx, {int? walletId}) async {
    broadcasts++;
    submittedRaw = signedTx.serialize();
    duringBroadcast?.call();
    if (broadcasts > 1) await resending?.future;
    if (broadcastErrors.isNotEmpty) {
      final error = broadcastErrors.removeAt(0);
      return error == null ? Result.success(signedTx.transactionHash) : Result.failure(error);
    }
    return fails ? Result.failure(ErrorCodes.broadcastError) : Result.success(signedTx.transactionHash);
  }

  @override
  Future<Result<String>> getTransaction(String txHash) async {
    lookups++;
    await lookingUp?.future;
    return transactionFound ? Result.success(submittedRaw) : Result.failure(ErrorCodes.nodeUnknown);
  }
}

class _TransactionProvider extends Fake implements TransactionProvider {
  TransactionRecord? previous;
  final confirmed = <String>{};

  @override
  TransactionRecord? get transaction => previous;

  @override
  bool hasTransactionConfirmed(int walletId, String txHash) => confirmed.contains(txHash);

  @override
  TransactionRecord? getTransactionRecord(int walletId, String txHash) =>
      walletId == 1 && previous?.transactionHash == txHash ? previous : null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TestRealmManager manager;
  late UtxoRepository repository;
  late _NodeProvider node;
  late _TransactionProvider transactions;
  late _WalletProvider wallets;
  late SingleSignatureVault vault;
  late BroadcastingViewModel viewModel;
  late UtxoTagProvider tags;
  late SendInfoProvider sendInfo;
  // 전송 직전 게이트. 기본은 유비키 잠금이 꺼진 상태(인증 없이 통과)다.
  late Future<YubikeyGateResult> Function(Future<void> cancelled) authorize;
  late int authorizations;
  ({int walletId, String signedPsbt}) Function(String signedResult)? locallySigned;

  setUpAll(() {
    NetworkType.setNetworkType(NetworkType.testnet);
    vault = SingleSignatureVault.fromEntropy(Uint8List(16));
  });

  setUp(() {
    manager = TestRealmManager();
    repository = UtxoRepository(manager);
    node = _NodeProvider();
    transactions = _TransactionProvider();
    wallets = _WalletProvider(
      SinglesigWalletItem(id: 1, name: 'Test', colorIndex: 0, iconIndex: 0, descriptor: vault.descriptor),
    );
    tags = UtxoTagProvider(repository);
    authorize = (_) async => const YubikeyGateResult.passed();
    authorizations = 0;
    locallySigned = null;
    manager.realm.write(() {
      manager.realm.add(RealmWalletBase(1, 0, 0, vault.descriptor, 'Synthetic QA', 'singleSignature'));
      manager.realm.add(
        UtxoMock.createUnspentRealmUtxo(walletId: 1, address: vault.getAddress(0), transactionHash: _inputHash),
      );
    });
    expect(repository.getUtxoState(1, getUtxoId(_inputHash, 0)), isNotNull);
  });

  tearDown(() {
    tags.dispose();
    manager.dispose();
  });

  void addTag(String id, String source, {int walletId = 1}) {
    manager.realm.write(() {
      manager.realm.add(RealmUtxoTag(id, walletId, id, 0, DateTime(2026), utxoIdList: [source]));
    });
  }

  List<String> tagIds(String utxoId, {int walletId = 1}) =>
      repository.getUtxoTagsByTxHash(walletId, utxoId).value.map((tag) => tag.id).toList();

  Future<void> initializeTransaction(
    Transaction transaction, {
    bool returnPsbt = false,
    FeeBumpingType? feeBumpingType,
    SelectedUtxoExcludedStatus? expectedExcludedStatus,
  }) async {
    transaction.changeAddressDerivationPath = "${vault.derivationPath}/1/1";
    final original = Psbt.fromTransaction(transaction, vault);
    final signed = Psbt.parse(vault.addSignatureToPsbt(original.serialize()));
    if (returnPsbt) {
      // Some signers retain input derivation but omit optional output metadata.
      signed.psbtMap['outputs'][0].clear();
    }
    sendInfo =
        SendInfoProvider()
          ..setWalletId(1)
          ..setFeeBumpingType(feeBumpingType)
          ..setTxWaitingForSign(original.serialize())
          ..setSignedResult(
            returnPsbt ? signed.serialize() : signed.getSignedTransaction(AddressType.p2wpkh).serialize(),
          );
    viewModel = BroadcastingViewModel(
      sendInfo,
      wallets,
      tags,
      true,
      node,
      transactions,
      TransactionDraftRepository(manager),
      repository,
      null,
      authorizeDispatch: (cancelled) {
        authorizations++;
        return authorize(cancelled);
      },
      locallySigned: locallySigned?.call(sendInfo.signedResult!),
    );
    addTearDown(viewModel.dispose);
    expect(await viewModel.setTxInfo(), expectedExcludedStatus);
    expect(viewModel.isInitDone, expectedExcludedStatus == null);
  }

  Future<void> initialize({
    bool ownOutput = true,
    bool outputDerivation = true,
    bool returnPsbt = false,
    int outputAmount = 999000,
    FeeBumpingType? feeBumpingType,
    SelectedUtxoExcludedStatus? expectedExcludedStatus,
  }) async {
    final recipient = ownOutput ? vault.getAddress(1, isChange: true) : vault.getAddress(10);
    final transaction = Transaction.withInputsAndOutputs(
      [TransactionInput.forPayment(_inputHash, 0, sequence: 0xfffffffd)],
      [
        TransactionOutput.forPayment(
          outputAmount,
          recipient,
          derivationPath: ownOutput && outputDerivation ? "${vault.derivationPath}/1/1" : null,
          isChangeOutput: ownOutput && outputDerivation,
        ),
      ],
      AddressType.p2wpkh,
    );
    transaction.utxoList.add(Utxo(_inputHash, 0, 1000000, "${vault.derivationPath}/0/0"));
    await initializeTransaction(
      transaction,
      returnPsbt: returnPsbt,
      feeBumpingType: feeBumpingType,
      expectedExcludedStatus: expectedExcludedStatus,
    );
  }

  String targetId() => getUtxoId(viewModel.signedTx!.transactionHash, 0);
  final inputId = getUtxoId(_inputHash, 0);
  final realmInputId = getRealmUtxoId(1, _inputHash, 0);

  test('warning consent follows the rendered generation and resets after an attempt', () async {
    const key = 'Unresolved:1:older';
    manager.realm.write(() => manager.realm.add(RealmIntegerId(key, 7)));
    await initialize();
    final rendered = viewModel.warnings;
    expect(viewModel.canSend, isFalse);
    viewModel.setWarningConsent(true, rendered);
    expect(viewModel.canSend, isTrue);
    viewModel.setWarningConsent(false, rendered);
    expect(viewModel.canSend, isFalse);
    viewModel.setWarningConsent(true, rendered);

    final changed = Completer<void>();
    viewModel.addListener(() {
      if (!changed.isCompleted && viewModel.warnings[key] == 8 && !viewModel.canSend) changed.complete();
    });
    manager.realm.write(() => manager.realm.find<RealmIntegerId>(key)!.value = 8);
    await changed.future.timeout(const Duration(seconds: 5));
    viewModel.setWarningConsent(true, rendered);
    expect(viewModel.canSend, isFalse);
    viewModel.setWarningConsent(true, viewModel.warnings);
    expect(viewModel.canSend, isTrue);

    node.fails = true;
    expect((await viewModel.broadcast(inheritedTagIds: []))!.isFailure, isTrue);
    expect(node.broadcasts, 1);
    expect(viewModel.canSend, isFalse);
    expect(viewModel.warnings, {key: 8});
  });

  test('cancelling tag selection resets consent without consuming the warning', () async {
    const key = 'Unresolved:1:older';
    manager.realm.write(() => manager.realm.add(RealmIntegerId(key, 7)));
    addTag('savings', inputId);
    await initialize();
    viewModel.setWarningConsent(true, viewModel.warnings);
    await viewModel.onSendPressed(
      onUnavailable: (reason) => fail('Unexpected block: $reason'),
      selectTags: (tags) async {
        expect(tags.single.id, 'savings');
        return null;
      },
      onReady: (_) => fail('Cancelled tag selection must not start a broadcast'),
    );
    expect(viewModel.canSend, isFalse);
    expect(manager.realm.find<RealmIntegerId>(key)?.value, 7);
    expect(node.broadcasts, 0);
  });

  test('clearing all warnings after tag selection cannot change the pending broadcast snapshot', () async {
    const key = 'Unresolved:1:older';
    manager.realm.write(() => manager.realm.add(RealmIntegerId(key, 7)));
    await initialize();
    viewModel.setWarningConsent(true, viewModel.warnings);
    final cleared = Completer<void>();
    viewModel.addListener(() {
      if (!cleared.isCompleted && viewModel.warnings.isEmpty) cleared.complete();
    });
    await viewModel.onSendPressed(
      onUnavailable: (reason) => fail('Unexpected block: $reason'),
      selectTags: (_) => fail('This payment has no tags'),
      onReady: (send) async {
        manager.realm.write(() => manager.realm.delete(manager.realm.find<RealmIntegerId>(key)!));
        await cleared.future.timeout(const Duration(seconds: 5));
        expect(viewModel.canSend, isTrue);
        expect(await send(), isNull);
      },
    );
    expect(cleared.isCompleted, isTrue);
    expect(node.broadcasts, 0);
  });

  test('output details preserve transaction indices with change at any position', () async {
    for (final changeIndex in [0, 1, 2]) {
      final outputs = [
        TransactionOutput.forPayment(200000, vault.getAddress(10)),
        TransactionOutput.forPayment(200000, vault.getAddress(11)),
      ]..insert(
        changeIndex,
        TransactionOutput.forPayment(
          599000,
          vault.getAddress(1, isChange: true),
          derivationPath: '${vault.derivationPath}/1/1',
          isChangeOutput: true,
        ),
      );
      final transaction = Transaction.withInputsAndOutputs(
        [TransactionInput.forPayment(_inputHash, 0, sequence: 0xfffffffd)],
        outputs,
        AddressType.p2wpkh,
      );
      transaction.utxoList.add(Utxo(_inputHash, 0, 1000000, '${vault.derivationPath}/0/0'));
      await initializeTransaction(transaction);

      expect(viewModel.outputDetailItems.map((item) => item.outputIndex), [0, 1, 2]);
      expect(
        viewModel.outputDetailItems.where((item) => !item.isChange).map((item) => item.outputIndex),
        [0, 1, 2].where((index) => index != changeIndex),
      );
      expect(viewModel.externalOutputAmounts, [200000, 200000]);
      expect(viewModel.changeOutputAmounts, [599000]);
      expect(viewModel.fee, 1000);
      for (final item in viewModel.outputDetailItems) {
        expect(item.address, viewModel.signedTx!.outputs[item.outputIndex].getAddress());
        expect(item.amount, viewModel.signedTx!.outputs[item.outputIndex].amount);
      }
    }
  });

  test('normal broadcast persists input tags on a PSBT-owned output and clears only consumed links', () async {
    addTag('savings', inputId);
    addTag('unrelated', 'another-utxo');
    addTag('other-wallet', inputId, walletId: 2);
    await initialize(returnPsbt: true);
    expect(viewModel.prepareTagInheritance().map((tag) => tag.id), ['savings']);

    final result = await viewModel.broadcast(inheritedTagIds: ['savings']);

    expect(result!.isSuccess, isTrue);
    expect(tagIds(targetId()), ['savings']);
    expect(tagIds(inputId), isEmpty);
    expect(tagIds('another-utxo'), ['unrelated']);
    expect(tagIds(inputId, walletId: 2), ['other-wallet']);
    expect(viewModel.tagInheritanceFailed, isFalse);
    expect(tags.isUpdatedTagList, isTrue);
  });

  test('address ownership recognizes self-send outputs without PSBT output derivation', () async {
    addTag('savings', inputId);
    wallets.ownedAddresses.add(vault.getAddress(1, isChange: true));
    await initialize(outputDerivation: false);
    expect(viewModel.prepareTagInheritance().map((tag) => tag.id), ['savings']);
    await viewModel.broadcast(inheritedTagIds: ['savings']);
    expect(tagIds(targetId()), ['savings']);
  });

  test('failed broadcast preserves source links and retry uses the original snapshot', () async {
    addTag('savings', inputId);
    await initialize();
    viewModel.prepareTagInheritance();
    node.fails = true;
    expect((await viewModel.broadcast(inheritedTagIds: ['savings']))!.isFailure, isTrue);
    expect(tagIds(inputId), ['savings']);
    expect(tagIds(targetId()), isEmpty);

    manager.realm.write(() => manager.realm.find<RealmUtxoTag>('savings')!.utxoIdList.clear());
    expect(viewModel.prepareTagInheritance().map((tag) => tag.id), ['savings']);
    node.fails = false;
    expect((await viewModel.broadcast(inheritedTagIds: ['savings']))!.isSuccess, isTrue);
    expect(tagIds(targetId()), ['savings']);
    expect(node.broadcasts, 2);
  });

  test('sync removing source associations during broadcast cannot erase the captured tags', () async {
    addTag('savings', inputId);
    await initialize();
    viewModel.prepareTagInheritance();
    node.duringBroadcast = () {
      manager.realm.write(() => manager.realm.find<RealmUtxoTag>('savings')!.utxoIdList.clear());
    };
    await viewModel.broadcast(inheritedTagIds: ['savings']);
    expect(tagIds(targetId()), ['savings']);
  });

  test('normal broadcast marks the spent input as outgoing before sync', () async {
    await initialize();

    final result = await viewModel.broadcast(inheritedTagIds: const []);

    expect(result!.isSuccess, isTrue);
    expect(node.reconnects, 0);
    final input = repository.getUtxoState(1, inputId)!;
    expect(input.status, UtxoStatus.outgoing);
    expect(input.spentByTransactionHash, viewModel.signedTx!.transactionHash);
  });

  test('disconnected broadcast waits only for the connection, not wallet subscription', () async {
    node.connected = false;
    await initialize();

    final result = await viewModel.broadcast(inheritedTagIds: const []);

    expect(result!.isSuccess, isTrue);
    expect(node.reconnects, 1);
    expect(node.broadcasts, 1);
  });

  test('leaving the screen while reconnecting never sends the transaction', () async {
    node.connected = false;
    node.reconnecting = Completer<bool>();
    await initialize();

    final pending = viewModel.broadcast(inheritedTagIds: const []);
    await Future<void>.delayed(Duration.zero);
    viewModel.dispose();
    node.reconnecting!.complete(true);

    expect(await pending, isNull);
    expect(node.broadcasts, 0);
    expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.unspent);
  });

  test('a reconnect that fails reports a connection error without sending', () async {
    node.connected = false;
    node.reconnecting = Completer<bool>()..complete(false);
    await initialize();

    final result = await viewModel.broadcast(inheritedTagIds: const []);

    expect(result!.error.code, ErrorCodes.nodeConnectionError.code);
    expect(
      BroadcastingViewModel.broadcastFailureMessage(result.error.message),
      t.broadcasting_screen.dialog.not_sent_no_connection,
    );
    expect(node.broadcasts, 0);
  });

  testWidgets('waiting for the connection gives up after 15 seconds without sending', (tester) async {
    node.connected = false;
    node.reconnecting = Completer<bool>();
    await tester.runAsync(() => initialize());

    Result<String>? result;
    viewModel.broadcast(inheritedTagIds: const []).then((value) => result = value);
    await tester.pump(const Duration(seconds: 14));
    expect(result, isNull);
    await tester.pump(const Duration(seconds: 1));

    expect(result!.error.code, ErrorCodes.nodeConnectionError.code);
    expect(
      BroadcastingViewModel.broadcastFailureMessage(result!.error.message),
      t.broadcasting_screen.dialog.not_sent_no_connection,
    );
    expect(node.broadcasts, 0);
  });

  testWidgets('a Tor connection waits up to 120 seconds without sending', (tester) async {
    node.host = 'example.onion';
    node.connected = false;
    node.reconnecting = Completer<bool>();
    await tester.runAsync(() => initialize());

    Result<String>? result;
    viewModel.broadcast(inheritedTagIds: const []).then((value) => result = value);
    await tester.pump(const Duration(seconds: 119));
    expect(result, isNull);
    await tester.pump(const Duration(seconds: 1));

    expect(result!.error.code, ErrorCodes.nodeConnectionError.code);
    expect(node.broadcasts, 0);
  });

  test('going to the background while reconnecting stops waiting and never sends', () async {
    node.connected = false;
    node.reconnecting = Completer<bool>();
    await initialize();

    final pending = viewModel.broadcast(inheritedTagIds: const []);
    await Future<void>.delayed(Duration.zero);
    viewModel.cancelPendingBroadcast();

    expect(await pending, isNull);
    expect(node.broadcasts, 0);
    expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.unspent);
  });

  test('a cancel requested before the broadcast starts is honored, then cleared for the next send', () async {
    await initialize();

    viewModel.cancelPendingBroadcast();
    expect(await viewModel.broadcast(inheritedTagIds: const []), isNull);
    expect(node.broadcasts, 0);

    expect((await viewModel.broadcast(inheritedTagIds: const []))!.isSuccess, isTrue);
    expect(node.broadcasts, 1);
  });

  test('a cancel after the transaction is handed to the node does not change the result', () async {
    await initialize();
    node.duringBroadcast = viewModel.cancelPendingBroadcast;

    expect((await viewModel.broadcast(inheritedTagIds: const []))!.isSuccess, isTrue);
    expect(node.broadcasts, 1);
    expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.outgoing);
  });

  test('transaction is marked as dispatched only once it is handed to the node', () async {
    node.connected = false;
    node.reconnecting = Completer<bool>();
    await initialize();
    bool? dispatchedDuringBroadcast;
    node.duringBroadcast = () => dispatchedDuringBroadcast = viewModel.isBroadcastDispatched;

    final pending = viewModel.broadcast(inheritedTagIds: const []);
    await Future<void>.delayed(Duration.zero);
    expect(viewModel.isBroadcastDispatched, isFalse);
    node.reconnecting!.complete(true);
    await pending;

    expect(dispatchedDuringBroadcast, isTrue);
    expect(viewModel.isBroadcastDispatched, isTrue);
  });

  test('failed broadcast is no longer dispatched so the user can leave', () async {
    node.fails = true;
    await initialize();

    await viewModel.broadcast(inheritedTagIds: const []);

    expect(viewModel.isBroadcastDispatched, isFalse);
  });

  test('an unanswered broadcast that reached the node is reported as sent', () async {
    node.broadcastErrors.add(ErrorCodes.nodeIsolateError);
    node.transactionFound = true;
    await initialize();

    final result = await viewModel.broadcast(inheritedTagIds: const []);

    expect(result!.isSuccess, isTrue);
    expect(result.value, viewModel.signedTx!.transactionHash);
    expect(node.lookups, 1);
    expect(viewModel.isBroadcastResultUnknown, isFalse);
    expect(node.broadcasts, 1);
    expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.outgoing);
  });

  test('an unanswered broadcast not found on the node is sent once more as the same transaction', () async {
    node.broadcastErrors.addAll([ErrorCodes.nodeUnknown, null]);
    await initialize();

    final result = await viewModel.broadcast(inheritedTagIds: const []);

    expect(result!.isSuccess, isTrue);
    expect(node.lookups, 1);
    expect(node.broadcasts, 2);
    expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.outgoing);
  });

  test('a broadcast whose result stays unknown asks the user to send the same transaction again', () async {
    node.broadcastErrors.addAll([ErrorCodes.nodeIsolateError, ErrorCodes.nodeIsolateError]);
    await initialize();

    final result = await viewModel.broadcast(inheritedTagIds: const []);

    expect(
      BroadcastingViewModel.broadcastFailureMessage(result!.error.message),
      t.broadcasting_screen.dialog.result_unknown,
    );
    expect(node.broadcasts, 2);
    expect(viewModel.isBroadcastResultUnknown, isTrue);
    expect(viewModel.isBroadcastDispatched, isFalse);
    expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.outgoing);
  });

  test('a node rejection is reported as is without checking or resending', () async {
    node.broadcastErrors.add(ErrorCodes.broadcastError);
    await initialize();

    final result = await viewModel.broadcast(inheritedTagIds: const []);

    expect(result!.error.code, ErrorCodes.broadcastError.code);
    expect(node.lookups, 0);
    expect(viewModel.isBroadcastResultUnknown, isFalse);
    expect(node.broadcasts, 1);
  });

  for (final connected in [false, true]) {
    test('B8 failed retry of the same unresolved tx keeps the unknown verdict, connected=$connected', () async {
      await initialize();
      await repository.markUnspentInputsAsOutgoing(1, viewModel.signedTx!, unresolved: true);
      final txid = viewModel.signedTx!.transactionHash;
      final key = 'Unresolved:1:$txid';
      final original = manager.realm.find<RealmIntegerId>(key)!.value;
      final generation = repository.getReservationNumber(1);
      node.connected = connected;
      node.reconnecting = Completer<bool>()..complete(false);
      node.fails = true;
      final result = await viewModel.broadcast(inheritedTagIds: []);
      expect(result!.error.message, t.broadcasting_screen.dialog.result_unknown);
      expect(viewModel.isBroadcastResultUnknown, isTrue);
      expect(repository.getUtxoState(1, inputId)!.spentByTransactionHash, txid);
      expect(manager.realm.find<RealmIntegerId>(key)!.value, original);
      expect(repository.getReservationNumber(1), generation);
      expect(node.broadcasts, connected ? 1 : 0);
    });
  }

  test('B8 an undispatched repeat with a failed reconnect keeps the previously released input available', () async {
    await initialize();
    final key = 'Unresolved:1:${viewModel.signedTx!.transactionHash}';
    manager.realm.write(() => manager.realm.add(RealmIntegerId(key, 7)));
    node.broadcastErrors.add(ErrorCodes.nodeIsolateError);
    node.duringBroadcast = () => node.connected = false;
    node.reconnecting = Completer<bool>()..complete(false);
    final generation = repository.getReservationNumber(1);
    final result = await viewModel.broadcast(inheritedTagIds: []);
    expect(result!.error.message, t.broadcasting_screen.dialog.result_unknown);
    expect(viewModel.isBroadcastResultUnknown, isTrue);
    expect(node.broadcasts, 1);
    expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.unspent);
    expect(manager.realm.find<RealmIntegerId>(key)!.value, 7);
    expect(repository.getReservationNumber(1), generation);
  });

  for (final error in [
    ErrorCodes.nodeConnectionError,
    ErrorCodes.broadcastErrorWithMessage('min relay fee not met'),
    ErrorCodes.broadcastErrorWithMessage('txn-already-known'),
    ErrorCodes.broadcastErrorWithMessage('bad-txns-inputs-missingorspent'),
  ]) {
    test('R5a unknown first reply survives resend ${error.message}', () async {
      await initialize();
      node.duringBroadcast = () {
        manager.realm.write(
          () => manager.realm.add(
            RealmIntegerId('Inflight:1:${viewModel.signedTx!.transactionHash}:$inputId', 7),
            update: true,
          ),
        );
      };
      node.broadcastErrors.addAll([ErrorCodes.nodeUnknown, error]);
      final result = await viewModel.broadcast(inheritedTagIds: []);
      expect(result!.error.message, t.broadcasting_screen.dialog.result_unknown);
      expect(viewModel.isBroadcastResultUnknown, isTrue);
      expect(repository.hasUnresolvedSend(1), isTrue);
      expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.outgoing);
    });
  }

  test(
    'A2 a first port failure without a dispatch note allows the real retry to report a definite rejection',
    () async {
      await initialize();
      final txid = viewModel.signedTx!.transactionHash;
      node.broadcastErrors.addAll([ErrorCodes.nodeIsolateError, ErrorCodes.broadcastError]);
      node.duringBroadcast = () {
        if (node.broadcasts == 2) {
          manager.realm.write(() => manager.realm.add(RealmIntegerId('Inflight:1:$txid:$inputId', 9)));
        }
      };
      final result = await viewModel.broadcast(inheritedTagIds: []);
      expect(result!.error.code, ErrorCodes.broadcastError.code);
      expect(viewModel.isBroadcastResultUnknown, isFalse);
      expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.unspent);
      expect(manager.realm.find<RealmIntegerId>('Inflight:1:$txid:$inputId'), isNull);
    },
  );

  for (final dispatched in [false, true]) {
    test('B7 a warning during recheck stops automatic resend, first dispatched=$dispatched', () async {
      await initialize();
      final txid = viewModel.signedTx!.transactionHash;
      node.broadcastErrors.add(
        dispatched ? UnansweredBroadcast(ErrorCodes.nodeUnknown, fromRpc: true) : ErrorCodes.nodeIsolateError,
      );
      node.duringBroadcast =
          () => manager.realm.write(() {
            if (dispatched) manager.realm.add(RealmIntegerId('Inflight:1:$txid:$inputId', 8), update: true);
            manager.realm.add(RealmIntegerId('Unresolved:1:new', 7), update: true);
          });
      final result = await viewModel.broadcast(inheritedTagIds: []);
      expect(node.broadcasts, 1);
      expect(node.lookups, 1);
      expect(result == null, !dispatched);
      expect(viewModel.isBroadcastResultUnknown, dispatched);
      expect(repository.getUtxoState(1, inputId)!.status, dispatched ? UtxoStatus.outgoing : UtxoStatus.unspent);
      expect(manager.realm.find<RealmIntegerId>('Unresolved:1:new')!.value, 7);
    });
  }

  testWidgets('A7 a late resend failure retires its recreated note without reviving an acknowledged warning', (
    tester,
  ) async {
    await tester.runAsync(() => initialize());
    final txid = viewModel.signedTx!.transactionHash;
    final note = 'Inflight:1:$txid:$inputId';
    node.broadcastErrors.addAll([ErrorCodes.nodeIsolateError, ErrorCodes.broadcastError]);
    node.resending = Completer<void>();
    Result<String>? first;
    viewModel.broadcast(inheritedTagIds: []).then((result) => first = result);
    await tester.pump(const Duration(seconds: 15));
    for (var i = 0; first == null && i < 100; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(first, isNotNull);
    expect(node.broadcasts, 2);
    viewModel.dispose();
    manager.realm.write(() {
      manager.realm.delete(manager.realm.find<RealmIntegerId>('Unresolved:1:$txid')!);
      manager.realm.add(RealmIntegerId(note, 8));
    });
    node.resending!.complete();
    for (var i = 0; manager.realm.find<RealmIntegerId>(note) != null && i < 100; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(manager.realm.find<RealmIntegerId>(note), isNull);
    expect(repository.hasUnresolvedSend(1), isFalse);
  });

  for (final outcome in ['success', 'rejected', 'unknown']) {
    test('R2 leaving a dispatched send retires its note only after $outcome', () async {
      await initialize();
      final txid = viewModel.signedTx!.transactionHash;
      final key = 'Inflight:1:$txid:$inputId';
      node.duringBroadcast = () {
        manager.realm.write(() {
          manager.realm.add(RealmIntegerId('Broadcast:1:$txid', 7));
          manager.realm.add(RealmIntegerId(key, 6));
        });
        viewModel.dispose();
      };
      if (outcome != 'success') {
        node.broadcastErrors.add(outcome == 'rejected' ? ErrorCodes.broadcastError : ErrorCodes.nodeUnknown);
      }
      final result = await viewModel.broadcast(inheritedTagIds: []);
      expect(result!.isSuccess, outcome == 'success');
      expect(repository.hasUnresolvedSend(1), outcome == 'unknown');
      expect(
        repository.getUtxoState(1, inputId)!.status,
        outcome == 'rejected' ? UtxoStatus.unspent : UtxoStatus.outgoing,
      );
      expect(manager.realm.find<RealmIntegerId>(key), isNull);
    });
  }

  for (final noted in [true, false]) {
    testWidgets('B2 late verified lookup consumes consent only for an observed dispatch, noted=$noted', (tester) async {
      await tester.runAsync(() => initialize());
      addTag('savings', inputId);
      const older = 'Unresolved:1:older';
      const changed = 'Unresolved:1:changed';
      final note = 'Inflight:1:${viewModel.signedTx!.transactionHash}:$inputId';
      manager.realm.write(() => manager.realm.addAll([RealmIntegerId(older, 7), RealmIntegerId(changed, 8)]));
      node.duringBroadcast = () {
        if (noted) manager.realm.write(() => manager.realm.add(RealmIntegerId(note, 9)));
      };
      node.broadcastErrors.add(UnansweredBroadcast(ErrorCodes.nodeIsolateError, fromRpc: false));
      node.lookingUp = Completer<void>();
      node.transactionFound = true;
      Result<String>? first;
      viewModel.setWarningConsent(true, {older: 7, changed: 8});
      viewModel.broadcast(inheritedTagIds: ['savings']).then((r) => first = r);
      await tester.pump(const Duration(seconds: 15));
      for (var i = 0; first == null && i < 100; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(first?.isFailure, true);
      expect(manager.realm.find<RealmIntegerId>(note), isNull);
      expect(manager.realm.find<RealmIntegerId>(older)?.value, 7);
      manager.realm.write(() => manager.realm.find<RealmIntegerId>(changed)!.value = 10);
      node.lookingUp!.complete();
      for (var i = 0; tagIds(targetId()).isEmpty && i < 100; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(tagIds(targetId()), ['savings']);
      expect(manager.realm.find<RealmIntegerId>(older)?.value, noted ? null : 7);
      expect(manager.realm.find<RealmIntegerId>(changed)?.value, 10);
    });
  }

  testWidgets('a confirmation that ran past the limit never resends afterwards', (tester) async {
    node.broadcastErrors.add(ErrorCodes.nodeIsolateError);
    node.lookingUp = Completer<void>();
    await tester.runAsync(() => initialize());

    Result<String>? result;
    viewModel.broadcast(inheritedTagIds: const []).then((value) => result = value);
    await tester.pump(const Duration(seconds: 15));
    expect(viewModel.isBroadcastResultUnknown, isTrue);
    node.lookingUp!.complete();
    await tester.pump(const Duration(seconds: 1));
    expect(viewModel.isBroadcastResultUnknown, isTrue);
    for (var attempt = 0; result == null && attempt < 40; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.outgoing);

    expect(result, isNotNull);
    expect(node.lookups, 1);
    expect(node.broadcasts, 1);
  });

  testWidgets('a resend that succeeds after the limit still finishes inputs, tags and drafts', (tester) async {
    addTag('savings', inputId);
    node.broadcastErrors.addAll([ErrorCodes.nodeIsolateError, null]);
    node.resending = Completer<void>();
    await tester.runAsync(() => initialize());
    final drafts = TransactionDraftRepository(manager);
    final draft = await tester.runAsync(
      () => drafts.saveUnsignedDraft(
        walletId: 1,
        feeRate: 1,
        isMaxMode: false,
        isFeeSubtractedFromSendAmount: false,
        recipients: [RecipientDraft(address: vault.getAddress(10), amount: 1000000)],
        bitcoinUnit: BitcoinUnit.btc,
      ),
    );
    sendInfo.setUnsignedDraftId(draft!.value.id);

    Result<String>? firstResult;
    viewModel.broadcast(inheritedTagIds: ['savings']).then((value) => firstResult = value);
    await tester.pump(const Duration(seconds: 15));
    expect(viewModel.isBroadcastResultUnknown, isTrue);
    expect(node.broadcasts, 2);
    for (var i = 0; firstResult == null && i < 100; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(firstResult, isNotNull);
    viewModel.dispose();
    sendInfo.clear();
    // The retry can reach the isolate after the first result has already returned.
    final lateNote = 'Inflight:1:${viewModel.signedTx!.transactionHash}:$inputId';
    manager.realm.write(() => manager.realm.add(RealmIntegerId(lateNote, 8)));
    node.resending!.complete();
    for (
      var i = 0;
      i < 100 && (manager.realm.find<RealmIntegerId>(lateNote) != null || drafts.getAllUnsignedDrafts().isNotEmpty);
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    }

    expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.outgoing);
    expect(tagIds(targetId()), ['savings']);
    expect(drafts.getAllUnsignedDrafts(), isEmpty);
    expect(manager.realm.find<RealmIntegerId>(lateNote), isNull);
  });

  Future<void> prepareSignedDraftSave() async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    sendInfo
      ..setTransaction(viewModel.signedTx!)
      ..setFeeRate(1)
      ..setIsMaxMode(false);
  }

  int signedDraftCount() => manager.realm.all<RealmTransactionDraft>().length;

  for (final saveFirst in [true, false]) {
    testWidgets(
      'a draft saved after the result was unknown is removed once the late success lands (saveFirst=$saveFirst)',
      (tester) async {
        node.broadcastErrors.addAll([ErrorCodes.nodeIsolateError, null]);
        node.resending = Completer<void>();
        await tester.runAsync(() => initialize());
        await prepareSignedDraftSave();

        viewModel.broadcast(inheritedTagIds: const []).ignore();
        await tester.pump(const Duration(seconds: 15));
        expect(viewModel.isBroadcastResultUnknown, isTrue);

        Future<void> settle() async {
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 50));
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          }
        }

        if (saveFirst) {
          expect((await tester.runAsync(viewModel.saveTransactionDraft))!.isSuccess, isTrue);
          expect(signedDraftCount(), 1);
          node.resending!.complete();
          await settle();
        } else {
          node.resending!.complete();
          await settle();
          expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.outgoing);
          expect((await tester.runAsync(viewModel.saveTransactionDraft))!.isSuccess, isTrue);
          await settle();
        }

        expect(signedDraftCount(), 0);
      },
    );
  }

  testWidgets('checking an unanswered broadcast gives up after 15 seconds', (tester) async {
    node.broadcastErrors.add(ErrorCodes.nodeIsolateError);
    node.lookingUp = Completer<void>();
    await tester.runAsync(() => initialize());

    Result<String>? result;
    viewModel.broadcast(inheritedTagIds: const []).then((value) => result = value);
    await tester.pump(const Duration(seconds: 14));
    expect(result, isNull);
    expect(viewModel.isBroadcastDispatched, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(viewModel.isBroadcastResultUnknown, isTrue);
    for (var attempt = 0; result == null && attempt < 40; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(result, isNotNull);
    expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.outgoing);

    expect(
      BroadcastingViewModel.broadcastFailureMessage(result!.error.message),
      t.broadcasting_screen.dialog.result_unknown,
    );
    expect(node.broadcasts, 1);
  });

  test('failed broadcast leaves the input spendable', () async {
    node.fails = true;
    await initialize();

    await viewModel.broadcast(inheritedTagIds: const []);

    expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.unspent);
  });

  test('a normal send whose input is already outgoing is reported before broadcasting', () async {
    manager.realm.write(() {
      final input = manager.realm.find<RealmUtxo>(realmInputId)!;
      input.status = 'outgoing';
      input.spentByTransactionHash = _previousHash;
    });

    await initialize(expectedExcludedStatus: SelectedUtxoExcludedStatus.used);
  });

  test('RBF keeps the predecessor as the spender of an already outgoing input', () async {
    manager.realm.write(() {
      final input = manager.realm.find<RealmUtxo>(realmInputId)!;
      input.status = 'outgoing';
      input.spentByTransactionHash = _previousHash;
    });
    transactions.previous = TransactionMock.createUnconfirmedTransactionRecord(transactionHash: _previousHash);
    await initialize(feeBumpingType: FeeBumpingType.rbf);

    await viewModel.broadcast(inheritedTagIds: const []);

    expect(repository.getUtxoState(1, inputId)!.spentByTransactionHash, _previousHash);
  });

  test('RBF inherits predecessor output tags before its output UTXO is synchronized', () async {
    final previousOutput = getUtxoId(_previousHash, 1);
    addTag('savings', previousOutput);
    manager.realm.write(() {
      final input = manager.realm.find<RealmUtxo>(realmInputId)!;
      input.status = 'outgoing';
      input.spentByTransactionHash = _previousHash;
    });
    transactions.previous = TransactionMock.createUnconfirmedTransactionRecord(transactionHash: _previousHash);
    expect(repository.getUtxoState(1, previousOutput), isNull);
    await initialize(feeBumpingType: FeeBumpingType.rbf);
    expect(viewModel.prepareTagInheritance().map((tag) => tag.id), ['savings']);
    await viewModel.broadcast(inheritedTagIds: ['savings']);
    expect(tagIds(targetId()), ['savings']);
    expect(tagIds(previousOutput), isEmpty);
    expect(node.broadcasts, 1);
  });

  test('confirmed predecessor output tags are not candidates for another transaction', () async {
    addTag('savings', getUtxoId(_previousHash, 1));
    manager.realm.write(() {
      final input = manager.realm.find<RealmUtxo>(realmInputId)!;
      input.status = 'outgoing';
      input.spentByTransactionHash = _previousHash;
    });
    transactions.previous = TransactionMock.createConfirmedTransactionRecord(transactionHash: _previousHash);
    await initialize(feeBumpingType: FeeBumpingType.rbf);
    expect(viewModel.prepareTagInheritance(), isEmpty);
  });

  test('second RBF unions immediate predecessor tags with extra input tags onto every own output', () async {
    addTag('savings', inputId);
    await initialize();
    await viewModel.broadcast(inheritedTagIds: ['savings']);
    final originalHash = viewModel.signedTx!.transactionHash;
    manager.realm.write(() {
      final input = manager.realm.find<RealmUtxo>(realmInputId)!;
      input.status = 'outgoing';
      input.spentByTransactionHash = originalHash;
    });
    transactions.previous = TransactionMock.createUnconfirmedTransactionRecord(transactionHash: originalHash);

    await initialize(outputAmount: 998000, feeBumpingType: FeeBumpingType.rbf);
    expect(viewModel.prepareTagInheritance().map((tag) => tag.id), ['savings']);
    await viewModel.broadcast(inheritedTagIds: ['savings']);
    final firstBumpHash = viewModel.signedTx!.transactionHash;
    final firstBumpOutput = getUtxoId(firstBumpHash, 0);
    addTag('reviewed', firstBumpOutput);
    const extraHash = 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
    final extraInputId = getUtxoId(extraHash, 3);
    addTag('salary', extraInputId);
    manager.realm.write(() {
      manager.realm.find<RealmUtxo>(realmInputId)!.spentByTransactionHash = firstBumpHash;
      manager.realm.add(
        UtxoMock.createUnspentRealmUtxo(
          walletId: 1,
          address: vault.getAddress(1),
          amount: 300000,
          transactionHash: extraHash,
          index: 3,
          addressIndex: 1,
        ),
      );
    });
    transactions.previous = TransactionMock.createUnconfirmedTransactionRecord(transactionHash: firstBumpHash);
    wallets.ownedAddresses.add(vault.getAddress(2));
    final secondBump = Transaction.withInputsAndOutputs(
      [
        TransactionInput.forPayment(_inputHash, 0, sequence: 0xfffffffd),
        TransactionInput.forPayment(extraHash, 3, sequence: 0xfffffffd),
      ],
      [
        TransactionOutput.forPayment(400000, vault.getAddress(10)),
        TransactionOutput.forPayment(400000, vault.getAddress(2)),
        TransactionOutput.forPayment(
          497000,
          vault.getAddress(1, isChange: true),
          derivationPath: "${vault.derivationPath}/1/1",
          isChangeOutput: true,
        ),
      ],
      AddressType.p2wpkh,
    );
    secondBump.utxoList.addAll([
      Utxo(_inputHash, 0, 1000000, "${vault.derivationPath}/0/0"),
      Utxo(extraHash, 3, 300000, "${vault.derivationPath}/0/1"),
    ]);
    await initializeTransaction(secondBump, feeBumpingType: FeeBumpingType.rbf);
    const expectedTags = ['savings', 'reviewed', 'salary'];
    expect(viewModel.prepareTagInheritance().map((tag) => tag.id), unorderedEquals(expectedTags));
    expect((await viewModel.broadcast(inheritedTagIds: expectedTags))!.isSuccess, isTrue);
    final secondBumpHash = viewModel.signedTx!.transactionHash;
    expect(tagIds(getUtxoId(secondBumpHash, 0)), isEmpty);
    for (final index in [1, 2]) {
      expect(tagIds(getUtxoId(secondBumpHash, index)), unorderedEquals(expectedTags));
    }
    for (final source in [inputId, extraInputId, getUtxoId(originalHash, 0), firstBumpOutput]) {
      expect(tagIds(source), isEmpty);
    }
    expect(node.broadcasts, 3);
  });

  test('CPFP inherits the spent incoming output tags while preserving a sibling output', () async {
    addTag('incoming', inputId);
    final siblingId = getUtxoId(_inputHash, 1);
    addTag('sibling', siblingId);
    manager.realm.write(() {
      final input = manager.realm.find<RealmUtxo>(realmInputId)!;
      input.status = 'incoming';
      input.blockHeight = 0;
    });
    await initialize();
    expect(viewModel.prepareTagInheritance().map((tag) => tag.id), ['incoming']);
    await viewModel.broadcast(inheritedTagIds: ['incoming']);
    expect(tagIds(targetId()), ['incoming']);
    expect(tagIds(inputId), isEmpty);
    expect(tagIds(siblingId), ['sibling']);
    expect(node.broadcasts, 1);
  });

  test('full send has no consent candidates and removes source links only after success', () async {
    addTag('savings', inputId);
    await initialize(ownOutput: false);
    expect(viewModel.prepareTagInheritance(), isEmpty);
    expect(tagIds(inputId), ['savings']);
    await viewModel.broadcast(inheritedTagIds: []);
    expect(tagIds(inputId), isEmpty);
    expect(tagIds(targetId()), isEmpty);
  });

  test('declining inheritance keeps tag definitions but clears consumed associations', () async {
    addTag('savings', inputId);
    await initialize();
    viewModel.prepareTagInheritance();
    await viewModel.broadcast(inheritedTagIds: []);
    expect(tagIds(inputId), isEmpty);
    expect(tagIds(targetId()), isEmpty);
    expect(repository.getUtxoTags(1).value.map((tag) => tag.id), ['savings']);
  });

  test('unknown or more than five selected tags are rejected before network broadcast', () async {
    for (var i = 0; i < 6; i++) {
      addTag('tag$i', inputId);
    }
    await initialize();
    final candidates = viewModel.prepareTagInheritance().map((tag) => tag.id).toList();
    expect(candidates, hasLength(6));
    await expectLater(viewModel.broadcast(inheritedTagIds: ['unknown']), throwsArgumentError);
    await expectLater(viewModel.broadcast(inheritedTagIds: candidates), throwsArgumentError);
    expect(node.broadcasts, 0);
    expect(tagIds(inputId), hasLength(6));

    await viewModel.broadcast(inheritedTagIds: candidates.take(5).toList());
    expect(tagIds(targetId()), unorderedEquals(candidates.take(5)));
    expect(tagIds(inputId), isEmpty);
  });

  test('tag persistence failure after node acceptance never reports transaction failure', () async {
    addTag('savings', inputId);
    await initialize();
    viewModel.prepareTagInheritance();
    node.duringBroadcast = () {
      manager.realm.write(() => manager.realm.delete(manager.realm.find<RealmUtxoTag>('savings')!));
    };
    expect((await viewModel.broadcast(inheritedTagIds: ['savings']))!.isSuccess, isTrue);
    expect(viewModel.tagInheritanceFailed, isTrue);
    expect(node.broadcasts, 1);
  });

  group('dispatch authorization', () {
    const passedWithLock = YubikeyGateResult.passed(lockOn: true);
    SinglesigWalletItem walletItem({required bool hot}) => SinglesigWalletItem(
      id: 1,
      name: 'Test',
      colorIndex: 0,
      iconIndex: 0,
      descriptor: vault.descriptor,
      hotWalletMetadata:
          hot
              ? HotWalletMetadata(
                walletId: 1,
                secureStorageKey: 'key',
                masterFingerprint: '00000000',
                derivationPath: vault.derivationPath,
                accountIndex: 0,
                backupVerified: true,
                enterPassphraseWhenSigning: false,
                createdAt: DateTime(2026),
              )
              : null,
    );
    void setInputStatus(String status) {
      manager.realm.write(() => manager.realm.find<RealmUtxo>(realmInputId)!.status = status);
    }

    test('a watch-only send asks once, after the connection is ready and before the node', () async {
      node.connected = false;
      node.reconnecting = Completer<bool>();
      await initialize();
      final gate = Completer<YubikeyGateResult>();
      authorize = (_) => gate.future;

      final pending = viewModel.broadcast(inheritedTagIds: const []);
      await Future<void>.delayed(Duration.zero);
      expect(authorizations, 0);
      node.reconnecting!.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(authorizations, 1);
      expect(node.broadcasts, 0);
      expect(viewModel.isBroadcastDispatched, isFalse);
      gate.complete(passedWithLock);

      expect((await pending)!.isSuccess, isTrue);
      expect(authorizations, 1);
      expect(node.broadcasts, 1);
    });

    test('a cancel while waiting for the connection never asks', () async {
      node.connected = false;
      node.reconnecting = Completer<bool>();
      await initialize();

      final pending = viewModel.broadcast(inheritedTagIds: const []);
      await Future<void>.delayed(Duration.zero);
      viewModel.cancelPendingBroadcast();
      node.reconnecting!.complete(true);

      expect(await pending, isNull);
      expect(authorizations, 0);
      expect(node.broadcasts, 0);
    });

    test('a cancel during the authorization reaches it, and its late pass never sends', () async {
      await initialize();
      final gate = Completer<YubikeyGateResult>();
      var signalled = false;
      authorize = (cancelled) {
        cancelled.then((_) => signalled = true);
        return gate.future;
      };

      final pending = viewModel.broadcast(inheritedTagIds: const []);
      await Future<void>.delayed(Duration.zero);
      expect(authorizations, 1);
      viewModel.cancelPendingBroadcast();

      expect(await pending, isNull);
      expect(signalled, isTrue);
      gate.complete(passedWithLock);
      await Future<void>.delayed(Duration.zero);
      expect(node.broadcasts, 0);
      expect(viewModel.isBroadcastDispatched, isFalse);
      expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.unspent);
    });

    test('a cancelled authorization ends as a cancel, and the next send asks again', () async {
      await initialize();
      authorize = (_) async => const YubikeyGateResult.cancelled();

      expect(await viewModel.broadcast(inheritedTagIds: const []), isNull);
      expect(node.broadcasts, 0);
      expect(viewModel.isBroadcastDispatched, isFalse);

      authorize = (_) async => passedWithLock;
      expect((await viewModel.broadcast(inheritedTagIds: const []))!.isSuccess, isTrue);
      expect(authorizations, 2);
      expect(node.broadcasts, 1);
    });

    for (final (name, gate, message) in [
      ('key', const YubikeyGateResult.failed(message: 'reason', lockOn: true), 'reason'),
      ('lock record', const YubikeyGateResult.failed(message: 'unreadable'), 'unreadable'),
      (
        'biometric or PIN',
        const YubikeyGateResult.failed(lockOn: true),
        t.send_confirm_screen.authentication_failed_description,
      ),
    ]) {
      test('a failed $name authorization is reported once without sending, tracking or local changes', () async {
        addTag('savings', inputId);
        await initialize();
        viewModel.prepareTagInheritance();
        authorize = (_) async => gate;

        final result = await viewModel.broadcast(inheritedTagIds: ['savings']);

        expect(BroadcastingViewModel.broadcastFailureMessage(result!.error.message), message);
        expect(node.broadcasts, 0);
        expect(node.lookups, 0);
        expect(viewModel.isBroadcastResultUnknown, isFalse);
        expect(viewModel.isBroadcastDispatched, isFalse);
        expect(viewModel.isTransactionAccepted, isFalse);
        expect(tagIds(inputId), ['savings']);
        expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.unspent);
      });
    }

    test('the hot wallet that just signed these bytes is not asked again', () async {
      wallets.wallet = walletItem(hot: true);
      locallySigned = (signed) => (walletId: 1, signedPsbt: signed);
      authorize = (_) async => const YubikeyGateResult.cancelled();
      await initialize();

      expect((await viewModel.broadcast(inheritedTagIds: const []))!.isSuccess, isTrue);
      expect(authorizations, 0);
      expect(node.broadcasts, 1);
    });

    for (final (name, hot, handed) in <(String, bool, ({int walletId, String signedPsbt}) Function(String)?)>[
      ('other signed bytes', true, (signed) => (walletId: 1, signedPsbt: '$signed ')),
      ('another wallet', true, (signed) => (walletId: 2, signedPsbt: signed)),
      ('a wallet that is not hot', false, (signed) => (walletId: 1, signedPsbt: signed)),
      ('an externally signed transaction of a wallet that became hot', true, null),
    ]) {
      test('$name is asked before the node', () async {
        wallets.wallet = walletItem(hot: hot);
        locallySigned = handed;
        authorize = (_) async => const YubikeyGateResult.cancelled();
        await initialize();

        expect(await viewModel.broadcast(inheritedTagIds: const []), isNull);
        expect(authorizations, 1);
        expect(node.broadcasts, 0);
      });
    }

    test('the exemption is decided when the transaction is handed over, not when the screen opened', () async {
      wallets.wallet = walletItem(hot: true);
      locallySigned = (signed) => (walletId: 1, signedPsbt: signed);
      authorize = (_) async => const YubikeyGateResult.cancelled();
      node.connected = false;
      node.reconnecting = Completer<bool>();
      await initialize();

      final pending = viewModel.broadcast(inheritedTagIds: const []);
      await Future<void>.delayed(Duration.zero);
      wallets.wallet = walletItem(hot: false);
      node.reconnecting!.complete(true);

      expect(await pending, isNull);
      expect(authorizations, 1);
      expect(node.broadcasts, 0);
    });

    test('resending an unanswered broadcast does not ask again', () async {
      node.broadcastErrors.addAll([ErrorCodes.nodeUnknown, null]);
      authorize = (_) async => passedWithLock;
      await initialize();

      expect((await viewModel.broadcast(inheritedTagIds: const []))!.isSuccess, isTrue);
      expect(node.broadcasts, 2);
      expect(authorizations, 1);
    });

    for (final (status, message) in [
      ('locked', t.alert.error_send.locked_utxo_included),
      ('outgoing', t.alert.error_send.used_utxo_included),
    ]) {
      test('an input that became $status while the key was asked is not sent', () async {
        await initialize();
        authorize = (_) async {
          setInputStatus(status);
          return passedWithLock;
        };

        final result = await viewModel.broadcast(inheritedTagIds: const []);

        expect(BroadcastingViewModel.broadcastFailureMessage(result!.error.message), message);
        expect(node.broadcasts, 0);
        expect(node.lookups, 0);
        expect(viewModel.isBroadcastDispatched, isFalse);
      });
    }

    test('a failed authorization on a resend of an unresolved transaction keeps the result-unknown notice', () async {
      await initialize();
      await repository.markUnspentInputsAsOutgoing(1, viewModel.signedTx!, unresolved: true);
      final txid = viewModel.signedTx!.transactionHash;
      final key = 'Unresolved:1:$txid';
      final original = manager.realm.find<RealmIntegerId>(key)!.value;
      final generation = repository.getReservationNumber(1);
      authorize = (_) async => YubikeyGateResult.failed(message: t.yubikey_lock.errors.wrong_key, lockOn: true);

      final result = await viewModel.broadcast(inheritedTagIds: const []);

      expect(
        result!.error.message,
        '${t.yubikey_lock.errors.wrong_key}\n\n${t.broadcasting_screen.dialog.result_unknown}',
      );
      expect(viewModel.isBroadcastResultUnknown, isTrue);
      expect(viewModel.isStoppedAtAuthorization, isTrue);
      expect(viewModel.isBroadcastDispatched, isFalse);
      expect(node.broadcasts, 0);
      expect(node.lookups, 0);
      expect(repository.getUtxoState(1, inputId)!.status, UtxoStatus.outgoing);
      expect(repository.getUtxoState(1, inputId)!.spentByTransactionHash, txid);
      expect(manager.realm.find<RealmIntegerId>(key)!.value, original);
      expect(repository.getReservationNumber(1), generation);

      // 다음 시도는 새로 판단한다.
      authorize = (_) async => passedWithLock;
      expect((await viewModel.broadcast(inheritedTagIds: const []))!.isSuccess, isTrue);
      expect(viewModel.isBroadcastResultUnknown, isFalse);
    });

    for (final (name, block) in <(String, Future<void> Function())>[
      ('was spent by a synchronized transaction', () => repository.deleteUtxosByTransaction(1, viewModel.signedTx!)),
      ('became locked', () async => setInputStatus('locked')),
    ]) {
      test('an input that $name while the key was asked on a resend of an unresolved transaction only asks to '
          'check the history', () async {
        await initialize();
        await repository.markUnspentInputsAsOutgoing(1, viewModel.signedTx!, unresolved: true);
        authorize = (_) async {
          await block();
          return passedWithLock;
        };

        final result = await viewModel.broadcast(inheritedTagIds: const []);

        expect(result!.error.message, t.broadcasting_screen.dialog.result_unknown);
        expect(result.error.code, ErrorCodes.broadcastError.code);
        expect(viewModel.isBroadcastResultUnknown, isTrue);
        expect(viewModel.isStoppedAtAuthorization, isTrue);
        expect(viewModel.isBroadcastDispatched, isFalse);
        expect(node.broadcasts, 0);
        expect(node.lookups, 0);
      });
    }

    // 동기화가 이 거래를 확정으로 기록하면 입력 행이 지워진다. 그 '사용됨'으로 다시 만들라고 하지 않고 노드의 답을 확인한다.
    for (final unresolved in [true, false]) {
      test('a resend of a transaction confirmed while the key was asked goes to the node and finishes '
          '(${unresolved ? 'earlier result unknown' : 'no earlier attempt'})', () async {
        await initialize();
        final txid = viewModel.signedTx!.transactionHash;
        if (unresolved) await repository.markUnspentInputsAsOutgoing(1, viewModel.signedTx!, unresolved: true);
        authorize = (_) async {
          await repository.deleteUtxosByTransaction(1, viewModel.signedTx!);
          transactions.confirmed.add(txid);
          return passedWithLock;
        };
        // 노드는 이미 블록에 있는 거래를 다시 받으면 '이미 있음'으로 답하고, 조회로 확인된다.
        node.broadcastErrors.add(UnansweredBroadcast(ErrorCodes.nodeUnknown, fromRpc: true));
        node.transactionFound = true;

        final result = await viewModel.broadcast(inheritedTagIds: const []);

        expect(result!.isSuccess, isTrue);
        expect(result.value, txid);
        expect(node.broadcasts, 1);
        expect(node.lookups, 1);
        expect(viewModel.isTransactionAccepted, isTrue);
        expect(viewModel.isBroadcastResultUnknown, isFalse);
        expect(viewModel.isStoppedAtAuthorization, isFalse);
      });
    }

    test('a lock-on pass resends an unresolved transaction over the inputs it reserved itself', () async {
      await initialize();
      await repository.markUnspentInputsAsOutgoing(1, viewModel.signedTx!, unresolved: true);
      authorize = (_) async => passedWithLock;

      final result = await viewModel.broadcast(inheritedTagIds: const []);

      expect(result!.isSuccess, isTrue);
      expect(node.broadcasts, 1);
      expect(viewModel.isStoppedAtAuthorization, isFalse);
    });

    test('with the lock off the inputs are not checked again', () async {
      await initialize();
      authorize = (_) async {
        setInputStatus('locked');
        return const YubikeyGateResult.passed();
      };

      expect((await viewModel.broadcast(inheritedTagIds: const []))!.isSuccess, isTrue);
      expect(node.broadcasts, 1);
    });

    test('fee bumping keeps its outgoing input but stops when the pinned original confirmed meanwhile', () async {
      manager.realm.write(() {
        final input = manager.realm.find<RealmUtxo>(realmInputId)!;
        input.status = 'outgoing';
        input.spentByTransactionHash = _previousHash;
      });
      transactions.previous = TransactionMock.createUnconfirmedTransactionRecord(transactionHash: _previousHash);
      await initialize(feeBumpingType: FeeBumpingType.rbf);
      authorize = (_) async {
        // 묻는 동안 공유 provider가 가리키는 거래가 바뀌어도, 시작할 때 잡은 원거래를 본다.
        transactions.previous = null;
        transactions.confirmed.add(_previousHash);
        return passedWithLock;
      };

      final blocked = await viewModel.broadcast(inheritedTagIds: const []);

      expect(
        BroadcastingViewModel.broadcastFailureMessage(blocked!.error.message),
        t.transaction_fee_bumping_screen.dialog.confirmed_alert_description,
      );
      // 화면은 이 표시로 기존의 '거래 자세히 보기' 팝업을 고른다.
      expect(viewModel.isOriginalConfirmed, isTrue);
      expect(node.broadcasts, 0);

      transactions.previous = TransactionMock.createUnconfirmedTransactionRecord(transactionHash: _previousHash);
      transactions.confirmed.clear();
      authorize = (_) async => passedWithLock;
      expect((await viewModel.broadcast(inheritedTagIds: const []))!.isSuccess, isTrue);
      expect(viewModel.isOriginalConfirmed, isFalse);
      expect(node.broadcasts, 1);
    });

    test('a confirmed fee-bump original keeps its own notice when the bump result is unknown', () async {
      manager.realm.write(() {
        final input = manager.realm.find<RealmUtxo>(realmInputId)!;
        input.status = 'outgoing';
        input.spentByTransactionHash = _previousHash;
      });
      transactions.previous = TransactionMock.createUnconfirmedTransactionRecord(transactionHash: _previousHash);
      await initialize(feeBumpingType: FeeBumpingType.rbf);
      final key = 'Unresolved:1:${viewModel.signedTx!.transactionHash}';
      manager.realm.write(() => manager.realm.add(RealmIntegerId(key, 7)));
      authorize = (_) async {
        transactions.previous = null;
        transactions.confirmed.add(_previousHash);
        return passedWithLock;
      };

      final result = await viewModel.broadcast(inheritedTagIds: const []);

      expect(result!.error.message, t.transaction_fee_bumping_screen.dialog.confirmed_alert_description);
      expect(viewModel.isOriginalConfirmed, isTrue);
      expect(viewModel.isBroadcastResultUnknown, isFalse);
      expect(node.broadcasts, 0);
      expect(manager.realm.find<RealmIntegerId>(key)!.value, 7);
    });
  });
}
