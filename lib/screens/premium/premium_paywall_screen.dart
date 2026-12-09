import 'dart:async';

import 'package:coconut_design_system/coconut_design_system.dart'
    hide CoconutAppBar, CoconutToast, CoconutToastLevel, CoconutUnderlinedButton;
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/analytics/analytics_screen_observer.dart';
import 'package:coconut_wallet/analytics/analytics_parameter_names.dart';
import 'package:coconut_wallet/analytics/analytics_parameter_values.dart';
import 'package:coconut_wallet/constants/external_links.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/premium/premium_intro.dart';
import 'package:coconut_wallet/screens/premium/premium_welcome.dart';
import 'package:coconut_wallet/screens/safety/help_channels_sheet.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutToast, CoconutToastLevel;
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:coconut_wallet/utils/uri_launcher.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/common/overlays/custom_loading_overlay.dart';
import 'package:coconut_wallet/widgets/features/safety/care_plus_badge.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_guide_scaffold.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';

/// 줄 사이로 갈리면 안 되는 짧은 값(플랜 줄의 "1년"·가격)
String _unbroken(String text) => TextUtils.preventLineBreakInsideWords(text).replaceAll(' ', '\u00A0');

/// 페이월을 연 곳(화면 기록 source, T5-05). 어느 안내가 구매로 이어지는지 본다
enum PaywallSource {
  /// Wallet Health의 Premium 카드
  whCard,

  /// Wallet Health 위급 화면의 Premium 카드
  whCritical,

  /// 대응 가이드 2단계의 Premium 대응
  guideStep2,

  /// Safety Assist(대응 시작·대체·새 핫월렛 자동 생성)
  assist,

  /// 비상 이동 준비(목적지 정하기)
  rescue,

  /// 설정의 구독 화면
  subscription,

  /// 거래 기록 내보내기의 PDF 리포트 미리 보기
  report,

  /// 유비키 잠금(설정 행·만료 뒤 다시 구독). 구독 화면을 거쳐 온다
  yubikey,
}

/// 들어온 경로의 기능을 소개 맨 위에 올린다(report는 PDF와 CSV를 한 장으로)
List<PremiumFeature> premiumFeaturedFor(PaywallSource source) => switch (source) {
  PaywallSource.whCard ||
  PaywallSource.whCritical ||
  PaywallSource.guideStep2 ||
  PaywallSource.assist => const [PremiumFeature.respond],
  PaywallSource.rescue => const [PremiumFeature.rescue],
  PaywallSource.report => const [PremiumFeature.pdf, PremiumFeature.csv],
  PaywallSource.yubikey => const [PremiumFeature.yubikey],
  PaywallSource.subscription => const [],
};

class _PaywallRoute extends CupertinoPageRoute<bool> {
  _PaywallRoute(PaywallSource source, {required this.fromSubscription})
    : super(
        fullscreenDialog: true,
        settings: const RouteSettings(name: AppRouteNames.premiumPaywall),
        builder:
            (_) =>
                CustomLoadingOverlay(child: PremiumPaywallScreen(source: source, fromSubscription: fromSubscription)),
      );

  final bool fromSubscription;
  static const _slideEnd = .75;
  static const iconFade = Interval(_slideEnd, 1, curve: Curves.easeInOut);
  late final _slide = animation!.drive(CurveTween(curve: const Interval(0, _slideEnd)));

  // 구독에서만 마지막 구간을 고정된 앱 바 버튼에 남긴다. 닫을 때는 버튼이 먼저 돌아온다.
  @override
  Widget buildTransitions(BuildContext context, Animation<double> primary, Animation<double> secondary, Widget child) =>
      super.buildTransitions(context, fromSubscription ? _slide : primary, secondary, child);
}

/// Coconut Premium 페이월(PA1 소개 → PA2 무료와 비교 → PA3 플랜을 한 화면에). Premium 카드·칩·설정에서만 연다
class PremiumPaywallScreen extends StatefulWidget {
  const PremiumPaywallScreen({super.key, required this.source, this.fromSubscription = false});

  final PaywallSource source;
  final bool fromSubscription;

