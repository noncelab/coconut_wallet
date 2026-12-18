import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/wallet/transaction_address.dart';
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
  List<TransactionAddress> outputs = const [],
}) => TransactionRecord(
  hash,
  at ?? DateTime(2026, 12, 3, 10),
  blockHeight,
  type,
  memo,
  amount,
  fee,
  [],
  outputs,
  vSize,
  _now,
);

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

    test('크기를 모르는 거래는 낸 수수료에만 포함하고 가중 평균에서는 제외한다', () {
      final totals = ActivityDetailMath.totals(
        _entries({
          1: [
            _tx('known', TransactionType.sent, fee: 300, vSize: 100),
            _tx('missing', TransactionType.sent, fee: 900, vSize: 0),
          ],
        }),
      );
      expect(totals.feeSats, 1200);
      expect(totals.averageFeeRate, 3);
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

  group('QI-009 정리 금액', () {
    // 실제 생성 규칙: self 거래의 amount는 -fee, 출력은 전부 내 지갑이다.
    TransactionRecord selfTx({int fee = 240, int volume = 3000000}) => _tx(
      'self1',
      TransactionType.self,
      amount: -fee,
      fee: fee,
      outputs: [TransactionAddress('a1', volume - 1000000), TransactionAddress('a2', 1000000)],
    );

    test('정리 금액은 출력 합이고 낸 수수료와 구분된다', () {
      final totals = ActivityDetailMath.totals(
        _entries({
          1: [selfTx()],
        }),
      );
      expect(totals.organizedCount, 1);
      expect(totals.organizedSats, 3000000);
      expect(totals.feeSats, 240);
    });

    test('항목 금액도 수수료가 아니다', () {
      final entry =
          _entries({
            1: [selfTx()],
          }).single;
      expect(entry.sats, 3000000);
      expect(entry.tx.fee, 240);
    });
  });

  group('PR808 외부 수신자가 섞인 배치 거래', () {
    // 지갑 1 입력 1 BTC → 지갑 2 0.1 / 외부 0.2 / 지갑 1 거스름돈 0.699 / 수수료 0.001
    final mixed = {
      1: [_tx('batch', TransactionType.sent, amount: -30100000, fee: 100000)],
      2: [_tx('batch', TransactionType.received, amount: 10000000, fee: 100000)],
    };

    test('외부 지급이 있으면 보내기 한 번, 금액은 일반 보내기와 같은 기준(수수료 포함)으로 내 지갑에 간 몫만 뺀 값이다', () {
      final entries = _entries(mixed);
      expect(entries.length, 1);
      final totals = ActivityDetailMath.totals(entries);
      expect(totals.sentCount, 1);
      expect(totals.internalCount, 0);
      // 보낸 거래의 amount는 수수료가 이미 들어 있다(-0.301). 내 지갑 몫 0.1을 빼면 외부 0.2 + 수수료 0.001
      expect(totals.sentSats, 20100000);
      expect(totals.receivedCount, 0);
      expect(totals.feeSats, 100000);
    });

    test('순수 내부 이동(외부 지급 없음)은 계속 내 지갑 간 이동이다', () {
      final entries = _entries({
        1: [_tx('pure', TransactionType.sent, amount: -10100000, fee: 100000)],
        2: [_tx('pure', TransactionType.received, amount: 10000000, fee: 100000)],
      });
      final totals = ActivityDetailMath.totals(entries);
      expect(totals.sentCount, 0);
      expect(totals.internalCount, 1);
      expect(totals.internalSats, 10100000);
    });

    test('받은 지갑이 범위 밖이면(필터) 기존처럼 일반 보내기다', () {
      final entries = ActivityDetailMath.entries(
        wallets: const [(id: 1, name: '장기 보관')],
        records: mixed,
        start: DateTime(2026, 11, 28),
        end: _now,
      );
      final totals = ActivityDetailMath.totals(entries);
      expect(totals.sentCount, 1);
      expect(totals.sentSats, 30100000);
      expect(totals.internalCount, 0);
    });

    test('같은 0.2 BTC 외부 지급은 단독이든 섞였든 같은 기준(수수료 포함)으로 센다', () {
      final alone = _entries({
        1: [_tx('alone', TransactionType.sent, amount: -20100000, fee: 100000)],
      });
      final aloneSats = ActivityDetailMath.totals(alone).sentSats;
      final mixedSats = ActivityDetailMath.totals(_entries(mixed)).sentSats;
      expect(aloneSats, 20100000);
      expect(mixedSats, aloneSats);
    });
  });

  group('QI-010 같은 hash 중복', () {
    final records = {
      1: [_tx('shared', TransactionType.sent, fee: 200, amount: -40000)],
      2: [_tx('shared', TransactionType.sent, fee: 200, amount: -60000)],
      3: [_tx('shared', TransactionType.received, fee: 200, amount: 90000)],
    };
    const threeWallets = [(id: 1, name: 'A'), (id: 2, name: 'B'), (id: 3, name: 'C')];

    List<ActivityEntry> entriesOf(Map<int, List<TransactionRecord>> r) =>
        ActivityDetailMath.entries(wallets: threeWallets, records: r, start: DateTime(2026, 11, 28), end: _now);

    test('보낸 사본이 둘이고 받은 지갑이 있어도 이동 한 번, 수수료 한 번', () {
      final entries = entriesOf(records);
      expect(entries.length, 1);
      final totals = ActivityDetailMath.totals(entries);
      expect(totals.internalCount, 1);
      expect(totals.sentCount, 0);
      expect(totals.receivedCount, 0);
      expect(totals.feeSats, 200);
    });

    test('범위 안에 받은 지갑이 없으면 보내기 한 번, 수수료 한 번', () {
      final entries = entriesOf({1: records[1]!, 2: records[2]!});
      final totals = ActivityDetailMath.totals(entries);
      expect(entries.length, 1);
      expect(totals.sentCount, 1);
      expect(totals.feeSats, 200);
    });
  });

  group('QI-011 현지 시간 기준', () {
    // 저장된 timestamp는 UTC일 수 있다.
    final utc = DateTime.utc(2026, 11, 30, 16, 30);

    test('날짜 묶음은 현지 날짜다', () {
      final local = utc.toLocal();
      expect(ActivityDetailMath.dayOf(utc), DateTime(local.year, local.month, local.day));
      final entries = ActivityDetailMath.entries(
        wallets: _wallets,
        records: {
          1: [_tx('u1', TransactionType.received, at: utc)],
        },
        start: DateTime(2026, 11, 1),
        end: _now,
      );
      expect(ActivityDetailMath.groupByDay(entries).single.day, DateTime(local.year, local.month, local.day));
      expect(entries.single.time.isUtc, isFalse);
      // 한국 시간대(UTC+9)면 12월 1일 01:30이다.
      if (local.timeZoneOffset == const Duration(hours: 9)) {
        expect(ActivityDetailMath.dayOf(utc), DateTime(2026, 12, 1));
        expect((entries.single.time.hour, entries.single.time.minute), (1, 30));
      }
    });

    test('막대 분류도 현지 날짜 기준이다', () {
      final local = utc.toLocal();
      final localDay = DateTime(local.year, local.month, local.day);
      final structure = [
        HomeDailyActivity(day: localDay.subtract(const Duration(days: 1))),
        HomeDailyActivity(day: localDay),
      ];
      final entries = ActivityDetailMath.entries(
        wallets: _wallets,
        records: {
          1: [_tx('u1', TransactionType.received, at: utc)],
        },
        start: DateTime(2026, 11, 1),
        end: _now,
      );
      expect(ActivityDetailMath.barIndexOf(structure, entries.single.time), 1);
    });
  });

  group('QI-015 정리 금액을 복원할 수 없는 거래', () {
    test('출력 정보가 비어 있는 정리는 횟수는 세고 금액은 확인 불가로 둔다', () {
      final entries = _entries({
        1: [
          _tx('old', TransactionType.self, amount: -240, fee: 240), // 출력 없음
          _tx('new', TransactionType.self, amount: -240, fee: 240, outputs: [TransactionAddress('a1', 500000)]),
        ],
      });
      expect(entries.firstWhere((e) => e.tx.transactionHash == 'old').isAmountUnknown, isTrue);
      expect(entries.firstWhere((e) => e.tx.transactionHash == 'new').isAmountUnknown, isFalse);
      final totals = ActivityDetailMath.totals(entries);
      expect(totals.organizedCount, 2);
      expect(totals.organizedUnknownCount, 1);
      expect(totals.organizedSats, 500000, reason: '알 수 없는 거래는 금액 합계에서 빠진다');
      expect(totals.feeSats, 480, reason: '수수료는 그대로 센다');
    });

    test('다른 유형은 출력이 비어 있어도 영향이 없다', () {
      final totals = ActivityDetailMath.totals(
        _entries({
          1: [_tx('s', TransactionType.sent, amount: -1000), _tx('r', TransactionType.received, amount: 1000)],
        }),
      );
      expect(totals.organizedUnknownCount, 0);
      expect(totals.sentSats, 1000);
      expect(totals.receivedSats, 1000);
    });
  });
}
