import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/extensions/int_extensions.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/report/transaction_report.dart';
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

  static String build(TransactionReport report, {required BitcoinUnit unit, required int? currentBlockHeight}) {
    final h = t.tx_export.csv;
    final lines = <List<String>>[
      [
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
      ],
      for (final row in report.rows)
        [
          isoLocal(row.time),
          text(row.walletLabel),
          reportTypeLabel(row.type),
          amount(row.amount, unit),
          row.fee == null ? '' : amount(row.fee!, unit),
          row.valueAtTime?.toThousandsSeparatedString() ?? '–',
          text(row.memo),
          text(row.tags.join(' ')),
          text(row.address),
          row.txid,
          row.isPending
              ? '0'
              : currentBlockHeight == null || currentBlockHeight < row.blockHeight
              ? ''
              : '${currentBlockHeight - row.blockHeight + 1}',
        ],
    ];
    // 머리글과 거래 줄만 쓴다(줄마다 칸 수가 같다). 빈 당시 가치에 대한 안내는 시트에서 보여 준다
    return '$bom${lines.map((line) => line.map(_cell).join(',')).join('\r\n')}\r\n';
  }
}
