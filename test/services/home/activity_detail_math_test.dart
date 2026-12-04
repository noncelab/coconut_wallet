import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/services/home/activity_detail_math.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 12, 4, 12);
const _wallets = [(id: 1, name: '장기 보관'), (id: 2, name: '생활비')];

TransactionRecord _tx(
  String hash,
  TransactionType type, {
  int amount = 100000,
  int fee = 200,
  double vSize = 100,
  int blockHeight = 10,
  DateTime? at,
  String? memo,
}) =>
    TransactionRecord(hash, at ?? DateTime(2026, 12, 3, 10), blockHeight, type, memo, amount, fee, [], [], vSize, _now);

List<ActivityEntry> _entries(Map<int, List<TransactionRecord>> records, {ActivityDetailPolicy? policy}) =>
    ActivityDetailMath.entries(
      wallets: _wallets,
      records: records,
      start: DateTime(2026, 11, 28),
      end: _now,
      policy: policy ?? ActivityDetailPolicy.current,
    );

void main() {
  group('내 지갑 간 이동', () {
    final records = {
      1: [_tx('aa', TransactionType.sent, amount: 50000), _tx('bb', TransactionType.received)],
      2: [_tx('aa', TransactionType.received, amount: 50000)],
    };

    test('기본 정책: 한 번만 세고 보내기·받기에서 뺀다', () {
      final entries = _entries(records);
      expect(entries.length, 2);
      expect(entries.where((e) => e.kind == ActivityKind.internalTransfer).length, 1);
      final totals = ActivityDetailMath.totals(entries);
      expect(totals.sentCount, 0);
      expect(totals.receivedCount, 1);
      expect(totals.internalCount, 1);
      expect(totals.internalSats, 50000);
    });

    test('정책을 바꾸면 두 번 센다', () {
      final entries = _entries(records, policy: const ActivityDetailPolicy(countInternalTransferOnce: false));
      final totals = ActivityDetailMath.totals(
        entries,
        policy: const ActivityDetailPolicy(countInternalTransferOnce: false),
      );
      expect(entries.length, 3);
      expect(totals.sentCount, 1);
      expect(totals.receivedCount, 2);
      expect(totals.internalCount, 0);
    });

    test('범위 밖 지갑으로 보낸 거래는 일반 보내기다', () {
      final entries = ActivityDetailMath.entries(
        wallets: const [(id: 1, name: '장기 보관')],
        records: {
          1: [_tx('aa', TransactionType.sent)],
        },
        start: DateTime(2026, 11, 28),
        end: _now,
      );
      expect(entries.single.kind, ActivityKind.sent);
    });
  });

  group('미확인 거래', () {
    final records = {
      1: [_tx('p1', TransactionType.sent, blockHeight: 0), _tx('c1', TransactionType.sent, amount: 30000)],
    };

    test('목록에는 먼저 오고 합계에서는 제외한다', () {
      final entries = _entries(records);
      expect(entries.first.isPending, isTrue);
      expect(entries.length, 2);
      final totals = ActivityDetailMath.totals(entries);
      expect(totals.sentCount, 1);
      expect(totals.sentSats, 30000);
    });

    test('정책으로 포함할 수 있다', () {
      const policy = ActivityDetailPolicy(includePendingInTotals: true);
      expect(ActivityDetailMath.totals(_entries(records), policy: policy).sentCount, 2);
    });
  });

  group('수수료', () {
    final records = {
      1: [
        _tx('a', TransactionType.sent, fee: 1000, vSize: 100), // 10 sat/vB
        _tx('b', TransactionType.sent, fee: 300, vSize: 300), // 1 sat/vB
        _tx('c', TransactionType.sent, fee: 0), // 확인 불가
        _tx('d', TransactionType.received, fee: 5000), // 받기는 내가 낸 수수료가 아니다
        _tx('e', TransactionType.self, fee: 200, vSize: 100), // 2 sat/vB
      ],
    };

    test('확인된 수수료만 합하고 확인 불가는 따로 센다', () {
      final totals = ActivityDetailMath.totals(_entries(records));
      expect(totals.feeSats, 1500);
      expect(totals.unknownFeeCount, 1);
    });

    test('평균 수수료율은 수수료 합 ÷ 총 vSize', () {
      expect(ActivityDetailMath.totals(_entries(records)).averageFeeRate, closeTo(1500 / 500, 1e-9));
    });

    test('정책으로 거래별 단순 평균을 쓸 수 있다', () {
      const policy = ActivityDetailPolicy(averageFeeRate: AverageFeeRateMode.meanOfRates);
      expect(
        ActivityDetailMath.totals(_entries(records), policy: policy).averageFeeRate,
        closeTo((10 + 1 + 2) / 3, 1e-9),
      );
    });

    test('수수료를 낸 거래가 없으면 평균 수수료율은 null', () {
      final totals = ActivityDetailMath.totals(
        _entries({
          1: [_tx('d', TransactionType.received)],
        }),
      );
      expect(totals.averageFeeRate, isNull);
      expect(totals.feeSats, 0);
    });
  });

  test('가장 큰 받기·보내기', () {
    final totals = ActivityDetailMath.totals(
      _entries({
        1: [
          _tx('r1', TransactionType.received, amount: 100),
          _tx('r2', TransactionType.received, amount: 900),
          _tx('s1', TransactionType.sent, amount: -300),
          _tx('s2', TransactionType.sent, amount: -200),
        ],
      }),
    );
    expect(totals.largestReceived!.tx.transactionHash, 'r2');
    expect(totals.largestSent!.tx.transactionHash, 's1');
  });

  test('막대 칸은 같은 정책으로 다시 센다', () {
    final structure = [for (var d = 28; d <= 30; d++) HomeDailyActivity(day: DateTime(2026, 11, d))];
    final entries = _entries({
      1: [
        _tx('aa', TransactionType.sent, at: DateTime(2026, 11, 29, 9)),
        _tx('rr', TransactionType.received, at: DateTime(2026, 11, 29, 20)),
        _tx('ss', TransactionType.sent, at: DateTime(2026, 11, 30, 1)),
      ],
      2: [_tx('aa', TransactionType.received, at: DateTime(2026, 11, 29, 9))],
    });
    final bars = ActivityDetailMath.bars(structure, entries);
    expect([for (final bar in bars) (bar.received, bar.sent)], [(0, 0), (1, 0), (0, 1)]);
  });

  test('날짜별 묶음은 순서를 지킨다', () {
    final entries = _entries({
      1: [
        _tx('a', TransactionType.received, at: DateTime(2026, 12, 3, 18)),
        _tx('b', TransactionType.sent, at: DateTime(2026, 12, 3, 10)),
        _tx('c', TransactionType.received, at: DateTime(2026, 12, 1, 9)),
      ],
    });
    final groups = ActivityDetailMath.groupByDay(entries);
    expect([for (final g in groups) (g.day.day, g.entries.length)], [(3, 2), (1, 1)]);
  });

  test('알 수 없는 유형은 건너뛴다', () {
    expect(
      _entries({
        1: [_tx('u', TransactionType.unknown)],
      }),
      isEmpty,
    );
  });
}
