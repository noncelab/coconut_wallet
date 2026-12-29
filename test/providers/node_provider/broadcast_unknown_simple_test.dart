import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/main.dart' show openAppRealm;
import 'package:coconut_wallet/core/transaction/transaction_builder.dart';
import 'package:coconut_wallet/constants/realm_constants.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/error/app_error.dart';
import 'package:coconut_wallet/model/node/electrum_server.dart';
import 'package:coconut_wallet/model/node/spawn_isolate_dto.dart';
import 'package:coconut_wallet/model/node/subscribe_stream_dto.dart';
import 'package:coconut_wallet/model/node/script_status.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/transaction_draft.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/balance_sync_service.dart';
import 'package:coconut_wallet/providers/node_provider/isolate/isolate_manager.dart';
import 'package:coconut_wallet/providers/node_provider/isolate/isolate_controller.dart';
import 'package:coconut_wallet/providers/node_provider/isolate/isolate_enum.dart';
import 'package:coconut_wallet/providers/node_provider/isolate/isolate_initializer.dart';
import 'package:coconut_wallet/providers/node_provider/network_service.dart';
import 'package:coconut_wallet/providers/node_provider/resync/wallet_resync_service.dart';
import 'package:coconut_wallet/providers/node_provider/state/isolate_state_manager.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/node_provider/subscription/script_callback_service.dart';
import 'package:coconut_wallet/providers/node_provider/subscription/script_sync_service.dart';
import 'package:coconut_wallet/providers/node_provider/subscription/subscription_service.dart';
import 'package:coconut_wallet/providers/node_provider/transaction/transaction_record_service.dart';
import 'package:coconut_wallet/providers/node_provider/transaction/transaction_sync_service.dart';
import 'package:coconut_wallet/providers/node_provider/utxo_sync_service.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/view_model/send/broadcasting_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/address_repository.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/realm_manager.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/repository/realm/subscription_repository.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart';
import 'package:coconut_wallet/repository/realm/transaction_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/repository/realm/wallet_repository.dart';
import 'package:coconut_wallet/services/electrum_service.dart';
import 'package:coconut_wallet/services/network/socket/socket_manager.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:coconut_wallet/services/model/response/electrum_response_types.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:coconut_wallet/utils/electrum_utils.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:realm/realm.dart' hide Transaction;

import '../../mock/script_status_mock.dart';
import '../../mock/transaction_mock.dart';
import '../../mock/utxo_mock.dart';
import 'utxo/utxo_sync_service_test.mocks.dart' show MockNodeStateManager;

class _ObservedUtxos extends UtxoRepository {
  Future<void> Function(String phase)? atPhase;
  String? observedAddress;
  bool rollBackNextUnknown = false;
  Completer<void>? receivedSaved;
  Completer<void>? childMarked;
  String? childHash;
  _ObservedUtxos(super.manager);
  @override
  Future<bool> markUnspentInputsAsOutgoing(
    int walletId,
    Transaction transaction, {
    bool unresolved = false,
    Map<String, int> approvedWarnings = const {},
    bool dispatchNoteConsumed = false,
  }) async {
    if (unresolved && rollBackNextUnknown) {
      rollBackNextUnknown = false;
      await realm.writeAsync(() {
        realm.add(RealmIntegerId('rollback-probe', 1));
        realm.add(RealmIntegerId('rollback-probe', 2));
      });
      fail('Duplicate primary key should roll back the write');
    }
    if (!unresolved) await atPhase?.call('after success');
    final hadNote = await super.markUnspentInputsAsOutgoing(
      walletId,
      transaction,
      unresolved: unresolved,
      approvedWarnings: approvedWarnings,
      dispatchNoteConsumed: dispatchNoteConsumed,
    );
    if (unresolved) await atPhase?.call('after unknown marking');
    return hadNote;
  }

  @override
  Future<bool> markUtxoAsOutgoing(int walletId, Transaction transaction, {int? reservationNumber}) async {
    final result = await super.markUtxoAsOutgoing(walletId, transaction, reservationNumber: reservationNumber);
    if (transaction.transactionHash == childHash && childMarked?.isCompleted == false) childMarked!.complete();
    return result;
  }

  @override
  Future<Result<bool>> addAllUtxos(
    int walletId,
    List<UtxoState> values, {
    ({int number, Map<String, String> outpoints, bool Function() current})? release,
  }) async {
    final result = await super.addAllUtxos(walletId, values, release: release);
    if (values.any((u) => u.to == observedAddress) && receivedSaved?.isCompleted == false) receivedSaved!.complete();
    return result;
  }
}

class _Wallets extends Fake implements WalletProvider {
  final WalletItemBase wallet;
  _Wallets(this.wallet);
  @override
  WalletItemBase getWalletById(int id) => wallet;
  @override
  bool containsAddress(int id, String address, {bool? isChange}) =>
      address == wallet.walletBase.getAddress(0) || address == wallet.walletBase.getAddress(0, isChange: true);
}

class _Transactions extends Fake implements TransactionProvider {
  final TransactionRepository repo;
  _Transactions(this.repo);
  @override
  TransactionRecord? getTransactionRecord(int walletId, String hash) => repo.getTransactionRecord(walletId, hash);
}

class _Node extends Fake implements NodeProvider {
  bool unknown = true;
  Future<Result<String>> Function(Transaction)? dispatch;
  Future<Result<String>> Function(String)? lookup;
  final submitted = <String>[];
  Future<Result<BlockTimestamp>> Function()? probe;
  Future<bool> Function()? attemptReconnect;
  @override
  String get host => 'localhost';
  @override
  Future<Result<BlockTimestamp>> getLatestBlock() async =>
      probe?.call() ?? Result.success(BlockTimestamp(200, DateTime(2026)));
  @override
  Future<bool> reconnectWithoutWaitingForSync() async => attemptReconnect?.call() ?? true;
  @override
  Future<Result<String>> getTransaction(String txHash) async =>
      lookup?.call(txHash) ?? Result.failure(ErrorCodes.nodeUnknown);
  @override
  Future<Result<String>> broadcast(Transaction transaction, {int? walletId}) async {
    submitted.add(transaction.serialize());
    if (dispatch != null) return dispatch!(transaction);
    return unknown
        ? Result.failure(UnansweredBroadcast(ErrorCodes.nodeIsolateError, fromRpc: false))
        : Result.success(transaction.transactionHash);
  }
}

class _OfflineHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => throw const SocketException('Public fallback offline');
}

void _startWireIsolate((String, void Function(SpawnIsolateDto), SpawnIsolateDto) args) {
  Configuration.defaultRealmPath = args.$1;
  HttpOverrides.global = _OfflineHttp();
  args.$2(args.$3);
}

class _HeldNetwork extends Fake implements NetworkService {
  bool rejected = false;
  final started = [Completer<void>(), Completer<void>()];
  final finish = [Completer<void>(), Completer<void>()];
  @override
  Future<Result<String>> broadcast(Transaction transaction) async {
    final index = started.indexWhere((call) => !call.isCompleted);
    started[index].complete();
    await finish[index].future;
    if (index == 0) return Result.failure(ErrorCodes.nodeUnknown);
    return rejected ? Result.failure(ErrorCodes.broadcastError) : Result.success(transaction.transactionHash);
  }
}

class _IsolateState extends Fake implements IsolateStateManager {}

class _Resync extends Fake implements WalletResyncService {}

class _Connectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  bool online = false;
  @override
  bool get isInternetOn => online;
  @override
  bool get isInternetOff => !online;
}

class _Isolate extends Fake implements IsolateManager {
  final SubscriptionService subscriptions;
  _Isolate(this.subscriptions);
  @override
  Future<Result<bool>> subscribeWallet(WalletItemBase wallet) => subscriptions.subscribeWallet(wallet);
  @override
  Future<Result<bool>> syncDormantAddresses(WalletItemBase wallet) async => Result.success(true);
  @override
  Future<void> closeIsolate() async {}
}

class _RefreshNode extends NodeProvider {
  _RefreshNode(_Connectivity connectivity, SubscriptionService subscriptions)
    : super(
        const ElectrumServer('localhost', 50001, false),
        NetworkType.testnet,
        connectivity,
        ValueNotifier(WalletLoadState.loadCompleted),
        ValueNotifier(<WalletItemBase>[]),
        null,
        isolateManager: _Isolate(subscriptions),
      );
  @override
  bool get isConnected => true;
}

class _Electrum extends Fake implements ElectrumService {
  late Future<String> Function(String) sendRaw;
  @override
  Future<String> broadcast(String rawTransaction) => sendRaw(rawTransaction);
  final Transaction funding;
  Transaction sent;
  final String receive;
  final String change;
  bool accepted = false;
  bool hideFunding = false;
  @override
  int get broadcastsInFlight => broadcastsByTxid.values.fold(0, (total, count) => total + count);
  @override
  final broadcastsByTxid = <String, int>{};
  @override
  int observationEpoch = 0;
  Transaction? replacement;
  Transaction? child;
  bool childLive = true;
  bool normalCpfp = false;
  bool listChild = false;
  bool incomingParent = false;
  int replacementHeight = 0;
  Completer<void>? replacementStarted;
  Completer<void>? releaseReplacement;
  int sentHeight = 0;
  bool failUnspent = false;
  Completer<void>? receiveUnspentStarted;
  Completer<void>? holdNextReceiveUnspent;
  Completer<void>? sentReadStarted;
  Completer<void>? holdNextSentRead;
  Completer<void>? holdChangeUnspent;
  Transaction? unrelatedDeposit;
  Transaction? extraPending;
  Completer<void>? extraReadStarted;
  Completer<void>? allowExtraRead;
  bool acceptBeforeUnspent = false;
  int unspentCalls = 0;
  int historyCalls = 0;
  int balanceCalls = 0;
  int transactionCalls = 0;
  (int, int, int) get rpcCounts => (historyCalls, balanceCalls, unspentCalls);
  (int, int, int) callsSince((int, int, int) before) => (
    historyCalls - before.$1,
    balanceCalls - before.$2,
    unspentCalls - before.$3,
  );
  _Electrum(this.funding, this.sent, this.receive, this.change);
  @override
  Future<List<GetTxHistoryRes>> getHistory(AddressType type, String address) async {
    historyCalls++;
    if (replacement != null) {
      return [
        if (address == receive) GetTxHistoryRes(height: 100, txHash: funding.transactionHash),
        if (address == receive) GetTxHistoryRes(height: replacementHeight, txHash: replacement!.transactionHash),
        if (address == change && childLive) GetTxHistoryRes(height: 0, txHash: child!.transactionHash),
      ];
    }
    return [
      if (address == receive) GetTxHistoryRes(height: 100, txHash: funding.transactionHash),
      if (accepted && (address == change || (address == receive && !incomingParent)))
        GetTxHistoryRes(height: sentHeight, txHash: sent.transactionHash),
      if (normalCpfp && address == change) GetTxHistoryRes(height: replacementHeight, txHash: child!.transactionHash),
      if (unrelatedDeposit != null && address == change)
        GetTxHistoryRes(height: 101, txHash: unrelatedDeposit!.transactionHash),
    ];
  }

  @override
  Future<GetBalanceRes> getBalance(AddressType type, String address) async {
    balanceCalls++;
    if (address == receive) return GetBalanceRes(confirmed: accepted ? 0 : 1000000, unconfirmed: 0);
    final amount = address == change ? (accepted ? 599000 : unrelatedDeposit?.outputs.first.amount ?? 0) : 0;
    final confirmed = !accepted || sentHeight > 0;
    return GetBalanceRes(confirmed: confirmed ? amount : 0, unconfirmed: confirmed ? 0 : amount);
  }

