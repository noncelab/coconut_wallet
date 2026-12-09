import 'dart:async';
import 'dart:math' as math;

import 'package:coconut_design_system/coconut_design_system.dart'
    hide CoconutToast, CoconutToastLevel, CoconutUnderlinedButton;
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Coconut Premium 소개(페이월 PA1). 이번 빌드에 실제로 있는 Premium 기능과 기능별 모션.
/// 모션 언어는 하나다: 나타남은 [_enter], A에서 B로 가는 움직임은 [_travel]. 기능 그림은 한 번 그려지고 멈춘다.
/// 기능을 더하거나 빼면 `premium.intro.headline`의 개수("여덟 가지")도 함께 고친다
enum PremiumFeature { respond, rescue, help, summary, yubikey, value, pdf, csv }

const _enter = Curves.easeOutCubic;
const _travel = Curves.easeInOutCubic;

/// [t]의 a~b 구간을 0~1로 펴서 이징을 건다
double _seg(double t, double a, double b, [Curve curve = _enter]) =>
    curve.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

extension PremiumFeatureCopy on PremiumFeature {
  String get iconPath => switch (this) {
    PremiumFeature.respond => FeaturePremiumIconPath.respond,
    PremiumFeature.rescue => FeaturePremiumIconPath.rescue,
    PremiumFeature.help => FeaturePremiumIconPath.help,
    PremiumFeature.summary => FeaturePremiumIconPath.summary,
    PremiumFeature.yubikey => FeaturePremiumIconPath.yubikey,
    PremiumFeature.value => FeaturePremiumIconPath.value,
    PremiumFeature.pdf => FeaturePremiumIconPath.pdf,
    PremiumFeature.csv => FeaturePremiumIconPath.csv,
  };

  String get title => switch (this) {
    PremiumFeature.respond => t.premium.intro.respond_title,
    PremiumFeature.rescue => t.premium.rescue.name,
    PremiumFeature.help => t.premium.paywall.value_guide_title,
    PremiumFeature.summary => t.premium.intro.summary_title,
    PremiumFeature.yubikey => t.premium.intro.yubikey_title,
    PremiumFeature.value => t.premium.intro.value_title,
    PremiumFeature.pdf => t.tx_export.pdf_title,
    PremiumFeature.csv => t.premium.intro.csv_title,
  };

  String get body => switch (this) {
    PremiumFeature.respond => t.premium.paywall.value_respond_body,
    PremiumFeature.rescue => t.premium.paywall.value_rescue_body,
    PremiumFeature.help => t.premium.paywall.value_guide_body,
    PremiumFeature.summary => t.premium.intro.summary_body,
    PremiumFeature.yubikey => t.premium.intro.yubikey_body,
    PremiumFeature.value => t.premium.intro.value_body,
    PremiumFeature.pdf => t.premium.intro.pdf_body,
    PremiumFeature.csv => t.premium.intro.csv_body,
  };
}

class PremiumIntro extends StatelessWidget {
  const PremiumIntro({super.key, this.featured = const [], this.subscribed = false});

  /// 들어온 경로의 기능. 맨 위에 강조 카드로 올린다(report는 pdf + csv 한 장)
  final List<PremiumFeature> featured;
  final bool subscribed;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final rest = [
      for (final feature in PremiumFeature.values)
        if (!featured.contains(feature)) feature,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PremiumIntroHero(),
        if (subscribed) ...[
          CoconutLayout.spacing_300h,
          Center(
            child: PremiumSurface(
              radius: 20,
              ringWidth: 1,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Text(
                t.premium.subscription.active_title,
                style: CoconutTypography.body3_12_Bold.setColor(colors.premiumText),
              ),
            ),
          ),
        ],
        CoconutLayout.spacing_600h,
        if (featured.isNotEmpty) ...[
          PremiumFeatureCard(key: const Key('premium-intro-featured'), features: featured, featured: true),
          Padding(
            padding: const EdgeInsets.only(top: 28, bottom: 12),
            child: Semantics(
              header: true,
              child: Text(
                safetyKoText(t.premium.intro.more_title),
                style: CoconutTypography.body1_16_Bold.setColor(colors.primaryText),
              ),
            ),
          ),
        ],
        for (final (index, feature) in rest.indexed) ...[
          if (index > 0) CoconutLayout.spacing_300h,
          PremiumFeatureCard(key: Key('premium-intro-${feature.name}'), features: [feature]),
        ],
      ],
    );
  }
}

/// 화면에 들어오면 한 번 0→1로 진행한다. 같은 순간에 들어온 것들은 90ms씩 차례로 시작한다.
/// 화면과 겹치는 동안만 진행한다: 벗어나면 멈췄다가 다시 보일 때 이어 간다.
/// 동작 줄이기면 1(완성된 모습). 열려 있는 중에 켜도 그 프레임에 1로 맞춘다
class PremiumReveal extends StatefulWidget {
  const PremiumReveal({super.key, required this.builder, this.duration = const Duration(milliseconds: 1500)});

  final Duration duration;
  final Widget Function(BuildContext context, Animation<double> progress) builder;

  @override
  State<PremiumReveal> createState() => _PremiumRevealState();
}

class _PremiumRevealState extends State<PremiumReveal> with SingleTickerProviderStateMixin {
  // 페이월은 한 번에 하나만 뜨므로 차례 자리는 전역 하나로 충분하다
  static Duration _nextSlot = Duration.zero;
  static const _stagger = Duration(milliseconds: 90);

