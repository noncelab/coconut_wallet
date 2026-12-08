import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/report/transaction_report.dart';
import 'package:coconut_wallet/model/wallet/transaction_value.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:decimal/decimal.dart';

/// 거래 기록 CSV(RFC 4180). 한국어 엑셀이 UTF-8로 읽도록 맨 앞에 BOM을 붙인다.
/// 머리글·유형은 앱 언어, 금액 단위와 통화는 앱 설정을 따른다.
class TransactionCsv {
  static const bom = '﻿';

  static String reportTypeLabel(ReportRowType type) => switch (type) {
    ReportRowType.received => t.receive,
    ReportRowType.sent => t.send,
    ReportRowType.internal => t.tx_export.type_internal,
  };

  /// BTC는 점 소수 8자리, sats는 정수(구분자 없음). 표 계산 프로그램이 숫자로 읽는다
  static String amount(int sats, BitcoinUnit unit) => unit.isBtcUnit ? _fixed(sats, 8) : '$sats';

  /// ISO 8601 + 현지 시간대(+09:00)
  static String isoLocal(DateTime time) {
    final local = time.toLocal();
    final offset = local.timeZoneOffset;
    String two(int n) => n.abs().toString().padLeft(2, '0');
    final zone = '${offset.isNegative ? '-' : '+'}${two(offset.inHours)}:${two(offset.inMinutes.remainder(60))}';
    return '${local.toIso8601String().substring(0, 19)}$zone';
  }

  static String _cell(String value) => RegExp('[",\r\n]').hasMatch(value) ? '"${value.replaceAll('"', '""')}"' : value;

  /// 지갑 이름·메모·태그처럼 사람이 쓴 글이 표 계산 프로그램에서 수식으로 풀리지 않게 한다:
  /// =, +, -, @나 탭·줄바꿈으로 시작하면(앞에 공백이 있어도) 작은따옴표를 붙여 글자로 읽힌다. 숫자 칸에는 쓰지 않는다
  static String text(String value) => RegExp(r'^\s*[=+\-@]|^[\t\r\n]').hasMatch(value) ? "'$value" : value;

  static List<String> _header(TransactionReport report, BitcoinUnit unit) {
    final h = t.tx_export.csv;
    return [
      h.time,
      t.tx_export.wallet,
      h.type,
      h.amount(unit: unit.symbol),
      h.fee(unit: unit.symbol),
      h.value_at_time(fiat: report.fiat.code),
      h.memo,
      t.tag,
      t.address,
      'txid',
      h.confirmations,
    ];
  }

  /// 두 CSV 모두 맨 뒤 칸: 내 지갑끼리 옮긴 양. 금액 칸에는 고른 지갑 전체의 실제 변화(−수수료)만 적어서
  /// 금액 칸을 더하면 순변화가 된다
  static String _moved(ReportRow row, BitcoinUnit unit) => row.moved == null ? '' : amount(row.moved!, unit);

  static List<String> _row(ReportRow row, BitcoinUnit unit, int? currentBlockHeight, FiatCode fiat) => [
    isoLocal(row.time),
    text(row.walletLabel),
    reportTypeLabel(row.type),
    amount(row.amount, unit),
    row.fee == null ? '' : amount(row.fee!, unit),
    _fiat(row.valueAtTime, fiat),
    text(row.memo),
    text(row.tags.join(' ')),
    text(row.address),
    row.txid,
    row.isPending
        ? '0'
        : currentBlockHeight == null || currentBlockHeight < row.blockHeight
        ? ''
        : '${currentBlockHeight - row.blockHeight + 1}',
  ];

  /// 숫자 칸은 앱 숫자 형식과 무관하게 묶음 구분자 없이 점 소수점으로 쓴다.
  static String _fixed(int units, int digits) => Decimal.fromInt(units).shift(-digits).toStringAsFixed(digits);

  static String _fiat(int? value, FiatCode fiat) => value == null ? '–' : _fixed(value, fiat.decimalDigits);

  static String _join(List<List<String>> lines) => lines.map((line) => line.map(_cell).join(',')).join('\r\n');

  static String build(TransactionReport report, {required BitcoinUnit unit, required int? currentBlockHeight}) {
    // 머리글과 거래 줄만 쓴다(줄마다 칸 수가 같다). 빈 당시 가치에 대한 안내는 시트에서 보여 준다
    final lines = [
      [..._header(report, unit), t.tx_export.csv.moved(unit: unit.symbol)],
      for (final row in report.rows) [..._row(row, unit, currentBlockHeight, report.fiat), _moved(row, unit)],
    ];
    return '$bom${_join(lines)}\r\n';
  }

