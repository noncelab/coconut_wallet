import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/providers/node_provider/isolate/isolate_controller.dart';
import 'package:coconut_wallet/providers/node_provider/isolate/isolate_enum.dart';
import 'package:coconut_wallet/providers/node_provider/network_service.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/node_provider/resync/wallet_resync_service.dart';
import 'package:coconut_wallet/providers/node_provider/state/isolate_state_manager.dart';
import 'package:coconut_wallet/providers/node_provider/subscription/subscription_service.dart';
import 'package:coconut_wallet/providers/node_provider/transaction/block_timestamp_backfill.dart';
import 'package:coconut_wallet/providers/node_provider/transaction/transaction_record_service.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/transaction_repository.dart';
import 'package:coconut_wallet/services/electrum_service.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:coconut_wallet/services/network/socket/socket_manager.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../mock/transaction_mock.dart';
import '../../../repository/realm/test_realm_manager.dart';

// Keep the real command handler, Electrum RPC serialization and block header parser.
class _Unused extends Fake
    implements
        SubscriptionService,
        NetworkService,
        IsolateStateManager,
        TransactionRecordService,
        WalletResyncService {}

class _Socket extends Fake implements SocketManager {
  final requests = <Map<String, dynamic>>[];
  final fail = <int>{};
  final release = Completer<void>();
  @override
  SocketConnectionStatus get connectionStatus => SocketConnectionStatus.connected;

  @override
  Future<void> send(String data) async => requests.add(jsonDecode(data) as Map<String, dynamic>);

  @override
  Future<void> setCompleter(int id, Completer completer) async {
    final height = requests.singleWhere((req) => req['id'] == id)['params'].single as int;
    await release.future;
    // Little-endian timestamp 1700000000 at byte 68 of an 80-byte header.
    completer.complete(
      fail.contains(height) ? {'error': 'missing header'} : {'result': '${'00' * 68}00f15365${'00' * 8}'},
    );
  }
}

class _Node extends Fake implements NodeProvider {
  _Node(this.controller);
  final IsolateController controller;
  final sync = StreamController<NodeSyncState>.broadcast(sync: true);
  final batches = <Set<int>>[];
  @override
  bool isConnected = false;
  @override
  bool get isInitializing => false;
  @override
  Stream<NodeSyncState> get syncStateStream => sync.stream;

  @override
  Future<Result<Map<int, BlockTimestamp>>> fetchBlocksByHeight(Set<int> heights) async {
    batches.add(heights);
    final reply = ReceivePort();
    try {
      await controller.executeNetworkCommand(IsolateControllerCommand.fetchBlocksByHeight, reply.sendPort, [heights]);
      return await reply.first as Result<Map<int, BlockTimestamp>>;
    } finally {
      reply.close();
    }
  }
}

/// Holds header writes at [gate], like a write waiting for another isolate's Realm lock.
class _GatedTransactions extends TransactionRepository {
  _GatedTransactions(super.manager);
  Completer<void>? gate;
  final reached = Completer<void>();

  @override
  Future<void> backfillBlockTimestamps(Map<int, BlockTimestamp> blocks, Set<int> walletIds) async {
    if (!reached.isCompleted) reached.complete();
    await gate?.future;
    return super.backfillBlockTimestamps(blocks, walletIds);
  }
}

Future<void> settled(BlockTimestampBackfill backfill, int height) async {
  final done = Completer<void>();
  void check() {
    if (!backfill.isPending(height) && !done.isCompleted) done.complete();
  }

  backfill.addListener(check);
  try {
    check();
    await done.future;
  } finally {
    backfill.removeListener(check);
  }
}

