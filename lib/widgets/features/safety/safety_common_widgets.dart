import 'dart:math' as math;

import 'package:coconut_design_system/coconut_design_system.dart'
    hide CoconutToast, CoconutToastLevel, CoconutUnderlinedButton;
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/repository/shared_preference/safety_store.dart' show SafetyStoreWriteException;
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutToast, CoconutToastLevel;
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/utils/custom_wallet_icons.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';

/// POLISH R1: 한국어는 단어 중간에서 줄을 바꾸지 않는다(앱 방식 `TextUtils.preventLineBreakInsideWords`).
/// 줄바꿈될 수 있는 제목·배너·카드 글에만 쓴다. 주소·금액·숫자에는 쓰지 않는다(글자 사이 이음 문자가 복사·비교를 바꾼다).
/// 두 번 감싸도 한 번과 같다(이미 든 이음 문자를 걷고 다시 넣는다): 스스로 감싸는 공용 행·배너에 감싼 글을 넘겨도 된다.
/// 한글이 든 글만 감싼다: 영문만 있는 글·주소만 있는 줄은 그대로 지나간다(읽기 라벨·검색에도 그대로)
String safetyKoText(String text) =>
    LocaleSettings.currentLocale == AppLocale.ko && _hangul.hasMatch(text)
        ? TextUtils.preventLineBreakInsideWords(text.replaceAll('\u2060', ''))
        : text;

/// 한글이 없는 글(영문 고유명사만 있는 줄 등)에는 넣지 않는다: 읽기 라벨·검색에 그대로 남는다
final _hangul = RegExp('[\uAC00-\uD7A3]');

/// Wallet Health 기록을 저장했으면 true. 기기가 저장을 거절하면(저장 공간 가득 등) "결과를 저장하지 못했어요" 경고 토스트를 띄우고
/// false: 부른 쪽은 성공 화면으로 가지 않고 그 자리에 남는다(M08)
Future<bool> safetySaved(BuildContext context, Future<void>? Function() write) async {
  try {
    await write();
    return true;
  } on SafetyStoreWriteException {
    if (context.mounted) {
      vibrateLightDouble();
      CoconutToast.showToast(
        context: context,
        text: t.wallet_health.save_failed,
        isVisibleIcon: true,
        iconPath: CommonStateIconPath.triangleWarning,
        level: CoconutToastLevel.warning,
      );
    }
    return false;
  }
}

/// 글 첫 줄 가운데에 [iconSize] 아이콘을 두는 위 여백(글자 배율로 계산, POLISH R3·SafetyNumberedRow와 같은 식)
double safetyIconTop(BuildContext context, TextStyle style, double iconSize) =>
    ((MediaQuery.textScalerOf(context).scale(style.fontSize!) * (style.height ?? 1.0) - iconSize) / 2).clamp(
      0.0,
      double.infinity,
    );

/// 동작 줄이기(앱 공통 기준)
bool safetyReduceMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context);

