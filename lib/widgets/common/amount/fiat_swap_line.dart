import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

class FiatSwapTransition extends StatelessWidget {
  const FiatSwapTransition({super.key, required this.fiatMode, required this.child});

  final bool fiatMode;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 300),
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeOutCubic.flipped,
    transitionBuilder: _transition,
    child: KeyedSubtree(key: ValueKey(fiatMode), child: child),
  );

  static Widget _transition(Widget child, Animation<double> animation) {
    final direction = child.key == const ValueKey(true) ? 1 : -1;
    return FadeTransition(
      opacity: animation,
      child: AnimatedBuilder(
        animation: animation,
        builder:
            (_, content) =>
                Transform.translate(offset: Offset(0, direction * 6 * (1 - animation.value)), child: content),
        child: child,
      ),
    );
  }
}

class FiatSwapLine extends StatelessWidget {
  const FiatSwapLine({super.key, required this.fiatMode, required this.text, required this.onSwap});

  final bool fiatMode;
  final String? text;
  static const height = 44.0;
  final VoidCallback? onSwap;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final enabled = text != null || fiatMode;
    final shown = text ?? t.utility.p2p_calculator.offline_price_unavailable;
    final labelStyle =
        text == null
            ? CoconutTypography.body3_12.setColor(fiatMode ? colors.danger : colors.secondaryText)
            : CoconutTypography.body2_14_Number.setColor(colors.secondaryText);

    final label = FittedBox(fit: BoxFit.scaleDown, child: Text(shown, maxLines: 1, style: labelStyle));
    final swap = onSwap;
    if (swap == null) {
      return SizedBox(width: double.infinity, height: height, child: Center(child: label));
    }

    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: t.swap_input_unit,
      value: shown,
      excludeSemantics: true,
      onTap: enabled ? swap : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? swap : () {},
        child: SizedBox(
          width: double.infinity,
          height: height,
          child: FiatSwapTransition(
            fiatMode: fiatMode,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(child: label),
                const SizedBox(width: 8),
                Opacity(
                  opacity: enabled ? 1 : 0.4,
                  child: ShrinkAnimationButton(
                    isActive: enabled,
                    onPressed: swap,
                    defaultColor: colors.surfaceButton,
                    disabledColor: colors.surfaceButton,
                    pressedOverlayColor: colors.surfacePressOverlay,
                    borderRadius: 8,
                    border: const Border(),
                    childBuilder:
                        (_, pressed) => SizedBox.square(
                          dimension: 28,
                          child: Center(
                            child: SvgPicture.asset(
                              CommonNavigationIconPath.arrowTopDown,
                              width: 18,
                              height: 18,
                              colorFilter: ColorFilter.mode(
                                pressed ? colors.iconPrimary : colors.iconSecondary,
                                BlendMode.srcIn,
                              ),
                            ),
                          ),
                        ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
