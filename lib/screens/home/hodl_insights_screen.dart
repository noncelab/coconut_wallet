import 'dart:async';
import 'package:coconut_wallet/screens/home/hodl_board.dart';
import 'dart:math' as math;

import 'package:coconut_design_system/coconut_design_system.dart'
    show CoconutLayout, CoconutTypography, CoconutToast, CoconutToastLevel;
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/screens/home/hodl_motion.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/screens/home/interactive_hero_page_route.dart';
import 'package:coconut_wallet/screens/home/widget_configure_sheet.dart';
import 'package:coconut_wallet/screens/home/balance_by_wallet_screen.dart';
import 'package:coconut_wallet/screens/home/goal_amount_screen.dart';
import 'package:coconut_wallet/screens/home/wallet_balance_history_screen.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/goal_amount_views.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/balance_history_period_chips.dart';
import 'package:coconut_wallet/services/home/goal_plan_math.dart' show goalPlanDeadlineLabel;
import 'package:coconut_wallet/services/home/wallet_widget_definitions.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/widgets/features/home/wallet_onboarding_view.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/activity_widget_views.dart';
import 'package:coconut_wallet/screens/home/transaction_activity_screen.dart';
import 'package:coconut_wallet/screens/home/utxo_summary_screen.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/utxo_summary_view.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/wallet_widget_views.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/foundation.dart' show precisionErrorTolerance, listEquals;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:coconut_wallet/widgets/common/buttons/coconut_icon_button.dart';

/// 인사이트 설정(지갑 선택·지갑별 목표 수량)을 열고 저장한다.
/// 목표 수량 상세 화면은 지갑 선택 없이 목표 수량 전용 설정을 연다.
Future<void> openHodlInsightsSettings(BuildContext context, HodlInsightsViewModel viewModel) async {
  if (viewModel.isSavingWalletSelection) return;
  final settings = await WidgetConfigureSheet.openSettings(
    context,
    title: t.hodl_insights.settings_title,
    heading: t.hodl_insights.settings_heading,
    description: t.hodl_insights.settings_description,
    headingStyle: CoconutTypography.body1_16_Bold,
    descriptionStyle: CoconutTypography.body3_12,
    showWalletsTitle: false,
    spec: const HomeWidgetSettingsSpec(wallets: true, goals: true),
    wallets: viewModel.data.wallets,
    initial: HomeWidgetSettings(walletIds: viewModel.walletIds),
  );
  if (settings == null || !context.mounted) return;
  final saved = await viewModel.saveWalletSelection(settings.walletIds);
  if (!saved && context.mounted) {
    CoconutToast.showToast(context: context, text: t.errors.storage_write_error, level: CoconutToastLevel.warning);
  }
}

/// 호들 인사이트: 잔액 추이, 목표, 지갑별 잔액, UTXO 요약, 거래 활동을 한 화면에서
/// 기간을 바꿔 가며 본다.
class HodlInsightsScreen extends StatefulWidget {
  static const routeName = '/hodl-insights';
  static const transitionDuration = Duration(milliseconds: 480);

  /// 홈 위젯에서 열면 해당 인사이트 카드로 날아오며 바뀐다.
  final Object? heroTag;
  final HodlInsightsSection? heroSection;

  const HodlInsightsScreen({super.key, this.heroTag, this.heroSection});

  /// 홈 위젯이나 모든 기능에서 연다.
  /// 저장한 지갑 선택을 복원한다. 저장 전에는 진입 위젯의 지갑 범위를 사용한다.
  /// 기간은 진입 위젯의 설정으로 시작한다.
  static Future<void> open(
    BuildContext context, {
    List<int>? walletIds,
    HomeWidgetPeriod balancePeriod = HomeWidgetPeriod.week,
    HomeWidgetPeriod activityPeriod = HomeWidgetPeriod.week,
    HodlInsightsSection section = HodlInsightsSection.balance,
    Object? heroTag,
  }) {
    final data = context.read<HomeWidgetsViewModel>().withoutFakeBalance();
    Widget page(BuildContext _) => ChangeNotifierProvider(
      create:
          (_) => HodlInsightsViewModel(
            data,
            initialSection: section,
            walletIds: walletIds,
            selectionRepository: SharedPrefsRepository(),
            balancePeriod: balancePeriod,
            activityPeriod: activityPeriod,
          ),
      child: HodlInsightsScreen(heroTag: heroTag, heroSection: section),
    );
    const settings = RouteSettings(name: routeName);
    if (heroTag == null) {
      return Navigator.of(context).push(CupertinoPageRoute(settings: settings, builder: page));
    }
    return Navigator.of(context).push(
      PageRouteBuilder(
        settings: settings,
        transitionDuration: transitionDuration,
        reverseTransitionDuration: transitionDuration,
        pageBuilder: (context, _, __) => page(context),
        transitionsBuilder:
            (context, animation, __, child) => FadeTransition(
              opacity: CurvedAnimation(parent: animation, curve: const Interval(0, 0.6, curve: Curves.easeOut)),
              child: child,
            ),
      ),
    );
  }

  @override
  State<HodlInsightsScreen> createState() => _HodlInsightsScreenState();
}

class _HodlInsightsScreenState extends State<HodlInsightsScreen> {
  final Map<HodlInsightsSection, GlobalKey> _sectionKeys = {
    for (final section in HodlInsightsSection.values) section: GlobalKey(),
  };
  bool _movedToInitialSection = false;

  /// 이미 다 차오른 목표 막대. 목표 화면에서 돌아와 위젯이 다시 만들어져도 완료 값에서 시작한다.
  final Set<String> _filledProgress = {};
  HodlInsightsSection? _highlighted;
  Animation<double>? _routeAnimation;
  bool _cardHeroActive = true;
  late bool _board = widget.heroTag == null && widget.heroSection == HodlInsightsSection.balance;
  final _balanceCardKey = GlobalKey();