/// FixedBottomButton 위 페이드를 비켜 가는 스크롤 아래 여백(R4: 160, 부가 줄이 있으면 184).
/// 버튼과 부가 줄은 본문 글처럼 커지므로 본문 크기(14)의 배율만큼 늘린다. 160을 글자 크기로 키우면 큰 글자를 덜 키우는
/// 비선형 배율(Android 14+)에서 모자란다(선택 시트 common_bottom_sheets.dart와 같은 계산)
/// [SafetyFooterScope] 안이면 실제로 잰 버튼 묶음 높이(L)로 키운다: 보조 줄이 있으면 페이드의 불투명한 절반이 그 줄까지
/// 덮도록 2L−32(여유 8), 없으면 L+24. 명세 값보다 작아지지는 않는다(X1: 버튼 글이 큰 글자에서 여러 줄로 감길 때)
double safetyFooterClearance(BuildContext context, {bool hasSubWidget = false}) {
  final spec =
      (hasSubWidget ? 184 : 160) * (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(1.0, double.infinity);
  final footer = context.dependOnInheritedWidgetOfExactType<_SafetyFooterHeight>()?.height ?? 0;
  return math.max(spec, hasSubWidget ? 2 * footer - 32 : footer + 24);
}

/// 본문 스크롤과 그 위에 겹친 FixedBottomButton을 함께 감싸, 그려진 뒤 버튼 묶음(보조 줄 + 버튼)의 높이를 잰다.
/// [builder]의 context로 부른 safetyFooterClearance·safetySubLineFadePadding이 그 높이를 따른다(X1).
/// 다른 화면은 `Stack(`을 `SafetyFooterScope(builder: (context) => Stack(`으로 감싸기만 하면 된다
class SafetyFooterScope extends StatefulWidget {
  const SafetyFooterScope({super.key, required this.builder});

  final WidgetBuilder builder;

  @override
  State<SafetyFooterScope> createState() => _SafetyFooterScopeState();
}

class _SafetyFooterScopeState extends State<SafetyFooterScope> {
  double _height = 0;

  // FixedBottomButton 안 첫 Column이 묶음(보조 줄 → 간격 → 버튼)이다. 그 위끝에서 이 영역 아래끝까지
  void _measure(Duration _) {
    final box = mounted ? context.findRenderObject() : null;
    if (box is! RenderBox || !box.hasSize) return;
    double? top;
    void findGroup(Element element) {
      if (top != null) return;
      final render = element.renderObject;
      if (element.widget is Column && render is RenderBox && render.hasSize) {
        top = render.localToGlobal(Offset.zero, ancestor: box).dy;
        return;
      }
      element.visitChildElements(findGroup);
    }

    void findButton(Element element) =>
        element.widget is FixedBottomButton
            ? element.visitChildElements(findGroup)
            : element.visitChildElements(findButton);
    context.visitChildElements(findButton);
    final height = top == null ? 0.0 : box.size.height - top!;
    if ((height - _height).abs() >= 1) setState(() => _height = height);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback(_measure);
    return _SafetyFooterHeight(height: _height, child: Builder(builder: widget.builder));
  }
}

class _SafetyFooterHeight extends InheritedWidget {
  const _SafetyFooterHeight({required this.height, required super.child});

  final double height;

  @override
  bool updateShouldNotify(_SafetyFooterHeight oldWidget) => oldWidget.height != height;
}

/// 보조 줄(링크·수수료 줄)이 있는 FixedBottomButton의 페이드 여백: 불투명한 아래 절반이 보조 줄 위에서 시작하고,
/// 아래 여백(R4)과 같은 배율로 커진다(POLISH X1). `surroundingsPadding`에 넘긴다
EdgeInsets safetySubLineFadePadding(BuildContext context) =>
    EdgeInsets.fromLTRB(16, safetyFooterClearance(context, hasSubWidget: true), 16, 40);

/// 이 경로의 들어오는 전환이 끝나면 [onSettled]를 한 번 부른다(경로가 이미 떠 있으면 첫 프레임 뒤).
/// 새 경로의 첫 프레임은 Hero 측정용 offstage라 그때의 animation은 '끝남'으로 보이므로 프레임 뒤에 판단한다.
/// 돌려준 함수를 dispose에서 부르면 기다림을 취소한다
VoidCallback whenRouteSettled(BuildContext context, VoidCallback onSettled) {
  final animation = ModalRoute.of(context)?.animation;
  var cancelled = false;
  void onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    animation!.removeStatusListener(onStatus);
    if (!cancelled) onSettled();
  }

  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (cancelled) return;
    if (animation == null || animation.isCompleted) {
      onSettled();
    } else {
      animation.addStatusListener(onStatus);
    }
  });
  return () {
    cancelled = true;
    animation?.removeStatusListener(onStatus);
  };
}

List<BoxShadow> safetyCardShadow(BuildContext context) => [
  BoxShadow(color: context.coconutColors.shadowSubtle, blurRadius: 12, offset: const Offset(0, 2)),
];

/// 대시보드 바탕(homeBackground) 위 목록 카드. ButtonGroup과 같은 구분선 규칙을 homeSurface r20 카드에 쓴다
class SafetyListCard extends StatelessWidget {
  const SafetyListCard({super.key, required this.rows, this.backgroundColor, this.footer});

  final List<Widget> rows;
  final Color? backgroundColor;

  /// 행 다음, 구분선 반복 밖에 붙는 띠(예: "아직 포함 안 됨" 안내). 띠 위에 구분선이 겹치지 않는다(POLISH C27)
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: backgroundColor ?? colors.homeSurface,
        borderRadius: BorderRadius.circular(CoconutStyles.radius_300),
        boxShadow: backgroundColor == null ? safetyCardShadow(context) : null,
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Sizes.size16),
                child: Divider(color: colors.border.withValues(alpha: 0.21), height: 1),
              ),
            rows[i],
          ],
          if (footer != null) footer!,
        ],
      ),
    );
  }
}

