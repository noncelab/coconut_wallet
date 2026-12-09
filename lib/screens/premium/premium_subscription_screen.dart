import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar, CoconutToast, CoconutToastLevel;
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/screens/premium/premium_subscriber_intro_screen.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutToast, CoconutToastLevel;
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/common/buttons/button_group.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/single_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/common/overlays/custom_loading_overlay.dart';
import 'package:coconut_wallet/widgets/features/safety/care_plus_motion.dart';
import 'package:coconut_wallet/widgets/features/safety/care_plus_badge.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';

/// 앱 설정 > Coconut Premium. 상태·구매 복원·스토어 구독 관리
class PremiumSubscriptionScreen extends StatelessWidget {
  const PremiumSubscriptionScreen({super.key, this.paywallSource = PaywallSource.subscription});

  /// 플랜 보기로 여는 페이월에 넘길 경로(유비키 화면에서 왔으면 유비키)
  final PaywallSource paywallSource;

  /// 스토어 구독 관리를 못 열면 알린다(해지하려는 사용자가 아무 반응 없이 멈추지 않게)
  static Future<void> _openManage(BuildContext context, EntitlementService premium) async {
    try {
      await premium.openManageSubscriptions();
    } catch (_) {
      if (!context.mounted) return;
      vibrateLightDouble();
      CoconutToast.showToast(
        context: context,
        text: t.premium.toast.manage_failed,
        isVisibleIcon: true,
        iconPath: CommonStateIconPath.triangleWarning,
        level: CoconutToastLevel.warning,
      );
    }
  }

  static Future<void> open(BuildContext context, {PaywallSource paywallSource = PaywallSource.subscription}) async {
    if (context.read<EntitlementService?>()?.showsPremium != true) return;
    await Navigator.of(context).push<void>(
      CupertinoPageRoute<void>(
        settings: const RouteSettings(name: '/premium/manage'),
        builder: (_) => CustomLoadingOverlay(child: PremiumSubscriptionScreen(paywallSource: paywallSource)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final premium = context.read<EntitlementService>();
    final store = defaultTargetPlatform == TargetPlatform.android ? 'Google Play' : 'App Store';
    return Scaffold(
      key: const Key('premium-subscription'),
      backgroundColor: colors.background,
      appBar: CoconutAppBar.build(context: context, title: t.premium.name, backgroundColor: colors.background),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ValueListenableBuilder<PremiumState>(
              valueListenable: premium.state,
              builder:
                  (context, state, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _StatusCard(state: state, paywallSource: paywallSource),
                      // 만료돼도 이미 만든 지갑·초안은 그대로 쓴다(SPEC v2)
                      if (state.status == PremiumStatus.expired) ...[
                        CoconutLayout.spacing_300h,
                        Text(
                          safetyKoText(t.premium.subscription.expired_note),
                          style: CoconutTypography.body3_12.setColor(colors.secondaryText),
                        ),
                      ],
                    ],
                  ),
            ),
            CoconutLayout.spacing_500h,
            ButtonGroup(
              buttons: [
                SingleButton(
                  key: const Key('premium-subscription-restore'),
                  enableShrinkAnim: true,
                  animationEndValue: 0.97,
                  title: t.premium.paywall.restore,
                  onPressed: () => restorePremiumPurchases(context, premium),
                ),
                SingleButton(
                  key: const Key('premium-subscription-manage'),
                  enableShrinkAnim: true,
                  animationEndValue: 0.97,
                  title: t.premium.subscription.manage(store: store),
                  rightElement: SvgPicture.asset(
                    CommonActionIconPath.export,
                    width: 16,
                    height: 16,
                    colorFilter: ColorFilter.mode(colors.iconSecondary, BlendMode.srcIn),
                  ),
                  onPressed: () => _openManage(context, premium),
                ),
              ],
            ),
            CoconutLayout.spacing_400h,
            Text(
              safetyKoText(t.premium.subscription.manage_note),
              style: CoconutTypography.caption_10.setColor(colors.secondaryText),
            ),
          ],
        ),
      ),
    );
  }
}