  Object _detailTag(HodlInsightsSection section, Object fallback) =>
      widget.heroSection == section ? widget.heroTag ?? fallback : fallback;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.animation;
    if (identical(animation, _routeAnimation)) return;
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _routeAnimation = animation;
    _cardHeroActive = animation?.status != AnimationStatus.completed;
    animation?.addStatusListener(_onRouteStatus);
  }

  void _onRouteStatus(AnimationStatus status) {
    final active = status != AnimationStatus.completed;
    if (active != _cardHeroActive && mounted) setState(() => _cardHeroActive = active);
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    super.dispose();
  }

  /// 처음 그려진 직후 한 번만, 위젯에서 고른 구역으로 스크롤하고 잠깐 강조한다.
  void _moveToInitialSection(HodlInsightsSection section) {
    if (_movedToInitialSection) return;
    _movedToInitialSection = true;
    if (section == HodlInsightsSection.balance) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _centerInitialSection(section));
  }

  Future<void> _centerInitialSection(HodlInsightsSection section) async {
    final target = _sectionKeys[section]!.currentContext;
    if (target == null || !mounted) return;
    await Scrollable.ensureVisible(
      target,
      alignment: 0.5,
      duration: widget.heroTag == null ? const Duration(milliseconds: 350) : Duration.zero,
      curve: Curves.easeOutCubic,
    );
    if (mounted) setState(() => _highlighted = section);
  }

  Widget _section(HodlInsightsSection section, {Widget? title, required Widget child}) {
    final card =
        widget.heroTag != null &&
                widget.heroSection == section &&
                (section != HodlInsightsSection.balance || _cardHeroActive)
            ? Hero(
              transitionOnUserGestures: true,
              tag: widget.heroTag!,
              flightShuttleBuilder: _cardShuttle,
              child: child,
            )
            : child;
    return RepaintBoundary(
      key: ValueKey('hodl-insights-repaint-${section.name}'),
      child: _InitialSectionTarget(
        key: _sectionKeys[section],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null) title,
            _SectionHighlight(
              key: ValueKey('hodl-insights-highlight-${section.name}'),
              active: _highlighted == section && widget.heroTag == null,
              child: widget.heroTag != null ? card : HodlEntrance(index: section.index, child: card),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openSettings(BuildContext context, HodlInsightsViewModel viewModel) =>
      openHodlInsightsSettings(context, viewModel);

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final viewModel = context.watch<HodlInsightsViewModel>();
    if (_board && !viewModel.isLoading && !viewModel.hasNoWallets) {
      return HodlBoard.c(
        settings: () => _openSettings(context, viewModel),
        classic: () => setState(() => _board = false),
      );
    }
    if (!viewModel.isLoading && widget.heroTag == null) _moveToInitialSection(viewModel.initialSection);
    return Scaffold(
      backgroundColor: colors.homeBackground,
      appBar: CoconutAppBar.build(
        context: context,
        backgroundColor: colors.homeBackground,
        title: t.hodl_insights.title,
        actionButtonList: [
          if (!viewModel.hasNoWallets)
            CoconutAppBarActionButton(
              onPressed: () => setState(() => _board = true),
              icon: Icon(Icons.dashboard_outlined, color: colors.iconPrimary),
            ),
          if (!viewModel.hasNoWallets)
            CoconutAppBarActionButton(
              key: const Key('hodl-insights-settings'),
              onPressed: () => _openSettings(context, viewModel),
              icon: SvgPicture.asset(
                FeatureSettingsIconPath.settings,
                colorFilter: ColorFilter.mode(colors.iconPrimary, BlendMode.srcIn),
              ),
            ),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child:
            viewModel.isLoading
                ? const Center(child: CircularProgressIndicator())
                : viewModel.hasNoWallets
                ? const _NoWalletsView()
                // A box viewport corrects overscroll during child relayout, even while a pointer is held.
                // Keep the native bounce with a sliver viewport when reveal/data updates relayout these cards.
                : CustomScrollView(
                  // Match SingleChildScrollView's inherited physics, including content that fits.
                  physics: ScrollConfiguration.of(context).getScrollPhysics(context),
                  key: const Key('hodl-insights-list'),
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(0, widget.heroTag == null ? 8 : 0, 0, _contentBottomPadding),
                      sliver: _InitialSectionSliver(
                        targetKey:
                            widget.heroTag != null && viewModel.initialSection != HodlInsightsSection.balance
                                ? _sectionKeys[viewModel.initialSection]
                                : null,
                        topPadding: widget.heroTag != null ? 8 : 0,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _section(
                                    HodlInsightsSection.balance,
                                    title: _SectionTitle(
                                      t.wallet_balance_history_screen.title,
                                      top: 0,
                                      onTap:
                                          () => WalletBalanceHistoryScreen.open(
                                            context,
                                            viewModel,
                                            cardHeight: _balanceCardKey.currentContext?.size?.height,
                                          ),
                                    ),
                                    child: _BalanceCard(key: _balanceCardKey, viewModel: viewModel),
                                  ),
                                  _section(
                                    HodlInsightsSection.goal,
                                    title: _SectionTitle(
                                      t.hodl_insights.goal_amount,
                                      trailing: const HodlCoconut(),
                                      top: 16,
                                      onTap:
                                          viewModel.goal == null
                                              ? () => _openSettings(context, viewModel)
                                              : () => GoalAmountScreen.open(
                                                context,
                                                viewModel,
                                                heroTag: _detailTag(HodlInsightsSection.goal, goalAmountHeroTag),
                                              ),
                                    ),
                                    child: _GoalCard(
                                      viewModel: viewModel,
                                      filledProgress: _filledProgress,
                                      onSetGoal: () => _openSettings(context, viewModel),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            _LowerBand(
                              children: [
                                _section(
                                  HodlInsightsSection.balanceByWallet,
                                  title: _SectionTitle(
                                    t.home_widgets.balance_by_wallet,
                                    top: 12,
                                    onTap:
                                        () => BalanceByWalletScreen.open(
                                          context,
                                          viewModel,
                                          heroTag: _detailTag(
                                            HodlInsightsSection.balanceByWallet,
                                            balanceByWalletHeroTag,
                                          ),
                                        ),
                                  ),
                                  child: _BalanceByWalletCard(viewModel: viewModel, filledProgress: _filledProgress),
                                ),
                              ],
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _section(
                                    HodlInsightsSection.utxo,
                                    title: _SectionTitle(
                                      t.hodl_insights.utxo_summary,
                                      top: 0,
                                      onTap:
                                          () => UtxoSummaryScreen.open(
                                            context,
                                            viewModel,
                                            heroTag: _detailTag(HodlInsightsSection.utxo, utxoSummaryHeroTag),
                                          ),
                                    ),
                                    child: _UtxoSummaryCard(viewModel: viewModel, filledProgress: _filledProgress),
                                  ),
                                  _section(
                                    HodlInsightsSection.activity,
                                    title: _SectionTitle(
                                      t.hodl_insights.transaction_activity,
                                      top: _sectionGap,
                                      onTap:
                                          () => TransactionActivityScreen.open(
                                            context,
                                            viewModel,
                                            heroTag: _detailTag(
                                              HodlInsightsSection.activity,
                                              transactionActivityHeroTag,
                                            ),
                                          ),
                                      trailing: BalanceHistoryPeriodChips(
                                        key: const Key('hodl-insights-activity-periods'),
                                        selected: viewModel.activityPeriod,
                                        onSelected: viewModel.selectActivityPeriod,
                                        backgroundColor: HomeCardSurface.of(context),
                                      ),
                                    ),
                                    child: _ActivityCard(viewModel: viewModel, filledProgress: _filledProgress),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
      ),
    );
  }
}

const _contentBottomPadding = 96.0;

class _InitialSectionTarget extends SingleChildRenderObjectWidget {
  const _InitialSectionTarget({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderInitialSectionTarget();
}

class _RenderInitialSectionTarget extends RenderProxyBox {
  Rect layoutBounds = Rect.zero;

  @override
  void performLayout() {
    super.performLayout();
    layoutBounds = Offset.zero & size;
  }
}

/// Position the first Hero destination during layout, before HeroController measures it.
class _InitialSectionSliver extends SingleChildRenderObjectWidget {
  final GlobalKey? targetKey;
  final double topPadding;

  const _InitialSectionSliver({required this.targetKey, required this.topPadding, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderInitialSectionSliver(targetKey, topPadding);
}

class _RenderInitialSectionSliver extends RenderSliverToBoxAdapter {
  final GlobalKey? targetKey;
  final double _leading;
  bool _positioned = false;

  _RenderInitialSectionSliver(this.targetKey, this._leading);

  @override
  void performLayout() {
    super.performLayout();
    if (child == null) return;
    assert(constraints.axisDirection == AxisDirection.down && constraints.growthDirection == GrowthDirection.forward);
    if (!_positioned && targetKey != null) {
      final target = targetKey!.currentContext?.findRenderObject();
      if (target is _RenderInitialSectionTarget && target.hasSize) {
        final bounds = MatrixUtils.transformRect(target.getTransformTo(child), target.layoutBounds);
        final maxOffset = math.max(
          0.0,
          child!.size.height + _leading + _contentBottomPadding - constraints.viewportMainAxisExtent,
        );
        final offset = (bounds.center.dy + _leading - constraints.viewportMainAxisExtent / 2).clamp(0.0, maxOffset);
        _positioned = true;
        final correction = offset - constraints.scrollOffset;
        if (correction.abs() > precisionErrorTolerance) {
          geometry = SliverGeometry(scrollOffsetCorrection: correction);
          return;
        }
      }
    }
    if (_leading == 0) return;
    final extent = child!.size.height + _leading;
    final painted = calculatePaintOffset(constraints, from: 0, to: extent);
    geometry = SliverGeometry(
      scrollExtent: extent,
      paintExtent: painted,
      cacheExtent: calculateCacheOffset(constraints, from: 0, to: extent),
      maxPaintExtent: extent,
      hitTestExtent: painted,
      hasVisualOverflow: extent > constraints.remainingPaintExtent || constraints.scrollOffset > 0,
    );
    setChildParentData(child!, constraints, geometry!);
    final data = child!.parentData! as SliverPhysicalParentData;
    data.paintOffset += Offset(0, _leading);
  }

  @override
  double childMainAxisPosition(RenderBox child) => _leading - constraints.scrollOffset;

  @override
  double childScrollOffset(RenderObject child) => _leading;
}

/// 지갑별 잔액 · UTXO 요약 · 거래 활동 사이: 위 카드 아래에서 다음 제목 글자까지
const _sectionGap = 40.0;

/// 카드 이동 중 출발 내용을 먼저 걷고 도착 내용을 나타낸다.
/// 각 내용은 제 크기에서 폭에 맞춰 줄인다.
Widget _cardShuttle(
  BuildContext flightContext,
  Animation<double> animation,
  HeroFlightDirection direction,
  BuildContext fromHeroContext,
  BuildContext toHeroContext,
) {
  // 홈에서 이어진 Hero 태그로 상세 화면에서 돌아올 때도 상세 전환을 사용한다.
  if (direction == HeroFlightDirection.pop && ModalRoute.of(fromHeroContext) is InteractiveHeroPageRoute) {
    return walletBalanceHistoryFlight(flightContext, animation, direction, fromHeroContext, toHeroContext);
  }
  final push = direction == HeroFlightDirection.push;
  final widgetContext = push ? fromHeroContext : toHeroContext;
  final cardContext = push ? toHeroContext : fromHeroContext;
  final progress = CurvedAnimation(
    parent: ModalRoute.of(cardContext)?.animation ?? animation,
    curve: const Interval(0.15, 0.85),
  );
  double? revealed;
  if (!push) {
    void visit(Element element) {
      if (element is StatefulElement && element.state is _OpenProgressState) {
        revealed = (element.state as _OpenProgressState)._value;
        return;
      }
      element.visitChildren(visit);
    }

    (cardContext as Element).visitChildren(visit);
  }
  Widget sized(BuildContext heroContext) {
    final size = (heroContext.findRenderObject() as RenderBox?)?.size ?? Size.zero;
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: FittedBox(
        fit: BoxFit.fitWidth,
        alignment: Alignment.topCenter,
        clipBehavior: Clip.hardEdge,
        child: SizedBox.fromSize(
          size: size,
          child: InheritedTheme.capture(from: heroContext, to: Navigator.of(heroContext).context).wrap(
            HomeCardSurface(
              color: HomeCardSurface.of(heroContext),
              child: _HeroFlightRoute(
                animation: ModalRoute.of(heroContext)?.animation ?? kAlwaysCompleteAnimation,
                revealed: revealed,
                child: (heroContext.widget as Hero).child,
              ),
            ),
          ),
        ),
      ),
    );
  }

  return Builder(
    builder: (context) {
      // Keep the shared app palette live while retaining route-local card surfaces.
      Theme.of(context);
      return Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(color: HomeCardSurface.of(cardContext), borderRadius: BorderRadius.circular(20)),
          ),
          FadeTransition(
            opacity: ReverseAnimation(CurvedAnimation(parent: progress, curve: const Interval(0, 0.5))),
            child: sized(widgetContext),
          ),
          FadeTransition(
            opacity: CurvedAnimation(parent: progress, curve: const Interval(0.5, 1)),
            child: sized(cardContext),
          ),
        ],
      );
    },
  );
}

/// Shuttle copies keep the owning route's progress instead of starting entry effects in the overlay.
class _HeroFlightRoute extends InheritedWidget {
  final Animation<double> animation;
  final double? revealed;

  const _HeroFlightRoute({required this.animation, this.revealed, required super.child});

  @override
  bool updateShouldNotify(_HeroFlightRoute oldWidget) =>
      animation != oldWidget.animation || revealed != oldWidget.revealed;
}

String _btcNumber(HodlInsightsViewModel viewModel, int sats) => viewModel.data.unit.displayBitcoinAmount(sats);

String _btcText(HodlInsightsViewModel viewModel, int sats) =>
    viewModel.data.unit.displayBitcoinAmount(sats, withUnit: true);

HomeAmount _btcAmount(HodlInsightsViewModel viewModel, int sats) =>
    HomeAmount(_btcNumber(viewModel, sats), viewModel.data.unit.symbol, unitFirst: viewModel.data.unit.isPrefixSymbol);

/// 잔액 숫자와 단위.
/// [HomeAmountText]와 같은 순서지만 FittedBox 없이 그려서 옆 글자와 기준선을 맞출 수 있다.
List<TextSpan> _amountSpans(HomeAmount amount, TextStyle numberStyle, TextStyle unitStyle, Color color) {
  final number = TextSpan(
    text: amount.number,
    style: numberStyle.copyWith(color: color, fontFeatures: const [FontFeature.tabularFigures()]),
  );
  if (amount.unit.isEmpty) return [number];
  final unit = TextSpan(text: amount.unit, style: unitStyle.copyWith(color: color));
  final gap = TextSpan(text: ' ', style: unitStyle);
  return amount.unitFirst ? [unit, gap, number] : [number, gap, unit];
}

/// [Text.rich]가 그릴 때와 같은 조건(주변 기본 스타일, 글자 배율, 언어)으로 잰 한 줄 폭
double _spanWidth(BuildContext context, List<TextSpan> spans) {
  final painter = TextPainter(
    text: TextSpan(style: DefaultTextStyle.of(context).style, children: spans),
    textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width.ceilToDouble();
  painter.dispose();
  return width;
}

/// 위젯에서 들어온 구역을 옅은 색으로 덮었다가 서서히 걷어 낸다.
class _SectionHighlight extends StatefulWidget {
  static const duration = Duration(milliseconds: 1200);

  final bool active;
  final Widget child;

  const _SectionHighlight({super.key, required this.active, required this.child});

  @override
  State<_SectionHighlight> createState() => _SectionHighlightState();
}

class _SectionHighlightState extends State<_SectionHighlight> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this, duration: _SectionHighlight.duration);
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context);
    if (_reduceMotion) _controller.value = 0;
  }

  @override
  void didUpdateWidget(covariant _SectionHighlight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active && !_reduceMotion) _controller.reverse(from: 1);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder:
          (context, child) => DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              color: context.coconutColors.primaryText.withValues(
                alpha: 0.16 * Curves.easeIn.transform(_controller.value),
              ),
              borderRadius: BorderRadius.circular(20),
            ),
            child: child,
          ),
    );
  }
}

/// 지갑이 없을 때: 인사이트로 볼 수 있는 것을 소개하고 첫 지갑 추가로 이끈다.
class _NoWalletsView extends StatelessWidget {
  const _NoWalletsView();

  @override
  Widget build(BuildContext context) {
    final copy = t.hodl_insights.empty;
    Widget svg(String asset) => WalletOnboardingView.svgIcon(context, asset);
    return KeyedSubtree(
      key: const Key('hodl-insights-no-wallets'),
      child: WalletOnboardingView(
        heroIconPath: FeatureWalletIconPath.pie,
        title: copy.title,
        onAddWallet: () => openWalletAddFor(context, WalletStackKind.all),
        items: [
          WalletOnboardingItem(
            icon: svg(FeatureWidgetIconPath.trendingUp),
            title: copy.balance_title,
            description: copy.balance_description,
          ),
          WalletOnboardingItem(
            icon: svg(FeatureWidgetIconPath.bullseyeArrow),
            title: copy.goal_title,
            description: copy.goal_description,
          ),
          WalletOnboardingItem(
            icon: svg(FeatureWalletIconPath.pie),
            title: copy.by_wallet_title,
            description: copy.by_wallet_description,
          ),
          WalletOnboardingItem(
            icon: svg(FeatureWidgetIconPath.coinStack),
            title: copy.utxo_title,
            description: copy.utxo_description,
          ),
          WalletOnboardingItem(
            icon: svg(FeatureWidgetIconPath.chartBar),
            title: copy.activity_title,
            description: copy.activity_description,
          ),
        ],
      ),
    );
  }
}

/// 지갑별 잔액 구역: 회색 띠가 카드 중간부터 천천히 옅어져 UTXO 요약 제목에서 끝난다.
/// 띠 위 카드는 바탕색으로 뒤집는다.
class _LowerBand extends StatelessWidget {
  /// 카드 아래 띠의 끝 여백. 띠는 카드 중간부터 천천히 옅어져 이 여백 끝에서 사라진다.
  static const _fadeHeight = _sectionGap;

  final List<Widget> children;

  const _LowerBand({required this.children});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final surface = colors.homeSurface;
    return Container(
      key: const Key('hodl-insights-lower-band'),
      margin: const EdgeInsets.only(top: 24),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, _fadeHeight),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [surface, surface, surface.withValues(alpha: 0.55), surface.withValues(alpha: 0)],
          stops: const [0, 0.45, 0.8, 1],
        ),
      ),
      child: HomeCardSurface(
        color: colors.homeBackground,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      ),
    );
  }
}

