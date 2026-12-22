import 'package:coconut_wallet/screens/payjoin/payjoin_receive_sign_flow.dart';
import 'package:coconut_wallet/widgets/features/payjoin/payjoin_status_mark.dart';
import 'package:coconut_wallet/widgets/features/payjoin/payjoin_receive_status.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_original_broadcaster.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/payjoin_wallet_status_view_model.dart';
import 'package:coconut_wallet/widgets/features/wallet/card/wallet_security_banner.dart';
import 'dart:math' as math;

import 'package:coconut_design_system/coconut_design_system.dart'
    hide CoconutAppBar, CoconutToast, CoconutToastLevel, CoconutPopup;
import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/analytics/analytics_parameter_values.dart';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/analytics/backup_analytics.dart';
import 'package:coconut_wallet/analytics/wallet_detail_analytics.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/feature_entry_routes.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/model/wallet/wallet_background.dart';
import 'package:coconut_wallet/constants/wallet_skins.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/wallet_card_detail_view_model.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/wallet_detail_view_model.dart';
import 'package:coconut_wallet/providers/wallet_appearance_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/settings/app_settings/app_settings_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/card_detail/wallet_detail_card_carousel.dart';
import 'package:coconut_wallet/screens/wallet_detail/move_to_vault_bottom_sheets.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_detail_faucet_request_bottom_sheet.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/common/buttons/coconut_icon_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/activity_widget_views.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/utxo_summary_view.dart';
import 'package:coconut_wallet/widgets/features/wallet/card/wallet_card.dart';
import 'package:coconut_wallet/widgets/features/wallet/card/wallet_card_background.dart';
import 'package:coconut_wallet/widgets/features/wallet/icon/wallet_refresh_icon.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/widgets/common/amount/animated_balance.dart';
import 'package:coconut_wallet/widgets/common/amount/bitcoin_amount_unit.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_price.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/model/wallet/wallet_balance_history_point.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/screens/home/wallet_balance_history_screen.dart';
import 'package:coconut_wallet/services/home/home_widget_math.dart';
import 'package:coconut_wallet/widgets/wallet_balance_history_chart.dart';
import 'package:flutter/cupertino.dart';
import 'package:coconut_wallet/screens/send/select_wallet_bottom_sheet.dart';
import 'package:coconut_wallet/widgets/common/text/section_header.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';

/// 지갑 상세 화면. 위쪽 카드 휠로 지갑을 넘기고, 가운데 카드의 배경이 화면 전체에 펼쳐진다.
class WalletCardDetailScreen extends StatefulWidget {
  final int id;
  final bool focusRecentTransactions;
  final String? focusedTransactionHash;

  /// 카드 휠에 놓을 지갑과 순서(예: 핫월렛 휠에서 들어온 경우). 없으면 전체 지갑.
  final List<int>? walletIds;

  /// 가운데 카드가 바뀔 때 알린다(돌아갈 화면이 같은 카드를 보여 주도록).
  final void Function(int walletId)? onFocusChanged;

  /// 지갑 목록 휠 ↔ 지갑 상세 전환 시간.
  static const Duration transitionDuration = Duration(milliseconds: 480);

  const WalletCardDetailScreen({
    super.key,
    required this.id,
    this.walletIds,
    this.onFocusChanged,
    this.focusRecentTransactions = false,
    this.focusedTransactionHash,
  });

  @override
  State<WalletCardDetailScreen> createState() => _WalletCardDetailScreenState();
}

class _WalletCardDetailScreenState extends State<WalletCardDetailScreen> with SingleTickerProviderStateMixin {
  static const _horizontalPadding = 16.0;