  /// Premium CSV: 무료 CSV의 11칸 뒤에 8칸과 옮긴 양 칸을 더한 거래 표, 빈 줄, 연도별 요약 표를 파일 하나에 담는다.
  /// 시세는 [quoteOn](이미 저장된 종가)과 리포트의 현재가만 쓴다
  static String buildPremium(
    TransactionReport report, {
    required BitcoinUnit unit,
    required int? currentBlockHeight,
    required HistoricalClose Function(FiatCode fiat, int utcDay) quoteOn,
    required DateTime now,
  }) {
    final h = t.tx_export.csv;
    final labels = t.transaction_detail_screen.fiat_value;
    final fiat = report.fiat;
    final code = fiat.code;
    final today = utcDay(now);

    // 시세는 소수 자리 그대로 적는다(적힌 시세 × 금액 = 적힌 가치)
    String close(double? price) {
      if (price == null) return '–';
      final exact = Decimal.parse(price.toString());
      return exact.toStringAsFixed(exact.scale > fiat.decimalDigits ? exact.scale : fiat.decimalDigits);
    }

    String basis(ReportRow row) {
      if (row.isPending) return labels.pending;
      if (!row.hasVerifiedBlockTime) return labels.unavailable;
      final day = utcDay(row.time);
      if (day >= today) return labels.tomorrow;
      final quote = quoteOn(fiat, day);
      return switch (quote.status) {
        CloseStatus.available when row.closeAtTime != null => TransactionValue.sourceLines(fiat, day, quote).join(', '),
        CloseStatus.awaitingClose => labels.tomorrow,
        CloseStatus.noRecord => labels.no_record,
        _ => labels.unavailable,
      };
    }

    // 거래 뒤 잔액: 줄의 순서(시각)와 따로, 확정 거래를 블록 높이 순서로 쌓고(블록 시각은 뒤바뀔 수 있다)
    // 승인 대기 거래를 그다음에 처음 본 시각 순서로 쌓는다. 같은 블록, 처음 본 시각이 같은 승인 대기 거래는
    // 묶어서 묶음을 다 반영한 뒤의 잔액을 쓴다(그 안의 순서를 지어내면 받기 전에 쓴 것처럼 음수가 나올 수 있다)
    final rows = report.rows;
    (int, int) slot(ReportRow row) => row.isPending ? (1, row.time.microsecondsSinceEpoch) : (0, row.blockHeight);
    final ordered = [...rows]..sort((a, b) {
      final (x, y) = (slot(a), slot(b));
      return x.$1 != y.$1 ? x.$1.compareTo(y.$1) : x.$2.compareTo(y.$2);
    });
    final balanceAfter = <(int, int), int>{};
    var balance = report.startHoldings;
    for (final row in ordered) {
      balanceAfter[slot(row)] = balance += row.net;
    }
    final transactions = [
      [
        ..._header(report, unit),
        h.fee_value(fiat: code),
        h.current_value(fiat: code),
        h.balance_after(unit: unit.symbol),
        h.close_at_time(fiat: code),
        h.change,
        h.block_height,
        h.fee_rate,
        h.basis,
        h.moved(unit: unit.symbol),
      ],
      for (final row in rows)
        [
          ..._row(row, unit, currentBlockHeight, fiat),
          row.fee == null ? '' : _fiat(row.feeValue, fiat),
          _fiat(TransactionReport.fiatValue(row.amount.abs(), report.currentPrice, fiat), fiat),
          amount(balanceAfter[slot(row)]!, unit),
          close(row.closeAtTime),
          // 표 계산 프로그램이 숫자로 읽게 %와 +는 붙이지 않는다
          TransactionReport.changePercent(row.closeAtTime, report.currentPrice)?.toString() ?? '–',
          row.isPending ? '' : '${row.blockHeight}',
          if (row.feeRateHundredths case final rate?) _fixed(rate, 2) else '',
          basis(row),
          _moved(row, unit),
        ],
    ];

    // 연도 줄: PDF의 연도별 표와 같은 계산([ReportYear.list])을 쓴다. 연말 값은 12월 31일(UTC) 종가,
    // 기간이 해 중간에서 끝나면 기간 끝 날의 종가(아직 없으면 –)
    final end = report.end;
    final years = [
      [
        h.year,
        h.received(unit: unit.symbol),
        h.received_value(fiat: code),
        h.sent(unit: unit.symbol),
        h.sent_value(fiat: code),
        h.fee(unit: unit.symbol),
        h.fee_value(fiat: code),
        h.year_end_holdings(unit: unit.symbol),
        h.year_end_close(fiat: code),
        h.year_end_value(fiat: code),
        h.missing_count,
      ],
      for (final y in ReportYear.list(
        rows: report.rows,
        start: report.start,
        end: end,
        startHoldings: report.startHoldings,
        today: today,
        fiat: fiat,
        closeOn: (day) => quoteOn(fiat, day).price,
      ))
        [
          y.partial ? h.year_until(year: y.year, month: end.month, day: end.day) : '${y.year}',
          amount(y.totals.received, unit),
          _fiat(y.totals.receivedValue, fiat),
          amount(y.totals.sent, unit),
          _fiat(y.totals.sentValue, fiat),
          amount(y.totals.fees, unit),
          _fiat(y.totals.feeValue, fiat),
          amount(y.holdings, unit),
          close(y.close),
          _fiat(y.value, fiat),
          '${y.totals.missing}',
        ],
    ];
    return '$bom${_join(transactions)}\r\n\r\n${_join(years)}\r\n';
  }
}