  /// 구독(또는 복원)을 마치면 true
  static Future<bool> open(BuildContext context, {required PaywallSource source, bool fromSubscription = false}) async {
    if (context.read<EntitlementService?>()?.showsPremium != true) return false;
    final purchased = await Navigator.of(context).push(_PaywallRoute(source, fromSubscription: fromSubscription));
    return purchased ?? false;
  }

  @override
  State<PremiumPaywallScreen> createState() => _PremiumPaywallScreenState();
}

class _PremiumPaywallScreenState extends State<PremiumPaywallScreen> with SelfLoggedScreenView<PremiumPaywallScreen> {
  late final EntitlementService _premium = context.read<EntitlementService>();

  /// null = 불러오는 중
  List<PremiumProduct>? _products;

  /// 화면 기록: 연 곳(source)과 상품 상태(stage: loading·ready·unavailable). 가격·결제 정보는 보내지 않는다
  @override
  String get analyticsScreenName => AppRouteNames.premiumPaywall;

  @override
  Map<String, Object> get analyticsParameters => {
    AnalyticsParameterNames.source: widget.source.name,
    AnalyticsParameterNames.stage: _productStage,
  };

  String get _productStage {
    final products = _products;
    if (products == null) return 'loading';
    return products.isEmpty || !_premium.isAvailable ? 'unavailable' : 'ready';
  }

  String? _loggedStage;

