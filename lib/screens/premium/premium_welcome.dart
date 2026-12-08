import 'package:coconut_design_system/coconut_design_system.dart'
    hide CoconutToast, CoconutToastLevel, CoconutUnderlinedButton;
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/premium/premium_intro.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_guide_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

double _seg(double t, double a, double b, [Curve curve = Curves.easeOutCubic]) =>
    curve.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

/// 구독 완료 환영 화면. 화면이 다 들어온 뒤 한 번(1.2초) 움직인다: 다이아에 불이 켜지고 고리와 별빛이 퍼진 뒤
/// 체크가 그려지고, 이제 쓸 수 있는 기능이 차례로 켜진다. 글은 처음부터 다 보이고 크기는 바뀌지 않는다.
/// 동작 줄이기면 처음부터 완성된 모습
class PremiumWelcomePage extends StatefulWidget {
  const PremiumWelcomePage({super.key, required this.featured, required this.fromReport, required this.onButton});

  /// 들어온 경로의 기능(`premiumFeaturedFor`). 목록 맨 앞에 온다
  final List<PremiumFeature> featured;

  /// 리포트에서 결제했으면 버튼이 곧 PDF 만들기다
  final bool fromReport;
  final VoidCallback onButton;

  @override
  State<PremiumWelcomePage> createState() => _PremiumWelcomePageState();
}

class _PremiumWelcomePageState extends State<PremiumWelcomePage> with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));
  VoidCallback? _cancelSettle;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (safetyReduceMotion(context)) _motion.value = 1;
    _cancelSettle ??= whenRouteSettled(context, () {
      if (!mounted) return;
      vibrateLight();
      if (!_motion.isCompleted) _motion.forward();
    });
  }

  @override
  void dispose() {
    _cancelSettle?.call();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    // 전부 늘어놓지 않는다: 들어온 경로의 기능이 먼저, 그 밖에는 값을 내는 이유가 되는 것(사고 대응, 비상 이동, PDF 리포트)만.
    // 리포트는 바로 아래에 다음 할 일 카드가 있어 두 줄, 그 밖에는 세 줄
    final shown = <PremiumFeature>{
      ...widget.featured,
      PremiumFeature.respond,
      PremiumFeature.rescue,
      PremiumFeature.pdf,
    }.take(widget.fromReport ? 2 : 3).toList(growable: false);
    return SafetyResultPage(
      title: t.premium.purchased.title,
      description: t.premium.purchased.body,
      topInset: 0,
      icon: _WelcomeMark(motion: _motion),
      badge: const _Wordmark(key: Key('premium-result-mark')),
      buttonText: widget.fromReport ? t.premium.purchased.report_button : t.confirm,
      onButton: widget.onButton,
      children: [
        Container(
          key: const Key('premium-result-features'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(16)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 꾸밈보다 이 줄이 먼저 읽힌다: 카드 안에서 가장 큰 글
              Semantics(
                header: true,
                child: Text(
                  safetyKoText(t.premium.purchased.now_title),
                  style: CoconutTypography.body1_16_Bold.setColor(colors.primaryText),
                ),
              ),
              CoconutLayout.spacing_100h,
              for (final (index, feature) in shown.indexed)
                _FeatureRow(feature: feature, motion: _motion, from: .5 + .12 * index),
            ],
          ),
        ),
        if (widget.fromReport) ...[
          CoconutLayout.spacing_200h,
          // 지금 할 다음 일: 이 화면에서 가장 눈에 띄는 카드(링)
          PremiumSurface(
            radius: 16,
            ringWidth: 1,
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: safetyIconTop(context, CoconutTypography.body2_14, 24), right: 10),
                  child: SvgPicture.asset(
                    PremiumFeature.pdf.iconPath,
                    width: 24,
                    height: 24,
                    // 꾸밈 그림: 화면 읽기는 옆의 글만 읽는다
                    excludeFromSemantics: true,
                    colorFilter: ColorFilter.mode(colors.premiumText, BlendMode.srcIn),
                  ),
                ),
                Expanded(
                  child: Text(
                    safetyKoText(t.premium.purchased.report_hint),
                    key: const Key('premium-result-report-hint'),
                    style: CoconutTypography.body2_14.setColor(colors.primaryText),
                  ),
                ),
              ],
            ),
          ),
        ],
        CoconutLayout.spacing_200h,
        // POLISH §4 D9: 목적지를 정해야 초안이 생긴다(정하는 곳 안내)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            safetyKoText(t.premium.purchased.rescue_hint),
            key: const Key('premium-result-rescue-hint'),
            textAlign: TextAlign.center,
            style: CoconutTypography.body3_12.setColor(colors.secondaryText),
          ),
        ),
      ],
    );
  }
}

