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

/// 소개와 같은 마크로 구독 완료를 알린다.
class PremiumWelcomePage extends StatelessWidget {
  const PremiumWelcomePage({super.key, required this.featured, required this.fromReport, required this.onButton});

  /// 들어온 경로의 기능(`premiumFeaturedFor`). 목록 맨 앞에 온다
  final List<PremiumFeature> featured;

  /// 리포트에서 결제했으면 버튼이 곧 PDF 만들기다
  final bool fromReport;
  final VoidCallback onButton;

  @override
  Widget build(BuildContext context) =>
      CarePlusEntrance(onEnter: vibrateLight, builder: (motion, mark) => _buildPage(context, motion, mark));

  Widget _buildPage(BuildContext context, Animation<double> motion, Widget mark) {
    final colors = context.coconutColors;
    // 전부 늘어놓지 않는다: 들어온 경로의 기능이 먼저, 그 밖에는 값을 내는 이유가 되는 것(사고 대응, 비상 이동, PDF 리포트)만.
    // 리포트는 바로 아래에 다음 할 일 카드가 있어 두 줄, 그 밖에는 세 줄
    final shown = <PremiumFeature>{
      ...featured,
      PremiumFeature.respond,
      PremiumFeature.rescue,
      PremiumFeature.pdf,
    }.take(fromReport ? 2 : 3).toList(growable: false);
    return SafetyResultPage(
      title: t.premium.purchased.title,
      description: t.premium.purchased.body,
      topInset: 0,
      icon: Padding(key: const Key('premium-result-mark'), padding: const EdgeInsets.only(top: 20), child: mark),
      buttonText: fromReport ? t.premium.purchased.report_button : t.confirm,
      onButton: onButton,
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
                _FeatureRow(feature: feature, motion: motion, from: .5 + .12 * index),
            ],
          ),
        ),
        if (fromReport) ...[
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
  _CheckPainter(this.motion, {required this.from, required this.to, required this.color}) : super(repaint: motion);

  final Animation<double> motion;
  final double from;
  final double to;
  final Color color;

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
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.color != color;
}
