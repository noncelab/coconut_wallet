import 'package:coconut_design_system/coconut_design_system.dart' show CoconutLayout, CoconutTypography;
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/wallet_appearance_provider.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/screens/home/widget_configure_sheet.dart';
import 'package:coconut_wallet/screens/home/wallet_balance_history_screen.dart' show walletBalanceHistoryFlight;
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/widgets/common/buttons/coconut_icon_button.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/goal_amount_views.dart';
import 'package:coconut_wallet/providers/view_model/home/goal_amount_view_model.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/goal_plan_card.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/wallet_widget_views.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/wallet_select_chips.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// 호들 인사이트에서 목표 수량 카드를 열 때 쓰는 기본 Hero 태그.
/// 인사이트를 홈 목표 위젯에서 열었으면 그 카드의 태그를 그대로 쓴다.
const goalAmountHeroTag = 'hodl-goal-amount';

/// 목표 수량: 범위 안 지갑들의 목표 진행을 자세히 본다.
/// 목표가 한 지갑에만 있으면 합산 카드만, 여러 지갑에 걸쳐 있으면 그 지갑 칩과 지갑별 목표도 보여 준다.
/// 칩을 눌러 끈 지갑은 합산 카드와 모으기 계획에서 뺀다. 모으기 계획은 목표 지갑이 하나여도 보여 준다.
class GoalAmountScreen extends StatefulWidget {
  static const routeName = '/goal-amount';

  final HodlInsightsViewModel viewModel;
  final Object heroTag;

  const GoalAmountScreen({super.key, required this.viewModel, this.heroTag = goalAmountHeroTag});

  /// 잔액 변화 화면과 같은 전환: 배경은 서서히 바뀌고 카드는 제자리에서 이어진다.
  static Future<void> open(
    BuildContext context,
    HodlInsightsViewModel viewModel, {
    Object heroTag = goalAmountHeroTag,
  }) => Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      settings: const RouteSettings(name: routeName),
      opaque: false,
      transitionDuration: const Duration(milliseconds: 450),
      reverseTransitionDuration: const Duration(milliseconds: 400),
      pageBuilder: (_, __, ___) => GoalAmountScreen(viewModel: viewModel, heroTag: heroTag),
      transitionsBuilder:
          (_, animation, __, child) =>
              FadeTransition(opacity: animation.drive(CurveTween(curve: Curves.easeOutCubic)), child: child),
    ),
  );

  @override
  State<GoalAmountScreen> createState() => _GoalAmountScreenState();
}

class _GoalAmountScreenState extends State<GoalAmountScreen> {
  /// 목표 합계·모으기 계획은 모델이 맡고, 화면은 구독해 그린다.
  late final GoalAmountViewModel _model = GoalAmountViewModel(widget.viewModel);

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  HodlInsightsViewModel get viewModel => widget.viewModel;

  String? _fiat(int sats) {
    final value = _model.fiatValue(sats);
    return value == null ? null : formatHomeFiat(value, _model.fiat);
  }