  /// 상품 상태가 바뀌면 화면이 보일 때만 한 번 기록한다
  void _followStage() {
    final stage = _productStage;
    if (_loggedStage == stage) return;
    final first = _loggedStage == null;
    _loggedStage = stage;
    if (first) return;
    final route = ModalRoute.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !(route?.isCurrent ?? false)) return;
      logScreenViewIfChanged();
    });
  }

  PremiumProduct? _chosen;
  PremiumCheckout? get _checkout => _premium.checkout.value;
  bool get _playPending =>
      defaultTargetPlatform == TargetPlatform.android && _premium.state.value.status == PremiumStatus.pending;
  PremiumProduct? get _selected => _checkout?.product ?? (_playPending ? null : _chosen);
  bool get _canRecheckPurchase => _checkout?.canRecheck == true || _playPending;

  bool _checkingStore = false;
  bool _storeOverlayVisible = false;
  bool _pendingResult = false;
  bool _showingResult = false;
  bool? _resultToReturn;
  final _helpRouteOwner = Object();

  @override
  void initState() {
    super.initState();
    _premium.checkout.addListener(_checkoutChanged);
    _premium.state.addListener(_entitlementChanged);
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scheduleRefresh();
  }

  @override
  void dispose() {
    _premium.checkout.removeListener(_checkoutChanged);
    _premium.state.removeListener(_entitlementChanged);
    super.dispose();
  }

  void _checkoutChanged() {
    setState(() {});
    _updateCheckoutLoader();
  }

  void _entitlementChanged() {
    setState(() {});
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (!mounted) return;
      _updateCheckoutLoader();
      unawaited(_showResultWhenVisible());
    });
    binding.ensureVisualUpdate();
  }

  void _updateCheckoutLoader() {
    if (_checkingStore) return;
    final state = _premium.state.value;
    final waiting = _checkout != null && !_canRecheckPurchase && !state.isActive;
    if (_storeOverlayVisible == waiting) return;
    setState(() => _storeOverlayVisible = waiting);
    if (waiting) {
      context.loaderOverlay.show();
    } else {
      context.loaderOverlay.hide();
      if (_canRecheckPurchase &&
          state.status != PremiumStatus.pending &&
          !state.isActive &&
          ModalRoute.isCurrentOf(context) == true) {
        _toast(t.premium.toast.purchase_verifying);
      }
    }
  }

  Future<void> _load() async {
    setState(() => _products = null);
    final products = await _premium.loadProducts();
    if (!mounted) return;
    setState(() {
      _products = products;
      _chosen = products.firstOrNull; // 연간이 먼저
    });
  }

  Future<void> _subscribe() async {
    final product = _selected;
    if (product == null || _checkout != null || _checkingStore || _premium.state.value.isActive) return;
    var outcome = PurchaseOutcome.failed;
    try {
      outcome = await _premium.purchase(product);
    } catch (_) {
      // 서비스가 뜻밖에 실패해도 화면은 원래대로 돌아오고 실패 안내를 한다
    }
    if (!mounted || _premium.state.value.isActive) return;
    switch (outcome) {
      case PurchaseOutcome.purchased:
        break; // 성공 화면은 구매뿐 아니라 모든 권한 변경에 반응한다.
      case PurchaseOutcome.pending:
        _pendingResult = true;
        _scheduleRefresh();
      case PurchaseOutcome.cancelled:
        break; // 스토어 창을 닫았으면 아무 안내 없이 원래대로
      case PurchaseOutcome.failed:
      case PurchaseOutcome.unavailable:
        vibrateLightDouble();
        _toast(t.premium.toast.failed, warning: true);
    }
  }

  Future<void> _showResultWhenVisible() async {
    if (_showingResult || (!_pendingResult && _resultToReturn == null && !_premium.state.value.isActive)) return;
    final paywall = ModalRoute.of(context);
    if (paywall == null || !paywall.isActive) return;
    final navigator = Navigator.of(context);
    _showingResult = true;
    try {
      if (!paywall.isCurrent) {
        final helpClosed = _closeOwnHelp(navigator);
        if (helpClosed == null) return;
        await helpClosed;
        if (!mounted || !paywall.isCurrent) return;
      }
      final active = _premium.state.value.isActive;
      if (_resultToReturn == true || (_resultToReturn == false && !active)) {
        navigator.pop(_resultToReturn == true && active);
      } else if (active || _pendingResult) {
        _pendingResult = false;
        await _showResult(navigator, pending: !active);
        if (!mounted) return;
        // 승인 대기 화면을 보는 사이 승인됐으면 이번에는 성공 화면을 보인다.
        _resultToReturn = active && _premium.state.value.isActive;
        _scheduleRefresh();
      }
    } finally {
      _showingResult = false;
    }
  }

  Future<void>? _closeOwnHelp(NavigatorState navigator) {
    Future<void>? helpClosed;
    navigator.popUntil((route) {
      if (route is ModalBottomSheetRoute<void> && identical(route.settings.arguments, _helpRouteOwner)) {
        helpClosed = route.completed;
        return false;
      }
      return true;
    });
    return helpClosed;
  }

  /// 구독 결과(§10.4). 성공은 환영 화면, 승인 대기는 체크 대신 정보 아이콘(아직 Premium이 아니라 Premium 표시·안내가 없다)
  Future<void> _showResult(NavigatorState navigator, {required bool pending}) {
    final colors = context.coconutColors;
    return navigator.push(
      CupertinoPageRoute<void>(
        settings: RouteSettings(name: pending ? '/premium/pending' : '/premium/purchased'),
        builder:
            (resultContext) =>
                pending
                    ? SafetyResultPage(
                      key: const Key('premium-result-pending'),
                      title: safetyKoText(t.premium.purchased.pending_title),
                      description: safetyKoText(t.premium.purchased.pending_body),
                      icon: SafetyIconCircle(
                        size: 64,
                        background: colors.iconBackgroundSubtle,
                        icon: SvgPicture.asset(
                          CommonStateIconPath.circleInfo,
                          width: 32,
                          height: 32,
                          colorFilter: ColorFilter.mode(colors.iconPrimary, BlendMode.srcIn),
                        ),
                      ),
                      buttonText: t.confirm,
                      onButton: () => Navigator.of(resultContext).pop(),
                    )
                    : PremiumWelcomePage(
                      key: const Key('premium-result-purchased'),
                      featured: premiumFeaturedFor(widget.source),
                      // 리포트에서 결제했으면 버튼을 누르는 대로 PDF를 만들어 공유로 이어진다
                      fromReport: widget.source == PaywallSource.report,
                      onButton: () => Navigator.of(resultContext).pop(),
                    ),
      ),
    );
  }

  Future<void> _restore() async {
    if (_canRecheckPurchase) return _recheckPurchase(restoreRequested: true);
    if (_checkingStore || _checkout != null) return;
    setState(() {
      _checkingStore = true;
      _storeOverlayVisible = true;
    });
    await restorePremiumPurchases(context, _premium, showActiveToast: false);
    if (!mounted) return;
    setState(() {
      _checkingStore = false;
      _storeOverlayVisible = false;
    });
    _scheduleRefresh();
  }

  /// 결제는 진행 중이므로 다시 결제하지 않고 스토어에 소유 상태만 묻는다.
  Future<void> _recheckPurchase({bool restoreRequested = false}) async {
    final checkout = _checkout;
    if (_checkingStore || !_canRecheckPurchase) return;
    final restoringPending = restoreRequested && _playPending;
    setState(() => _checkingStore = true);
    var message = t.premium.toast.purchase_verifying;
    var emptyRestore = false;
    try {
      await _premium.restore();
      final status = _premium.state.value.status;
      emptyRestore =
          restoringPending && _checkout == null && (status == PremiumStatus.none || status == PremiumStatus.expired);
      if (emptyRestore) {
        message = t.premium.toast.nothing_to_restore;
      } else if (status == PremiumStatus.pending) {
        message = t.premium.toast.restore_pending;
      }
    } catch (_) {
      message = t.premium.toast.restore_failed;
    }
    if (!mounted) return;
    setState(() => _checkingStore = false);
    if ((emptyRestore || identical(_checkout, checkout)) &&
        !_premium.state.value.isActive &&
        ModalRoute.isCurrentOf(context) == true) {
      _toast(message);
    }
    _scheduleRefresh();
  }

  void _toast(String text, {bool warning = false}) => CoconutToast.showToast(
    context: context,
    text: text,
    isVisibleIcon: true,
    iconPath: warning ? CommonStateIconPath.triangleWarning : CommonStateIconPath.circleInfo,
    level: warning ? CoconutToastLevel.warning : CoconutToastLevel.info,
  );

  @override
  Widget build(BuildContext context) {
    _followStage();
    final colors = context.coconutColors;
    final trial = _selected?.freeTrialDays != null;
    final sharedTitleAnimation = widget.fromSubscription ? ModalRoute.of(context)?.animation : null;
    final appBar = CoconutAppBar.build(
      context: context,
      title: t.premium.name,
      isBottom: true,
      height: widget.fromSubscription ? kToolbarHeight : null,
      backgroundColor: colors.background,
    );
    return Scaffold(
      key: const Key('premium-paywall'),
      // 구독 화면이 비치도록 Scaffold가 투명하므로 본문과 하단 영역은 직접 배경을 칠한다.
      backgroundColor: sharedTitleAnimation == null ? colors.background : Colors.transparent,
      // 전환 중 중앙 제목은 아래 구독 화면이 그린다.
      appBar:
          sharedTitleAnimation == null
              ? appBar
              : PreferredSize(
                preferredSize: appBar.preferredSize,
                child: AnimatedBuilder(
                  animation: sharedTitleAnimation,
                  child: appBar,
                  builder: (context, bar) {
                    if (sharedTitleAnimation.isCompleted) return bar!;
                    final fade = _PaywallRoute.iconFade.transform(sharedTitleAnimation.value);
                    if (fade == 0) return const SizedBox.expand();
                    // 화살표를 완전히 가린 뒤 같은 자리에서 ✕를 드러내 두 획이 섞이지 않게 한다.
                    return SafeArea(
                      bottom: false,
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: SizedBox.square(
                          dimension: kToolbarHeight,
                          child: ColoredBox(
                            color: colors.background.withValues(alpha: (2 * fade).clamp(0, 1)),
                            child: fade <= .5 ? null : Opacity(opacity: 2 * fade - 1, child: appBar.leading),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
      body: Stack(
        children: [
          SizedBox.expand(child: ColoredBox(color: colors.background)),
          SingleChildScrollView(
            // 아래 24는 페이드 자리
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 48),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PremiumIntro(featured: premiumFeaturedFor(widget.source), coveredByLoader: _storeOverlayVisible),
                ..._compare(context),
                ..._plans(context),
              ],
            ),
          ),
          // 본문이 고정 묶음 앞에서 칼로 자른 듯 끊기지 않게(FixedBottomButton 둘레와 같은 페이드)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 24,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [colors.background.withValues(alpha: 0), colors.background],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: ColoredBox(color: colors.background, child: _bottom(context, trial)),
    );
  }

  /// 구독 버튼을 누를 수 있으면 고른 플랜의 가격·기간·자동 갱신과 약관·개인정보 링크가 늘 버튼 바로 위에 보인다
  /// (Apple 3.1.2(c)·Schedule 2, Play 구독 정책: 조건을 스크롤 아래에 숨기지 않는다). 구매 복원은 버튼 바로 위 따로 한 줄(UI_SPEC §10.3).
  /// 이 묶음만 글자를 1.3배에서 멈춘다(2.0배·320dp에서 화면 절반을 넘겨 본문이 안 보였다). 전체 고지는 본문 끝에 상한 없이 그대로
  Widget _bottom(BuildContext context, bool trial) {
    final colors = context.coconutColors;
    final selected = _selected;
    final store = defaultTargetPlatform == TargetPlatform.android ? 'Google Play' : 'App Store';
    final paywall = t.premium.paywall;
    final pendingPlan = switch (_premium.state.value.period) {
      PremiumPeriod.monthly => t.premium.subscription.monthly_plan,
      PremiumPeriod.yearly => t.premium.subscription.yearly_plan,
      null => null,
    };
    final purchaseLabel =
        _canRecheckPurchase ? paywall.check_purchase : (trial ? paywall.start_trial : paywall.subscribe);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: SafeArea(
        key: const Key('premium-paywall-bottom'),
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_playPending) ...[
                Text(
                  safetyKoText(t.premium.purchased.pending_title),
                  key: const Key('premium-paywall-pending'),
                  style: CoconutTypography.body2_14_Bold.setColor(colors.primaryText),
                  textAlign: TextAlign.center,
                ),
                if (selected == null && pendingPlan != null)
                  Text(
                    pendingPlan,
                    style: CoconutTypography.body3_12.setColor(colors.secondaryText),
                    textAlign: TextAlign.center,
                  ),
                CoconutLayout.spacing_200h,
              ],
              if (selected != null) ...[
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: _planLine(selected),
                        style: CoconutTypography.body2_14_Bold.setColor(colors.primaryText),
                      ),
                      TextSpan(
                        text: '\n${t.premium.paywall.renew_line(store: store)}',
                        style: CoconutTypography.body3_12.setColor(colors.secondaryText),
                      ),
                    ],
                  ),
                  key: const Key('premium-paywall-selected-plan'),
                  textAlign: TextAlign.center,
                ),
                CoconutLayout.spacing_200h,
              ],
              _legalLinks(context),
              CoconutLayout.spacing_200h,
              Center(
                child: CoconutUnderlinedButton(
                  key: const Key('premium-paywall-restore'),
                  text: t.premium.paywall.restore,
                  wrapLabel: true,
                  textStyle: CoconutTypography.body3_12_Bold,
                  defaultColor: colors.secondaryTextStrong,
                  padding: _linkPadding,
                  onTap: _restore,
                ),
              ),
              CoconutLayout.spacing_300h,
              InlineActionButton(
                key: const Key('premium-paywall-subscribe'),
                text: purchaseLabel,
                isActive:
                    !_checkingStore &&
                    (_canRecheckPurchase || (_checkout == null && selected != null && _premium.isAvailable)),
                onPressed: _canRecheckPurchase ? _recheckPurchase : _subscribe,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 기간과 스토어 가격은 각각 한 단어처럼 줄바꿈한다.
  String _planLine(PremiumProduct product) {
    final paywall = t.premium.paywall;
    final trialDays = product.freeTrialDays;
    final price = _unbroken(product.price);
    return [
      t.premium.name,
      _unbroken(product.config.period == PremiumPeriod.yearly ? paywall.period_year : paywall.period_month),
      trialDays == null ? price : '$price, ${safetyKoText(paywall.trial(n: trialDays))}',
    ].join(' ');
  }

  /// 이용약관 · 개인정보 처리방침(점 없이: 줄이 바뀌어도 줄 앞뒤에 점이 남지 않는다)
  Widget _legalLinks(BuildContext context) {
    final colors = context.coconutColors;
    final style = CoconutTypography.caption_10_Bold;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 4,
      children: [
        CoconutUnderlinedButton(
          key: const Key('premium-paywall-terms'),
          text: t.app_info_screen.terms_of_service,
          wrapLabel: true,
          textStyle: style,
          defaultColor: colors.secondaryText,
          padding: _linkPadding,
          onTap: () => launchURL(context, TERMS_OF_SERVICE_URL, destination: ExternalLinkDestination.termsOfService),
        ),
        CoconutUnderlinedButton(
          key: const Key('premium-paywall-privacy'),
          text: t.app_info_screen.privacy_policy,
          wrapLabel: true,
          textStyle: style,
          defaultColor: colors.secondaryText,
          padding: _linkPadding,
          onTap: () => launchURL(context, PRIVACY_POLICY_URL, destination: ExternalLinkDestination.privacyPolicy),
        ),
      ],
    );
  }

  /// PA2 무료와 Premium. 함께 쓰는 것을 먼저, Premium에서만 되는 것을 그다음에 둔다(소개 카드와 같은 순서)
  List<Widget> _compare(BuildContext context) {
    final colors = context.coconutColors;
    final paywall = t.premium.paywall;
    final intro = t.premium.intro;
    final both = [intro.row_detect, paywall.row_guide, paywall.row_build_yourself, intro.row_csv];
    final premiumOnly = [
      PremiumFeature.respond.title,
      paywall.row_rescue,
      paywall.row_help,
      PremiumFeature.summary.title,
      PremiumFeature.yubikey.title,
      intro.row_value,
      PremiumFeature.pdf.title,
      PremiumFeature.csv.title,
    ];
    Widget group(String text) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(safetyKoText(text), style: CoconutTypography.caption_10_Bold.setColor(colors.secondaryText)),
      ),
    );
    return [
      _sectionTitle(context, paywall.compare_title),
      PremiumReveal(
        duration: const Duration(milliseconds: 1300),
        builder: (context, progress) {
          var index = 0;
          // 줄이 위에서 아래로 차례로 나타난다(촤르륵)
          Widget step(Widget child) {
            final from = .12 + .04 * index++;
            return PremiumRise(progress: progress, from: from, to: from + .3, dy: 8, child: child);
          }

          Widget row(String label, bool free) => step(
            Column(
              children: [
                Divider(color: colors.border.withValues(alpha: 0.21), height: 1),
                _CompareRow(
                  label: label,
                  free: _Mark(included: free),
                  premium: const _Mark(included: true, premium: true),
                ),
              ],
            ),
          );
          return PremiumRise(
            progress: progress,
            from: 0,
            to: .3,
            dy: 28,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(16)),
              child: Column(
                children: [
                  _CompareRow(
                    label: '',
                    // 고정 칸의 열 제목은 줄여서 한 줄로("Kostenlos"가 단어 중간에서 끊기지 않게)
                    free: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        paywall.free,
                        maxLines: 1,
                        style: CoconutTypography.body3_12_Bold.setColor(colors.secondaryText),
                      ),
                    ),
                    premium: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const PremiumMark(size: 16),
                          const SizedBox(width: 4),
                          CarePlusLabel(
                            label: t.premium.badge,
                            semanticsLabel: t.premium.name,
                            style: CoconutTypography.body3_12_Bold,
                          ),
                        ],
                      ),
                    ),
                  ),
                  step(group(intro.group_both)),
                  for (final label in both) row(label, true),
                  step(group(intro.group_premium)),
                  for (final label in premiumOnly) row(label, false),
                ],
              ),
            ),
          );
        },
      ),
      CoconutLayout.spacing_300h,
      Text(safetyKoText(paywall.compare_note), style: CoconutTypography.body3_12.setColor(colors.secondaryText)),
      CoconutLayout.spacing_200h,
      // 도움 채널은 결제 없이 여기서 연다(도움은 무료)
      Align(
        alignment: Alignment.centerLeft,
        child: CoconutUnderlinedButton(
          key: const Key('premium-paywall-help'),
          text: t.safety_guide.help_center.open,
          wrapLabel: true,
          textStyle: CoconutTypography.body3_12_Bold,
          defaultColor: colors.secondaryTextStrong,
          padding: _linkPadding,
          onTap: () => showHelpChannelsSheet(context, routeArguments: _helpRouteOwner),
        ),
      ),
    ];
  }

  /// PA3 플랜·고지
  List<Widget> _plans(BuildContext context) {
    final colors = context.coconutColors;
    final submitted = _checkout?.product;
    final loaded = _products;
    final products =
        submitted == null
            ? loaded
            : [
              for (final product in loaded ?? const <PremiumProduct>[])
                product.config == submitted.config ? submitted : product,
              if (loaded?.any((product) => product.config == submitted.config) != true) submitted,
            ];
    final android = defaultTargetPlatform == TargetPlatform.android;
    final discount = products == null ? null : annualDiscountPercent(products);
    return [
      if (!_playPending || submitted != null) ...[
        _sectionTitle(context, t.premium.paywall.plans_title),
        if (products == null)
          const _PlanSkeleton()
        else if (products.isEmpty || (submitted == null && !_premium.isAvailable))
          SafetyStatusBanner(
            key: const Key('premium-paywall-unavailable'),
            background: colors.surface,
            iconPath: CommonStateIconPath.circleInfo,
            iconColor: colors.iconSecondary,
            title: safetyKoText(t.premium.paywall.store_unavailable),
            body: safetyKoText(t.premium.paywall.store_unavailable_body),
            linkText: t.retry,
            onLink: _load,
          )
        else
          for (final (index, product) in products.indexed) ...[
            if (index > 0) CoconutLayout.spacing_300h,
            _PlanCard(
              product: product,
              selected: product == _selected,
              discountPercent: product.config.period == PremiumPeriod.yearly ? discount : null,
              enabled: submitted == null,
              onTap: () {
                if (_checkout == null && !_playPending) setState(() => _chosen = product);
              },
            ),
          ],
      ],
      CoconutLayout.spacing_400h,
      // 전체 고지(약관·개인정보 링크는 아래 고정 영역에 늘 보인다). 체험 문장은 고른 상품에 스토어 체험이 있을 때만.
      // 큰 글자에서도 단어 중간에서 끊기지 않게(R1, X9)
      Text(
        safetyKoText(
          [
            android ? t.premium.store_notice.google : t.premium.store_notice.apple,
            if (_selected?.freeTrialDays != null)
              android ? t.premium.store_notice.google_trial : t.premium.store_notice.apple_trial,
            t.premium.paywall.platform_note,
          ].join(' '),
        ),
        key: const Key('premium-paywall-notice'),
        style: CoconutTypography.caption_10.setColor(colors.secondaryText),
      ),
    ];
  }

  Widget _sectionTitle(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: 32, bottom: 12),
    child: Semantics(
      header: true,
      child: Text(text, style: CoconutTypography.body1_16_Bold.setColor(context.coconutColors.primaryText)),
    ),
  );
}

