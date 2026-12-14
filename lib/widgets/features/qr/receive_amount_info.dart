import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_price.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class ReceiveAmountInfo extends StatelessWidget {
  const ReceiveAmountInfo({super.key, required this.amountSats});

  final int amountSats;

  @override
  Widget build(BuildContext context) {
    final unit = context.select((PreferenceProvider prefs) => prefs.currentUnit);
    final colors = context.coconutColors;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            t.address_list_screen.receive_amount,
            textAlign: TextAlign.center,
            style: CoconutTypography.body2_14.setColor(colors.secondaryText),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              unit.displayBitcoinAmount(amountSats, withUnit: true),
              style: CoconutTypography.heading4_18_NumberBold.setColor(colors.primaryText),
            ),
          ),
          FiatPrice(
            satoshiAmount: amountSats,
            textStyle: CoconutTypography.body2_14_Number.setColor(colors.secondaryText),
            roundToMinorUnit: true,
            showApproximationSign: true,
            topSpacing: 4,
          ),
        ],
      ),
    );
  }
}