/// 목록 행 오른쪽 꺾쇠(6×10, 둘레 여백 없음)
class SafetyChevron extends StatelessWidget {
  const SafetyChevron({super.key});

  static const height = 10.0;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    CommonNavigationIconPath.arrowRight,
    width: 6,
    height: height,
    colorFilter: ColorFilter.mode(context.coconutColors.iconSecondary, BlendMode.srcIn),
  );
}

/// 선택지 행. SingleButton과 같은 겉모습이지만 긴 문구를 글자 크기를 줄이지 않고 줄바꿈한다
class SafetyChoiceRow extends StatelessWidget {
  const SafetyChoiceRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    required this.onTap,
    this.backgroundColor,
    this.subtitleColor,
    this.below,
    this.keepWords = true,
    this.padding = const EdgeInsets.all(Sizes.size20),
    this.haptic = true,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final VoidCallback onTap;
  final Color? backgroundColor;

  /// 부제 색(기본 secondaryText). 갱신 실패처럼 주의가 필요한 부제는 warningText
  final Color? subtitleColor;

  /// 부제 아래 한 줄 더(예: 이 기기 핫월렛 경고, 같은 시드인지 확인할 수 없음)
  final Widget? below;

  /// 한국어 단어 가운데 줄바꿈 막기(R1). 주소·금액 같은 값이 든 줄이면 false(제목·부제를 주어진 그대로)
  final bool keepWords;

  /// 안쪽 여백(ButtonGroup 안이면 `SingleButtonPosition.padding`)
  final EdgeInsets padding;

  /// 누를 때 가벼운 진동(앱의 ButtonGroup 행처럼 진동 없는 목록이면 false)
  final bool haptic;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return ShrinkAnimationButton(
      onPressed: () {
        if (haptic) vibrateExtraLight();
        onTap();
      },
      defaultColor: backgroundColor ?? colors.surface,
      pressedOverlayColor: colors.surfacePressOverlay,
      borderRadius: CoconutStyles.radius_400,
      animationEndValue: 0.95,
      child: Padding(
        padding: padding,
        child: Row(
          children: [
            if (leading != null) ...[leading!, CoconutLayout.spacing_400w],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    keepWords ? safetyKoText(title) : title,
                    style: CoconutTypography.body2_14_Bold.setColor(colors.primaryText),
                  ),
                  if (subtitle != null) ...[
                    CoconutLayout.spacing_50h,
                    Text(
                      keepWords ? safetyKoText(subtitle!) : subtitle!,
                      style: CoconutTypography.body3_12.setColor(subtitleColor ?? colors.secondaryText),
                    ),
                  ],
                  if (below != null) ...[CoconutLayout.spacing_100h, below!],
                ],
              ),
            ),
            CoconutLayout.spacing_200w,
            const SafetyChevron(),
          ],
        ),
      ),
    );
  }
}

/// 검토 필요 행 끝의 연노랑 알약. 따로 누르지 않고 행 전체가 같은 동작을 한다
class SafetyActionPill extends StatelessWidget {
  const SafetyActionPill({super.key, required this.text, this.danger = false});

  final String text;

  /// 사건처럼 위급한 줄: 경고 알약과 같은 모양에 위급 색(알림 화면 "확인 필요" 칩과 같은 짝, POLISH C23)
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final health = context.walletHealthColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sizes.size12, vertical: Sizes.size4),
      decoration: BoxDecoration(
        color: danger ? health.critical.withValues(alpha: 0.12) : health.warningPillBackground,
        border: Border.all(color: danger ? health.critical.withValues(alpha: 0.32) : health.warningPillBorder),
        borderRadius: BorderRadius.circular(100),
      ),
      // 긴 언어에서도 옆 글을 밀어내지 않게 폭을 정하고 한 줄로 줄여 맞춘다(POLISH C7)
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 96),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            text,
            maxLines: 1,
            style: CoconutTypography.body3_12_Bold.setColor(danger ? health.criticalText : health.warningText),
          ),
        ),
      ),
    );
  }
}