/// 구매 복원 + 결과 토스트(페이월·구독 관리 공통). 복원돼 Premium이 켜졌으면 true
Future<bool> restorePremiumPurchases(
  BuildContext context,
  EntitlementService premium, {
  bool showActiveToast = true,
}) async {
  if (!premium.showsPremium) return false;
  context.loaderOverlay.show();
  String text;
  bool restored = false;
  try {
    await premium.restore();
    final state = premium.state.value;
    restored = state.isActive;
    text = switch (state.status) {
      PremiumStatus.pending => t.premium.toast.restore_pending,
      PremiumStatus.verifying => t.premium.toast.restore_verifying,
      _ => restored ? t.premium.toast.restored : t.premium.toast.nothing_to_restore,
    };
  } on AppStoreSyncPending {
    text = t.premium.toast.restore_sync_pending;
  } catch (_) {
    text = t.premium.toast.restore_failed;
  }
  // 화면이 사라졌으면 그 오버레이도 함께 사라졌다. loaderOverlay 도우미는 전역이라 기다리기 전에 잡아 두지 않는다
  if (!context.mounted) return restored;
  context.loaderOverlay.hide();
  if (showActiveToast || !premium.state.value.isActive) {
    CoconutToast.showToast(context: context, text: text, isVisibleIcon: true, iconPath: CommonStateIconPath.circleInfo);
  }
  return restored;
}

