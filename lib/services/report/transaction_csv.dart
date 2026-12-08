import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/extensions/int_extensions.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/report/transaction_report.dart';
import 'package:coconut_wallet/model/wallet/transaction_value.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/utils/balance_format_util.dart';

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
  static String amount(int sats, BitcoinUnit unit) =>
      unit.isBtcUnit ? UnitUtil.convertSatoshiToBitcoin(sats).toStringAsFixed(8) : '$sats';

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

  static List<String> _row(ReportRow row, BitcoinUnit unit, int? currentBlockHeight) => [
    isoLocal(row.time),
    text(row.walletLabel),
    reportTypeLabel(row.type),
    amount(row.amount, unit),
    row.fee == null ? '' : amount(row.fee!, unit),
    _fiat(row.valueAtTime),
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

  static String _fiat(int? value) => value?.toThousandsSeparatedString() ?? '–';

  static String _join(List<List<String>> lines) => lines.map((line) => line.map(_cell).join(',')).join('\r\n');

  static String build(TransactionReport report, {required BitcoinUnit unit, required int? currentBlockHeight}) {
    // 머리글과 거래 줄만 쓴다(줄마다 칸 수가 같다). 빈 당시 가치에 대한 안내는 시트에서 보여 준다
    final lines = [_header(report, unit), for (final row in report.rows) _row(row, unit, currentBlockHeight)];
    return '$bom${_join(lines)}\r\n';
  }

  /// Premium CSV: 무료 CSV의 11칸 뒤에 8칸을 더한 거래 표, 빈 줄, 연도별 요약 표를 파일 하나에 담는다.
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
    const oneBtc = 100000000;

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
      ],
      for (final row in rows)
        [
          ..._row(row, unit, currentBlockHeight),
          row.fee == null ? '' : _fiat(TransactionReport.fiatValue(row.fee!, row.closeAtTime)),
          _fiat(TransactionReport.fiatValue(row.amount.abs(), report.currentPrice)),
          amount(balanceAfter[slot(row)]!, unit),
          _fiat(TransactionReport.fiatValue(oneBtc, row.closeAtTime)),
          // 표 계산 프로그램이 숫자로 읽게 %와 +는 붙이지 않는다
          TransactionReport.changePercent(row.closeAtTime, report.currentPrice)?.toString() ?? '–',
          row.isPending ? '' : '${row.blockHeight}',
          row.feeRate?.toString() ?? '',
          basis(row),
        ],
    ];

    // 연도 줄: 기간에 걸친 해마다 기간 안의 거래만 더한다. 연말 값은 12월 31일(UTC) 종가,
    // 기간이 해 중간에서 끝나면 기간 끝 날의 종가(아직 없으면 –)
    String sum(int? value, int sats) => value == null && sats == 0 ? '0' : _fiat(value);
    var holdings = report.startHoldings;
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
      for (var year = report.start.year; year <= end.year; year++)
        () {
          final rows = report.rows.where((r) => r.time.year == year).toList();
          final totals = ReportTotals(rows);
          holdings += rows.fold(0, (sum, r) => sum + r.net);
          final partial = year == end.year && !(end.month == 12 && end.day == 31);
          final day = utcDay(partial ? DateTime.utc(year, end.month, end.day) : DateTime.utc(year, 12, 31));
          final close = day >= today ? null : quoteOn(fiat, day).price;
          return [
            partial ? h.year_until(year: year, month: end.month, day: end.day) : '$year',
            amount(totals.received, unit),
            sum(totals.receivedValue, totals.received),
            amount(totals.sent, unit),
            sum(totals.sentValue, totals.sent),
            amount(totals.fees, unit),
            sum(totals.feeValue, totals.fees),
            amount(holdings, unit),
            _fiat(TransactionReport.fiatValue(oneBtc, close)),
            _fiat(TransactionReport.fiatValue(holdings, close)),
            '${totals.missing}',
          ];
        }(),
    ];
    return '$bom${_join(transactions)}\r\n\r\n${_join(years)}\r\n';
  }
}