  late final _controller = AnimationController(vsync: this, duration: widget.duration);
  ScrollPosition? _position;
  Timer? _timer;
  bool _started = false;
  bool _firstCheck = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 접근성 설정을 가장 먼저 반영한다: 예약된 등장과 진행 중인 등장을 모두 끝낸 모습으로
    if (safetyReduceMotion(context)) return _finish();
    if (_controller.isCompleted) return;
    // 화면 크기가 바뀌어(회전, 폴드 펼침) 새로 보이게 된 것도 다시 확인한다
    MediaQuery.sizeOf(context);
    final position = Scrollable.maybeOf(context)?.position;
    if (!identical(position, _position)) {
      _position?.removeListener(_check);
      _position = position?..addListener(_check);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  void _finish() {
    _started = true;
    _timer?.cancel();
    _timer = null;
    _position?.removeListener(_check);
    _controller.value = 1;
  }

  void _check() {
    if (!mounted || _controller.isCompleted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final first = _firstCheck;
    _firstCheck = false;
    final position = _position;
    var onScreen = true;
    var entered = true;
    if (position != null && position.hasViewportDimension) {
      final top = RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset - position.pixels;
      onScreen = top + box.size.height > 0 && top < position.viewportDimension;
      // 위쪽 96은 화면 안에 들어와야 시작한다(그림이 가려진 채 먼저 움직이지 않게)
      entered = top <= position.viewportDimension - 96;
    }
    if (!onScreen) {
      // 화면 밖에서는 흐르지 않는다: 예약은 거두고 진행은 그 자리에 세운다
      _timer?.cancel();
      _timer = null;
      _controller.stop();
      return;
    }
    if (_started) {
      if (_timer == null && !_controller.isAnimating) _controller.forward();
      return;
    }
    if (!entered) return;
    _started = true;
    final now = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    var slot = _nextSlot;
    if (slot < now || slot - now > const Duration(seconds: 1)) slot = now;
    _nextSlot = slot + _stagger;
    // 처음 뜰 때는 화면 전환이 자리 잡을 시간을 조금 준다
    final delay = slot - now + (first ? const Duration(milliseconds: 250) : Duration.zero);
    if (delay == Duration.zero) {
      _controller.forward();
    } else {
      _timer = Timer(delay, () {
        _timer = null;
        _controller.forward();
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) _position?.removeListener(_check);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _position?.removeListener(_check);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}

/// [progress]의 from~to 구간에서 아래에서 올라오며 나타난다. 크기는 바뀌지 않는다(레이아웃 튐 없음)
class PremiumRise extends StatelessWidget {
  const PremiumRise({
    super.key,
    required this.progress,
    required this.from,
    required this.to,
    required this.child,
    this.dy = 12,
  });

  final Animation<double> progress;
  final double from;
  final double to;
  final double dy;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: progress,
    child: child,
    builder: (context, child) {
      final v = _seg(progress.value, from, to);
      return Opacity(opacity: v, child: Transform.translate(offset: Offset(0, dy * (1 - v)), child: child));
    },
  );
}

class PremiumIntroHero extends StatelessWidget {
  const PremiumIntroHero({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return PremiumReveal(
      duration: const Duration(milliseconds: 1400),
      builder:
          (context, progress) => Column(
            children: [
              _HeroMark(enter: progress),
              PremiumRise(
                progress: progress,
                from: .15,
                to: .5,
                child: Semantics(
                  header: true,
                  child: Text(
                    safetyKoText(t.premium.intro.headline),
                    textAlign: TextAlign.center,
                    style: CoconutTypography.heading3_21_Bold.setColor(colors.primaryText),
                  ),
                ),
              ),
              CoconutLayout.spacing_200h,
              PremiumRise(
                progress: progress,
                from: .22,
                to: .57,
                child: Text(
                  safetyKoText(t.premium.intro.sub),
                  textAlign: TextAlign.center,
                  style: CoconutTypography.body2_14.setColor(colors.secondaryText),
                ),
              ),
              CoconutLayout.spacing_500h,
              ExcludeSemantics(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 316),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (final (index, feature) in PremiumFeature.values.indexed)
                        AnimatedBuilder(
                          animation: progress,
                          builder: (context, child) {
                            final v = _seg(progress.value, .36 + .05 * index, .62 + .05 * index);
                            return Opacity(opacity: v, child: Transform.scale(scale: .6 + .4 * v, child: child));
                          },
                          child: Container(
                            width: 32,
                            height: 32,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: colors.surface, shape: BoxShape.circle),
                            child: _FeatureIcon(feature, size: 18),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
    );
  }
}

class _FeatureIcon extends StatelessWidget {
  const _FeatureIcon(this.feature, {this.size = 24});

  final PremiumFeature feature;
  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    feature.iconPath,
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(context.coconutColors.premiumText, BlendMode.srcIn),
  );
}

/// 영웅 영역: PremiumHero(72 원 + 다이아) 둘레로 로고 그라데이션 고리가 퍼지고, 별빛이 천천히 반짝인다.
/// 다 나타난 뒤 4초 주기로 세 번 은은하게 반짝이고 쉰다. 스크롤로 화면 밖에 나가면 그 자리에서 멈춘다
class _HeroMark extends StatefulWidget {
  const _HeroMark({required this.enter});

  final Animation<double> enter;

  @override
  State<_HeroMark> createState() => _HeroMarkState();
}

class _HeroMarkState extends State<_HeroMark> with SingleTickerProviderStateMixin {
  static const _height = 152.0;
  late final _loop = AnimationController(vsync: this, duration: const Duration(seconds: 4), value: .45);
  ScrollPosition? _position;
  bool _reduce = false;
  bool _rested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = safetyReduceMotion(context);
    final position = Scrollable.maybeOf(context)?.position;
    if (!identical(position, _position)) {
      _position?.removeListener(_sync);
      _position = position?..addListener(_sync);
    }
    _sync();
  }

  void _sync() {
    final position = _position;
    final visible = position == null || !position.hasPixels || position.pixels < _height + 40;
    if (visible && !_reduce && !_rested) {
      // 세 번 반짝인 뒤 쉰다(계속 돌면 배터리를 쓰고, 화면이 가만히 있지 못한다)
      if (!_loop.isAnimating) _loop.repeat(count: 3).then((_) => _rested = true);
    } else {
      _loop.stop();
    }
  }

  @override
  void dispose() {
    _position?.removeListener(_sync);
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final motion = Listenable.merge([widget.enter, _loop]);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ExcludeSemantics(
      child: SizedBox(
        height: _height,
        width: double.infinity,
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _HaloPainter(
              motion,
              enter: widget.enter,
              loop: _loop,
              gradient: colors.mainnetLogoGradient,
              still: _reduce,
            ),
            foregroundPainter: _GlintPainter(
              _loop,
              color: Colors.white.withValues(alpha: dark ? .2 : .7),
              still: _reduce,
            ),
            child: Center(
              child: AnimatedBuilder(
                animation: widget.enter,
                builder: (context, child) {
                  final v = _seg(widget.enter.value, 0, .36);
                  return Opacity(opacity: v, child: Transform.scale(scale: .8 + .2 * v, child: child));
                },
                child: const PremiumHero(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HaloPainter extends CustomPainter {
  _HaloPainter(
    Listenable motion, {
    required this.enter,
    required this.loop,
    required this.gradient,
    required this.still,
  }) : super(repaint: motion);

  final Animation<double> enter;
  final Animation<double> loop;
  final Gradient gradient;
  final bool still;

  // (dx, dy, 크기, 위상)
  static const _stars = [
    (-64.0, -36.0, 6.0, 0.0),
    (72.0, -20.0, 4.5, .3),
    (-80.0, 22.0, 4.0, .55),
    (60.0, 40.0, 5.5, .8),
    (20.0, -62.0, 3.5, .15),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final shader = gradient.createShader(Rect.fromCircle(center: center, radius: 96));
    final e = enter.value;
    final l = loop.value;
    final breath = still ? 0.0 : math.sin(2 * math.pi * l);
    for (var k = 1; k <= 3; k++) {
      final a = _seg(e, .08 * k, .5 + .1 * k);
      if (a <= 0) continue;
      canvas.drawCircle(
        center,
        36 + 13.0 * k * (.6 + .4 * a) + breath * k * .6,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..shader = shader
          ..color = Colors.white.withValues(alpha: const [.42, .24, .12][k - 1] * a),
      );
    }
    for (final (i, (dx, dy, s, phase)) in _stars.indexed) {
      final a = _seg(e, .3 + .08 * i, .6 + .08 * i);
      if (a <= 0) continue;
      final twinkle = still ? 1.0 : .35 + .65 * math.pow(math.sin(math.pi * (l + phase)), 2);
      final r = s * (.8 + .2 * twinkle) * (.5 + .5 * a);
      final c = center + Offset(dx, dy);
      canvas.drawPath(
        Path()
          ..moveTo(c.dx, c.dy - r)
          ..quadraticBezierTo(c.dx, c.dy, c.dx + r, c.dy)
          ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy + r)
          ..quadraticBezierTo(c.dx, c.dy, c.dx - r, c.dy)
          ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy - r),
        Paint()
          ..shader = shader
          ..color = Colors.white.withValues(alpha: a * twinkle),
      );
    }
  }

  @override
  bool shouldRepaint(_HaloPainter old) => old.gradient != gradient || old.still != still;
}

/// 다이아 원 위로 빛이 한 번 지나간다(주기의 앞 40%). PremiumSurface의 빛 흐름과 같은 방식
class _GlintPainter extends CustomPainter {
  _GlintPainter(this.loop, {required this.color, required this.still}) : super(repaint: loop);

  final Animation<double> loop;
  final Color color;
  final bool still;

  @override
  void paint(Canvas canvas, Size size) {
    if (still || loop.value > .4) return;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: 34.5);
    final position = -2 + 4 * _travel.transform(loop.value / .4);
    canvas.drawOval(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment(position - .7, -.4),
          end: Alignment(position + .7, .4),
          colors: [color.withValues(alpha: 0), color, color.withValues(alpha: 0)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_GlintPainter old) => old.color != color || old.still != still;
}

class PremiumFeatureCard extends StatelessWidget {
  const PremiumFeatureCard({super.key, required this.features, this.featured = false});

  final List<PremiumFeature> features;
  final bool featured;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final combined = features.length > 1;
    final title = combined ? t.premium.intro.report_title : features.first.title;
    final body = combined ? t.premium.intro.report_body : features.first.body;
    final titleStyle = CoconutTypography.body1_16_Bold.setColor(colors.primaryText);
    return PremiumReveal(
      builder: (context, progress) {
        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (featured) ...[
              PremiumRise(
                progress: progress,
                from: .04,
                to: .3,
                child: Text(
                  safetyKoText(t.premium.intro.featured_label),
                  style: CoconutTypography.body3_12_Bold.setColor(colors.premiumText),
                ),
              ),
              CoconutLayout.spacing_300h,
            ],
            Row(
              children: [
                for (final (index, feature) in features.indexed) ...[
                  if (index > 0) CoconutLayout.spacing_200w,
                  Expanded(child: _Scene(feature: feature, progress: progress, onPremiumSurface: featured)),
                ],
              ],
            ),
            CoconutLayout.spacing_400h,
            PremiumRise(
              progress: progress,
              from: .08,
              to: .34,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final feature in features)
                    Padding(
                      padding: EdgeInsets.only(top: safetyIconTop(context, titleStyle, 24), right: 8),
                      child: _FeatureIcon(feature),
                    ),
                  Expanded(child: Text(safetyKoText(title), style: titleStyle)),
                ],
              ),
            ),
            CoconutLayout.spacing_100h,
            PremiumRise(
              progress: progress,
              from: .14,
              to: .4,
              child: Text(safetyKoText(body), style: CoconutTypography.body3_12.setColor(colors.secondaryText)),
            ),
          ],
        );
        return PremiumRise(
          progress: progress,
          from: 0,
          to: .28,
          dy: 28,
          child: MergeSemantics(
            child:
                featured
                    ? PremiumSurface(radius: 20, ringWidth: 1.5, padding: const EdgeInsets.all(16), child: content)
                    : DecoratedBox(
                      decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(20)),
                      child: Padding(padding: const EdgeInsets.all(16), child: content),
                    ),
          ),
        );
      },
    );
  }
}

/// 기능 그림 칸(높이 120). 글자 크기를 따라 커지지 않는 장식이라 읽기 도구에는 숨긴다
class _Scene extends StatelessWidget {
  const _Scene({required this.feature, required this.progress, required this.onPremiumSurface});

  final PremiumFeature feature;
  final Animation<double> progress;
  final bool onPremiumSurface;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: onPremiumSurface ? colors.background.withValues(alpha: .45) : null,
              gradient: onPremiumSurface ? null : colors.premiumSurfaceGradient,
            ),
            child: SizedBox(
              height: 120,
              width: double.infinity,
              child: CustomPaint(
                painter: _ScenePainter(
                  feature,
                  progress,
                  line: colors.secondaryText,
                  strong: colors.primaryText,
                  accent: colors.premiumText,
                  paper: colors.background,
                  gradient: colors.mainnetLogoGradient,
                  then: t.premium.intro.label_then,
                  now: t.premium.intro.label_now,
                  psbt: t.premium.intro.label_psbt,
                  // 앱 글꼴에 없는 글자(일본어·태국어)는 화면의 다른 글처럼 대체 글꼴로 그린다
                  fontFamilyFallback: DefaultTextStyle.of(context).style.fontFamilyFallback,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScenePainter extends CustomPainter {
  _ScenePainter(
    this.feature,
    this.progress, {
    required this.line,
    required this.strong,
    required this.accent,
    required this.paper,
    required this.gradient,
    required this.then,
    required this.now,
    required this.psbt,
    required this.fontFamilyFallback,
  }) : super(repaint: progress);

  final PremiumFeature feature;
  final Animation<double> progress;
  final Color line;
  final Color strong;
  final Color accent;
  final Color paper;
  final Gradient gradient;
  final String then;
  final String now;
  final String psbt;
  final List<String>? fontFamilyFallback;

  static const _r6 = Radius.circular(6);
  static const _r8 = Radius.circular(8);

  // 한 번 그릴 때만 쓰는 값
  late Canvas _c;
  late double _w;
  late double _t;
  late Shader _shader;

  Paint _stroke(Color color, double a, [double width = 1.5]) =>
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color.withValues(alpha: color.a * a);
  Paint _line([double a = 1]) => _stroke(line, a);
  Paint _strong([double a = 1]) => _stroke(strong, a);
  Paint _grad([double a = 1, double width = 2]) => _stroke(Colors.white, a, width)..shader = _shader;
  Paint _fill(Color color, [double a = 1]) => Paint()..color = color.withValues(alpha: color.a * a);
  Paint _gradFill([double a = 1]) =>
      Paint()
        ..shader = _shader
        ..color = Colors.white.withValues(alpha: a);

  /// 경로의 앞 [f]만 그린다(선이 그려지는 모션)
  void _partial(Path path, double f, Paint paint) {
    if (f <= 0) return;
    if (f >= 1) return _c.drawPath(path, paint);
    for (final metric in path.computeMetrics()) {
      _c.drawPath(metric.extractPath(0, metric.length * f), paint);
    }
  }

  void _grow(Offset from, double length, double f, Paint paint) {
    if (f > 0) _c.drawLine(from, from + Offset(length * f, 0), paint);
  }

  void _text(String text, Offset anchor, {required Color color, double a = 1, double alignX = 0}) {
    if (a <= 0) return;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: CoconutTypography.caption_10_Bold
            .setColor(color.withValues(alpha: a))
            .copyWith(fontFamilyFallback: fontFamilyFallback),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(_c, anchor - Offset(painter.width * (alignX + 1) / 2, painter.height / 2));
    painter.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    _c = canvas;
    _w = math.min(size.width, 340);
    // 카드가 올라오기 시작한 뒤에 그림이 움직인다
    _t = ((progress.value - .16) / .84).clamp(0.0, 1.0);
    _shader = gradient.createShader(Rect.fromLTWH(0, 0, _w, 120));
    canvas.save();
    canvas.translate((size.width - _w) / 2, (size.height - 120) / 2);
    switch (feature) {
      case PremiumFeature.respond:
        _respond();
      case PremiumFeature.rescue:
        _rescue();
      case PremiumFeature.help:
        _help();
      case PremiumFeature.summary:
        _summary();
      case PremiumFeature.yubikey:
        _yubikey();
      case PremiumFeature.value:
        _value();
      case PremiumFeature.pdf:
        _pdf();
      case PremiumFeature.csv:
        _csv();
    }
    canvas.restore();
  }

  /// PSBT 초안이 조립된다: 입력 두 개가 들어와 문서가 채워지고 출력 두 개가 나온다. 서명 줄은 점선으로 비어 있다
  void _respond() {
    final cx = _w / 2, t = _t;
    final doc = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(cx, 60), width: 64, height: 88), _r8);
    for (final (i, y) in [38.0, 82.0].indexed) {
      final a = _seg(t, .05 * i, .25 + .05 * i);
      final dx = -14 * (1 - a);
      final chip = RRect.fromRectAndRadius(Rect.fromLTWH(cx - 112 + dx, y - 12, 48, 24), _r8);
      _c.drawRRect(chip, _fill(paper, .5 * a));
      _c.drawRRect(chip, _line(a));
      _c.drawCircle(Offset(cx - 100 + dx, y), 4, _line(a));
      _c.drawLine(Offset(cx - 91 + dx, y), Offset(cx - 74 + dx, y), _line(a));
      final join = 60 + (y - 60) * .35;
      _partial(
        Path()
          ..moveTo(cx - 64, y)
          ..cubicTo(cx - 48, y, cx - 48, join, cx - 32, join),
        _seg(t, .18 + .05 * i, .42 + .05 * i),
        _line(),
      );
    }
    _c.drawRRect(doc, _fill(paper, .5 * _seg(t, .1, .35)));
    _partial(Path()..addRRect(doc), _seg(t, .1, .45), _strong());
    _text(psbt, Offset(cx, 34), color: accent, a: _seg(t, .32, .5));
    for (final (i, width) in [36.0, 24.0].indexed) {
      _grow(Offset(cx - 18, 50.0 + 12 * i), width, _seg(t, .4 + .07 * i, .62 + .07 * i), _line());
    }
    for (var i = 0; i < 5; i++) {
      final x = cx - 18 + i * 8.0;
      _c.drawLine(Offset(x, 86), Offset(x + 4, 86), _line(_seg(t, .55 + .03 * i, .68 + .03 * i)));
    }
    for (final (i, y) in [38.0, 82.0].indexed) {
      final join = 60 + (y - 60) * .35;
      _partial(
        Path()
          ..moveTo(cx + 32, join)
          ..cubicTo(cx + 48, join, cx + 48, y, cx + 64, y),
        _seg(t, .58 + .05 * i, .8 + .05 * i),
        _grad(),
      );
      final a = _seg(t, .72 + .05 * i, .95 + .05 * i);
      final dx = -10 * (1 - a);
      final chip = RRect.fromRectAndRadius(Rect.fromLTWH(cx + 64 + dx, y - 12, 48, 24), _r8);
      _c.drawRRect(chip, _fill(paper, .5 * a));
      _c.drawRRect(chip, _grad(a));
      _c.drawCircle(Offset(cx + 76 + dx, y), 4, _grad(a));
      _c.drawLine(Offset(cx + 85 + dx, y), Offset(cx + 102 + dx, y), _grad(a));
    }
  }

  /// 비상 이동: 지갑에서 나온 동전이 점선 길을 따라 방패(안전한 목적지)로 들어간다
  void _rescue() {
    final cx = _w / 2, t = _t;
    final a0 = _seg(t, 0, .2);
    // 좁은 칸(320dp)에서는 양 끝을 안으로 당긴다
    final d = math.min(100.0, _w / 2 - 32);
    final wallet = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx - d, 68), width: 52, height: 40),
      const Radius.circular(10),
    );
    _c.drawRRect(wallet, _fill(paper, .5 * a0));
    _c.drawRRect(wallet, _line(a0));
    _c.drawLine(Offset(cx - d - 25, 59), Offset(cx - d + 25, 59), _line(a0));
    _c.drawCircle(Offset(cx - d + 14, 73), 3, _line(a0));

    final x = cx + d, y = 64.0;
    final shield =
        Path()
          ..moveTo(x, y - 28)
          ..lineTo(x + 22, y - 20)
          ..lineTo(x + 22, y - 2)
          ..cubicTo(x + 22, y + 12, x + 12, y + 22, x, y + 28)
          ..cubicTo(x - 12, y + 22, x - 22, y + 12, x - 22, y - 2)
          ..lineTo(x - 22, y - 20)
          ..close();
    final arrived = _seg(t, .7, .86);
    _c.drawPath(shield, _fill(paper, .5 * a0));
    _c.drawPath(shield, _gradFill(.18 * arrived));
    _c.drawPath(shield, _line(a0 * (1 - arrived)));
    _c.drawPath(shield, _grad(arrived));

    final route =
        (Path()
              ..moveTo(cx - d + 30, 54)
              ..cubicTo(cx - 40, 2, cx + 40, 2, cx + d - 28, 48))
            .computeMetrics()
            .first;
    final f = _seg(t, .15, .72, _travel);
    final reached = route.length * f;
    for (var d = 0.0; d < reached; d += 10) {
      _c.drawPath(route.extractPath(d, math.min(d + 5, reached)), _grad(.9, 1.5));
    }
    final coin = _seg(t, .08, .2) * (1 - _seg(t, .7, .8));
    if (coin > 0) {
      final at = route.getTangentForOffset(reached)!.position;
      _c.drawCircle(at, 8 * (.6 + .4 * coin), _gradFill(coin));
      _c.drawCircle(at, 3.5 * coin, _stroke(paper, coin));
    }
    _partial(
      Path()
        ..moveTo(x - 9, y)
        ..lineTo(x - 2, y + 7)
        ..lineTo(x + 10, y - 7),
      _seg(t, .8, .96),
      _stroke(strong, 1, 2),
    );
    final pulse = _seg(t, .76, 1);
    if (pulse > 0 && pulse < 1) _c.drawCircle(Offset(x, y), 30 + 14 * pulse, _grad(.5 * (1 - pulse), 1.5));
  }

  /// 도움 채널: 내 말풍선에서 선이 나가 코코넛 팀 말풍선과 이어지고 답이 온다
  void _help() {
    final cx = _w / 2, t = _t;
    Path bubble(Rect rect, {required bool tailLeft}) {
      final x = tailLeft ? rect.left + 14 : rect.right - 14;
      final dir = tailLeft ? 1.0 : -1.0;
      return Path.combine(
        PathOperation.union,
        Path()..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(14))),
        Path()
          ..moveTo(x, rect.bottom - 2)
          ..lineTo(x - 3 * dir, rect.bottom + 9)
          ..lineTo(x + 14 * dir, rect.bottom - 2)
          ..close(),
      );
    }

    final mine = bubble(Rect.fromCenter(center: Offset(cx - 66, 46), width: 88, height: 46), tailLeft: true);
    final a0 = _seg(t, 0, .3);
    _c.drawPath(mine, _fill(paper, .5 * a0));
    _partial(mine, a0, _line());
    for (var i = 0; i < 3; i++) {
      final a = _seg(t, .16 + .06 * i, .34 + .06 * i);
      _c.drawCircle(Offset(cx - 80 + 14.0 * i, 46), 3 * a, _fill(strong, a));
    }

    _partial(
      Path()
        ..moveTo(cx - 22, 50)
        ..cubicTo(cx, 50, cx, 68, cx + 22, 68),
      _seg(t, .38, .6, _travel),
      _grad(),
    );
    _c.drawCircle(Offset(cx - 22, 50), 3.5 * _seg(t, .34, .44), _gradFill());
    _c.drawCircle(Offset(cx + 22, 68), 3.5 * _seg(t, .56, .66), _gradFill());

    final team = bubble(Rect.fromCenter(center: Offset(cx + 66, 70), width: 88, height: 46), tailLeft: false);
    final a1 = _seg(t, .55, .85);
    _c.drawPath(team, _fill(paper, .5 * a1));
    _c.drawPath(team, _gradFill(.16 * a1));
    _partial(team, a1, _grad());
    for (final (i, width) in [48.0, 30.0].indexed) {
      _grow(Offset(cx + 42, 64.0 + 12 * i), width, _seg(t, .72 + .08 * i, .92 + .08 * i), _stroke(strong, 1, 2));
    }
  }

  /// 사고 대응 요약: 대응을 마친 화면에 의심 거래, 대응 거래, 지갑 상태 세 줄이 차례로 정리된다
  void _summary() {
    final cx = _w / 2, t = _t;
    final half = math.min(104.0, _w / 2 - 20);
    final card = RRect.fromRectAndRadius(Rect.fromLTRB(cx - half, 10, cx + half, 110), const Radius.circular(10));
    final a0 = _seg(t, 0, .22);
    _c.drawRRect(card, _fill(paper, .5 * a0));
    _partial(Path()..addRRect(card), _seg(t, 0, .35), _line());
    final done = _seg(t, .12, .34);
    _c.drawCircle(Offset(cx - half + 20, 30), 8 * done, _gradFill(done));
    _partial(
      Path()
        ..moveTo(cx - half + 16.5, 30)
        ..lineTo(cx - half + 19, 32.5)
        ..lineTo(cx - half + 23.5, 27.5),
      _seg(t, .26, .42),
      _stroke(paper, 1, 2),
    );
    _grow(Offset(cx - half + 36, 30), 56, _seg(t, .2, .42), _stroke(strong, 1, 2));
    for (var i = 0; i < 3; i++) {
      final y = 56.0 + 18 * i;
      final a = _seg(t, .38 + .14 * i, .6 + .14 * i);
      _grow(Offset(cx - half + 14, y), const [44.0, 36.0, 40.0][i], a, _line());
      if (a <= 0) continue;
      final width = const [40.0, 34.0, 30.0][i];
      final pill = RRect.fromRectAndRadius(
        Rect.fromLTWH(cx + half - 14 - width + 6 * (1 - a), y - 6, width, 12),
        const Radius.circular(6),
      );
      // 가운데 줄(대응 거래)만 그라데이션: Premium이 준비해 보낸 거래
      _c.drawRRect(pill, i == 1 ? _gradFill(a) : _fill(line, .45 * a));
    }
  }

  /// 유비키 잠금: 유비키를 휴대폰에 대면 신호가 닿고 자물쇠가 잠긴다
  void _yubikey() {
    final ox = _w / 2 - 6, t = _t;
    final a0 = _seg(t, 0, .2);
    final phone = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(ox + 54, 60), width: 60, height: 100),
      const Radius.circular(12),
    );
    _c.drawRRect(phone, _fill(paper, .5 * a0));
    _c.drawRRect(phone, _line(a0));
    _c.drawLine(Offset(ox + 47, 19), Offset(ox + 61, 19), _line(a0));

