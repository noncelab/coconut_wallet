import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

const carePlusColors = [
  Color(0xFF5A68DB),
  Color(0xFF67C9FC),
  Color(0xFFB8D9FF),
  Color(0xFF9B86ED),
  Color(0xFFF4ADDB),
  Color(0xFF9A79E4),
  Color(0xFF6268DB),
];

class CarePlusCoconut extends StatelessWidget {
  const CarePlusCoconut({
    super.key,
    required this.size,
    this.phase = const AlwaysStoppedAnimation(0),
    this.glow = false,
  });
  final double size;
  final Animation<double> phase;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final silhouette = SvgPicture.asset(
      AppIconPath.coconutMainnet,
      width: size,
      height: size,
      excludeFromSemantics: true,
    );
    const palette = carePlusColors;
    // 밝은 바탕에서도 16px 코코넛의 가는 테두리가 보이도록 대비를 높인다.
    final shell =
        size <= 16 && Theme.of(context).brightness == Brightness.light
            ? [for (final stop in palette) Color.lerp(stop, palette.first, .32)!]
            : palette;
    final coconut = AnimatedBuilder(
      animation: phase,
      child: phase is AlwaysStoppedAnimation<double> ? silhouette : RepaintBoundary(child: silhouette),
      builder: (_, child) {
        final angle = phase.value * 2 * math.pi;
        final drift = .30 * math.sin(angle);
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback:
              (r) => LinearGradient(
                begin: Alignment(-1.10 + drift, -.80 + .26 * math.cos(angle)),
                end: Alignment(.94 + drift, 1.04 - .18 * math.cos(angle)),
                colors: shell,
                stops: const [0, .17, .36, .49, .64, .83, 1],
              ).createShader(r),
          child: child,
        );
      },
    );
    if (!glow) return coconut;
    final light = Theme.of(context).brightness == Brightness.light;
    final inset = -size * (light ? .14 : .22);
    const colors = carePlusColors;
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          left: inset,
          right: inset,
          top: inset,
          bottom: inset,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                colors: [
                  colors[1].withValues(alpha: 0),
                  colors[1].withValues(alpha: 0),
                  colors[1].withValues(alpha: light ? .14 : .22),
                  colors[3].withValues(alpha: light ? .11 : .18),
                  colors[3].withValues(alpha: 0),
                ],
                stops: const [0, .49, .60, .71, 1],
              ),
            ),
          ),
        ),
        coconut,
      ],
    );
  }
}

class CarePlusAura extends StatefulWidget {
  const CarePlusAura({super.key, required this.phase});
  final Animation<double> phase;
  static ui.FragmentProgram? _loaded;
  static final Future<ui.FragmentProgram?> program = _preload();

  static Future<ui.FragmentProgram?> _preload() async {
    try {
      return _loaded = await ui.FragmentProgram.fromAsset('shaders/care_plus_aura.frag');
    } catch (_) {
      // 셰이더를 지원하지 않는 환경에서는 정적인 그라데이션을 쓴다.
      return null;
    }
  }

  @override
  State<CarePlusAura> createState() => _CarePlusAuraState();
}

class _CarePlusAuraState extends State<CarePlusAura> {
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    final loaded = CarePlusAura._loaded;
    if (loaded != null) {
      _shader = loaded.fragmentShader();
      return;
    }
    CarePlusAura.program.then((program) {
      if (mounted && program != null) setState(() => _shader = program.fragmentShader());
    });
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: const Size.square(144),
      painter: _AuraPainter(widget.phase, _shader, Theme.of(context).brightness == Brightness.light),
    ),
  );
}

class _AuraPainter extends CustomPainter {
  _AuraPainter(this.phase, this.shader, this.light) : super(repaint: phase);
  final Animation<double> phase;
  final ui.FragmentShader? shader;
  final bool light;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final effect = shader;
    if (effect == null) {
      const colors = carePlusColors;
      final ink = colors[2];
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              ink.withValues(alpha: light ? .045 : .14),
              colors[1].withValues(alpha: light ? .10 : .24),
              ink.withValues(alpha: 0),
            ],
            stops: [0, .48, light ? .66 : .89],
          ).createShader(rect),
      );
      return;
    }
    effect
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, phase.value)
      ..setFloat(3, light ? 1 : 0);
    canvas.drawRect(rect, Paint()..shader = effect);
  }

  @override
  bool shouldRepaint(_AuraPainter old) => old.shader != shader || old.phase != phase || old.light != light;
}
