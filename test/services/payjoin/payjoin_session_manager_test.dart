import 'dart:async';

import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/payjoin_session_repository.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_send_attempt.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../repository/realm/test_realm_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the first sync leaves only the sends open before the app started to wait in the background', () async {
    final realmManager = TestRealmManager();
    addTearDown(realmManager.dispose);
    final repository = PayjoinSessionRepository(realmManager);
    final node = _Node();
    addTearDown(node.close);

    repository.create(id: 'before', walletId: 1, role: PayjoinRole.send);
    final manager = PayjoinSessionManager(sessions: repository, wallets: _Wallets(), node: node);
    addTearDown(manager.dispose);
    repository.create(id: 'live', walletId: 1, role: PayjoinRole.send);

    node.emit(NodeSyncState.completed);
    await Future<void>.delayed(Duration.zero);

    expect(repository.readValue('before', PayjoinSendValues.detachedAt), isNotNull);
    expect(repository.readValue('before', PayjoinSendValues.interruptedAt), isNull);
    expect(repository.find('live')!.isClosed, isFalse);
    expect(repository.readValue('live', PayjoinSendValues.detachedAt), isNull);
    expect(repository.readValue('live', PayjoinSendValues.interruptedAt), isNull);
  });

  test('a signed proposal that cannot be submitted fails for the signer', () async {
    final realmManager = TestRealmManager();
    addTearDown(realmManager.dispose);
    final repository = PayjoinSessionRepository(realmManager);
    final node = _Node();
    addTearDown(node.close);
    final manager = PayjoinSessionManager(sessions: repository, wallets: _Wallets(), node: node);
    addTearDown(manager.dispose);
    repository.create(id: 'r', walletId: 1, role: PayjoinRole.receive);

    await expectLater(manager.submitSignedProposal('r', 'signed'), throwsA(anything));
    expect(manager.receiveError('r'), isNotNull);
  });
}

class _Node extends Fake implements NodeProvider {
  final _states = StreamController<NodeSyncState>.broadcast();

  @override
  Stream<NodeSyncState> get syncStateStream => _states.stream;

  void emit(NodeSyncState state) => _states.add(state);

  Future<void> close() => _states.close();
}

class _Wallets extends Fake implements WalletProvider {
  @override
  List<WalletItemBase> get walletItemList => const [];
}
