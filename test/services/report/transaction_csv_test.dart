import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/report/transaction_report.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/report/transaction_csv.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../model/report/report_fixtures.dart';

HistoricalClose flatQuote(FiatCode fiat, int day) => const HistoricalClose(CloseStatus.available, price: 100000000);

void main() {
  setUp(() {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    NumberFormatConfig.instance.applyPreset(NumberFormatPreset.dotDecimal);
  });
  tearDown(() {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    NumberFormatConfig.instance.applyPreset(NumberFormatPreset.dotDecimal);
  });

  List<String> linesOf(String csv) => csv.substring(1).trimRight().split('\r\n');

  test('BOM으로 시작하고 줄은 CRLF로 끝난다', () {
    final csv = TransactionCsv.build(buildReport(), unit: BitcoinUnit.btc, currentBlockHeight: 800009);
    expect(csv.codeUnitAt(0), 0xFEFF);
    expect(csv.endsWith('\r\n'), isTrue);
    expect(linesOf(csv).length, 1 + 6);
  });

  test('한국어 머리글과 BTC 금액, 숫자는 그대로 쓰고 쉼표가 든 메모는 따옴표로 감싼다', () {
    final lines = linesOf(TransactionCsv.build(buildReport(), unit: BitcoinUnit.btc, currentBlockHeight: 800009));
    expect(lines.first, '날짜와 시각 (현지),지갑,유형,금액(BTC),수수료(BTC),당시 가치 (KRW),메모,태그,주소,txid,컨펌 수,내 지갑끼리 옮긴 양(BTC)');
    expect(lines.first.contains('·'), isFalse);

    // 받기: 수수료 칸은 비우고, 당시 가치는 구분자 없는 숫자
    expect(
      lines[1],
      matches(RegExp(r'^2026-01-10T09:00:00[+-]\d\d:\d\d,일상용,받기,0\.01000000,,1000000,거래소에서 출금,모으기,bc1qmine-a,a1,10,$')),
    );
    // 보내기: 음수 금액, 받는 쪽 주소, 메모의 쉼표와 따옴표
    expect(lines[2], contains(',보내기,-0.00300141,0.00000141,300141,"a, ""b""",,bc1qoutside,a2,10'));
    // 지갑 사이 이동: 금액은 고른 지갑 전체의 실제 변화(−수수료), 옮긴 양은 맨 뒤 칸
    expect(lines[4], contains(',일상용 → 금고,내 지갑끼리,-0.00000150,0.00000150,150,'));
    expect(lines[4], endsWith(',x,10,0.00400000'));
    expect(lines[3], endsWith(',a3,10,'), reason: '지갑 하나 안의 이동은 옮긴 양을 비운다');
    // 값이 없으면 –, 승인 대기는 컨펌 0
    expect(lines[5], contains(',0.00500000,,–,'));
    expect(lines[6], endsWith(',a6,0,'));
  });

  test('sats 단위는 정수로 쓴다', () {
    final lines = linesOf(TransactionCsv.build(buildReport(), unit: BitcoinUnit.sats, currentBlockHeight: null));
    expect(lines.first, contains('금액(sats),수수료(sats)'));
    expect(lines[1], contains(',받기,1000000,,'));
    expect(lines[2], contains(',보내기,-300141,141,'));
    expect(lines[1], endsWith(',a1,,'), reason: '블록 높이를 모르면 컨펌 수를 비운다');
  });

  test('통화 코드는 선택한 통화를 따르고 법정화폐는 숫자 설정에 관계없이 묶음 구분자 없이 쓴다', () {
    final usd = linesOf(
      TransactionCsv.build(buildReport(fiat: FiatCode.USD), unit: BitcoinUnit.btc, currentBlockHeight: 1),
    );
    expect(usd.first, contains('당시 가치 (USD)'));

    NumberFormatConfig.instance.applyPreset(NumberFormatPreset.commaDecimal);
    final lines = linesOf(TransactionCsv.build(buildReport(), unit: BitcoinUnit.btc, currentBlockHeight: 1));
    expect(lines[1], contains(',0.01000000,,1000000,'));
  });

  test('머리글과 유형은 7개 언어를 따른다', () {
    final headers = <String>{};
    for (final locale in AppLocale.values) {
      LocaleSettings.setLocaleSync(locale);
      final lines = linesOf(TransactionCsv.build(buildReport(), unit: BitcoinUnit.btc, currentBlockHeight: 1));
      final c = t.tx_export.csv;
      expect(lines.first.split(','), [
        c.time,
        t.tx_export.wallet,
        c.type,
        c.amount(unit: 'BTC'),
        c.fee(unit: 'BTC'),
        c.value_at_time(fiat: 'KRW'),
        c.memo,
        t.tag,
        t.address,
        'txid',
        c.confirmations,
        c.moved(unit: 'BTC'),
      ], reason: locale.languageCode);
      expect(lines[1], contains(',${t.receive},'));
      expect(lines[4], contains(',${t.tx_export.type_internal},'));
      headers.add(lines.first);
    }
    expect(AppLocale.values.length, 7);
    expect(headers.length, 7, reason: '언어마다 머리글이 다르다');
  });

  test('글 칸의 수식 시작 문자는 글자로 읽히게 하고, 숫자 칸은 숫자로 둔다', () {
    for (final risky in ['=1+1', '+SUM(A1)', '-cmd', '@x', '\t=1', '\r=1', '  =HYPERLINK("x")']) {
      expect(TransactionCsv.text(risky), "'$risky");
    }
    for (final safe in ['거래소에서 출금', 'a = b', '2026-01-10', '', '–']) {
      expect(TransactionCsv.text(safe), safe);
    }

    final wallets = [
      ReportWalletInput(
        id: 1,
        name: '=지갑',
        kind: 'k',
        tagsByTxid: const {
          's': ['@tag'],
        },
        transactions: [
          reportTx(
            's',
            DateTime(2026, 1, 5, 9),
            TransactionType.sent,
            -300141,
            fee: 141,
            memo: '=HYPERLINK("http://x","y")',
          ),
        ],
      ),
    ];
    final line =
        linesOf(TransactionCsv.build(buildReport(wallets: wallets), unit: BitcoinUnit.btc, currentBlockHeight: 1))[1];
    expect(line, contains(",'=지갑,"));
    expect(line, contains(',"\'=HYPERLINK(""http://x"",""y"")",\'@tag,'));
    // 음수 금액은 따옴표 없이 숫자 그대로
    expect(line, contains(',-0.00300141,0.00000141,'));
  });

  test('파일에는 머리글과 거래 줄만 있고 줄마다 칸 수가 같다(당시 가치가 비어도)', () {
    final csv = TransactionCsv.build(buildReport(), unit: BitcoinUnit.btc, currentBlockHeight: 1);
    expect(csv, contains(',–,'), reason: '당시 가치가 빈 줄이 있는 자료');
    expect(csv.contains(t.tx_export.csv.note_missing), isFalse);
    expect(csv.contains('\r\n\r\n'), isFalse, reason: '빈 줄이 없다');
    final lines = csv.substring(1).split('\r\n');
    expect(lines.removeLast(), isEmpty, reason: '마지막 줄바꿈 하나');
    expect(lines.length, 1 + 6);
    // 따옴표 안의 쉼표는 칸을 나누지 않는다
    int columns(String line) {
      var count = 1, quoted = false;
      for (final char in line.split('')) {
        if (char == '"') quoted = !quoted;
        if (char == ',' && !quoted) count++;
      }
      return count;
    }

    expect(lines.map(columns).toSet(), {12});
  });

  group('Premium CSV', () {
    String premium(
      TransactionReport report, {
      BitcoinUnit unit = BitcoinUnit.btc,
      HistoricalClose Function(FiatCode, int) quoteOn = flatQuote,
    }) => TransactionCsv.buildPremium(report, unit: unit, currentBlockHeight: 800009, quoteOn: quoteOn, now: reportNow);

    /// 거래마다 블록이 다른 자료(같은 블록의 줄은 잔액이 같아서, 줄마다 잔액을 볼 때 쓴다)
    TransactionReport spread({
      ReportPeriodKind kind = ReportPeriodKind.thisYear,
      DateTime? customStart,
      DateTime? customEnd,
      HistoricalCloseLookup closeOn = flatClose,
      int? currentPrice = 200000000,
    }) => buildReport(
      kind: kind,
      wallets: reportWallets(distinctBlocks: true),
      customStart: customStart,
      customEnd: customEnd,
      closeOn: closeOn,
      currentPrice: currentPrice,
    );

    /// RFC 4180: 따옴표 안의 쉼표는 칸을 나누지 않고, ""는 따옴표 하나
    List<String> cells(String line) {
      final result = <String>[];
      final cell = StringBuffer();
      var quoted = false;
      for (var i = 0; i < line.length; i++) {
        final char = line[i];
        if (char == '"') {
          if (quoted && i + 1 < line.length && line[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            quoted = !quoted;
          }
        } else if (char == ',' && !quoted) {
          result.add(cell.toString());
          cell.clear();
        } else {
          cell.write(char);
        }
      }
      return result..add(cell.toString());
    }

    /// (거래 표, 연도 표). 사이에 빈 줄이 꼭 하나 있다
    (List<List<String>>, List<List<String>>) tables(String csv) {
      expect(csv.codeUnitAt(0), 0xFEFF);
      expect(csv.endsWith('\r\n'), isTrue);
      expect(csv.replaceAll('\r\n', '').contains('\n'), isFalse, reason: '줄바꿈은 CRLF뿐');
      final parts = csv.substring(1, csv.length - 2).split('\r\n\r\n');
      expect(parts.length, 2);
      final result = [for (final part in parts) part.split('\r\n').map(cells).toList()];
      expect(result[0].map((line) => line.length).toSet(), {20});
      expect(result[1].map((line) => line.length).toSet(), {11});
      return (result[0], result[1]);
    }

    String day(DateTime time) => isoDay(utcDay(time));

    test('앞 11칸은 무료 CSV와 줄마다 똑같고, 뒤에 8칸과 옮긴 양 칸이 붙는다', () {
      final report = buildReport();
      final free = TransactionCsv.build(report, unit: BitcoinUnit.btc, currentBlockHeight: 800009);
      final csv = premium(report);
      final freeLines = linesOf(free);
      final lines = csv.substring(1).split('\r\n');
      for (final (i, line) in freeLines.indexed) {
        expect(cells(lines[i]).sublist(0, 11), cells(line).sublist(0, 11), reason: '줄 $i');
        expect(cells(lines[i]).last, cells(line).last, reason: '옮긴 양 칸은 두 파일 모두 맨 뒤');
      }
      final (rows, _) = tables(csv);
      expect(rows.length, 1 + 6);
      expect(rows.first.sublist(11), [
        '수수료 당시 가치 (KRW)',
        '현재 가치 (KRW)',
        '거래 뒤 잔액(BTC)',
        '당시 시세 (KRW/BTC)',
        '변화율 (%)',
        '블록 높이',
        '수수료율 (sat/vB)',
        '시세 기준',
        '내 지갑끼리 옮긴 양(BTC)',
      ]);
    });

    test('거래 줄: 수수료 당시 가치, 현재 가치, 잔액, 당시 시세, 변화율, 블록 높이, 수수료율, 시세 기준', () {
      final report = spread();
      final (rows, _) = tables(premium(report));
      // 받기: 수수료 칸들은 비우고, 현재가 2억으로 본 가치와 +100%(부호와 % 없이)
      expect(rows[1].sublist(11), [
        '',
        '2000000',
        '0.01100000',
        '100000000',
        '100',
        '800001',
        '',
        '${day(DateTime(2026, 1, 10, 9))} (UTC) · Upbit KRW-BTC',
        '',
      ]);
      // 보내기: 수수료 141 sats의 당시 가치, 141 sats / 141 vB
      expect(rows[2].sublist(11, 18), ['141', '600282', '0.00799859', '100000000', '100', '800002', '1.00']);
      // 한 지갑 안의 자기 이동: 200 / 141 = 1.418… → 0.01 단위로 올림
      expect(rows[3].sublist(11, 18), ['200', '400', '0.00799659', '100000000', '100', '800003', '1.42']);
      // 지갑 사이 이동: 금액 칸이 −수수료라서 가치도 수수료의 가치, 잔액은 수수료만큼만 준다. 옮긴 양은 맨 뒤
      expect(rows[4].sublist(3, 6), ['-0.00000150', '0.00000150', '150']);
      expect(rows[4].sublist(11, 14), ['150', '300', '0.00799509']);
      expect(rows[4].last, '0.00400000');
      // 오늘(UTC) 거래: 종가가 아직 없다
      expect(rows[5].sublist(11), ['', '1000000', '0.01299509', '–', '–', '800005', '', '내일 표시돼요', '']);
      // 승인 대기: 블록 높이를 비운다
      expect(rows[6].sublist(11), ['', '100000', '0.01349509', '–', '–', '', '', '승인 대기', '']);
      // 기간 마지막 줄의 잔액 = PDF의 마지막 보유량
      expect(rows.last[13], TransactionCsv.amount(report.endHoldings, BitcoinUnit.btc));
      expect(report.endHoldings, 1349509);
    });

    test('현재가가 없으면 현재 가치와 변화율은 –, 값이 없는 이유는 시세 기준에 적는다', () {
      final noPrice = tables(premium(spread(currentPrice: null))).$1;
      expect(noPrice[1].sublist(12, 16), ['–', '0.01100000', '100000000', '–']);

      // 시세 저장소에 기록이 없는 날, 불러오지 못한 날
      for (final (status, label) in [(CloseStatus.noRecord, '기록 없음'), (CloseStatus.unavailable, '불러오지 못했어요')]) {
        final (rows, years) = tables(
          premium(spread(closeOn: (_, _) => null), quoteOn: (_, _) => HistoricalClose(status)),
        );
        expect(rows[2].sublist(11), ['–', '600282', '0.00799859', '–', '–', '800002', '1.00', label, '']);
        expect(years[1].last, '6', reason: '여섯 줄 모두 당시 가치가 없다');
      }
      // 블록 시각이 확인되지 않은 거래
      final wallets = [
        ReportWalletInput(
          id: 1,
          name: 'w',
          kind: 'k',
          transactions: [reportTx('u', DateTime(2026, 1, 5, 9), TransactionType.received, 1000, verified: false)],
        ),
      ];
      expect(tables(premium(buildReport(wallets: wallets))).$1[1][18], '불러오지 못했어요');
    });

    test('연도 줄: 내 지갑끼리 옮긴 양은 빼고 수수료만 넣는다. 올해 줄은 기간 끝을 표시하고 연말 값은 –', () {
      final report = buildReport();
      final (_, years) = tables(premium(report));
      expect(years.first, [
        '연도',
        '받은 양(BTC)',
        '받은 당시 가치 (KRW)',
        '보낸 양(BTC)',
        '보낸 당시 가치 (KRW)',
        '수수료(BTC)',
        '수수료 당시 가치 (KRW)',
        '연말 보유량(BTC)',
        '연말 종가 (KRW/BTC)',
        '연말 가치 (KRW)',
        '가치가 빠진 거래 수',
      ]);
      // 받기 100만 + 오늘 50만 + 승인 대기 5만(뒤 둘은 가치를 모른다), 보내기 30만, 수수료 141 + 200 + 150
      expect(years[1], [
        '2026 (12/7까지)',
        '0.01550000',
        '1000000',
        '0.00300000',
        '300000',
        '0.00000491',
        '491',
        '0.01349509',
        '–',
        '–',
        '2',
      ]);
      expect(years.length, 2);
      // PDF 1쪽과 같은 합계
      expect(years[1][1], TransactionCsv.amount(report.received, BitcoinUnit.btc));
      expect(years[1][3], TransactionCsv.amount(report.sent, BitcoinUnit.btc));
      expect(years[1][5], TransactionCsv.amount(report.fees, BitcoinUnit.btc));
      expect(years[1].last, '${report.missingValueCount}');
    });

    test('연도 줄: 해마다 한 줄, 지난 해는 12월 31일(UTC) 종가. 그 종가가 없으면 –', () {
      final (rows, years) = tables(premium(buildReport(kind: ReportPeriodKind.all)));
      expect(rows.length, 1 + 7);
      expect(years.sublist(1).map((line) => line.first), ['2025', '2026 (12/7까지)']);
      // 2025: 받기 하나. 보낸 것이 없으면 0, 연말 보유량 × 연말 종가
      expect(years[1], [
        '2025',
        '0.00100000',
        '100000',
        '0.00000000',
        '0',
        '0.00000000',
        '0',
        '0.00100000',
        '100000000',
        '100000',
        '0',
      ]);

      final yearEnd = utcDay(DateTime.utc(2025, 12, 31));
      final asked = <int>[];
      final (_, missing) = tables(
        premium(
          buildReport(kind: ReportPeriodKind.all),
          quoteOn: (fiat, day) {
            asked.add(day);
            return day == yearEnd ? const HistoricalClose(CloseStatus.noRecord) : flatQuote(fiat, day);
          },
        ),
      );
      expect(asked, contains(yearEnd));
      expect(missing[1].sublist(7, 10), ['0.00100000', '–', '–']);

      // 작년 전체: 끝이 12월 31일이면 표시를 붙이지 않는다
      final (_, lastYear) = tables(premium(buildReport(kind: ReportPeriodKind.lastYear)));
      expect(lastYear.sublist(1).map((line) => line.first), ['2025']);
    });

    test('연도 줄: 기간이 해 중간에서 시작하고 끝나면 기간 안의 거래만 더하고, 기간 끝 날의 값을 쓴다', () {
      final report = spread(
        kind: ReportPeriodKind.custom,
        customStart: DateTime(2026, 2),
        customEnd: DateTime(2026, 3, 31),
      );
      final asked = <int>[];
      final (rows, years) = tables(
        premium(
          report,
          quoteOn: (fiat, day) {
            asked.add(day);
            return flatQuote(fiat, day);
          },
        ),
      );
      // 기간 전 보유량 110만에서 시작한다
      expect(rows.sublist(1).map((line) => line[13]), ['0.00799859', '0.00799659']);
      expect(years[1], [
        '2026 (3/31까지)',
        '0.00000000',
        '0',
        '0.00300000',
        '300000',
        '0.00000341',
        '341',
        '0.00799659',
        '100000000',
        '799659',
        '0',
      ]);
      expect(asked.last, utcDay(DateTime.utc(2026, 3, 31)));
    });

    test('연도 줄은 리포트의 연도 줄(PDF의 연도별 표)과 같은 숫자다', () {
      for (final report in [
        buildReport(),
        buildReport(kind: ReportPeriodKind.all),
        buildReport(kind: ReportPeriodKind.lastYear),
        buildReport(kind: ReportPeriodKind.custom, customStart: DateTime(2023, 5), customEnd: DateTime(2026, 3, 31)),
      ]) {
        final (_, years) = tables(premium(report));
        expect(years.length - 1, report.years.length);
        for (final (i, y) in report.years.indexed) {
          final line = years[i + 1];
          expect(line.first, startsWith('${y.year}'));
          expect(line.first.contains('('), y.partial);
          expect(line[1], TransactionCsv.amount(y.totals.received, BitcoinUnit.btc));
          expect(line[3], TransactionCsv.amount(y.totals.sent, BitcoinUnit.btc));
          expect(line[5], TransactionCsv.amount(y.totals.fees, BitcoinUnit.btc));
          expect(line[7], TransactionCsv.amount(y.holdings, BitcoinUnit.btc));
          expect(line[9], y.value?.toString() ?? '–');
          expect(line[10], '${y.totals.missing}');
        }
      }
    });

    test('sats 단위는 정수로 쓴다', () {
      final (rows, years) = tables(premium(spread(), unit: BitcoinUnit.sats));
      expect(rows.first[13], '거래 뒤 잔액(sats)');
      expect(rows[1][13], '1100000');
      expect(years.first.sublist(1, 8).where((cell) => cell.contains('(sats)')).length, 4);
      expect(years[1].sublist(1, 8), ['1550000', '1000000', '300000', '300000', '491', '491', '1349509']);
    });

    test('환산 통화는 시세 기준에 환율 기준일까지 적는다', () {
      final txDay = utcDay(DateTime(2026, 1, 10, 9));
      final (rows, years) = tables(
        premium(
          buildReport(fiat: FiatCode.THB),
          quoteOn: (fiat, day) => HistoricalClose(CloseStatus.available, price: 100000000, fxReferenceDay: day - 1),
        ),
      );
      expect(rows.first[11], '수수료 당시 가치 (THB)');
      expect(rows.first[14], '당시 시세 (THB/BTC)');
      expect(rows[1][18], '${isoDay(txDay)} (UTC) · Binance BTC/USDT × Frankfurter 환율, 환율 기준일 ${isoDay(txDay - 1)}');
      expect(years.first[8], '연말 종가 (THB/BTC)');
    });

    test('글 칸의 수식 방지는 무료 CSV와 같다', () {
      final wallets = [
        ReportWalletInput(
          id: 1,
          name: '=지갑',
          kind: 'k',
          transactions: [
            reportTx('s', DateTime(2026, 1, 5, 9), TransactionType.sent, -300141, fee: 141, memo: '+SUM(A1)'),
          ],
        ),
      ];
      final (rows, _) = tables(premium(buildReport(wallets: wallets)));
      expect(rows[1][1], "'=지갑");
      expect(rows[1][6], "'+SUM(A1)");
      expect(rows[1][3], '-0.00300141', reason: '숫자 칸은 숫자 그대로');
    });

    test('같은 블록의 줄은 그 블록을 다 반영한 뒤의 잔액을 쓴다(자식 거래가 먼저 와도 음수가 없다)', () {
      final block = DateTime(2026, 1, 5, 9);
      final wallets = [
        ReportWalletInput(
          id: 1,
          name: 'w',
          kind: 'k',
          transactions: [
            // 받은 출력을 같은 블록에서 자기 지갑으로 다시 보낸 자식 거래(CPFP). txid가 부모보다 앞선다
            reportTx('f-parent', block, TransactionType.received, 1000000, blockHeight: 800100),
            reportTx('a-child', block, TransactionType.self, -200, fee: 200, blockHeight: 800100),
            reportTx('b-next', DateTime(2026, 1, 6, 9), TransactionType.sent, -300141, fee: 141, blockHeight: 800200),
            // 승인 대기 둘은 지금처럼 시간 순서로 쌓는다
            reportTx('p1', DateTime(2026, 12, 7, 10), TransactionType.received, 5000, blockHeight: 0),
            reportTx('p2', DateTime(2026, 12, 7, 11), TransactionType.sent, -1100, fee: 100, blockHeight: 0),
          ],
        ),
      ];
      final report = buildReport(wallets: wallets);
      final (rows, _) = tables(premium(report, unit: BitcoinUnit.sats));
      expect(rows.sublist(1).map((line) => line[9]), ['a-child', 'f-parent', 'b-next', 'p1', 'p2']);
      expect(rows.sublist(1).map((line) => line[13]), ['999800', '999800', '699659', '704659', '703559']);
      expect(rows.sublist(1).every((line) => int.parse(line[13]) >= 0), isTrue);
      expect(rows.last[13], '${report.endHoldings}');
    });

    test('다음 블록의 시각이 더 빨라도 확정 거래의 잔액은 블록 높이 순서로 쌓는다', () {
      // 메인넷 835119번에서 받은 출력을 835120번에서 썼는데, 835120번의 시각이 67초 빠르다
      final received = DateTime(2024, 3, 18, 9, 10);
      final wallets = [
        ReportWalletInput(
          id: 1,
          name: 'w',
          kind: 'k',
          transactions: [
            reportTx('cb02', received, TransactionType.received, 14620, blockHeight: 835119),
            reportTx(
              'f837',
              received.subtract(const Duration(seconds: 67)),
              TransactionType.sent,
              -14620,
              fee: 300,
              blockHeight: 835120,
            ),
          ],
        ),
      ];
      final report = buildReport(kind: ReportPeriodKind.all, wallets: wallets);
      final (rows, _) = tables(premium(report, unit: BitcoinUnit.sats));
      // 줄의 순서는 그대로(시각 순서)
      expect(rows.sublist(1).map((line) => line[9]), ['f837', 'cb02']);
      expect(rows.sublist(1).map((line) => line[13]), ['0', '14620']);
      expect(rows[1][13], '${report.endHoldings}', reason: '가장 높은 블록의 줄이 마지막 보유량');
    });

    test('처음 본 시각이 같은 승인 대기 거래는 묶어서 묶음 끝의 잔액을 쓴다(자식 거래가 먼저 와도 음수가 없다)', () {
      final seen = DateTime(2026, 12, 7, 10);
      final wallets = [
        ReportWalletInput(
          id: 1,
          name: 'w',
          kind: 'k',
          transactions: [
            reportTx('f-parent', seen, TransactionType.received, 1000000, blockHeight: 0),
            reportTx('a-child', seen, TransactionType.self, -200, fee: 200, blockHeight: 0),
          ],
        ),
      ];
      final report = buildReport(wallets: wallets);
      final (rows, _) = tables(premium(report, unit: BitcoinUnit.sats));
      expect(rows.sublist(1).map((line) => line[9]), ['a-child', 'f-parent']);
      expect(rows.sublist(1).map((line) => line[13]), ['999800', '999800']);
      expect(rows.last[13], '${report.endHoldings}');
    });

    test('승인 대기 거래는 나중에 확정된 거래보다 먼저 보였어도 확정 거래 다음에 쌓는다', () {
      final wallets = [
        ReportWalletInput(
          id: 1,
          name: 'w',
          kind: 'k',
          transactions: [
            // 확정된 입금의 출력을 쓰는 지출을, 입금 블록의 시각보다 먼저 봤다
            reportTx('spend', DateTime(2026, 12, 7, 9), TransactionType.sent, -5000, fee: 100, blockHeight: 0),
            reportTx('deposit', DateTime(2026, 12, 7, 10), TransactionType.received, 5000, blockHeight: 800300),
          ],
        ),
      ];
      final (rows, _) = tables(premium(buildReport(wallets: wallets), unit: BitcoinUnit.sats));
      expect(rows.sublist(1).map((line) => line[9]), ['spend', 'deposit']);
      expect(rows.sublist(1).map((line) => line[13]), ['0', '5000']);
    });

    test('거래 크기가 0으로 저장된 기록이 있어도 무료와 Premium 파일이 만들어지고, 수수료율만 비운다', () {
      for (final size in [0.0, double.nan, double.infinity]) {
        final wallets = [
          ReportWalletInput(
            id: 1,
            name: 'w',
            kind: 'k',
            transactions: [
              reportTx('z', DateTime(2026, 1, 5, 9), TransactionType.sent, -1100, fee: 100, vSize: size),
              reportTx('s', DateTime(2026, 1, 6, 9), TransactionType.self, 0, vSize: size),
            ],
          ),
        ];
        final report = buildReport(wallets: wallets);
        final free = linesOf(TransactionCsv.build(report, unit: BitcoinUnit.sats, currentBlockHeight: 800009));
        expect(free[1], contains(',-1100,100,'), reason: '$size');
        final (rows, years) = tables(premium(report, unit: BitcoinUnit.sats));
        expect(rows[1].sublist(11, 18), ['100', '2200', '-1100', '100000000', '100', '800000', ''], reason: '$size');
        expect(rows[2][17], '', reason: '$size');
        expect(years[1][5], '100');
      }
    });

    test('내 지갑끼리 보낸 거래의 수수료율은 지갑 순서와 상관없이 보낸 쪽 기록에서 읽는다', () {
      final time = DateTime(2026, 1, 5, 9);
      final sender = ReportWalletInput(
        id: 1,
        name: '보낸',
        kind: 'k',
        transactions: [
          reportTx('seed', DateTime(2026, 1, 2, 9), TransactionType.received, 1000000),
          reportTx('move', time, TransactionType.sent, -400200, fee: 200, vSize: 114),
        ],
      );
      // 받는 지갑은 이전 거래를 조회하지 못해 수수료를 모른다(0)
      final receiver = ReportWalletInput(
        id: 2,
        name: '받은',
        kind: 'k',
        transactions: [reportTx('move', time, TransactionType.received, 400000, vSize: 114)],
      );
      for (final wallets in [
        [sender, receiver],
        [receiver, sender],
      ]) {
        final (rows, _) = tables(premium(buildReport(wallets: wallets), unit: BitcoinUnit.sats));
        final move = rows.firstWhere((line) => line[9] == 'move');
        expect(move[2], '내 지갑끼리');
        expect(move[4], '200');
        expect(move[17], '1.76', reason: wallets.first.name);
      }
    });

    test('거래가 없는 기간도 보유량이 있으면 거래 머리글, 빈 줄, 연도 줄을 만든다', () {
      final wallets = [
        ReportWalletInput(
          id: 1,
          name: 'w',
          kind: 'k',
          transactions: [reportTx('old', DateTime(2024, 5, 1, 9), TransactionType.received, 1000000)],
        ),
      ];
      final report = buildReport(kind: ReportPeriodKind.lastYear, wallets: wallets);
      expect(report.rows, isEmpty);
      expect(report.startHoldings, 1000000);
      final (rows, years) = tables(premium(report, unit: BitcoinUnit.sats));
      expect(rows.length, 1);
      expect(years.length, 2);
      expect(years[1], ['2025', '0', '0', '0', '0', '0', '0', '1000000', '100000000', '1000000', '0']);
    });

    test('머리글은 7개 언어를 따르고 가운뎃점을 쓰지 않는다', () {
      final headers = <String>{};
      for (final locale in AppLocale.values) {
        LocaleSettings.setLocaleSync(locale);
        final (rows, years) = tables(premium(buildReport()));
        final c = t.tx_export.csv;
        expect(rows.first.sublist(11), [
          c.fee_value(fiat: 'KRW'),
          c.current_value(fiat: 'KRW'),
          c.balance_after(unit: 'BTC'),
          c.close_at_time(fiat: 'KRW'),
          c.change,
          c.block_height,
          c.fee_rate,
          c.basis,
          c.moved(unit: 'BTC'),
        ], reason: locale.languageCode);
        expect(years.first.first, c.year);
        expect(years.first.last, c.missing_count);
        expect(years[1].first, c.year_until(year: 2026, month: 12, day: 7));
        for (final header in [...rows.first, ...years.first, years[1].first]) {
          expect(header, isNotEmpty);
          expect(header.contains('·'), isFalse, reason: '${locale.languageCode}: $header');
        }
        expect({...rows.first}.length, 20, reason: '${locale.languageCode}: 칸 이름이 겹치지 않는다');
        expect({...years.first}.length, 11, reason: locale.languageCode);
        headers.add('${rows.first}${years.first}');
      }
      expect(headers.length, 7);
    });
  });
}