  Future<void> _openGoalSettings(BuildContext context) async {
    final settings = await WidgetConfigureSheet.openSettings(
      context,
      title: t.hodl_insights.goal_settings_title,
      heading: t.home_edit.wallet_goals,
      showIntro: false,
      spec: const HomeWidgetSettingsSpec(goals: true),
      wallets: viewModel.data.wallets,
      initial: const HomeWidgetSettings(),
    );
    if (settings != null && context.mounted) viewModel.data.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return ListenableBuilder(
      listenable: _model,
      builder: (context, _) {
        final targeted = _model.targeted;
        final multiple = _model.multiple;
        final included = _model.included;
        final goal = _model.goal;
        return Scaffold(
          backgroundColor: colors.homeBackground,
          appBar: CoconutAppBar.build(
            context: context,
            backgroundColor: colors.homeBackground,
            title: t.hodl_insights.goal_amount,
            actionButtonList: [
              CoconutAppBarActionButton(
                key: const Key('goal-amount-edit'),
                onPressed: () => _openGoalSettings(context),
                icon: SvgPicture.asset(
                  CommonActionIconPath.editOutlinedSmall,
                  width: 24,
                  height: 24,
                  colorFilter: ColorFilter.mode(colors.iconPrimary, BlendMode.srcIn),
                ),
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            bottom: false,
            child: ListView(
              key: const Key('goal-amount-list'),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
              children: [
                if (multiple) ...[
                  WalletSelectChips(
                    wrapKey: const Key('goal-amount-wallet-chips'),
                    chipKeyPrefix: 'goal-amount-chip-',
                    shares: [for (final share in targeted) share.asBalanceShare],
                    excluded: _model.excluded,
                    onToggle: _model.toggleWallet,
                  ),
                  CoconutLayout.spacing_400h,
                ],
                Hero(
                  tag: widget.heroTag,
                  flightShuttleBuilder: walletBalanceHistoryFlight,
                  child: Material(
                    key: const Key('goal-amount-card'),
                    color: colors.homeSurface,
                    borderRadius: BorderRadius.circular(20),
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child:
                          goal == null
                              // 목표를 모두 해제했으면 인사이트의 빈 카드처럼 눌러서 목표를 다시 정한다.
                              ? GestureDetector(
                                key: const Key('goal-amount-empty'),
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _openGoalSettings(context),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    HomeWidgetHeader(
                                      iconPath: FeatureWidgetIconPath.bullseyeArrow,
                                      title: t.hodl_insights.goal_amount,
                                      style: CoconutTypography.body1_16_Bold,
                                    ),
                                    CoconutLayout.spacing_300h,
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            t.hodl_insights.no_goal,
                                            style: CoconutTypography.body3_12.copyWith(
                                              color: colors.secondaryTextStrong,
                                            ),
                                          ),
                                        ),
                                        Icon(CupertinoIcons.chevron_right, size: 14, color: colors.tertiaryText),
                                      ],
                                    ),
                                  ],
                                ),
                              )
                              : GoalAmountSummary(
                                goal: goal,
                                shares: included,
                                amountNumber: _model.number,
                                amountText: _model.text,
                              ),
                    ),
                  ),
                ),
                if (multiple) ...[
                  CoconutLayout.spacing_400h,
                  _WalletGoalList(
                    shares: targeted,
                    excluded: _model.excluded,
                    amountNumber: _model.number,
                    amountText: _model.text,
                  ),
                ],
                if (goal != null) ...[
                  CoconutLayout.spacing_400h,
                  GoalPlanCard(
                    controller: _model.plan,
                    remainingSats: goal.target - goal.balance,
                    today: _model.today,
                    amountText: _model.text,
                    fiatText: _fiat,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 목표를 정한 지갑마다 목표 진행
class _WalletGoalList extends StatelessWidget {
  final List<HomeGoalShare> shares;

  /// 칩에서 끈 지갑. 흐리게 보여 준다.
  final Set<int> excluded;
  final String Function(int sats) amountNumber;
  final String Function(int sats) amountText;

  const _WalletGoalList({
    required this.shares,
    required this.excluded,
    required this.amountNumber,
    required this.amountText,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final appearances = context.watchWalletAppearance();
    return Container(
      key: const Key('goal-amount-by-wallet'),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      decoration: BoxDecoration(color: colors.homeSurface, borderRadius: BorderRadius.circular(20)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t.hodl_insights.goal_by_wallet,
            style: CoconutTypography.body1_16_Bold.copyWith(color: colors.primaryText),
          ),
          CoconutLayout.spacing_200h,
          for (var i = 0; i < shares.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 0.5, color: colors.border),
            AnimatedOpacity(
              opacity: excluded.contains(shares[i].walletId) ? 0.35 : 1,
              duration: const Duration(milliseconds: 200),
              child: _WalletGoalRow(
                share: shares[i],
                color: BalanceByWalletView.colorOf(context, shares[i].asBalanceShare, appearances: appearances),
                amountNumber: amountNumber,
                amountText: amountText,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _WalletGoalRow extends StatelessWidget {
  final HomeGoalShare share;
  final Color color;
  final String Function(int sats) amountNumber;
  final String Function(int sats) amountText;

  const _WalletGoalRow({
    required this.share,
    required this.color,
    required this.amountNumber,
    required this.amountText,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    // 목표를 정한 지갑만 넘어온다.
    final goal = share.goal!;
    return Padding(
      key: ValueKey('goal-amount-wallet-${share.walletId}'),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  share.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CoconutTypography.body2_14.copyWith(color: colors.primaryText),
                ),
              ),
              Text(goal.percentText, style: CoconutTypography.body2_14_NumberBold.copyWith(color: colors.primaryText)),
            ],
          ),
          CoconutLayout.spacing_200h,
          GoalSegmentsBar(shares: [share], target: goal.target, height: 6),
          CoconutLayout.spacing_200h,
          Text(
            '${amountNumber(share.balance)} / ${amountText(goal.target)}',
            style: CoconutTypography.body3_12_Number.copyWith(color: colors.secondaryTextStrong),
          ),
        ],
      ),
    );
  }
}
