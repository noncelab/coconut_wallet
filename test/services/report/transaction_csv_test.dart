import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/report/transaction_report.dart';
import 'package:coconut_wallet/services/report/transaction_csv.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../model/report/report_fixtures.dart';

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

  test('한국어 머리글과 BTC 금액, 쉼표가 든 금액과 메모는 따옴표로 감싼다', () {
    final lines = linesOf(TransactionCsv.build(buildReport(), unit: BitcoinUnit.btc, currentBlockHeight: 800009));
    expect(lines.first, '날짜와 시각 (현지),지갑,유형,금액(BTC),수수료(BTC),당시 가치 (KRW),메모,태그,주소,txid,컨펌 수');
    expect(lines.first.contains('·'), isFalse);

    // 받기: 수수료 칸은 비우고, 당시 가치는 천 단위 쉼표 + 따옴표
    expect(
      lines[1],
      matches(
        RegExp(r'^2026-01-10T09:00:00[+-]\d\d:\d\d,일상용,받기,0\.01000000,,"1,000,000",거래소에서 출금,모으기,bc1qmine-a,a1,10$'),
      ),
    );
    // 보내기: 음수 금액, 받는 쪽 주소, 메모의 쉼표와 따옴표
    expect(lines[2], contains(',보내기,-0.00300141,0.00000141,"300,141","a, ""b""",,bc1qoutside,a2,10'));
    // 지갑 사이 이동: 옮긴 양(부호 없음)과 보낸 지갑의 수수료
    expect(lines[4], contains(',일상용 → 금고,내 지갑끼리,0.00400000,0.00000150,"400,000",'));
    // 값이 없으면 –, 승인 대기는 컨펌 0
    expect(lines[5], contains(',0.00500000,,–,'));
    expect(lines[6], endsWith(',a6,0'));
  });

  test('sats 단위는 정수로 쓴다', () {
    final lines = linesOf(TransactionCsv.build(buildReport(), unit: BitcoinUnit.sats, currentBlockHeight: null));
    expect(lines.first, contains('금액(sats),수수료(sats)'));
    expect(lines[1], contains(',받기,1000000,,'));
    expect(lines[2], contains(',보내기,-300141,141,'));
    expect(lines[1], endsWith(',a1,'), reason: '블록 높이를 모르면 컨펌 수를 비운다');
  });

  test('통화 코드와 천 단위 구분자는 앱 설정을 따른다', () {
    final usd = linesOf(
      TransactionCsv.build(buildReport(fiat: FiatCode.USD), unit: BitcoinUnit.btc, currentBlockHeight: 1),
    );
    expect(usd.first, contains('당시 가치 (USD)'));

    NumberFormatConfig.instance.applyPreset(NumberFormatPreset.commaDecimal);
    final dotted = linesOf(TransactionCsv.build(buildReport(), unit: BitcoinUnit.btc, currentBlockHeight: 1));
    // 구분자가 점이면 따옴표가 필요 없다. BTC 소수점은 늘 점
    expect(dotted[1], contains(',0.01000000,,1.000.000,'));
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

    expect(lines.map(columns).toSet(), {11});
  });
}
