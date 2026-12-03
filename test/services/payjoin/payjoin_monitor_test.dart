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

  Uint8List raw(String txHex) => Uint8List.fromList(hex.decode(txHex));

  test('the payjoin in the wallet history closes the session with its txid', () async {
    final wallet = _History([(kMonitorPayjoinTxid, raw(kMonitorPayjoinTxHex))]);

    final progress = await receiver.step('r', wallet);

    expect(progress, isA<PayjoinReceiveClosed>());
    expect((progress as PayjoinReceiveClosed).payjoinTxid, kMonitorPayjoinTxid);
    expect(store.closed, contains('r'));
    expect(wallet.askedAbout, [kMonitorSessionAddress]);
  });

  test('the Original in the wallet history closes the session without a payjoin', () async {
    final progress = await receiver.step('r', _History([(kMonitorFallbackTxid, raw(kMonitorFallbackTxHex))]));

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

    final progress = await receiver.step('r', _History([('other', raw(elsewhere))]));

    expect(progress, isA<PayjoinReceiveProposalSent>());
    expect(store.closed, isEmpty);
  });
}

class _History implements PayjoinReceiverWallet {
  _History(this._transactions);

  final List<(String, Uint8List)> _transactions;
  final List<String> askedAbout = [];

  @override
  Future<List<(String, Uint8List)>> transactionsPayingTo(String address) async {
    askedAbout.add(address);
    return _transactions;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}
