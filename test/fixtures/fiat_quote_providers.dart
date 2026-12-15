import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/extensions/int_extensions.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/utils/fiat_util.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class QuotePrices extends Fake with ChangeNotifier implements PriceProvider {
  QuotePrices({this.fiat = FiatCode.KRW, this.price = 145000000});

  final FiatCode fiat;
  int? price;
  bool stale = false;

  @override
  int? getBitcoinPriceForFiat(FiatCode fiatCode) => fiatCode == fiat ? price : null;

  @override
  bool isPriceStale(FiatCode fiatCode) => stale || fiatCode != fiat;

  @override
  String getFiatPrice(int satoshiAmount, {FiatCode? fiatCode, bool showCurrencySymbol = true}) {
    final target = fiatCode ?? fiat;
    final price = getBitcoinPriceForFiat(target);
    if (price == null || price <= 0) return '';
    final amount = FiatUtil.calculateFiatAmount(satoshiAmount, price).toThousandsSeparatedString();
    return showCurrencySymbol ? '${target.symbol} $amount' : amount;
  }

  void publish(int? nextPrice, {bool isStale = false}) {
    price = nextPrice;
    stale = isStale;
    notifyListeners();
  }
}

class QuoteConnectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  @override
  bool isInternetOn = true;

  void setOnline(bool online) {
    isInternetOn = online;
    notifyListeners();
  }
}