/// 상세 화면으로 확대되는 잔액 그래프.
class _BalanceChart extends StatefulWidget {
  final HodlInsightsViewModel viewModel;
  const _BalanceChart({required this.viewModel});

  @override
  State<_BalanceChart> createState() => _BalanceChartState();
}

class _BalanceChartState extends State<_BalanceChart> with SingleTickerProviderStateMixin {
  static const _columns = 120;
  late final AnimationController _morph;
  late final CurvedAnimation _curve;
  late List<int> _sourceValues;
  late List<double> _from;
  late List<double> _to;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _sourceValues = List.of(widget.viewModel.chartBalances);
    _from = _to = _chartColumns(_sourceValues);
    _morph = AnimationController(vsync: this, duration: const Duration(milliseconds: 400), value: 1);
    _curve = CurvedAnimation(parent: _morph, curve: Curves.easeInOutCubic);
  }

  /// 기간마다 다른 점 개수와 Y축 범위를 같은 화면 좌표의 열로 맞춘다.
  List<double> _chartColumns(List<int> values) {
    if (values.isEmpty) return List.filled(_columns, 0.5);
    final minimum = values.reduce(math.min);
    final range = values.reduce(math.max) - minimum;
    if (range == 0 || values.length == 1) return List.filled(_columns, 0.5);
    final points = [
      for (var i = 0; i < values.length; i++) Offset(i / (values.length - 1), (values[i] - minimum) / range),
    ];
    // 기존 곡선을 X축 기준으로 샘플링해 기간별 곡선의 모양을 유지한다.
    final metric = smoothPath(points).computeMetrics().first;
    return List.generate(_columns, (column) {
      if (column == 0) return points.first.dy;
      if (column == _columns - 1) return points.last.dy;
      final x = column / (_columns - 1);
      var low = 0.0;
      var high = metric.length;
      for (var step = 0; step < 16; step++) {
        final middle = (low + high) / 2;
        final point = metric.getTangentForOffset(middle)!.position;
        if (point.dx < x) {
          low = middle;
        } else {
          high = middle;
        }
      }
      return metric.getTangentForOffset((low + high) / 2)!.position.dy;
    });
  }

  List<double> get _displayed => [for (var i = 0; i < _columns; i++) _from[i] + (_to[i] - _from[i]) * _curve.value];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context);
    if (_reduceMotion) _morph.value = 1;
  }

  @override
  void didUpdateWidget(covariant _BalanceChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    final values = widget.viewModel.chartBalances;
    if (listEquals(_sourceValues, values)) return;
    _sourceValues = List.of(values);
    _from = _displayed;
    _to = _chartColumns(values);
    if (_reduceMotion) {
      _morph.value = 1;
    } else {
      _morph.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _morph.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chart = Material(
      color: Colors.transparent,
      child: AnimatedBuilder(
        animation: _morph,
        builder: (_, __) => HomeSparkline(values: _displayed, minimum: 0, maximum: 1),
      ),
    );
    if (context.findAncestorWidgetOfExactType<Hero>() != null) return chart;
    return Hero(
      transitionOnUserGestures: true,
      tag: walletBalanceHistoryHeroTag,
      flightShuttleBuilder: walletBalanceHistoryFlight,
      child: chart,
    );
  }
}

