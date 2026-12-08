import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/utils/fiat_util.dart';
import 'package:coconut_wallet/utils/numeric_input_formatters.dart';
import 'package:decimal/decimal.dart';

class TransactionValue {
  const TransactionValue(this.atTime, this.current, this.change, this.basis);
  final String atTime;
  final String current;
  final BigInt? change;
  final String basis;

  String? get changeLabel {
    if (change == null) return null;
    final text = formatIntWithGroupingSeparator(change.toString(), NumberFormatConfig.instance.groupingSeparator);
    return '${change!.sign > 0 ? '+' : ''}$text%';
  }

  /// 시세 출처와 날짜, 환산 통화면 환율 기준일까지(Premium CSV의 시세 기준 칸도 같은 문구를 쓴다)
  static List<String> sourceLines(FiatCode fiat, int day, HistoricalClose quote) {
    final labels = t.transaction_detail_screen.fiat_value;
    final market =
        usesFx(fiat, day)
            ? labels.fx_source
            : switch (fiat) {
              FiatCode.USD => 'Binance BTC/USDT (USDT ≈ USD)',
              FiatCode.EUR => 'Binance BTC/EUR',
              FiatCode.KRW => 'Upbit KRW-BTC',
              _ => 'bitFlyer BTC_JPY',
            };
    return [
      labels.source(date: isoDay(day), market: market),
      if (quote.fxReferenceDay != null) labels.fx_date(date: isoDay(quote.fxReferenceDay!)),
    ];
  }

  factory TransactionValue.forRecord(
    TransactionRecord tx,
    FiatCode fiat,
    PriceHistoryQuotes? history, {
    required int? currentPrice,
    required bool amountKnown,
    bool blockTimePending = false,
  }) {
    final labels = t.transaction_detail_screen.fiat_value;
    final sats = tx.amount.abs();
    final current =
        amountKnown && currentPrice != null && currentPrice > 0
            ? FiatUtil.formatSatoshiAmount(sats, currentPrice, fiat)
            : '–';
    if (tx.blockHeight <= 0) return TransactionValue(labels.pending, current, null, labels.basis);
    if (!tx.hasVerifiedBlockTime) {
      return TransactionValue(blockTimePending ? labels.checking : labels.unavailable, current, null, labels.basis);
    }

    final day = utcDay(tx.timestamp);
    final quote = history?.closeOn(fiat, day) ?? const HistoricalClose(CloseStatus.unavailable);
    final basis = [labels.basis, ...sourceLines(fiat, day, quote)].join('\n');
    final atTime = switch (quote.status) {
      CloseStatus.awaitingClose => labels.tomorrow,
      CloseStatus.noRecord => labels.no_record,
      CloseStatus.available when amountKnown => FiatUtil.formatSatoshiAmount(sats, quote.price!, fiat),
      _ => labels.unavailable,
    };
    BigInt? change;
    if (quote.price != null && amountKnown && sats != 0 && currentPrice != null && currentPrice > 0) {
      final historical = Decimal.parse(quote.price.toString());
      change = ((Decimal.fromInt(currentPrice) - historical) * Decimal.fromInt(100) / historical).round();
    }
    return TransactionValue(atTime, current, change, basis);
  }
}