  @override
  Future<List<ListUnspentRes>> getUnspentList(AddressType type, String address) async {
    unspentCalls++;
    if (address == change) await holdChangeUnspent?.future;
    if (acceptBeforeUnspent && address == receive) {
      acceptBeforeUnspent = false;
      accepted = true;
    }
    if (failUnspent) throw TimeoutException('synthetic lost listunspent response');
    final result = [
      if (listChild && address == change)
        ListUnspentRes(height: 0, txHash: child!.transactionHash, txPos: 0, value: 598000),
      if ((!accepted || incomingParent) &&
          !hideFunding &&
          (replacement == null || incomingParent) &&
          address == receive)
        ListUnspentRes(height: 100, txHash: funding.transactionHash, txPos: 0, value: 1000000),
      if (unrelatedDeposit != null && address == change)
        ListUnspentRes(
          height: 101,
          txHash: unrelatedDeposit!.transactionHash,
          txPos: 0,
          value: unrelatedDeposit!.outputs.first.amount,
        ),
      if (accepted && replacement == null && !normalCpfp && address == change)
        ListUnspentRes(height: sentHeight, txHash: sent.transactionHash, txPos: 1, value: 599000),
    ];
    final hold = holdNextReceiveUnspent;
    if (address == receive && hold != null) {
      holdNextReceiveUnspent = null;
      receiveUnspentStarted!.complete();
      await hold.future;
    }
    return result;
  }

  @override
  Future<String> getTransactionFromServer(
    String hash, {
    bool? verbose,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    try {
      return await getTransaction(hash, verbose: verbose, timeout: timeout);
    } on StateError {
      throw {'code': 2, 'message': 'No such mempool or blockchain transaction.'};
    }
  }

  @override
  Future<String> getTransaction(String hash, {bool? verbose, Duration timeout = const Duration(seconds: 5)}) async {
    transactionCalls++;
    if (hash == replacement?.transactionHash) {
      if (replacementStarted?.isCompleted == false) replacementStarted!.complete();
      await releaseReplacement?.future;
      return replacement!.serialize();
    }
    if (hash == child?.transactionHash && childLive) return child!.serialize();
    if (hash == extraPending?.transactionHash) {
      if (extraReadStarted?.isCompleted == false) extraReadStarted!.complete();
      await allowExtraRead?.future;
      return extraPending!.serialize();
    }
    if (hash == funding.transactionHash) return funding.serialize();
    if (hash == unrelatedDeposit?.transactionHash) return unrelatedDeposit!.serialize();
    if (accepted && hash == sent.transactionHash) {
      final hold = holdNextSentRead;
      if (hold != null) {
        holdNextSentRead = null;
        sentReadStarted!.complete();
        await hold.future;
      }
      return sent.serialize();
    }
    throw StateError('synthetic transaction absent');
  }

  @override
  Future<List<Transaction>> getPreviousTransactions(Transaction tx, {List<Transaction>? existingTxList}) async =>
      tx.transactionHash == sent.transactionHash ? [funding] : [];
  @override
  Future<String?> subscribeScriptForWallet(
    AddressType type,
    String address, {
    required int walletId,
    required Function(String, String?) onUpdate,
  }) async =>
      accepted && (address == receive || address == change)
          ? 'sent-$sentHeight'
          : address == receive
          ? 'funding-history-unchanged'
          : (address == change && unrelatedDeposit != null ? 'new-deposit' : null);
  @override
  Future<bool> unsubscribeScriptForWallet(AddressType type, String address, {required int walletId}) async => true;
  @override
  Future<Map<int, BlockTimestamp>> fetchBlocksByHeight(Set<int> heights) async => {
    for (final height in heights) height: BlockTimestamp(height, DateTime(2026)),
  };
}

class _ListSocket extends Fake implements SocketManager {
  final _Electrum server;
  final Map<String, dynamic> transactionReply;
  final requests = <String>[];
  final responses = <int, Future<Map<String, dynamic>>>{};
  _ListSocket(this.server, this.transactionReply);
  @override
  SocketConnectionStatus get connectionStatus => SocketConnectionStatus.connected;
  @override
  Future<void> send(String data) async {
    final request = jsonDecode(data);
    final method = request['method'] as String;
    requests.add(method);
    responses[request['id']] = () async {
      if (method == 'blockchain.transaction.get') return transactionReply;
      expect(method, 'blockchain.scripthash.listunspent');
      final receiveHash = ElectrumUtil.addressToReversedScriptHash(AddressType.p2wpkh, server.receive);
      final list = await server.getUnspentList(
        AddressType.p2wpkh,
        request['params'][0] == receiveHash ? server.receive : server.change,
      );
      return {
        'result': [
          for (final u in list) {'height': u.height, 'tx_hash': u.txHash, 'tx_pos': u.txPos, 'value': u.value},
        ],
      };
    }();
  }

  @override
  void setCompleter(int id, Completer completer) => completer.complete(responses.remove(id));
}

class _BroadcastSocket extends Fake implements SocketManager {
  final Map<String, Object> error;
  late Map<String, dynamic> reply;
  _BroadcastSocket(this.error);
  @override
  Future<void> send(String data) async {
    final request = jsonDecode(data);
    expect(request['method'], 'blockchain.transaction.broadcast');
    reply = {'jsonrpc': '2.0', 'id': request['id'], 'error': error};
  }

  @override
  void setCompleter(int id, Completer completer) => completer.complete(reply);
  @override
  SocketConnectionStatus get connectionStatus => SocketConnectionStatus.connected;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late RealmManager manager;
  late _ObservedUtxos utxos;
  late TransactionRepository transactions;
  late AddressRepository addresses;
  late TransactionDraftRepository drafts;
  late ScriptSyncService sync;
  late UtxoSyncService utxoSync;
  late TransactionSyncService txSync;
  late TransactionRecordService records;
  late _Electrum electrum;
  late _Node node;
  late SingleSignatureVault vault;
  late SinglesigWalletItem wallet;
  late Transaction signed;
  late Transaction funding;
  late String psbt;
  late String recipient;
  late UtxoTagProvider tags;
  final vms = <BroadcastingViewModel>[];
  late String inputId;
  void openRepositories() {
    utxos = _ObservedUtxos(manager);
    transactions = TransactionRepository(manager);
    addresses = AddressRepository(manager);
    drafts = TransactionDraftRepository(manager);
    final wallets = WalletRepository(manager, drafts);
    final state = MockNodeStateManager();
    final callbacks = ScriptCallbackService();
    records = TransactionRecordService(electrum, addresses);
    final balances = BalanceSyncService(electrum, state, addresses, wallets);
    utxoSync = UtxoSyncService(electrum, state, utxos, transactions, addresses);
    txSync = TransactionSyncService(electrum, transactions, records, state, utxos, callbacks);
    sync = ScriptSyncService(state, balances, txSync, utxoSync, addresses, callbacks)
      ..unsubscribeAddress = (_, __) async {};
    tags = UtxoTagProvider(utxos);
  }

  ScriptStatus script({bool change = false}) => ScriptStatusMock.createMockScriptStatus(wallet, 0, isChange: change);
  UtxoState? coin(String id) => utxos.getUtxoState(1, id);
  RealmIntegerId? marker(String kind, String txid) => manager.realm.find<RealmIntegerId>('$kind:1:$txid');
  Transaction spendOutput(String hash, int index, int amount, {String? to}) => Transaction.withInputsAndOutputs(
    [TransactionInput.forPayment(hash, index)],
    [TransactionOutput.forPayment(amount, to ?? recipient)],
    AddressType.p2wpkh,
  );
  Transaction spendFunding(int amount) => spendOutput(funding.transactionHash, 0, amount);
  Transaction spendChange(int amount) => spendOutput(signed.transactionHash, 1, amount);
  Transaction changeDeposit() => TransactionMock.createMockTransaction(toAddress: electrum.change, amount: 500000);
  Future<void> record(Transaction tx, {int height = 0}) => transactions.addAllTransactions(1, [
    TransactionMock.createMockTransactionRecord(transactionHash: tx.transactionHash, blockHeight: height),
  ]);
  void ageAttempt(String txid, int seconds) {
    final ended = DateTime.now().subtract(Duration(seconds: seconds)).millisecondsSinceEpoch;
    manager.realm.write(() => manager.realm.add(RealmIntegerId('Broadcast:1:$txid', ended), update: true));
  }

  Future<void> syncBothAddresses() =>
      sync.syncBatchScriptStatusList(walletItem: wallet, scriptStatuses: [script(), script(change: true)]);
  SubscriptionService subscriptions() =>
      SubscriptionService(electrum, MockNodeStateManager(), addresses, SubscriptionRepository(manager), sync);
  Future<BroadcastingViewModel> createViewModel({int? draftId, SelectedUtxoExcludedStatus? excluded}) async {
    final send =
        SendInfoProvider()
          ..setWalletId(1)
          ..setTransaction(Transaction.parse(signed.serialize()))
          ..setTxWaitingForSign(psbt)
          ..setSignedResult(signed.serialize())
          ..setFeeRate(1)
          ..setIsMaxMode(false);
    final wallets = _Wallets(wallet);
    final txs = _Transactions(transactions);
    final result = BroadcastingViewModel(send, wallets, tags, true, node, txs, drafts, utxos, draftId);
    vms.add(result);
    expect(await result.setTxInfo(), excluded);
    return result;
  }

  void openRealm() {
    manager = RealmManager.withRealm(
      Realm(Configuration.local(realmAllSchemas, path: '${temp.path}/wallet.realm', schemaVersion: kRealmVersion)),
    );
  }

  void closeRealm() {
    for (final model in vms) {
      model.dispose();
    }
    vms.clear();
    tags.dispose();
    manager.dispose();
  }

  void reopen() {
    closeRealm();
    openRealm();
    openRepositories();
  }

  Future<void> restartApp() async {
    closeRealm();
    final originalPath = Configuration.defaultRealmPath;
    try {
      Configuration.defaultRealmPath = '${temp.path}/wallet.realm';
      manager = await openAppRealm();
    } finally {
      Configuration.defaultRealmPath = originalPath;
    }
    openRepositories();
  }

  Future<void> refreshAndReopen() async {
    for (var i = 0; i < 3; i++) {
      await syncBothAddresses();
    }
    reopen();
    await syncBothAddresses();
  }

  TransactionBuildResult buildPayment({UtxoState? input, int amount = 400000}) =>
      TransactionBuilder(
        availableUtxos:
            input == null ? utxos.getUtxoStateList(1).where((u) => u.status == UtxoStatus.unspent).toList() : [input],
        recipients: {recipient: amount},
        feeRate: 2,
        changeDerivationPath: '${vault.derivationPath}/1/0',
        walletItemBase: wallet,
        isFeeSubtractedFromAmount: false,
        isUtxoFixed: input != null,
      ).build();
  void expectInput({bool reserved = true}) {
    final input = coin(inputId)!;
    expect(input.status, reserved ? UtxoStatus.outgoing : UtxoStatus.unspent);
    expect(input.spentByTransactionHash, reserved ? signed.transactionHash : isNull);
    expect(manager.realm.find<RealmUtxo>('1:$inputId')!.isDeleted, isFalse);
    final (valid, excluded) = utxos.getValidatedSelectedUtxoList(1, [inputId]);
    expect(valid, hasLength(reserved ? 0 : 1));
    expect(excluded, reserved ? SelectedUtxoExcludedStatus.used : isNull);
    if (!reserved) expect(buildPayment().isSuccess, isTrue);
  }

