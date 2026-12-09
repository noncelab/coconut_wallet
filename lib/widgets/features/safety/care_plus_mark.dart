import 'dart:math' as math;

import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/widgets/features/safety/care_plus_coconut.dart';
import 'package:flutter/material.dart';

double _phase(double ms, int from, int to, [Curve curve = Curves.easeOutCubic]) =>
    curve.transform(((ms - from) / (to - from)).clamp(0.0, 1.0));

class CarePlusWordmark extends StatelessWidget {
  const CarePlusWordmark({super.key, required this.motion});
  final Animation<double> motion;

  @override
  Widget build(BuildContext context) {
    final label = t.premium.name;
    final style = TextStyle(
      fontFamily: 'SpaceGrotesk',
      fontSize: 28,
      fontWeight: FontWeight.w700,
      height: 1.2,
      letterSpacing: -1.1,
      color: context.coconutColors.primaryText,
    );
    final plusStyle = style.copyWith(fontSize: 20);
    final textScaler = MediaQuery.textScalerOf(context);
    // ‘Coconut Care’가 가운데 오도록 왼쪽에도 + 글자 폭을 비워 둔다.
    final leftBearing = TextPainter.computeWidth(
      text: TextSpan(text: '+', style: plusStyle),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    );
    final text = Text.rich(
      TextSpan(
        text: label.substring(0, label.length - 1),
        children: [TextSpan(text: '+', style: plusStyle.copyWith(color: Colors.transparent))],
      ),
      style: style,
      maxLines: 1,
      softWrap: false,
    );
    final plus = Text('+', style: plusStyle, maxLines: 1);
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsets.only(left: leftBearing),
        child: AnimatedBuilder(
          animation: motion,
          builder: (context, _) {
            final ms = motion.value * CarePlusHeroMark.duration.inMilliseconds;
            final written = _phase(ms, 180, 520);
            final up = _phase(ms, 420, 595);
            final settle = _phase(ms, 595, 720, Curves.easeInOutCubic);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Opacity(
                  opacity: written,
                  child: Transform.translate(offset: Offset(0, 6 * (1 - written)), child: text),
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: Opacity(
                    opacity: _phase(ms, 420, 490),
                    child: Transform.scale(
                      scale: .4 + .75 * up - .15 * settle,
                      child: Transform.rotate(angle: math.pi / 2 * (1 - _phase(ms, 420, 720)), child: plus),
                    ),
                  ),
                ),
                Positioned(
                  right: -25,
                  top: -29,
                  child: IgnorePointer(
                    child: CustomPaint(
                      size: const Size(58, 48),
                      painter: _SparklePainter(_phase(ms, 420, 795, Curves.linear)),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SparklePainter extends CustomPainter {
  const _SparklePainter(this.progress);
  final double progress;
  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;
    const sparks = [
      (-2.70, 19.0, 2.0),
      (-2.23, 28.0, 2.7),
      (-1.58, 24.0, 1.7),
      (-.94, 29.0, 3.3),
      (-.43, 26.0, 2.1),
      (.06, 20.0, 1.7),
    ];
    for (final (index, (a, d, r)) in sparks.indexed) {
      final t = ((progress - .017 * index) / (1 - .017 * index)).clamp(0.0, 1.0);
      if (t <= 0 || t >= 1) continue;
      final reach = 4 + (d - 4) * Curves.easeOutCubic.transform(t);
      final center = Offset(25 + math.cos(a) * reach, 33 + math.sin(a) * reach);
      final fade = math.sin(math.pi * math.pow(t, .72));
      final s = r * fade;
      final star =
          Path()
            ..moveTo(center.dx, center.dy - s * 1.55)
            ..quadraticBezierTo(center.dx + .13 * s, center.dy - .13 * s, center.dx + s, center.dy)
            ..quadraticBezierTo(center.dx + .13 * s, center.dy + .13 * s, center.dx, center.dy + s * 1.55)
            ..quadraticBezierTo(center.dx - .13 * s, center.dy + .13 * s, center.dx - s, center.dy)
            ..quadraticBezierTo(center.dx - .13 * s, center.dy - .13 * s, center.dx, center.dy - s * 1.55)
            ..close();
      canvas.drawPath(star, Paint()..color = carePlusColors[1 + index % 4].withValues(alpha: fade));
    }
  }

  @override
  bool shouldRepaint(_SparklePainter old) => old.progress != progress;
}

class CarePlusHeroMark extends StatelessWidget {
  const CarePlusHeroMark({super.key, required this.motion, required this.phase});
  static const duration = Duration(milliseconds: 800);
  static const period = Duration(seconds: 6);
  final Animation<double> motion;
  final Animation<double> phase;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      // 72px 코코넛 윤곽은 무게중심이 오른쪽으로 2.35px 치우쳐 있다.
      Transform.translate(
        offset: const Offset(-2.35, 0),
        child: SizedBox(
          width: 144,
          height: 72,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Positioned(
                top: -36,
                left: 0,
                child: AnimatedBuilder(
                  animation: motion,
                  child: CarePlusAura(phase: phase),
                  builder: (_, child) {
                    final show = _phase(motion.value * duration.inMilliseconds, 0, 260);
                    return Opacity(opacity: show, child: child);
                  },
                ),
              ),
              AnimatedBuilder(
                animation: motion,
                child: CarePlusCoconut(size: 72, phase: phase),
                builder: (_, child) {
                  final ms = motion.value * duration.inMilliseconds;
                  final arrival = _phase(ms, 0, 260);
                  final nod = _phase(ms, 600, 700, Curves.easeInOut) - _phase(ms, 700, 800, Curves.easeInOut);
                  return Opacity(
                    opacity: arrival,
                    child: Transform.scale(scale: .9 + .1 * arrival + .04 * nod, child: child),
                  );
                },
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      FittedBox(fit: BoxFit.scaleDown, child: CarePlusWordmark(motion: motion)),
    ],
  );
}
