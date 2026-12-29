import 'dart:async';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/payjoin_session_repository.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_config.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_send_attempt.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_sender.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_wallet_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../repository/realm/test_realm_manager.dart';

const _originalHex =
    '0100000001d06050454abde3bdd947312b9f54439acb097608a47b0b36a23d76820a3a4044000000006a4730440220360e6c5348a85270a3b14b84780ad56cd189bd12848b125c488a678f5e0d95be022011e51cfd849e5d005fc5352885a954c756f6073de633545f6045c4ad96ac9be0012102742148dd2f73733ce36202798298e8294b42b5aabf1ba87a9bb9b0167abfb8dfffffffff01277c5d000000000016001424b3e9491f3eadd9862389d98480acf89bdab07800000000';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestRealmManager realmManager;
  late PayjoinSessionRepository repository;
  late _Node node;
  late _Wallets wallets;
  late _Sender sender;
  late DateTime now;
  late PayjoinSessionManager manager;
  final original = Transaction.parse(_originalHex);
  final inputId = '${original.inputs.single.transactionHash}${original.inputs.single.index}';
  final onNode = <String>{};

  PayjoinSessionManager makeManager() => PayjoinSessionManager(
    sessions: repository,
    wallets: wallets,
    node: node,
    now: () => now,
    sender: sender,
    isOnNode: (txHash) async => onNode.contains(txHash),
  );

  setUp(() {
    realmManager = TestRealmManager();
    repository = PayjoinSessionRepository(realmManager);
    node = _Node();
    wallets = _Wallets()..statuses[inputId] = UtxoStatus.unspent;
    sender = _Sender();
    now = DateTime(2026, 12, 21, 12);
    onNode.clear();
    manager = makeManager();
  });

  tearDown(() async {
    manager.dispose();
    await node.close();
    realmManager.dispose();
  });

  void openSend(String id) {
    repository.create(id: id, walletId: 1, role: PayjoinRole.send);
    repository.writeValue(id, PayjoinSendValues.originalTx, _originalHex);
  }

  Future<void> sync() async {
    node.emit(NodeSyncState.completed);
    await pumpEventQueue();
  }

  group('locking the coins of a send left to wait', () {
    test("detaching locks the Original's unspent inputs", () async {
      openSend('s');

      await manager.detachSend('s');

      expect(wallets.statuses[inputId], UtxoStatus.locked);
      expect(repository.readValue('s', PayjoinSendValues.lockedUtxoIds), inputId);
      expect(repository.readValue('s', PayjoinSendValues.detachedAt), isNotNull);
      expect(manager.reservedUtxoIds(1), {inputId});
    });

    test('releases only the coins it locked', () async {
      wallets.statuses[inputId] = UtxoStatus.locked;
      openSend('s');

      await manager.detachSend('s');
      await manager.stopSend('s');

      expect(wallets.statuses[inputId], UtxoStatus.locked);
      expect(manager.reservedUtxoIds(1), isEmpty);
    });

    test('unlocking the coin stops the send', () async {
      openSend('s');
      repository.writeValue('s', PayjoinSendValues.delivered, now.toIso8601String());
      await manager.detachSend('s');

      await manager.stopReceiveReserving(1, inputId);

      expect(repository.find('s')!.isClosed, isTrue);
      expect(wallets.statuses[inputId], UtxoStatus.unspent);
      expect(manager.interruptedSends(1), ['s']);
    });

    test('attaching releases the locks', () async {
      openSend('s');
      await manager.detachSend('s');

      await manager.attachSend('s');

      expect(wallets.statuses[inputId], UtxoStatus.unspent);
      expect(repository.find('s')!.isClosed, isFalse);
    });
  });

  group('stepping a send left to wait', () {
    test('steps a detached send', () async {
      openSend('s');
      await manager.detachSend('s');
      await sync();

      expect(sender.steps, contains('s'));
      expect(repository.readValue('s', PayjoinSendValues.delivered), isNotNull);
      expect(manager.pendingSends(1), ['s']);
      expect(manager.sendNeedsSignature('s'), isFalse);
    });

    test('does not step an attached send', () async {
      openSend('s');
      await manager.detachSend('s');
      await manager.attachSend('s');
      await sync();

      expect(sender.steps, isEmpty);
      expect(manager.pendingSends(1), isEmpty);
    });

    test('does not step a send the screen still drives', () async {
      openSend('s');
      manager.dispose();
      manager = makeManager();
      repository.create(id: 'live', walletId: 1, role: PayjoinRole.send);
      await sync();

      expect(sender.steps, isNot(contains('live')));
    });

    test('a proposal makes the send need a signature', () async {
      sender.answer = const PayjoinCheckedProposal.forTesting('proposal');
      openSend('s');
      await manager.detachSend('s');
      await sync();

      expect(manager.sendNeedsSignature('s'), isTrue);
      expect(manager.sendProposalAt('s'), now);
      expect((await manager.sendProposal('s'))?.psbtBase64, 'proposal');
    });

    test('a refusal interrupts the send and unlocks', () async {
      sender.answer = const PayjoinSendFallback('refused');
      openSend('s');
      repository.writeValue('s', PayjoinSendValues.delivered, now.toIso8601String());
      await manager.detachSend('s');
      await sync();

      expect(repository.find('s')!.isClosed, isTrue);
      expect(repository.readValue('s', PayjoinSendValues.interruptedAt), isNotNull);
      expect(wallets.statuses[inputId], UtxoStatus.unspent);
      expect(manager.interruptedSends(1), ['s']);
      expect(manager.pendingSends(1), isEmpty);
    });

    test('closes a detached send whose input was spent elsewhere', () async {
      openSend('s');
      await manager.detachSend('s');
      wallets.statuses[inputId] = UtxoStatus.outgoing;
      await sync();

      expect(repository.find('s')!.isClosed, isTrue);
      expect(repository.readValue('s', PayjoinSendValues.interruptedAt), isNull);
      expect(manager.pendingSends(1), isEmpty);
      expect(sender.steps, isEmpty);
    });

    test('overdue proposal with the Original on the node closes quietly', () async {
      openSend('s');
      repository.writeValue('s', PayjoinSendValues.proposalAt, now.toIso8601String());
      await manager.detachSend('s');
      now = now.add(PayjoinConfig.proposalTimeout);
      onNode.add(original.transactionHash);
      await sync();

      expect(repository.find('s')!.isClosed, isTrue);
      expect(repository.readValue('s', PayjoinSendValues.interruptedAt), isNull);
      expect(wallets.statuses[inputId], UtxoStatus.unspent);
    });

    test('overdue proposal without the Original interrupts', () async {
      openSend('s');
      repository.writeValue('s', PayjoinSendValues.proposalAt, now.toIso8601String());
      await manager.detachSend('s');
      now = now.add(PayjoinConfig.proposalTimeout);
      await sync();

      expect(repository.find('s')!.isClosed, isTrue);
      expect(manager.interruptedSends(1), ['s']);
    });

    test('a proposal in time is not stepped again', () async {
      openSend('s');
      repository.writeValue('s', PayjoinSendValues.proposalAt, now.toIso8601String());
      await manager.detachSend('s');
      await sync();

      expect(sender.steps, isEmpty);
      expect(repository.find('s')!.isClosed, isFalse);
    });

    test('sends open at startup are detached, not closed', () async {
      openSend('s');
      manager.dispose();
      manager = makeManager();
      await sync();

      expect(repository.find('s')!.isClosed, isFalse);
      expect(repository.readValue('s', PayjoinSendValues.interruptedAt), isNull);
      expect(repository.readValue('s', PayjoinSendValues.detachedAt), isNotNull);
      expect(wallets.statuses[inputId], UtxoStatus.locked);
      expect(manager.pendingSends(1), ['s']);
    });

    test('stopSend interrupts only a delivered send', () async {
      openSend('delivered');
      repository.writeValue('delivered', PayjoinSendValues.delivered, now.toIso8601String());
      openSend('undelivered');

      await manager.stopSend('delivered');
      await manager.stopSend('undelivered');

      expect(sender.cancelled, ['delivered', 'undelivered']);
      expect(repository.readValue('delivered', PayjoinSendValues.interruptedAt), isNotNull);
      expect(repository.readValue('undelivered', PayjoinSendValues.interruptedAt), isNull);
      expect(repository.find('undelivered')!.isClosed, isTrue);
    });

    test('stopping a delivered send does not wait for the poll in flight', () async {
      openSend('s');
      repository.writeValue('s', PayjoinSendValues.delivered, now.toIso8601String());
      await manager.detachSend('s');
      final poll = sender.pending = Completer<PayjoinSendProgress>();
      await sync();
      expect(sender.steps, ['s']);

      await manager.stopSend('s').timeout(const Duration(seconds: 1));

      expect(repository.find('s')!.isClosed, isTrue);
      expect(wallets.statuses[inputId], UtxoStatus.unspent);
      expect(manager.interruptedSends(1), ['s']);

      poll.complete(const PayjoinCheckedProposal.forTesting('late'));
      await pumpEventQueue();
      expect(manager.sendNeedsSignature('s'), isFalse);
      expect(wallets.statuses[inputId], UtxoStatus.unspent);
      expect(manager.interruptedSends(1), ['s']);
    });

    test('stopping waits while the Original is still being posted', () async {
      openSend('s');
      await manager.detachSend('s');
      final post = sender.pending = Completer<PayjoinSendProgress>();
      await sync();

      final stopped = manager.stopSend('s');
      await pumpEventQueue();
      expect(repository.find('s')!.isClosed, isFalse);

      post.complete(const PayjoinSendWaiting());
      await stopped;
      expect(repository.find('s')!.isClosed, isTrue);
      expect(manager.interruptedSends(1), ['s']);
    });

    test('tells which side of a payjoin reserved a coin', () async {
      openSend('s');
      await manager.detachSend('s');
      const received = 'received';
      repository.create(id: 'r', walletId: 1, role: PayjoinRole.receive);
      repository.writeValue('r', PayjoinReceiveValues.reservedUtxoId, received);

      expect(manager.reservingRoles(1, [inputId]), {PayjoinRole.send});
      expect(manager.reservingRoles(1, [received]), {PayjoinRole.receive});
      expect(manager.reservingRoles(1, [inputId, received]), {PayjoinRole.send, PayjoinRole.receive});
      expect(manager.reservingRoles(1, ['other']), isEmpty);
    });
  });
}

