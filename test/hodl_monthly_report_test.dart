import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/services/home/activity_detail_math.dart';
import 'package:coconut_wallet/services/home/hodl_history.dart';
import 'package:coconut_wallet/services/home/hodl_ledger.dart';
import 'package:coconut_wallet/services/home/hodl_monthly_report.dart';
import 'package:flutter_test/flutter_test.dart';

const _names = {1: 'A', 2: 'B', 3: 'C'};
final _today = DateTime(2027, 1, 15);
final _lastClose = DateTime(2026, 12, 31);

TransactionRecord _tx(String hash, int sats, {int fee = 100, DateTime? date, int height = 1, TransactionType? type}) =>
    TransactionRecord(
      hash,
      date ?? _today,
      height,
      type ?? (sats > 0 ? TransactionType.received : TransactionType.sent),
      null,
      sats,
      fee,
      [],
      [],
      100,
      _today,
    );

HodlMonthlyReport _report(
  Map<int, List<TransactionRecord>> records, {
  List<int> scope = const [1, 2, 3],
  int balance = 1000000,
  int? Function(DateTime)? price,
}) {
  List<ActivityEntry> entries(Iterable<int> ids) => ActivityDetailMath.entries(
    wallets: [for (final id in ids) (id: id, name: _names[id]!)],
    records: records,
    start: DateTime(2026),
    end: DateTime(2027, 3),
  );
  final history = entries(scope);
  final allEntries = entries(_names.keys);
  final ledger = HodlLedger(history, DateTime(2027), DateTime(2027, 1, 16), balance);
  final report = HodlMonthlyReport(
    ledger: ledger,
    source: HodlHistory(ledger, allEntries, records, _names),
    history: history,
    allEntries: allEntries,
    price: price ?? (_) => 100000000,
    today: _today,
  );
  expect(report.received - report.sent - report.fees + report.moved, ledger.net);
  return report;
}

void main() {
  test('four months cross the year boundary and include only confirmed external receipts in scope', () {
    final report = _report(
      {
        1: [
          _tx('old', 10000, date: DateTime(2026, 9, 30, 23, 59)),
          _tx('oct', 100, date: DateTime(2026, 10)),
          _tx('own', 4000, date: DateTime(2026, 11)),
          _tx('dec', 103, date: DateTime(2026, 12, 31, 23, 59)),
          _tx('unconfirmed', 9000, height: 0, date: DateTime(2026, 12)),
          _tx('received', 282000, date: DateTime(2027)),
          _tx('sent', -42000, fee: 2000),
          _tx('self', -700, fee: 700, type: TransactionType.self),
          _tx('pending', 8000, height: 0),
          _tx('future', 5000, date: DateTime(2027, 1, 16)),
        ],
        2: [
          _tx('own', -4100, date: DateTime(2026, 11)),
          _tx('other', 12345, date: DateTime(2026, 10)),
          _tx('elsewhere', 5000),
        ],
      },
      scope: [1],
    );
    expect(report.deposits, [100, 0, 103, 282000]);
    expect(report.average, 68);
    expect((report.count, report.received, report.sent, report.fees), (1, 282000, 40000, 2700));
    expect(report.hasMoves, isFalse);
    expect(report.flowKrw, 239300);
  });

  test('a transfer across the scope boundary is signed and its fee is charged only to the sender', () {
    final records = {
      1: [_tx('move', -10100)],
      2: [_tx('move', 10000)],
    };
    for (final (ids, moved, fee) in [
      ([1, 2], 0, 100),
      ([1], -10000, 100),
      ([2], 10000, 0),
    ]) {
      final r = _report(records, scope: ids);
      expect(r.hasMoves, isTrue);
      expect((r.count, r.received, r.sent, r.moved, r.fees), (0, 0, 0, moved, fee));
      expect(r.deposits, [0, 0, 0, 0]);
      expect((r.flowKrw, r.marketKrw, r.totalKrw), (moved - fee, 0, moved - fee));
    }
  });

  test('a mixed payment separates external principal, internal outputs and the fee', () {
    final records = {
      1: [_tx('batch', -10100)],
      2: [_tx('batch', 2000)],
      3: [_tx('batch', 3000)],
    };
    for (final (ids, moved, sent, fee) in [
      ([1], -5000, 5000, 100),
      ([1, 2], -3000, 5000, 100),
      ([1, 2, 3], 0, 5000, 100),
      ([2, 3], 5000, 0, 0),
    ]) {
      final r = _report(records, scope: ids);
      expect(r.hasMoves, isTrue);
      expect((r.count, r.received, r.moved, r.sent, r.fees), (0, 0, moved, sent, fee));
      expect(r.flowKrw, moved - sent - fee);
    }
  });

  test('each transaction rounds independently at its local daily price before summing', () {
    final quotes = {
      _lastClose: 100000000,
      DateTime(2027, 1, 4): 60000000,
      DateTime(2027, 1, 7): 40000000,
      _today: 200000000,
    };
    final report = _report(
      {
        1: [
          _tx('a', 1, date: DateTime(2027, 1, 4, 8)),
          _tx('b', 1, date: DateTime(2027, 1, 4, 17)),
          _tx('c', -4, fee: 1, date: DateTime(2027, 1, 7, 9)),
        ],
      },
      balance: 98,
      price: (date) => quotes[date],
    );
    expect(report.count, 2);
    expect(report.flowKrw, 0); // +0.6, +0.6, -1.6 → +1, +1, -2
    expect(report.totalKrw, 96); // opening 100 sats, closing 98 sats
    expect(report.marketKrw, 96);
  });

  test('both closing values round to won before their difference is taken', () {
    final report = _report({}, balance: 1, price: (date) => date == _lastClose ? 49000000 : 51000000);
    expect((report.flowKrw, report.marketKrw, report.totalKrw), (0, 1, 1));
  });

  test('missing or invalid prices suppress only the components that depend on them', () {
    final day = DateTime(2027, 1, 10);
    final rows = {
      1: [_tx('in', 10, date: day)],
    };
    for (final invalid in [null, 0, -1]) {
      for (final missing in [_lastClose, _today]) {
        final r = _report(rows, price: (date) => date == missing ? invalid : 200000000);
        expect((r.flowKrw, r.marketKrw, r.totalKrw), (20, null, null));
      }
      final r = _report(rows, price: (date) => date == day ? invalid : 200000000);
      expect((r.flowKrw, r.marketKrw, r.totalKrw), (null, null, 20));
    }
    final empty = _report({}, price: (_) => null);
    expect((empty.flowKrw, empty.marketKrw, empty.totalKrw), (0, null, null));
    expect(empty.deposits, [0, 0, 0, 0]);
    expect(empty.average, 0);
  });

  test('supply-scale values preserve single-won precision beyond 64-bit products and double precision', () {
    const sats = 2099999999999999;
    final r = _report(
      {
        1: [_tx('large', sats, date: DateTime(2027, 1, 2))],
      },
      balance: sats,
      price: (date) => date == _today ? 1000000003 : 1000000001,
    );
    expect(r.flowKrw, 21000000020999990);
    expect(r.totalKrw, 21000000062999990);
    expect(r.marketKrw, 42000000);
  });

  test('large valuations are subtracted before converting the result to an int', () {
    final r = _report(
      {
        1: [_tx('small', 1)],
      },
      balance: 2100000000000000,
      price: (_) => 1000000000000,
    );
    expect((r.flowKrw, r.marketKrw, r.totalKrw), (10000, 0, 10000));
  });
}