  void expectConfirmedPayment() {
    expect(coin(inputId), isNull);
    expect(utxos.getUtxoStateList(1).map((u) => (u.status, u.amount)), [(UtxoStatus.unspent, 599000)]);
    expect(transactions.getTransactionRecord(1, signed.transactionHash)!.blockHeight, 200);
  }

  Future<void> syncAndCheckInput({bool reserved = true}) async {
    await utxoSync.fetchScriptUtxo(wallet, script());
    expectInput(reserved: reserved);
  }

  Future<BroadcastingViewModel> broadcastUnknown() async {
    final model = await createViewModel();
    final result = await model.broadcast(inheritedTagIds: []);
    expect(result!.isFailure, isTrue);
    expect(model.isBroadcastResultUnknown, isTrue);
    expect(model.isTransactionAccepted, isFalse);
    expectInput();
    // These sync scenarios start after the 60-second hold; the release boundary has separate tests.
    ageAttempt(signed.transactionHash, 61);
    return model;
  }

  UtxoState addIndependentCoin() {
    final other = TransactionMock.createMockTransaction(toAddress: vault.getAddress(1), amount: 900000);
    manager.realm.write(
      () => manager.realm.add(
        UtxoMock.createUnspentRealmUtxo(
          walletId: 1,
          address: vault.getAddress(1),
          addressIndex: 1,
          transactionHash: other.transactionHash,
          amount: 900000,
        )..derivationPath = '${vault.derivationPath}/0/1',
      ),
    );
    return coin(getUtxoId(other.transactionHash, 0))!;
  }

  void sign(Transaction transaction) {
    psbt = Psbt.fromTransaction(transaction, vault).serialize();
    signed = Psbt.parse(vault.addSignatureToPsbt(psbt)).getSignedTransaction(AddressType.p2wpkh);
  }

  void signFundingPayment(int amount) {
    final transaction = Transaction.withInputsAndOutputs(
      [TransactionInput.forPayment(funding.transactionHash, 0)],
      [
        TransactionOutput.forPayment(amount, recipient),
        TransactionOutput.forPayment(
          599000,
          vault.getAddress(0, isChange: true),
          derivationPath: '${vault.derivationPath}/1/0',
          isChangeOutput: true,
        ),
      ],
      AddressType.p2wpkh,
    );
    transaction.utxoList.add(Utxo(funding.transactionHash, 0, 1000000, '${vault.derivationPath}/0/0'));
    transaction.changeAddressDerivationPath = '${vault.derivationPath}/1/0';
    sign(transaction);
  }

  setUp(() async {
    NetworkType.setNetworkType(NetworkType.testnet);
    LocaleSettings.setLocaleSync(AppLocale.ko);
    FlutterSecureStorage.setMockInitialValues({});
    temp = Directory.systemTemp.createTempSync('broadcast-unknown-');
    openRealm();
    vault = SingleSignatureVault.fromEntropy(Uint8List(16));
    recipient = SingleSignatureVault.fromEntropy(Uint8List.fromList(List.filled(16, 1))).getAddress(0);
    wallet = SinglesigWalletItem(id: 1, name: 'QA', colorIndex: 0, iconIndex: 0, descriptor: vault.descriptor);
    funding = TransactionMock.createMockTransaction(toAddress: vault.getAddress(0), amount: 1000000);
    inputId = getUtxoId(funding.transactionHash, 0);
    signFundingPayment(400000);
    electrum = _Electrum(funding, signed, vault.getAddress(0), vault.getAddress(0, isChange: true));
    node = _Node();
    manager.realm.write(() {
      manager.realm.add(RealmWalletBase(1, 0, 0, vault.descriptor, 'Synthetic QA', 'singleSignature'));
      manager.realm.add(RealmWalletBalance(1, 1, 0, 0, 0));
    });
    openRepositories();
    await addresses.ensureAddressesInit(walletItemBase: wallet);
    await record(funding, height: 100);
    await syncBothAddresses();
    expect(coin(inputId)!.status, UtxoStatus.unspent);
  });

  tearDown(() {
    closeRealm();
    temp.deleteSync(recursive: true);
  });