void main() {
  late TestRealmManager manager;
  late TransactionRepository transactions;
  late _Node node;
  late _Socket socket;
  late FakeEntitlementService entitlement;
  final firstSeen = DateTime.utc(2024, 1, 1);
  final headerTime = DateTime.fromMillisecondsSinceEpoch(1700000000000, isUtc: true);

  setUp(() {
    manager = TestRealmManager();
    manager.realm.write(() {
      for (final id in [1, 2, 3]) {
        manager.realm.add(RealmWalletBase(id, 0, 0, 'descriptor-$id', 'wallet-$id', WalletType.singleSignature.name));
      }
    });
    transactions = _GatedTransactions(manager);
    socket = _Socket();
    final unused = _Unused();
    node = _Node(
      IsolateController(unused, unused, unused, ElectrumService(socketManager: socket), unused, unused, manager),
    );
    entitlement = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
  });
  tearDown(() async {
    await node.sync.close();
    entitlement.dispose();
    manager.dispose();
  });

  Future<void> seed(int wallet, Map<String, int> heights) => transactions.addAllTransactions(wallet, [
    for (final entry in heights.entries)
      TransactionMock.createMockTransactionRecord(
        transactionHash: entry.key,
        blockHeight: entry.value,
        timestamp: firstSeen,
        createdAt: firstSeen,
      ),
  ]);
  BlockTimestampBackfill observe({bool mainnet = true}) {
    final service = BlockTimestampBackfill(transactions, node, entitlement, mainnet: mainnet, walletIds: () => {1, 2});
    addTearDown(service.dispose);
    return service;
  }

  test('normal sync verifies legacy records once per missing height using only Electrum header RPCs', () async {
    await seed(1, {'one': 700000, 'same-block': 700000, 'cached': 710000, 'pending': 0, 'unconfirmed': -1});
    await seed(2, {'other-wallet': 700000, 'later': 700001});
    await seed(3, {'outside-sync': 750000});
    manager.realm.write(() => manager.realm.add(RealmBlockTimestamp(710000, firstSeen)));
    expect(transactions.getTransactionRecord(1, 'one')!.hasVerifiedBlockTime, isFalse);

    var httpClients = 0;
    await HttpOverrides.runZoned(
      () async {
        final service = observe();
        node.isConnected = true;
        node.sync.add(NodeSyncState.syncing);
        node.sync.add(NodeSyncState.completed);
        expect(service.isPending(700000), isTrue);
        expect(service.isPending(710000), isFalse);
        socket.release.complete();
        await settled(service, 700000);
        for (final (wallet, hash) in [(1, 'one'), (1, 'same-block'), (2, 'other-wallet'), (2, 'later')]) {
          final tx = transactions.getTransactionRecord(wallet, hash)!;
          expect(tx.hasVerifiedBlockTime, isTrue);
          expect(tx.timestamp, headerTime);
          expect(tx.createdAt, firstSeen);
        }
        expect(transactions.getTransactionRecord(1, 'cached')!.timestamp, firstSeen);
        expect(transactions.getTransactionRecord(1, 'pending')!.hasVerifiedBlockTime, isFalse);
        expect(transactions.getTransactionRecord(3, 'outside-sync')!.hasVerifiedBlockTime, isFalse);
        node.sync.add(NodeSyncState.completed);
        expect(node.batches, [
          {700000, 700001},
        ]);
        expect(socket.requests.map((req) => req['method']), everyElement('blockchain.block.header'));
        expect(
          socket.requests.map((req) => req['params']),
          unorderedEquals([
            [700000],
            [700001],
          ]),
        );
      },
      createHttpClient: (_) {
        httpClients++;
        throw StateError('Header backfill created an HTTP client');
      },
    );
    expect(httpClients, 0);
  });

  test('large wallets use bounded batches and only a missing header retries on a later sync', () async {
    await seed(1, {for (var height = 1; height <= 53; height++) 'tx-$height': height});
    final service = observe();
    node.isConnected = true;
    socket.fail.add(1);
    node.sync.add(NodeSyncState.completed);
    expect(node.batches.single, hasLength(50));
    final lastHeight = ({for (var height = 1; height <= 53; height++) height}..removeAll(node.batches.first)).first;
    expect(service.isPending(lastHeight), isTrue);
    socket.release.complete();
    await settled(service, lastHeight);
    expect(node.batches.map((batch) => batch.length), [50, 3]);
    expect(transactions.missingBlockTimestampHeights({1}), {1});
    expect(transactions.getTransactionRecord(1, 'tx-1')!.hasVerifiedBlockTime, isFalse);
    socket.fail.clear();
    node.sync.add(NodeSyncState.completed);
    await settled(service, 1);
    expect(node.batches.last, {1});
    expect(transactions.missingBlockTimestampHeights({1}), isEmpty);
  });

  test('a reconnect while a header write waits re-requests the height that write did not cover', () async {
    await seed(1, {'written': 100, 'retried': 101});
    final gated = transactions as _GatedTransactions;
    final gate = gated.gate = Completer<void>();
    socket.fail.add(101);
    node.isConnected = true;
    final service = observe();
    expect(node.batches.single, {100, 101});
    socket.release.complete();
    await gated.reached.future;
    // The node drops and comes back while the write for 100 waits.
    node.isConnected = false;
    node.sync.add(NodeSyncState.failed);
    node.isConnected = true;
    socket.fail.clear();
    node.sync.add(NodeSyncState.completed);
    expect(service.isPending(101), isTrue);
    gated.gate = null;
    gate.complete();
    await settled(service, 101);
    expect(node.batches, [
      {100, 101},
      {101},
    ]);
    expect(transactions.missingBlockTimestampHeights({1}), isEmpty);
  });

  test('a late header preserves a concurrent block change, a newer header and a deleted record', () async {
    await seed(1, {'moved': 91, 'newer-header': 92, 'deleted': 93});
    node.isConnected = true;
    final service = observe();
    expect(node.batches.single, {91, 92, 93});
    manager.realm.write(() {
      manager.realm.query<RealmTransaction>("transactionHash == 'moved'").single.blockHeight = 94;
      manager.realm.add(RealmBlockTimestamp(92, firstSeen));
      manager.realm.delete(manager.realm.query<RealmTransaction>("transactionHash == 'deleted'").single);
    });
    socket.release.complete();
    await settled(service, 91);
    final moved = transactions.getTransactionRecord(1, 'moved')!;
    expect((moved.blockHeight, moved.timestamp, moved.hasVerifiedBlockTime), (94, firstSeen, false));
    expect(manager.realm.find<RealmBlockTimestamp>(91), isNull);
    expect(manager.realm.find<RealmBlockTimestamp>(92)!.timestamp, firstSeen);
    expect(manager.realm.find<RealmBlockTimestamp>(93), isNull);
  });

  for (final mainnet in [true, false]) {
    test('node requests follow the active entitlement on mainnet=$mainnet, even during a batch', () async {
      await seed(1, {for (var height = 1; height <= 51; height++) 'tx-$height': height});
      entitlement.emit(const PremiumState(PremiumStatus.none));
      node.isConnected = true;
      final service = observe(mainnet: mainnet);
      node.sync.add(NodeSyncState.completed);
      entitlement.emit(const PremiumState(PremiumStatus.verifying));
      expect(node.batches, isEmpty);
      entitlement.emit(const PremiumState(PremiumStatus.active));
      expect(node.batches.length, mainnet ? 1 : 0);
      entitlement.emit(const PremiumState(PremiumStatus.expired));
      socket.release.complete();
      await Future<void>.delayed(Duration.zero);
      expect(service.isPending(1), isFalse);
      expect(transactions.missingBlockTimestampHeights({1}), hasLength(51));
      expect(node.batches.length, mainnet ? 1 : 0);
    });
  }
}
