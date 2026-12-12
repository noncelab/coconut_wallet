import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/utils/fiat_input_quote.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class LastPriceFiatText extends StatelessWidget {
  const LastPriceFiatText({
    super.key,
    required this.amountSats,
    required this.style,
    this.showApproximationSign = false,
    this.topSpacing = 0,
  });

  final int amountSats;
  final TextStyle style;
  final bool showApproximationSign;
  final double topSpacing;

  @override
  Widget build(BuildContext context) {
    final fiat = context.select((PreferenceProvider prefs) => prefs.selectedFiat);
    final online = context.select((ConnectivityProvider connectivity) => connectivity.isInternetOn);
    final price = context.select((PriceProvider prices) => prices.getBitcoinPriceForFiat(fiat));
    if (!online || price == null || price <= 0) return const SizedBox.shrink();

    final amount = FiatInputQuote(fiat, price).formatFiat(amountSats);
    return Padding(
      padding: EdgeInsets.only(top: topSpacing),
      child: FittedBox(fit: BoxFit.scaleDown, child: Text(showApproximationSign ? '≈ $amount' : amount, style: style)),
    );
  }
}