  late final WalletCardDetailViewModel _viewModel;
  late final AnalyticsService _analyticsService;
  late final PayjoinWalletStatusViewModel _payjoinStatus;
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _recentTransactionsKey = GlobalKey();
  late final AnimationController _recentHighlightController;
  Animation<double>? _arrivalAnimation;
  bool _recentFocusStarted = false;
  final ValueNotifier<double> _collapseProgress = ValueNotifier(0);
  final ValueNotifier<bool> _carouselMoving = ValueNotifier(false);
  final ValueNotifier<double> _pagePosition = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    _recentHighlightController = AnimationController(vsync: this, duration: const Duration(milliseconds: 280));
    _analyticsService = context.read<AnalyticsService>();
    _viewModel = WalletCardDetailViewModel(
      initialWalletId: widget.id,
      walletIds: widget.walletIds,
      walletProvider: context.read<WalletProvider>(),
      transactionProvider: context.read<TransactionProvider>(),
      nodeProvider: context.read<NodeProvider>(),
      preferenceProvider: context.read<PreferenceProvider>(),
      priceProvider: context.read<PriceProvider>(),
      appearanceProvider: context.readWalletAppearance(),
    );
    _payjoinStatus = PayjoinWalletStatusViewModel(
      walletId: _viewModel.focusedWallet.id,
      sessions: context.read<PayjoinSessionManager>(),
      wallets: context.read<WalletProvider>(),
      walletUpdates: Listenable.merge([
        context.read<NodeProvider>(),
        context.read<NodeProvider>().currentBlockNotifier,
      ]),
      originalBroadcaster: _originalBroadcaster(),
    );
    _pagePosition.value = _viewModel.focusedIndex.toDouble();
    _scrollController.addListener(_updateCollapseProgress);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.focusRecentTransactions || _recentFocusStarted) return;
    final animation = ModalRoute.of(context)?.animation;
    if (!identical(animation, _arrivalAnimation)) {
      _arrivalAnimation?.removeStatusListener(_onArrivalStatus);
      _arrivalAnimation = animation;
      animation?.addStatusListener(_onArrivalStatus);
    }
    if (animation == null || animation.status == AnimationStatus.completed) _startRecentFocus();
  }

  void _onArrivalStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _startRecentFocus();
  }

  void _startRecentFocus() {
    if (_recentFocusStarted) return;
    _recentFocusStarted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusRecentTransactions());
  }

  Future<void> _focusRecentTransactions() async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!mounted || !_scrollController.hasClients) return;
    final target = _recentTransactionsKey.currentContext;
    if (target == null || !target.mounted) return;
    await Scrollable.ensureVisible(
      target,
      alignment: 0.5,
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutCubic,
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    final hash = _focusedTransactionHash;
    final matched = hash != null && _viewModel.recentTransactions.any((tx) => tx.txHash == hash);
    final reduceMotion = MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context);
    if (!matched) return;
    if (reduceMotion) {
      // 모션 제한 환경에서도 선택된 거래를 아무 피드백 없이 넘기지 않는다.
      _recentHighlightController.value = 1;
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      if (mounted) _recentHighlightController.value = 0;
      return;
    }
    await _recentHighlightController.forward(from: 0);
    await Future<void>.delayed(const Duration(milliseconds: 160));
    if (!mounted) return;
    await _recentHighlightController.reverse();
  }

  /// 카드의 잔액이 앱바 아래로 사라지는 구간에서 앱바에 잔액이 나타난다.
  void _updateCollapseProgress() {
    final cardHeight = WalletDetailCardCarousel.heightFor(context);
    final start = cardHeight * 0.3;
    final end = cardHeight * 0.55;
    final progress = ((_scrollController.offset - start) / (end - start)).clamp(0.0, 1.0);
    _collapseProgress.value = Curves.easeInOutCubic.transform(progress);
  }

  @override
  void dispose() {
    _arrivalAnimation?.removeStatusListener(_onArrivalStatus);
    _recentHighlightController.dispose();
    _scrollController.dispose();
    _collapseProgress.dispose();
    _pagePosition.dispose();
    _carouselMoving.dispose();
    _viewModel.dispose();
    _payjoinStatus.dispose();
    super.dispose();
  }

  WalletDetailViewModel get _detail => _viewModel.detail;
  int get _walletId => _viewModel.focusedWallet.id;

  String? get _focusedTransactionHash {
    final args = ModalRoute.of(context)?.settings.arguments;
    return widget.focusedTransactionHash ?? (args is WalletDetailRouteArgs ? args.focusedTransactionHash : null);
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<WalletCardDetailViewModel>.value(
      value: _viewModel,
      child: Consumer<WalletCardDetailViewModel>(
        builder: (context, viewModel, _) {
          return Stack(
            children: [
              Positioned.fill(
                child: ValueListenableBuilder<double>(
                  valueListenable: _pagePosition,
                  builder: (context, position, _) => _buildBlendedBackground(viewModel.wallets, position),
                ),
              ),
              Scaffold(
                backgroundColor: Colors.transparent,
                extendBodyBehindAppBar: true,
                appBar: PreferredSize(
                  preferredSize: const Size.fromHeight(kToolbarHeight),
                  child: _onBackground(Builder(builder: (context) => _buildAppBar(context, viewModel))),
                ),
                body: _buildBody(context, viewModel),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 카드를 넘기는 만큼 지금 카드와 다음 카드의 배경을 겹쳐 섞는다.
  Widget _buildBlendedBackground(List<WalletItemBase> wallets, double position) {
    if (wallets.isEmpty) return const SizedBox.shrink();
    final clamped = position.clamp(0.0, wallets.length - 1.0);
    final lower = clamped.floor();
    final upper = math.min(lower + 1, wallets.length - 1);
    final blend = clamped - lower;
    return Stack(
      fit: StackFit.expand,
      children: [
        KeyedSubtree(
          key: ValueKey(('wallet-detail-background', wallets[lower].id)),
          child: _ScreenBackground(wallet: wallets[lower]),
        ),
        if (upper != lower && blend > 0)
          Opacity(
            key: ValueKey(('wallet-detail-background', wallets[upper].id)),
            opacity: blend,
            child: _ScreenBackground(wallet: wallets[upper]),
          ),
      ],
    );
  }

  PreferredSizeWidget _buildAppBar(BuildContext context, WalletCardDetailViewModel viewModel) {
    return CoconutAppBar.build(
      context: context,
      backgroundColor: Colors.transparent,
      customTitle: ValueListenableBuilder<double>(
        valueListenable: _collapseProgress,
        builder:
            (context, progress, child) =>
                progress == 0
                    ? const SizedBox.shrink()
                    : Opacity(
                      opacity: progress,
                      child: Transform.translate(offset: Offset(0, 8 * (1 - progress)), child: child),
                    ),
        child: KeyedSubtree(
          key: ValueKey(viewModel.focusedWallet.id),
          child: _CollapsedBalance(
            key: const Key('wallet-detail-appbar-balance'),
            balance: viewModel.balanceOf(viewModel.focusedWallet),
            unit: viewModel.unit,
            onTap: viewModel.toggleUnit,
          ),
        ),
      ),
      actionButtonList: [
        WalletRefreshIndicator(isRefreshing: viewModel.detail.isRefreshing || viewModel.detail.isWalletSyncing),
        if (NetworkType.currentNetworkType.isTestnet)
          CoconutAppBarActionButton(
            key: const Key('wallet-detail-faucet'),
            width: CoconutAppBarActionButton.actionWidth,
            onPressed: _openFaucetRequest,
            icon: SvgPicture.asset(
              FeatureUtxoIconPath.faucet,
              width: 22,
              height: 22,
              colorFilter: ColorFilter.mode(context.coconutColors.iconPrimary, BlendMode.srcIn),
            ),
          ),
        CoconutAppBarActionButton(
          key: const Key('wallet-detail-action-details'),
          width: CoconutAppBarActionButton.actionWidth,
          onPressed: _openWalletInfo,
          icon: WalletSettingsBackupBadge(
            visible: viewModel.detail.shouldShowBackupBadge,
            child: SvgPicture.asset(
              FeatureSettingsIconPath.settings,
              width: 24,
              height: 24,
              semanticsLabel: t.wallet_card_detail_screen.details,
              colorFilter: ColorFilter.mode(context.coconutColors.iconPrimary, BlendMode.srcIn),
            ),
          ),
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  Widget _buildBody(BuildContext context, WalletCardDetailViewModel viewModel) {
    final topInset = MediaQuery.paddingOf(context).top + kToolbarHeight;
    final wallets = viewModel.wallets;
    return Stack(
      children: [
        Padding(
          padding: EdgeInsets.only(top: topInset),
          child: CustomScrollView(
            controller: _scrollController,
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            slivers: [
              if (!viewModel.detail.isWalletSyncing)
                CupertinoSliverRefreshControl(
                  onRefresh: viewModel.refresh,
                  builder: (_, _, _, _, _) => const SizedBox.shrink(),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
              SliverToBoxAdapter(
                child: WalletDetailCardCarousel(
                  wallets: wallets,
                  footerBuilder:
                      (context, wallet, onHeightChanged) =>
                          _buildSecurityWarning(viewModel.detail, onHeightChanged: onHeightChanged),
                  initialIndex: viewModel.focusedIndex,
                  onFocusChanged: (wallet) {
                    vibrateExtraLight();
                    viewModel.focusWallet(wallet.id);
                    _payjoinStatus.focus(wallet.id);
                    widget.onFocusChanged?.call(wallet.id);
                  },
                  onScrollActivityChanged: (moving) => _carouselMoving.value = moving,
                  onPageScrolled: (page) => _pagePosition.value = page,
                  cardBuilder:
                      (context, wallet, isFocused, surfaceBuilder) =>
                          _buildCard(viewModel, wallet, isFocused, surfaceBuilder),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: _horizontalPadding),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AnimatedSize(
                        clipBehavior: Clip.none,
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeInOutCubic,
                        alignment: Alignment.topCenter,
                        child: IgnorePointer(
                          ignoring:
                              !viewModel.focusedWallet.hasLocalKey || viewModel.balanceOf(viewModel.focusedWallet) <= 0,
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 250),
                            switchInCurve: Curves.easeInOut,
                            switchOutCurve: Curves.easeInOut,
                            layoutBuilder:
                                (current, previous) => Stack(
                                  alignment: Alignment.center,
                                  clipBehavior: Clip.none,
                                  children: [...previous, if (current != null) current],
                                ),
                            transitionBuilder:
                                (child, animation) => FadeTransition(
                                  opacity: animation,
                                  child: ScaleTransition(scale: animation, child: child),
                                ),
                            child:
                                viewModel.focusedWallet.hasLocalKey && viewModel.balanceOf(viewModel.focusedWallet) > 0
                                    ? KeyedSubtree(
                                      key: const Key('wallet-detail-vault-visible'),
                                      child: _buildMoveToVault(context),
                                    )
                                    : const SizedBox.shrink(key: Key('wallet-detail-vault-hidden')),
                          ),
                        ),
                      ),
                      AnimatedSize(
                        clipBehavior: Clip.none,
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeInOutCubic,
                        alignment: Alignment.topCenter,
                        child: ListenableBuilder(
                          listenable: _payjoinStatus,
                          builder: (context, _) => _buildPayjoinStatus(),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Column(
                        key: _recentTransactionsKey,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _sectionHeader(
                            context,
                            key: const Key('wallet-detail-transactions-header'),
                            title: t.wallet_detail_screen.recent_transactions,
                            onMore: _openTransactionList,
                            moreEnabled: viewModel.recentTransactions.isNotEmpty,
                          ),
                          SizedBox(
                            height: 216,
                            child: _lifted(
                              RecentTransactionsView(
                                transactions: viewModel.recentTransactions,
                                amountText: viewModel.amountText,
                                now: DateTime.now(),
                                showWalletName: false,
                                onTransactionSelected: _openTransaction,
                                highlightedTxHash: _focusedTransactionHash,
                                highlightAnimation: _recentHighlightController,
                              ),
                              radius: 20,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      _sectionHeader(
                        context,
                        key: const Key('wallet-detail-utxo-header'),
                        title: 'UTXO • ${viewModel.utxoCount}',
                        onMore: _openUtxoOverview,
                        moreEnabled: viewModel.utxoCount > 0,
                      ),
                      _lifted(
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: context.coconutColors.homeSurface,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: UtxoSummaryView(
                              keyPrefix: 'wallet-detail',
                              buckets: viewModel.utxoBuckets,
                              bucketColors: viewModel.widgets.utxoBucketColors,
                              amountText: viewModel.amountText,
                            ),
                          ),
                        ),
                        radius: 20,
                      ),
                      SizedBox(height: MediaQuery.paddingOf(context).bottom + 40),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: topInset,
          child: IgnorePointer(
            child: ValueListenableBuilder<double>(
              valueListenable: _collapseProgress,
              builder:
                  (context, progress, child) =>
                      progress == 0 ? const SizedBox.shrink() : Opacity(opacity: progress, child: child),
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  maxHeight: MediaQuery.sizeOf(context).height,
                  child: _ScreenBackground(wallet: viewModel.focusedWallet),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openBalanceHistory(WalletCardDetailViewModel viewModel) async {
    final insights = HodlInsightsViewModel(
      viewModel.widgets.withoutFakeBalance(),
      walletIds: [viewModel.focusedWallet.id],
      balancePeriod: HomeWidgetPeriod.week,
    );
    try {
      await WalletBalanceHistoryScreen.open(context, insights);
    } finally {
      insights.dispose();
    }
  }

  Widget _buildBalanceHistory(WalletCardDetailViewModel viewModel, WalletItemBase wallet, VoidCallback onBack) {
    final colors = context.coconutColors;
    final dates = HomeWidgetMath.lastDays(viewModel.widgets.now, HomeWidgetPeriod.week.days);
    final balances = viewModel.widgets.dailyBalances(
      walletIds: [wallet.id],
      days: dates.length,
      asOf: viewModel.widgets.now,
    );
    final target = viewModel.widgets.savingsGoal(walletIds: [wallet.id])?.target;
    final hasTarget = target != null && target > 0;
    final balance = viewModel.balanceOf(wallet);
    final progress = hasTarget ? balance / target * 100 : 0.0;
    return Material(
      key: const Key('wallet-detail-chart-card'),
      color: colors.homeSurface,
      borderRadius: BorderRadius.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 16, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 16),
                child: WalletBalanceHistoryChart(
                  key: ValueKey(wallet.id),
                  points: [
                    for (var i = 0; i < dates.length; i++)
                      WalletBalanceHistoryPoint(timestamp: dates[i], balance: balances[i]),
                  ],
                  revision: Object.hashAll(balances),
                  targetSats: target,
                  axisUnit: viewModel.unit,
                  cardPresentation: true,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (hasTarget)
                        Padding(
                          padding: const EdgeInsets.only(left: 16),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '${t.hodl_insights.goal}: ${viewModel.amountText(target)} / ${progress.toStringAsFixed(0)}%',
                              key: const Key('wallet-detail-balance-goal'),
                              style: CoconutTypography.body3_12.copyWith(color: colors.homeChartLine),
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: InkWell(
                          key: const Key('wallet-detail-balance-history'),
                          onTap: () => _openBalanceHistory(viewModel),
                          borderRadius: BorderRadius.circular(12),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    t.wallet_card_detail_screen.show_balance_trend,
                                    style: CoconutTypography.body3_12.copyWith(color: colors.primaryText),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                SvgPicture.asset(
                                  CommonNavigationIconPath.arrowRight,
                                  height: 10,
                                  colorFilter: ColorFilter.mode(colors.primaryText, BlendMode.srcIn),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Semantics(
                  label: t.wallet_card_detail_screen.wallet_card,
                  button: true,
                  child: ShrinkAnimationButton(
                    key: const Key('wallet-detail-chart-back'),
                    onPressed: onBack,
                    defaultColor: colors.homeSurfaceButton,
                    pressedOverlayColor: colors.surfacePressOverlay,
                    pressedOverlayOpacity: colors.surfacePressOverlayOpacity,
                    borderRadius: 22,
                    child: SizedBox.square(
                      dimension: 44,
                      child: Center(
                        child: SvgPicture.asset(
                          FeatureShortcutIconPath.myWallets,
                          width: 20,
                          height: 20,
                          colorFilter: ColorFilter.mode(colors.surfaceButtonText, BlendMode.srcIn),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(
    WalletCardDetailViewModel viewModel,
    WalletItemBase wallet,
    bool isFocused,
    Widget Function(Widget) surfaceBuilder,
  ) => WalletDetailFlipCard(
    key: ValueKey('wallet-detail-flip-${wallet.id}'),
    isFocused: isFocused,
    surfaceBuilder: surfaceBuilder,
    frontBuilder: (flip) => _buildDetailCard(viewModel, wallet, flip),
    backBuilder: (flip) => _buildBalanceHistory(viewModel, wallet, flip),
  );

  Widget _buildDetailCard(WalletCardDetailViewModel viewModel, WalletItemBase wallet, VoidCallback onChart) {
    return WalletDetailCard(
      key: ValueKey('wallet-detail-card-${wallet.id}'),
      wallet: wallet,
      borderRadius: BorderRadius.zero,
      appearance: viewModel.appearanceOf(wallet),
      balance: viewModel.balanceOf(wallet),
      unit: viewModel.unit,
      onBalanceTap: viewModel.toggleUnit,
      actions: WalletDetailCardAction.standard(
        onReceive: _openReceive,
        onSend: _openSend,
        onOrganize: _openOrganizer,
        onChart: onChart,
        hasBalance: viewModel.balanceOf(wallet) > 0,
      ),
    );
  }

  WalletBackground? get _focusedBackground => _viewModel.appearanceOf(_viewModel.focusedWallet).background;

  /// 배경을 대표하는 색. 사진은 테마 색 막을 덮어 그리므로 따로 맞추지 않는다.
  static Color? _backdropColorOf(WalletBackground? background) => switch (background) {
    WalletSkinBackground(:final skinId) => WalletSkin.byId(skinId)?.base,
    WalletColorBackground(:final color) => color,
    _ => null,
  };

  static double _contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  /// 배경 위에 바로 놓이는 글자·아이콘. 테마 색이 배경에 묻힐 때만 배경 밝기에 맞춘 색으로 바꾼다.
  Widget _onBackground(Widget child) => Builder(
    builder: (context) {
      final backdrop = _backdropColorOf(_focusedBackground);
      if (backdrop == null || _contrast(context.coconutColors.primaryText, backdrop) >= 3) return child;
      return WalletContentTheme(background: _focusedBackground, child: child);
    },
  );

  /// 카드. 테마 색이 배경과 거의 같아 경계가 사라질 때만 그림자로 띄운다.
  Widget _lifted(Widget child, {required double radius}) => Builder(
    builder: (context) {
      final colors = context.coconutColors;
      final backdrop = _backdropColorOf(_focusedBackground);
      if (backdrop == null || _contrast(colors.homeSurface, backdrop) >= 1.15) return child;
      return DecoratedBox(
        key: const Key('wallet-detail-lifted-surface'),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [BoxShadow(color: colors.shadowSubtle, blurRadius: 10, offset: const Offset(0, 2))],
        ),
        child: child,
      );
    },
  );

  /// 구역 제목. [onMore]가 있으면 오른쪽에 "더보기"를 두고, [moreEnabled]가 false면 흐리게 두고 누를 수 없게 한다.

  Widget _sectionHeader(
    BuildContext context, {
    Key? key,
    required String title,
    VoidCallback? onMore,
    bool moreEnabled = true,
  }) => _onBackground(
    Builder(builder: (context) => SectionHeader(key: key, title: title, onMore: onMore, moreEnabled: moreEnabled)),
  );

  Widget _buildMoveToVault(BuildContext context) {
    final colors = context.coconutColors;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      child: Center(
        child: _lifted(
          radius: 100,
          ShrinkAnimationButton(
            key: const Key('wallet-detail-move-to-vault'),
            onPressed: _onMoveToVaultPressed,
            defaultColor: colors.homeSurface,
            pressedOverlayColor: colors.homeSurfacePressOverlay,
            pressedOverlayOpacity: colors.homeSurfacePressOverlayOpacity,
            borderRadius: 100,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SvgPicture.asset(
                    FeatureWalletIconPath.vault,
                    width: 18,
                    height: 18,
                    colorFilter: ColorFilter.mode(colors.iconPrimary, BlendMode.srcIn),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    t.wallet_detail_screen.move_to_vault,
                    style: CoconutTypography.body2_14_Bold.setColor(colors.primaryText),
                  ),
                  const SizedBox(width: 8),
                  SvgPicture.asset(
                    CommonNavigationIconPath.arrowRight,
                    width: 6,
                    height: 10,
                    colorFilter: ColorFilter.mode(colors.secondaryText, BlendMode.srcIn),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 최근 거래 아이콘 폭과 같게
  static const double _payjoinLeadingWidth = 30;

  Widget _buildPayjoinStatus() {
    final status = _payjoinStatus;
    final colors = context.coconutColors;
    final panels = <Widget>[
      for (final receive in status.receives)
        if (receive.phase case final phase?)
          KeyedSubtree(
            key: ValueKey(('payjoin-receive', receive.sessionId)),
            child: PayjoinReceiveStatusPanel(
              phase: phase,
              signRemaining: receive.signRemaining,
              signing: receive.isSigning,
              onSign: () => signPayjoinReceive(context, receive),
              onRetry: _openReceive,
              onStop: receive.stop,
              framed: false,
              leadingWidth: _payjoinLeadingWidth,
            ),
          ),
      for (final send in status.sends)
        KeyedSubtree(
          key: ValueKey(('payjoin-send-pending', send.sessionId)),
          child: PayjoinStatusPanel(
            key: ValueKey(send.needsSignature ? 'payjoin-send-needs-signature' : 'payjoin-send-waiting'),
            leading: PayjoinStatusMark.live(color: send.needsSignature ? colors.warning : colors.receivingColor),
            title: send.needsSignature ? t.payjoin.send.needs_signature : t.payjoin.send.waiting,
            hint:
                !send.needsSignature
                    ? t.payjoin.send.waiting_hint
                    : send.canSign
                    ? t.payjoin.send.needs_signature_hint(time: payjoinTimeSlot)
                    : t.payjoin.send.signature_expired,
            hintTime: send.canSign ? formatPayjoinWait(send.signRemaining) : null,
            action:
                !send.needsSignature
                    ? PayjoinStatusPanelAction(
                      key: const ValueKey('payjoin-send-stop'),
                      text: t.payjoin.receive.stop,
                      onPressed: send.stop,
                    )
                    : send.canSign
                    ? PayjoinStatusPanelAction(
                      key: const ValueKey('payjoin-send-sign'),
                      text: send.sendsWithoutAsking ? t.send : t.payjoin.receive.sign,
                      onPressed: () => _resumePayjoinSend(send.sessionId),
                      primary: true,
                    )
                    : null,
            framed: false,
            leadingWidth: _payjoinLeadingWidth,
          ),
        ),
      for (final sendId in status.interruptedSends)
        KeyedSubtree(
          key: ValueKey(('payjoin-send', sendId)),
          child: PayjoinStatusPanel(
            key: const ValueKey('payjoin-send-interrupted'),
            leading:
                status.isSendingOriginal(sendId)
                    ? PayjoinStatusMark.loading(color: colors.warning)
                    : PayjoinStatusMark.icon(Icons.info_outline_rounded, color: colors.warning),
            title: t.payjoin.send.interrupted,
            hint: t.payjoin.send.interrupted_hint,
            action:
                status.isSendingOriginal(sendId)
                    ? null
                    : PayjoinStatusPanelAction(
                      key: const ValueKey('payjoin-send-now'),
                      text: t.payjoin.send.send_now,
                      onPressed: () => _confirmSendInterruptedOriginal(sendId),
                    ),
            framed: false,
            leadingWidth: _payjoinLeadingWidth,
          ),
        ),
    ];
    return _fadePayjoinPanel(
      panels.isEmpty
          ? null
          : Column(
            key: const Key('wallet-detail-payjoin-section'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sectionHeader(
                context,
                key: const Key('wallet-detail-payjoin-header'),
                title: t.wallet_detail_screen.payjoin_in_progress,
              ),
              _lifted(
                DecoratedBox(
                  key: const Key('wallet-detail-payjoin-card'),
                  decoration: BoxDecoration(
                    color: HomeCardSurface.of(context),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      children: [
                        for (final (index, panel) in panels.indexed) ...[
                          if (index > 0)
                            Container(
                              margin: const EdgeInsets.symmetric(horizontal: 16),
                              height: 1,
                              color: colors.divider,
                            ),
                          panel,
                        ],
                      ],
                    ),
                  ),
                ),
                radius: 20,
              ),
              const SizedBox(height: 4),
            ],
          ),
    );
  }

  PayjoinOriginalBroadcaster _originalBroadcaster() {
    final node = context.read<NodeProvider>();
    final utxos = context.read<UtxoRepository>();
    return PayjoinOriginalBroadcaster(
      broadcast: (tx, walletId) => node.broadcast(tx, walletId: walletId),
      isOnNode: (txHash) async => (await node.getTransaction(txHash)).isSuccess,
      markInputsOutgoing: utxos.markUnspentInputsAsOutgoing,
    );
  }

  void _resumePayjoinSend(String sessionId) {
    Navigator.pushNamed(
      context,
      AppRouteNames.broadcasting,
      arguments: BroadcastingRouteArgs(payjoinSendSessionId: sessionId),
    );
  }

  Future<void> _confirmSendInterruptedOriginal(String sessionId) async {
    final send = await showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => CoconutPopup(
            languageCode: dialogContext.read<PreferenceProvider>().language,
            title: t.payjoin.send.send_now_title,
            description: t.payjoin.send.send_now_description,
            leftButtonText: t.cancel,
            onTapLeft: () => Navigator.pop(dialogContext, false),
            rightButtonText: t.send,
            onTapRight: () => Navigator.pop(dialogContext, true),
          ),
    );
    if (send != true || !mounted) return;
    final sent = await _payjoinStatus.sendInterruptedOriginal(sessionId);
    if (!sent && mounted) {
      CoconutToast.showToast(
        context: context,
        text: t.payjoin.send.send_now_failed,
        isVisibleIcon: true,
        level: CoconutToastLevel.warning,
      );
    }
  }

  /// 나타날 때는 자리를 편 뒤 보이고, 사라질 때는 흐려진 뒤 자리를 접는다
  Widget _fadePayjoinPanel(Widget? panel) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 500),
    reverseDuration: const Duration(milliseconds: 250),
    switchInCurve: const Interval(0.5, 1, curve: Curves.easeOut),
    switchOutCurve: Curves.easeInOut,
    layoutBuilder:
        (current, previous) => Stack(
          alignment: Alignment.topCenter,
          clipBehavior: Clip.none,
          children: [...previous, if (current != null) current],
        ),
    child:
        panel == null
            ? const SizedBox.shrink(key: ValueKey('payjoin-panel-hidden'))
            : Padding(
              key: const ValueKey('payjoin-panel-shown'),
              padding: const EdgeInsets.only(top: 20),
              child: panel,
            ),
  );

  Widget _buildSecurityWarning(WalletDetailViewModel detail, {ValueChanged<double>? onHeightChanged}) {
    final isAppLockEnabled = context.watch<AuthProvider>().isAuthEnabled;
    final warning = detail.getSecurityWarningType(isAppLockEnabled: isAppLockEnabled);
    return ValueListenableBuilder<bool>(
      valueListenable: _carouselMoving,
      builder:
          (context, moving, _) => WalletSecurityBanner(
            warning: warning,
            walletId: detail.walletId,
            moving: moving,
            onHeightChanged: onHeightChanged,
            onTap:
                warning == WalletDetailSecurityWarningType.unbackedHotWallet
                    ? _onBackupBannerTapped
                    : _openAppLockSettings,
            onClosed: () {
              if (warning == null) return;
              detail.dismissSecurityWarning(warning);
            },
          ),
    );
  }

  void _logAction(WalletDetailAction action) => _analyticsService.logWalletDetailAction(action);

  void _openReceive() {
    _logAction(WalletDetailAction.receive);
    Navigator.pushNamed(context, AppRouteNames.receiveAddress, arguments: ReceiveAddressRouteArgs(id: _walletId));
  }

  void _openSend() {
    _logAction(WalletDetailAction.send);
    Navigator.pushNamed(
      context,
      AppRouteNames.send,
      arguments: SendRouteArgs(id: _walletId, sendEntryPoint: SendEntryPoint.walletDetail),
    );
  }

  void _openOrganizer() {
    _logAction(WalletDetailAction.utxoOrganize);
    _pushAsFeatureEntry(AppRouteNames.utxoOrganizer, UtxoOrganizerRouteArgs(id: _walletId));
  }

  void _openUtxoOverview() {
    _logAction(WalletDetailAction.utxoOverview);
    Navigator.pushNamed(context, AppRouteNames.utxoOverview, arguments: UtxoOverviewRouteArgs(id: _walletId));
  }

  void _openTransaction(HomeRecentTransaction tx) {
    final txHash = tx.txHash;
    if (txHash == null) return;
    _logAction(WalletDetailAction.txDetail);
    Navigator.pushNamed(
      context,
      AppRouteNames.transactionDetail,
      arguments: TransactionDetailRouteArgs(id: _walletId, txHash: txHash),
    );
  }

  void _openTransactionList() {
    _logAction(WalletDetailAction.txMore);
    Navigator.pushNamed(context, AppRouteNames.transactionList, arguments: WalletDetailRouteArgs(id: _walletId));
  }

  Future<void> _openWalletInfo({bool showTargetSetting = false, bool highlightMnemonicBackup = false}) async {
    _logAction(WalletDetailAction.walletInfo);
    await _pushAsFeatureEntry(
      AppRouteNames.walletInfo,
      WalletInfoRouteArgs(
        id: _walletId,
        walletType: _viewModel.focusedWallet.walletType,
        showTargetSetting: showTargetSetting,
        highlightMnemonicBackup: highlightMnemonicBackup,
      ),
    );
    if (mounted) _viewModel.reloadWalletMetadata();
  }

  /// 카드 버튼으로 여는 화면은 기능 진입 화면처럼 왼쪽 위에 닫기(X)를 보인다.
  Future<void> _pushAsFeatureEntry(String routeName, Object arguments) async {
    Future<Object?>? closed;
    await FeatureEntryRoutes.instance.launching(() async {
      closed = Navigator.pushNamed(context, routeName, arguments: arguments);
    });
    await closed;
  }

  void _onBackupBannerTapped() {
    _analyticsService.logBackupPromptTapped(BackupPromptLocation.detailBanner);
    _logAction(WalletDetailAction.backupBanner);
    _openWalletInfo(highlightMnemonicBackup: true);
  }

  void _openAppLockSettings() {
    CommonBottomSheets.showCustomHeightBottomSheet(
      context: context,
      screenName: AnalyticsScreenNames.walletDetailAppSettingsSheet,
      child: const AppSettingsScreen(),
      heightRatio: 0.9,
    );
  }

  Future<void> _onMoveToVaultPressed() async {
    final walletId = _walletId;
    final watchOnlyWallets =
        context.read<WalletProvider>().walletItemList.where((wallet) => !wallet.hasLocalKey).toList();
    final destination = resolveMoveToVaultDestination(_detail.balance, watchOnlyWallets.length);
    if (destination == MoveToVaultDestination.selectWatchOnlyWallet) {
      final receivingVaultWalletId = await SelectWalletBottomSheet.show<int>(
        context: context,
        screenName: AnalyticsScreenNames.walletDetailMoveToVaultSelectWalletSheet,
        child: ShowVaultSelectWalletBottomSheet(walletId: walletId, watchOnlyWallets: watchOnlyWallets),
      );
      if (!mounted || receivingVaultWalletId == null) return;
      _logAction(WalletDetailAction.send);
      Navigator.pushNamed(
        context,
        AppRouteNames.send,
        arguments: SendRouteArgs(
          id: walletId,
          sendEntryPoint: SendEntryPoint.walletDetail,
          isMoveToVault: true,
          receivingVaultWalletId: receivingVaultWalletId,
        ),
      );
      return;
    }

    final content = switch (destination) {
      MoveToVaultDestination.noBalance => ShowVaultNoBalanceBottomSheet(walletId: walletId),
      _ => ShowVaultNoWatchOnlyWalletBottomSheet(walletId: walletId),
    };
    CommonBottomSheets.showBottomSheet<int>(
      context: context,
      title: t.wallet_detail_screen.move_to_vault,
      screenName:
          destination == MoveToVaultDestination.noBalance
              ? AnalyticsScreenNames.walletDetailMoveToVaultNoBalanceSheet
              : AnalyticsScreenNames.walletDetailMoveToVaultNoWatchOnlyWalletSheet,
      showCloseButton: true,
      showDragHandle: true,
      keyboardBottomPadding: FixedBottomButton.fixedBottomButtonDefaultBottomPadding,
      backgroundColor: context.coconutColors.surfaceBottomSheet,
      child: SafeArea(
        top: false,
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: CoconutLayout.defaultPadding), child: content),
      ),
    );
  }

  Future<void> _openFaucetRequest() async {
    final detail = _detail;
    await CommonBottomSheets.showCustomHeightBottomSheet(
      context: context,
      screenName: AnalyticsScreenNames.walletDetailFaucetSheet,
      heightRatio: 0.5,
      child: FaucetRequestBottomSheet(
        walletData: {
          'wallet_id': detail.walletId,
          'wallet_address': detail.receiveAddress,
          'wallet_name': detail.wallet.name,
          'wallet_index': detail.receiveAddressIndex,
        },
        isRequesting: detail.isRequestingFaucet,
        onRequest: (address, requestAmount) {
          if (detail.isRequestingFaucet) return;
          detail.requestTestBitcoin(address, requestAmount, (success, message) {
            if (!mounted) return;
            if (success) {
              Navigator.pop(context);
              vibrateLight();
              CoconutToast.showToast(context: context, text: message, isVisibleIcon: true);
              return;
            }
            vibrateMedium();
            CoconutToast.showToast(
              context: context,
              text: message,
              isVisibleIcon: true,
              iconPath: CommonStateIconPath.triangleWarning,
              level: CoconutToastLevel.warning,
            );
          });
        },
        walletProvider: detail.walletProvider,
        walletItem: detail.wallet,
      ),
    );
  }
}

/// 화면 전체 배경. 가운데 카드의 배경을 화면 전체에 펼친다. 기본이면 지갑 목록 휠 화면과 같은 홈 배경색.
/// 스크롤로 카드가 앱바 아래로 사라졌을 때 앱바 가운데에 보이는 잔액과 법정화폐 금액.
class _CollapsedBalance extends StatelessWidget {
  final int balance;
  final BitcoinUnit unit;
  final VoidCallback onTap;

  const _CollapsedBalance({super.key, required this.balance, required this.unit, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: BitcoinAmountUnit(
              currentUnit: unit,
              unitStyle: CoconutTypography.body2_14_NumberBold.setColor(colors.primaryText),
              child: AnimatedBalance(
                prevValue: balance,
                value: balance,
                duration: 400,
                currentUnit: unit,
                textStyle: CoconutTypography.body1_16_NumberBold
                    .merge(const TextStyle(fontSize: 18))
                    .setColor(colors.primaryText),
              ),
            ),
          ),
          Transform.translate(
            offset: const Offset(0, -2),
            child: FiatPrice(
              satoshiAmount: balance,
              textStyle: CoconutTypography.body3_12.setColor(colors.secondaryText),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScreenBackground extends StatelessWidget {
  final WalletItemBase wallet;

  const _ScreenBackground({required this.wallet});

  @override
  Widget build(BuildContext context) {
    final viewModel = context.read<WalletCardDetailViewModel>();
    final background = viewModel.appearanceOf(wallet).background;
    if (background == null) return ColoredBox(color: context.coconutColors.homeBackground);
    return WalletCardBackground(
      background: background,
      photoFile: context.watchWalletAppearance()?.photoFileFor(wallet.id),
    );
  }
}
