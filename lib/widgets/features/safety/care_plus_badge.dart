import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_design_system/coconut_design_system.dart' show CoconutTypography;
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/widgets/features/safety/care_plus_coconut.dart';
import 'package:flutter/material.dart';

/// 같은 글줄을 겹쳐서 번역된 상태 문구의 자간은 유지하고 +만 올린다.
class CarePlusLabel extends StatelessWidget {
  const CarePlusLabel({super.key, required this.label, this.semanticsLabel, required this.style});
  final TextStyle style;
  final String label;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final style = this.style.copyWith(color: context.coconutColors.primaryText);
    final index = label.indexOf('+');
    if (index < 0) return Text(label, style: style, semanticsLabel: semanticsLabel);
    const transparent = TextStyle(color: Colors.transparent);
    final rise = MediaQuery.textScalerOf(context).scale(style.fontSize!) * .10;
    TextSpan run(bool plus) => TextSpan(
      children: [
        TextSpan(text: label.substring(0, index), style: plus ? transparent : null),
        TextSpan(text: '+', style: plus ? null : transparent),
        TextSpan(text: label.substring(index + 1), style: plus ? transparent : null),
      ],
      style: DefaultTextStyle.of(context).style.merge(style),
    );
    return Semantics(
      label: semanticsLabel ?? label,
      excludeSemantics: true,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Text.rich(run(false), style: style, maxLines: 1, softWrap: false),
          Positioned.fill(
            child: Transform.translate(
              offset: Offset(0, -rise),
              child: RichText(
                text: run(true),
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class CarePlusBadge extends StatelessWidget {
  const CarePlusBadge({super.key, this.active = false, this.sheen});
  final bool active;
  final Animation<double>? sheen;
  static const radius = BorderRadius.all(Radius.circular(20));
  static const sweepDuration = Duration(milliseconds: 640);

  @override
  Widget build(BuildContext context) {
    final style = CoconutTypography.body2_14_Bold;
    final scaledType = MediaQuery.textScalerOf(context).scale(style.fontSize!);
    return CustomPaint(
      foregroundPainter: _BadgeFinish(light: Theme.of(context).brightness == Brightness.light, sheen: sheen),
      child: DecoratedBox(
        decoration: BoxDecoration(color: context.coconutColors.surfaceMuted, borderRadius: radius),
        child: Padding(
          // 좌우와 상하 여백에 테두리 1px를 포함한다.
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CarePlusCoconut(size: math.max(20, scaledType), glow: active),
              const SizedBox(width: 4),
              Flexible(
                child: SizedBox(
                  height: (scaledType * style.height!).roundToDouble(),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: CarePlusLabel(
                      style: style,
                      label: active ? t.premium.subscription.active_title : t.premium.badge,
                      semanticsLabel: active ? t.premium.subscription.active_title : t.premium.name,
                    ),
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

class _BadgeFinish extends CustomPainter {
  _BadgeFinish({required this.light, required this.sheen}) : super(repaint: sheen);

  final bool light;
  final Animation<double>? sheen;

  static const _darkRim = LinearGradient(colors: [Color(0xFF598EB2), Color(0xFF8973AF), Color(0xFFAC789E)]);
  static const _lightRim = LinearGradient(colors: [Color(0xFF3D85AF), Color(0xFF896CBA), Color(0xFFAE6598)]);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shape = CarePlusBadge.radius.toRRect(rect);
    canvas.drawRRect(
      shape.deflate(.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = (light ? _lightRim : _darkRim).createShader(rect),
    );
    final t = sheen?.value ?? 0;
    if (t <= 0 || t >= 1) return;
    final width = math.max(24.0, size.width * .29);
    final x = -width * .55 + (size.width + width * 1.10) * t;
    final center = Offset(x, size.height / 2);
    final half = Offset(width / 2, -width * .16);
    final refraction = light ? const Color(0x534E78C7) : const Color(0x6BF4EEFF);
    canvas.drawRRect(
      shape,
      Paint()
        ..shader = ui.Gradient.linear(
          center - half,
          center + half,
          [Colors.transparent, const Color(0x145AC4EF), refraction, const Color(0x21BC9DE4), Colors.transparent],
          const [0, .27, .52, .70, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(_BadgeFinish old) => old.light != light || old.sheen != sheen;
}