    final k = _seg(t, .05, .42);
    final kx = ox - 62 - 40 * (1 - k);
    final key = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(kx, 60), width: 68, height: 30),
      const Radius.circular(9),
    );
    _c.drawRRect(key, _fill(paper, .5 * k));
    _c.drawRRect(key, _strong(k));
    _c.drawCircle(Offset(kx - 23, 60), 3.5, _line(k));
    _c.drawCircle(Offset(kx + 10, 60), 8, _gradFill(.3 * _seg(t, .4, .6)));
    _c.drawCircle(Offset(kx + 10, 60), 8, _grad(k));

    for (var i = 0; i < 3; i++) {
      final a = _seg(t, .4 + .07 * i, .56 + .07 * i);
      if (a <= 0) continue;
      _c.drawArc(
        Rect.fromCircle(center: Offset(ox - 30, 60), radius: 10.0 + 8 * i),
        -.62,
        1.24,
        false,
        _grad(a * (.9 - .2 * i)),
      );
    }

    final close = _seg(t, .6, .8, _travel);
    final locked = _seg(t, .76, .92);
    final lift = 10 * (1 - close);
    final l = ox + 45, r = ox + 63;
    final shackle =
        Path()
          ..moveTo(l, 58)
          ..lineTo(l, 51 - lift)
          ..arcToPoint(Offset(r, 51 - lift), radius: const Radius.circular(9))
          ..lineTo(r, 58 - lift);
    final body = RRect.fromRectAndRadius(Rect.fromLTRB(ox + 39, 58, ox + 69, 82), _r6);
    _c.drawPath(shackle, _strong(a0 * (1 - locked)));
    _c.drawPath(shackle, _grad(locked));
    _c.drawRRect(body, _fill(paper, a0));
    _c.drawRRect(body, _gradFill(.28 * locked));
    _c.drawRRect(body, _strong(a0 * (1 - locked)));
    _c.drawRRect(body, _grad(locked));
    _c.drawCircle(Offset(ox + 54, 68), 2.5, _fill(strong, a0));
    _c.drawLine(Offset(ox + 54, 70), Offset(ox + 54, 75), _stroke(strong, a0, 2));
    final pulse = _seg(t, .78, 1);
    if (pulse > 0 && pulse < 1) _c.drawCircle(Offset(ox + 54, 66), 24 + 12 * pulse, _grad(.5 * (1 - pulse), 1.5));
  }

  /// 당시 가치 → 지금 가치: 거래한 날의 점에서 오늘의 점까지 시세 선이 그려진다
  void _value() {
    final t = _t;
    final left = 30.0, right = _w - 30, top = 28.0, bottom = 92.0;
    const fx = [0, .12, .24, .37, .5, .62, .75, .88, 1.0];
    const fy = [.2, .34, .24, .47, .4, .62, .54, .82, .9];
    final points = [
      for (var i = 0; i < fx.length; i++) Offset(left + (right - left) * fx[i], bottom - (bottom - top) * fy[i]),
    ];
    final curve = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      final mid = (points[i - 1].dx + points[i].dx) / 2;
      curve.cubicTo(mid, points[i - 1].dy, mid, points[i].dy, points[i].dx, points[i].dy);
    }
    final start = points.first, end = points.last;

    final base = _seg(t, .04, .3);
    for (var x = left; x < left + (right - left) * base; x += 9) {
      _c.drawLine(Offset(x, start.dy), Offset(math.min(x + 4, right), start.dy), _line(.6));
    }

    final metric = curve.computeMetrics().first;
    final f = _seg(t, .12, .78, _travel);
    if (f > 0) {
      final head = metric.getTangentForOffset(metric.length * f)!.position;
      _c.save();
      _c.clipRect(Rect.fromLTRB(0, 0, head.dx, 120));
      _c.drawPath(
        Path.from(curve)
          ..lineTo(end.dx, start.dy)
          ..close(),
        _gradFill(.16),
      );
      _c.restore();
      _c.drawPath(metric.extractPath(0, metric.length * f), _grad(1, 2.5));
    }

    final a0 = _seg(t, 0, .18);
    _c.drawCircle(start, 5 * a0, _fill(paper, a0));
    _c.drawCircle(start, 5 * a0, _strong(a0));
    _text(then, Offset(left - 6, start.dy + 17), color: line, a: _seg(t, .06, .24), alignX: -1);

    final a1 = _seg(t, .74, .9);
    _c.drawCircle(end, 5.5 * a1, _gradFill(a1));
    _text(now, Offset(right + 6, end.dy - 16), color: strong, a: _seg(t, .78, .94), alignX: 1);
    _partial(
      Path()
        ..moveTo(right, start.dy)
        ..lineTo(right, end.dy + 10),
      _seg(t, .82, 1),
      _stroke(accent, .9),
    );
    final pulse = _seg(t, .76, 1);
    if (pulse > 0 && pulse < 1) _c.drawCircle(end, 6 + 12 * pulse, _grad(.5 * (1 - pulse), 1.5));
  }

  /// PDF 리포트: 겹쳐 있던 세 쪽이 부채꼴로 펼쳐지고 요약, 그래프, 표가 채워진다
  void _pdf() {
    final cx = _w / 2, t = _t;
    final spread = math.min(60.0, (_w - 66) / 2);
    final fan = _seg(t, .05, .5);
    void page(double dx, double dy, double turn, double a, VoidCallback content) {
      _c.save();
      _c.translate(cx + dx * fan, 60 + dy * fan);
      _c.rotate(turn * fan);
      final sheet = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 50, height: 70), _r6);
      _c.drawRRect(sheet, _fill(paper, a));
      _c.drawRRect(sheet, _line(a));
      content();
      _c.restore();
    }

    final back = _seg(t, .05, .3);
    page(-spread, 4, -.12, back, () {
      _grow(const Offset(-17, -24), 20, _seg(t, .45, .62), _strong());
      final block = _seg(t, .5, .7);
      _c.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(-17, -15, 34 * block, 18), const Radius.circular(4)),
        _gradFill(block),
      );
      _grow(const Offset(-17, 12), 34, _seg(t, .58, .76), _line());
      _grow(const Offset(-17, 21), 22, _seg(t, .64, .82), _line());
    });
    page(spread, 4, .12, back, () {
      for (var i = 0; i < 5; i++) {
        _c.drawCircle(Offset(-16, -24.0 + 12 * i), 1.5, _fill(line, _seg(t, .52 + .06 * i, .64 + .06 * i)));
        _grow(Offset(-10, -24.0 + 12 * i), 27, _seg(t, .55 + .06 * i, .74 + .06 * i), _line());
      }
    });
    page(0, -2, 0, _seg(t, 0, .2), () {
      _grow(const Offset(-17, -24), 22, _seg(t, .42, .6), _strong());
      _c.drawLine(const Offset(-18, 26), const Offset(18, 26), _line(_seg(t, .42, .6)));
      for (final (i, height) in [14.0, 24.0, 18.0, 32.0].indexed) {
        final grown = height * _seg(t, .5 + .07 * i, .76 + .07 * i);
        if (grown <= 0) continue;
        _c.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(-16 + 9.0 * i, 23 - grown, 6, grown), const Radius.circular(2)),
          _gradFill(),
        );
      }
    });
  }

  /// 상세 CSV: 칸이 왼쪽 위부터 차례로 채워지고, 끝의 두 열(엑셀용 상세 칸)이 그라데이션으로 강조된다
  void _csv() {
    final t = _t;
    final columns = _w >= 240 ? 6 : 4;
    const rows = 5, gap = 4.0, cellHeight = 16.0;
    final cellWidth = math.min(36.0, (_w - 20 - gap * (columns - 1)) / columns);
    final gridWidth = cellWidth * columns + gap * (columns - 1);
    final x0 = (_w - gridWidth) / 2;
    const y0 = (120 - (rows * cellHeight + (rows - 1) * gap)) / 2;
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        final begin = .04 + .6 * (row * columns + column) / (rows * columns);
        final a = _seg(t, begin, begin + .16);
        if (a <= 0) continue;
        final detail = column >= columns - 2;
        final center = Offset(
          x0 + column * (cellWidth + gap) + cellWidth / 2,
          y0 + row * (cellHeight + gap) + cellHeight / 2,
        );
        final cell = RRect.fromRectAndRadius(
          Rect.fromCenter(center: center, width: cellWidth * (.7 + .3 * a), height: cellHeight * (.7 + .3 * a)),
          const Radius.circular(4),
        );
        final header = row == 0;
        _c.drawRRect(
          cell,
          detail ? _gradFill((header ? .6 : .2) * a) : _fill(header ? line : paper, (header ? .4 : .55) * a),
        );
        final bar = (cellWidth - 12) * const [.9, .55, .75, .45][(row * 3 + column * 5) % 4];
        _c.drawLine(
          center - Offset(cellWidth / 2 - 6, 0),
          center - Offset(cellWidth / 2 - 6 - bar * a, 0),
          header ? _stroke(strong, a, 2) : (detail ? _grad(a) : _stroke(line, a, 2)),
        );
      }
    }
    final edge = x0 + (columns - 2) * (cellWidth + gap) - 3;
    _partial(
      Path()..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(edge, y0 - 3, x0 + gridWidth + 3, 120 - y0 + 3),
          const Radius.circular(7),
        ),
      ),
      _seg(t, .8, 1),
      _grad(1, 1.5),
    );
  }

  @override
  bool shouldRepaint(_ScenePainter old) => true;
}