class _InsightCard extends StatelessWidget {
  final Widget child;

  const _InsightCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: HomeCardSurface.of(context), borderRadius: BorderRadius.circular(20)),
      child: child,
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;
  final double top;

  final VoidCallback onTap;

  const _SectionTitle(this.text, {required this.onTap, this.trailing, this.top = 32});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 12),
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          text,
                          style: CoconutTypography.heading4_18_Bold.copyWith(color: colors.primaryText),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(CupertinoIcons.chevron_right, size: 16, color: colors.secondaryText),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class _BalanceCard extends StatefulWidget {
  final HodlInsightsViewModel viewModel;

  const _BalanceCard({super.key, required this.viewModel});

  @override
  State<_BalanceCard> createState() => _BalanceCardState();
}

class _BalanceCardState extends State<_BalanceCard> {
  /// 총 잔액 라벨, 잔액, 환산액 사이 간격
  static const _rowGap = 0.0;

  /// 줄 위아래 여백을 줄여 세 줄을 촘촘하게 붙인다.
  static const _lineHeight = 1.15;
  double _periodSwipeDistance = 0;

  HodlInsightsViewModel get viewModel => widget.viewModel;

  void _endPeriodSwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final movement = _periodSwipeDistance.abs() >= 24 ? _periodSwipeDistance : (velocity.abs() >= 300 ? velocity : 0.0);
    _periodSwipeDistance = 0;
    if (movement == 0) return;
    final direction = Directionality.of(context) == TextDirection.rtl ? 1 : -1;
    final index = (viewModel.balancePeriod.index + movement.sign.toInt() * direction).clamp(
      0,
      HomeWidgetPeriod.values.length - 1,
    );
    viewModel.selectBalancePeriod(HomeWidgetPeriod.values[index]);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final data = viewModel.data;
    final delta = viewModel.changeSats;
    final deltaColor = homePriceColorOf(context, delta.sign.toDouble(), neutral: colors.primaryText);
    final days = viewModel.chartDays;
    final rate = viewModel.changeRate;
    final rateColor = homePriceColorOf(context, rate, neutral: colors.tertiaryText);
    final hasChange = rate != null && rate != 0;
    final card = _InsightCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(boldText: false),
                  child: Text(
                    t.hodl_insights.total_balance,
                    key: const Key('hodl-insights-total-label'),
                    style: CoconutTypography.body3_12.copyWith(
                      color: colors.secondaryTextStrong,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ),
              ),
              BalanceHistoryPeriodChips(
                key: const Key('hodl-insights-balance-periods'),
                selected: viewModel.balancePeriod,
                onSelected: viewModel.selectBalancePeriod,
              ),
            ],
          ),
          const SizedBox(height: _rowGap),
          LayoutBuilder(
            builder: (context, constraints) {
              final rateStyle = CoconutTypography.body3_12.copyWith(color: rateColor, height: _lineHeight);
              final rateText = hasChange ? formatHomeRate(rate) : '–';
              final rateWidth = measureHomeText(context, rateText, rateStyle) + (hasChange ? 14 + 2 : 0);
              final amount = _btcAmount(viewModel, viewModel.balance);
              final numberStyle = CoconutTypography.heading3_21_NumberBold.copyWith(height: _lineHeight);
              final unitStyle = CoconutTypography.body1_16_Number.copyWith(height: _lineHeight);
              final available = constraints.maxWidth - rateWidth - 12 - 1;
              var scale = 1.0;
              TextStyle scaled(TextStyle style) => style.copyWith(fontSize: style.fontSize! * scale);
              for (var attempt = 0; attempt < 3; attempt++) {
                final width = _spanWidth(
                  context,
                  _amountSpans(amount, scaled(numberStyle), scaled(unitStyle), colors.primaryText),
                );
                if (width <= available || width == 0) break;
                scale *= available / width;
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: HodlCount(
                      value: viewModel.balance,
                      builder: (sats) => Text.rich(
                        key: const Key('hodl-insights-balance'),
                        TextSpan(
                          children: _amountSpans(_btcAmount(viewModel, sats), scaled(numberStyle), scaled(unitStyle), colors.primaryText),
                        ),
                        semanticsLabel: _btcText(viewModel, viewModel.balance),
                        maxLines: 1,
                        softWrap: false,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (hasChange) ...[
                    Icon(
                      rate > 0 ? CupertinoIcons.arrowtriangle_up_fill : CupertinoIcons.arrowtriangle_down_fill,
                      size: 12,
                      color: rateColor,
                    ),
                    const SizedBox(width: 2),
                  ],
                  Text(rateText, key: const Key('hodl-insights-balance-rate'), style: rateStyle),
                ],
              );
            },
          ),
          const SizedBox(height: _rowGap),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  formatHomeFiat(data.fiatValueOf(viewModel.balance, data.fiat), data.fiat),
                  key: const Key('hodl-insights-balance-fiat'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CoconutTypography.body2_14_Number.copyWith(
                    color: colors.secondaryTextStrong,
                    height: _lineHeight,
                  ),
                ),
              ),
              CoconutLayout.spacing_300w,
              Text(
                '${delta >= 0 ? '+' : '-'} ${_btcText(viewModel, delta.abs())}',
                key: const Key('hodl-insights-balance-delta'),
                style: CoconutTypography.body3_12_Number.copyWith(color: deltaColor, height: _lineHeight),
              ),
            ],
          ),
          CoconutLayout.spacing_500h,
          SizedBox(
            key: const Key('hodl-insights-balance-chart'),
            height: 88,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (_) => _periodSwipeDistance = 0,
              onHorizontalDragUpdate: (details) => _periodSwipeDistance += details.primaryDelta ?? 0,
              onHorizontalDragEnd: _endPeriodSwipe,
              onHorizontalDragCancel: () => _periodSwipeDistance = 0,
              child: RepaintBoundary(child: _BalanceChart(viewModel: viewModel)),
            ),
          ),
          CoconutLayout.spacing_200h,
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final day in days)
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      viewModel.chartUsesMonths ? formatHomeMonth(day) : formatHomeShortDate(day),
                      maxLines: 1,
                      style: CoconutTypography.caption_10_Number.copyWith(color: colors.tertiaryText),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
    if (context.findAncestorWidgetOfExactType<Hero>() != null) return card;
    return GestureDetector(
      key: const Key('hodl-insights-balance-card'),
      behavior: HitTestBehavior.opaque,
      onTap:
          () => WalletBalanceHistoryScreen.open(
            context,
            viewModel,
            cardHeight: (context.findRenderObject() as RenderBox?)?.size.height,
          ),
      child: card,
    );
  }
}