class _Sender extends Fake implements PayjoinSender {
  final steps = <String>[];
  final cancelled = <String>[];
  PayjoinSendProgress answer = const PayjoinSendWaiting();
  Completer<PayjoinSendProgress>? pending;

  @override
  Future<PayjoinSendProgress> step(String sessionId) async {
    steps.add(sessionId);
    return pending?.future ?? answer;
  }

  @override
  void cancel(String sessionId) => cancelled.add(sessionId);
}

class _Node extends Fake implements NodeProvider {
  final _states = StreamController<NodeSyncState>.broadcast();

  @override
  Stream<NodeSyncState> get syncStateStream => _states.stream;

  void emit(NodeSyncState state) => _states.add(state);

  Future<void> close() => _states.close();
}

class _Wallets extends Fake implements WalletProvider {
  final statuses = <String, UtxoStatus>{};

  @override
  List<WalletItemBase> get walletItemList => [_Wallet()];

  UtxoState _utxo(String id, UtxoStatus status) => UtxoState(
    transactionHash: id.substring(0, 64),
    index: int.parse(id.substring(64)),
    amount: 1000,
    derivationPath: "m/84'/1'/0'/0/0",
    blockHeight: 1,
    to: 'bcrt1q',
    timestamp: DateTime(2026),
    status: status,
  );

  @override
  UtxoState? getUtxoState(int walletId, String utxoId) =>
      statuses[utxoId] == null ? null : _utxo(utxoId, statuses[utxoId]!);

  @override
  List<UtxoState> getUtxoListByStatus(int walletId, UtxoStatus utxoStatus) => [
    for (final MapEntry(:key, :value) in statuses.entries)
      if (value == utxoStatus) _utxo(key, value),
  ];

  @override
  Future<void> lockUtxo(int walletId, String utxoId) async {
    if (statuses[utxoId] == UtxoStatus.unspent) statuses[utxoId] = UtxoStatus.locked;
  }

  @override
  Future<void> toggleUtxoLockStatus(int walletId, String utxoId) async {
    statuses[utxoId] = statuses[utxoId] == UtxoStatus.locked ? UtxoStatus.unspent : UtxoStatus.locked;
  }
}

class _Wallet extends Fake implements WalletItemBase {
  @override
  int get id => 1;
}
