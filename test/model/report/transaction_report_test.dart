import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/report/transaction_report.dart';
import 'package:coconut_wallet/model/wallet/transaction_address.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:flutter_test/flutter_test.dart';

import 'report_fixtures.dart';

void main() {
  test('받은 양, 보낸 양, 수수료, 순변화: 지갑 사이 이동은 한 줄로 합치고 흐름에서 뺀다', () {
    final report = buildReport();

    expect(report.rows.map((r) => r.txid), ['a1', 'a2', 'a3', 'x', 'a5', 'a6']);
    expect(report.rows.map((r) => r.type), [
      ReportRowType.received,
      ReportRowType.sent,
      ReportRowType.internal,
      ReportRowType.internal,
      ReportRowType.received,
      ReportRowType.received,
    ]);
    final moved = report.rows[3];
    expect(moved.walletLabel, '일상용 → 금고');
    // 금액은 고른 지갑 전체의 실제 변화(−수수료), 옮긴 양은 따로 적는다
    expect(moved.amount, -150);
    expect(moved.moved, 400000);
    expect(report.rows[2].moved, isNull, reason: '지갑 하나 안의 이동은 지갑 사이에 옮긴 양이 없다');
    expect(moved.fee, 150);
    expect(moved.address, mineB);

    expect(report.received, 1550000);
    expect(report.sent, 300000);
    expect(report.fees, 141 + 200 + 150);
    // 순변화는 기간 안 모든 거래 금액의 합과 같다
    expect(report.net, 1000000 - 300141 - 200 - 400150 + 500000 + 50000 + 400000);
    expect(report.startHoldings, 100000);
    expect(report.endHoldings, report.startHoldings + report.net);
  });

  test('당시 가치는 P1 규칙을 따른다: 승인 대기와 오늘(UTC) 거래, 종가가 없는 날은 비운다', () {
    final report = buildReport();
    final byTxid = {for (final r in report.rows) r.txid: r};
    expect(byTxid['a1']!.valueAtTime, 1000000);
    // 보내기는 수수료를 포함한 금액
    expect(byTxid['a2']!.valueAtTime, 300141);
    expect(byTxid['a5']!.valueAtTime, isNull, reason: '오늘(UTC) 거래는 종가가 아직 없다');
    expect(byTxid['a6']!.valueAtTime, isNull, reason: '승인 대기');
    expect(report.missingValueCount, 2);
    expect(report.receivedValue, 1000000);
    expect(report.sentValue, 300000);
    expect(report.feeValue, 491);

    final none = buildReport(closeOn: (_, _) => null);
    expect(none.rows.every((r) => r.valueAtTime == null), isTrue);
    expect(none.receivedValue, isNull);
    expect(none.missingValueCount, none.rows.length);
  });

  test('블록 시각이 확실하지 않은 거래는 당시 가치를 내지 않는다', () {
    final wallet = ReportWalletInput(
      id: 1,
      name: 'w',
      kind: 'k',
      transactions: [
        reportTx('ok', DateTime(2026, 1, 10, 9), TransactionType.received, 1000),
        reportTx('first-seen', DateTime(2026, 1, 11, 9), TransactionType.received, 1000, verified: false),
      ],
    );
    final report = buildReport(wallets: [wallet]);
    expect(report.rows.map((r) => r.valueAtTime), [1000, null]);
    expect(report.missingValueCount, 1);
  });

  test('조회에는 통화와 UTC 날 번호만 넘긴다', () {
    final asked = <(FiatCode, int)>[];
    buildReport(
      fiat: FiatCode.USD,
      closeOn: (fiat, day) {
        asked.add((fiat, day));
        return null;
      },
    );
    expect(asked, isNotEmpty);
    expect(asked.every((a) => a.$1 == FiatCode.USD), isTrue);
    expect(asked.map((a) => a.$2), contains(utcDay(DateTime(2026, 1, 10, 9))));
    expect(asked.every((a) => a.$2 < utcDay(reportNow)), isTrue, reason: '오늘은 묻지 않는다');
  });

  test('등락률: 단가끼리 계산해 0에서 먼 쪽으로 정수 반올림', () {
    expect(TransactionReport.changePercent(100, 121), BigInt.from(21));
    expect(TransactionReport.changePercent(1000, 1004), BigInt.zero);
    expect(TransactionReport.changePercent(1000, 1005), BigInt.one);
    expect(TransactionReport.changePercent(1000, 995), -BigInt.one);
    expect(TransactionReport.changePercent(null, 995), isNull);
    expect(TransactionReport.changePercent(1000, null), isNull);
  });

  test('월별 흐름과 보유량 추이', () {
    final report = buildReport();
    expect(report.buckets.length, 12);
    expect(report.bucketMonths, 1);
    expect(report.buckets.map((b) => b.end.month), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]);
    expect(report.buckets.last.end, DateTime(2026, 12, 7), reason: '끝은 오늘을 넘지 않는다');
    expect(report.buckets.map((b) => b.inflow), [1000000, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 550000]);
    expect(report.buckets.map((b) => b.outflow), [0, 300141, 200, 150, 0, 0, 0, 0, 0, 0, 0, 0]);
    expect(report.buckets.take(4).map((b) => b.holdings), [1100000, 799859, 799659, 799509]);
    expect(report.buckets.last.holdings, report.endHoldings);
    // 지난 달은 그날 종가, 오늘이 든 달은 현재가
    expect(report.buckets.first.value, 1100000);
    expect(report.buckets.last.value, TransactionReport.fiatValue(report.endHoldings, 200000000, FiatCode.KRW));
    expect(report.currentValue, report.buckets.last.value);
  });

  test('기간 필터: 작년, 직접, 전체(12칸을 넘으면 달을 묶는다)', () {
    final lastYear = buildReport(kind: ReportPeriodKind.lastYear);
    expect(lastYear.rows.map((r) => r.txid), ['b1']);
    expect(lastYear.start, DateTime(2025));
    expect(lastYear.end, DateTime(2025, 12, 31));
    expect(lastYear.startHoldings, 0);
    expect(lastYear.endHoldings, 100000);

    final custom = buildReport(
      kind: ReportPeriodKind.custom,
      customStart: DateTime(2026, 2),
      customEnd: DateTime(2026, 4, 2),
    );
    expect(custom.rows.map((r) => r.txid), ['a2', 'a3', 'x'], reason: '끝 날짜의 거래도 들어간다');
    expect(custom.buckets.length, 3);
    expect(custom.startHoldings, 1100000);

    final all = buildReport(kind: ReportPeriodKind.all);
    expect(all.start, DateTime(2025, 6));
    expect(all.rows.length, 7);
    expect(all.bucketMonths, 2);
    expect(all.buckets.length, lessThanOrEqualTo(12));
    expect(all.buckets.fold<int>(0, (sum, b) => sum + b.inflow), all.received);
    expect(all.startHoldings, 0);
  });

  test('지갑 필터와 지갑별 합계', () {
    final wallets = reportWallets();
    final onlyA = buildReport(wallets: [wallets.first]);
    // 지갑 하나만 보면 금고로 옮긴 것도 보내기다
    expect(onlyA.rows.firstWhere((r) => r.txid == 'x').type, ReportRowType.sent);
    expect(onlyA.sent, 700000);
    expect(onlyA.walletNames, ['일상용']);
    expect(onlyA.endHoldings, 849509);

    final both = buildReport();
    expect(both.wallets.map((w) => w.name), ['일상용', '금고']);
    expect(both.wallets.map((w) => w.endHoldings), [849509, 500000]);
    expect(both.wallets.map((w) => w.startHoldings), [0, 100000]);
    expect(both.wallets.fold<int>(0, (sum, w) => sum + w.endHoldings), both.endHoldings);
    expect(both.wallets.first.trend.length, both.buckets.length);
    expect(both.wallets.first.value, TransactionReport.fiatValue(849509, 200000000, FiatCode.KRW));
  });

  test('UTXO 개요: 크기, 나이, 태그', () {
    final wallet = buildReport().wallets.first;
    expect(wallet.utxoCount, 4);
    expect(wallet.bySize, [1, 1, 1, 1]);
    expect(wallet.byAge, [1, 1, 1, 1]);
    expect(wallet.byTag.map((g) => (g.label, g.count)), [('모으기', 2), ('생활비', 1)]);
    expect(wallet.untaggedCount, 2);
  });

  test('거래가 없어도 만들 수 있다', () {
    final empty = buildReport(wallets: const []);
    expect(empty.rows, isEmpty);
    expect(empty.buckets, isNotEmpty);
    expect(empty.net, 0);
  });

  group('리뷰 반영', () {
    ReportWalletInput wallet(int id, String name, List<TransactionRecord> txs, {String? accountKey}) =>
        ReportWalletInput(id: id, name: name, kind: 'k', transactions: txs, accountKey: accountKey);

    test('계정이 다른 두 지갑이 같은 거래에서 각각 받으면 둘 다 센다', () {
      List<TransactionRecord> txs() => [reportTx('r', DateTime(2026, 1, 10, 9), TransactionType.received, 100000000)];
      final separate = buildReport(wallets: [wallet(1, 'A', txs()), wallet(2, 'B', txs())]);
      expect(separate.received, 200000000);
      expect(separate.rows.length, 2);
    });

    test('같은 계정의 두 지갑은 txid로 맞춰 한 번만 세고, 지갑 순서와 동기화 순서에 상관없다', () {
      // 핫월렛은 두 건을 다 받았고, 보기 전용 지갑은 아직 첫 건만 동기화했다
      ReportWalletInput hot() => ReportWalletInput(
        id: 1,
        name: '핫',
        kind: '핫월렛',
        accountKey: 'same',
        tagsByTxid: const {
          'r1': ['모으기'],
        },
        transactions: [
          reportTx('r1', DateTime(2026, 1, 10, 9), TransactionType.received, 1000000, memo: '월급'),
          reportTx('r2', DateTime(2026, 2, 10, 9), TransactionType.received, 300000),
        ],
      );
      ReportWalletInput watch() => ReportWalletInput(
        id: 2,
        name: '보기',
        kind: '보기 전용',
        accountKey: 'same',
        tagsByTxid: const {
          'r1': ['생활비'],
        },
        transactions: [
          reportTx('r1', DateTime(2026, 1, 10, 9), TransactionType.received, 1000000, memo: '급여 입금', verified: false),
        ],
      );
      for (final wallets in [
        [hot(), watch()],
        [watch(), hot()],
      ]) {
        final report = buildReport(wallets: wallets);
        expect(report.rows.map((r) => r.txid), ['r1', 'r2']);
        expect(report.received, 1300000);
        expect(report.endHoldings, 1300000);
        expect(report.wallets.single.name, '핫 / 보기');
        expect(report.wallets.single.endHoldings, 1300000);
        // 두 지갑의 메모와 태그를 모두 남긴다
        expect(report.rows.first.memo, '핫: 월급 / 보기: 급여 입금');
        expect(report.rows.first.tags.toSet(), {'모으기', '생활비'});
        expect(report.rows.first.walletIds, [1, 2]);
        // 블록 시각이 확인된 쪽의 기록으로 당시 가치를 낸다
        expect(report.rows.first.valueAtTime, 1000000);
      }
    });

    test('이름이 같은 핫월렛과 보기 전용 지갑의 메모도 둘 다 남고, 지갑 종류로 가른다', () {
      ReportWalletInput member(int id, String kind, String memo) => ReportWalletInput(
        id: id,
        name: '생활비',
        kind: kind,
        accountKey: 'same',
        transactions: [reportTx('r', DateTime(2026, 1, 10, 9), TransactionType.received, 1000000, memo: memo)],
      );
      final hot = member(1, '핫월렛', '급여 정산'), watch = member(2, '보기 전용', '개인 기록');
      for (final wallets in [
        [hot, watch],
        [watch, hot],
      ]) {
        expect(buildReport(wallets: wallets).rows.single.memo, '생활비 (핫월렛): 급여 정산 / 생활비 (보기 전용): 개인 기록');
      }
      // 계정이 다른 동명 지갑 사이의 이동도 메모를 덮지 않는다
      final moved = buildReport(
        wallets: [
          wallet(1, '생활비', [
            reportTx('m', DateTime(2026, 1, 5, 9), TransactionType.sent, -400150, fee: 150, memo: '보냄'),
          ]),
          wallet(2, '생활비', [reportTx('m', DateTime(2026, 1, 5, 9), TransactionType.received, 400000, memo: '받음')]),
        ],
      );
      expect(moved.rows.single.memo, '생활비: 보냄 / 생활비: 받음');
    });

    test('합친 같은 계정의 주소는 합친 지갑 모두에게 묻는다(한쪽만 그 주소까지 동기화한 경우)', () {
      List<TransactionRecord> txs() => [
        reportTx(
          'in',
          DateTime(2026, 1, 10, 9),
          TransactionType.received,
          1000000,
          outputs: [TransactionAddress('mine-receive', 1000000), TransactionAddress('sender-change', 5)],
        ),
        reportTx(
          'out',
          DateTime(2026, 2, 10, 9),
          TransactionType.sent,
          -300141,
          fee: 141,
          outputs: [TransactionAddress('recipient', 300000), TransactionAddress('mine-change', 699859)],
        ),
      ];
      final asked = <int>[];
      // 낮은 id 지갑은 아직 주소를 모르고, 동기화가 앞선 지갑 2만 받기·거스름 주소를 안다
      final report = TransactionReport.build(
        wallets: [
          ReportWalletInput(id: 1, name: '핫', kind: 'k', accountKey: 'same', transactions: txs()),
          ReportWalletInput(id: 2, name: '보기', kind: 'k', accountKey: 'same', transactions: txs()),
        ],
        period: ReportPeriod.of(ReportPeriodKind.thisYear, reportNow),
        fiat: FiatCode.KRW,
        now: reportNow,
        currentPrice: null,
        closeOn: flatClose,
        ownedAddresses: (walletId, addresses) {
          asked.add(walletId);
          return walletId == 2 ? addresses.intersection({'mine-receive', 'mine-change'}) : {};
        },
      );
      expect(asked.toSet(), {1, 2});
      expect(report.rows.map((r) => r.address), ['mine-receive', 'recipient']);
    });

    test('합친 같은 계정의 UTXO 개요에는 이미 쓴 출력과 그 태그가 나오지 않는다', () {
      final deposit = reportTx('in', DateTime(2026, 1, 10, 9), TransactionType.received, 1000000);
      // 앞선 지갑: 전액을 보냈고 남은 UTXO가 없다
      final ahead = ReportWalletInput(
        id: 2,
        name: '보기',
        kind: 'k',
        accountKey: 'same',
        transactions: [
          deposit,
          reportTx('out', DateTime(2026, 2, 10, 9), TransactionType.sent, -1000000, fee: 141, blockHeight: 800100),
        ],
      );
      // 뒤처진 지갑: 보내기 전 상태라 그 출력을 아직 UTXO로 들고 있다
      final behind = ReportWalletInput(
        id: 1,
        name: '핫',
        kind: 'k',
        accountKey: 'same',
        transactions: [deposit],
        utxos: [
          ReportUtxo(amount: 1000000, time: DateTime(2026, 1, 10, 9), tags: const ['모으기']),
        ],
      );
      for (final wallets in [
        [behind, ahead],
        [ahead, behind],
      ]) {
        final section = buildReport(wallets: wallets).wallets.single;
        expect(section.endHoldings, 0);
        expect(section.utxoCount, 0);
        expect(section.byTag, isEmpty);
        expect(section.bySize, [0, 0, 0, 0]);
      }
    });

    test('같은 계정의 UTXO 목록이 엇갈리면 합친 거래 기록의 잔액과 합이 맞는 지갑의 목록을 쓴다', () {
      final deposit = reportTx('in', DateTime(2026, 1, 10, 9), TransactionType.received, 1000000);
      final utxo = ReportUtxo(amount: 1000000, time: DateTime(2026, 1, 10, 9), tags: const ['보관']);
      // 한쪽 UTXO 조회가 실패해(또는 아직 안 끝나) 빈 목록이 남은 경우
      final empty = ReportWalletInput(id: 1, name: '핫', kind: 'k', accountKey: 'same', transactions: [deposit]);
      final filled = ReportWalletInput(
        id: 2,
        name: '보기',
        kind: 'k',
        accountKey: 'same',
        transactions: [deposit],
        utxos: [utxo],
      );
      // 확정된 지출을 한쪽만 아직 승인 대기로 보고, 쓴 출력을 UTXO로 들고 있는 경우
      final later = reportTx('in2', DateTime(2026, 3, 1, 9), TransactionType.received, 200000, blockHeight: 800002);
      final change = ReportUtxo(amount: 200000, time: DateTime(2026, 3, 1, 9));
      ReportWalletInput spent(int id, {required int spendHeight, required List<ReportUtxo> utxos}) => ReportWalletInput(
        id: id,
        name: '$id',
        kind: 'k',
        accountKey: 'same',
        transactions: [
          deposit,
          reportTx('out', DateTime(2026, 2, 10, 9), TransactionType.sent, -1000000, fee: 141, blockHeight: spendHeight),
          later,
        ],
        utxos: utxos,
      );
      // 지출을 승인 대기로 보는 지갑은 그 출력을 '출금 중'으로 들고 있다
      final outgoing = ReportUtxo(amount: 1000000, time: DateTime(2026, 1, 10, 9), tags: const ['보관'], spentBy: 'out');
      final stale = spent(1, spendHeight: 0, utxos: [outgoing, change]);
      final fresh = spent(2, spendHeight: 800001, utxos: [change]);
      for (final (wallets, holdings) in [
        ([empty, filled], 1000000),
        ([filled, empty], 1000000),
        ([stale, fresh], 200000),
        ([fresh, stale], 200000),
      ]) {
        final section = buildReport(wallets: wallets).wallets.single;
        expect(section.endHoldings, holdings);
        expect(section.utxoCount, 1);
        expect(section.byTag.map((g) => g.label), holdings == 200000 ? isEmpty : ['보관']);
      }
    });

    test('주소를 덜 훑어 자기 잔돈을 모르는 지갑이 같은 거래를 다르게 적어도, 더 최근까지 동기화한 지갑의 기록을 쓴다', () {
      final deposit = reportTx('in', DateTime(2026, 1, 10, 9), TransactionType.received, 1000000);
      // 잔돈 400,000 sat가 24번 잔돈 주소로 왔는데, 0~19번까지만 훑은 지갑은 그 출력을 바깥으로 본다
      ReportWalletInput member(int id, int spent, List<TransactionRecord> extra, List<ReportUtxo> utxos) =>
          ReportWalletInput(
            id: id,
            name: '$id',
            kind: 'k',
            accountKey: 'same',
            transactions: [
              deposit,
              ...extra,
              reportTx('out', DateTime(2026, 2, 1, 9), TransactionType.sent, spent, fee: 200, blockHeight: 800001),
            ],
            utxos: utxos,
          );
      final narrow = member(1, -1000000, const [], const []);
      final wide = member(
        2,
        -600000,
        [
          reportTx('old-in', DateTime(2025, 6, 1, 9), TransactionType.received, 30000, blockHeight: 790000),
          reportTx('old-out', DateTime(2025, 6, 2, 9), TransactionType.sent, -30000, fee: 100, blockHeight: 790001),
        ],
        [ReportUtxo(amount: 400000, time: DateTime(2026, 2, 1, 9))],
      );
      for (final wallets in [
        [narrow, wide],
        [wide, narrow],
      ]) {
        final section = buildReport(wallets: wallets).wallets.single;
        expect(section.endHoldings, 400000);
        expect(section.utxoCount, 1);
      }
    });

    group('같은 계정의 지갑이 같은 거래를 다르게 적으면 금액을 다시 계산한다', () {
      const from = 'bc1qmine-in', change = 'bc1qmine-change-24';
      final deposit = reportTx('in', DateTime(2026, 1, 10, 9), TransactionType.received, 1000000);
      // 1,000,000 sat 입력 → 바깥 599,800 + 잔돈 400,000, 수수료 200
      TransactionRecord spend(TransactionType type, int amount, {bool knowsInputs = true}) => TransactionRecord(
        'out',
        DateTime(2026, 2, 1, 9),
        800001,
        type,
        null,
        amount,
        knowsInputs ? 200 : 0,
        [if (knowsInputs) TransactionAddress(from, 1000000)],
        [TransactionAddress(outside, 599800), TransactionAddress(change, 400000)],
        141,
        DateTime(2026, 2, 1, 9),
        hasVerifiedBlockTime: true,
      );
      ReportWalletInput member(int id, List<TransactionRecord> txs, {int utxo = 400000}) => ReportWalletInput(
        id: id,
        name: '$id',
        kind: 'k',
        accountKey: 'same',
        transactions: [deposit, ...txs],
        utxos: [if (utxo > 0) ReportUtxo(amount: utxo, time: DateTime(2026, 2, 1, 9))],
      );
      TransactionReport build(List<ReportWalletInput> wallets, Map<int, Set<String>> owned) => TransactionReport.build(
        wallets: wallets,
        period: ReportPeriod.of(ReportPeriodKind.thisYear, reportNow),
        fiat: FiatCode.KRW,
        now: reportNow,
        currentPrice: null,
        closeOn: flatClose,
        ownedAddresses: (walletId, addresses) => addresses.intersection(owned[walletId]!),
        addressColumn: false,
      );
      void expectSpend(TransactionReport report) {
        final row = report.rows.last;
        expect((row.type, row.net, row.fee), (ReportRowType.sent, -600000, 200));
        expect(report.endHoldings, 400000);
        expect(report.wallets.single.utxoCount, 1);
        expect(row.address, '');
      }

      test('이전 거래 조회에 실패해 출금을 받기로 적은 지갑이 더 최근까지 동기화했어도 출금으로 센다', () {
        final hot = member(1, [spend(TransactionType.sent, -600000)]);
        final failed = member(2, [
          reportTx('old-in', DateTime(2025, 6, 1, 9), TransactionType.received, 30000, blockHeight: 790000),
          reportTx('old-out', DateTime(2025, 6, 2, 9), TransactionType.sent, -30000, fee: 100, blockHeight: 790001),
          spend(TransactionType.received, 400000, knowsInputs: false),
        ]);
        const owned = {
          1: {from, change},
          2: {from, change},
        };
        expectSpend(build([hot, failed], owned));
        expectSpend(build([failed, hot], owned));
      });

      test('동기화한 정도가 같은데 한쪽만 잔돈 주소를 알면 그 잔돈을 우리 것으로 센다', () {
        final narrow = member(1, [spend(TransactionType.sent, -1000000)], utxo: 0);
        final wide = member(2, [spend(TransactionType.sent, -600000)]);
        const owned = {
          1: {from},
          2: {from, change},
        };
        expectSpend(build([narrow, wide], owned));
        expectSpend(build([wide, narrow], owned));
      });

      test('모든 출력이 같은 계정 것이면 내 지갑끼리 옮긴 거래다', () {
        final narrow = member(1, [spend(TransactionType.sent, -1000000)], utxo: 0);
        final wide = member(2, [spend(TransactionType.sent, -600000)], utxo: 999800);
        final row =
            build(
              [narrow, wide],
              const {
                1: {from, outside},
                2: {from, change},
              },
            ).rows.last;
        expect((row.type, row.net, row.fee), (ReportRowType.internal, -200, 200));
      });
    });

    test('보낸 사본이 아직 모르는 지출도 다른 사본이 기록했으면 그 출력을 빼고 맞춰 본다', () {
      final first = reportTx('a', DateTime(2026, 1, 10, 9), TransactionType.received, 100000, blockHeight: 800001);
      final second = reportTx('b', DateTime(2026, 1, 11, 9), TransactionType.received, 50000, blockHeight: 800002);
      final spend = reportTx('s', DateTime(2026, 2, 1, 9), TransactionType.sent, -100000, blockHeight: 0);
      // 보낸 사본은 두 입금을 확정으로 알지만 지출 기록은 아직 받지 못했다. 다른 사본은 지출을 알지만 두 번째 입금을
      // 아직 대기로 본다. 더 최근까지 동기화한 쪽은 보낸 사본이다
      final sender = ReportWalletInput(
        id: 1,
        name: '1',
        kind: 'k',
        accountKey: 'same',
        transactions: [first, second],
        utxos: [
          ReportUtxo(amount: 100000, time: DateTime(2026, 1, 10, 9), tags: const ['보관'], spentBy: 's'),
          ReportUtxo(amount: 50000, time: DateTime(2026, 1, 11, 9), tags: const ['남은 코인']),
        ],
      );
      final other = ReportWalletInput(
        id: 2,
        name: '2',
        kind: 'k',
        accountKey: 'same',
        transactions: [
          first,
          reportTx('b', DateTime(2026, 1, 11, 9), TransactionType.received, 50000, blockHeight: 0),
          spend,
        ],
        utxos: [ReportUtxo(amount: 50000, time: DateTime(2026, 1, 11, 9))],
      );
      for (final wallets in [
        [sender, other],
        [other, sender],
      ]) {
        expect(buildReport(wallets: wallets).wallets.single.byTag.map((g) => g.label), contains('남은 코인'));
      }
    });

    test('승인 대기 지출이 있어도, 주소를 덜 훑었거나 조회가 빠진 지갑 대신 온전한 목록을 쓴다', () {
      final txs = [
        reportTx('a', DateTime(2026, 1, 10, 9), TransactionType.received, 1000000),
        reportTx('b', DateTime(2026, 1, 11, 9), TransactionType.received, 400000, blockHeight: 800001),
        reportTx('c', DateTime(2026, 1, 12, 9), TransactionType.received, 600000, blockHeight: 800002),
        reportTx('out', DateTime(2026, 2, 1, 9), TransactionType.sent, -1000000, fee: 141, blockHeight: 0),
      ];
      final whole = [
        ReportUtxo(amount: 1000000, time: DateTime(2026, 1, 10, 9), spentBy: 'out'),
        ReportUtxo(amount: 400000, time: DateTime(2026, 1, 11, 9)),
        ReportUtxo(amount: 600000, time: DateTime(2026, 1, 12, 9)),
      ];
      ReportWalletInput member(int id, List<TransactionRecord> known, List<ReportUtxo> utxos) =>
          ReportWalletInput(id: id, name: '$id', kind: 'k', accountKey: 'same', transactions: known, utxos: utxos);
      final hot = member(1, txs, whole);
      // 다른 받기 주소의 UTXO 조회가 한 번 실패한 지갑
      final missed = member(2, txs, [whole.first]);
      // 주소를 아직 앞쪽만 훑어 그 거래들을 모르는 새 보기 전용 지갑
      final partial = member(3, const [], const []);
      for (final wallets in [
        [hot, missed],
        [missed, hot],
        [hot, partial],
        [partial, hot],
      ]) {
        final section = buildReport(wallets: wallets).wallets.single;
        expect(section.endHoldings, 1000000);
        expect(section.utxoCount, 3);
      }
    });

    test('한쪽이 먼저 확정된 이동은 확인된 블록 시각의 날짜와 달에 들어간다', () {
      final wallets = [
        wallet(1, 'A', [
          reportTx('seed', DateTime(2026, 2, 1, 9), TransactionType.received, 1000000),
          reportTx('m', DateTime(2026, 4, 1, 9, 5), TransactionType.sent, -400150, fee: 150, blockHeight: 800001),
        ]),
        // 받는 지갑은 아직 전날 밤에 처음 본 대기 기록 그대로다
        wallet(2, 'B', [
          reportTx('m', DateTime(2026, 3, 31, 23, 50), TransactionType.received, 400000, blockHeight: 0),
        ]),
      ];
      final april = buildReport(
        kind: ReportPeriodKind.custom,
        customStart: DateTime(2026, 4, 1),
        customEnd: DateTime(2026, 4, 30),
        wallets: wallets,
      );
      expect(april.rows.single.time, DateTime(2026, 4, 1, 9, 5));
      expect(april.rows.single.blockHeight, 800001);
      expect(april.startHoldings, 1000000);
      expect(april.endHoldings, 999850);
      expect(april.wallets.map((w) => (w.startHoldings, w.endHoldings)), [(1000000, 599850), (0, 400000)]);

      final march = buildReport(
        kind: ReportPeriodKind.custom,
        customStart: DateTime(2026, 3, 1),
        customEnd: DateTime(2026, 3, 31),
        wallets: wallets,
      );
      expect(march.rows, isEmpty);
      expect(march.endHoldings, 1000000);
    });

    test('자정에 걸친 승인 대기 이동도 순변화와 끝 보유량이 맞는다', () {
      final report = buildReport(
        kind: ReportPeriodKind.custom,
        customStart: DateTime(2026, 3, 1),
        customEnd: DateTime(2026, 3, 1),
        wallets: [
          wallet(1, 'A', [
            reportTx('seed', DateTime(2026, 2, 1, 9), TransactionType.received, 1000000),
            reportTx('m', DateTime(2026, 3, 1, 23, 59), TransactionType.sent, -400150, fee: 150, blockHeight: 0),
          ]),
          wallet(2, 'B', [reportTx('m', DateTime(2026, 3, 2, 0, 1), TransactionType.received, 400000, blockHeight: 0)]),
        ],
      );
      expect(report.rows.single.type, ReportRowType.internal);
      expect(report.startHoldings, 1000000);
      expect(report.net, -150);
      expect(report.endHoldings, 999850);
      expect(report.endHoldings, report.startHoldings + report.net);
      expect(report.wallets.map((w) => w.endHoldings), [599850, 400000]);
    });

    test('한 거래에 지갑 셋이 끼면 바깥과 오간 양만 세고 수수료는 한 번만 센다', () {
      final split = buildReport(
        wallets: [
          wallet(1, 'A', [
            reportTx('seed', DateTime(2025, 12, 1, 9), TransactionType.received, 1000000),
            reportTx('s', DateTime(2026, 1, 5, 9), TransactionType.sent, -400100, fee: 100),
          ]),
          wallet(2, 'B', [reportTx('s', DateTime(2026, 1, 5, 9), TransactionType.received, 150000)]),
          wallet(3, 'C', [reportTx('s', DateTime(2026, 1, 5, 9), TransactionType.received, 250000)]),
        ],
      );
      expect(split.rows.single.type, ReportRowType.internal);
      expect(split.rows.single.walletLabel, 'A → B, C');
      expect(split.rows.single.amount, -100);
      expect(split.rows.single.moved, 400000);
      expect((split.received, split.sent, split.fees), (0, 0, 100));

      // 두 지갑이 함께 입력을 낸 보내기: 수수료 100은 한 번
      final joint = buildReport(
        wallets: [
          wallet(1, 'A', [reportTx('j', DateTime(2026, 1, 5, 9), TransactionType.sent, -300050, fee: 100)]),
          wallet(2, 'B', [reportTx('j', DateTime(2026, 1, 5, 9), TransactionType.sent, -200050, fee: 100)]),
        ],
      );
      expect(joint.rows.single.type, ReportRowType.sent);
      expect(joint.rows.single.walletLabel, 'A, B');
      expect((joint.sent, joint.fees, joint.net), (500000, 100, -500100));

      // 일부만 내 지갑으로: 바깥으로 나간 30만과 수수료만 남는다
      final partial = buildReport(
        wallets: [
          wallet(1, 'A', [reportTx('p', DateTime(2026, 1, 5, 9), TransactionType.sent, -400100, fee: 100)]),
          wallet(2, 'B', [reportTx('p', DateTime(2026, 1, 5, 9), TransactionType.received, 100000)]),
        ],
      );
      expect(partial.rows.single.type, ReportRowType.sent);
      expect((partial.received, partial.sent, partial.fees, partial.net), (0, 300000, 100, -300100));
    });

    test('월별 나간 양에는 수수료가 들어가고, 달마다 들어온 양 − 나간 양이 보유량 변화와 같다', () {
      final report = buildReport();
      expect(report.buckets[1].outflow, 300141);
      expect(report.buckets[2].outflow, 200, reason: '지갑 안 이동은 수수료만 나간다');
      expect(report.buckets[3].outflow, 150, reason: '지갑 사이 이동도 수수료만 나간다');
      var before = report.startHoldings;
      for (final bucket in report.buckets) {
        expect(bucket.inflow - bucket.outflow, bucket.holdings - before);
        before = bucket.holdings;
      }
    });

    test('지갑 사이 이동의 메모는 양쪽 것을 모두 남긴다', () {
      TransactionReport move(String? from, String? to) => buildReport(
        wallets: [
          wallet(1, 'A', [reportTx('m', DateTime(2026, 1, 5, 9), TransactionType.sent, -400150, fee: 150, memo: from)]),
          wallet(2, 'B', [reportTx('m', DateTime(2026, 1, 5, 9), TransactionType.received, 400000, memo: to)]),
        ],
      );
      expect(move(null, '금고 입금').rows.single.memo, '금고 입금');
      expect(move('옮김', '옮김').rows.single.memo, '옮김');
      expect(move('보냄', '받음').rows.single.memo, 'A: 보냄 / B: 받음');
    });

    test('오늘이 든 구간의 가치는 시간대와 상관없이 현재 가치와 같다', () {
      for (final hour in [3, 21]) {
        final now = DateTime(2026, 12, 5, hour);
        final report = buildReport(
          now: now,
          closeOn: (_, _) => 77000000,
          currentPrice: 99000000,
          wallets: [
            wallet(1, 'A', [reportTx('r', DateTime(2026, 1, 10, 9), TransactionType.received, 100000000)]),
          ],
        );
        expect(report.currentValue, 99000000);
        expect(report.buckets.last.value, 99000000, reason: '$hour시');
        expect(report.buckets.first.value, 77000000);
      }
    });

    test('주소는 기간 안 거래의 것만, 지갑마다 한 번에 묻는다', () {
      ownedAddressCalls.clear();
      final report = buildReport(
        kind: ReportPeriodKind.custom,
        customStart: DateTime(2026, 2),
        customEnd: DateTime(2026, 2, 28),
      );
      expect(report.rows.single.txid, 'a2');
      expect(report.rows.single.address, outside);
      // 고른 지갑 모두에게 묻는다: 다른 지갑의 주소여야 내 지갑끼리 이동인지 알 수 있다
      expect(ownedAddressCalls.map((call) => call.$1), [1, 2]);
      expect(ownedAddressCalls.every((call) => call.$2.length == 2 && call.$2.containsAll({outside, mineA})), isTrue);

      ownedAddressCalls.clear();
      expect(buildReport(withAddresses: false).rows.every((r) => r.address.isEmpty), isTrue);
      expect(ownedAddressCalls, isEmpty);
    });
  });

  group('연도 줄과 기준일 가치', () {
    test('해마다 한 줄: 지난 해는 12월 31일(UTC) 종가, 오늘 끝나는 해는 종가를 기다린다', () {
      final asked = <int>[];
      final report = buildReport(
        kind: ReportPeriodKind.all,
        closeOn: (fiat, day) {
          asked.add(day);
          return 100000000;
        },
      );
      expect(report.years.map((y) => (y.year, y.partial)), [(2025, false), (2026, true)]);
      expect((report.endsToday, report.endCloseStatus), (true, CloseStatus.awaitingClose));
      final [first, last] = report.years;
      expect(first.holdings, 100000);
      expect(first.close, 100000000);
      expect(first.value, 100000);
      expect(first.totals.received, 100000);
      expect(asked, contains(utcDay(DateTime.utc(2025, 12, 31))));
      // 오늘(UTC)과 그 뒤의 종가는 묻지 않는다
      expect(asked.every((day) => day < utcDay(reportNow)), isTrue);

      // 마지막 줄 = 기간 끝: 보유량은 리포트의 마지막 보유량, 종가는 아직 없다
      expect(last.holdings, report.endHoldings);
      expect(last.close, isNull);
      expect(last.value, isNull);
      // 해마다의 합계를 더하면 리포트 합계
      expect(first.totals.received + last.totals.received, report.received);
      expect(first.totals.sent + last.totals.sent, report.sent);
      expect(first.totals.fees + last.totals.fees, report.fees);
      expect(first.totals.missing + last.totals.missing, report.missingValueCount);
      expect(last.totals.missing, 2);
    });

    test('기간이 지난 날에 끝나면 그날 종가로 본 가치가 있다(해 중간이든 12월 31일이든)', () {
      double? close(FiatCode fiat, int day) => day == utcDay(DateTime.utc(2026, 3, 31)) ? 50000000 : 100000000;
      final midYear = buildReport(
        kind: ReportPeriodKind.custom,
        customStart: DateTime(2025),
        customEnd: DateTime(2026, 3, 31),
        closeOn: close,
      );
      expect(midYear.years.map((y) => (y.year, y.partial)), [(2025, false), (2026, true)]);
      final last = midYear.years.last;
      expect((midYear.endsToday, midYear.endCloseStatus), (false, CloseStatus.available));
      expect(last.holdings, midYear.endHoldings);
      expect(last.close, 50000000);
      expect(last.value, TransactionReport.fiatValue(midYear.endHoldings, 50000000, FiatCode.KRW));
      // 기간 안의 거래만 더한다(4월의 지갑 사이 이동은 없다)
      expect(last.totals.fees, 141 + 200);

      final lastYear = buildReport(kind: ReportPeriodKind.lastYear);
      final only = lastYear.years.single;
      expect((only.year, only.partial, lastYear.endsToday), (2025, false, false));
      expect(only.value, lastYear.endHoldings);
    });

    test('끝 날의 종가 기록이 없으면 값은 없지만 기다리는 것은 아니다', () {
      final report = buildReport(
        kind: ReportPeriodKind.custom,
        customStart: DateTime(2026),
        customEnd: DateTime(2026, 3, 31),
        closeOn: (fiat, day) => day == utcDay(DateTime.utc(2026, 3, 31)) ? null : 100000000,
      );
      final only = report.years.single;
      // 이유를 알려 주는 조회가 없으면 불러오지 못한 것으로 친다
      expect((report.endsToday, report.endCloseStatus), (false, CloseStatus.unavailable));
      expect(only.close, isNull);
      expect(only.value, isNull);
      expect(only.holdings, report.endHoldings);
    });

    test('거래가 없는 해도 줄이 있고 보유량은 그대로 이어진다', () {
      final report = buildReport(
        kind: ReportPeriodKind.custom,
        customStart: DateTime(2023),
        customEnd: DateTime(2025, 12, 31),
      );
      expect(report.years.map((y) => (y.year, y.holdings, y.totals.received)), [
        (2023, 0, 0),
        (2024, 0, 0),
        (2025, 100000, 100000),
      ]);
    });
  });
}
