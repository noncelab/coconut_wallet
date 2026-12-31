import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/services/home/activity_detail_math.dart';
import 'package:coconut_wallet/services/home/hodl_history.dart';
import 'package:coconut_wallet/services/home/hodl_ledger.dart';
import 'package:flutter_test/flutter_test.dart';

const _names = {1: 'A', 2: 'B', 3: 'C'};
final _day = DateTime(2026, 12, 29);

TransactionRecord _tx(String hash, int sats, {int fee = 100, int height = 1, DateTime? date, TransactionType? kind}) =>
    TransactionRecord(
      hash,
      date ?? _day,
      height,
      kind ?? (sats > 0 ? TransactionType.received : TransactionType.sent),
      null,
      sats,
      fee,
      [],
      [],
      100,
      _day,
    );

(HodlLedger, HodlHistory) _history(Map<int, List<TransactionRecord>> records, [List<int> scope = const [1, 2, 3]]) {
  List<ActivityEntry> entries(Iterable<int> ids) => ActivityDetailMath.entries(
    wallets: [for (final id in ids) (id: id, name: _names[id]!)],
    records: records,
    start: DateTime(2026),
    end: DateTime(2027),
  );
  final ledger = HodlLedger(entries(scope), DateTime(2026, 12), DateTime(2027), 100000);
  final history = HodlHistory(ledger, entries(_names.keys), records, _names);
  expect(history.incoming - history.outgoing + history.moved - ledger.fees, ledger.net);
  return (ledger, history);
}

void main() {
  final transfer = {
    1: [_tx('move', -10100)],
    2: [_tx('move', 10000)],
  };

  test('both ends selected: principal cancels and only the sender pays the fee', () {
    final (ledger, history) = _history(transfer);
    expect((history.incoming, history.outgoing, history.moved, ledger.fees), (0, 0, 0, 100));
    expect(history.hasTransfers, isTrue);
    expect(history.transfer(ledger.rows.single), (sender: 'A', receiver: 'B', sats: 10000));
  });

  test('sender only: internal principal leaves the selection, separately from fees', () {
    final (ledger, history) = _history(transfer, [1]);
    expect((history.incoming, history.outgoing, history.moved, ledger.fees), (0, 0, -10000, 100));
    expect(history.hasTransfers, isTrue);
    expect(history.transfer(ledger.rows.single), (sender: 'A', receiver: 'B', sats: 10000));
  });

  test('receiver only: internal principal enters without a fee', () {
    final (ledger, history) = _history(transfer, [2]);
    expect((history.incoming, history.outgoing, history.moved, ledger.fees), (0, 0, 10000, 0));
    expect(history.hasTransfers, isTrue);
    expect(history.transfer(ledger.rows.single), (sender: 'A', receiver: 'B', sats: 10000));
  });

  test('only confirmed scoped movements count, and consolidations remain fees', () {
    final (ledger, history) = _history(
      {
        1: [
          _tx('receive', 8000),
          _tx('pay', -3100),
          _tx('consolidate', -100, kind: TransactionType.self),
          _tx('pending', -2000, height: 0),
          _tx('previous', -2000, date: DateTime(2026, 11)),
        ],
        2: [_tx('pending', 1900, height: 0), _tx('previous', 1900, date: DateTime(2026, 11)), _tx('other', -2000)],
        3: [_tx('other', 1900)],
      },
      [1],
    );
    expect((history.incoming, history.outgoing, history.moved, ledger.fees), (8000, 3000, 0, 200));
    expect(history.hasTransfers, isFalse);
    expect(ledger.rows.map(history.transfer), everyElement(isNull));
  });

  test('multi-recipient payment with external output keeps its external amount in every sender scope', () {
    final batch = {
      1: [_tx('batch', -10100)],
      2: [_tx('batch', 2000)],
      3: [_tx('batch', 3000)],
    };
    for (final (scope, moved) in [
      ([1], -5000),
      ([1, 2], -3000),
      ([1, 2, 3], 0),
    ]) {
      final (ledger, history) = _history(batch, scope);
      expect((history.incoming, history.outgoing, history.moved, ledger.fees), (0, 5000, moved, 100));
      expect(history.transfer(ledger.rows.single), isNull);
    }
    final (ledger, history) = _history(batch, [2, 3]);
    expect((history.incoming, history.outgoing, history.moved, ledger.fees), (0, 0, 5000, 0));
    expect(
      ledger.rows.map(history.transfer),
      unorderedEquals([(sender: 'A', receiver: 'B', sats: 2000), (sender: 'A', receiver: 'C', sats: 3000)]),
    );
  });

  test('one of several recipients in scope cancels only its share of a pure transfer', () {
    final (ledger, history) = _history(
      {
        1: [_tx('split', -10100)],
        2: [_tx('split', 3000)],
        3: [_tx('split', 7000)],
      },
      [1, 2],
    );
    expect((history.incoming, history.outgoing, history.moved, ledger.fees), (0, 0, -7000, 100));
    expect(history.transfer(ledger.rows.single), (sender: 'A', receiver: 'B, C', sats: 10000));
  });

  test('opposite transfers net without offsetting unrelated payments', () {
    final (ledger, history) = _history(
      {
        1: [_tx('in', 9000), _tx('out', -1100), _tx('toB', -6100), _tx('fromB', 2000)],
        2: [_tx('toB', 6000), _tx('fromB', -2100)],
      },
      [1],
    );
    expect((history.incoming, history.outgoing, history.moved, ledger.fees), (9000, 1000, -4000, 200));
    expect(ledger.rows.map(history.transfer).nonNulls, hasLength(2));
  });

  test('an unknown fee is never inferred from the received copy', () {
    final (ledger, history) = _history(
      {
        1: [_tx('move', -10000, fee: 0)],
        2: [_tx('move', 10000)],
      },
      [1],
    );
    expect((history.moved, history.outgoing, ledger.fees, ledger.unknownFee), (-10000, 0, 0, true));
  });
}
