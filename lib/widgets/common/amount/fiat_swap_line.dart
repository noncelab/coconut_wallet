import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:flutter/material.dart';

class FiatSwapTransition extends StatelessWidget {
  const FiatSwapTransition({super.key, required this.fiatMode, required this.child, this.alignment = Alignment.center});

  static const duration = Duration(milliseconds: 300);
  static const curve = Curves.easeOutCubic;

  final bool fiatMode;
  final Widget child;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: duration,
    switchInCurve: curve,
    switchOutCurve: curve.flipped,
    transitionBuilder: _transition,
    layoutBuilder:
        (current, previous) => Stack(
          alignment: alignment,
          children: [for (final old in previous) ExcludeSemantics(child: old), if (current != null) current],
        ),
    child: KeyedSubtree(key: ValueKey(fiatMode), child: child),
  );

  static Widget _transition(Widget child, Animation<double> animation) =>
  // Compare the key's value, not its type: the glide keys its child with a ValueKey<Object>.
  slideFade(
    child,
    animation,
    fiat: switch (child.key) {
      ValueKey(value: true) => true,
      _ => false,
    },
  );

  static Widget slideFade(Widget child, Animation<double> animation, {required bool fiat}) {
    final direction = fiat ? 1 : -1;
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

/// Glides to the incoming width while keeping both values anchored to the same edge.
class FiatSwapGlide extends StatefulWidget {
  const FiatSwapGlide({
    super.key,
    required this.text,
    required this.child,
    this.fiatMode,
    this.switchKey,
    this.maxWidth = double.infinity,
  });

  final String text;
  final Widget child;
  // A button label only cross-fades. The amount also slides in the direction of the swap.
  final bool? fiatMode;
  // A button label cross-fades only when this changes; other label changes (a new bitcoin unit) swap at once.
  final Object? switchKey;
  final double maxWidth;

  Object get _switchKey => fiatMode ?? switchKey ?? text;

  @override
  State<FiatSwapGlide> createState() => _FiatSwapGlideState();
}

class _FiatSwapGlideState extends State<FiatSwapGlide> {
  Key? _sizeKey;

  @override
  void didUpdateWidget(FiatSwapGlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget._switchKey == widget._switchKey && oldWidget.text != widget.text) {
      // Start the display text at its intrinsic width on this very frame, even if typing interrupts a swap.
      _sizeKey = UniqueKey();
    }
  }

  @override
  Widget build(BuildContext context) {
    final fiat = widget.fiatMode;
    final alignment = fiat == null ? Alignment.center : Alignment.centerRight;
    return AnimatedSize(
      key: _sizeKey,
      duration: FiatSwapTransition.duration,
      curve: FiatSwapTransition.curve,
      alignment: alignment,
      clipBehavior: Clip.none,
      child: AnimatedSwitcher(
        duration: FiatSwapTransition.duration,
        switchInCurve: FiatSwapTransition.curve,
        switchOutCurve: FiatSwapTransition.curve.flipped,
        transitionBuilder: fiat == null ? AnimatedSwitcher.defaultTransitionBuilder : FiatSwapTransition._transition,
        layoutBuilder:
            (current, previous) => Stack(
              clipBehavior: Clip.none,
              alignment: alignment,
              children: [
                for (final old in previous)
                  Positioned.fill(
                    child: ExcludeSemantics(
                      child: OverflowBox(alignment: alignment, minWidth: 0, maxWidth: widget.maxWidth, child: old),
                    ),
                  ),
                if (current != null) current,
              ],
            ),
        child: KeyedSubtree(key: ValueKey(widget._switchKey), child: widget.child),
      ),
    );
  }
}

class FiatSwapButton extends StatelessWidget {
  const FiatSwapButton({
    super.key,
    required this.label,
    required this.fiatMode,
    required this.enabled,
    required this.onSwap,
    required this.height,
    required this.spacing,
    this.contentHeight,
  });

  final String label;
  final bool fiatMode;
  final bool enabled;
  final VoidCallback onSwap;
  final double height;
  final double spacing;
  final double? contentHeight;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final button = ShrinkAnimationButton(
      isActive: enabled,
      onPressed: onSwap,
      defaultColor: colors.surfaceButton,
      disabledColor: colors.surfaceButton,
      pressedOverlayColor: colors.surface,
      pressedOverlayOpacity: 0.8,
      borderRadius: 12,
      border: const Border(),
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Center(
          widthFactor: 1,
          child: FiatSwapGlide(
            text: label,
            switchKey: fiatMode,
            child: Text(label, maxLines: 1, style: CoconutTypography.body2_14_Bold.setColor(colors.surfaceButtonText)),
          ),
        ),
      ),
    );

    return TextFieldTapRegion(
      child: Semantics(
        container: true,
        button: true,
        enabled: enabled,
        label: t.swap_input_unit,
        value: label,
        excludeSemantics: true,
        onTap: enabled ? onSwap : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // Also absorb disabled taps so they cannot toggle the keyboard behind the button.
          onTap: enabled ? onSwap : () {},
          child: Container(
            height: height,
            constraints: const BoxConstraints(minWidth: 44),
            padding: EdgeInsets.only(left: spacing),
            child: Align(
              alignment: Alignment.topCenter,
              widthFactor: 1,
              child: SizedBox(
                height: contentHeight ?? height,
                child: Center(
                  widthFactor: 1,
                  child: MediaQuery.withNoTextScaling(child: Opacity(opacity: enabled ? 1 : 0.4, child: button)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class FiatSwapLine extends StatelessWidget {
  const FiatSwapLine({
    super.key,
    required this.fiatMode,
    required this.text,
    this.alignment = Alignment.center,
    this.padding = EdgeInsets.zero,
    this.lineHeight = height,
  });

  final bool fiatMode;
  final String? text;
  final Alignment alignment;
  final EdgeInsets padding;
  final double lineHeight;
  static const height = 44.0;

  bool get canSwap => text != null || fiatMode;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final shown = text ?? t.utility.p2p_calculator.offline_price_unavailable;
    final labelStyle =
        text == null
            ? CoconutTypography.body3_12.setColor(fiatMode ? colors.danger : colors.secondaryText)
            : CoconutTypography.body2_14_Number.setColor(colors.secondaryText);

    return TextFieldTapRegion(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: () {},
        child: SizedBox(
          width: double.infinity,
          height: lineHeight,
          child: Padding(
            padding: padding,
            child: FiatSwapTransition(
              fiatMode: fiatMode,
              alignment: alignment,
              child: Align(
                alignment: alignment,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: alignment,
                  child: Text(shown, maxLines: 1, style: labelStyle),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