/// 화면을 열 때 차오르는 값(목표 막대, 지갑별 잔액 도넛).
/// 화면이 다 열린 뒤 잠깐 쉬었다가 0에서 천천히 차오르고,
/// 값이 바뀌면 지금 값에서 이어서 움직인다.
class _OpenProgress extends StatefulWidget {
  static const fillDuration = Duration(milliseconds: 1600);
  static const startDelay = Duration(milliseconds: 250);

  final double progress;
  final Curve curve;
  final Widget Function(BuildContext context, double progress) builder;

  /// 다 차오른 뒤 [filledId]를 기록하는 집합. 이미 들어 있으면 처음부터 가득 찬 상태로 시작한다.
  final Set<String>? filled;
  final String? filledId;

  const _OpenProgress({
    required this.progress,
    required this.builder,
    this.curve = Curves.easeOutCubic,
    this.filled,
    this.filledId,
  });

  @override
  State<_OpenProgress> createState() => _OpenProgressState();
}

class _OpenProgressState extends State<_OpenProgress> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this, duration: _OpenProgress.fillDuration);
  late final Animation<double> _curve = CurvedAnimation(parent: _controller, curve: widget.curve);
  double _from = 0;
  late double _to = widget.progress;
  Animation<double>? _route;
  Timer? _start;
  bool _reduceMotion = false;
  double? _flightValue;

  bool get _alreadyFilled => widget.filledId != null && (widget.filled?.contains(widget.filledId) ?? false);

  @override
  void initState() {
    super.initState();
    if (_alreadyFilled) {
      _from = widget.progress;
      _controller.value = 1;
    }
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && widget.filledId != null) widget.filled?.add(widget.filledId!);
    });
  }

  double get _value => _from + (_to - _from) * _curve.value;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final flight = context.dependOnInheritedWidgetOfExactType<_HeroFlightRoute>();
    _flightValue = flight?.revealed;
    if (_flightValue != null) return;
    _reduceMotion = MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context);
    if (_reduceMotion) {
      _start?.cancel();
      _route?.removeStatusListener(_onRouteStatus);
      _controller.value = 1;
    }
    if (_route != null) return;
    if (_alreadyFilled) {
      _route = kAlwaysCompleteAnimation;
      return;
    }
    final route = flight?.animation ?? ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation;
    _route = route;
    if (_reduceMotion) return;
    if (route.isCompleted) {
      _scheduleStart();
    } else {
      route.addStatusListener(_onRouteStatus);
    }
  }

  void _onRouteStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _route?.removeStatusListener(_onRouteStatus);
    _scheduleStart();
  }

  void _scheduleStart() {
    _start = Timer(_OpenProgress.startDelay, () {
      if (mounted) _controller.forward(from: 0);
    });
  }

  @override
  void didUpdateWidget(covariant _OpenProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.progress == _to) return;
    _from = _value;
    _to = widget.progress;
    if (_reduceMotion) {
      _controller.value = 1;
      return;
    }
    if (_start?.isActive ?? false) return;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _start?.cancel();
    _route?.removeStatusListener(_onRouteStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      AnimatedBuilder(animation: _controller, builder: (context, _) => widget.builder(context, _flightValue ?? _value));
}