/// Premium 브랜드 표시(POLISH §2.3): 다이아를 로고 그라데이션으로 칠한다(`CoconutLogoIcon`과 같은 ShaderMask).
/// 크기는 12·20·32, 구독 환영 화면만 40. [muted]는 구독 없음·만료 카드에만 쓰는 단색 `iconSecondary`
class PremiumMark extends StatelessWidget {
  const PremiumMark({super.key, required this.size, this.muted = false})
    : assert(size == 12 || size == 20 || size == 32 || size == 40);

  final double size;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    if (context.watch<EntitlementService?>()?.showsPremium == false) return const SizedBox.shrink();
    final colors = context.coconutColors;
    final diamond = SvgPicture.asset(
      CustomWalletIcons.diamond,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(muted ? colors.iconSecondary : Colors.white, BlendMode.srcIn),
    );
    if (muted) return diamond;
    return ShaderMask(
      shaderCallback: colors.mainnetLogoGradient.createShader,
      blendMode: BlendMode.srcIn,
      child: diamond,
    );
  }
}

/// Premium 바탕(POLISH §2.3): 바깥 로고 그라데이션 링 [ringWidth] + 안쪽 `premiumSurfaceGradient`(토스트와 같은 2겹).
/// [onPressed]가 있으면 카드 전체가 버튼 하나(의미 라벨도 하나)
class PremiumSurface extends StatelessWidget {
  const PremiumSurface({
    super.key,
    required this.child,
    required this.radius,
    required this.ringWidth,
    this.padding = EdgeInsets.zero,
    this.onPressed,
    this.animate = false,
    this.gradient,
  });

  final Widget child;
  final double radius;
  final double ringWidth;

  /// 없으면 premiumSurfaceGradient
  final Gradient? gradient;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onPressed;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final onPressed = this.onPressed;
    final content = Padding(padding: padding, child: child);
    if (context.watch<EntitlementService?>()?.showsPremium == false) {
      return onPressed == null
          ? content
          : ShrinkAnimationButton(
            onPressed: onPressed,
            defaultColor: colors.surface,
            borderRadius: radius,
            child: content,
          );
    }
    // 누를 수 있으면 ShrinkAnimationButton이 링을 그리고(바깥 반지름 radius + 2, 안쪽 radius), 칠은 안쪽 단색 위에 깐다
    final innerRadius = onPressed == null ? radius - ringWidth : radius;
    final fill = DecoratedBox(
      decoration: BoxDecoration(
        gradient: gradient ?? colors.premiumSurfaceGradient,
        borderRadius: BorderRadius.circular(innerRadius),
      ),
      child:
          animate && !safetyReduceMotion(context)
              ? Stack(
                children: [
                  Positioned.fill(
                    child: ClipRRect(borderRadius: BorderRadius.circular(innerRadius), child: const _PremiumSheen()),
                  ),
                  content,
                ],
              )
              : content,
    );
    if (onPressed != null) {
      return MergeSemantics(
        child: ShrinkAnimationButton(
          onPressed: onPressed,
          borderGradient: ringWidth > 0 ? colors.mainnetLogoGradient : null,
          borderWidth: ringWidth,
          borderRadius: radius,
          child: fill,
        ),
      );
    }
    return Container(
      padding: EdgeInsets.all(ringWidth),
      decoration: BoxDecoration(gradient: colors.mainnetLogoGradient, borderRadius: BorderRadius.circular(radius)),
      child: fill,
    );
  }
}

/// 카드가 보일 때 배경에만 한 번 빛을 흘리고, 화면 밖에서는 멈춘다.
class _PremiumSheen extends StatefulWidget {
  const _PremiumSheen();

  @override
  State<_PremiumSheen> createState() => _PremiumSheenState();
}

class _PremiumSheenState extends State<_PremiumSheen> with SingleTickerProviderStateMixin {
  final _visibilityKey = UniqueKey();
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
  bool _visible = false;

