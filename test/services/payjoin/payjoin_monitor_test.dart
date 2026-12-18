import 'dart:typed_data';

import 'package:coconut_wallet/services/payjoin/ohttp_relay_pool.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_receiver.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_persister.dart';
import 'package:convert/convert.dart';
import 'package:flutter_test/flutter_test.dart';

import 'payjoin_monitor_fixture.dart';

void main() {
  late InMemoryPayjoinEventStore store;
  late PayjoinReceiver receiver;

  setUp(() {
    store = InMemoryPayjoinEventStore()..events['r'] = List.of(kMonitorSessionEvents);
    receiver = PayjoinReceiver(
      store: store,
      relays: OhttpRelayPool(['https://relay.example']),
      directoryUrls: ['https://example.com'],
      post: (url, body, contentType) => throw StateError('a monitoring session posts nothing'),
    );
  });

  PayjoinWalletTransaction tx(String txid, String txHex, {required bool confirmed}) =>
      PayjoinWalletTransaction(txid: txid, rawTx: Uint8List.fromList(hex.decode(txHex)), isConfirmed: confirmed);
  final payjoin = tx(kMonitorPayjoinTxid, kMonitorPayjoinTxHex, confirmed: true);
  final original = tx(kMonitorFallbackTxid, kMonitorFallbackTxHex, confirmed: true);
  final payjoinInMempool = tx(kMonitorPayjoinTxid, kMonitorPayjoinTxHex, confirmed: false);
  final originalInMempool = tx(kMonitorFallbackTxid, kMonitorFallbackTxHex, confirmed: false);

  test('the confirmed payjoin in the wallet history closes the session with its txid', () async {
    final wallet = _History([payjoin]);

    final progress = await receiver.step('r', wallet);

    expect(progress, isA<PayjoinReceiveClosed>());
    expect((progress as PayjoinReceiveClosed).payjoinTxid, kMonitorPayjoinTxid);
    expect(store.closed, contains('r'));
    expect(wallet.askedAbout, [kMonitorSessionAddress]);
  });

  test('the confirmed Original in the wallet history closes the session without a payjoin', () async {
    final progress = await receiver.step('r', _History([original]));

    expect(progress, isA<PayjoinReceiveClosed>());
    expect((progress as PayjoinReceiveClosed).payjoinTxid, isNull);
    expect(store.closed, contains('r'));
  });

  test('the payjoin in the mempool leaves the session open until it confirms', () async {
    final seen = await receiver.step('r', _History([payjoinInMempool]));

    expect(seen, isA<PayjoinReceiveSettling>());
    expect((seen as PayjoinReceiveSettling).txid, kMonitorPayjoinTxid);
    expect(seen.isPayjoin, isTrue);
    expect(store.closed, isEmpty);

    final confirmed = await receiver.step('r', _History([payjoin]));

    expect((confirmed as PayjoinReceiveClosed).payjoinTxid, kMonitorPayjoinTxid);
    expect(store.closed, contains('r'));
  });

  test('the Original in the mempool leaves the session open as a non-payjoin', () async {
    final progress = await receiver.step('r', _History([originalInMempool]));

    expect(progress, isA<PayjoinReceiveSettling>());
    expect((progress as PayjoinReceiveSettling).isPayjoin, isFalse);
    expect(store.closed, isEmpty);
  });

  test('a confirmed transaction settles the session over one still in the mempool', () async {
    final progress = await receiver.step('r', _History([payjoinInMempool, original]));

    expect(progress, isA<PayjoinReceiveClosed>());
    expect((progress as PayjoinReceiveClosed).payjoinTxid, isNull);
    expect(store.closed, contains('r'));
  });

  test('the session keeps waiting until either transaction reaches the wallet', () async {
    final progress = await receiver.step('r', _History([]));

    expect(progress, isA<PayjoinReceiveProposalSent>());
    expect(store.closed, isEmpty);
  });

  test('another transaction to the same address leaves the session open', () async {
    final elsewhere = kMonitorFallbackTxHex.replaceFirst('8f27bad1', '00000000');

    final progress = await receiver.step('r', _History([tx('other', elsewhere, confirmed: true)]));

    expect(progress, isA<PayjoinReceiveProposalSent>());
    expect(store.closed, isEmpty);
  });
}

class _History implements PayjoinReceiverWallet {
  _History(this._transactions);

  final List<PayjoinWalletTransaction> _transactions;
  final List<String> askedAbout = [];

  @override
  Future<List<PayjoinWalletTransaction>> transactionsPayingTo(String address) async {
    askedAbout.add(address);
    return _transactions;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}
