import 'dart:async';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/payjoin_wallet_status_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_original_broadcaster.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

const _originalHex =
    '0100000001d06050454abde3bdd947312b9f54439acb097608a47b0b36a23d76820a3a4044000000006a4730440220360e6c5348a85270a3b14b84780ad56cd189bd12848b125c488a678f5e0d95be022011e51cfd849e5d005fc5352885a954c756f6073de633545f6045c4ad96ac9be0012102742148dd2f73733ce36202798298e8294b42b5aabf1ba87a9bb9b0167abfb8dfffffffff01277c5d000000000016001424b3e9491f3eadd9862389d98480acf89bdab07800000000';

void main() {
  test('sending a stopped Original marks the wallet it belongs to after the card moves on', () async {
    final original = Transaction.parse(_originalHex);
    final broadcast = Completer<Result<String>>();
    final marked = <int>[];
    final status = PayjoinWalletStatusViewModel(
      walletId: 1,
      sessions: _Sessions(original),
      wallets: _Wallets(),
      originalBroadcaster: PayjoinOriginalBroadcaster(
        broadcast: (_, __) => broadcast.future,
        isOnNode: (_) async => false,
        markInputsOutgoing: (walletId, _) async => marked.add(walletId),
      ),
    );
    addTearDown(status.dispose);

    final sending = status.sendInterruptedOriginal('s');
    status.focus(2);
    broadcast.complete(Result.success(original.transactionHash));

    expect(await sending, isTrue);
    expect(marked, [1]);
  });

  group('sends left to wait', () {
    test('lists a waiting send', () {
      final sessions = _Sessions(Transaction.parse(_originalHex))..pending = ['w'];
      final status = PayjoinWalletStatusViewModel(walletId: 1, sessions: sessions, wallets: _Wallets());
      addTearDown(status.dispose);

      expect(status.sends.map((send) => send.sessionId), ['w']);
      expect(status.sends.single.needsSignature, isFalse);
      expect(status.hasAny, isTrue);
    });

    test('a send with a proposal needs a signature until the receiver stops waiting', () {
      final sessions =
          _Sessions(Transaction.parse(_originalHex))
            ..pending = ['p']
            ..proposalAt['p'] = DateTime.now().subtract(const Duration(minutes: 5));
      final status = PayjoinWalletStatusViewModel(walletId: 1, sessions: sessions, wallets: _Wallets());
      addTearDown(status.dispose);

      final send = status.sends.single;
      expect(send.needsSignature, isTrue);
      expect(send.signRemaining, lessThanOrEqualTo(const Duration(minutes: 10)));
      expect(send.signRemaining, greaterThan(const Duration(minutes: 9)));
      expect(send.canSign, isTrue);

      sessions.proposalAt['p'] = DateTime.now().subtract(const Duration(minutes: 16));
      expect(send.canSign, isFalse);
    });

    test('stop ends the send', () async {
      final sessions = _Sessions(Transaction.parse(_originalHex))..pending = ['w'];
      final status = PayjoinWalletStatusViewModel(walletId: 1, sessions: sessions, wallets: _Wallets());
      addTearDown(status.dispose);

      await status.sends.single.stop();

      expect(sessions.stopped, ['w']);
    });
  });
}

class _Sessions extends ChangeNotifier implements PayjoinSessionManager {
  _Sessions(this.original);

  final Transaction original;

  @override
  List<String> receivesInProgress(int walletId) => const [];

  @override
  List<String> interruptedSends(int walletId) => walletId == 1 ? const ['s'] : const [];

  @override
  Transaction? interruptedOriginal(String sessionId) => original;

  List<String> pending = const [];
  final proposalAt = <String, DateTime>{};
  final stopped = <String>[];

  @override
  List<String> pendingSends(int walletId) => walletId == 1 ? pending : const [];

  @override
  DateTime? sendProposalAt(String sessionId) => proposalAt[sessionId];

  @override
  bool sendNeedsSignature(String sessionId) => proposalAt.containsKey(sessionId);

  @override
  Future<void> stopSend(String sessionId) async => stopped.add(sessionId);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Wallets extends ChangeNotifier implements WalletProvider {
  @override
  List<WalletItemBase> get walletItemList => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
