import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/report/transaction_report.dart';
import 'package:coconut_wallet/model/wallet/transaction_address.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/transaction_value.dart';
import 'package:coconut_wallet/repository/realm/converter/transaction.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/report/transaction_csv.dart';
import 'package:coconut_wallet/utils/fiat_util.dart';
import 'package:coconut_wallet/widgets/features/report/report_pages.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/price_history_fixture.dart';

/// 리포트 숫자 정확도(12/8 정합성 검증에서 나온 사례). 사례 이름은 검증 하네스의 `--case` 이름이다.
/// 거래는 입력과 출력을 모두 적어 실제로 저장되는 기록과 같은 모양으로 만든다.
final _now = DateTime(2025, 8, 1, 12);
final _fund = DateTime(2025, 6, 1, 10);
final _stamp = DateTime(2025, 7, 1, 10);

const _a0 = 'a0', _a1 = 'a1', _b0 = 'b0', _b1 = 'b1', _x = 'x0', _x1 = 'x1';

TransactionAddress _io(String address, int amount) => TransactionAddress(address, amount);

TransactionRecord _tx(
  String txid,
  TransactionType type,
  int amount, {
  required List<TransactionAddress> inputs,
  required List<TransactionAddress> outputs,
  DateTime? time,
  int fee = 0,
  int height = 800000,
  double vSize = 141,
}) => TransactionRecord(
  txid,
  time ?? _stamp,
  height,
  type,
  null,
  amount,
  fee,
  inputs,
  outputs,
  vSize,
  time ?? _stamp,
  hasVerifiedBlockTime: height > 0,
);

TransactionRecord _funding(String txid, String address, int amount) => _tx(
  txid,
  TransactionType.received,
  amount,
  time: _fund,
  height: 799000,
  inputs: [_io(_x, amount + 500)],
  outputs: [_io(address, amount)],
);

ReportWalletInput _wallet(
  int id,
  List<TransactionRecord> txs, {
  String? account,
  List<int> utxos = const [],
  Set<String> replaced = const {},
}) => ReportWalletInput(
  id: id,
  name: 'W$id',
  kind: 'k',
  accountKey: account,
  transactions: txs,
  utxos: [for (final amount in utxos) ReportUtxo(amount: amount, time: _fund)],
  replacedTxids: replaced,
);

TransactionReport _report(
  List<ReportWalletInput> wallets, {
  Map<int, Set<String>> owned = const {
    1: {_a0, _a1},
    2: {_b0, _b1},
  },
  FiatCode fiat = FiatCode.USD,
  double close = 50000,
  int? currentPrice = 62000,
  bool july = true,
}) => TransactionReport.build(
  wallets: wallets,
  period:
      july
          ? ReportPeriod(ReportPeriodKind.custom, DateTime(2025, 7, 1), DateTime(2025, 7, 1))
          : ReportPeriod.of(ReportPeriodKind.all, _now),
  fiat: fiat,
  now: _now,
  currentPrice: currentPrice,
  closeOn: (_, _) => close,
  ownedAddresses: (id, addresses) => addresses.intersection(owned[id] ?? const {}),
);

/// RFC 4180 줄을 칸으로 나눈다
List<List<String>> _cells(String csv) => [
  for (final line in csv.substring(1).trimRight().split('\r\n'))
    [
      for (final m in RegExp(r'(?:^|,)(?:"((?:[^"]|"")*)"|([^,]*))').allMatches(line))
        m.group(1)?.replaceAll('""', '"') ?? m.group(2)!,
    ],
];

HistoricalClose Function(FiatCode, int) _quote(double close) =>
    (_, _) => HistoricalClose(CloseStatus.available, price: close);

