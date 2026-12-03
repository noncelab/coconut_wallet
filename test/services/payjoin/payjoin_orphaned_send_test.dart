import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/repository/realm/payjoin_session_repository.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_send_attempt.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_sender.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../repository/realm/test_realm_manager.dart';

const _originalHex =
    '0100000001d06050454abde3bdd947312b9f54439acb097608a47b0b36a23d76820a3a4044000000006a4730440220360e6c5348a85270a3b14b84780ad56cd189bd12848b125c488a678f5e0d95be022011e51cfd849e5d005fc5352885a954c756f6073de633545f6045c4ad96ac9be0012102742148dd2f73733ce36202798298e8294b42b5aabf1ba87a9bb9b0167abfb8dfffffffff01277c5d000000000016001424b3e9491f3eadd9862389d98480acf89bdab07800000000';

void main() {
  late TestRealmManager realmManager;
  late PayjoinSessionRepository repository;
  final now = DateTime.now();
  final originalInputs = {
    for (final input in Transaction.parse(_originalHex).inputs) '${input.transactionHash}${input.index}',
  };

  setUp(() {
    realmManager = TestRealmManager();
    repository = PayjoinSessionRepository(realmManager);
  });

  tearDown(() => realmManager.dispose());

  void openSend(String id, {int walletId = 1}) {
    repository.create(id: id, walletId: walletId, role: PayjoinRole.send);
    repository.writeValue(id, PayjoinSendValues.originalTx, _originalHex);
  }

  String? interrupted({int walletId = 1, DateTime? at, Set<String>? spendable}) =>
      interruptedPayjoinSend(repository, walletId, now: at ?? now, spendableUtxoIds: spendable ?? originalInputs);

  test('a send left open by a closed app is closed without sending its Original', () {
    openSend('s');
    repository.create(id: 'r', walletId: 1, role: PayjoinRole.receive);
    final sender = _RecordingSender();

    closeOrphanedPayjoinSends(repository, sender, now: now);

    expect(sender.cancelled, ['s']);
    expect(repository.find('s')!.isClosed, isTrue);
    expect(repository.find('r')!.isClosed, isFalse);
  });

  test('a send closed after restart is shown while the receiver can still send its Original', () {
    openSend('s');
    closeOrphanedPayjoinSends(repository, _RecordingSender(), now: now);

    expect(interrupted(), 's');
    expect(interrupted(walletId: 2), isNull);
  });

  test('a send closed by the sender on screen is not shown', () {
    openSend('s');
    repository.markClosed('s');

    expect(interrupted(), isNull);
  });

  test('an interrupted send is not shown once a coin of its Original is spent', () {
    openSend('s');
    closeOrphanedPayjoinSends(repository, _RecordingSender(), now: now);

    expect(interrupted(spendable: {}), isNull);
  });

  test('an interrupted send is not shown once dismissed or past the session expiry', () {
    openSend('s');
    closeOrphanedPayjoinSends(repository, _RecordingSender(), now: now);

    expect(interrupted(at: now.add(const Duration(hours: 25))), isNull);
    repository.writeValue('s', PayjoinSendValues.noticeDismissedAt, now.toIso8601String());
    expect(interrupted(), isNull);
  });
}

class _RecordingSender implements PayjoinSender {
  final cancelled = <String>[];

  @override
  void cancel(String sessionId) => cancelled.add(sessionId);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