/// 다이아 아래 큰 Premium 표시(칩보다 큰 글자, 다이아는 바로 위에 있어 글자만)
class _Wordmark extends StatelessWidget {
  const _Wordmark({super.key});

  @override
  Widget build(BuildContext context) => PremiumSurface(
    radius: 20,
    ringWidth: 1,
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
    child: Text(t.premium.name, style: CoconutTypography.body2_14_Bold.setColor(context.coconutColors.premiumText)),
  );
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({required this.feature, required this.motion, required this.from});

  final PremiumFeature feature;
  final Animation<double> motion;
  final double from;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final style = CoconutTypography.body2_14_Bold;
    final top = safetyIconTop(context, style, 20);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: top, right: 10),
              child: AnimatedBuilder(
                animation: motion,
                builder:
                    (context, _) => SvgPicture.asset(
                      feature.iconPath,
                      width: 20,
                      height: 20,
                      excludeFromSemantics: true,
                      colorFilter: ColorFilter.mode(
                        Color.lerp(colors.iconSecondary, colors.premiumText, _seg(motion.value, from, from + .2))!,
                        BlendMode.srcIn,
                      ),
                    ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(safetyKoText(feature.title), style: style.setColor(colors.primaryText)),
                  const SizedBox(height: 2),
                  Text(safetyKoText(feature.body), style: CoconutTypography.body3_12.setColor(colors.secondaryText)),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.only(top: top + 2, left: 10),
              child: ExcludeSemantics(
                child: RepaintBoundary(
                  child: CustomPaint(
                    size: const Size.square(16),
                    painter: _CheckPainter(motion, from: from + .04, to: from + .24, color: colors.premiumText),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 체크를 왼쪽부터 그린다(24 격자 기준 선 2, 둥근 끝)
class _CheckPainter extends CustomPainter {
  _CheckPainter(this.motion, {required this.from, required this.to, required this.color, this.width = 2})
    : super(repaint: motion);

  final Animation<double> motion;
  final double from;
  final double to;
  final Color color;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final v = _seg(motion.value, from, to, Curves.easeInOutCubic);
    if (v <= 0) return;
    final s = size.width;
    final path =
        Path()
          ..moveTo(s * .2, s * .53)
          ..lineTo(s * .42, s * .74)
          ..lineTo(s * .81, s * .3);
    final metric = path.computeMetrics().first;
    canvas.drawPath(
      metric.extractPath(0, metric.length * v),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.color != color;
}

/// 주인공: 소개 페이지 영웅과 같은 다이아 원(조금 더 크게) + 로고 그라데이션 고리와 별빛.
/// 화면이 들어오는 동안은 불이 꺼진 다이아이고, 들어온 뒤 불이 켜지며 고리와 별빛이 한 번 퍼지고 체크가 그려진다
class _WelcomeMark extends StatelessWidget {
  const _WelcomeMark({required this.motion});

  static const _radius = 42.0;

  /// 원의 중심 높이. 가장 큰 고리(반지름 69)가 위로 잘리지 않게 위쪽을 넉넉히 두고, 아래로는 다음 줄과의 간격 안에 든다
  static const _centerY = 69.0;

  static Offset _center(Size size) => Offset(size.width / 2, _centerY);
  final Animation<double> motion;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ExcludeSemantics(
      child: SizedBox(
        height: 120,
        width: double.infinity,
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _BurstPainter(motion, gradient: colors.mainnetLogoGradient),
            foregroundPainter: _BadgePainter(
              motion,
              gradient: colors.mainnetLogoGradient,
              gap: colors.background,
              glint: Colors.white.withValues(alpha: dark ? .22 : .7),
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: _centerY - _radius),
                child: AnimatedBuilder(
                  animation: motion,
                  builder: (context, _) {
                    final lit = _seg(motion.value, 0, .22);
                    return Transform.scale(
                      scale: .9 + .1 * _seg(motion.value, 0, .34),
                      child: SizedBox.square(
                        dimension: _radius * 2,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (lit < 1)
                              DecoratedBox(
                                decoration: BoxDecoration(color: colors.surface, shape: BoxShape.circle),
                                child: const Center(child: PremiumMark(size: 40, muted: true)),
                              ),
                            if (lit > 0)
                              Opacity(
                                opacity: lit,
                                child: const PremiumSurface(
                                  radius: _radius,
                                  ringWidth: 2,
                                  child: Center(child: PremiumMark(size: 40)),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 다이아 둘레로 고리 셋이 퍼지고, 별빛 여섯이 원 가장자리에서 제자리로 날아가 멈춘다
class _BurstPainter extends CustomPainter {
  _BurstPainter(this.motion, {required this.gradient}) : super(repaint: motion);

  final Animation<double> motion;
  final Gradient gradient;

  // 제자리(dx, dy)와 크기. 좌우로 고르게 둔다
  static const _stars = [
    (-74.0, -34.0, 7.5),
    (78.0, -42.0, 6.0),
    (-92.0, 20.0, 5.0),
    (88.0, 24.0, 7.0),
    (-36.0, -64.0, 4.5),
    (44.0, 62.0, 4.0),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final center = _WelcomeMark._center(size);
    final shader = gradient.createShader(Rect.fromCircle(center: center, radius: 110));
    final p = motion.value;
    for (var k = 1; k <= 3; k++) {
      final a = _seg(p, .08 + .06 * k, .5 + .1 * k);
      if (a <= 0) continue;
      canvas.drawCircle(
        center,
        _WelcomeMark._radius + 9.0 * k * (.45 + .55 * a),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..shader = shader
          ..color = Colors.white.withValues(alpha: const [.42, .24, .12][k - 1] * a),
      );
    }
    for (final (i, (dx, dy, s)) in _stars.indexed) {
      final a = _seg(p, .16 + .05 * i, .62 + .05 * i);
      if (a <= 0) continue;
      // 원 가장자리쯤(절반 거리)에서 제자리로 날아간다
      final c = center + Offset(dx, dy) * (.5 + .5 * a);
      final r = s * (.4 + .6 * a);
      canvas.drawPath(
        Path()
          ..moveTo(c.dx, c.dy - r)
          ..quadraticBezierTo(c.dx, c.dy, c.dx + r, c.dy)
          ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy + r)
          ..quadraticBezierTo(c.dx, c.dy, c.dx - r, c.dy)
          ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy - r),
        Paint()
          ..shader = shader
          ..color = Colors.white.withValues(alpha: a),
      );
    }
  }

  @override
  bool shouldRepaint(_BurstPainter old) => old.gradient != gradient;
}

/// 다이아 원 위로 빛이 한 번 지나가고, 오른쪽 아래에 체크 배지가 나타나 체크가 그려진다
class _BadgePainter extends CustomPainter {
  _BadgePainter(this.motion, {required this.gradient, required this.gap, required this.glint}) : super(repaint: motion);

  final Animation<double> motion;
  final Gradient gradient;
  final Color gap;
  final Color glint;

  @override
  void paint(Canvas canvas, Size size) {
    final center = _WelcomeMark._center(size);
    final p = motion.value;
    if (p > .22 && p < .72) {
      final rect = Rect.fromCircle(center: center, radius: _WelcomeMark._radius - 2);
      final position = -2 + 4 * Curves.easeInOutCubic.transform((p - .22) / .5);
      canvas.drawOval(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment(position - .7, -.4),
            end: Alignment(position + .7, .4),
            colors: [glint.withValues(alpha: 0), glint, glint.withValues(alpha: 0)],
          ).createShader(rect),
      );
    }
    final v = _seg(p, .4, .62);
    if (v <= 0) return;
    const badge = 14.0;
    final c = center + const Offset(30, 30);
    final r = badge * (.5 + .5 * v);
    canvas.saveLayer(Rect.fromCircle(center: c, radius: badge + 4), Paint()..color = Colors.white.withValues(alpha: v));
    canvas.drawCircle(c, r + 3, Paint()..color = gap);
    final rect = Rect.fromCircle(center: c, radius: r);
    canvas.drawCircle(c, r, Paint()..shader = gradient.createShader(rect));
    canvas.restore();
    canvas.save();
    canvas.translate(c.dx - 9, c.dy - 9);
    _CheckPainter(motion, from: .54, to: .78, color: gap, width: 2.4).paint(canvas, const Size.square(18));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BadgePainter old) => old.gradient != gradient || old.gap != gap || old.glint != glint;
}