void main() {
  setUp(() {
    LocaleSettings.setLocaleSync(AppLocale.en);
    NumberFormatConfig.instance.applyPreset(NumberFormatPreset.dotDecimal);
  });
  tearDown(() {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    NumberFormatConfig.instance.applyPreset(NumberFormatPreset.dotDecimal);
  });

  group('통화 최소 단위와 반올림', () {
    test('binary-floor: 딱 떨어지는 값이 1 작게 나오지 않는다', () {
      expect(TransactionReport.fiatValue(12215, 100000000, FiatCode.KRW), 12215);
      expect(TransactionReport.fiatValue(70000000, 5477000, FiatCode.KRW), 3833900);
      expect(TransactionReport.fiatValue(14000, 50000, FiatCode.USD), 700);
    });

    test('통화의 최소 단위에서 반올림하고 0.5는 0에서 먼 쪽으로 간다', () {
      // 10 sats × 50,000 USD = 0.5센트
      expect(TransactionReport.fiatValue(10, 50000, FiatCode.USD), 1);
      expect(TransactionReport.fiatValue(-10, 50000, FiatCode.USD), -1);
      expect(TransactionReport.fiatValue(9, 50000, FiatCode.USD), 0);
      // 소수 자리: KRW·JPY 0, USD·EUR·THB 2, KWD·BHD 3
      expect(TransactionReport.fiatValue(123456, 50000.75, FiatCode.JPY), 62);
      expect(TransactionReport.fiatValue(123456, 50000.75, FiatCode.THB), 6173);
      expect(TransactionReport.fiatValue(123456, 50000.75, FiatCode.KWD), 61729);
      expect(TransactionReport.fiatValue(1, null, FiatCode.USD), isNull);
      expect(FiatUtil.formatMinorUnits(6173, FiatCode.USD), '61.73');
      expect(FiatUtil.formatMinorUnits(61729, FiatCode.KWD), '61.729');
      expect(reportFiat(700, FiatCode.USD), r'$ 7.00');
    });

    test('fractional-close: 시세 칸도 소수 자리를 그대로 적어 적힌 시세 × 금액 = 적힌 가치', () {
      final report = _report([
        _wallet(1, [
          _tx('r', TransactionType.received, 200000000, inputs: [_io(_x, 200000500)], outputs: [_io(_a0, 200000000)]),
        ]),
      ], close: 50000.75);
      expect(report.rows.single.valueAtTime, 10000150);
      final csv = _cells(
        TransactionCsv.buildPremium(
          report,
          unit: BitcoinUnit.btc,
          currentBlockHeight: null,
          quoteOn: _quote(50000.75),
          now: _now,
        ),
      );
      expect(csv[1][5], '100001.50');
      expect(csv[1][14], '50000.75');
      for (final (fiat, rate, text) in [
        (FiatCode.USD, 50000.0, '50000.00'),
        (FiatCode.KRW, 5477000.0, '5477000'),
        (FiatCode.THB, 1803456.123456, '1803456.123456'),
      ]) {
        final file = TransactionCsv.buildPremium(
          _report([], fiat: fiat),
          unit: BitcoinUnit.btc,
          currentBlockHeight: null,
          quoteOn: _quote(rate),
          now: _now,
        );
        expect(_cells(file).last[8], text);
      }
    });

    test('split-receive: 지갑별 두 줄의 합이 거래의 가치와 같다(정의 차이: 줄은 지갑마다 하나)', () {
      final tx = _tx(
        's',
        TransactionType.received,
        17000,
        inputs: [_io(_x, 35000)],
        outputs: [_io(_a0, 17000), _io(_b0, 17000)],
      );
      final report = _report([
        _wallet(1, [tx]),
        _wallet(2, [tx]),
      ]);
      expect(report.rows.map((r) => (r.walletLabel, r.type, r.valueAtTime)), [
        ('W1', ReportRowType.received, 850),
        ('W2', ReportRowType.received, 850),
      ]);
      expect(report.receivedValue, 1700);
    });

    test('거래 상세 카드는 정수로 자르고 리포트는 통화의 최소 단위로 반올림한다', () {
      for (final (fiat, historical, current) in [
        (FiatCode.KRW, '617', '765'),
        (FiatCode.USD, '617.29', '765.43'),
        (FiatCode.KWD, '617.293', '765.432'),
      ]) {
        final tx = _tx(
          's',
          TransactionType.sent,
          -1234567,
          fee: 150,
          inputs: [_io(_a0, 2000000)],
          outputs: [_io(_x1, 1234417), _io(_a1, 765433)],
        );
        final report = _report(
          [
            _wallet(1, [tx]),
          ],
          fiat: fiat,
          close: 50000.75,
        );
        final row = report.rows.single;
        final card = TransactionValue.forRecord(
          tx,
          fiat,
          FixedPriceHistory(const HistoricalClose(CloseStatus.available, price: 50000.75)),
          currentPrice: 62000,
          amountKnown: true,
        );
        expect((card.atTime, card.current), ('${fiat.symbol} 617', '${fiat.symbol} 765'));
        expect(reportFiat(row.valueAtTime, fiat), '${fiat.symbol} $historical');
        expect(reportFiat(TransactionReport.fiatValue(row.amount.abs(), 62000, fiat), fiat), '${fiat.symbol} $current');
      }
    });

    test('두 CSV의 거래와 연도별 숫자는 모든 숫자 형식에서 같고 PDF는 앱 설정을 따른다', () {
      final report = _report([
        _wallet(1, [
          _tx('r', TransactionType.received, 200000000, inputs: [_io(_x, 200000500)], outputs: [_io(_a0, 200000000)]),
        ]),
      ], close: 50000.75);
      (String, String) files() => (
        TransactionCsv.build(report, unit: BitcoinUnit.btc, currentBlockHeight: 800000),
        TransactionCsv.buildPremium(
          report,
          unit: BitcoinUnit.btc,
          currentBlockHeight: 800000,
          quoteOn: _quote(50000.75),
          now: _now,
        ),
      );
      final (free, premium) = files();
      expect(free, contains(',2.00000000,,100001.50,'));
      expect(premium, contains(',124000.00,2.00000000,50000.75,'));
      expect(_cells(premium).last.sublist(1, 10), [
        '2.00000000',
        '100001.50',
        '0.00000000',
        '0.00',
        '0.00000000',
        '0.00',
        '2.00000000',
        '50000.75',
        '100001.50',
      ]);
      for (final preset in NumberFormatPreset.values) {
        NumberFormatConfig.instance.applyPreset(preset);
        expect(files(), (free, premium), reason: preset.name);
        expect(
          reportFiat(report.rows.single.valueAtTime, report.fiat),
          '\$ 100${preset.groupingSeparator}001${preset.decimalSeparator}50',
        );
      }
    });
  });

  group('방향과 내 수수료는 순변화로 정한다', () {
    test('mixed-credit: 남의 입력이 섞였어도 늘었으면 받기이고 내 수수료는 없다', () {
      final report = _report([
        _wallet(1, [
          _funding('fund', _a0, 50000),
          // 저장된 유형은 보내기(남의 출력이 있다)
          _tx(
            'mixed',
            TransactionType.sent,
            30000,
            fee: 1000,
            inputs: [_io(_a0, 50000), _io(_x, 100000)],
            outputs: [_io(_a1, 80000), _io(_x1, 69000)],
          ),
        ]),
      ]);
      final row = report.rows.single;
      expect(
        (row.type, row.amount, row.fee, row.feeValue, row.address),
        (ReportRowType.received, 30000, null, null, _a1),
      );
      expect((report.received, report.sent, report.fees), (30000, 0, 0));
      expect(report.endHoldings, 80000);
    });

    test('남의 입력이 섞인 보내기: 내 수수료는 내 순감소를 넘지 않아 보낸 양이 음수가 되지 않는다', () {
      // 실지갑 9e9a1c2b…: 내 순감소 546, 거래 수수료 779
      final report = _report([
        _wallet(1, [
          _funding('fund', _a0, 10000),
          _tx(
            'mixed',
            TransactionType.sent,
            -546,
            fee: 779,
            inputs: [_io(_a0, 10000), _io(_x, 20000)],
            outputs: [_io(_a1, 9454), _io(_x1, 19767)],
          ),
        ]),
      ]);
      final row = report.rows.single;
      expect((row.type, row.amount, row.fee), (ReportRowType.sent, -546, 546));
      expect((report.received, report.sent, report.fees, report.net), (0, 0, 546, -546));

      // 순감소가 수수료보다 크면 거래 수수료를 그대로 낸 것으로 본다
      final larger = _report([
        _wallet(1, [
          _funding('fund', _a0, 10000),
          _tx(
            'mixed',
            TransactionType.sent,
            -5000,
            fee: 779,
            inputs: [_io(_a0, 10000), _io(_x, 20000)],
            outputs: [_io(_a1, 5000), _io(_x1, 24221)],
          ),
        ]),
      ]);
      expect((larger.sent, larger.fees), (4221, 779));
    });

    test('입력이 모두 내 것인 보내기는 거래 수수료가 내 수수료다', () {
      final report = _report([
        _wallet(1, [
          _funding('fund', _a0, 100000),
          _tx(
            'send',
            TransactionType.sent,
            -41000,
            fee: 1000,
            inputs: [_io(_a0, 100000)],
            outputs: [_io(_x1, 40000), _io(_a1, 59000)],
          ),
        ]),
      ]);
      expect((report.rows.single.type, report.sent, report.fees), (ReportRowType.sent, 40000, 1000));
    });

    test('mixed-merge-all-owned: 같은 계정 병합의 재계산도 남의 입력이 섞이면 내 지갑끼리 이동이 아니다', () {
      List<TransactionAddress> inputs() => [_io(_a0, 50000), _io(_x, 40000)];
      List<TransactionAddress> outputs() => [_io(_a0, 10000), _io(_a1, 79000)];
      final report = _report(
        [
          _wallet(1, account: 'same', [
            _funding('fund', _a0, 50000),
            _tx('m', TransactionType.received, 39000, fee: 1000, inputs: inputs(), outputs: outputs()),
          ]),
          // 잔돈 주소 a1을 모르는 지갑: 같은 거래를 보내기 −40,000으로 적었다
          _wallet(3, account: 'same', [
            _funding('fund', _a0, 50000),
            _tx('m', TransactionType.sent, -40000, fee: 1000, inputs: inputs(), outputs: outputs()),
          ]),
        ],
        owned: {
          1: {_a0, _a1},
          3: {_a0},
        },
      );
      final row = report.rows.single;
      expect((row.type, row.amount, row.fee), (ReportRowType.received, 39000, null));
      expect((report.startHoldings, report.net, report.endHoldings), (50000, 39000, 89000));
    });

    test('joint-internal: 고른 지갑 둘이 입력을 냈고 바깥 입출력이 없으면 내 지갑끼리 이동이다', () {
      List<TransactionAddress> inputs() => [_io(_a0, 100000), _io(_b0, 50000)];
      List<TransactionAddress> outputs() => [_io(_a1, 60000), _io(_b1, 89000)];
      final report = _report([
        _wallet(1, [
          _funding('fa', _a0, 100000),
          _tx('j', TransactionType.sent, -40000, fee: 1000, inputs: inputs(), outputs: outputs()),
        ]),
        _wallet(2, [
          _funding('fb', _b0, 50000),
          _tx('j', TransactionType.sent, 39000, fee: 1000, inputs: inputs(), outputs: outputs()),
        ]),
      ]);
      final row = report.rows.single;
      expect((row.type, row.amount, row.fee, row.moved), (ReportRowType.internal, -1000, 1000, 39000));
      expect((row.walletLabel, row.address), ('W1 → W2', _b1));
      expect((report.received, report.sent, report.fees, report.net), (0, 0, 1000, -1000));

      // 바깥 출력이 하나라도 있으면 보내기다
      final external = _report([
        _wallet(1, [
          _funding('fa', _a0, 100000),
          _tx(
            'j',
            TransactionType.sent,
            -40000,
            fee: 1000,
            inputs: inputs(),
            outputs: [_io(_a1, 60000), _io(_b1, 79000), _io(_x1, 10000)],
          ),
        ]),
        _wallet(2, [
          _funding('fb', _b0, 50000),
          _tx(
            'j',
            TransactionType.sent,
            29000,
            fee: 1000,
            inputs: inputs(),
            outputs: [_io(_a1, 60000), _io(_b1, 79000), _io(_x1, 10000)],
          ),
        ]),
      ]);
      expect((external.rows.single.type, external.sent, external.fees), (ReportRowType.sent, 10000, 1000));
    });
  });

  group('같은 계정 병합의 오래된 승인 대기 거래', () {
    final fundingId = 'ab' * 32;
    TransactionAddress input(int vout) =>
        jsonToAddress({'address': _a0, 'amount': 100000, 'txid': fundingId, 'vout': vout});
    TransactionRecord oldPending({bool legacy = false}) => _tx(
      'old',
      TransactionType.sent,
      -41000,
      fee: 1000,
      height: 0,
      inputs: [legacy ? _io(_a0, 100000) : input(0)],
      outputs: [_io(_x1, 40000), _io(_a1, 59000)],
    );
    TransactionRecord winner({int vout = 0}) => _tx(
      'new',
      TransactionType.sent,
      -42000,
      fee: 2000,
      time: _stamp.add(const Duration(minutes: 10)),
      inputs: [input(vout)],
      outputs: [_io(_x1, 40000), _io(_a1, 58000)],
    );
    const owned = {
      1: {_a0, _a1},
      3: {_a0, _a1},
    };

    test('같은 계정 한쪽만 본 최근 대기 보내기와 잔돈을 두 지갑 리포트에 한 번 반영한다', () {
      final funding = _funding('fund', _a0, 2000000);
      for (final age in [const Duration(minutes: 1), const Duration(days: 7)]) {
        final send = _tx(
          'pending',
          TransactionType.sent,
          -501000,
          time: _now.subtract(age),
          fee: 1000,
          height: 0,
          inputs: [_io(_a0, 2000000)],
          outputs: [_io(_x1, 500000), _io(_a1, 1499000)],
        );
        final hot = _wallet(1, [funding, send], account: 'same', utxos: [1499000]);
        final behind = _wallet(3, [funding], account: 'same', utxos: [2000000]);
        final synced = _wallet(3, [funding, send], account: 'same', utxos: [1499000]);
        for (final selected in [
          [hot],
          [hot, behind],
          [behind, hot],
          [hot, synced],
        ]) {
          final report = _report(selected, owned: owned, july: false);
          expect(report.rows.where((r) => r.isPending).map((r) => (r.type, r.amount, r.fee)), [
            (ReportRowType.sent, -501000, 1000),
          ]);
          expect(report.endHoldings, 1499000);
        }
      }
    });

    test('최근 대기 거래끼리 충돌하면 수수료율이 낮아도 나중에 본 거래를 한 번 반영한다', () {
      final funding = _funding('fund', _a0, 100000);
      TransactionRecord pending(String hash, int fee, int minutesAgo) => _tx(
        hash,
        TransactionType.sent,
        -40000 - fee,
        time: _now.subtract(Duration(minutes: minutesAgo)),
        fee: fee,
        height: 0,
        inputs: [input(0)],
        outputs: [_io(_x1, 40000), _io(_a1, 60000 - fee)],
      );
      final old = _wallet(1, [funding, pending('old', 2000, 10)], account: 'same');
      final updated = _wallet(3, [funding, pending('new', 1000, 1)], account: 'same');
      for (final selected in [
        [old, updated],
        [updated, old],
      ]) {
        final report = _report(selected, owned: owned, july: false);
        expect(report.rows.where((r) => r.isPending).map((r) => r.txid), ['new']);
        expect(report.endHoldings, 59000);
      }
    });

    test('rbf-stale-alias: 다른 지갑이 같은 이전 출력을 쓰는 확정 거래를 알면 옛 대기 거래를 뺀다', () {
      for (final marked in [true, false]) {
        final report = _report([
          _wallet(1, account: 'same', utxos: [58000], replaced: {if (marked) 'old'}, [
            _funding('fund', _a0, 100000),
            winner(),
          ]),
          _wallet(3, account: 'same', utxos: [59000], [_funding('fund', _a0, 100000), oldPending()]),
        ], owned: owned);
        expect(report.rows.map((r) => r.txid), ['new'], reason: 'marked=$marked');
        expect((report.sent, report.fees, report.endHoldings), (40000, 2000, 58000));
      }
    });

    // 보낸 사본은 잔돈 없는 대기 거래 old로 첫 출력을 쓰는 중이고, 다른 사본은 그 출력을 쓰는 대체 거래 new를 안다.
    // 남은 코인의 태그는 보낸 사본에만 있다. partial이면 old만 쓴 셋째 출력은 new가 쓰지 않아 합에 남는다(R5)
    test('rbf-stale-alias: 한 사본의 출금 중 출력이 옛 지출을 가리켜도 합친 기록이 그 출력을 쓸 때만 뺀다', () {
      ReportUtxo coin(int vout, int amount, {String? spentBy, List<String> tags = const []}) => ReportUtxo(
        amount: amount,
        time: _fund,
        tags: tags,
        spentBy: spentBy,
        outpoint: (txid: fundingId, vout: vout),
      );
      final deposits = [_funding('fund0', _a0, 100000), _funding('fund1', _a0, 50000), _funding('fund2', _a0, 30000)];
      for (final partial in [false, true]) {
        final oldSpent = partial ? 130000 : 100000;
        final sender = ReportWalletInput(
          id: 1,
          name: 'W1',
          kind: 'k',
          accountKey: 'same',
          transactions: [
            ...deposits,
            _tx(
              'old',
              TransactionType.sent,
              -oldSpent,
              fee: 1000,
              height: 0,
              inputs: [input(0), if (partial) input(2)],
              outputs: [_io(_x1, oldSpent - 1000)],
            ),
          ],
          utxos: [
            coin(0, 100000, spentBy: 'old'),
            coin(1, 50000, tags: const ['남은 코인']),
            coin(2, 30000, spentBy: partial ? 'old' : null),
          ],
        );
        final bumped = ReportWalletInput(
          id: 3,
          name: 'W3',
          kind: 'k',
          accountKey: 'same',
          transactions: [
            ...deposits,
            _tx(
              'new',
              TransactionType.sent,
              -100000,
              fee: 2000,
              height: 0,
              time: _stamp.add(const Duration(minutes: 10)),
              inputs: [input(0)],
              outputs: [_io(_x1, 98000)],
            ),
          ],
          utxos: [coin(1, 50000), coin(2, 30000)],
          replacedTxids: const {'old'},
        );
        for (final selected in [
          [sender, bumped],
          [bumped, sender],
        ]) {
          final report = _report(selected, owned: owned, july: false);
          expect(report.endHoldings, 80000, reason: 'partial=$partial');
          expect(report.wallets.single.byTag.map((g) => g.label), ['남은 코인'], reason: 'partial=$partial');
        }
      }
    });

    test('rbf-stale-alias: 대체됐다고 표시된 거래는 대체한 거래를 몰라도 뺀다', () {
      final report = _report([
        _wallet(1, account: 'same', replaced: {'old'}, [_funding('fund', _a0, 100000)]),
        _wallet(3, account: 'same', [oldPending()]),
      ], owned: owned);
      expect(report.rows, isEmpty);
      expect(report.endHoldings, 100000);
    });

    test('drop-stale-alias: 탈락 표시와 충돌이 없으면 오래된 대기 보내기도 남긴다', () {
      final report = _report([
        _wallet(1, account: 'same', utxos: [100000], [_funding(fundingId, _a0, 100000)]),
        _wallet(3, account: 'same', utxos: [59000], [_funding(fundingId, _a0, 100000), oldPending()]),
      ], owned: owned);
      expect(report.rows.single.txid, 'old');
      expect(report.endHoldings, 59000);
    });

    test('independent-outpoints-100000: 같은 거래의 같은 주소·금액이라도 출력 번호가 다르면 두 지출을 모두 센다', () {
      final fund = _tx(
        fundingId,
        TransactionType.received,
        200000,
        time: _fund,
        inputs: [_io(_x, 200500)],
        outputs: [_io(_a0, 100000), _io(_a0, 100000)],
      );
      final confirmed = _tx(
        'confirmed',
        TransactionType.sent,
        -69000,
        time: _fund.add(const Duration(days: 1)),
        inputs: [input(1)],
        outputs: [_io(_x1, 68000), _io(_a1, 31000)],
        fee: 1000,
      );
      final extra = _funding('hot-only', _a1, 7000);
      final report = _report([
        _wallet(1, [fund, confirmed, extra, oldPending()], account: 'same'),
        _wallet(3, [fund, confirmed], account: 'same'),
      ], owned: owned);
      expect(report.rows.single.txid, 'old');
      expect(report.endHoldings, 97000);
    });

    test('이전 출력 식별자가 없는 과거 지출은 주소·금액이 같아도 명시적으로 대체된 경우에만 뺀다', () {
      final fund = _funding(fundingId, _a0, 100000);
      for (final marked in [true, false]) {
        final report = _report([
          _wallet(1, [fund, winner()], account: 'same', replaced: {if (marked) 'old'}),
          _wallet(3, [fund, oldPending(legacy: true)], account: 'same'),
        ], owned: owned);
        expect(report.rows.map((r) => r.txid), [if (!marked) 'old', 'new']);
      }
    });

    test('recent-receive-from-previous-recipient: 전에 보낸 상대의 출력에서 돌려받은 대기 입금을 남긴다', () {
      final pay = _tx(
        'pay',
        TransactionType.sent,
        -31000,
        time: _fund.add(const Duration(days: 1)),
        fee: 1000,
        inputs: [input(0)],
        outputs: [_io(_x1, 30000), _io(_a1, 69000)],
      );
      final back = _tx(
        'back',
        TransactionType.received,
        10000,
        height: 0,
        inputs: [_io(_x1, 30000)],
        outputs: [_io(_a1, 10000), _io(_x1, 19000)],
      );
      final fund = _funding(fundingId, _a0, 100000);
      final report = _report([
        _wallet(1, [fund, pay, back], account: 'same'),
        _wallet(3, [fund, pay], account: 'same'),
      ], owned: owned);
      expect(report.rows.single.txid, 'back');
      expect(report.endHoldings, 79000);
    });

    test('이전 출력이 기록에 없는 외부 입력의 주소와 금액만 같으면 두 대기 받기를 모두 남긴다', () {
      TransactionRecord incoming(String id) =>
          _tx(id, TransactionType.received, 9000, height: 0, inputs: [_io(_x, 10000)], outputs: [_io(_a1, 9000)]);
      final first = incoming('one'), second = incoming('two');
      final report = _report([
        _wallet(1, [first, second], account: 'same'),
        _wallet(3, [first, second], account: 'same'),
      ], owned: owned);
      expect(report.rows.map((r) => r.txid), ['one', 'two']);
      expect(report.endHoldings, 18000);
    });

    test('여러 지갑이 아직 아는 대기 보내기는 한 지갑에서 보이지 않아도 남긴다', () {
      final fund = _funding('fund', _a0, 100000);
      final pending = oldPending();
      final report = _report([
        _wallet(1, [fund, pending], account: 'same'),
        _wallet(3, [fund, pending], account: 'same'),
        _wallet(4, [fund], account: 'same'),
      ], owned: owned);
      expect(report.rows.single.txid, 'old');
      expect(report.endHoldings, 59000);
    });

    test('남겨야 하는 대기 거래: 두 지갑이 모두 알거나, 모르는 지갑이 확정 거래를 덜 알거나, 그 코인을 모른다', () {
      // 두 지갑이 모두 안다
      final both = _report([
        _wallet(1, account: 'same', [_funding('fund', _a0, 100000), oldPending()]),
        _wallet(3, account: 'same', [_funding('fund', _a0, 100000), oldPending()]),
      ], owned: owned);
      expect(both.rows.single.txid, 'old');
      // 모르는 지갑이 확정 거래를 덜 안다(덜 동기화했다)
      final behind = _report([
        _wallet(1, account: 'same', [_funding('fund', _a0, 100000)]),
        _wallet(3, account: 'same', [_funding('fund', _a0, 100000), _funding('later', _a1, 5000), oldPending()]),
      ], owned: owned);
      expect(behind.rows.single.txid, 'old');
      // 모르는 지갑이 그 코인을 모른다(주소를 덜 훑었다)
      final unseen = _report([
        _wallet(1, account: 'same', const []),
        _wallet(3, account: 'same', [oldPending()]),
      ], owned: owned);
      expect(unseen.rows.single.txid, 'old');
      // 승인 대기 받기(입력이 바깥 것)는 한 지갑만 알아도 남긴다
      final incoming = _report([
        _wallet(1, account: 'same', [_funding('fund', _a0, 100000)]),
        _wallet(3, account: 'same', [
          _funding('fund', _a0, 100000),
          _tx('in', TransactionType.received, 7000, height: 0, inputs: [_io(_x, 7500)], outputs: [_io(_a1, 7000)]),
        ]),
      ], owned: owned);
      expect(incoming.rows.single.txid, 'in');
    });
  });

  group('합계와 칸의 산술 일관성', () {
    List<ReportWalletInput> spend(int external) => [
      _wallet(1, [
        _funding('fund', _a0, 100000),
        _tx(
          'send',
          TransactionType.sent,
          -external - 1000,
          fee: 1000,
          vSize: 120.25,
          inputs: [_io(_a0, 100000)],
          outputs: [_io(_x1, external), _io(_a1, 99000 - external)],
        ),
      ]),
    ];

    test('fee-split: 보낸 원금 가치 = 수수료 포함 가치 − 수수료 가치, CSV 칸끼리 빼도 합계가 나온다', () {
      // 39,001 sats × 50,000 = 19.5005, 수수료 1,000 sats = 0.50, 합 40,001 sats = 20.0005
      final report = _report(spend(39001));
      final row = report.rows.single;
      expect((row.valueAtTime, row.feeValue), (2000, 50));
      expect((report.sentValue, report.feeValue), (1950, 50));
      final csv = _cells(
        TransactionCsv.buildPremium(
          report,
          unit: BitcoinUnit.sats,
          currentBlockHeight: null,
          quoteOn: _quote(50000),
          now: _now,
        ),
      );
      final years = csv.sublist(csv.indexWhere((line) => line.length == 1 && line.single.isEmpty) + 2);
      expect((csv[1][5], csv[1][11]), ('20.00', '0.50'));
      expect((years.single[4], years.single[6]), ('19.50', '0.50'));
      expect(report.years.single.totals.sentValue, report.sentValue);
    });

    test('witness-fee: 수수료율의 가상 크기는 무게 ÷ 4를 올린 정수다(120.25 → 121)', () {
      final row = _report(spend(39000)).rows.single;
      expect(row.feeRate, 8.27);
    });

    test('signed-121-sat-110-vbyte: 정확히 1.10과 1.12인 수수료율을 더 올리지 않는다', () {
      for (final (fee, size, expected) in [(121, 109.25, '1.10'), (140, 125.0, '1.12')]) {
        final tx = _tx(
          'signed',
          TransactionType.sent,
          -40000 - fee,
          fee: fee,
          vSize: size,
          inputs: [_io(_a0, 100000)],
          outputs: [_io(_x1, 40000), _io(_a1, 60000 - fee)],
        );
        final csv = TransactionCsv.buildPremium(
          _report([
            _wallet(1, [tx]),
          ]),
          unit: BitcoinUnit.sats,
          currentBlockHeight: null,
          quoteOn: _quote(50000),
          now: _now,
        );
        expect(_cells(csv)[1][17], expected);
      }
    });

    test('signed-mixed-debit: 상대 입력이 섞여도 내 순감소는 보내기이고 수수료율에는 전체 수수료를 쓴다', () {
      final tx = _tx(
        'mixed',
        TransactionType.received,
        -1000,
        fee: 6000,
        vSize: 177.5,
        inputs: [_io(_a0, 100000), _io(_x, 5000)],
        outputs: [_io(_a1, 99000)],
      );
      final report = _report([
        _wallet(1, [tx]),
      ]);
      expect((report.rows.single.type, report.sent, report.fees), (ReportRowType.sent, 0, 1000));
      final csv = TransactionCsv.buildPremium(
        report,
        unit: BitcoinUnit.sats,
        currentBlockHeight: null,
        quoteOn: _quote(50000),
        now: _now,
      );
      expect((_cells(csv)[1][4], _cells(csv)[1][17]), ('1000', '33.71'));
    });

    test('internal-sum: CSV 금액 칸의 합이 순변화이고, 옮긴 양은 두 CSV 모두 맨 뒤 칸에 적는다', () {
      final move = _tx(
        'move',
        TransactionType.sent,
        -41000,
        fee: 1000,
        inputs: [_io(_a0, 100000)],
        outputs: [_io(_b0, 40000), _io(_a1, 59000)],
      );
      final report = _report([
        _wallet(1, [_funding('fund', _a0, 100000), move]),
        _wallet(2, [
          _tx('move', TransactionType.received, 40000, inputs: [_io(_a0, 100000)], outputs: move.outputAddressList),
        ]),
      ], july: false);
      expect(report.net, 99000);
      final free = _cells(TransactionCsv.build(report, unit: BitcoinUnit.sats, currentBlockHeight: null));
      final premium = _cells(
        TransactionCsv.buildPremium(
          report,
          unit: BitcoinUnit.sats,
          currentBlockHeight: null,
          quoteOn: _quote(50000),
          now: _now,
        ),
      );
      expect(free.first.last, 'Moved between my wallets (sats)');
      expect(premium.first.last, 'Moved between my wallets (sats)');
      expect(free.every((line) => line.length == 12), isTrue);
      expect(free.skip(1).map((line) => (line[2], line[3], line[4], line.last)), [
        ('Receive', '100000', '', ''),
        ('Between my wallets', '-1000', '1000', '40000'),
      ]);
      expect(free.skip(1).fold(0, (sum, line) => sum + int.parse(line[3])), report.net);
      final rows = premium.sublist(1, premium.indexWhere((line) => line.length == 1));
      expect(rows.every((line) => line.length == 20), isTrue);
      expect(rows.map((line) => line.sublist(0, 11)), free.skip(1).map((line) => line.sublist(0, 11)));
      expect(rows.last.last, '40000');
      // 이동 줄의 당시 가치는 금액 칸(−수수료)의 가치다
      expect((rows.last[5], rows.last[11]), ('0.50', '0.50'));
    });

    test('hold-only: 거래가 없는 기간의 합계는 PDF와 CSV 모두 0이다. –는 값을 모를 때만', () {
      final report = _report([
        _wallet(1, [_funding('fund', _a0, 100000)]),
      ]);
      expect(report.rows, isEmpty);
      expect((report.receivedValue, report.sentValue, report.feeValue), (0, 0, 0));
      expect(reportFiat(report.receivedValue, FiatCode.USD), r'$ 0.00');
      expect(report.years.single.totals.receivedValue, 0);

      // 거래는 있는데 시세를 모르면 –
      final unknown = TransactionReport.build(
        wallets: [
          _wallet(1, [_funding('fund', _a0, 100000)]),
        ],
        period: ReportPeriod.of(ReportPeriodKind.all, _now),
        fiat: FiatCode.USD,
        now: _now,
        currentPrice: null,
        closeOn: (_, _) => null,
      );
      expect((unknown.receivedValue, unknown.sentValue, unknown.feeValue), (null, 0, 0));
      expect(reportFiat(unknown.receivedValue, FiatCode.USD), '–');
    });
  });
}