class _GoalCard extends StatelessWidget {
  final HodlInsightsViewModel viewModel;
  final Set<String> filledProgress;

  /// 목표가 없을 때 카드를 누르면 설정을 연다.
  final VoidCallback onSetGoal;

  const _GoalCard({required this.viewModel, required this.filledProgress, required this.onSetGoal});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final goal = viewModel.goal;
    if (goal == null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onSetGoal,
        child: _InsightCard(
          child: Column(
            key: const Key('hodl-insights-goal'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                key: const Key('hodl-insights-goal-empty'),
                children: [
                  Expanded(
                    child: Text(
                      t.hodl_insights.no_goal,
                      style: CoconutTypography.body3_12.copyWith(color: colors.secondaryTextStrong),
                    ),
                  ),
                  Icon(CupertinoIcons.chevron_right, size: 14, color: colors.tertiaryText),
                ],
              ),
            ],
          ),
        ),
      );
    }
    final summary = viewModel.goalPlanSummary;
    String? planSummary;
    if (summary != null) {
      final progress = switch (summary.status) {
        GoalPlanStatus.reached => t.hodl_insights.goal_plan_reached,
        GoalPlanStatus.expired => t.hodl_insights.goal_plan_expired,
        GoalPlanStatus.active =>
          '${summary.cycle.label} ${_btcText(viewModel, summary.perInstallment)} · ${goalPlanDeadlineLabel(summary.daysLeft)}',
      };
      planSummary = [if (summary.walletName != null) summary.walletName, progress].join(' · ');
    }
    final card = _InsightCard(
      child: _OpenProgress(
        progress: 1,
        filled: filledProgress,
        filledId: 'goal',
        builder:
            (context, reveal) => GoalAmountSummary(
              showTitle: false,
              planSummary: planSummary,
              goal: goal,
              shares: viewModel.goalShares,
              amountNumber: (sats) => _btcNumber(viewModel, sats),
              amountText: (sats) => _btcText(viewModel, sats),
              reveal: reveal,
            ),
      ),
    );
    // 홈 목표 위젯에서 열었으면 이미 그 카드의 Hero 안에 있다. 그 태그로 목표 수량 화면에 이어진다.
    final ancestorHero = context.findAncestorWidgetOfExactType<Hero>();
    final heroTag = ancestorHero?.tag ?? goalAmountHeroTag;
    return GestureDetector(
      key: const Key('hodl-insights-goal-card'),
      behavior: HitTestBehavior.opaque,
      onTap: () => GoalAmountScreen.open(context, viewModel, heroTag: heroTag),
      child:
          ancestorHero != null
              ? card
              : Hero(
                transitionOnUserGestures: true,
                tag: goalAmountHeroTag,
                flightShuttleBuilder: walletBalanceHistoryFlight,
                child: card,
              ),
    );
  }
}