class _CompareRow extends StatelessWidget {
  const _CompareRow({required this.label, required this.free, required this.premium});

  final String label;
  final Widget free;
  final Widget premium;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                safetyKoText(label),
                style: CoconutTypography.body3_12.setColor(context.coconutColors.primaryText),
              ),
            ),
            SizedBox(width: 60, child: Center(child: free)),
            SizedBox(width: 60, child: Center(child: premium)),
          ],
        ),
      ),
    );
  }
}

/// ✓(포함) 또는 –(포함 안 됨). 판매표에는 초록(Health의 "통과")을 쓰지 않는다: 무료 열 iconPrimary, Premium 열 premiumText
class _Mark extends StatelessWidget {
  const _Mark({required this.included, this.premium = false});

  final bool included;
  final bool premium;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final paywall = t.premium.paywall;
    return Semantics(
      label: included ? paywall.included_a11y : paywall.not_included_a11y,
      child: ExcludeSemantics(
        child:
            included
                ? SvgPicture.asset(
                  CommonActionIconPath.check,
                  width: 14,
                  height: 14,
                  colorFilter: ColorFilter.mode(premium ? colors.premiumText : colors.iconPrimary, BlendMode.srcIn),
                )
                : Text('–', style: CoconutTypography.body3_12.setColor(colors.iconSecondary)),
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.product,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.discountPercent,
  });