  void _updateMotion() {
    if (_visible && TickerMode.of(context) && !_controller.isCompleted) {
      _controller.forward();
    } else {
      _controller.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateMotion();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tint = context.coconutColors.premiumText.withValues(alpha: 0.03);
    final highlight = Colors.white.withValues(alpha: Theme.of(context).brightness == Brightness.dark ? 0.12 : 0.6);
    return VisibilityDetector(
      key: _visibilityKey,
      onVisibilityChanged: (info) {
        if (!mounted) return;
        _visible = info.visibleFraction >= 0.4;
        _updateMotion();
      },
      child: IgnorePointer(
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final position = -2 + 4 * Curves.easeInOutCubic.transform(_controller.value);
              return DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment(position - 0.7, -0.4),
                    end: Alignment(position + 0.7, 0.4),
                    colors: [Colors.transparent, tint, highlight, tint, Colors.transparent],
                    stops: const [0, 0.3, 0.5, 0.7, 1],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// "Premium" 알약. 보통 바탕(목록 줄·지갑 정보 행·화면 머리말)에만 두고 Premium 바탕 위에는 두지 않는다
class PremiumChip extends StatelessWidget {
  const PremiumChip._();

  /// 구독 전의 유료 기능 표시. 표시하지 않을 때는 배지 여백까지 레이아웃에서 뺀다.
  static Widget builder(
    Widget Function(Widget? badge) layout, {
    Widget badge = const PremiumChip._(),
    bool showWhileVerifying = false,
  }) => Builder(
    builder: (context) {
      final service = context.watch<EntitlementService?>();
      if (service == null || !service.showsPremium) return layout(null);
      return ValueListenableBuilder<PremiumState>(
        valueListenable: service.state,
        builder: (_, state, _) {
          final hideWhileVerifying = state.status == PremiumStatus.verifying && !showWhileVerifying;
          return layout(state.isActive || service.debugOverride || hideWhileVerifying ? null : badge);
        },
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    return PremiumSurface(
      radius: 20,
      ringWidth: 1,
      padding: const EdgeInsets.symmetric(horizontal: Sizes.size8, vertical: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const PremiumMark(size: 12),
          CoconutLayout.spacing_50w,
          Text(
            t.premium.badge,
            semanticsLabel: t.premium.name,
            style: CoconutTypography.caption_10_Bold.setColor(context.coconutColors.premiumText),
          ),
        ],
      ),
    );
  }
}

/// Premium "순간" 화면 머리(페이월 PA1, Assist 비상 이동 준비): 72 원 + 1.5 링 + PremiumMark 32
class PremiumHero extends StatelessWidget {
  const PremiumHero({super.key});

  @override
  Widget build(BuildContext context) {
    if (context.watch<EntitlementService?>()?.showsPremium == false) return const SizedBox.shrink();
    return const SizedBox.square(
      dimension: 72,
      child: PremiumSurface(radius: 36, ringWidth: 1.5, child: Center(child: PremiumMark(size: 32))),
    );
  }
}

/// Premium으로 할 수 있는 다음 행동 카드(WH S3 "지금 이동"·"대응 준비", Assist "준비된 이동 있음").
/// 위급 화면의 주 버튼보다 튀지 않게 링 없이 `premiumSurfaceGradient`만 깐다
class PremiumActionCard extends StatelessWidget {
  const PremiumActionCard({
    super.key,
    required this.title,
    required this.body,
    required this.button,
    required this.onPressed,
  });

  final String title;
  final String body;
  final String button;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final showsPremium = context.watch<EntitlementService?>()?.showsPremium != false;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: showsPremium ? null : colors.surface,
        gradient: showsPremium ? colors.premiumSurfaceGradient : null,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PremiumChip.builder(
            (mark) => Row(
              children: [
                if (mark != null) ...[mark, CoconutLayout.spacing_200w],
                Expanded(child: Text(title, style: CoconutTypography.body1_16_Bold.setColor(colors.primaryText))),
              ],
            ),
            badge: const PremiumMark(size: 20),
          ),
          CoconutLayout.spacing_200h,
          Text(body, style: CoconutTypography.body3_12.setColor(colors.secondaryTextStrong)),
          CoconutLayout.spacing_400h,
          // homeSurface는 그라데이션 위에서 1.00~1.07이라 버튼이 사라진다. background는 1.14~1.25
          ShrinkAnimationButton(
            onPressed: onPressed,
            defaultColor: colors.background,
            borderRadius: 12,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
              child: Center(
                child: Text(
                  button,
                  textAlign: TextAlign.center,
                  style: CoconutTypography.body2_14_Bold.setColor(
                    showsPremium ? colors.premiumText : colors.primaryText,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SafetyIconCircle extends StatelessWidget {
  const SafetyIconCircle({super.key, required this.size, required this.background, required this.icon});

  final double size;
  final Color background;
  final Widget icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: background, shape: BoxShape.circle),
      child: icon,
    );
  }
}

/// ①②③④ 행. 설명이 있으면 제목을 굵게(지금 할 일·노출 의심), 제목만 있으면 가이드 카드처럼 보통 굵기
class SafetyNumberedRow extends StatelessWidget {
  const SafetyNumberedRow({super.key, required this.number, required this.title, this.description});

  static const _circleSize = 20.0;

  final int number;
  final String title;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final titleStyle = description == null ? CoconutTypography.body2_14 : CoconutTypography.body2_14_Bold;
    // 원을 첫 줄 가운데에 맞춘다(핫월렛 백업 가이드 팁 카드와 같은 계산)
    final lineHeight = MediaQuery.textScalerOf(context).scale(titleStyle.fontSize!) * titleStyle.height!;
    final circleTop = ((lineHeight - _circleSize) / 2).clamp(0.0, double.infinity);
    final textTop = ((_circleSize - lineHeight) / 2).clamp(0.0, double.infinity);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: circleTop),
          child: SafetyIconCircle(
            size: _circleSize,
            background: colors.iconPrimary,
            icon: Padding(
              padding: const EdgeInsets.all(2),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('$number', style: CoconutTypography.caption_10_Bold.setColor(colors.background)),
              ),
            ),
          ),
        ),
        CoconutLayout.spacing_300w,
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(top: textTop),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(safetyKoText(title), style: titleStyle.setColor(colors.primaryText)),
                if (description != null) ...[
                  CoconutLayout.spacing_50h,
                  Text(safetyKoText(description!), style: CoconutTypography.body3_12.setColor(colors.secondaryText)),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 거래 상세·지갑 상세·검증 화면의 상태 상자(수수료 올리기 오류 상자 모양)
class SafetyStatusBanner extends StatelessWidget {
  const SafetyStatusBanner({
    super.key,
    required this.background,
    required this.iconPath,
    required this.iconColor,
    required this.title,
    required this.body,
    this.linkText,
    this.onLink,
  });

  final Color background;
  final String iconPath;
  final Color iconColor;
  final String title;
  final String body;
  final String? linkText;
  final VoidCallback? onLink;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final hasLink = linkText != null && onLink != null;
    return Container(
      width: double.infinity,
      // 링크는 누르는 높이 44를 위해 위아래 14를 품는다(R7). 그만큼 바깥 아래 여백을 줄여 보이는 간격은 그대로
      padding: EdgeInsets.fromLTRB(16, 16, 16, hasLink ? 2 : 16),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(CoconutStyles.radius_200)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 아이콘을 제목 첫 줄 가운데에(글자 배율로 계산, R3)
              Padding(
                padding: EdgeInsets.only(top: safetyIconTop(context, CoconutTypography.body2_14_Bold, 20)),
                child: SvgPicture.asset(
                  iconPath,
                  width: 20,
                  height: 20,
                  colorFilter: ColorFilter.mode(iconColor, BlendMode.srcIn),
                ),
              ),
              CoconutLayout.spacing_200w,
              Expanded(
                child: Text(safetyKoText(title), style: CoconutTypography.body2_14_Bold.setColor(colors.primaryText)),
              ),
            ],
          ),
          CoconutLayout.spacing_150h,
          Padding(
            padding: const EdgeInsets.only(left: 28),
            child: Text(safetyKoText(body), style: CoconutTypography.body3_12.setColor(colors.primaryText)),
          ),
          if (hasLink)
            Align(
              alignment: Alignment.centerRight,
              child: CoconutUnderlinedButton(
                text: linkText!,
                wrapLabel: true,
                onTap: onLink!,
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 14),
                textStyle: CoconutTypography.body3_12_Bold,
                defaultColor: colors.primaryText,
              ),
            ),
        ],
      ),
    );
  }
}

/// hodl 인사이트 화면 섹션 제목과 같은 값
class SafetySectionTitle extends StatelessWidget {
  const SafetySectionTitle(this.text, {super.key, this.top = 32});

  final String text;
  final double top;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(4, top, 0, 12),
      child: Semantics(
        header: true,
        child: Text(
          safetyKoText(text),
          style: CoconutTypography.heading4_18_Bold.setColor(context.coconutColors.primaryText),
        ),
      ),
    );
  }
}
