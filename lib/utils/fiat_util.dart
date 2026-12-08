import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/extensions/int_extensions.dart';
import 'package:decimal/decimal.dart';

class FiatUtil {
  static final _satsPerBtc = Decimal.fromInt(100000000);

  /// 통화의 정수 단위로, 0 쪽으로 자른다. double로 곱하면 딱 떨어지는 값이 1 작게 나와서
  /// (0.7 BTC × 5,477,000 = 3,833,899.99…) 정확한 수로 곱한 뒤 자른다
  static int calculateFiatAmount(int satoshiAmount, num exchangeRate) {
    final product = Decimal.fromInt(satoshiAmount) * Decimal.parse(exchangeRate.toString());
    return (product / _satsPerBtc).truncate().toInt();
  }

  /// 통화의 최소 단위(예: 센트) 정수. 정확한 수로 계산하고 0.5는 0에서 먼 쪽으로 반올림한다.
  /// 리포트(CSV·PDF)의 당시 가치와 현재 가치가 이 값을 쓴다
  static int calculateFiatMinorUnits(int satoshiAmount, num exchangeRate, FiatCode fiat) {
    final product =
        Decimal.fromInt(satoshiAmount) *
        Decimal.parse(exchangeRate.toString()) *
        Decimal.fromInt(fiat.minorUnitsPerWhole);
    return (product / _satsPerBtc).round().toInt();
  }

  static String formatSatoshiAmount(
    int satoshiAmount,
    num bitcoinPrice,
    FiatCode fiat, {
    bool showCurrencySymbol = true,
  }) {
    final amount = calculateFiatAmount(satoshiAmount, bitcoinPrice).toThousandsSeparatedString();
    return showCurrencySymbol ? '${fiat.symbol} $amount' : amount;
  }

  /// 통화 최소단위(minor unit, 예: cent) 정수를 통화별 표시 형식의 문자열로 변환한다.
  /// 예: USD 5025 -> "50.25", KRW 50000 -> "50,000"
  static String formatMinorUnits(int minorUnits, FiatCode fiatCode) {
    final decimalDigits = fiatCode.decimalDigits;
    if (decimalDigits == 0) {
      return minorUnits.toThousandsSeparatedString();
    }

    final divisor = fiatCode.minorUnitsPerWhole;
    final isNegative = minorUnits < 0;
    final absMinorUnits = minorUnits.abs();
    final wholePart = absMinorUnits ~/ divisor;
    final fractionPart = (absMinorUnits % divisor).toString().padLeft(decimalDigits, '0');
    final sign = isNegative ? '-' : '';

    return '$sign${wholePart.toThousandsSeparatedString()}${NumberFormatConfig.instance.decimalSeparator}$fractionPart';
  }
}