/// 앱 설정의 활성화 안내와 스토어 확인 상태.
String premiumStatusLabel(PremiumState state) => switch (state.status) {
  PremiumStatus.active => t.premium.subscription.active,
  PremiumStatus.verifying => t.premium.subscription.verifying,
  PremiumStatus.pending => t.premium.subscription.pending,
  _ => t.premium.subscription.not_subscribed,
};

class _StatusCard extends StatefulWidget {
  const _StatusCard({required this.state, required this.paywallSource});

  final PremiumState state;
  final PaywallSource paywallSource;

  @override
  State<_StatusCard> createState() => _StatusCardState();
}

class _StatusCardState extends State<_StatusCard> {
  bool _showedActive = false;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final paywallSource = widget.paywallSource;
    final colors = context.coconutColors;
    final subscription = t.premium.subscription;
    final title = CoconutTypography.body1_16_Bold.setColor(colors.primaryText);
    final detail = CoconutTypography.body3_12.setColor(colors.secondaryText);
    // 구독 상태 제목 앞에는 같은 브랜드 로고를 둔다
    Widget statusTitle(String text) => Row(
      children: [
        const PremiumMark(),
        CoconutLayout.spacing_200w,
        Expanded(child: Text(safetyKoText(text), style: title)),
      ],
    );
    final expiresAt = state.expiresAt;
    final plan = switch (state.period) {
      PremiumPeriod.yearly => subscription.yearly_plan,
      PremiumPeriod.monthly => subscription.monthly_plan,
      null => null,
    };
    Widget plans(String text) => InlineActionButton(
      key: const Key('premium-subscription-see-plans'),
      text: text,
      onPressed: () => PremiumPaywallScreen.open(context, source: paywallSource, fromSubscription: true),
    );
    if (state.status == PremiumStatus.active) {
      final scaledType = MediaQuery.textScalerOf(context).scale(CoconutTypography.body2_14_Bold.fontSize!);
      final large = scaledType >= 20;
      final badge = CarePlusMotion(
        key: const Key('care-plus-active-badge'),
        duration: CarePlusBadge.sweepDuration,
        initiallyComplete: _showedActive,
        onEnter: () => _showedActive = true,
        builder: (arrival, _) => CarePlusBadge(active: true, sheen: safetyReduceMotion(context) ? null : arrival),
      );
      return MergeSemantics(
        child: ShrinkAnimationButton(
          key: const Key('premium-status-active'),
          defaultColor: colors.surface,
          borderRadius: 24,
          onPressed: () => PremiumSubscriberIntroScreen.open(context, source: paywallSource, fromSubscription: true),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: large ? 10 : 16, vertical: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [Flexible(child: badge), if (!large) const SafetyChevron()],
                ),
                if (plan != null || large) ...[
                  CoconutLayout.spacing_200h,
                  Row(
                    children: [
                      if (plan != null)
                        Expanded(
                          child: Text(plan, style: CoconutTypography.body3_12.setColor(colors.secondaryTextStrong)),
                        )
                      else
                        const Spacer(),
                      if (large) const SafetyChevron(),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }
    final children = switch (state.status) {
      PremiumStatus.active => <Widget>[],
      PremiumStatus.expired => [
        statusTitle(subscription.expired_title),
        if (expiresAt != null) ...[
          CoconutLayout.spacing_200h,
          Text(subscription.expired_on(date: DateFormat('yyyy.MM.dd').format(expiresAt)), style: detail),
        ],
        CoconutLayout.spacing_400h,
        plans(subscription.resubscribe),
      ],
      PremiumStatus.none => [
        statusTitle(subscription.none_title),
        CoconutLayout.spacing_400h,
        plans(t.premium.card.explore),
      ],
      PremiumStatus.pending => [Text(safetyKoText(t.premium.purchased.pending_title), style: title)],
      PremiumStatus.verifying => [
        Shimmer.fromColors(
          enabled: !safetyReduceMotion(context),
          baseColor: colors.surfaceSkeletonBase,
          highlightColor: colors.surfaceSkeletonHighlight,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: 160,
              height: 20,
              decoration: BoxDecoration(color: colors.surfaceSkeletonBase, borderRadius: BorderRadius.circular(4)),
            ),
          ),
        ),
      ],
    };
    final content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
    return Container(
      key: Key('premium-status-${state.status.name}'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(24)),
      child: content,
    );
  }
}
