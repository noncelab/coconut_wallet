import 'dart:async';

import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/constants/consensus_constants.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/utils/fiat_util.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

@immutable
class FiatInputQuote {
  const FiatInputQuote(this.fiat, this.price) : assert(price > 0);

  final FiatCode fiat;
  final int price;
  static final _satsPerBitcoin = BigInt.from(100000000);
  BigInt get _minorUnitsPerBitcoin => BigInt.from(price) * BigInt.from(fiat.minorUnitsPerWhole);

  static FiatInputQuote? current({required FiatCode fiat, required PriceProvider prices, required bool isOnline}) {
    final price = prices.getBitcoinPriceForFiat(fiat);
    if (!isOnline || price == null || price <= 0 || prices.isPriceStale(fiat)) return null;
    return FiatInputQuote(fiat, price);
  }

  static BigInt _roundHalfUp(BigInt numerator, BigInt denominator) => (numerator + (denominator >> 1)) ~/ denominator;

  int? satsFromFiatText(String text) {
    final normalized = normalizeNumTextForNumParsing(text);
    if (normalized.isEmpty) return null;
    final parts = normalized.split('.');
    final fraction = parts.length > 1 ? parts.last : '';
    if (parts.length > 2 || fraction.length > fiat.decimalDigits) return null;
    final whole = parts.first.isEmpty ? '0' : parts.first;
    final minorUnits = BigInt.tryParse(whole + fraction.padRight(fiat.decimalDigits, '0'), radix: 10);
    if (minorUnits == null || minorUnits.isNegative) return null;
    final sats = _roundHalfUp(minorUnits * _satsPerBitcoin, _minorUnitsPerBitcoin);
    return sats > BigInt.from(kMaxSupplySats) ? null : sats.toInt();
  }

  BigInt _roundedMinorUnits(int sats) => _roundHalfUp(BigInt.from(sats) * _minorUnitsPerBitcoin, _satsPerBitcoin);

  String fiatInputText(int sats) {
    final minor = _roundedMinorUnits(sats);
    if (minor.isValidInt) return FiatUtil.formatMinorUnits(minor.toInt(), fiat);

    // A valid BTC amount can exceed 64 bits in fiat minor units. Format the whole part before narrowing.
    final scale = BigInt.from(fiat.minorUnitsPerWhole);
    final whole = formatBigIntWithAppLanguageLocale(minor ~/ scale, 0);
    final remainder = (minor.abs() % scale).toInt();
    final fractionalSuffix = FiatUtil.formatMinorUnits(remainder, fiat).substring(1); // Drop the leading zero.
    return whole + fractionalSuffix;
  }

  String formatFiat(int sats) => '${fiat.symbol} ${fiatInputText(sats)}';

  @override
  bool operator ==(Object other) => other is FiatInputQuote && other.fiat == fiat && other.price == price;

  @override
  int get hashCode => Object.hash(fiat, price);
}

class FiatInputQuoteNotifier extends ValueNotifier<FiatInputQuote?> {
  FiatInputQuoteNotifier({required this.fiat, required this.prices, required this.connectivity})
    : super(FiatInputQuote.current(fiat: fiat, prices: prices, isOnline: connectivity.isInternetOn)) {
    prices.addListener(refresh);
    connectivity.addListener(refresh);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => refresh());
  }

  final FiatCode fiat;
  final PriceProvider prices;
  final ConnectivityProvider connectivity;
  late final Timer _timer;

  FiatInputQuote? readCurrent() =>
      FiatInputQuote.current(fiat: fiat, prices: prices, isOnline: connectivity.isInternetOn);

  FiatInputQuote? refresh() => value = readCurrent();

  @override
  void dispose() {
    _timer.cancel();
    prices.removeListener(refresh);
    connectivity.removeListener(refresh);
    super.dispose();
  }
}

class FiatSupplyCapFormatter extends TextInputFormatter {
  const FiatSupplyCapFormatter(this.quote);

  final FiatInputQuote? Function() quote;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (newValue.text.isEmpty) return newValue;
    final current = quote();
    return current == null || current.satsFromFiatText(newValue.text) != null ? newValue : oldValue;
  }
}