  Future<({ServerSocket server, IsolateManager bridge, List<Socket> peers})> openWire(
    FutureOr<Map<String, Object>?> Function(String raw) broadcastReply,
  ) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final peers = <Socket>[];
    server.listen((peer) {
      peers.add(peer);
      peer.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()).listen((line) async {
        final request = jsonDecode(line) as Map<String, dynamic>;
        final response = switch (request['method']) {
          'blockchain.headers.subscribe' => {
            'result': {'height': 200, 'hex': '00' * 80},
          },
          'server.ping' => {'result': true},
          'blockchain.transaction.broadcast' => await broadcastReply((request['params'] as List).single as String),
          'blockchain.transaction.get' => {
            'error': {'code': 2, 'message': 'No such mempool or blockchain transaction'},
          },
          _ => {
            'error': {'code': -32601, 'message': 'Unknown method'},
          },
        };
        if (response != null) peer.writeln(jsonEncode({'jsonrpc': '2.0', 'id': request['id'], ...response}));
      }, onError: (Object _) {});
    });
    final path = manager.realm.config.path;
    final bridge = IsolateManager(spawnIsolate: (entry, dto) => Isolate.spawn(_startWireIsolate, (path, entry, dto)));
    addTearDown(() async {
      await bridge.closeIsolate();
      await server.close();
      for (final peer in peers) {
        peer.destroy();
      }
    });
    await bridge.initialize(server.address.address, server.port, false, NetworkType.testnet);
    node.probe = bridge.getLatestBlock;
    node.lookup = bridge.getTransaction;
    node.dispatch = (tx) => bridge.broadcast(tx, walletId: 1);
    return (server: server, bridge: bridge, peers: peers);
  }

  Map<String, Object> reject(String reason) => {
    'error': {'code': 2, 'message': reason},
  };

  for (final previous in ['rolled back', 'unresolved']) {
    for (final rejected in [false, true]) {
      test('F1 failed same-tx retry preserves $previous recovery, RPC rejection=$rejected', () async {
        var calls = 0;
        var retrying = false;
        final wire = await openWire((_) {
          calls++;
          return reject(retrying ? 'bad-txns-inputs-missingorspent' : 'txn-already-in-mempool');
        });
        final id = signed.transactionHash;
        if (previous == 'rolled back') {
          utxos.rollBackNextUnknown = true;
          final first = await createViewModel();
          expect((await first.broadcast(inheritedTagIds: []))!.isFailure, isTrue);
          expect(first.isBroadcastResultUnknown, isTrue);
          expect((calls, utxos.hasInflight(1, id), marker('Unresolved', id)), (2, true, null));
          expect(manager.realm.find<RealmIntegerId>('rollback-probe'), isNull);
          expectInput(reserved: false);
        } else {
          manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:$id', 7)));
        }
        final before = calls;
        retrying = true;
        if (!rejected) {
          node.dispatch = (tx) async {
            for (final peer in wire.peers) {
              peer.destroy();
            }
            await (() async {
              while ((await wire.bridge.getSocketConnectionStatus()).value != SocketConnectionStatus.terminated) {
                await Future<void>.delayed(const Duration(milliseconds: 10));
              }
            })().timeout(const Duration(seconds: 4));
            return wire.bridge.broadcast(tx, walletId: 1);
          };
        }
        final second = await createViewModel();
        expect((await second.broadcast(inheritedTagIds: []))!.isFailure, isTrue);
        expect(calls - before, rejected ? 1 : 0);
        final needsRecovery = previous == 'rolled back';
        await restartApp();
        expect(
          buildPayment().isSuccess,
          !needsRecovery,
          reason: 'Only a previous note should reserve inputs at startup',
        );
        expectInput(reserved: needsRecovery);
        await syncAndCheckInput(reserved: needsRecovery);
        final other = addIndependentCoin();
        final independent = buildPayment(input: other).transaction!;
        expect(independent.inputs.single.transactionHash, other.transactionHash);
        sign(independent);
        final independentSend = await createViewModel();
        expect(independentSend.warnings.keys, ['Unresolved:1:$id']);
        expect(independentSend.canSend, isFalse);
        expect(second.isBroadcastResultUnknown, isTrue);
      });
    }
  }

  for (final delayedFee in [false, true]) {
    test(
      'R9 a rejected retry cannot revive a consumed warning at restart, delayed fee=$delayedFee',
      () async {
        final original = signed.serialize();
        final txid = signed.transactionHash;
        var originalCalls = 0;
        var acceptedCalls = 0;
        final wire = await openWire((raw) async {
          if (raw == original) {
            originalCalls++;
            if (delayedFee && originalCalls == 1) await Future<void>.delayed(const Duration(seconds: 4));
            return reject(delayedFee || originalCalls > 2 ? 'mempool min fee not met' : 'txn-already-in-mempool');
          }
          expect(raw, signed.serialize());
          acceptedCalls++;
          return {'result': signed.transactionHash};
        });

        final first = await createViewModel();
        expect((await first.broadcast(inheritedTagIds: []))!.isFailure, isTrue);
        expect((first.isBroadcastResultUnknown, originalCalls, utxos.hasInflight(1, txid)), (true, 2, false));
        final generation = marker('Unresolved', txid)!.value;
        expectInput();
        // Wait for the network isolate to close its clock before the first listunspent refresh.
        await (() async {
          while ((marker('Broadcast', txid)?.value ?? -1) < 0) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
            manager.realm.refresh();
          }
        })().timeout(const Duration(seconds: 10));
        if (delayedFee) {
          final ended = DateTime.fromMillisecondsSinceEpoch(marker('Broadcast', txid)!.value);
          await Future<void>.delayed(ended.add(const Duration(seconds: 61)).difference(DateTime.now()));
        } else {
          ageAttempt(txid, 61);
        }
        await syncAndCheckInput(reserved: false);
        expect(marker('Broadcast', txid), isNull);

        final retry = await createViewModel();
        final rejected = (await retry.broadcast(inheritedTagIds: []))!;
        expect(rejected.error.message, t.broadcasting_screen.dialog.result_unknown);
        expect(
          (retry.isBroadcastResultUnknown, originalCalls, marker('Unresolved', txid)!.value),
          (true, 3, generation),
        );
        final noteAfterRejection = utxos.hasInflight(1, txid);
        expectInput(reserved: false);

        if (delayedFee) {
          signFundingPayment(398000); // U spends T's released input, returning 599,000 sat of change.
        } else {
          sign(buildPayment(input: addIndependentCoin()).transaction!);
        }
        final payment = await createViewModel();
        final consent = payment.warnings;
        expect(consent, {'Unresolved:1:$txid': generation});
        payment.setWarningConsent(true, consent);
        expect((await payment.broadcast(inheritedTagIds: []))!.value, signed.transactionHash);
        expect((acceptedCalls, marker('Unresolved', txid)), (1, null));
        if (delayedFee) {
          electrum
            ..sent = signed
            ..accepted = true
            ..sentHeight = 200;
          await syncBothAddresses();
          expectConfirmedPayment();
        } else {
          expectInput(reserved: false);
        }

        await wire.bridge.closeIsolate();
        await restartApp();
        final warningAtBoot = marker('Unresolved', txid)?.value;
        final offlineInput = coin(inputId)?.status;
        final availableOffline = buildPayment().isSuccess;
        wallet.subscribedScriptMap.clear();
        expect((await subscriptions().subscribeWallet(wallet)).isSuccess, isTrue);
        expect(
          (noteAfterRejection, warningAtBoot, marker('Unresolved', txid)?.value, offlineInput, availableOffline),
          (false, null, null, delayedFee ? null : UtxoStatus.unspent, true),
          reason: 'A fee rejection must not recreate a reservation or a warning consumed by U',
        );
        if (delayedFee) {
          expectConfirmedPayment();
          final change = coin(getUtxoId(signed.transactionHash, 1))!;
          sign(buildPayment(input: change, amount: 200000).transaction!);
          expect((await createViewModel()).canSend, isTrue);
        } else {
          expectInput(reserved: false);
        }
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );
  }

  test('F3 reconnect refused before posting a new transaction leaves the input immediately spendable', () async {
    var broadcasts = 0;
    final wire = await openWire((_) {
      broadcasts++;
      return reject('Unexpected broadcast');
    });
    final host = wire.server.address.address;
    final port = wire.server.port;
    var refused = false;
    node.attemptReconnect = () async => false;
    node.dispatch = (tx) async {
      await wire.server.close();
      await wire.bridge.closeIsolate();
      try {
        await wire.bridge.initialize(host, port, false, NetworkType.testnet);
      } catch (_) {
        refused = true;
      }
      return wire.bridge.broadcast(tx, walletId: 1);
    };
    final vm = await createViewModel();
    final result = await vm.broadcast(inheritedTagIds: []);
    expect((refused, broadcasts, node.submitted.length), (true, 0, 1));
    expect(result!.isFailure, isTrue);
    expect(vm.isBroadcastResultUnknown, isFalse, reason: 'The bridge never posted the signed command');
    expect(result.error.code, ErrorCodes.broadcastNotSent.code);
    expect(result.error.message, t.broadcasting_screen.dialog.not_sent_no_connection);
    final id = signed.transactionHash;
    expect((utxos.hasInflight(1, id), marker('Unresolved', id), marker('Broadcast', id)), (false, null, null));
    expect(manager.realm.find<RealmIntegerId>('Reservation:1'), isNull);
    expectInput(reserved: false);
    await syncAndCheckInput(reserved: false);
  });

  test('F3 losing the reply port after the server receives the transaction protects its inputs', () async {
    final received = Completer<void>();
    final wire = await openWire((_) {
      received.complete();
      return null;
    });
    node.attemptReconnect = () async => false;
    final vm = await createViewModel();
    final result = vm.broadcast(inheritedTagIds: []);
    await received.future.timeout(const Duration(seconds: 5));
    await wire.bridge.closeIsolate();
    expect((await result)!.isFailure, isTrue);
    expect(vm.isBroadcastResultUnknown, isTrue);
    expect(utxos.hasUnresolvedSend(1), isTrue);
    expectInput();
  });

  test('C6 not accepted refresh restores signed draft re-entry and identical resend', () async {
    final saved = await drafts.saveSignedDraft(
      walletId: 1,
      recipients: [RecipientDraft(address: recipient, amount: 400000)],
      feeRate: 1,
      isMaxMode: false,
      txWaitingForSign: psbt,
      signedPsbtBase64Encoded: signed.serialize(),
    );
    expect(saved.isSuccess, isTrue);
    await broadcastUnknown();
    final resumed = await createViewModel(draftId: saved.value.id);
    expect(resumed.isInitDone, isTrue);
    expect(transactions.getTransactionRecord(1, signed.transactionHash), isNull);
    await syncBothAddresses();
    expectInput(reserved: false);
    final restored = await createViewModel(draftId: saved.value.id);
    expect(restored.isInitDone, isTrue);
    expect(manager.realm.find<RealmTransactionDraft>(saved.value.id), isNotNull);
    node.unknown = false;
    expect((await restored.broadcast(inheritedTagIds: []))!.isSuccess, isTrue);
    expect(manager.realm.find<RealmTransactionDraft>(saved.value.id), isNull);
    expect(node.submitted.toSet(), {signed.serialize()});
  });

  for (final entry in ['accepted', 'reconnect', 'restart', 'pull-to-refresh', 'omitted', 'develop tombstone']) {
    test('C1 C4 refresh and acceptance retain one send through confirmation via $entry', () async {
      if (entry == 'develop tombstone') {
        electrum.accepted = true;
        electrum.sentHeight = 200;
        await record(signed, height: 200);
        manager.realm.write(() {
          final old = manager.realm.find<RealmUtxo>('1:$inputId')!;
          old.status = 'outgoing';
          old.spentByTransactionHash = signed.transactionHash;
          old.isDeleted = true;
        });
        for (final restart in [false, true]) {
          if (restart) reopen();
          final sub = subscriptions();
          expect((await sub.subscribeWallet(wallet)).isSuccess, isTrue);
          final before = electrum.rpcCounts;
          for (var i = 0; i < 3; i++) {
            expect((await sub.subscribeWallet(wallet)).isSuccess, isTrue);
          }
          expect(electrum.callsSince(before), (0, 0, 0));
          expect(coin(inputId), isNull);
          expect(utxos.getReservedUtxos(1), isEmpty);
        }
        return;
      }
      var sub = subscriptions();
      expect((await sub.subscribeWallet(wallet)).isSuccess, isTrue);
      await broadcastUnknown();
      if (entry != 'accepted') {
        if (entry == 'omitted') {
          addresses.updateAddressBalance(walletId: 1, index: 0, isChange: false, balance: Balance(0, 0));
        }
        final counts = electrum.rpcCounts;
        if (entry != 'pull-to-refresh') await sub.unsubscribeWallet(wallet);
        if (entry == 'restart') {
          reopen();
          sub = subscriptions();
        }
        if (entry == 'pull-to-refresh') {
          final connectivity = _Connectivity();
          final refresh = _RefreshNode(connectivity, sub);
          connectivity.online = true;
          expect(await refresh.refreshWallet(wallet), isTrue);
          refresh.dispose();
        } else {
          expect((await sub.subscribeWallet(wallet)).isSuccess, isTrue);
        }
        expectInput(reserved: false);
        expect(electrum.callsSince(counts), (1, 1, 1));
        final queries = electrum.unspentCalls;
        expect((await sub.subscribeWallet(wallet)).isSuccess, isTrue);
        expect(electrum.unspentCalls, queries, reason: 'resolved input does not add queries to later refresh');
      }
      electrum.accepted = true;
      await sub.unsubscribeWallet(wallet);
      expect((await sub.subscribeWallet(wallet)).isSuccess, isTrue);
      expect(transactions.getTransactionRecord(1, signed.transactionHash)!.blockHeight, 0);
      expect(
        transactions.getTransactionRecordList(1).where((t) => t.transactionHash == signed.transactionHash),
        hasLength(1),
      );
      expectInput();
      expect(coin(getUtxoId(signed.transactionHash, 1))!.status, UtxoStatus.incoming);
      expect(utxos.getUtxoStateList(1), hasLength(2));
      electrum.sentHeight = 200;
      await sub.unsubscribeWallet(wallet);
      expect((await sub.subscribeWallet(wallet)).isSuccess, isTrue);
      expectConfirmedPayment();
    });
  }

  for (final entry in ['live', 'success', 'unknown']) {
    test('C2 C5 failed list and other-address work preserve the input: $entry', () async {
      final sub = subscriptions();
      expect((await sub.subscribeWallet(wallet)).isSuccess, isTrue);
      node.unknown = entry != 'success';
      final model = await createViewModel();
      expect((await model.broadcast(inheritedTagIds: []))!.isSuccess, entry == 'success');
      if (entry != 'success') ageAttempt(signed.transactionHash, 61);
      electrum.unrelatedDeposit = changeDeposit();
      await sync.syncBatchScriptStatusList(walletItem: wallet, scriptStatuses: [script(change: true)]);
      expectInput();
      electrum.failUnspent = true;
      if (entry == 'live') {
        await sync.syncScriptStatus(
          SubscribeScriptStreamDto(walletItem: wallet, scriptStatus: script(), updateUsedIndex: false),
        );
        expect(sync.hasSyncFailure(1, vault.getAddress(0)), isTrue);
      } else {
        await sub.unsubscribeWallet(wallet);
        expect((await sub.subscribeWallet(wallet)).isFailure, isTrue);
      }
      expectInput();
      await sub.unsubscribeWallet(wallet);
      if (entry != 'live') reopen();
      electrum.failUnspent = false;
      expect((await subscriptions().subscribeWallet(wallet)).isSuccess, isTrue);
      expectInput(reserved: false);
      expect(sync.hasSyncFailure(1, vault.getAddress(0)), isFalse);
    });
  }

  for (final otherAddress in [false, true]) {
    test('R1/R2 cleanup holds a new reservation during another address=$otherAddress read', () async {
      final started = Completer<void>();
      final release = Completer<void>();
      if (otherAddress) {
        electrum.unrelatedDeposit = changeDeposit();
        utxos.observedAddress = vault.getAddress(0);
        utxos.receivedSaved = started;
        electrum.holdChangeUnspent = release;
      } else {
        final unrelated = TransactionMock.createMockTransaction(
          toAddress: recipient,
          amount: 12345,
          inputTransactionHash: 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
        );
        await record(unrelated);
        electrum.extraPending = unrelated;
        electrum.extraReadStarted = started;
        electrum.allowExtraRead = release;
      }
      final sub = subscriptions();
      final syncing = sub.subscribeWallet(wallet);
      await started.future;
      expectInput(reserved: false);
      await broadcastUnknown();
      release.complete();
      expect((await syncing).isSuccess, isTrue);
      expectInput();
      await sub.unsubscribeWallet(wallet);
      reopen();
      expect((await subscriptions().subscribeWallet(wallet)).isSuccess, isTrue);
      expectInput(reserved: false);
    });
  }

  for (final confirmed in [false, true]) {
    test('R1 history/list race recovers: confirmed=$confirmed', () async {
      final sub = subscriptions();
      expect((await sub.subscribeWallet(wallet)).isSuccess, isTrue);
      await broadcastUnknown();
      // History still omits the send, but listunspent already omits its input.
      electrum.acceptBeforeUnspent = true;
      expect((await sub.subscribeWallet(wallet)).isSuccess, isTrue);
      expect(transactions.getTransactionRecord(1, signed.transactionHash), isNull);
      expectInput();
      electrum.accepted = confirmed;
      electrum.sentHeight = confirmed ? 200 : 0;
      await sub.unsubscribeWallet(wallet);
      reopen();
      expect((await subscriptions().subscribeWallet(wallet)).isSuccess, isTrue);
      if (confirmed) {
        expectConfirmedPayment();
      } else {
        expectInput(reserved: false);
      }
    });
  }

  for (final order in ['before reservation', 'after reservation', 'same transaction reserved again']) {
    test('AI listunspent started $order cannot release a newer reservation', () async {
      if (order != 'before reservation') await broadcastUnknown();
      final hold = Completer<void>();
      electrum.holdNextReceiveUnspent = hold;
      electrum.receiveUnspentStarted = Completer<void>();
      final updating = utxoSync.fetchScriptUtxo(wallet, script());
      await electrum.receiveUnspentStarted!.future;
      if (order == 'same transaction reserved again') await syncAndCheckInput(reserved: false);
      if (order != 'after reservation') {
        await broadcastUnknown();
        electrum.accepted = true;
      }
      hold.complete();
      await updating;
      if (order == 'after reservation') {
        expectInput(reserved: false);
        expect(utxoSync.getReservedAddresses(1), isEmpty);
      } else {
        expectInput();
        expect(buildPayment().isFailure, isTrue);
        expect(utxoSync.getReservedAddresses(1), {vault.getAddress(0)});
      }
    });
  }

  for (final success in [false, true]) {
    test('same screen retry success=$success renews the reservation against an earlier list query', () async {
      final model = await broadcastUnknown();
      final sub = subscriptions();
      electrum.receiveUnspentStarted = Completer<void>();
      final hold = electrum.holdNextReceiveUnspent = Completer<void>();
      final updating = sub.subscribeWallet(wallet);
      await electrum.receiveUnspentStarted!.future;
      node.unknown = !success;
      await model.broadcast(inheritedTagIds: []);
      electrum.accepted = true;
      hold.complete();
      await updating;
      expectInput();
      expect(buildPayment().isFailure, isTrue);
      expect(model.isTransactionAccepted, success);
      // Each unknown result includes the existing automatic retry; success needs one request.
      expect(node.submitted, List.filled(success ? 3 : 4, signed.serialize()));
    });
  }

  test('wallet queue prevents two refreshes from releasing and renewing a reservation inside one query', () async {
    await broadcastUnknown();
    final sub = subscriptions();
    electrum.receiveUnspentStarted = Completer<void>();
    final hold = electrum.holdNextReceiveUnspent = Completer<void>();
    final first = sub.subscribeWallet(wallet);
    await electrum.receiveUnspentStarted!.future;
    await Future<void>.delayed(Duration.zero);
    final calls = electrum.unspentCalls;
    var secondCompleted = false;
    final second = sub.subscribeWallet(wallet).then((result) {
      secondCompleted = true;
      return result;
    });
    await Future<void>.delayed(Duration.zero);
    expect(secondCompleted, isFalse);
    expect(electrum.unspentCalls, calls);
    expectInput();
    hold.complete();
    expect((await first).isSuccess, isTrue);
    expect((await second).isSuccess, isTrue);
    expectInput(reserved: false);
    expect(electrum.unspentCalls, calls);
  });

  for (final (confirmed, recorded) in [(false, false), (true, false), (false, true)]) {
    for (final startsAfterReservation in [false, true]) {
      test('history confirmed=$confirmed recorded=$recorded after=$startsAfterReservation', () async {
        var reserved = spendFunding(390000);
        if (confirmed) {
          electrum.unrelatedDeposit = changeDeposit();
          await syncBothAddresses();
          reserved = Transaction.withInputsAndOutputs(
            [...reserved.inputs, TransactionInput.forPayment(electrum.unrelatedDeposit!.transactionHash, 0)],
            reserved.outputs,
            AddressType.p2wpkh,
          );
        }
        ageAttempt(reserved.transactionHash, confirmed ? 61 : 0);
        if (recorded) {
          await record(reserved);
          electrum.child = reserved;
        }
        if (startsAfterReservation) await utxos.markUnspentInputsAsOutgoing(1, reserved, unresolved: true);
        electrum.accepted = true;
        electrum.sentHeight = confirmed ? 200 : 0;
        electrum.sentReadStarted = Completer<void>();
        final hold = electrum.holdNextSentRead = Completer<void>();
        final updating = txSync.fetchScriptTransaction(wallet, script());
        await electrum.sentReadStarted!.future;
        if (!startsAfterReservation) await utxos.markUnspentInputsAsOutgoing(1, reserved, unresolved: true);
        hold.complete();
        await updating;
        if (recorded) {
          expect(transactions.getRbfHistoryList(1, signed.transactionHash), isNotEmpty);
          final original = manager.realm.find<RealmTransaction>(getRealmTransactionId(1, reserved.transactionHash))!;
          expect(original.replaceByTransactionHash, signed.transactionHash);
          expect(utxos.hasLocalAttempt(1, reserved.transactionHash), isTrue);
        }
        if (confirmed) {
          expect(coin(inputId), isNull);
          electrum.accepted = false;
          await utxoSync.fetchScriptUtxo(wallet, script(change: true));
          expect(coin(getUtxoId(electrum.unrelatedDeposit!.transactionHash, 0))!.status, UtxoStatus.unspent);
          expect(manager.realm.query<RealmIntegerId>(r'key ENDSWITH $0', [':${reserved.transactionHash}']), isEmpty);
        } else {
          final input = coin(inputId)!;
          expect(input.status, UtxoStatus.outgoing);
          expect(
            input.spentByTransactionHash,
            startsAfterReservation || recorded ? signed.transactionHash : reserved.transactionHash,
          );
          // An unchanged confirmed history or an abandoned mempool transaction must still recover.
          electrum.accepted = false;
          await utxoSync.fetchScriptUtxo(wallet, script());
          expect(coin(inputId)!.status, UtxoStatus.outgoing);
          reopen();
          expect(utxos.getLocalSpenders(1, coin(inputId)!), contains(reserved.transactionHash));
          ageAttempt(reserved.transactionHash, 61);
          await syncAndCheckInput(reserved: false);
        }
      });
    }
  }

  for (final (replacement, recorded) in [(false, true), (true, true), (true, false)]) {
    test('RBF direction: replacement=$replacement recorded=$recorded', () async {
      final other = spendFunding(replacement ? 390000 : 380000);
      if (replacement) {
        await utxos.markUnspentInputsAsOutgoing(1, other);
        if (recorded) await record(other);
      }
      final initialHistoryCalls = electrum.historyCalls;
      electrum.accepted = true;
      electrum.sentReadStarted = Completer<void>();
      final hold = electrum.holdNextSentRead = Completer<void>();
      final updating = txSync.fetchScriptTransaction(wallet, script());
      await electrum.sentReadStarted!.future;
      await utxos.markUnspentInputsAsOutgoing(1, replacement ? signed : other);
      if (!replacement) await record(other);
      electrum.accepted = replacement;
      hold.complete();
      await updating;
      expect(coin(inputId)!.spentByTransactionHash, replacement ? signed.transactionHash : other.transactionHash);
      expect(transactions.getRbfHistoryList(1, signed.transactionHash).isNotEmpty, replacement && recorded);
      expect(utxos.hasLocalAttempt(1, other.transactionHash), replacement);
      expect(electrum.historyCalls - initialHistoryCalls, 2);
      if (replacement) {
        electrum.accepted = false;
        ageAttempt(signed.transactionHash, 0);
        await syncAndCheckInput();
      }
    });
  }

  for (final startsAfterReservation in [false, true]) {
    test('createOutgoingUtxos read after reservation=$startsAfterReservation', () async {
      final available = coin(inputId)!;
      // Restoring a wallet can start with no locally known input.
      manager.realm.write(() => manager.realm.delete(manager.realm.find<RealmUtxo>('1:$inputId')!));
      final reserved = spendFunding(390000);
      Future<void> reserve() async {
        expect((await utxos.addAllUtxos(1, [available])).isSuccess, isTrue);
        await utxos.markUnspentInputsAsOutgoing(1, reserved);
      }

      if (startsAfterReservation) await reserve();
      await record(signed);
      electrum.accepted = true;
      electrum.sentReadStarted = Completer<void>();
      final hold = electrum.holdNextSentRead = Completer<void>();
      final updating = utxoSync.createOutgoingUtxos(wallet);
      await electrum.sentReadStarted!.future;
      if (!startsAfterReservation) await reserve();
      hold.complete();
      await updating;
      final input = coin(inputId)!;
      expect(input.status, UtxoStatus.outgoing);
      expect(input.spentByTransactionHash, reserved.transactionHash);
      expect(manager.realm.all<RealmUtxo>().where((u) => u.id == '1:$inputId'), hasLength(1));
      expect(buildPayment().isFailure, isTrue);
    });
  }

  test('unknown survives resync, clears on history, and a late callback cannot revive a deleted wallet', () async {
    await broadcastUnknown();
    expect(buildPayment().isFailure, isTrue);
    reopen();
    expectInput();
    expect(buildPayment().isFailure, isTrue);
    const otherHash = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    manager.realm.write(
      () => manager.realm.add(
        UtxoMock.createUnspentRealmUtxo(walletId: 1, address: vault.getAddress(0), transactionHash: otherHash),
      ),
    );
    final built = buildPayment();
    expect(built.isSuccess, isTrue);
    expect(built.transaction!.inputs.single.transactionHash, otherHash);
    expect(built.transaction!.transactionHash, isNot(signed.transactionHash));
    expect(utxos.hasUnresolvedSend(1), isTrue);
    expect(utxos.hasUnresolvedSend(1, exceptTxid: signed.transactionHash), isFalse);
    await syncBothAddresses();
    expectInput(reserved: false);
    await WalletRepository(manager, drafts).resetWalletForResync(1);
    reopen();
    expect(utxos.hasUnresolvedSend(1), isTrue);
    await record(signed);
    expect(utxos.hasUnresolvedSend(1), isFalse);
    await WalletRepository(manager, drafts).deleteWallet(1);
    await utxos.recordBroadcastAttempt(1, signed, ended: true);
    await utxos.markUnspentInputsAsOutgoing(1, signed, unresolved: true);
    expect(utxos.hasUnresolvedSend(1), isFalse);
    expect(utxos.getReservationNumber(1), 0);
    expect(utxos.getReservedUtxos(1), isEmpty);
  });

  for (final (seconds, listed, reconnect) in [
    (-1, true, false),
    (59, true, false),
    (61, true, false),
    (61, false, false),
    (61, true, true),
  ]) {
    test('release checks request-send age, listed coin and epoch: $seconds/$listed/$reconnect', () async {
      await subscriptions().subscribeWallet(wallet);
      await broadcastUnknown();
      if (seconds == -1) {
        await utxos.recordBroadcastAttempt(1, signed, ended: false);
        reopen();
        final started = DateTime.now().millisecondsSinceEpoch;
        await syncAndCheckInput();
        final ended = marker('Broadcast', signed.transactionHash)!.value;
        expect(ended, inInclusiveRange(started, DateTime.now().millisecondsSinceEpoch));
        reopen();
        expect(marker('Broadcast', signed.transactionHash)!.value, ended);
      }
      ageAttempt(signed.transactionHash, seconds == -1 ? 61 : seconds);
      electrum.hideFunding = !listed;
      electrum.receiveUnspentStarted = Completer<void>();
      final hold = electrum.holdNextReceiveUnspent = Completer<void>();
      final fetching = utxoSync.fetchScriptUtxo(wallet, script());
      await electrum.receiveUnspentStarted!.future;
      if (reconnect) electrum.observationEpoch++;
      if (seconds == 59) await Future<void>.delayed(const Duration(milliseconds: 1100));
      hold.complete();
      await fetching;
      expectInput(reserved: !listed || seconds == 59 || reconnect);
      if (!listed) {
        await syncAndCheckInput();
        expect(utxoSync.getReservedAddresses(1), {vault.getAddress(0)});
        reopen();
        electrum.hideFunding = false;
        await subscriptions().subscribeWallet(wallet);
        expectInput(reserved: false);
        expect(utxoSync.getReservedAddresses(1), isEmpty);
      } else {
        await syncAndCheckInput(reserved: false);
      }
    });
  }

  for (final outcome in ['success', 'rejection', 'retry rejection', 'retry Attempt rejection']) {
    test('phase A broadcast preserves only referenced attempts: $outcome', () async {
      if (outcome != 'rejection') await broadcastUnknown();
      if (outcome == 'retry Attempt rejection') await utxos.markUtxoAsOutgoing(1, spendFunding(390000));
      final network = _HeldNetwork()..rejected = outcome != 'success';
      final ports = [ReceivePort(), ReceivePort()];
      final replies = ports.map((port) => port.first).toList();
      final ctrl = IsolateController(subscriptions(), network, _IsolateState(), electrum, records, _Resync(), manager);
      Future<void> send(int i) =>
          ctrl.executeNetworkCommand(IsolateControllerCommand.broadcast, ports[i].sendPort, [signed, 1]);
      final first = send(0);
      await network.started[0].future;
      final second = send(1);
      await network.started[1].future;
      try {
        await utxoSync.fetchScriptUtxo(wallet, script());
        expect(utxos.getReservedUtxos(1), hasLength(outcome == 'rejection' ? 0 : 1));
        expect(marker('Broadcast', signed.transactionHash)!.value, -1);
        network.finish[0].complete();
        await first;
        expect(electrum.broadcastsInFlight, 1);
        expect(marker('Broadcast', signed.transactionHash)!.value, -1, reason: 'retry still in flight at crash');
      } finally {
        if (!network.finish[0].isCompleted) network.finish[0].complete();
        network.finish[1].complete();
        await Future.wait([first, second]);
        expect(((await Future.wait(replies)).last as Result<String>).isSuccess, !network.rejected);
        for (final port in ports) {
          port.close();
        }
      }
      final ended = marker('Broadcast', signed.transactionHash)?.value;
      await refreshAndReopen();
      if (outcome == 'rejection') {
        expectInput(reserved: false);
        expect(marker('Broadcast', signed.transactionHash), isNull);
      } else {
        expect(ended, greaterThan(0));
        expect(marker('Broadcast', signed.transactionHash)!.value, ended);
        expect(utxos.getLocalSpenders(1, coin(inputId)!), contains(signed.transactionHash));
        ageAttempt(signed.transactionHash, 61);
        await syncAndCheckInput(reserved: false);
      }
    });
  }

  for (final mode in [
    'raw absent',
    'raw retained',
    'incoming RBF',
    'incoming descendant',
    'unseen child',
    'reply success',
    'reply unknown',
  ]) {
    test('RBF parent deletion preserves unresolved children: $mode', () async {
      final incoming = mode.startsWith('incoming');
      final descendant = mode == 'incoming descendant';
      final lateReply = mode.startsWith('reply');
      if (incoming) {
        signed = Transaction.withInputsAndOutputs(
          [TransactionInput.forPayment('c' * 64, 0)],
          signed.outputs,
          AddressType.p2wpkh,
        );
        electrum.sent = signed;
        electrum.incomingParent = true;
      } else {
        ageAttempt(signed.transactionHash, 0);
        await utxos.markUnspentInputsAsOutgoing(1, signed);
      }
      electrum.accepted = true;
      await syncBothAddresses();
      final oldOutput = getUtxoId(signed.transactionHash, 1);
      if (descendant) {
        final child = spendOutput(signed.transactionHash, 1, 598000, to: electrum.change);
        ageAttempt(child.transactionHash, 0);
        await utxos.markUnspentInputsAsOutgoing(1, child);
        electrum.child = child;
        electrum.normalCpfp = electrum.listChild = true;
        await syncBothAddresses();
        expect(transactions.getCpfpHistory(1, child.transactionHash), isNotNull);
        expect(coin(getUtxoId(child.transactionHash, 0))!.status, UtxoStatus.incoming);
      }
      electrum.replacement = incoming ? spendOutput('c' * 64, 0, 390000, to: electrum.receive) : spendFunding(390000);
      if (!incoming) {
        ageAttempt(electrum.replacement!.transactionHash, 0);
        await utxos.markUnspentInputsAsOutgoing(1, electrum.replacement!);
      }
      final children = [
        for (final amount in lateReply ? [598000] : [598000, 597000])
          descendant ? spendOutput(electrum.child!.transactionHash, 0, amount) : spendChange(amount),
      ];
      Future<void> Function()? finishBroadcast;
      if (lateReply) {
        final network = _HeldNetwork();
        final call = mode == 'reply unknown' ? 0 : 1;
        if (call == 1) network.started[0].complete();
        final port = ReceivePort();
        addTearDown(port.close);
        final reply = port.first;
        final ctrl = IsolateController(
          subscriptions(),
          network,
          _IsolateState(),
          electrum,
          records,
          _Resync(),
          manager,
        );
        final sending = ctrl.executeNetworkCommand(IsolateControllerCommand.broadcast, port.sendPort, [
          children.first,
          1,
        ]);
        await network.started[call].future;
        expect(marker('Broadcast', children.first.transactionHash)!.value, -1);
        finishBroadcast = () async {
          network.finish[call].complete();
          await sending;
          expect(((await reply) as Result<String>).isSuccess, call == 1);
          await utxos.markUnspentInputsAsOutgoing(1, children.first, unresolved: call == 0);
        };
      } else {
        for (final child in children) {
          ageAttempt(child.transactionHash, 0);
          await utxos.markUnspentInputsAsOutgoing(1, child, unresolved: true);
        }
      }
      electrum.child ??= children.first;
      electrum.childLive = mode != 'unseen child' && !lateReply;
      utxos.childHash = children.first.transactionHash;
      utxos.childMarked = Completer<void>();
      electrum.replacementStarted = Completer<void>();
      electrum.releaseReplacement = Completer<void>();
      final updating = syncBothAddresses();
      await electrum.replacementStarted!.future;
      if (mode != 'unseen child' && !descendant && !lateReply) await utxos.childMarked!.future;
      electrum.childLive = false;
      electrum.normalCpfp = electrum.listChild = false;
      electrum.accepted = mode == 'raw retained' || mode == 'unseen child';
      electrum.releaseReplacement!.complete();
      await updating;
      expect(coin(oldOutput), isNull);
      await finishBroadcast?.call();
      if (descendant) expect(coin(getUtxoId(electrum.child!.transactionHash, 0)), isNull);
      electrum.replacementHeight = 200;
      await refreshAndReopen();
      await utxos.recordBroadcastAttempt(1, signed, ended: true);
      await utxos.recordBroadcastAttempt(1, children.first, ended: true);
      expect(coin(oldOutput), isNull);
      expect(utxoSync.getReservedAddresses(1), isEmpty);
      expect(transactions.getTransactionRecord(1, electrum.child!.transactionHash), isNull);
      expect(transactions.getTransactionRecord(1, electrum.replacement!.transactionHash)!.blockHeight, 200);
      expect(manager.realm.query<RealmIntegerId>(r'key BEGINSWITH $0', ['Broadcast:1:']), isEmpty);
      expect(manager.realm.query<RealmIntegerId>(r'key BEGINSWITH $0', ['Attempt:1:']), isEmpty);
      for (final child in mode == 'unseen child' || descendant ? children : [children.last]) {
        expect(marker('Unresolved', child.transactionHash) != null, mode != 'reply success');
      }
    });
  }

  for (final (recorded, unknown) in [(false, false), (true, false), (false, true)]) {
    test('partial input conflict keeps only coins with recent local spenders: $recorded/$unknown', () async {
      electrum.unrelatedDeposit = changeDeposit();
      await syncBothAddresses();
      final otherId = getUtxoId(electrum.unrelatedDeposit!.transactionHash, 0);
      final joint = Transaction.withInputsAndOutputs(
        [
          TransactionInput.forPayment(funding.transactionHash, 0),
          TransactionInput.forPayment(electrum.unrelatedDeposit!.transactionHash, 0),
        ],
        [TransactionOutput.forPayment(1400000, recipient)],
        AddressType.p2wpkh,
      );
      final recent = spendFunding(380000);
      await utxos.markUnspentInputsAsOutgoing(1, joint, unresolved: unknown);
      if (recorded) await record(joint);
      await utxos.markUnspentInputsAsOutgoing(1, recent, unresolved: unknown);
      await utxos.markUtxoAsOutgoing(1, spendFunding(390000));
      ageAttempt(joint.transactionHash, 61);
      ageAttempt(recent.transactionHash, 0);
      for (var i = 0; i < 3; i++) {
        await utxoSync.fetchScriptUtxo(wallet, script());
        await utxoSync.fetchScriptUtxo(wallet, script(change: true));
        expect(coin(inputId)!.status, UtxoStatus.outgoing);
        expect(coin(otherId)!.status, UtxoStatus.unspent);
      }
      reopen();
      expect(utxos.getLocalSpenders(1, coin(inputId)!), contains(recent.transactionHash));
      ageAttempt(recent.transactionHash, 61);
      await syncAndCheckInput(reserved: false);
      expect(manager.realm.query<RealmIntegerId>(r'key BEGINSWITH $0', ['Attempt:1:']), isEmpty);
    });
  }

  for (final (server, code, message) in [
    ('bitcoind', -5, 'No such mempool or blockchain transaction.'),
    ('electrs txindex on', null, ''),
    ('electrs txindex off', null, ''),
    ('esplora', -32603, 'missing transaction'),
    ('Fulcrum/ElectrumX', 2, 'daemon error: No such mempool or blockchain transaction.'),
    ('remote', 2, 'No such mempool transaction. Use -txindex or provide a block hash.'),
  ]) {
    test('listed aged release matches develop without transaction.get: $server', () async {
      if (server == 'remote') {
        electrum.accepted = true;
        await syncBothAddresses();
        electrum.accepted = false;
      } else {
        await utxos.markUnspentInputsAsOutgoing(1, signed, unresolved: true);
        ageAttempt(signed.transactionHash, 3600);
      }
      final socket = _ListSocket(
        electrum,
        code == null
            ? {'result': signed.serialize()}
            : {
              'error': {'code': code, 'message': message},
            },
      );
      for (var i = 0; i < 4; i++) {
        if (i == 3) reopen();
        await UtxoSyncService(
          ElectrumService(socketManager: socket),
          MockNodeStateManager(),
          utxos,
          transactions,
          addresses,
        ).fetchScriptUtxo(wallet, script());
        expectInput(reserved: false);
        expect((await subscriptions().subscribeWallet(wallet)).isSuccess, isTrue);
      }
      expect(socket.requests, isNot(contains('blockchain.transaction.get')));
      expect(marker('Broadcast', signed.transactionHash), isNull);
      expect(utxos.hasUnresolvedSend(1), server != 'remote');
    });
  }

  test('incoming RBF removes the pending lock of a deleted CPFP output', () async {
    signed = Transaction.withInputsAndOutputs(
      [TransactionInput.forPayment('c' * 64, 0)],
      signed.outputs,
      AddressType.p2wpkh,
    );
    electrum.sent = signed;
    electrum.incomingParent = true;
    electrum.accepted = true;
    await syncBothAddresses();
    final child = spendOutput(signed.transactionHash, 1, 598000, to: electrum.change);
    ageAttempt(child.transactionHash, 0);
    await utxos.markUnspentInputsAsOutgoing(1, child);
    electrum.child = child;
    electrum.normalCpfp = electrum.listChild = true;
    await syncBothAddresses();
    expect(transactions.getCpfpHistory(1, child.transactionHash), isNotNull);
    final childOutput = getUtxoId(child.transactionHash, 0);
    final descendant = spendOutput(child.transactionHash, 0, 597000);
    ageAttempt(descendant.transactionHash, 0);
    await utxos.markUnspentInputsAsOutgoing(1, descendant, unresolved: true);
    expect((await utxos.lockAllUtxos(1, [childOutput])).isSuccess, isTrue);
    expect(manager.realm.find<RealmPendingUtxoLock>('1:$childOutput'), isNotNull);
    electrum.replacement = spendOutput('c' * 64, 0, 390000, to: electrum.receive);
    electrum.childLive = electrum.normalCpfp = electrum.listChild = electrum.accepted = false;
    await syncBothAddresses();
    expect(coin(childOutput), isNull);
    electrum.replacementHeight = 200;
    await refreshAndReopen();
    expect(coin(childOutput), isNull);
    expect(manager.realm.find<RealmPendingUtxoLock>('1:$childOutput'), isNull);
  });

  for (final cpfp in [false, true]) {
    test('normal ${cpfp ? 'CPFP' : 'RBF'} full pipeline matches develop state and RPC counts', () async {
      await utxos.markUnspentInputsAsOutgoing(1, signed);
      electrum.accepted = true;
      await syncBothAddresses();
      final oldOutput = getUtxoId(signed.transactionHash, 1);
      final replacement = cpfp ? spendChange(598000) : spendFunding(390000);
      if (cpfp) {
        electrum.child = replacement;
        electrum.normalCpfp = true;
      } else {
        electrum.replacement = replacement;
        electrum.childLive = false;
      }
      await utxos.markUnspentInputsAsOutgoing(1, replacement);
      final before = (electrum.rpcCounts, electrum.transactionCalls);
      await syncBothAddresses();
      expect(coin(cpfp ? oldOutput : inputId)!.spentByTransactionHash, replacement.transactionHash);
      if (cpfp) {
        expect(
          transactions.getCpfpHistory(1, replacement.transactionHash)!.parentTransactionHash,
          signed.transactionHash,
        );
        electrum.sentHeight = 200;
      } else {
        expect(coin(oldOutput), isNull);
        expect(transactions.getRbfHistoryList(1, replacement.transactionHash), hasLength(2));
      }
      expect(electrum.callsSince(before.$1), (2, 2, 2));
      expect(electrum.transactionCalls - before.$2, 5, reason: 'same whole-pipeline raw reads as develop');
      if (cpfp) await syncBothAddresses();
      electrum.replacementHeight = 200;
      await refreshAndReopen();
      expect(coin(inputId), isNull);
      expect(transactions.getTransactionRecord(1, replacement.transactionHash)!.blockHeight, 200);
    });
  }

  for (final phase in [
    'before RPC',
    'during reply',
    'after success',
    'after unknown marking',
    'during lookup',
    'during resend',
  ]) {
    test('restart recovers a sender killed $phase before the first wallet sync', () async {
      expect((await subscriptions().subscribeWallet(wallet)).isSuccess, isTrue);
      final reached = ReceivePort();
      final exited = ReceivePort();
      addTearDown(reached.close);
      addTearDown(exited.close);
      final sender = await Isolate.spawn(
        _sendUntilKilled,
        (manager.realm.config.path, signed.serialize(), psbt, vault.descriptor, phase, reached.sendPort),
        onError: reached.sendPort,
        onExit: exited.sendPort,
      );
      addTearDown(() => sender.kill(priority: Isolate.immediate));
      expect(await reached.first.timeout(const Duration(seconds: 15)), phase);
      sender.kill(priority: Isolate.immediate);
      await exited.first.timeout(const Duration(seconds: 15));
      final wasMarked = phase == 'after unknown marking';
      expect(coin(inputId)!.status, wasMarked ? UtxoStatus.outgoing : UtxoStatus.unspent);
      final key = 'Inflight:1:${signed.transactionHash}:$inputId';
      if (wasMarked) {
        expect(manager.realm.find<RealmIntegerId>(key), isNull);
        expect(marker('Unresolved', signed.transactionHash), isNotNull);
      } else {
        expect(manager.realm.find<RealmIntegerId>(key)?.value, isA<int>().having((v) => v, 'created', greaterThan(0)));
      }
      await restartApp();
      expectInput();
      expect(buildPayment().isFailure, isTrue);
      expect(marker('Unresolved', signed.transactionHash), isNotNull);
      expect(marker('Broadcast', signed.transactionHash)!.value, greaterThan(0));
      expect(manager.realm.find<RealmIntegerId>(key), isNull);
      wallet.subscribedScriptMap.clear();
      expect((await subscriptions().subscribeWallet(wallet)).isSuccess, isTrue);
      expectInput();
      expect(buildPayment().isFailure, isTrue);
      electrum.accepted = true;
      expect((await subscriptions().subscribeWallet(wallet)).isSuccess, isTrue);
      expect(transactions.getTransactionRecord(1, signed.transactionHash), isNotNull);
      expect(utxos.hasUnresolvedSend(1), isFalse);
    });
  }

  test('restart recovers all owned inputs, pending locks and RBF bindings once', () async {
    const incoming = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    const replaced = 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
    final txid = signed.transactionHash;
    final ids = [inputId, getUtxoId(incoming, 0), getUtxoId(replaced, 0), 'foreign'];
    manager.realm.write(() {
      manager.realm.find<RealmUtxo>('1:$inputId')!.status = 'locked';
      for (final hash in [incoming, replaced]) {
        manager.realm.add(
          UtxoMock.createUnspentRealmUtxo(walletId: 1, address: electrum.change, transactionHash: hash)
            ..status = hash == incoming ? 'incoming' : 'outgoing'
            ..spentByTransactionHash = hash == replaced ? 'predecessor' : null,
        );
      }
      manager.realm.add(RealmPendingUtxoLock('1:${ids[1]}', 1, ids[1]));
      manager.realm.add(RealmIntegerId('Broadcast:1:$txid', -1));
      for (final id in ids) {
        manager.realm.add(RealmIntegerId('Inflight:1:$txid:$id', 7));
      }
      manager.realm.add(RealmIntegerId('Inflight:2:$txid:$inputId', 6)); // deleted wallet
    });
    await restartApp();
    expect(coin(inputId)!.spentByTransactionHash, txid);
    expect(coin(ids[1])!.spentByTransactionHash, txid);
    expect(coin(ids[2])!.spentByTransactionHash, 'predecessor');
    expect(utxos.getLocalSpenders(1, coin(ids[2])!), {'predecessor', txid});
    expect(manager.realm.all<RealmPendingUtxoLock>().map((r) => r.utxoId).toSet(), {inputId, ids[1]});
    expect(manager.realm.all<RealmIntegerId>().where((r) => r.key.startsWith('Inflight:')), isEmpty);
    expect(utxos.hasUnresolvedSend(2), isFalse);
    final generation = utxos.getReservationNumber(1);
    final ended = marker('Broadcast', txid)!.value;
    await restartApp();
    expect(utxos.getReservationNumber(1), generation);
    expect(marker('Broadcast', txid)!.value, ended);
    expect(marker('Unresolved', txid), isNotNull);
  });

  test('restart notes cover every signed input before dispatch and outlive isolated rejection', () async {
    final tx = Transaction.withInputsAndOutputs(
      [TransactionInput.forPayment(funding.transactionHash, 0), TransactionInput.forPayment(signed.transactionHash, 1)],
      [TransactionOutput.forPayment(400000, recipient)],
      AddressType.p2wpkh,
    );
    final ids = [inputId, getUtxoId(signed.transactionHash, 1)];
    final network = _HeldNetwork()..rejected = true;
    final ctrl = IsolateController(subscriptions(), network, _IsolateState(), electrum, records, _Resync(), manager);
    for (var i = 0; i < 2; i++) {
      final port = ReceivePort();
      addTearDown(port.close);
      final sending = ctrl.executeNetworkCommand(IsolateControllerCommand.broadcast, port.sendPort, [tx, 1]);
      await network.started[i].future.timeout(const Duration(seconds: 5));
      network.finish[i].complete();
      await sending;
    }
    for (final id in ids) {
      expect(
        manager.realm.find<RealmIntegerId>('Inflight:1:${tx.transactionHash}:$id')?.value,
        isA<int>().having((v) => v, 'created', greaterThan(0)),
      );
    }
    expectInput(reserved: false);
    await restartApp();
    expect(coin(inputId)!.spentByTransactionHash, tx.transactionHash);
    expect(utxos.hasUnresolvedSend(1), isTrue);
  });

  test('A1 a respawned network isolate leaves a live send alone until the app restarts', () async {
    final key = 'Inflight:1:${signed.transactionHash}:$inputId';
    manager.realm.write(() {
      manager.realm.add(RealmIntegerId('Broadcast:1:${signed.transactionHash}', -1));
      manager.realm.add(RealmIntegerId(key, 7));
    });
    final port = ReceivePort();
    addTearDown(port.close);
    final spawned = await Isolate.spawn(_respawnNetwork, (
      manager.realm.config.path,
      port.sendPort,
    ), onError: port.sendPort);
    addTearDown(() => spawned.kill(priority: Isolate.immediate));
    expect((await port.first.timeout(const Duration(seconds: 10))) is Result<bool>, isTrue);
    expectInput(reserved: false);
    expect(marker('Broadcast', signed.transactionHash)!.value, -1);
    expect(manager.realm.find<RealmIntegerId>(key)?.value, 7);
    expect(utxos.hasUnresolvedSend(1), isFalse);
    await restartApp();
    expectInput();
  });

  for (final recover in [false, true]) {
    for (final pending in [false, true]) {
      test('A3 missing or active broadcast gets its 60s clock, recovery=$recover pending=$pending', () async {
        final txid = signed.transactionHash;
        final key = 'Inflight:1:$txid:$inputId';
        manager.realm.write(() {
          manager.realm.add(RealmIntegerId(key, 7));
          if (pending) manager.realm.add(RealmIntegerId('Broadcast:1:$txid', -1));
        });
        final start = DateTime.now().millisecondsSinceEpoch;
        if (recover) {
          await restartApp();
        } else {
          await utxos.markUnspentInputsAsOutgoing(1, signed, unresolved: true);
        }
        if (!recover && pending) {
          expect(marker('Broadcast', txid)?.value, -1);
        } else {
          expect(
            marker('Broadcast', txid)?.value,
            isA<int>().having((v) => v, 'ended', inInclusiveRange(start, DateTime.now().millisecondsSinceEpoch)),
          );
        }
        expect(manager.realm.find<RealmIntegerId>(key), isNull);
        await syncAndCheckInput();
        ageAttempt(txid, 61);
        await syncAndCheckInput(reserved: false);
        expect(utxos.hasUnresolvedSend(1), isTrue);
      });
    }
  }

  test('restart retains the note if applying a live accepted send fails', () async {
    final txid = signed.transactionHash;
    final key = 'Inflight:1:$txid:$inputId';
    node.unknown = false;
    final vm = await createViewModel();
    manager.realm.write(() => manager.realm.add(RealmIntegerId(key, 7)));
    utxos.atPhase = (_) async => throw StateError('input write failed');
    expect((await vm.broadcast(inheritedTagIds: []))!.isSuccess, isTrue);
    expect(manager.realm.find<RealmIntegerId>(key), isNotNull);
    await restartApp();
    expectInput();
    expect(utxos.hasUnresolvedSend(1), isTrue);
  });

  test('B1 recorded transaction reserves its owned inputs before an offline build', () async {
    await record(signed);
    manager.realm.write(() => manager.realm.add(RealmIntegerId('Inflight:1:${signed.transactionHash}:$inputId', 7)));
    await restartApp();
    expect(buildPayment().isFailure, isTrue);
    expectInput();
    expect(utxos.hasUnresolvedSend(1), isFalse);
    expect(marker('Broadcast', signed.transactionHash)?.value, greaterThan(0));
    expect(manager.realm.all<RealmIntegerId>().where((r) => r.key.startsWith('Inflight:')), isEmpty);
  });

  for (final missingWallet in [2, null]) {
    test('B2 missing wallet stops the RPC before dispatch: $missingWallet', () async {
      var requests = 0;
      electrum.sendRaw = (_) async {
        requests++;
        return signed.transactionHash;
      };
      final port = ReceivePort();
      final reply = port.first;
      final ctrl = IsolateController(
        subscriptions(),
        NetworkService(electrum),
        _IsolateState(),
        electrum,
        records,
        _Resync(),
        manager,
      );
      await ctrl.executeNetworkCommand(IsolateControllerCommand.broadcast, port.sendPort, [signed, missingWallet]);
      expect((await reply as Result<String>).isFailure, isTrue);
      expect(requests, 0);
    });
  }

  for (final server in ['ElectrumX', 'Fulcrum', 'electrs']) {
    for (final already in [true, false]) {
      test('B9 first $server wire reply already=$already protects or immediately releases the coin', () async {
        final reason = already ? 'txn-already-known' : 'min relay fee not met';
        final wrapped = 'the transaction was rejected by network rules.\n\n$reason\n';
        final message =
            server == 'electrs'
                ? reason
                : server == 'Fulcrum'
                ? wrapped
                : '$wrapped[${signed.serialize()}]';
        final socket = _BroadcastSocket({'code': server == 'electrs' ? 2 : 1, 'message': message});
        final service = ElectrumService(socketManager: socket);
        final ctrl = IsolateController(
          subscriptions(),
          NetworkService(service),
          _IsolateState(),
          service,
          records,
          _Resync(),
          manager,
        );
        node.dispatch = (tx) async {
          final port = ReceivePort();
          final reply = port.first;
          await ctrl.executeNetworkCommand(IsolateControllerCommand.broadcast, port.sendPort, [tx, 1]);
          return await reply as Result<String>;
        };
        final model = await createViewModel();
        final result = await model.broadcast(inheritedTagIds: []);
        expect(result!.isFailure, isTrue);
        expect(model.isBroadcastResultUnknown, already);
        expectInput(reserved: already);
        expect(utxos.hasUnresolvedSend(1), already);
        expect(buildPayment().isSuccess, !already);
        expect(node.submitted.length, already ? 2 : 1);
      });
    }
  }

  test('B3 a still running RPC keeps its release clock open after VM timeout', () async {
    final txid = signed.transactionHash;
    manager.realm.write(() => manager.realm.add(RealmIntegerId('Broadcast:1:$txid', -1)));
    await utxos.markUnspentInputsAsOutgoing(1, signed, unresolved: true);
    expect(marker('Broadcast', txid)!.value, -1);
    expect(utxos.broadcastEndedBefore(1, txid, DateTime.now().add(const Duration(minutes: 10))), isFalse);
  });

  test('B2 a posted command can time out before its note commits; the retry rejection keeps prior consent', () async {
    final inbox = ReceivePort();
    var requests = 0;
    final txid = signed.transactionHash;
    const old = 'Unresolved:1:earlier';
    manager.realm.write(() => manager.realm.add(RealmIntegerId(old, 7)));
    inbox.listen((request) {
      final reply = request[1] as SendPort;
      switch (request[0]) {
        case IsolateControllerCommand.getSocketConnectionStatus:
          reply.send(Result.success(SocketConnectionStatus.connected));
        case IsolateControllerCommand.broadcast:
          if (++requests == 2) {
            manager.realm.write(() => manager.realm.add(RealmIntegerId('Inflight:1:$txid:$inputId', 8)));
            reply.send(Result<String>.failure(ErrorCodes.broadcastError));
          }
        case IsolateControllerCommand.shutdown:
          reply.send(true);
      }
    });
    final bridge = IsolateManager(
      spawnIsolate: (_, data) async {
        data.isolateToMainSendPort.send([IsolateManagerCommand.initializationCompleted, inbox.sendPort]);
        return Isolate.spawn(_keepPortOpen, null);
      },
    );
    addTearDown(() async {
      await bridge.closeIsolate();
      inbox.close();
    });
    await bridge.initialize('localhost', 50001, false, NetworkType.testnet);
    node.dispatch = (tx) => bridge.broadcast(tx, walletId: 1);
    final vm = await createViewModel();
    vm.setWarningConsent(true, vm.warnings);
    final result = await vm.broadcast(inheritedTagIds: []);
    expect(result!.isFailure, isTrue);
    expect(requests, 2);
    expect(vm.isBroadcastResultUnknown, isTrue);
    expect(manager.realm.find<RealmIntegerId>(old)!.value, 7);
    expectInput();
  });

  test('B4 resync recovers its uncommitted warning and preserves other wallets notes', () async {
    final txid = signed.transactionHash;
    manager.realm.write(() {
      manager.realm.add(RealmIntegerId('Inflight:1:$txid:$inputId', 7));
      manager.realm.add(RealmIntegerId('Inflight:2:$txid:$inputId', 8));
    });
    await WalletRepository(manager, drafts).resetWalletForResync(1);
    expect(marker('Unresolved', txid), isNotNull);
    expect(manager.realm.find<RealmIntegerId>('Inflight:1:$txid:$inputId'), isNull);
    expect(manager.realm.find<RealmIntegerId>('Inflight:2:$txid:$inputId')!.value, 8);
  });

  test('B4 late cleanup preserves a recreated note when the input is no longer reserved', () async {
    final txid = signed.transactionHash;
    final key = 'Inflight:1:$txid:$inputId';
    await utxos.markUnspentInputsAsOutgoing(1, signed, unresolved: true);
    ageAttempt(txid, 61);
    await syncAndCheckInput(reserved: false);
    manager.realm.write(() => manager.realm.add(RealmIntegerId(key, 8)));
    await utxos.clearInflight(1, txid, onlyIfMarked: true);
    expect(manager.realm.find<RealmIntegerId>(key)?.value, 8);
  });

  test('B7 repeated unknown marking keeps the generation of an existing warning', () async {
    final txid = signed.transactionHash;
    manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:$txid', 7)));
    await utxos.markUnspentInputsAsOutgoing(1, signed, unresolved: true);
    expect(marker('Unresolved', txid)!.value, 7);
  });

  for (final bad in ['direct', 'wrong raw', 'malformed raw']) {
    test('B6 a mismatched $bad reply cannot finalize the transaction', () async {
      node.dispatch =
          (_) async =>
              bad == 'direct' ? Result.success(funding.transactionHash) : Result.failure(ErrorCodes.nodeUnknown);
      node.lookup =
          (_) async =>
              bad == 'direct'
                  ? Result.failure(ErrorCodes.nodeUnknown)
                  : Result.success(bad == 'wrong raw' ? funding.serialize() : 'garbage');
      final vm = await createViewModel();
      final result = await vm.broadcast(inheritedTagIds: []);
      expect(result!.isFailure, isTrue);
      expect(vm.isBroadcastResultUnknown, isTrue);
      expect(vm.isTransactionAccepted, isFalse);
      expectInput();
    });
  }

  for (final firstUnknown in [false, true]) {
    test('live rejected RPC and same-coin retry preserve the first verdict, unknown=$firstUnknown', () async {
      final txid = signed.transactionHash;
      final note = 'Inflight:1:$txid:$inputId';
      var calls = 0;
      var accept = false;
      final notesAtRpc = <bool>[];
      electrum.sendRaw = (_) async {
        notesAtRpc.add(manager.realm.find<RealmIntegerId>(note) != null);
        calls++;
        if (accept) return txid;
        if (calls == 1 && firstUnknown) throw TimeoutException('first reply lost');
        throw {'code': 1, 'message': 'the transaction was rejected by network rules.\n\nmin relay fee not met\n'};
      };
      final ctrl = IsolateController(
        subscriptions(),
        NetworkService(electrum),
        _IsolateState(),
        electrum,
        records,
        _Resync(),
        manager,
      );
      node.dispatch = (tx) async {
        final port = ReceivePort();
        final reply = port.first;
        await ctrl.executeNetworkCommand(IsolateControllerCommand.broadcast, port.sendPort, [tx, 1]);
        return await reply as Result<String>;
      };
      final vm = await createViewModel();
      final result = await vm.broadcast(inheritedTagIds: []);
      expect(result!.isFailure, isTrue);
      expect(vm.isBroadcastResultUnknown, firstUnknown);
      expectInput(reserved: firstUnknown);
      expect(manager.realm.find<RealmIntegerId>(note), isNull);
      if (firstUnknown) {
        expect(marker('Broadcast', txid)!.value, greaterThan(0));
        await syncAndCheckInput();
        ageAttempt(txid, 61);
        await syncAndCheckInput(reserved: false);
        expect(utxos.hasUnresolvedSend(1), isTrue);
      } else {
        expect(marker('Broadcast', txid), isNull);
        expect(buildPayment().isSuccess, isTrue);
        accept = true;
        expect((await vm.broadcast(inheritedTagIds: []))!.isSuccess, isTrue);
        expectInput();
        expect(manager.realm.find<RealmIntegerId>(note), isNull);
      }
      expect(notesAtRpc, everyElement(isTrue));
    });
  }
}