  final PremiumProduct product;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final int? discountPercent;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final paywall = t.premium.paywall;
    final yearly = product.config.period == PremiumPeriod.yearly;
    final trialDays = product.freeTrialDays;
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: ShrinkAnimationButton(
        key: Key('premium-plan-${product.config.period?.name}'),
        isActive: enabled,
        onPressed: () {
          vibrateExtraLight();
          onTap();
        },
        defaultColor: colors.surface,
        pressedOverlayColor: colors.surfacePressOverlay,
        pressedOverlayOpacity: colors.surfacePressOverlayOpacity,
        borderRadius: 16,
        // 고른 카드는 로고 그라데이션 링, 안 고른 카드는 같은 두께의 투명 링(고를 때 크기가 흔들리지 않게).
        // 링의 시안 끝은 밝은 바탕에서 1.9:1이라 고름은 오른쪽 체크가 알리고 링은 장식이다
        borderGradient: selected ? colors.mainnetLogoGradient : _noRing,
        borderWidth: 1.5,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      yearly ? paywall.period_year : paywall.period_month,
                      style: CoconutTypography.body1_16_Bold.setColor(colors.primaryText),
                    ),
                    CoconutLayout.spacing_100h,
                    // 스토어 현지 가격 문자열 그대로(재포맷·월 환산 금지)
                    Text(product.price, style: CoconutTypography.body2_14_Number.setColor(colors.primaryText)),
                    if (discountPercent != null) ...[
                      CoconutLayout.spacing_100h,
                      Text(
                        paywall.cheaper_than_monthly(percent: discountPercent!),
                        key: const Key('premium-plan-yearly-discount'),
                        style: CoconutTypography.body3_12.setColor(colors.secondaryText),
                      ),
                    ],
                    if (trialDays != null) ...[
                      CoconutLayout.spacing_100h,
                      Text(
                        paywall.trial(n: trialDays),
                        // Premium 상품의 속성이라 premiumText(초록은 다른 곳에서 "통과"라는 뜻)
                        style: CoconutTypography.body3_12_Bold.setColor(colors.premiumText),
                      ),
                    ],
                  ],
                ),
              ),
              CoconutLayout.spacing_300w,
              // UtxoSelectionCard와 같은 고름 표시
              SvgPicture.asset(
                CommonFormIconPath.circleCheck,
                width: 24,
                height: 24,
                colorFilter: ColorFilter.mode(selected ? colors.borderStrong : colors.iconSecondary, BlendMode.srcIn),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 작은 링크(법적 링크·구매 복원·도움 받기)도 누름 높이 24 이상(WCAG 2.5.8 AA). 고정 묶음은 키우지 않는다
const _linkPadding = EdgeInsets.symmetric(horizontal: 4, vertical: 5);

/// 안 고른 플랜 카드의 링(고른 카드와 같은 두께, 투명)
const _noRing = LinearGradient(colors: [Colors.transparent, Colors.transparent]);

class _PlanSkeleton extends StatelessWidget {
  const _PlanSkeleton();

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final bar = Container(
      height: 92,
      decoration: BoxDecoration(color: colors.surfaceSkeletonBase, borderRadius: BorderRadius.circular(16)),
    );
    return Semantics(
      label: t.premium.paywall.loading,
      child: Shimmer.fromColors(
        enabled: !safetyReduceMotion(context),
        baseColor: colors.surfaceSkeletonBase,
        highlightColor: colors.surfaceSkeletonHighlight,
        child: Column(children: [bar, CoconutLayout.spacing_300h, bar]),
      ),
    );
  }
}
