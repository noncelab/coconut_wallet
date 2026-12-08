import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/view_model/send/air-gapped/unsigned_transaction_qr_view_model.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:flutter/material.dart';

/// Sets how much of a PSBT each frame of its animated QR carries.
class QrDensitySlider extends StatelessWidget {
  const QrDensitySlider({super.key, required this.viewModel});

  final UnsignedTransactionQrViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.0)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Container(
              constraints: const BoxConstraints(maxWidth: 100),
              child: Text(
                t.unsigned_tx_qr_screen.low_density_qr,
                style: CoconutTypography.body3_12.setColor(context.coconutColors.primaryText),
                textAlign: TextAlign.center,
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: context.coconutColors.switchTrackDisabled,
                  inactiveTrackColor: context.coconutColors.switchTrackDisabled,
                  trackHeight: 8,
                  thumbColor: context.coconutColors.secondaryText,
                  overlayColor: context.coconutColors.switchTrackDisabled.withValues(alpha: 0.2),
                  trackShape: const RoundedRectSliderTrackShape(),
                ),
                child: Slider(
                  value: viewModel.sliderValue,
                  min: 0,
                  max: 10.0,
                  divisions: 100,
                  onChanged: viewModel.updateSliderValue,
                  onChangeEnd: (double value) {
                    vibrateExtraLight();
                    viewModel.onSliderChangeEnd(value);
                  },
                ),
              ),
            ),
            Container(
              constraints: const BoxConstraints(maxWidth: 100),
              child: Text(
                t.unsigned_tx_qr_screen.high_density_qr,
                style: CoconutTypography.body3_12.setColor(context.coconutColors.primaryText),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