class _UnusedSubscriptions extends Fake implements SubscriptionService {}

void _keepPortOpen(Object? _) {
  ReceivePort();
}

Future<void> _respawnNetwork((String, SendPort) args) async {
  Configuration.defaultRealmPath = args.$1;
  final controller = IsolateInitializer.entryInitialize(args.$2, ElectrumService());
  await controller.executeNetworkCommand(IsolateControllerCommand.shutdown, args.$2, []);
}

class _BeforeRpc extends NetworkService {
  final Future<void> Function(String) atPhase;
  _BeforeRpc(super.electrumService, this.atPhase);
  @override
  Future<Result<String>> broadcast(Transaction tx) async {
    await atPhase('before RPC');
    return super.broadcast(tx);
  }
}

Future<void> _sendUntilKilled((String, String, String, String, String, SendPort) args) async {
  final (path, raw, psbt, descriptor, phase, signal) = args;
  NetworkType.setNetworkType(NetworkType.testnet);
  Future<void> atPhase(String current) async {
    if (current != phase) return;
    signal.send(phase);
    await ReceivePort().first;
  }

  final manager = RealmManager.withRealm(
    Realm(Configuration.local(realmAllSchemas, path: path, schemaVersion: kRealmVersion)),
  );
  final tx = Transaction.parse(raw);
  var requests = 0;
  final server = _Electrum(tx, tx, '', '')
    ..sendRaw = (_) async {
      requests++;
      await atPhase(requests == 1 ? 'during reply' : 'during resend');
      if (phase == 'after success') return tx.transactionHash;
      throw TimeoutException('reply lost');
    };
  final ctrl = IsolateController(
    _UnusedSubscriptions(),
    _BeforeRpc(server, atPhase),
    _IsolateState(),
    server,
    TransactionRecordService(server, AddressRepository(manager)),
    _Resync(),
    manager,
  );
  final node =
      _Node()
        ..dispatch = (tx) async {
          final port = ReceivePort();
          final reply = port.first;
          await ctrl.executeNetworkCommand(IsolateControllerCommand.broadcast, port.sendPort, [tx, 1]);
          return await reply as Result<String>;
        }
        ..lookup = (_) async {
          await atPhase('during lookup');
          return Result.failure(ErrorCodes.nodeUnknown);
        };
  final utxos = _ObservedUtxos(manager)..atPhase = atPhase;
  final vm = BroadcastingViewModel(
    SendInfoProvider()
      ..setWalletId(1)
      ..setTxWaitingForSign(psbt)
      ..setSignedResult(raw),
    _Wallets(SinglesigWalletItem(id: 1, name: 'QA', colorIndex: 0, iconIndex: 0, descriptor: descriptor)),
    UtxoTagProvider(utxos),
    true,
    node,
    _Transactions(TransactionRepository(manager)),
    TransactionDraftRepository(manager),
    utxos,
    null,
  );
  await vm.setTxInfo();
  await vm.broadcast(inheritedTagIds: []);
}
