import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

const yubikeyRecoveryCodeStyle = TextStyle(
  fontFamily: 'SpaceGrotesk',
  fontSize: 18,
  fontWeight: FontWeight.w500,
  fontFeatures: [FontFeature.slashedZero(), FontFeature.tabularFigures()],
);

/// The home balance easing, with the last group settling exactly one second after the first frame.
class YubikeyRecoveryReveal extends StatefulWidget {
  const YubikeyRecoveryReveal({super.key, required this.groups});

  final List<String> groups;

  @override
  State<YubikeyRecoveryReveal> createState() => _YubikeyRecoveryRevealState();
}

class _YubikeyRecoveryRevealState extends State<YubikeyRecoveryReveal>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _duration = Duration(seconds: 1);
  late final _animation = AnimationController(vsync: this, duration: _duration);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateMotion();
  }

  @override
  void didUpdateWidget(YubikeyRecoveryReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.groups, widget.groups)) {
      _animation.reset();
      _updateMotion();
    }
  }

  @override
  void didChangeAccessibilityFeatures() {
    if (mounted) _updateMotion();
  }

  void _updateMotion() {
    if (yubikeyReduceMotion(context)) {
      _animation.value = 1;
    } else if (!_animation.isCompleted && !_animation.isAnimating) {
      _animation.forward();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final dim = Color.lerp(colors.background, colors.primaryText, .52)!;
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        final width = (constraints.maxWidth - gap) / 2;
        return AnimatedBuilder(
          animation: _animation,
          builder: (context, _) {
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [for (final (index, group) in widget.groups.indexed) _card(context, index, group, width, dim)],
            );
          },
        );
      },
    );
  }

  Widget _card(BuildContext context, int index, String group, double width, Color dim) {
    final colors = context.coconutColors;
    final elapsed = _animation.value * _duration.inMilliseconds;
    final (visibleCode, settled) = rollYubikeyRecoveryGroup(group, index, elapsed);
    final number = '${index + 1}'.padLeft(2, '0');

    return SizedBox(
      width: width,
      child: Semantics(
        key: settled ? ValueKey('yubikey-recovery-group-$index') : null,
        excludeSemantics: true,
        label: settled ? group.split('').join(' ') : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(24), border: Border.all(color: colors.border)),
          child: Row(
            children: [
              Text(number, style: CoconutTypography.body3_12.setColor(colors.secondaryText)),
              const SizedBox(width: 6),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    children: [
                      for (final digit in visibleCode.split(''))
                        SizedBox(
                          width: MediaQuery.textScalerOf(context).scale(13),
                          child: Text(
                            digit,
                            textAlign: TextAlign.center,
                            style: yubikeyRecoveryCodeStyle.copyWith(color: settled ? colors.primaryText : dim),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

(String, bool) rollYubikeyRecoveryGroup(String group, int index, double elapsedMs) {
  final stop = 440 + index * 80;
  if (elapsedMs + .001 >= stop) return (group, true);
  final target = int.parse(group, radix: 16);
  final amount = Tween<double>(
    begin: (target ~/ 3).toDouble(),
    end: target.toDouble(),
  ).transform(Curves.easeOutCubic.transform((elapsedMs / stop).clamp(0, 1)));
  return (amount.toInt().toRadixString(16).toUpperCase().padLeft(4, '0'), false);
}