/// 지갑별 잔액 카드. 누르면 지갑별 잔액 상세로 이어진다. 전환은 목표 수량 카드와 같다.
class _BalanceByWalletCard extends StatelessWidget {
  final HodlInsightsViewModel viewModel;
  final Set<String> filledProgress;

  const _BalanceByWalletCard({required this.viewModel, required this.filledProgress});

  @override
  Widget build(BuildContext context) {
    // 홈 위젯에서 열었으면 이미 그 카드의 Hero 안에 있다. 그 태그로 상세 화면에 이어진다.
    final ancestorHero = context.findAncestorWidgetOfExactType<Hero>();
    final heroTag = ancestorHero?.tag ?? balanceByWalletHeroTag;
    final card = SizedBox(
      height: 200,
      child: _OpenProgress(
        progress: 1,
        filled: filledProgress,
        filledId: 'balanceByWallet',
        builder:
            (context, reveal) => BalanceByWalletView(
              key: const Key('hodl-insights-balance-by-wallet'),
              shares: viewModel.balanceShares(t.home_widgets.others),
              total: _btcAmount(viewModel, viewModel.balance),
              amountText: (sats) => _btcNumber(viewModel, sats),
              reveal: reveal,
              onPressed: () => BalanceByWalletScreen.open(context, viewModel, heroTag: heroTag),
            ),
      ),
    );
    return ancestorHero != null
        ? card
        : Hero(
          transitionOnUserGestures: true,
          tag: balanceByWalletHeroTag,
          flightShuttleBuilder: walletBalanceHistoryFlight,
          child: card,
        );
  }
}

/// UTXO 요약 카드. 누르면 UTXO 요약 상세로 이어진다. 전환은 목표 수량·지갑별 잔액 카드와 같다.
class _UtxoSummaryCard extends StatelessWidget {
  final HodlInsightsViewModel viewModel;
  final Set<String> filledProgress;

  const _UtxoSummaryCard({required this.viewModel, required this.filledProgress});

  @override
  Widget build(BuildContext context) {
    final card = _InsightCard(
      child: _OpenProgress(
        progress: 1,
        curve: Curves.linear,
        filled: filledProgress,
        filledId: 'utxo',
        builder:
            (context, shown) => UtxoSummaryView(
              keyPrefix: 'hodl-insights',
              buckets: viewModel.utxoBuckets,
              bucketColors: viewModel.data.utxoBucketColors,
              amountText: (sats) => _btcText(viewModel, sats),
              shown: shown,
            ),
      ),
    );
    // 홈 위젯에서 열었으면 이미 그 카드의 Hero 안에 있다. 그 태그로 상세 화면에 이어진다.
    final ancestorHero = context.findAncestorWidgetOfExactType<Hero>();
    final heroTag = ancestorHero?.tag ?? utxoSummaryHeroTag;
    return GestureDetector(
      key: const Key('hodl-insights-utxo-card'),
      behavior: HitTestBehavior.opaque,
      onTap: () => UtxoSummaryScreen.open(context, viewModel, heroTag: heroTag),
      child:
          ancestorHero != null
              ? card
              : Hero(
                transitionOnUserGestures: true,
                tag: utxoSummaryHeroTag,
                flightShuttleBuilder: walletBalanceHistoryFlight,
                child: card,
              ),
    );
  }
}

class _ActivityCard extends StatefulWidget {
  final HodlInsightsViewModel viewModel;
  final Set<String> filledProgress;

  const _ActivityCard({required this.viewModel, required this.filledProgress});

  @override
  State<_ActivityCard> createState() => _ActivityCardState();
}

class _ActivityCardState extends State<_ActivityCard> {
  double _periodSwipeDistance = 0;
  HodlInsightsViewModel get viewModel => widget.viewModel;

  void _endPeriodSwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final movement = _periodSwipeDistance.abs() >= 24 ? _periodSwipeDistance : (velocity.abs() >= 300 ? velocity : 0.0);
    _periodSwipeDistance = 0;
    if (movement == 0) return;
    final direction = Directionality.of(context) == TextDirection.rtl ? 1 : -1;
    final index = (viewModel.activityPeriod.index + movement.sign.toInt() * direction).clamp(
      0,
      HomeWidgetPeriod.values.length - 1,
    );
    viewModel.selectActivityPeriod(HomeWidgetPeriod.values[index]);
  }

  @override
  Widget build(BuildContext context) {
    final bars = viewModel.activityBars;
    final totals = viewModel.activityTotals;
    // 홈 위젯에서 열었으면 이미 그 카드의 Hero 안에 있다. 그 태그로 상세 화면에 이어진다.
    final ancestorHero = context.findAncestorWidgetOfExactType<Hero>();
    final heroTag = ancestorHero?.tag ?? transactionActivityHeroTag;
    final card = GestureDetector(
      key: const Key('hodl-insights-activity'),
      behavior: HitTestBehavior.opaque,
      onTap: () => TransactionActivityScreen.open(context, viewModel, heroTag: heroTag),
      onHorizontalDragStart: (_) => _periodSwipeDistance = 0,
      onHorizontalDragUpdate: (details) => _periodSwipeDistance += details.primaryDelta ?? 0,
      onHorizontalDragEnd: _endPeriodSwipe,
      onHorizontalDragCancel: () => _periodSwipeDistance = 0,
      child: _OpenProgress(
        progress: 1,
        filled: widget.filledProgress,
        filledId: 'activity',
        builder:
            (context, shown) => TransactionActivityView(
              detailed: true,
              animateChanges: true,
              reveal: shown,
              days: bars.bars,
              rangeEnd: viewModel.data.now,
              monthly: bars.monthly,
              amountTexts: [
                totals.receivedSats == 0 ? '-' : '+ ${_btcNumber(viewModel, (totals.receivedSats * shown).round())}',
                totals.sentSats == 0 ? '-' : '- ${_btcNumber(viewModel, (totals.sentSats * shown).round())}',
                totals.organizedFeeSats == 0
                    ? '-'
                    : '${t.hodl_insights.fee} ${_btcNumber(viewModel, (totals.organizedFeeSats * shown).round())}',
              ],
            ),
      ),
    );
    return ancestorHero != null
        ? card
        : Hero(
          transitionOnUserGestures: true,
          tag: transactionActivityHeroTag,
          flightShuttleBuilder: walletBalanceHistoryFlight,
          child: card,
        );
  }
}
