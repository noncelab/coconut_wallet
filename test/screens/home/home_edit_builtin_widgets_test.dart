import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:coconut_design_system/coconut_design_system.dart' show CoconutChip, CoconutTypography;
import 'package:coconut_wallet/app.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/app/theme/app_cupertino_theme.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/home/home_configuration.dart';
import 'package:coconut_wallet/model/home/home_item.dart';
import 'package:coconut_wallet/model/home/home_item_definition.dart';
import 'package:coconut_wallet/model/home/home_item_ids.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/view_model/home/home_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/converter/utxo.dart';
import 'package:coconut_wallet/repository/shared_preference/home_configuration_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/screens/home/home_edit_screen.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/screens/home/goal_amount_screen.dart';
import 'package:coconut_wallet/screens/home/hodl_insights_screen.dart';
import 'package:coconut_wallet/screens/home/widget_configure_sheet.dart';
import 'package:coconut_wallet/screens/home/wallet_balance_history_screen.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/balance_history_wallet_breakdown.dart';
import 'package:coconut_wallet/widgets/common/buttons/value_select_row.dart';
import 'package:coconut_wallet/services/goal_reminder/goal_reminder.dart';
import 'package:coconut_wallet/services/goal_reminder/goal_reminder_sync.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/goal_plan_card.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/balance_history_period_chips.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/screens/home/home_preset_preview_screen.dart';
import 'package:coconut_wallet/services/home/home_presets.dart';
import 'package:coconut_wallet/services/historical_bitcoin_price_service.dart';
import 'package:coconut_wallet/services/home/builtin_home_widgets.dart';
import 'package:coconut_wallet/utils/utxo_tier_theme.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/features/home/configure/home_configure_parts.dart';
import 'package:coconut_wallet/widgets/features/home/home_items_view.dart';
import 'package:coconut_wallet/widgets/features/home/home_cube_pager.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/activity_widget_views.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/balance_widget_views.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/wallet_widget_views.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:flutter/cupertino.dart'
    show
        CupertinoApp,
        CupertinoDatePicker,
        CupertinoPageScaffold,
        CupertinoScrollBehavior,
        DefaultCupertinoLocalizations;
import 'package:coconut_wallet/providers/wallet_appearance_provider.dart';
import 'package:coconut_wallet/repository/shared_preference/wallet_appearance_repository.dart';
import 'package:coconut_wallet/services/wallet/wallet_background_photo_store.dart';
import 'package:coconut_wallet/model/wallet/wallet_background.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutPopup;
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart' as app_field;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tuple/tuple.dart';

import '../../mock/utxo_mock.dart';
import '../../mock/wallet_mock.dart';

/// 지갑 잔액을 바꿔 보는 테스트용(확인 전 입금, 같은 계정 잔액 차이 등). 테스트마다 비운다.
final Map<int, Balance> _testBalances = {};

/// 보내는 중인(확인 전 송금에 쓰인) UTXO. 주지 않으면 없음
final Map<int, List<UtxoState>> _testOutgoing = {};

/// 확인 전 입출금이 남은 주소가 있는 지갑, 그 값을 읽지 못하는 지갑(F1)
final Set<int> _testPending = {};
final Set<int> _testPendingReadFails = {};

UtxoState _outgoingUtxo(int walletId, int amount) => UtxoState(
  transactionHash: '${walletId % 10}' * 64,
  index: 0,
  amount: amount,
  derivationPath: "m/84'/1'/0'/0/0",
  blockHeight: 100,
  to: 'a$walletId',
  timestamp: DateTime(2026, 11, 1),
  status: UtxoStatus.outgoing,
  spentByTransactionHash: 'pending-send-$walletId',
);

Finder _noticeText(String message) => find.byWidgetPredicate((w) => w is Text && w.semanticsLabel == message);

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  final List<WalletItemBase> wallets;
  final List<TransactionRecord> transactions;
  WalletLoadState loadState;

  _Wallets(this.wallets, this.transactions, {this.loadState = WalletLoadState.loadCompleted});

  @override
  WalletLoadState get walletLoadState => loadState;

  @override
  late final ValueNotifier<WalletLoadState> walletLoadStateNotifier = ValueNotifier(WalletLoadState.loadCompleted);

  @override
  late final ValueNotifier<List<WalletItemBase>> walletItemListNotifier = ValueNotifier(wallets);

  @override
  List<WalletItemBase> get walletItemList => wallets;

  @override
  Balance getWalletBalance(int walletId) => _testBalances[walletId] ?? Balance(walletId * 10000000, 0);

  @override
  List<TransactionRecord> getTransactionRecordList(int walletId) => transactions;

  @override
  Map<int, List<TransactionRecord>> getPendingAndDaysAgoTransactions(List<int> walletIds, int days) => {
    for (final id in walletIds) id: transactions,
  };

  @override
  List<TransactionRecord> getConfirmedTransactionRecordListWithinDateRange(
    List<int> walletIds,
    Tuple2<DateTime, DateTime> dateRange,
  ) => transactions;

  @override
  List<UtxoState> getUtxoList(int walletId) => [
    mapRealmToUtxoState(UtxoMock.createMockUtxo(walletId: walletId, address: 'a$walletId', amount: 20000000)),
  ];

  @override
  List<UtxoState> getUtxoListByStatus(int walletId, UtxoStatus utxoStatus) =>
      utxoStatus == UtxoStatus.outgoing ? _testOutgoing[walletId] ?? const [] : const [];

  @override
  bool hasUnconfirmedAddress(int walletId) {
    if (_testPendingReadFails.contains(walletId)) throw StateError('address table unavailable');
    return _testPending.contains(walletId);
  }
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  final bool isFakeBalanceActive;
  final BitcoinUnit unit;

  _Preferences({this.isFakeBalanceActive = false, this.unit = BitcoinUnit.btc});

  @override
  BitcoinUnit get currentUnit => unit;

  @override
  FiatCode get selectedFiat => FiatCode.KRW;

  @override
  List<int> get walletOrder => const [];

  @override
  List<int> get excludedFromTotalBalanceWalletIds => const [];

  @override
  double getFakeBalance(int walletId) => 12345678;

  @override
  bool get isBalanceHidden => SharedPrefsRepository().getBool(SharedPrefKeys.kIsBalanceHidden);

  @override
  UtxoTierTheme get utxoTierTheme => UtxoTierThemes.pastelWallet;

  @override
  int? get fakeBalanceTotalAmount => null;
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  void setHomeWidgetFiats(Iterable<FiatCode> fiats) {}

  bool available;

  _Prices({this.available = true});

  @override
  int? getBitcoinPriceForFiat(FiatCode fiatCode) => !available || fiatCode == FiatCode.JPY ? null : 100000000;
}

class _History extends Fake implements HistoricalBitcoinPriceService {
  @override
  Future<List<double>?> fetchDailyCloses(FiatCode fiatCode) async => [for (var i = 0; i < 31; i++) 90000000.0 + i];
}

HomeWidgetsViewModel? _widgetsViewModel;

/// [_openWidgetsTab]의 `withReminderSync`로 올린 앱 전체 알림 맞춤(앱과 같이 목표 화면도 이 알림 컨트롤러를 쓴다)
GoalReminderSync? _reminderSync;

class _RouteObserver extends NavigatorObserver {
  Route<dynamic>? lastPushed;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    lastPushed = route;
  }
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  _widgetsViewModel?.dispose();
  _widgetsViewModel = null;
  _reminderSync?.dispose();
  _reminderSync = null;
}

Future<void> _openWidgetsTab(
  WidgetTester tester, {
  required bool fake,
  Widget Function(HomeViewModel viewModel)? screen,
  WalletLoadState loadState = WalletLoadState.loadCompleted,
  bool pricesAvailable = true,
  BitcoinUnit unit = BitcoinUnit.btc,
  Size size = const Size(800, 6000),
  List<WalletItemBase>? walletList,
  NavigatorObserver? routeObserver,
  bool? disableAnimations,
  bool? accessibleNavigation,
  TargetPlatform? platform,
  CoconutThemeVariant variant = CoconutThemeVariant.dark,
  ValueNotifier<CoconutThemeVariant>? themeChanges,
  List<HomeItemDefinition>? widgetDefinitions,
  Key? captureKey,
  bool cupertinoShell = false,
  Color? sourceMarkerColor,
  DateTime? dataNow,

  /// 테스트 중에 바꿀 수 있는 시계. 없으면 [dataNow]로 고정한다.
  DateTime Function()? clock,
  Map<int, WalletBackground> walletBackgrounds = const {},
  bool gestureGuideDismissed = true,
  int? Function(int walletId)? targetSatsOf,

  /// 앱을 열기 전에 저장돼 있던 값
  Map<String, Object> initialPrefs = const {},

  /// 마지막으로 잔액 동기화가 끝난 때. 없으면 지금(시계) 막 끝난 것으로 본다. 한 번도 안 했으면 `() => null`
  DateTime? Function()? lastSyncedAt,

  /// 지갑마다 마지막 동기화가 성공으로 끝났는지. 없으면 모두 성공
  bool Function(int walletId)? isWalletSynced,

  /// 주면 모든 지갑의 잔액(같은 계정 지갑은 동기화가 끝나면 잔액이 같다)
  int? sameAccountBalance,

  /// 앱처럼 앱 전체 알림 맞춤([GoalReminderSync])을 함께 올린다. 목표 화면은 그 알림 컨트롤러를 쓴다
  bool withReminderSync = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(_testBalances.clear);
  addTearDown(_testOutgoing.clear);
  addTearDown(_testPending.clear);
  addTearDown(_testPendingReadFails.clear);
  if (sameAccountBalance != null) {
    for (final wallet in walletList ?? const <WalletItemBase>[]) {
      _testBalances[wallet.id] = Balance(sameAccountBalance, 0);
    }
  }
  SharedPreferences.setMockInitialValues({
    SharedPrefKeys.kBalanceHistoryGestureGuideDismissed: gestureGuideDismissed,
    ...initialPrefs,
  });
  final prefs = SharedPrefsRepository()..setSharedPreferencesForTest(await SharedPreferences.getInstance());
  final appearanceRepository = WalletAppearanceRepository(prefs);
  for (final entry in walletBackgrounds.entries) {
    await appearanceRepository.setBackground(entry.key, entry.value);
  }
  final appearances = WalletAppearanceProvider(
    repository: appearanceRepository,
    photoStore: WalletBackgroundPhotoStore(),
  );
  addTearDown(appearances.dispose);
  final repository = HomeConfigurationRepository(prefs);
  await repository.save(HomeConfiguration(items: const []));
  final now = clock?.call() ?? dataNow ?? DateTime.now();
  final wallets =
      walletList ?? [WalletMock.createSingleSigWalletItem(id: 1), WalletMock.createMultiSigWalletItem(id: 2)];
  final transactions = [
    TransactionRecord(
      'a',
      now.subtract(const Duration(hours: 2)),
      1,
      TransactionType.received,
      null,
      5000000,
      0,
      const [],
      const [],
      0,
      now,
    ),
    TransactionRecord(
      'b',
      now.subtract(const Duration(days: 3)),
      1,
      TransactionType.sent,
      null,
      -1000000,
      0,
      const [],
      const [],
      0,
      now,
    ),
  ];
  final homeViewModel = HomeViewModel(
    repository: repository,
    wallets: () => wallets,
    onShortcutTap: (_, __) {},
    widgetDefinitions: widgetDefinitions,
  );
  // 화면과 앱 전체 알림 맞춤은 같은 가짜 지갑·설정을 본다. 앱처럼 알림 맞춤은 자기 데이터 뷰모델을 갖고, 끝낼 때 그것을 정리한다
  HomeWidgetsViewModel widgetData() => HomeWidgetsViewModel(
    walletProvider: _Wallets(wallets, transactions, loadState: loadState),
    preferenceProvider: _Preferences(isFakeBalanceActive: fake, unit: unit),
    priceProvider: _Prices(available: pricesAvailable),
    targetSatsOf: targetSatsOf ?? (id) => id == 1 ? 100000000 : null,
    historicalPriceService: _History(),
    now: clock ?? (dataNow == null ? null : () => dataNow),
    lastSyncedAt: lastSyncedAt ?? (() => clock?.call() ?? dataNow ?? DateTime.now()),
    isWalletSynced: isWalletSynced,
  );
  final widgetsViewModel = _widgetsViewModel = widgetData();
  final reminderSync = _reminderSync = withReminderSync ? GoalReminderSync(widgetData(), delay: Duration.zero) : null;
  // 보통은 _close가 정리한다. 그 전에 끝난 테스트만 여기서 한 번 정리한다
  if (reminderSync != null) {
    addTearDown(() {
      if (!identical(_reminderSync, reminderSync)) return;
      reminderSync.dispose();
      _reminderSync = null;
    });
  }
  Widget home = screen?.call(homeViewModel) ?? const HomeEditScreen(initialTab: HomeEditTab.widgets);
  if (sourceMarkerColor != null) {
    home = Stack(
      children: [
        home,
        Positioned(
          left: 8,
          bottom: 8,
          child: Text('SOURCE PAGE TEXT', style: TextStyle(color: sourceMarkerColor, fontSize: 28)),
        ),
      ],
    );
  }
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<WalletAppearanceProvider>.value(value: appearances),
        ChangeNotifierProvider<WalletProvider>.value(value: _Wallets(wallets, transactions, loadState: loadState)),
        ChangeNotifierProvider<PreferenceProvider>.value(value: _Preferences(isFakeBalanceActive: fake)),
        ChangeNotifierProvider.value(value: homeViewModel),
        ChangeNotifierProvider.value(value: widgetsViewModel),
        if (reminderSync != null) Provider<GoalReminderSync>.value(value: reminderSync),
      ],
      child:
          cupertinoShell
              ? CupertinoApp(
                localizationsDelegates: const [
                  DefaultMaterialLocalizations.delegate,
                  DefaultWidgetsLocalizations.delegate,
                  DefaultCupertinoLocalizations.delegate,
                ],
                builder:
                    (context, child) =>
                        themeChanges == null
                            ? Theme(
                              data: buildCoconutThemeData(variant: variant).copyWith(platform: platform),
                              child: MediaQuery(
                                data: MediaQuery.of(context).copyWith(
                                  disableAnimations: disableAnimations,
                                  accessibleNavigation: accessibleNavigation,
                                ),
                                child: captureKey == null ? child! : RepaintBoundary(key: captureKey, child: child!),
                              ),
                            )
                            : ValueListenableBuilder<CoconutThemeVariant>(
                              valueListenable: themeChanges,
                              builder:
                                  (context, current, _) => CoconutAppTheme(
                                    variant: current,
                                    materialTheme: buildCoconutThemeData(variant: current),
                                    cupertinoTheme: buildAppCupertinoTheme(variant: current),
                                    child:
                                        captureKey == null ? child! : RepaintBoundary(key: captureKey, child: child!),
                                  ),
                            ),
                home: home,
              )
              : MaterialApp(
                theme: buildCoconutThemeData(variant: variant).copyWith(platform: platform),
                navigatorObservers: [if (routeObserver != null) routeObserver],
                builder:
                    (context, child) => MediaQuery(
                      data: MediaQuery.of(
                        context,
                      ).copyWith(disableAnimations: disableAnimations, accessibleNavigation: accessibleNavigation),
                      child: captureKey == null ? child! : RepaintBoundary(key: captureKey, child: child!),
                    ),
                home: home,
              ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

List<Map<String, Object?>> _heroTextOverlaps(WidgetTester tester) {
  final totals = find.byKey(const Key('hodl-insights-utxo-total')).evaluate();
  if (totals.isEmpty) return [];
  FadeTransition? nearest;
  Element? fadeElement;
  totals.single.visitAncestorElements((element) {
    if (element.widget is FadeTransition) {
      nearest = element.widget as FadeTransition;
      fadeElement = element;
      return false;
    }
    return true;
  });
  if (nearest == null) return [];
  final stack = fadeElement!.findAncestorWidgetOfExactType<Stack>();
  if (stack == null) return [];
  final layers = stack.children.whereType<FadeTransition>().toList();
  if (layers.length != 2) return [];
  if (layers.any((layer) => layer.opacity.value <= .01)) return [];
  final clip = tester.getRect(find.byWidget(stack));
  List<(String, Rect)> glyphs(FadeTransition layer) => [
    for (final element in find.descendant(of: find.byWidget(layer), matching: find.byType(RichText)).evaluate())
      ...(() {
        final paragraph = element.findRenderObject()! as RenderParagraph;
        final text = paragraph.text.toPlainText();
        return [
          for (final box in paragraph.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: text.length)))
            (text, MatrixUtils.transformRect(paragraph.getTransformTo(null), box.toRect()).intersect(clip)),
        ];
      })(),
  ];
  return [
    for (final source in glyphs(layers[0]))
      for (final destination in glyphs(layers[1]))
        if (!source.$2.isEmpty && !destination.$2.isEmpty && source.$2.overlaps(destination.$2))
          {
            'source': source.$1,
            'destination': destination.$1,
            'sourceOpacity': layers[0].opacity.value,
            'destinationOpacity': layers[1].opacity.value,
            'intersection': source.$2.intersect(destination.$2).toString(),
          },
  ];
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final entry
        in {
          'Pretendard': ['Regular', 'Bold'],
          'SpaceGrotesk': ['Light', 'Regular', 'Medium', 'Bold'],
        }.entries) {
      final loader = FontLoader(entry.key);
      for (final weight in entry.value) {
        loader.addFont(
          Future.value(ByteData.sublistView(File('assets/fonts/${entry.key}-$weight.ttf').readAsBytesSync())),
        );
      }
      await loader.load();
    }
  });

  testWidgets('a recent transaction row opens wallet detail with the same fade duration', (tester) async {
    final routeObserver = _RouteObserver();
    await _openWidgetsTab(
      tester,
      fake: false,
      routeObserver: routeObserver,
      size: const Size(400, 800),
      screen: (viewModel) {
        final definition = viewModel.registry.byId(HomeItemIds.recentTransactions)!;
        return Scaffold(
          body: SizedBox(
            width: 352,
            height: 172,
            child: Builder(
              builder:
                  (context) => definition.build(
                    context,
                    const HomeItem(
                      id: 'recent',
                      definitionId: HomeItemIds.recentTransactions,
                      kind: HomeItemKind.widget,
                      order: 0,
                      span: HomeSpan.wide,
                    ),
                  ),
            ),
          ),
        );
      },
    );

    await tester.tap(find.byKey(const ValueKey('recent-transactions-row-0')));
    expect(routeObserver.lastPushed, isA<PageRouteBuilder<void>>());
    final route = routeObserver.lastPushed! as PageRouteBuilder<void>;
    expect(route.settings.name, AppRouteNames.walletDetail);
    expect((route.settings.arguments! as WalletDetailRouteArgs).focusRecentTransactions, isTrue);
    expect((route.settings.arguments! as WalletDetailRouteArgs).focusedTransactionHash, 'a');
    expect(route.transitionDuration, HodlInsightsScreen.transitionDuration);
    await _close(tester);
  });

  for (final fake in [false, true]) {
    testWidgets('every built-in widget renders with its title in the widgets tab (fake balance: $fake)', (
      tester,
    ) async {
      await _openWidgetsTab(tester, fake: fake);

      expect(tester.takeException(), isNull);
      for (final definition in builtinHomeWidgets()) {
        expect(find.byKey(ValueKey('home-edit-widget-${definition.id}')), findsOneWidget, reason: definition.id);
        expect(
          find.descendant(
            of: find.byKey(ValueKey('home-edit-widget-${definition.id}')),
            matching: find.text(TextUtils.preventLineBreakInsideWords(definition.displayName())),
          ),
          findsAtLeastNWidgets(1),
          reason: definition.id,
        );
      }
      expect(find.text(TextUtils.preventLineBreakInsideWords(t.home_widgets.recent_transactions)), findsOneWidget);
      for (final definition in builtinHomeWidgets()) {
        final name = find.byKey(ValueKey('home-edit-widget-name-${definition.id}'));
        final title = tester.widget<Text>(name);
        final paragraph = tester.renderObject<RenderParagraph>(name);
        // 어절 중간에서 줄을 바꾸지 않도록 단어 안에 word joiner를 넣는다.
        expect(title.data, TextUtils.preventLineBreakInsideWords(definition.displayName()), reason: definition.id);
        expect(title.style!.fontSize, CoconutTypography.body2_14.fontSize, reason: definition.id);
        expect(title.style!.fontFamily, CoconutTypography.body2_14.fontFamily, reason: definition.id);
        expect(title.maxLines, isNull, reason: definition.id);
        expect(title.overflow, isNot(TextOverflow.ellipsis), reason: definition.id);
        expect(find.ancestor(of: name, matching: find.byType(FittedBox)), findsNothing, reason: definition.id);
        expect(paragraph.didExceedMaxLines, isFalse, reason: definition.id);
        for (final box in paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: title.data!.length),
        )) {
          final titleRect = tester.getRect(name);
          final cardRect = tester.getRect(find.byKey(ValueKey('home-edit-widget-${definition.id}')));
          expect(titleRect.left + box.left, greaterThanOrEqualTo(cardRect.left), reason: definition.id);
          expect(titleRect.left + box.right, lessThanOrEqualTo(cardRect.right), reason: definition.id);
          expect(box.bottom, lessThanOrEqualTo(paragraph.size.height + 0.1), reason: definition.id);
        }
        final add = find.byKey(ValueKey('home-edit-add-${definition.id}'));
        expect(tester.getRect(add).left, greaterThanOrEqualTo(tester.getRect(name).right), reason: definition.id);
        expect(tester.getCenter(add).dy, closeTo(tester.getCenter(name).dy, 0.5), reason: definition.id);
        expect(tester.getSize(add).shortestSide, greaterThanOrEqualTo(48), reason: definition.id);
        // 이름의 왼쪽 시작과 + 아이콘의 오른쪽 끝은 카드 가장자리에서 같은 거리에 놓인다.
        final cardRect = tester.getRect(find.byKey(ValueKey('home-edit-widget-${definition.id}')));
        final iconRect = tester.getRect(find.descendant(of: add, matching: find.byType(Icon)));
        expect(
          cardRect.right - iconRect.right,
          closeTo(tester.getRect(name).left - cardRect.left, 0.5),
          reason: definition.id,
        );
      }
      await _close(tester);
    });
  }

  testWidgets('while wallets load, every widget that needs wallet data shows a skeleton', (tester) async {
    await _openWidgetsTab(tester, fake: false, loadState: WalletLoadState.loadingFromDB);

    for (final definition in builtinHomeWidgets()) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey('home-edit-widget-${definition.id}')),
          matching: find.byKey(const Key('home-widget-skeleton')),
        ),
        {HomeItemIds.fiatValues, HomeItemIds.fiatPriceTrend}.contains(definition.id) ? findsNothing : findsOneWidget,
        reason: definition.id,
      );
    }
    await _close(tester);
  });

  testWidgets('without a price, price widgets show a skeleton only for a while', (tester) async {
    await _openWidgetsTab(tester, fake: false, pricesAvailable: false);

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('home-edit-widget-${HomeItemIds.fiatValues}')),
        matching: find.byKey(const Key('home-widget-skeleton')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('home-edit-widget-${HomeItemIds.utxoStatus}')),
        matching: find.byKey(const Key('home-widget-skeleton')),
      ),
      findsNothing,
    );

    await tester.pump(HomeWidgetsViewModel.priceWaitLimit + const Duration(seconds: 1));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('home-widget-skeleton')), findsNothing);
    await _close(tester);
  });

  testWidgets('every widget preview in Edit Home has a shadow from the home widget shadow token', (tester) async {
    await _openWidgetsTab(tester, fake: false);
    final shadowColor = tester.element(find.byType(HomeEditScreen)).coconutColors.homeWidgetShadow;

    for (final definition in builtinHomeWidgets()) {
      final box = tester.widget<DecoratedBox>(find.byKey(ValueKey('home-edit-widget-shadow-${definition.id}')));
      expect((box.decoration as BoxDecoration).boxShadow!.single.color, shadowColor, reason: definition.id);
    }
    await _close(tester);
  });

  testWidgets('wallet widgets: all-wallet, watch-only and hot stacks once each, shown as 4×2', (tester) async {
    await _openWidgetsTab(tester, fake: false);
    Rect rectOf(String id) => tester.getRect(find.byKey(ValueKey('home-edit-widget-$id')));

    final all = rectOf(HomeItemIds.allWalletStack);
    final watch = rectOf(HomeItemIds.watchOnlyWalletStack);
    final hot = rectOf(HomeItemIds.hotWalletStack);
    expect(all.top, lessThan(watch.top));
    expect(watch.top, lessThan(hot.top));
    expect(all.width, rectOf(HomeItemIds.balanceByWallet).width);
    expect(rectOf(HomeItemIds.balanceByWallet).top, greaterThan(hot.top));
    await _close(tester);
  });

  testWidgets(
    'an added built-in widget keeps its title, status and preview on one line with text capped at the tile scale',
    (tester) async {
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _openWidgetsTab(
        tester,
        fake: false,
        size: const Size(320, 6000),
        widgetDefinitions: [builtinHomeWidgets().singleWhere((definition) => definition.id == HomeItemIds.fiatValues)],
      );
      final viewModel = tester.element(find.byType(HomeEditScreen)).read<HomeViewModel>();
      final definition = viewModel.registry.byId(HomeItemIds.fiatValues)!;
      final add = find.byKey(const ValueKey('home-edit-add-${HomeItemIds.fiatValues}'));
      final name = find.byKey(const ValueKey('home-edit-widget-name-${HomeItemIds.fiatValues}'));
      final added = find.byKey(const ValueKey('home-edit-added-${HomeItemIds.fiatValues}'));
      final remove = find.byKey(const ValueKey('home-edit-remove-${HomeItemIds.fiatValues}'));

      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const Key('widget-configure-submit')), findsOneWidget);
      for (final fiat in [FiatCode.USD, FiatCode.JPY, FiatCode.EUR]) {
        await tester.tap(find.byKey(ValueKey('widget-configure-fiat-${fiat.code}')));
        await tester.pump();
      }
      await tester.tap(find.byKey(const Key('widget-configure-submit')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(viewModel.isOnHome(definition), isTrue);
      expect(viewModel.itemOf(definition)!.configuration['fiats'], ['KRW']);

      for (final scale in [1.3, 2.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.ensureVisible(remove);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        final title = tester.widget<Text>(name);
        final status = tester.widget<Text>(added);
        final titleParagraph = tester.renderObject<RenderParagraph>(name);
        final statusParagraph = tester.renderObject<RenderParagraph>(added);
        final footerRect = tester.getRect(remove).expandToInclude(tester.getRect(added));
        final cardRect = tester.getRect(find.byKey(const ValueKey('home-edit-widget-${HomeItemIds.fiatValues}')));

        expect(title.style!.fontSize, CoconutTypography.body2_14.fontSize);
        expect(title.style!.fontFamily, CoconutTypography.body2_14.fontFamily);
        expect(status.style!.fontSize, CoconutTypography.body3_12.fontSize);
        expect(status.style!.fontFamily, CoconutTypography.body3_12.fontFamily);
        // 고정 크기 타일과 그 이름 줄은 시스템 글자 배율을 kHomeTileMaxTextScale에서 멈춘다.
        final tileScale = math.min(scale, kHomeTileMaxTextScale);
        expect(titleParagraph.textScaler.scale(14), closeTo(14 * tileScale, 0.01));
        expect(statusParagraph.textScaler.scale(12), closeTo(12 * tileScale, 0.01));
        final previewText = find.descendant(
          of: find.byKey(const ValueKey('home-edit-widget-shadow-${HomeItemIds.fiatValues}')),
          matching: find.byType(Text),
        );
        expect(
          tester.renderObject<RenderParagraph>(previewText.first).textScaler.scale(10),
          closeTo(10 * tileScale, 0.01),
        );
        expect(titleParagraph.text.toPlainText(), TextUtils.preventLineBreakInsideWords(definition.displayName()));
        expect(titleParagraph.didExceedMaxLines, isFalse);
        expect(statusParagraph.didExceedMaxLines, isFalse);
        expect(footerRect.left, greaterThanOrEqualTo(tester.getRect(name).right));
        expect(tester.getCenter(remove).dy, closeTo(tester.getCenter(name).dy, 0.5));
        expect(tester.getCenter(added).dy, closeTo(tester.getCenter(name).dy, 0.5));
        expect(footerRect.left, greaterThanOrEqualTo(cardRect.left));
        expect(footerRect.right, lessThanOrEqualTo(cardRect.right));
        expect(tester.getSize(remove).shortestSide, greaterThanOrEqualTo(48));
        if (scale == 2) {
          expect(
            titleParagraph
                .getBoxesForSelection(
                  TextSelection(baseOffset: 0, extentOffset: titleParagraph.text.toPlainText().length),
                )
                .length,
            greaterThan(1),
            reason: 'the narrow catalog wraps the complete title instead of shrinking it',
          );
        }
        expect(tester.takeException(), isNull, reason: 'scale $scale');
      }
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(remove);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(viewModel.isOnHome(definition), isFalse);
      expect(added, findsNothing);
      expect(add, findsOneWidget);
      expect(tester.takeException(), isNull);
      await _close(tester);
    },
  );

  for (final preset in builtinHomePresets()) {
    testWidgets('the ${preset.id} preset preview renders the real home grid', (tester) async {
      await _openWidgetsTab(tester, fake: false, screen: (_) => HomePresetPreviewScreen(preset: preset));

      expect(tester.takeException(), isNull);
      expect(find.text(preset.name()), findsOneWidget);
      expect(find.byKey(const Key('home-preset-preview-apply')), findsOneWidget);
      final button = tester.widget<FixedBottomButton>(find.byType(FixedBottomButton));
      expect(button.showSurroundings, isTrue);
      expect(
        button.surroundingsColor,
        tester.element(find.byType(HomePresetPreviewScreen)).coconutColors.homeBackground,
      );

      await tester.drag(find.byKey(const Key('home-preset-preview-scroll')), const Offset(0, -5000));
      await tester.pumpAndSettle();
      final lastItemBottom = tester.getRect(find.byType(HomeItemsView)).bottom;
      final buttonTop = tester.getRect(find.byKey(const Key('home-preset-preview-apply'))).top;
      expect(lastItemBottom, lessThanOrEqualTo(buttonTop));
      await _close(tester);
    });
  }

  testWidgets('a pulled-down preset preview stays put while widget data refreshes', (tester) async {
    await _openWidgetsTab(
      tester,
      fake: false,
      size: const Size(400, 800),
      platform: TargetPlatform.iOS,
      screen: (_) => HomePresetPreviewScreen(preset: builtinHomePresets().first),
    );
    final scroll = find.byKey(const Key('home-preset-preview-scroll'));
    final position =
        tester.state<ScrollableState>(find.descendant(of: scroll, matching: find.byType(Scrollable)).first).position;

    final gesture = await tester.startGesture(tester.getCenter(scroll));
    await gesture.moveBy(const Offset(0, 40));
    await gesture.moveBy(const Offset(0, 200));
    await tester.pump();
    final pulled = position.pixels;
    expect(pulled, lessThan(-50));

    // Price ticks refresh the widgets several times a second while the finger holds the bounce.
    _widgetsViewModel!.refresh();
    await tester.pump();
    expect(position.pixels, pulled);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(position.pixels, 0);
    await _close(tester);
  });

  testWidgets('default preset cards align and transaction rows own their horizontal padding', (tester) async {
    final preset = builtinHomePresets().first;
    await _openWidgetsTab(tester, fake: false, screen: (_) => HomePresetPreviewScreen(preset: preset));

    final price = tester.getRect(find.byKey(const ValueKey('home-item-preset-default-1')));
    final utxo = tester.getRect(find.byKey(const ValueKey('home-item-preset-default-2')));
    expect(price.top, utxo.top);
    expect(price.bottom, utxo.bottom);
    final transactionCards =
        tester
            .widgetList<HomeWidgetCard>(
              find.descendant(of: find.byType(RecentTransactionsView), matching: find.byType(HomeWidgetCard)),
            )
            .toSet();
    expect(transactionCards, isNotEmpty);
    for (final card in tester.widgetList<HomeWidgetCard>(find.byType(HomeWidgetCard))) {
      expect(
        card.padding,
        transactionCards.contains(card) ? const EdgeInsets.symmetric(vertical: 8) : const EdgeInsets.all(16),
      );
    }
    await _close(tester);
  });

  group('widget settings', () {
    HomeViewModel homeViewModelOf(WidgetTester tester) =>
        tester.element(find.byType(HomeEditScreen)).read<HomeViewModel>();

    Future<void> tapKey(WidgetTester tester, Key key) async {
      await tester.ensureVisible(find.byKey(key));
      await tester.tap(find.byKey(key));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
    }

    testWidgets('a balance widget asks for its settings before it is added', (tester) async {
      await _openWidgetsTab(tester, fake: false);
      await tapKey(tester, const ValueKey('home-edit-add-${HomeItemIds.bitcoinBalanceByFiat}'));

      expect(find.text(t.home_edit.configure_widget), findsOneWidget);
      final sheet = tester.widget<BottomSheet>(find.byType(BottomSheet).last);
      expect(sheet.shape, const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))));
      expect(sheet.clipBehavior, Clip.antiAlias);
      expect(find.text(t.home_edit.configure_widget_description_add), findsOneWidget);
      expect(find.byKey(const ValueKey('widget-configure-fiat-KRW')), findsOneWidget);
      expect(find.byKey(const ValueKey('widget-configure-fiat-AED')), findsNothing);
      expect(find.byKey(const Key('widget-configure-fake-balance')), findsOneWidget);
      expect(homeViewModelOf(tester).configuration.items, isEmpty);

      await tapKey(tester, const ValueKey('widget-configure-fiat-USD'));
      await tapKey(tester, const ValueKey('widget-configure-wallet-2'));
      await tapKey(tester, const Key('widget-configure-submit'));

      final item =
          homeViewModelOf(tester).itemOf(homeViewModelOf(tester).registry.byId(HomeItemIds.bitcoinBalanceByFiat)!)!;
      expect(item.configuration, {
        'walletIds': [2],
        'fiats': ['KRW', 'JPY', 'EUR'],
      });
      expect(find.text(t.home_edit.configure_widget), findsNothing);
      await _close(tester);
    });

    testWidgets('fake balance input scrolls to the bottom when the keyboard opens', (tester) async {
      await _openWidgetsTab(tester, fake: false, size: const Size(400, 800));
      await tapKey(tester, const ValueKey('home-edit-add-${HomeItemIds.bitcoinBalanceByFiat}'));
      await tapKey(tester, const Key('widget-configure-fake-balance'));

      final input = find.byKey(const Key('widget-configure-fake-balance-input'));
      await tester.ensureVisible(input);
      await tester.tap(input);
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final scrollView = find.descendant(
        of: find.byType(HomeConfigureSheetLayout),
        matching: find.byType(SingleChildScrollView),
      );
      final scrollController = tester.widget<SingleChildScrollView>(scrollView.first).controller!;
      expect(scrollController.position.pixels, closeTo(scrollController.position.maxScrollExtent, 0.1));
      expect(tester.getBottomLeft(input).dy, lessThan(480));
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('fiat price trend offers only one week and one month, activity offers all four', (tester) async {
      await _openWidgetsTab(tester, fake: false);
      await tapKey(tester, const ValueKey('home-edit-add-${HomeItemIds.fiatPriceTrend}'));
      expect(find.byKey(const ValueKey('widget-configure-period-month')), findsOneWidget);
      expect(find.byKey(const ValueKey('widget-configure-period-threeMonths')), findsNothing);
      expect(find.byKey(const ValueKey('widget-configure-period-year')), findsNothing);
      Navigator.of(tester.element(find.byKey(const Key('widget-configure-submit')))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      await tapKey(tester, const ValueKey('home-edit-add-${HomeItemIds.transactionActivity}'));
      await tapKey(tester, const ValueKey('widget-configure-period-year'));
      await tapKey(tester, const Key('widget-configure-submit'));
      expect(homeViewModelOf(tester).configuration.items.single.configuration['period'], 'year');
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('fiat price trend shows the period used for its rate', (tester) async {
      await _openWidgetsTab(tester, fake: false);
      await tester.pump(const Duration(milliseconds: 300));
      FiatPriceTrendView trend() => tester.widget<FiatPriceTrendView>(find.byType(FiatPriceTrendView).first);

      expect(trend().pairLabel, 'KRW · ${t.home_edit.periods.week}');
      final pairLabel = find.descendant(
        of: find.byType(FiatPriceTrendView).first,
        matching: find.text('KRW · ${t.home_edit.periods.week}'),
      );
      expect(tester.widget<Text>(pairLabel).style?.fontFamily, 'Pretendard');
      await tapKey(tester, const ValueKey('home-edit-add-${HomeItemIds.fiatPriceTrend}'));
      await tapKey(tester, const ValueKey('widget-configure-period-month'));
      await tapKey(tester, const Key('widget-configure-submit'));
      expect(trend().pairLabel, 'KRW · ${t.home_edit.periods.month}');
      await _close(tester);
    });

    testWidgets('closing the settings sheet adds nothing', (tester) async {
      await _openWidgetsTab(tester, fake: false);
      await tapKey(tester, const ValueKey('home-edit-add-${HomeItemIds.bitcoinBalanceTrend}'));
      expect(find.byKey(const ValueKey('widget-configure-period-month')), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const Key('widget-configure-submit')))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(homeViewModelOf(tester).configuration.items, isEmpty);
      await _close(tester);
    });

    testWidgets('every widget with settings opens its sheet on +', (tester) async {
      await _openWidgetsTab(tester, fake: false);
      for (final definition in builtinHomeWidgets()) {
        expect(definition.needsConfigureBeforeAdd, !definition.settings.isEmpty, reason: definition.id);
      }

      await tapKey(tester, const ValueKey('home-edit-add-${HomeItemIds.utxoStatus}'));
      expect(find.text(t.home_edit.configure_widget), findsOneWidget);
      expect(homeViewModelOf(tester).configuration.items, isEmpty);
      await tapKey(tester, const Key('widget-configure-submit'));
      expect(homeViewModelOf(tester).configuration.items.single.definitionId, HomeItemIds.utxoStatus);

      await _close(tester);
    });

    testWidgets('adding a wallet stack asks for 4×2 or 2×2 with a preview of the chosen size', (tester) async {
      await _openWidgetsTab(tester, fake: false);
      await tapKey(tester, const ValueKey('home-edit-add-${HomeItemIds.hotWalletStack}'));

      expect(find.byKey(const ValueKey('widget-configure-size-4x2')), findsOneWidget);
      final widePreview = tester.getRect(find.byKey(const ValueKey('widget-configure-preview-4x2')));
      await tapKey(tester, const ValueKey('widget-configure-size-2x2'));
      final smallPreview = tester.getRect(find.byKey(const ValueKey('widget-configure-preview-2x2')));
      expect(smallPreview.width, lessThan(widePreview.width));
      expect(smallPreview.height, closeTo(widePreview.height, 0.5));

      await tapKey(tester, const Key('widget-configure-submit'));
      final item = homeViewModelOf(tester).configuration.items.single;
      expect(item.definitionId, HomeItemIds.hotWalletStack);
      expect(item.span, HomeSpan.small);
      await _close(tester);
    });

    testWidgets('tapping an added widget opens its saved settings and saves changes', (tester) async {
      await _openWidgetsTab(tester, fake: false);
      final viewModel = homeViewModelOf(tester);
      viewModel.addItem(
        viewModel.registry.byId(HomeItemIds.utxoStatus)!,
        configuration: const {
          'walletIds': [1],
        },
      );
      await tester.pump();

      await tapKey(tester, const ValueKey('home-edit-widget-tap-${HomeItemIds.utxoStatus}'));
      expect(find.text(t.home_edit.save_changes), findsOneWidget);
      expect(find.byKey(const ValueKey('widget-configure-fiat-KRW')), findsNothing);
      expect(find.byKey(const Key('widget-configure-fake-balance')), findsNothing);

      await tapKey(tester, const Key('widget-configure-all-wallets'));
      await tapKey(tester, const Key('widget-configure-submit'));
      expect(viewModel.configuration.items.single.configuration, isEmpty);
      await _close(tester);
    });

    testWidgets('fiat values offers every currency and displays the first four', (tester) async {
      await _openWidgetsTab(tester, fake: false);
      await tapKey(tester, const ValueKey('home-edit-add-${HomeItemIds.fiatValues}'));

      expect(find.byKey(const Key('widget-configure-all-wallets')), findsNothing);
      expect(find.byKey(const Key('widget-configure-fake-balance')), findsNothing);
      expect(find.text(t.home_edit.currencies_limit(count: 3)), findsNothing);
      expect(find.byKey(const ValueKey('widget-configure-fiat-AED')), findsNothing);
      await tapKey(tester, const Key('widget-configure-fiat-toggle'));
      for (final fiat in FiatCode.values) {
        expect(find.byKey(ValueKey('widget-configure-fiat-${fiat.code}')), findsOneWidget);
      }
      await tapKey(tester, const Key('widget-configure-submit'));
      expect(homeViewModelOf(tester).configuration.items.single.configuration, {
        'fiats': ['KRW', 'USD', 'JPY', 'EUR'],
      });
      expect(tester.widget<FiatValuesView>(find.byType(FiatValuesView).first).rows.map((row) => row.fiat), [
        FiatCode.KRW,
        FiatCode.USD,
        FiatCode.JPY,
        FiatCode.EUR,
      ]);
      await _close(tester);
    });

    testWidgets('the bitcoin balance trend draws the small view at 2×2 and the change view at 4×2', (tester) async {
      await _openWidgetsTab(tester, fake: false);
      final viewModel = homeViewModelOf(tester);
      final definition = viewModel.registry.byId(HomeItemIds.bitcoinBalanceTrend)!;
      expect(definition.supportedSpans, [HomeSpan.small, HomeSpan.wide]);
      expect(definition.settings.sizes, [HomeSpan.wide, HomeSpan.small]);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('home-edit-widget-${HomeItemIds.bitcoinBalanceTrend}')),
          matching: find.byType(BalanceChangeOverTimeView),
        ),
        findsOneWidget,
      );
      await tapKey(tester, const ValueKey('home-edit-add-${HomeItemIds.bitcoinBalanceTrend}'));
      await tapKey(tester, const ValueKey('widget-configure-size-2x2'));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('widget-configure-preview-2x2')),
          matching: find.byType(BitcoinBalanceTrendView),
        ),
        findsOneWidget,
      );
      await tapKey(tester, const Key('widget-configure-submit'));
      expect(viewModel.configuration.items.single.span, HomeSpan.small);
      await _close(tester);
    });

    testWidgets('month-long trend widgets render with sampled day labels', (tester) async {
      await _openWidgetsTab(tester, fake: false);
      final viewModel = homeViewModelOf(tester);
      for (final id in [HomeItemIds.bitcoinBalanceTrend, HomeItemIds.fiatPriceTrend]) {
        viewModel.addItem(
          viewModel.registry.byId(id)!,
          configuration: const {
            'period': 'month',
            'fiats': ['USD'],
          },
          span: HomeSpan.wide,
        );
      }
      await tester.pump();
      expect(tester.takeException(), isNull);
      final labels = find.descendant(
        of: find.byKey(const ValueKey('home-edit-widget-${HomeItemIds.bitcoinBalanceTrend}')),
        matching: find.byWidgetPredicate((widget) => widget is Text && RegExp(r'\d').hasMatch(widget.data ?? '')),
      );
      expect(labels, findsWidgets);
      await _close(tester);
    });
  });

  test('a transaction that arrives after the first lookup shows up once the node reports a wallet update', () {
    final now = DateTime.now();
    final transactions = <TransactionRecord>[];
    final updates = ValueNotifier(0);
    final viewModel = HomeWidgetsViewModel(
      walletProvider: _Wallets([WalletMock.createSingleSigWalletItem(id: 1)], transactions),
      preferenceProvider: _Preferences(),
      priceProvider: _Prices(),
      targetSatsOf: (_) => null,
      historicalPriceService: _History(),
      walletUpdates: updates,
    );
    addTearDown(viewModel.dispose);

    expect(viewModel.recentTransactions(), isEmpty);
    transactions.add(
      TransactionRecord(
        'c',
        now.subtract(const Duration(minutes: 5)),
        1,
        TransactionType.received,
        null,
        3000,
        0,
        const [],
        const [],
        0,
        now,
      ),
    );
    expect(viewModel.recentTransactions(), isEmpty);
    updates.value++;
    expect(viewModel.recentTransactions().single.amount, 3000);
  });

  test('recent transactions merge every wallet, keep pending ones first, and stop at the limit', () {
    final now = DateTime.now();
    TransactionRecord tx(String hash, Duration ago, int blockHeight) => TransactionRecord(
      hash,
      now.subtract(ago),
      blockHeight,
      TransactionType.received,
      null,
      1000,
      0,
      const [],
      const [],
      0,
      now,
    );
    final transactions = [
      for (var i = 0; i < 8; i++) tx('c$i', Duration(days: 40 + i), 100),
      tx('p', const Duration(days: 50), 0),
    ];
    final viewModel = HomeWidgetsViewModel(
      walletProvider: _Wallets([
        WalletMock.createSingleSigWalletItem(id: 1),
        WalletMock.createSingleSigWalletItem(id: 2),
      ], transactions),
      preferenceProvider: _Preferences(),
      priceProvider: _Prices(),
      targetSatsOf: (_) => null,
      historicalPriceService: _History(),
    );
    addTearDown(viewModel.dispose);

    final recent = viewModel.recentTransactions();
    expect(recent.length, HomeWidgetsViewModel.recentTransactionLimit);
    expect(recent.take(2).map((tx) => tx.status), everyElement(TransactionStatus.receiving));
    expect(recent.take(2).map((tx) => tx.walletId).toSet(), {1, 2});
    expect(now.difference(recent[2].time).inDays, 40);
  });

  test('insights view model guards pending saves and preview instances do not persist', () async {
    HomeWidgetsViewModel data() => HomeWidgetsViewModel(
      walletProvider: _Wallets([
        WalletMock.createSingleSigWalletItem(id: 1),
        WalletMock.createSingleSigWalletItem(id: 2),
      ], const []),
      preferenceProvider: _Preferences(),
      priceProvider: _Prices(),
      targetSatsOf: (_) => null,
      historicalPriceService: _History(),
    );
    final repository = _SelectionPreferences();
    final model = HodlInsightsViewModel(data(), walletIds: [2], selectionRepository: repository);
    expect(model.walletIds, [1]);
    final pending = model.saveWalletSelection([2]);
    expect(model.isSavingWalletSelection, isTrue);
    expect(model.walletIds, [1]);
    expect(await model.saveWalletSelection(null), isFalse);
    repository.gate.complete();
    expect(await pending, isTrue);
    expect(model.isSavingWalletSelection, isFalse);
    expect(model.walletIds, [2]);
    expect(repository.writes, [
      [2],
    ]);
    model.dispose();
    final preview = HodlInsightsViewModel(data(), walletIds: [1]);
    expect(await preview.saveWalletSelection([2]), isFalse);
    expect(preview.walletIds, [1]);
    expect(repository.writes, [
      [2],
    ]);
    preview.dispose();
  });

  test('automatic pruning queued during a save does not overwrite the newer manual selection', () async {
    final wallets = _Wallets([
      WalletMock.createSingleSigWalletItem(id: 1),
      WalletMock.createSingleSigWalletItem(id: 2),
    ], const []);
    final data = HomeWidgetsViewModel(
      walletProvider: wallets,
      preferenceProvider: _Preferences(),
      priceProvider: _Prices(),
      targetSatsOf: (_) => null,
      historicalPriceService: _History(),
    );
    final repository = _SelectionPreferences();
    final model = HodlInsightsViewModel(data, selectionRepository: repository);
    addTearDown(model.dispose);
    final save = model.saveWalletSelection([2]);
    await Future<void>.delayed(Duration.zero);
    wallets.wallets.removeWhere((wallet) => wallet.id == 1);
    data.refresh();
    expect(model.walletIds, isNull);
    repository.gate.complete();
    expect(await save, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(model.walletIds, [2]);
    expect(repository.writes, [
      [2],
    ]);
  });

  test('after explicit save, deleted wallets are pruned and persisted in the same insights instance', () async {
    final wallets = _Wallets([
      WalletMock.createSingleSigWalletItem(id: 1),
      WalletMock.createSingleSigWalletItem(id: 2),
    ], const []);
    final data = HomeWidgetsViewModel(
      walletProvider: wallets,
      preferenceProvider: _Preferences(),
      priceProvider: _Prices(),
      targetSatsOf: (_) => null,
      historicalPriceService: _History(),
    );
    final repository = _SelectionPreferences()..saved = false;
    final model = HodlInsightsViewModel(data, walletIds: [1, 2], selectionRepository: repository);
    addTearDown(model.dispose);
    expect(repository.writes, isEmpty);
    repository.gate.complete();
    expect(await model.saveWalletSelection([1]), isTrue);
    wallets.wallets.removeWhere((wallet) => wallet.id == 1);
    data.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(model.walletIds, isNull);
    expect(repository.writes, [
      [1],
      null,
    ]);
  });

  test('insights does not prune saved wallets before wallet loading completes', () {
    final wallets = _Wallets([], [], loadState: WalletLoadState.loadingFromDB);
    final data = HomeWidgetsViewModel(
      walletProvider: wallets,
      preferenceProvider: _Preferences(),
      priceProvider: _Prices(),
      targetSatsOf: (_) => null,
      historicalPriceService: _History(),
    );
    final changes = <List<int>?>[];
    final model = HodlInsightsViewModel(data, walletIds: [7], onWalletSelectionPruned: changes.add);
    addTearDown(() {
      model.dispose();
      data.dispose();
    });
    expect(model.walletIds, [7]);
    expect(changes, isEmpty);
    wallets.wallets.add(WalletMock.createSingleSigWalletItem(id: 7));
    wallets.loadState = WalletLoadState.loadCompleted;
    wallets.walletItemListNotifier.value = List.of(wallets.wallets);
    expect(model.walletIds, [7]);
    expect(changes, isEmpty);
  });

  test('fake balance changes home widgets only; the insights copy keeps real balances', () {
    final home = HomeWidgetsViewModel(
      walletProvider: _Wallets([WalletMock.createSingleSigWalletItem(id: 1)], const []),
      preferenceProvider: _Preferences(isFakeBalanceActive: true),
      priceProvider: _Prices(),
      targetSatsOf: (_) => null,
      historicalPriceService: _History(),
    );
    final insights = home.withoutFakeBalance();
    addTearDown(home.dispose);
    addTearDown(insights.dispose);

    expect(home.balanceOf(1), 12345678);
    expect(insights.isFakeBalance, isFalse);
    expect(insights.balanceOf(1), 10000000);
  });

  group('hodl insights', () {
    Widget insights(HomeViewModel _) => ChangeNotifierProvider(
      create: (_) => HodlInsightsViewModel(_widgetsViewModel!),
      child: const HodlInsightsScreen(),
    );

    for (final fake in [false, true]) {
      testWidgets('every section renders for every period (fake balance: $fake)', (tester) async {
        await _openWidgetsTab(tester, fake: fake, screen: insights);
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('balance-by-wallet-entry-1')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('hodl-insights-activity')),
            matching: find.byWidgetPredicate((w) => w is Text && (w.data ?? '').contains('~')),
          ),
          findsNothing,
        );
        expect(
          find.descendant(of: find.byKey(const Key('hodl-insights-activity')), matching: find.byType(HomeWidgetCard)),
          findsNothing,
        );
        expect(find.byKey(const Key('transaction-activity-summary')), findsOneWidget);
        for (final key in [
          'hodl-insights-balance',
          'hodl-insights-balance-chart',
          'hodl-insights-goal',
          'hodl-insights-utxo',
          'hodl-insights-activity',
        ]) {
          expect(find.byKey(Key(key)), findsOneWidget, reason: key);
        }
        for (final period in HomeWidgetPeriod.values) {
          await tester.tap(
            find.descendant(
              of: find.byKey(const Key('hodl-insights-balance-periods')),
              matching: find.byKey(ValueKey('hodl-insights-period-${period.name}')),
            ),
          );
          await tester.tap(
            find.descendant(
              of: find.byKey(const Key('hodl-insights-activity-periods')),
              matching: find.byKey(ValueKey('hodl-insights-period-${period.name}')),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull, reason: period.name);
        }
        await _close(tester);
      });
    }

    testWidgets('fits a narrow phone without overflow', (tester) async {
      await _openWidgetsTab(tester, fake: false, screen: insights);
      tester.view.physicalSize = const Size(360, 4000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      for (var i = 0; i < 4; i++) {
        final label = tester.getRect(
          find.descendant(of: find.byKey(ValueKey('hodl-insights-utxo-label-$i')), matching: find.byType(Text)),
        );
        final count = tester.getRect(
          find.descendant(of: find.byKey(ValueKey('hodl-insights-utxo-count-$i')), matching: find.byType(Text)),
        );
        expect(count.left - label.right, greaterThanOrEqualTo(8), reason: 'row $i');
      }
      await _close(tester);
    });

    testWidgets('UTXO rows show count with percentage followed by amount', (tester) async {
      await _openWidgetsTab(tester, fake: false, screen: insights);
      await tester.pump(const Duration(milliseconds: 700));

      expect(find.byKey(const Key('hodl-insights-utxo-ranges-unit')), findsOneWidget);
      expect(find.text(t.hodl_insights.utxo_ranges_unit), findsOneWidget);
      for (var i = 0; i < 4; i++) {
        final texts =
            tester
                .widgetList<Text>(
                  find.descendant(of: find.byKey(ValueKey('hodl-insights-utxo-row-$i')), matching: find.byType(Text)),
                )
                .toList();
        expect(texts, hasLength(3));
        expect(texts[0].data, UtxoStatusView.bucketLabels[i]);
        expect(texts[1].data, matches(RegExp(r'^\d+ \(\d+\.\d%\)$')));
        expect(texts[1].style?.fontFamily, 'Pretendard');
        expect(texts[2].data, isNotEmpty);
      }
      await _close(tester);
    });

    testWidgets('the balance rows line up on their baselines with equal gaps and a regular label', (tester) async {
      await _openWidgetsTab(tester, fake: false, screen: insights);
      await tester.pump(const Duration(milliseconds: 300));
      double baseline(String key) {
        final box = tester.renderObject<RenderBox>(find.byKey(Key(key)));
        RenderObject.debugCheckingIntrinsics = true;
        try {
          return box.localToGlobal(Offset.zero).dy + box.getDistanceToBaseline(TextBaseline.alphabetic)!;
        } finally {
          RenderObject.debugCheckingIntrinsics = false;
        }
      }

      expect(baseline('hodl-insights-balance'), closeTo(baseline('hodl-insights-balance-rate'), 0.5));
      expect(baseline('hodl-insights-balance-fiat'), closeTo(baseline('hodl-insights-balance-delta'), 0.5));

      final label = tester.getRect(find.byKey(const Key('hodl-insights-total-label')));
      final amount = tester.getRect(find.byKey(const Key('hodl-insights-balance')));
      final fiat = tester.getRect(find.byKey(const Key('hodl-insights-balance-fiat')));
      expect(amount.top - label.bottom, closeTo(fiat.top - amount.bottom, 1));

      final labelText = tester.widget<Text>(find.byKey(const Key('hodl-insights-total-label')));
      expect(labelText.style!.fontWeight, FontWeight.w400);
      expect(MediaQuery.of(tester.element(find.byKey(const Key('hodl-insights-total-label')))).boldText, isFalse);
      await _close(tester);
    });

    for (final unit in BitcoinUnit.values) {
      testWidgets('the whole balance fits on a narrow phone in ${unit.name}', (tester) async {
        await _openWidgetsTab(tester, fake: false, screen: insights, unit: unit);
        tester.view.physicalSize = const Size(320, 4000);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final paragraph = tester.renderObject<RenderParagraph>(find.byKey(const Key('hodl-insights-balance')));
        RenderObject.debugCheckingIntrinsics = true;
        final needed = paragraph.getMaxIntrinsicWidth(double.infinity);
        RenderObject.debugCheckingIntrinsics = false;
        expect(needed, lessThanOrEqualTo(paragraph.size.width + 0.5));
        expect(tester.takeException(), isNull);
        await _close(tester);
      });
    }

    for (final variant in CoconutThemeVariant.values) {
      testWidgets('$variant widget entry centers and highlights the target with the themed foreground', (tester) async {
        await _openWidgetsTab(
          tester,
          fake: false,
          variant: variant,
          screen:
              (_) => ChangeNotifierProvider(
                create: (_) => HodlInsightsViewModel(_widgetsViewModel!, initialSection: HodlInsightsSection.utxo),
                child: const HodlInsightsScreen(),
              ),
          size: const Size(400, 800),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 50));

        final list = tester.getRect(find.byKey(const Key('hodl-insights-list')));
        final utxo = tester.getRect(find.byKey(const Key('hodl-insights-utxo')));
        final position =
            tester
                .state<ScrollableState>(
                  find.descendant(of: find.byKey(const Key('hodl-insights-list')), matching: find.byType(Scrollable)),
                )
                .position;
        expect(position.pixels, greaterThan(0));
        final section =
            tester
                .element(find.byKey(const ValueKey('hodl-insights-highlight-utxo')))
                .findAncestorWidgetOfExactType<Column>()!;
        expect((tester.getRect(find.byWidget(section)).center.dy - list.center.dy).abs(), lessThan(10));
        expect(utxo.bottom, lessThanOrEqualTo(list.bottom));

        Color overlay() =>
            (tester
                        .widget<DecoratedBox>(
                          find
                              .descendant(
                                of: find.byKey(const ValueKey('hodl-insights-highlight-utxo')),
                                matching: find.byType(DecoratedBox),
                              )
                              .first,
                        )
                        .decoration
                    as BoxDecoration)
                .color!;
        final highlight = find.byKey(const ValueKey('hodl-insights-highlight-utxo'));
        final color = tester.element(highlight).coconutColors.primaryText;
        expect(overlay().a, greaterThan(0));
        expect(overlay().withValues(alpha: 1), color);
        final decoration =
            tester
                    .widget<DecoratedBox>(find.descendant(of: highlight, matching: find.byType(DecoratedBox)).first)
                    .decoration
                as BoxDecoration;
        expect(decoration.borderRadius, BorderRadius.circular(20));
        await tester.pump(const Duration(milliseconds: 1300));
        expect(overlay().a, 0);
        await _close(tester);
      });
    }

    test('balance, goal, utxo, activity and safety widgets open their screens, others do not', () {
      const opening = {
        HomeItemIds.bitcoinBalanceTrend,
        HomeItemIds.balanceByWallet,
        HomeItemIds.savingsGoal,
        HomeItemIds.utxoStatus,
        HomeItemIds.transactionActivity,
        HomeItemIds.safetyStatus,
      };
      for (final definition in builtinHomeWidgets().whereType<BuiltinHomeWidget>()) {
        expect(definition.onTap != null, opening.contains(definition.id), reason: definition.id);
      }
    });

    testWidgets('with no wallets it introduces the insights and offers to add the first wallet', (tester) async {
      await _openWidgetsTab(tester, fake: false, screen: insights, walletList: const [], size: const Size(390, 844));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const Key('hodl-insights-no-wallets')), findsOneWidget);
      expect(find.text(TextUtils.preventLineBreakInsideWords(t.hodl_insights.empty.title)), findsOneWidget);
      for (final title in [
        t.hodl_insights.empty.balance_title,
        t.hodl_insights.empty.goal_title,
        t.hodl_insights.empty.by_wallet_title,
        t.hodl_insights.empty.utxo_title,
        t.hodl_insights.empty.activity_title,
      ]) {
        expect(find.text(title), findsOneWidget);
      }
      expect(find.byKey(const Key('wallet-onboarding-add')), findsOneWidget);
      expect(find.byKey(const Key('hodl-insights-settings')), findsNothing);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('balance period bars stay continuous with each screen background in every theme', (tester) async {
      const capture = Key('period-bar-match-capture');
      for (final variant in CoconutThemeVariant.values) {
        await _openWidgetsTab(
          tester,
          fake: false,
          screen: insights,
          size: const Size(390, 844),
          variant: variant,
          captureKey: capture,
        );
        await tester.pumpAndSettle();

        Future<void> expectBackgrounds(Finder bar, Color background) async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(capture));
          final image = (await tester.runAsync(() => boundary.toImage(pixelRatio: 1)))!;
          final data = (await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
          final origin = tester.getTopLeft(find.byKey(capture));
          final barRect = tester.getRect(bar).shift(-origin);
          final colors = tester.element(bar).coconutColors;
          Color pixelAt(Offset point) {
            final offset = (point.dy.floor() * image.width + point.dx.floor()) * 4;
            return Color.fromARGB(
              data.getUint8(offset + 3),
              data.getUint8(offset),
              data.getUint8(offset + 1),
              data.getUint8(offset + 2),
            );
          }

          for (final period in HomeWidgetPeriod.values) {
            final chip = find.descendant(
              of: bar,
              matching: find.byKey(ValueKey('hodl-insights-period-${period.name}')),
            );
            final rect = tester.getRect(chip).shift(-origin);
            expect(
              pixelAt(Offset(rect.center.dx, rect.top + 1)),
              period == HomeWidgetPeriod.week ? colors.primaryText : background,
              reason: '${variant.name}: ${period.name} chip uses the screen palette',
            );
            expect(
              pixelAt(Offset(rect.center.dx, barRect.bottom - 1)),
              background,
              reason: '${variant.name}: the bar background stays continuous below every chip',
            );
          }
          image.dispose();
        }

        final totalBar = find.byKey(const Key('hodl-insights-balance-periods'));
        await expectBackgrounds(totalBar, tester.element(totalBar).coconutColors.homeBackground);
        await tester.tap(find.byKey(const Key('hodl-insights-balance-chart')));
        await tester.pumpAndSettle();
        final detailBar = find.descendant(
          of: find.byType(WalletBalanceHistoryScreen),
          matching: find.byType(BalanceHistoryPeriodChips),
        );
        await expectBackgrounds(detailBar, tester.element(detailBar).coconutColors.background);
        expect(tester.takeException(), isNull);
        await _close(tester);
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('insights balance chart morphs between periods and retargets from its current shape', (tester) async {
      await _openWidgetsTab(tester, fake: false, screen: insights, size: const Size(390, 844));
      await tester.pumpAndSettle();
      final chart = find.descendant(
        of: find.byKey(const Key('hodl-insights-balance-chart')),
        matching: find.byType(HomeSparkline),
      );
      List<num> values() => List<num>.of(tester.widget<HomeSparkline>(chart).values);
      final initial = values();
      await tester.tap(find.byKey(const ValueKey('hodl-insights-period-month')).first);
      await tester.pump();
      expect(values(), orderedEquals(initial));
      await tester.pump(const Duration(milliseconds: 200));
      final midway = values();
      expect(midway, isNot(orderedEquals(initial)));
      await tester.tap(find.byKey(const ValueKey('hodl-insights-period-threeMonths')).first);
      await tester.pump();
      expect(values(), orderedEquals(midway), reason: 'a new period continues from the visible intermediate curve');
      await tester.pumpAndSettle();
      final finalShape = values();
      expect(finalShape, isNot(orderedEquals(midway)));
      expect(finalShape.every((value) => value >= 0 && value <= 1), isTrue);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('insights balance chart changes immediately when motion is disabled', (tester) async {
      await _openWidgetsTab(tester, fake: false, screen: insights, disableAnimations: true);
      await tester.pumpAndSettle();
      final chart = find.descendant(
        of: find.byKey(const Key('hodl-insights-balance-chart')),
        matching: find.byType(HomeSparkline),
      );
      final initial = List<num>.of(tester.widget<HomeSparkline>(chart).values);
      await tester.tap(find.byKey(const ValueKey('hodl-insights-period-month')).first);
      await tester.pump();
      final updated = List<num>.of(tester.widget<HomeSparkline>(chart).values);
      expect(updated, isNot(orderedEquals(initial)));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.widget<HomeSparkline>(chart).values, orderedEquals(updated));
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('only the insights balance chart swipes between adjacent periods without opening detail', (
      tester,
    ) async {
      await _openWidgetsTab(tester, fake: false, screen: insights, size: const Size(390, 844));
      await tester.pumpAndSettle();
      final chart = find.byKey(const Key('hodl-insights-balance-chart'));
      HomeWidgetPeriod selected() =>
          tester.widget<BalanceHistoryPeriodChips>(find.byKey(const Key('hodl-insights-balance-periods'))).selected;
      expect(selected(), HomeWidgetPeriod.week);
      await tester.drag(chart, const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(selected(), HomeWidgetPeriod.week);
      for (final period in HomeWidgetPeriod.values.skip(1)) {
        await tester.drag(chart, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(selected(), period);
        expect(find.byType(WalletBalanceHistoryScreen), findsNothing);
      }
      await tester.drag(chart, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(selected(), HomeWidgetPeriod.all);
      for (final period in HomeWidgetPeriod.values.reversed.skip(1)) {
        await tester.drag(chart, const Offset(120, 0));
        await tester.pumpAndSettle();
        expect(selected(), period);
      }
      await tester.tap(chart);
      await tester.pumpAndSettle();
      expect(find.byType(WalletBalanceHistoryScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('balance chart opens Hero detail, preserves period, toggles focus and zooms while focused', (
      tester,
    ) async {
      await _openWidgetsTab(tester, fake: false, screen: insights, dataNow: DateTime(2026, 10, 20, 12));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('hodl-insights-period-month')).first);
      await tester.pump();
      await tester.tap(find.byKey(const Key('hodl-insights-balance-chart')));
      await tester.pumpAndSettle();
      expect(find.byType(WalletBalanceHistoryScreen), findsOneWidget);
      expect(
        tester
            .widget<BalanceHistoryPeriodChips>(
              find.descendant(
                of: find.byType(WalletBalanceHistoryScreen),
                matching: find.byType(BalanceHistoryPeriodChips),
              ),
            )
            .selected,
        HomeWidgetPeriod.month,
      );
      final chart = find.byKey(const Key('balance-history-interactive-chart'));
      final surface = find.byKey(const Key('balance-history-graph-surface'));
      final unfocusedHeight = tester.getSize(surface).height;
      expect(find.byKey(const Key('balance-history-breakdown-header')), findsOneWidget);
      expect(find.byKey(const Key('hodl-insights-balance-readout')), findsNothing);
      await tester.tap(chart);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('hodl-insights-balance-readout')), findsOneWidget);
      expect(tester.getSize(surface).height, closeTo(unfocusedHeight, 0.01));
      final bounds = tester.getRect(chart);
      final one = await tester.startGesture(bounds.center - const Offset(30, 0), pointer: 1);
      final two = await tester.startGesture(bounds.center + const Offset(30, 0), pointer: 2);
      await one.moveBy(const Offset(-30, 0));
      await two.moveBy(const Offset(30, 0));
      await tester.pump();
      await one.moveBy(const Offset(-90, 0));
      await two.moveBy(const Offset(90, 0));
      await tester.pump();
      await one.up();
      await two.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('hodl-insights-balance-readout')), findsOneWidget);
      final zoomedSparkline = find.descendant(
        of: find.byType(WalletBalanceHistoryScreen),
        matching: find.byType(HomeSparkline),
      );
      expect(tester.widget<HomeSparkline>(zoomedSparkline).values.length, greaterThanOrEqualTo(7));
      expect(
        tester
            .widget<BalanceHistoryPeriodChips>(
              find.descendant(
                of: find.byType(WalletBalanceHistoryScreen),
                matching: find.byType(BalanceHistoryPeriodChips),
              ),
            )
            .selected,
        HomeWidgetPeriod.week,
      );
      await tester.tap(chart);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('hodl-insights-balance-readout')), findsNothing);
      final chips = find.descendant(
        of: find.byType(WalletBalanceHistoryScreen),
        matching: find.byType(BalanceHistoryPeriodChips),
      );
      for (final period in HomeWidgetPeriod.values) {
        final chip = find.descendant(of: chips, matching: find.byKey(ValueKey('hodl-insights-period-${period.name}')));
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(tester.widget<BalanceHistoryPeriodChips>(chips).selected, period);
      }
      final latest = tester.getRect(chart);
      await tester.tapAt(Offset(latest.right - 1, latest.center.dy));
      await tester.pumpAndSettle();
      final fixedHeight = tester.getSize(chart).height;
      expect(find.byKey(const Key('balance-history-share-tooltip')), findsOneWidget);
      expect(find.byKey(const Key('balance-history-shares')), findsOneWidget);
      expect(find.byKey(const Key('balance-history-share-pointer')), findsOneWidget);
      expect(tester.getSize(chart).height, closeTo(fixedHeight, 0.01));
      Navigator.of(tester.element(chart)).pop();
      await tester.pumpAndSettle();
      expect(find.byType(WalletBalanceHistoryScreen), findsNothing);
      expect(find.byKey(const Key('hodl-insights-balance-chart')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    for (final throwsOnWrite in [false, true]) {
      testWidgets('failed insights save preserves selection and supports retry: $throwsOnWrite', (tester) async {
        await _openWidgetsTab(
          tester,
          fake: false,
          screen:
              (_) => Builder(
                builder:
                    (context) => TextButton(
                      onPressed: () => HodlInsightsScreen.open(context, walletIds: [1]),
                      child: const Text('open save failure insights'),
                    ),
              ),
        );
        final prefs = SharedPrefsRepository();
        await prefs.setHodlInsightsWalletIds([1]);
        final originalStore = SharedPreferencesStorePlatform.instance;
        final cache = await SharedPreferences.getInstance();
        final store = _FailingInsightsStore({
          for (final key in cache.getKeys()) 'flutter.$key': cache.get(key)!,
        }, throwsOnWrite: throwsOnWrite);
        SharedPreferencesStorePlatform.instance = store;
        addTearDown(() => SharedPreferencesStorePlatform.instance = originalStore);
        await tester.tap(find.text('open save failure insights'));
        await tester.pumpAndSettle();
        final model = tester.element(find.byType(HodlInsightsScreen)).read<HodlInsightsViewModel>();
        await tester.tap(find.byKey(const Key('hodl-insights-settings')));
        await tester.pumpAndSettle();
        for (final id in [2, 1]) {
          final row = find.byKey(ValueKey('widget-configure-wallet-$id'));
          await tester.ensureVisible(row);
          await tester.tap(row);
          await tester.pumpAndSettle();
        }
        final submit = find.byKey(const Key('widget-configure-submit'));
        await tester.ensureVisible(submit);
        await tester.pumpAndSettle();
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(model.walletIds, [1]);
        expect(prefs.getHodlInsightsWalletIds(), [1]);
        expect(find.text(t.errors.storage_write_error), findsOneWidget);
        store.fail = false;
        await tester.pump(const Duration(seconds: 4));
        await tester.tap(find.byKey(const Key('hodl-insights-settings')));
        await tester.pumpAndSettle();
        for (final id in [2, 1]) {
          final row = find.byKey(ValueKey('widget-configure-wallet-$id'));
          await tester.ensureVisible(row);
          await tester.tap(row);
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(submit);
        await tester.pumpAndSettle();
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(model.walletIds, [2]);
        expect(prefs.getHodlInsightsWalletIds(), [2]);
        expect(tester.takeException(), isNull);
        await _close(tester);
      });
    }

    for (final scenario in [
      (encoded: null, ids: [1, 2], expected: [1]),
      (encoded: null, ids: [2], expected: null),
      (encoded: 'broken', ids: [1, 2], expected: [1]),
      (encoded: '42', ids: [1, 2], expected: [1]),
      (encoded: '["invalid"]', ids: [1, 2], expected: [1]),
    ]) {
      testWidgets('entry scope pruning stays local without valid saved selection: $scenario', (tester) async {
        await _openWidgetsTab(
          tester,
          fake: false,
          walletList: [
            for (final id in [1, 3]) WalletMock.createSingleSigWalletItem(id: id),
          ],
          screen:
              (_) => Builder(
                builder:
                    (context) => Column(
                      children: [
                        TextButton(
                          onPressed: () => HodlInsightsScreen.open(context, walletIds: scenario.ids),
                          child: const Text('entry AB'),
                        ),
                        TextButton(
                          onPressed: () => HodlInsightsScreen.open(context, walletIds: [3]),
                          child: const Text('entry C'),
                        ),
                        TextButton(onPressed: () => HodlInsightsScreen.open(context), child: const Text('entry all')),
                      ],
                    ),
              ),
        );
        final prefs = SharedPrefsRepository();
        if (scenario.encoded != null) {
          await (await SharedPreferences.getInstance()).setString(
            SharedPrefKeys.kHodlInsightsWalletIds,
            scenario.encoded!,
          );
        }
        expect(prefs.hasSavedHodlInsightsWalletSelection, isFalse);
        HodlInsightsViewModel model() => tester.element(find.byType(HodlInsightsScreen)).read<HodlInsightsViewModel>();
        for (final entry in [
          (name: 'entry AB', expected: scenario.expected),
          (name: 'entry C', expected: [3]),
          (name: 'entry all', expected: null),
        ]) {
          await tester.tap(find.text(entry.name));
          await tester.pumpAndSettle();
          expect(model().walletIds, entry.expected);
          expect(prefs.getStringOrNull(SharedPrefKeys.kHodlInsightsWalletIds), scenario.encoded);
          Navigator.of(tester.element(find.byType(HodlInsightsScreen))).pop();
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        await _close(tester);
      });
    }

    testWidgets('insights wallet selection persists on reentry and overrides entry scope after saving', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        walletList: [for (var id = 1; id <= 3; id++) WalletMock.createSingleSigWalletItem(id: id)],
        screen:
            (_) => Builder(
              builder:
                  (context) => TextButton(
                    onPressed: () => HodlInsightsScreen.open(context, walletIds: [1, 2]),
                    child: const Text('open persistent insights'),
                  ),
            ),
      );
      Future<void> openInsights() async {
        await tester.tap(find.text('open persistent insights'));
        await tester.pumpAndSettle();
      }

      Future<void> openSettings() async {
        await tester.tap(find.byKey(const Key('hodl-insights-settings')));
        await tester.pumpAndSettle();
      }

      Future<void> submit() async {
        final button = find.byKey(const Key('widget-configure-submit'));
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      Future<void> leaveInsights() async {
        Navigator.of(tester.element(find.byType(HodlInsightsScreen))).pop();
        await tester.pumpAndSettle();
      }

      HodlInsightsViewModel model() => tester.element(find.byType(HodlInsightsScreen)).read<HodlInsightsViewModel>();
      await openInsights();
      expect(model().walletIds, [1, 2]);
      await openSettings();
      for (final id in [3, 1, 2]) {
        final row = find.byKey(ValueKey('widget-configure-wallet-$id'));
        await tester.ensureVisible(row);
        await tester.tap(row);
        await tester.pumpAndSettle();
      }
      await submit();
      expect(model().walletIds, [3]);
      await leaveInsights();
      await openInsights();
      expect(model().walletIds, [3]);
      await openSettings();
      expect(
        tester.widget<HomeConfigureCheckRow>(find.byKey(const ValueKey('widget-configure-wallet-3'))).checked,
        isTrue,
      );
      expect(
        tester.widget<HomeConfigureCheckRow>(find.byKey(const Key('widget-configure-all-wallets'))).checked,
        isFalse,
      );
      // Canceling a change must leave the last saved selection intact.
      await tester.tap(find.byKey(const ValueKey('widget-configure-wallet-1')));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byKey(const Key('widget-configure-all-wallets')))).pop();
      await tester.pumpAndSettle();
      expect(model().walletIds, [3]);
      await openSettings();
      await tester.tap(find.byKey(const Key('widget-configure-all-wallets')));
      await tester.pumpAndSettle();
      await submit();
      await leaveInsights();
      await openInsights();
      expect(model().walletIds, isNull);
      await openSettings();
      expect(
        tester.widget<HomeConfigureCheckRow>(find.byKey(const Key('widget-configure-all-wallets'))).checked,
        isTrue,
      );
      Navigator.of(tester.element(find.byKey(const Key('widget-configure-all-wallets')))).pop();
      await tester.pumpAndSettle();
      await leaveInsights();
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('deleted saved wallets fall back to all wallets and persist selection', (tester) async {
      final wallets = [for (var id = 1; id <= 2; id++) WalletMock.createSingleSigWalletItem(id: id)];
      await _openWidgetsTab(
        tester,
        fake: false,
        walletList: wallets,
        screen:
            (_) => Builder(
              builder:
                  (context) => TextButton(
                    onPressed: () => HodlInsightsScreen.open(context),
                    child: const Text('open pruned insights'),
                  ),
            ),
      );
      final prefs = SharedPrefsRepository();
      await prefs.setHodlInsightsWalletIds([999]);
      await tester.tap(find.text('open pruned insights'));
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(HodlInsightsScreen));
      final model = context.read<HodlInsightsViewModel>();
      expect(model.walletIds, isNull);
      expect(prefs.getHodlInsightsWalletIds(), isNull);
      expect(model.balance, 30000000);
      expect(find.byKey(const Key('hodl-insights-balance')), findsOneWidget);
      await tester.tap(find.byKey(const Key('hodl-insights-settings')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<HomeConfigureCheckRow>(find.byKey(const Key('widget-configure-all-wallets'))).checked,
        isTrue,
      );
      await tester.tap(find.byKey(const ValueKey('widget-configure-wallet-2')));
      await tester.pumpAndSettle();
      final submit = find.byKey(const Key('widget-configure-submit'));
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(model.walletIds, [2]);
      // Deletion while the screen is open also switches to all remaining wallets.
      wallets.removeWhere((wallet) => wallet.id == 2);
      model.data.refresh();
      await tester.pumpAndSettle();
      expect(model.walletIds, isNull);
      expect(prefs.getHodlInsightsWalletIds(), isNull);
      expect(model.balance, 10000000);
      await tester.tap(find.byKey(const Key('hodl-insights-settings')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<HomeConfigureCheckRow>(find.byKey(const Key('widget-configure-all-wallets'))).checked,
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('partial deleted selection preserves remaining wallets and saves cleaned ids', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        screen:
            (_) => Builder(
              builder:
                  (context) => TextButton(
                    onPressed: () => HodlInsightsScreen.open(context),
                    child: const Text('open partially pruned insights'),
                  ),
            ),
      );
      final prefs = SharedPrefsRepository();
      await prefs.setHodlInsightsWalletIds([1, 999]);
      await tester.tap(find.text('open partially pruned insights'));
      await tester.pumpAndSettle();
      final model = tester.element(find.byType(HodlInsightsScreen)).read<HodlInsightsViewModel>();
      expect(model.walletIds, [1]);
      expect(prefs.getHodlInsightsWalletIds(), [1]);
      expect(find.byKey(const Key('hodl-insights-balance')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('balance history preserves multiple selected wallets and their combined balance', (tester) async {
      final now = DateTime(2026, 10, 20, 12);
      await _openWidgetsTab(
        tester,
        fake: false,
        dataNow: now,
        walletList: [for (var id = 1; id <= 3; id++) WalletMock.createSingleSigWalletItem(id: id)],
        screen:
            (_) => Builder(
              builder:
                  (context) => TextButton(
                    onPressed: () => HodlInsightsScreen.open(context, walletIds: [1, 2]),
                    child: const Text('open scoped insights'),
                  ),
            ),
      );
      await tester.tap(find.text('open scoped insights'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('hodl-insights-balance-chart')));
      await tester.pumpAndSettle();
      final history = tester.widget<WalletBalanceHistoryScreen>(find.byType(WalletBalanceHistoryScreen));
      final breakdown = tester.widget<BalanceHistoryWalletBreakdown>(find.byType(BalanceHistoryWalletBreakdown));
      expect(breakdown.slices.map((slice) => slice.wallet.id), [1, 2]);
      expect(breakdown.singleWallet, isFalse);
      expect(find.byKey(const Key('balance-history-shares')), findsOneWidget);
      final chart = find.descendant(of: find.byType(WalletBalanceHistoryScreen), matching: find.byType(HomeSparkline));
      expect(
        tester.widget<HomeSparkline>(chart).values,
        history.viewModel.data.dailyBalances(walletIds: [1, 2], days: HomeWidgetPeriod.week.days, asOf: now),
      );
      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(find.byType(WalletBalanceHistoryScreen))).pop();
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byKey(const Key('hodl-insights-list')))).pop();
      await tester.pumpAndSettle();
      await _close(tester);
    });

    testWidgets('balance history shows all wallets without a wallet chip list', (tester) async {
      await _openWidgetsTab(tester, fake: false, screen: insights);
      await tester.tap(find.byKey(const Key('hodl-insights-balance-chart')));
      await tester.pumpAndSettle();
      final screen = tester.widget<WalletBalanceHistoryScreen>(find.byType(WalletBalanceHistoryScreen));
      expect(find.byKey(const Key('balance-history-wallet-chips')), findsNothing);
      final breakdown = tester.widget<BalanceHistoryWalletBreakdown>(find.byType(BalanceHistoryWalletBreakdown));
      expect(
        breakdown.slices.map((slice) => slice.wallet.id),
        screen.viewModel.data.wallets.map((wallet) => wallet.id),
      );
      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(find.byType(WalletBalanceHistoryScreen))).pop();
      await tester.pumpAndSettle();
      await _close(tester);
    });

    testWidgets('balance history shows its guide after the Hero landing frame', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        screen: insights,
        size: const Size(390, 844),
        gestureGuideDismissed: false,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('hodl-insights-balance-chart')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      final guide = find.byKey(const Key('balance-history-gesture-guide'));
      expect(guide, findsNothing);
      final animation = ModalRoute.of(tester.element(find.byType(WalletBalanceHistoryScreen)))!.animation!;
      for (var frame = 0; frame < 60 && animation.status != AnimationStatus.completed; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        // 전환 중과 Hero 착지 프레임에는 안내를 띄우지 않는다.
        expect(guide, findsNothing);
      }
      expect(animation.status, AnimationStatus.completed);
      await tester.pump();
      expect(guide, findsOneWidget);
      Navigator.of(tester.element(find.byType(WalletBalanceHistoryScreen))).pop();
      await tester.pump();
      expect(animation.status, AnimationStatus.reverse);
      expect(guide, findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
      expect(guide, findsNothing);
      expect(SharedPrefsRepository().getBool(SharedPrefKeys.kBalanceHistoryGestureGuideDismissed), isFalse);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('balance history repeats until X is pressed and then stays dismissed in every mode', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        screen: insights,
        size: const Size(390, 844),
        dataNow: DateTime(2026, 10, 20, 12),
        gestureGuideDismissed: false,
      );
      await tester.pump(const Duration(milliseconds: 300));
      final preview = find.byKey(const Key('hodl-insights-balance-chart'));
      await tester.tap(preview);
      await tester.pumpAndSettle();
      final guide = find.byKey(const Key('balance-history-gesture-guide'));
      final chart = find.byKey(const Key('balance-history-interactive-chart'));
      expect(guide, findsOneWidget);
      final graphSurface = find.byKey(const Key('balance-history-graph-surface'));
      expect(find.descendant(of: graphSurface, matching: guide), findsNothing);
      expect(tester.getRect(guide).bottom, greaterThan(tester.getRect(graphSurface).bottom));
      expect(find.text(t.wallet_balance_history_screen.gesture_guide_pan), findsOneWidget);
      expect(find.text(t.wallet_balance_history_screen.gesture_guide_zoom), findsOneWidget);
      final before =
          tester.widget<BalanceHistoryWalletBreakdown>(find.byType(BalanceHistoryWalletBreakdown)).periodLabel;
      await tester.drag(guide, const Offset(-100, 0));
      await tester.pumpAndSettle();
      expect(
        tester.widget<BalanceHistoryWalletBreakdown>(find.byType(BalanceHistoryWalletBreakdown)).periodLabel,
        before,
      );
      expect(SharedPrefsRepository().getBool(SharedPrefKeys.kBalanceHistoryGestureGuideDismissed), isFalse);
      Navigator.of(tester.element(chart)).pop();
      await tester.pumpAndSettle();
      expect(SharedPrefsRepository().getBool(SharedPrefKeys.kBalanceHistoryGestureGuideDismissed), isFalse);
      await tester.tap(preview);
      await tester.pumpAndSettle();
      expect(guide, findsOneWidget);

      await tester.tap(find.byKey(const Key('balance-history-gesture-guide-dismiss')));
      await tester.pumpAndSettle();
      expect(guide, findsNothing);
      expect(SharedPrefsRepository().getBool(SharedPrefKeys.kBalanceHistoryGestureGuideDismissed), isTrue);
      await tester.tap(chart);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('hodl-insights-balance-readout')), findsOneWidget);
      Navigator.of(tester.element(chart)).pop();
      await tester.pumpAndSettle();
      await tester.tap(preview);
      await tester.pumpAndSettle();
      expect(guide, findsNothing);
      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(chart)).pop();
      await tester.pumpAndSettle();
      await _close(tester);
    });

    testWidgets('balance history panning shows feedback only at the reached edge and clears it on release', (
      tester,
    ) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        screen: insights,
        size: const Size(390, 844),
        dataNow: DateTime(2026, 10, 20, 12),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('hodl-insights-balance-chart')));
      await tester.pumpAndSettle();
      final chart = find.byKey(const Key('balance-history-interactive-chart'));
      final bounds = tester.getRect(chart);
      double feedback() =>
          tester
              .widget<TweenAnimationBuilder<double>>(find.byKey(const Key('balance-history-edge-feedback')))
              .tween
              .end!;
      final latestPeriod =
          tester.widget<BalanceHistoryWalletBreakdown>(find.byType(BalanceHistoryWalletBreakdown)).periodLabel;
      final latest = await tester.startGesture(bounds.center);
      await latest.moveBy(const Offset(-20, 0));
      await tester.pump();
      await latest.moveBy(const Offset(-80, 0));
      await tester.pump(const Duration(milliseconds: 180));
      expect(feedback(), greaterThan(0));
      expect(
        tester.widget<BalanceHistoryWalletBreakdown>(find.byType(BalanceHistoryWalletBreakdown)).periodLabel,
        latestPeriod,
      );
      await latest.up();
      await tester.pumpAndSettle();
      expect(feedback(), 0);
      final oldest = await tester.startGesture(bounds.center);
      await oldest.moveBy(const Offset(20, 0));
      await tester.pump();
      await oldest.moveBy(const Offset(60, 0));
      await tester.pump();
      expect(feedback(), 0);
      await oldest.moveBy(Offset(bounds.width * 100, 0));
      await tester.pump(const Duration(milliseconds: 180));
      expect(feedback(), lessThan(0));
      await oldest.up();
      await tester.pumpAndSettle();
      expect(feedback(), 0);
      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(chart)).pop();
      await tester.pumpAndSettle();
      await _close(tester);
    });

    testWidgets('balance history date focus opens and retargets the wallet share tooltip without resizing the graph', (
      tester,
    ) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        screen: insights,
        size: const Size(390, 844),
        dataNow: DateTime(2026, 10, 20, 12),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('hodl-insights-balance-chart')));
      await tester.pumpAndSettle();
      final chart = find.byKey(const Key('balance-history-interactive-chart'));
      final surface = find.byKey(const Key('balance-history-graph-surface'));
      final size = tester.getSize(surface);
      final before = tester.widget<BalanceHistoryWalletBreakdown>(find.byType(BalanceHistoryWalletBreakdown));
      expect(before.focusedDate, isNull);
      expect(before.periodLabel, contains(' ~ '));
      final bounds = tester.getRect(chart);
      await tester.tapAt(Offset(bounds.right - 1, bounds.center.dy));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('balance-history-share-tooltip')), findsOneWidget);
      final gesture = await tester.startGesture(bounds.center);
      for (final fraction in [0.2, 0.8, 0.4, 0.95]) {
        await gesture.moveTo(Offset(bounds.left + bounds.width * fraction, bounds.center.dy));
        await tester.pump(const Duration(milliseconds: 60));
        final breakdown = tester.widget<BalanceHistoryWalletBreakdown>(find.byType(BalanceHistoryWalletBreakdown));
        expect(breakdown.focusedDate, isNotNull);
        expect(breakdown.periodLabel, isNot(contains(' ~ ')));
        expect(find.byKey(const Key('balance-history-share-tooltip')), findsOneWidget);
        expect(tester.getSize(surface), size);
        expect(tester.takeException(), isNull);
      }
      await gesture.up();
      await tester.pumpAndSettle();
      Navigator.of(tester.element(chart)).pop();
      await tester.pumpAndSettle();
      await _close(tester);
    });

    testWidgets('balance by wallet sits on a fading band with an inverted card; later cards keep their color', (
      tester,
    ) async {
      await _openWidgetsTab(tester, fake: false, screen: insights);
      await tester.pump(const Duration(milliseconds: 300));
      final colors = tester.element(find.byKey(const Key('hodl-insights-list'))).coconutColors;

      final band = find.byKey(const Key('hodl-insights-lower-band'));
      expect(band, findsOneWidget);
      expect(
        find.descendant(of: band, matching: find.byKey(const ValueKey('hodl-insights-highlight-balanceByWallet'))),
        findsOneWidget,
      );
      expect(
        find.descendant(of: band, matching: find.byKey(const ValueKey('hodl-insights-highlight-goal'))),
        findsNothing,
      );
      expect(
        find.descendant(of: band, matching: find.byKey(const ValueKey('hodl-insights-highlight-utxo'))),
        findsNothing,
      );
      final summary = tester.widget<Container>(find.byKey(const Key('transaction-activity-summary')));
      expect((summary.decoration! as BoxDecoration).color, colors.homeSurface);
      await _close(tester);
    });

    testWidgets('balance by wallet, UTXO summary and activity are spaced evenly', (tester) async {
      await _openWidgetsTab(tester, fake: false, screen: insights);
      await tester.pump(const Duration(milliseconds: 300));
      Rect rect(Finder finder) => tester.getRect(finder);

      final first =
          rect(find.text(t.hodl_insights.utxo_summary)).top -
          rect(find.byKey(const ValueKey('hodl-insights-highlight-balanceByWallet'))).bottom;
      final second =
          rect(find.text(t.hodl_insights.transaction_activity)).top -
          rect(find.byKey(const ValueKey('hodl-insights-highlight-utxo'))).bottom;
      expect(first, closeTo(second, 0.5));
      await _close(tester);
    });

    testWidgets('the goal bar, amount, wallet donut and UTXO summary count up from zero when the screen opens', (
      tester,
    ) async {
      await _openWidgetsTab(tester, fake: false, screen: insights);
      await tester.pump();
      double width() => tester.getSize(find.byKey(const Key('goal-progress-fill'))).width;
      String amount() => tester.widget<Text>(find.byKey(const Key('goal-progress-amount'))).data!.split(' / ').first;
      final startAmount = amount();
      expect(tester.widget<BalanceByWalletView>(find.byKey(const Key('hodl-insights-balance-by-wallet'))).reveal, 0);
      expect(find.text(t.hodl_insights.total_utxos(count: 0)), findsOneWidget);

      final start = width();
      await tester.pump(const Duration(milliseconds: 200));
      expect(width(), start, reason: 'waits a moment before filling');
      await tester.pump(const Duration(milliseconds: 600));
      final middle = width();
      final middleAmount = amount();
      await tester.pump(const Duration(seconds: 2));
      final end = width();
      final endAmount = amount();
      double btc(String text) => double.parse(text.replaceAll(RegExp(r'[^0-9.]'), ''));
      expect(btc(startAmount), 0);
      expect(btc(middleAmount), allOf(greaterThan(0), lessThan(btc(endAmount))));

      expect(start, 0);
      expect(start, lessThan(middle));
      expect(
        tester.widget<BalanceByWalletView>(find.byKey(const Key('hodl-insights-balance-by-wallet'))).reveal,
        greaterThan(0),
      );
      expect(middle, lessThan(end));
      expect(find.text(t.hodl_insights.total_utxos(count: 2)), findsOneWidget);
      final segments = find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith('hodl-insights-utxo-segment-'),
      );
      expect(segments, findsWidgets);
      for (var i = 0; i < segments.evaluate().length; i++) {
        expect(tester.getSize(segments.at(i)).height, 12);
      }
      expect(end, greaterThan(0));
      await _close(tester);
    });

    testWidgets('insights activity swipes through periods independently of the balance chart', (tester) async {
      await _openWidgetsTab(tester, fake: false, screen: insights);
      await tester.pumpAndSettle();
      final activity = find.byKey(const Key('hodl-insights-activity'));
      final periods = find.byKey(const Key('hodl-insights-activity-periods'));
      HomeWidgetPeriod selected() => tester.widget<BalanceHistoryPeriodChips>(periods).selected;
      expect(selected(), HomeWidgetPeriod.week);
      await tester.drag(activity, const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(selected(), HomeWidgetPeriod.week);
      for (final period in HomeWidgetPeriod.values.skip(1)) {
        await tester.drag(activity, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(selected(), period);
      }
      await tester.drag(activity, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(selected(), HomeWidgetPeriod.all);
      for (final period in HomeWidgetPeriod.values.reversed.skip(1)) {
        await tester.drag(activity, const Offset(120, 0));
        await tester.pumpAndSettle();
        expect(selected(), period);
      }
      expect(
        tester.widget<BalanceHistoryPeriodChips>(find.byKey(const Key('hodl-insights-balance-periods'))).selected,
        HomeWidgetPeriod.week,
      );
      expect(find.byType(WalletBalanceHistoryScreen), findsNothing);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('Transaction Activity bars, counts and amounts rise from zero after opening', (tester) async {
      await _openWidgetsTab(tester, fake: false, screen: insights);

      final barFinder = find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith('transaction-activity-bar-'),
      );
      double tallestBar() {
        var height = 0.0;
        for (var i = 0; i < barFinder.evaluate().length; i++) {
          height = math.max(height, tester.getSize(barFinder.at(i)).height);
        }
        return height;
      }

      String receivedCount() => tester.widget<Text>(find.byKey(const Key('transaction-activity-count-received'))).data!;
      String receivedAmount() =>
          tester.widget<Text>(find.byKey(const Key('transaction-activity-amount-received'))).data!;

      expect(tallestBar(), 0);
      expect(receivedCount(), '0');
      final startAmount = receivedAmount();

      await tester.pump(const Duration(milliseconds: 200));
      expect(tallestBar(), 0, reason: 'starts after a short pause');
      await tester.pump(const Duration(milliseconds: 600));
      final middleHeight = tallestBar();
      expect(middleHeight, greaterThan(0));
      expect(receivedAmount(), isNot(startAmount));

      await tester.pump(const Duration(seconds: 2));
      expect(tallestBar(), greaterThan(middleHeight));
      expect(int.parse(receivedCount()), greaterThan(0));
      expect(receivedAmount(), isNot(startAmount));
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('the balance trend opens insights without scaling the total label or period filters', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        size: const Size(400, 800),
        screen: (viewModel) {
          final definition = viewModel.registry.byId(HomeItemIds.bitcoinBalanceTrend)!;
          return Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 352,
                height: 172,
                child: Builder(
                  builder:
                      (context) => definition.build(
                        context,
                        const HomeItem(
                          id: 'trend',
                          definitionId: HomeItemIds.bitcoinBalanceTrend,
                          kind: HomeItemKind.widget,
                          order: 0,
                          span: HomeSpan.wide,
                          configuration: {
                            'walletIds': [1],
                            'period': 'month',
                          },
                        ),
                      ),
                ),
              ),
            ),
          );
        },
      );
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byKey(const ValueKey('home-widget-tap-trend')));
      await tester.pump();
      final sizes = <String, List<Size>>{'hodl-insights-total-label': [], 'hodl-insights-balance-periods': []};
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 80));
        for (final entry in sizes.entries) {
          entry.value.add(tester.getRect(find.byKey(Key(entry.key))).size);
        }
        expect(tester.takeException(), isNull);
      }
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('hodl-insights-balance')), findsOneWidget);
      for (final entry in sizes.entries) {
        final settled = tester.getRect(find.byKey(Key(entry.key))).size;
        for (final size in entry.value) {
          expect(size.width, closeTo(settled.width, 0.01), reason: '${entry.key} width during entry');
          expect(size.height, closeTo(settled.height, 0.01), reason: '${entry.key} height during entry');
        }
      }
      final insights = tester.element(find.byKey(const Key('hodl-insights-list'))).read<HodlInsightsViewModel>();
      expect(insights.walletIds, [1]);
      expect(insights.balancePeriod, HomeWidgetPeriod.month);

      await tester.tap(find.byKey(const Key('hodl-insights-balance-chart')));
      await tester.pumpAndSettle();
      expect(find.byType(WalletBalanceHistoryScreen), findsOneWidget);
      Navigator.of(tester.element(find.byType(WalletBalanceHistoryScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(WalletBalanceHistoryScreen), findsNothing);

      Navigator.of(tester.element(find.byKey(const Key('hodl-insights-list')))).pop();
      await tester.pump();
      await tester.pump(HodlInsightsScreen.transitionDuration ~/ 2);
      await tester.pump(HodlInsightsScreen.transitionDuration);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('home-widget-tap-trend')), findsOneWidget);
      await _close(tester);
    });

    testWidgets('reduced motion shows completed section values without the delayed fill animation', (tester) async {
      await _openWidgetsTab(tester, fake: false, screen: insights, disableAnimations: true);
      expect(tester.widget<BalanceByWalletView>(find.byKey(const Key('hodl-insights-balance-by-wallet'))).reveal, 1);
      expect(find.text(t.hodl_insights.total_utxos(count: 2)), findsOneWidget);
      final fill = tester.getSize(find.byKey(const Key('goal-progress-fill'))).width;
      expect(fill, greaterThan(0));
      await tester.pump(const Duration(seconds: 3));
      expect(tester.getSize(find.byKey(const Key('goal-progress-fill'))).width, fill);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('the saving plan line under the insights goal card is fresh after returning from the goal screen', (
      tester,
    ) async {
      await _openWidgetsTab(tester, fake: false, screen: insights, disableAnimations: true);
      await tester.pump(const Duration(milliseconds: 300));
      final line = find.byKey(const Key('hodl-insights-goal-plan'));
      await tester.ensureVisible(line);
      // 계획을 아직 정하지 않았으면 이름만 보인다.
      expect(tester.widget<ValueSelectRow>(line).value, isEmpty);
      await tester.tap(line);
      await tester.pumpAndSettle();
      expect(find.byType(GoalAmountScreen), findsOneWidget);
      // 목표 화면에서 계획이 정해지고(기본 3개월·매주), 주기를 매일로 바꾼다.
      await tester.ensureVisible(find.byKey(const ValueKey('goal-plan-cycle-daily')));
      await tester.tap(find.byKey(const ValueKey('goal-plan-cycle-daily')));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(GoalAmountScreen))).pop();
      await tester.pumpAndSettle();
      // 돌아오면 줄이 새 주기와 회당 수량을 보여 준다.
      expect(tester.widget<ValueSelectRow>(line).value, startsWith('${GoalPlanCycle.daily.label} · '));
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('the saving plan line holds the amount while wallets of one account disagree', (tester) async {
      // Astra 나: 같은 계정 0.4 / 1.5 BTC, 목표 1 BTC. 목표 화면은 회당 수량을 미룬다. 인사이트 줄도 같아야 한다
      _testBalances[1] = Balance(40000000, 0);
      _testBalances[2] = Balance(150000000, 0);
      await _openWidgetsTab(
        tester,
        fake: false,
        screen: insights,
        disableAnimations: true,
        walletList: [WalletMock.createSingleSigWalletItem(id: 1), WalletMock.createSingleSigWalletItem(id: 2)],
        targetSatsOf: (id) => id == 1 ? 100000000 : null,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('hodl-insights-goal-card')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('goal-plan-card')));
      expect(find.byKey(const Key('goal-plan-on-hold')), findsOneWidget);
      Navigator.of(tester.element(find.byType(GoalAmountScreen))).pop();
      await tester.pumpAndSettle();
      final value = tester.widget<ValueSelectRow>(find.byKey(const Key('hodl-insights-goal-plan'))).value;
      expect(value, '${GoalPlanCycle.weekly.label} · ${t.hodl_insights.goal_pending}');
      expect(value, isNot(contains('BTC')));
      await _close(tester);
    });

    testWidgets('a goal on one wallet shows that wallet name, a single-color bar and no wallet chips', (tester) async {
      await _openWidgetsTab(tester, fake: false, screen: insights, disableAnimations: true);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(t.hodl_insights.goal_amount), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('goal-scope-label'))).data,
        _widgetsViewModel!.wallets.firstWhere((wallet) => wallet.id == 1).name,
      );

      await tester.tap(find.byKey(const Key('hodl-insights-goal-card')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(GoalAmountScreen), findsOneWidget);
      expect(find.byKey(const Key('goal-amount-wallet-chips')), findsNothing);
      expect(find.byKey(const Key('goal-amount-by-wallet')), findsNothing);
      expect(find.byKey(const ValueKey('goal-segment-combined')), findsOneWidget);
      expect(find.byKey(const ValueKey('goal-segment-1')), findsNothing);
      expect(find.byKey(const Key('goal-legend')), findsNothing);

      await tester.tap(find.byKey(const Key('goal-amount-edit')));
      await tester.pumpAndSettle();
      expect(find.byType(WidgetConfigureSheet), findsOneWidget);
      expect(find.text(t.hodl_insights.goal_settings_title), findsOneWidget);
      expect(find.text(t.hodl_insights.settings_title), findsNothing);
      expect(find.text(t.hodl_insights.settings_heading), findsNothing);
      expect(find.byKey(const Key('widget-configure-all-wallets')), findsNothing);
      expect(find.byKey(const ValueKey('widget-configure-wallet-1')), findsNothing);
      final goalSettings = tester.widget<WidgetConfigureSheet>(find.byType(WidgetConfigureSheet));
      expect(goalSettings.spec.goals, isTrue);
      expect(goalSettings.spec.wallets, isFalse);
      expect(goalSettings.showIntro, isFalse);
      expect(find.byKey(const ValueKey('widget-configure-goal-1')), findsOneWidget);
      Navigator.of(tester.element(find.byType(WidgetConfigureSheet))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(WidgetConfigureSheet), findsNothing);

      Navigator.of(tester.element(find.byType(GoalAmountScreen))).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(GoalAmountScreen), findsNothing);
      await _close(tester);
    });

    testWidgets('goal amount detail without any goal opens the goal settings when tapped', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!, walletIds: const [2])),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('goal-amount-empty')), findsOneWidget);
      expect(find.text(t.hodl_insights.no_goal), findsOneWidget);

      await tester.tap(find.byKey(const Key('goal-amount-empty')));
      await tester.pumpAndSettle();
      expect(find.byType(WidgetConfigureSheet), findsOneWidget);
      Navigator.of(tester.element(find.byType(WidgetConfigureSheet))).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('goals on several wallets show the total, colored segments and each wallet shortfall', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        targetSatsOf: (id) => id == 1 ? 100000000 : (id == 2 ? 300000000 : null),
        screen: insights,
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        tester.widget<Text>(find.byKey(const Key('goal-scope-label'))).data,
        t.hodl_insights.goal_wallet_count(count: 2),
      );

      await tester.tap(find.byKey(const Key('hodl-insights-goal-card')));
      await tester.pumpAndSettle();
      expect(find.byType(GoalAmountScreen), findsOneWidget);
      // 칩은 없다. 범위는 늘 목표를 정한 지갑 전체(합산 기준)이고, 지갑마다 부족분을 따로 보여 준다.
      expect(find.byType(CoconutChip), findsNothing);
      for (final id in [1, 2]) {
        expect(
          find.descendant(
            of: find.byKey(const Key('goal-amount-card')),
            matching: find.byKey(ValueKey('goal-segment-$id')),
          ),
          findsOneWidget,
        );
        expect(find.byKey(ValueKey('goal-amount-wallet-$id')), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(ValueKey('goal-amount-wallet-remaining-$id'))).data,
          anyOf(startsWith(t.hodl_insights.goal_remaining), t.hodl_insights.goal_reached),
        );
      }
      expect(find.byKey(const ValueKey('goal-segment-combined')), findsNothing);
      expect(find.byKey(const Key('goal-legend')), findsOneWidget);
      expect(find.byKey(const Key('goal-amount-by-wallet')), findsOneWidget);
      Navigator.of(tester.element(find.byType(GoalAmountScreen))).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('two wallets of one account count once with the larger goal, a reason and a tidy button', (
      tester,
    ) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        // 같은 지갑 정보(같은 계정). 목표 1 BTC·2 BTC
        walletList: [WalletMock.createSingleSigWalletItem(id: 1), WalletMock.createSingleSigWalletItem(id: 2)],
        targetSatsOf: (id) => id == 1 ? 100000000 : 200000000,
        sameAccountBalance: 20000000,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      // 잔액은 계정당 한 번(같은 계정은 동기화가 끝나면 잔액이 같다), 목표는 큰 2 BTC. 홈 위젯·인사이트·목표 화면·계획이 같은 합계를 쓴다.
      final goal = _widgetsViewModel!.savingsGoal()!;
      expect((goal.balance, goal.target), (20000000, 200000000));
      expect(find.byKey(const Key('goal-amount-conflict')), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is Text && w.semanticsLabel == t.hodl_insights.goal_conflict_larger),
        findsOneWidget,
      );
      // [목표 정리]는 목표 설정 시트를 연다
      await tester.tap(find.byKey(const Key('goal-amount-conflict-tidy')));
      await tester.pumpAndSettle();
      expect(find.byType(WidgetConfigureSheet), findsOneWidget);
      Navigator.of(tester.element(find.byType(WidgetConfigureSheet))).pop();
      await tester.pumpAndSettle();
      await _close(tester);
    });

    testWidgets('two wallets of one account that disagree show the smaller balance, wait and hold the plan amount', (
      tester,
    ) async {
      // 보낸 뒤 1번은 0.4 BTC(최신), 같은 계정의 2번은 아직 1.5 BTC(옛 잔액). 목표 1 BTC(1번)
      _testBalances[1] = Balance(40000000, 0);
      _testBalances[2] = Balance(150000000, 0);
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        walletList: [WalletMock.createSingleSigWalletItem(id: 1), WalletMock.createSingleSigWalletItem(id: 2)],
        targetSatsOf: (id) => id == 1 ? 100000000 : null,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      final goal = _widgetsViewModel!.savingsGoal()!;
      expect((goal.balance, goal.target), (40000000, 100000000));
      expect(find.byKey(const Key('goal-amount-unsettled')), findsOneWidget);
      expect(_noticeText(t.hodl_insights.goal_unsettled_smaller), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('goal-plan-card')));
      expect(find.byKey(const Key('goal-plan-on-hold')), findsOneWidget);
      expect(find.byKey(const Key('goal-plan-per')), findsNothing);
      await _close(tester);
    });

    testWidgets('equal balances still wait while one wallet of the account has not finished syncing', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        walletList: [WalletMock.createSingleSigWalletItem(id: 1), WalletMock.createSingleSigWalletItem(id: 2)],
        targetSatsOf: (id) => id == 1 ? 100000000 : null,
        sameAccountBalance: 20000000,
        isWalletSynced: (id) => id == 1,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('goal-amount-unsettled')), findsOneWidget);
      // 잔액은 같으니 '서로 달라'가 아니라 '확인하는 중'이라고 말한다(Fable C2)
      expect(_noticeText(t.hodl_insights.goal_unsettled_syncing), findsOneWidget);
      expect(_noticeText(t.hodl_insights.goal_unsettled_smaller), findsNothing);
      await _close(tester);
    });

    testWidgets('a single wallet still syncing shows its last balance but waits to call the goal reached', (
      tester,
    ) async {
      // 결정 ③: 지갑 하나여도 동기화를 성공으로 마치기 전에는 달성이 아니다(B1-a.2). 마지막 잔액은 그대로 보여 준다
      _testBalances[1] = Balance(150000000, 0);
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        targetSatsOf: (id) => id == 1 ? 120000000 : null,
        isWalletSynced: (_) => false,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!, walletIds: const [1])),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(_widgetsViewModel!.savingsGoal(walletIds: const [1])!.balance, 150000000);
      expect(tester.widget<Text>(find.byKey(const Key('goal-remaining-amount'))).data, t.hodl_insights.goal_pending);
      expect(find.byKey(const Key('goal-amount-unsettled')), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('goal-plan-card')));
      expect(_noticeText(t.hodl_insights.goal_plan_pending), findsOneWidget);
      expect(find.byKey(const Key('goal-plan-reached')), findsNothing);
      await _close(tester);
    });

    testWidgets('a deposit and a send both waiting do not reach the goal with the incoming coins', (tester) async {
      // Astra B1-a.1: 확인 1.1 BTC 가운데 0.3 BTC를 보내는 중, 따로 0.2 BTC가 들어오는 중. 노드 잔액은 확인 1.1 /
      // 확인 전 −0.1(입금과 송금이 상쇄된 합)이라 전체 1.0 BTC. 확인되고 남는 것은 0.8 BTC라 목표 1 BTC는 아직 아니다
      _testBalances[1] = Balance(110000000, -10000000);
      _testOutgoing[1] = [_outgoingUtxo(1, 30000000)];
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        targetSatsOf: (id) => id == 1 ? 100000000 : null,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!, walletIds: const [1])),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      final sum = _widgetsViewModel!.savingsGoalSum(walletIds: const [1]);
      expect(
        (sum.balance, sum.reachBalance, sum.reached, sum.awaitingConfirmation),
        (100000000, 80000000, false, true),
      );
      expect(tester.widget<Text>(find.byKey(const Key('goal-remaining-amount'))).data, t.hodl_insights.goal_pending);
      await tester.ensureVisible(find.byKey(const Key('goal-plan-card')));
      expect(_noticeText(t.hodl_insights.goal_plan_pending), findsOneWidget);
      expect(find.byKey(const Key('goal-plan-reached')), findsNothing);
      await _close(tester);
    });

    testWidgets('a pending address keeps a filled goal waiting when the coins being sent are missing from the list', (
      tester,
    ) async {
      // Astra: 확인 1.1 − 송금 0.3 + 입금 0.2. outgoing 목록을 다시 만들다 난 오류가 삼켜져 목록이 비었다.
      // 빼기만으로는 1.0 BTC로 달성이 되지만, 주소별 unconfirmed가 남아 확인 대기다(F1)
      _testBalances[1] = Balance(110000000, -10000000);
      _testPending.add(1);
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        targetSatsOf: (id) => id == 1 ? 100000000 : null,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!, walletIds: const [1])),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      final sum = _widgetsViewModel!.savingsGoalSum(walletIds: const [1]);
      expect((sum.reachBalance, sum.hasPendingActivity, sum.reached), (100000000, true, false));
      expect(tester.widget<Text>(find.byKey(const Key('goal-remaining-amount'))).data, t.hodl_insights.goal_pending);
      await tester.ensureVisible(find.byKey(const Key('goal-plan-card')));
      expect(_noticeText(t.hodl_insights.goal_plan_pending), findsOneWidget);
      await _close(tester);
    });

    testWidgets('a goal waits when the pending addresses cannot be read', (tester) async {
      _testBalances[1] = Balance(120000000, 0);
      _testPendingReadFails.add(1);
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        targetSatsOf: (id) => id == 1 ? 100000000 : null,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!, walletIds: const [1])),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(_widgetsViewModel!.savingsGoalSum(walletIds: const [1]).reached, isFalse);
      expect(tester.widget<Text>(find.byKey(const Key('goal-remaining-amount'))).data, t.hodl_insights.goal_pending);
      await _close(tester);
    });

    testWidgets('a twin with a pending address keeps every goal row of its account waiting', (tester) async {
      // 같은 계정 두 지갑, 목표 1 BTC씩, 잔액 1.2 BTC로 같음. 2번 주소에 확인 전 입출금이 남았다
      _testPending.add(2);
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        walletList: [WalletMock.createSingleSigWalletItem(id: 1), WalletMock.createSingleSigWalletItem(id: 2)],
        targetSatsOf: (id) => 100000000,
        sameAccountBalance: 120000000,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('goal-remaining-amount'))).data, t.hodl_insights.goal_pending);
      for (final id in [1, 2]) {
        final row = find.byKey(ValueKey('goal-amount-wallet-remaining-$id'));
        await tester.ensureVisible(row);
        expect(tester.widget<Text>(row).data, t.hodl_insights.goal_pending);
      }
      await _close(tester);
    });

    testWidgets('a deposit still waiting for confirmation is not called reached yet', (tester) async {
      // 1번 지갑 목표 0.1 BTC. 확인 0.09 + 확인 전 0.02 = 0.11 BTC
      _testBalances[1] = Balance(9000000, 2000000);
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        targetSatsOf: (id) => id == 1 ? 10000000 : null,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!, walletIds: const [1])),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('goal-remaining-amount'))).data, t.hodl_insights.goal_pending);
      expect(find.byKey(const Key('goal-plan-pending')), findsOneWidget);
      expect(find.byKey(const Key('goal-plan-reached')), findsNothing);
      await _close(tester);
    });

    testWidgets('the same goal on two wallets of one account counts once without a reason', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        walletList: [WalletMock.createSingleSigWalletItem(id: 1), WalletMock.createSingleSigWalletItem(id: 2)],
        targetSatsOf: (id) => 100000000,
        sameAccountBalance: 20000000,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      final goal = _widgetsViewModel!.savingsGoal()!;
      expect((goal.balance, goal.target), (20000000, 100000000));
      expect(find.byKey(const Key('goal-amount-conflict')), findsNothing);
      await _close(tester);
    });

    testWidgets('a second wallet of the same account cannot get a goal in the goal sheet', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        walletList: [WalletMock.createSingleSigWalletItem(id: 1), WalletMock.createSingleSigWalletItem(id: 2)],
        targetSatsOf: (id) => id == 1 ? 100000000 : null,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      // 목표 시트는 저장된 목표를 읽는다. 1번 지갑에 목표를 저장해 둔다.
      await tester.runAsync(() => SharedPrefsRepository().updateWalletTarget(1, 100000000));
      await tester.tap(find.byKey(const Key('goal-amount-edit')));
      await tester.pumpAndSettle();
      // 시트 목록은 보이는 줄만 만든다. 2번 지갑 줄까지 내린다.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('widget-configure-goal-2')),
        100,
        scrollable: find.descendant(of: find.byType(WidgetConfigureSheet), matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      // 같은 지갑 정보(같은 계정)인 2번 지갑은 목표를 넣을 수 없고, 이유를 한 줄로 보여 준다.
      expect(find.byKey(const ValueKey('widget-configure-goal-same-account-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('widget-configure-goal-same-account-1')), findsNothing);
      expect(
        tester.widget<app_field.CoconutTextField>(find.byKey(const ValueKey('widget-configure-goal-input-2'))).enabled,
        isFalse,
      );
      // 이유에 목표가 있는 지갑 이름(카드 4)
      expect(find.bySemanticsLabel(t.home_edit.wallet_goal_same_account(name: 'test_wallet1')), findsOneWidget);
      // 1번 지갑의 목표를 지우면 2번 지갑에 넣을 수 있다.
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('widget-configure-goal-input-1')),
          matching: find.byType(EditableText),
        ),
        '',
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('widget-configure-goal-same-account-2')), findsNothing);
      Navigator.of(tester.element(find.byType(WidgetConfigureSheet))).pop();
      await tester.pumpAndSettle();
      await _close(tester);
    });

    testWidgets('the later of two goals on one account explains itself and can be cleared', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        walletList: [WalletMock.createSingleSigWalletItem(id: 1), WalletMock.createSingleSigWalletItem(id: 2)],
        targetSatsOf: (id) => 100000000,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      // 예전 데이터: 같은 계정 두 지갑에 모두 목표가 있다
      await tester.runAsync(() async {
        await SharedPrefsRepository().updateWalletTarget(1, 100000000);
        await SharedPrefsRepository().updateWalletTarget(2, 50000000);
      });
      await tester.tap(find.byKey(const Key('goal-amount-edit')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('widget-configure-goal-2')),
        100,
        scrollable: find.descendant(of: find.byType(WidgetConfigureSheet), matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      final input2 = find.byKey(const ValueKey('widget-configure-goal-input-2'));
      // 작은 목표의 지갑만 '합계에 넣지 않아요'를 보여 주고(막힌 이유와 다른 말), 입력은 막지 않는다
      expect(find.byKey(const ValueKey('widget-configure-goal-same-account-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('widget-configure-goal-same-account-1')), findsNothing);
      expect(find.bySemanticsLabel(t.home_edit.wallet_goal_smaller_excluded), findsOneWidget);
      expect(tester.widget<app_field.CoconutTextField>(input2).enabled, isTrue);
      // 지우고 새 숫자를 쓰려는 사람을 막지 않는다(Fable N1)
      await tester.enterText(find.descendant(of: input2, matching: find.byType(EditableText)), '');
      await tester.pump();
      expect(tester.widget<app_field.CoconutTextField>(input2).enabled, isTrue);
      Navigator.of(tester.element(find.byType(WidgetConfigureSheet))).pop();
      await tester.pumpAndSettle();
      await _close(tester);
    });

    testWidgets('the saving plan shows with one goal wallet and keeps its choices after reopening', (tester) async {
      await _openWidgetsTab(tester, fake: false, disableAnimations: true, screen: insights);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('hodl-insights-goal-card')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('goal-plan-card')), findsOneWidget);
      String until() => tester.widget<Text>(find.byKey(const Key('goal-plan-until'))).data!;
      expect(until(), contains(t.hodl_insights.goal_plan_weekly));

      await tester.ensureVisible(find.byKey(const ValueKey('goal-plan-cycle-daily')));
      await tester.tap(find.byKey(const ValueKey('goal-plan-period-oneMonth')));
      await tester.tap(find.byKey(const ValueKey('goal-plan-cycle-daily')));
      await tester.pumpAndSettle();
      expect(until(), contains(t.hodl_insights.goal_plan_daily));
      final perAfterChange = tester.widget<Text>(find.byKey(const Key('goal-plan-per'))).data;

      Navigator.of(tester.element(find.byType(GoalAmountScreen))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('hodl-insights-goal-card')));
      await tester.pumpAndSettle();
      expect(until(), contains(t.hodl_insights.goal_plan_daily));
      expect(tester.widget<Text>(find.byKey(const Key('goal-plan-per'))).data, perAfterChange);
      expect(SharedPrefsRepository().getString(SharedPrefKeys.kGoalPlanPeriod), GoalPlanPeriod.oneMonth.name);
      expect(SharedPrefsRepository().getString(SharedPrefKeys.kGoalPlanCycle), GoalPlanCycle.daily.name);
      Navigator.of(tester.element(find.byType(GoalAmountScreen))).pop();
      await tester.pumpAndSettle();
      await _close(tester);
    });

    testWidgets('a custom saving plan date is picked, kept after reopening and dropped once it passes', (tester) async {
      await _openWidgetsTab(tester, fake: false, disableAnimations: true, screen: insights);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('hodl-insights-goal-card')));
      await tester.pumpAndSettle();
      String until() => tester.widget<Text>(find.byKey(const Key('goal-plan-until'))).data!;
      final custom = find.byKey(const ValueKey('goal-plan-period-custom'));
      await tester.ensureVisible(custom);
      expect(find.descendant(of: custom, matching: find.text(t.hodl_insights.goal_plan_custom)), findsOneWidget);

      await tester.tap(custom);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('goal-plan-date-picker')), findsOneWidget);
      final picker = tester.widget<CupertinoDatePicker>(find.byKey(const Key('goal-plan-date-picker')));
      final today = _widgetsViewModel!.now;
      expect(picker.minimumDate, DateTime(today.year, today.month, today.day).add(const Duration(days: 1)));
      await tester.tap(find.byKey(const Key('goal-plan-date-done')));
      await tester.pumpAndSettle();

      final saved = DateTime.parse(SharedPrefsRepository().getString(SharedPrefKeys.kGoalPlanDeadline));
      expect(SharedPrefsRepository().getString(SharedPrefKeys.kGoalPlanPeriod), GoalPlanPeriod.custom.name);
      expect(until(), contains(_dotted(saved)));
      expect(find.descendant(of: custom, matching: find.text(t.hodl_insights.goal_plan_custom)), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('goal-plan-custom-date-text'))).data, _dotted(saved));
      await tester.tap(find.byKey(const Key('goal-plan-custom-date')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('goal-plan-date-picker')), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const Key('goal-plan-date-picker')))).pop();
      await tester.pumpAndSettle();

      Navigator.of(tester.element(find.byType(GoalAmountScreen))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('hodl-insights-goal-card')));
      await tester.pumpAndSettle();
      expect(until(), contains(_dotted(saved)));

      // 고른 날이 지나면 기본 기간(3개월)으로 돌아간다.
      Navigator.of(tester.element(find.byType(GoalAmountScreen))).pop();
      await tester.pumpAndSettle();
      await SharedPrefsRepository().setString(SharedPrefKeys.kGoalPlanDeadline, '2000-01-01');
      await tester.tap(find.byKey(const Key('hodl-insights-goal-card')));
      await tester.pumpAndSettle();
      final fallback = GoalPlanMath.presetDeadline(today, GoalPlanPeriod.threeMonths);
      expect(until(), contains(_dotted(fallback)));
      expect(find.byKey(const Key('goal-plan-custom-date')), findsNothing);
      Navigator.of(tester.element(find.byType(GoalAmountScreen))).pop();
      await tester.pumpAndSettle();
      await _close(tester);
    });

    // 자정을 넘긴 뒤 시세·잔액 갱신 없이(화면을 다시 그리기 전에) 처음 누르는 경우
    for (final tap in ['goal-plan-period-sixMonths', 'goal-plan-period-custom']) {
      testWidgets('the first tap after midnight uses the new day ($tap)', (tester) async {
        var clock = DateTime(2026, 11, 12, 23, 59);
        await _openWidgetsTab(
          tester,
          fake: false,
          disableAnimations: true,
          clock: () => clock,
          screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
        );
        await tester.pumpAndSettle();
        expect(SharedPrefsRepository().getString(SharedPrefKeys.kGoalPlanDeadline), '2027-02-12');

        clock = DateTime(2026, 11, 13, 0, 1);
        await tester.tap(find.byKey(ValueKey(tap)));
        await tester.pumpAndSettle();
        if (tap == 'goal-plan-period-custom') {
          final picker = tester.widget<CupertinoDatePicker>(find.byKey(const Key('goal-plan-date-picker')));
          expect(picker.minimumDate, DateTime(2026, 11, 14));
          Navigator.of(tester.element(find.byKey(const Key('goal-plan-date-picker')))).pop();
          await tester.pumpAndSettle();
        } else {
          expect(SharedPrefsRepository().getString(SharedPrefKeys.kGoalPlanDeadline), '2027-05-13');
        }
        await _close(tester);
      });
    }

    testWidgets(
      'a daily plan longer than the reminders booked at once says how far they go and that the app continues them',
      (tester) async {
        // ④ "그 사실을 밝힘": 매일 · 3개월(마감일 2027-02-12)은 한 번에 30개로 다 걸 수 없다
        final reminders = _useFakeReminders();
        await _openWidgetsTab(
          tester,
          fake: false,
          disableAnimations: true,
          dataNow: DateTime(2026, 11, 12, 10),
          initialPrefs: {SharedPrefKeys.kGoalPlanCycle: 'daily'},
          screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.ensureVisible(find.byKey(const Key('goal-reminder-card')));
        await tester.tap(find.byKey(const Key('goal-reminder-toggle')));
        await tester.pumpAndSettle();
        expect(reminders.lastTimes.length, GoalReminderSchedule.maxScheduled);
        expect(reminders.lastTimes.last, DateTime(2026, 12, 11, 21));
        expect(
          tester.widget<Text>(find.byKey(const Key('goal-reminder-until'))).semanticsLabel,
          t.hodl_insights.goal_reminder_until_booked(booked: '2026.12.11', date: '2027.02.11'),
        );
        await _close(tester);
      },
    );

    testWidgets('turning on the saving reminder asks for permission and schedules it on the plan save days', (
      tester,
    ) async {
      final reminders = _useFakeReminders();
      // 2026-11-12는 목요일
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        dataNow: DateTime(2026, 11, 12, 10),
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      final card = find.byKey(const Key('goal-reminder-card'));
      await tester.ensureVisible(card);
      String summary() => tester.widget<Text>(find.byKey(const Key('goal-reminder-summary'))).semanticsLabel!;
      expect(summary(), t.hodl_insights.goal_reminder_off);

      await tester.tap(find.byKey(const Key('goal-reminder-toggle')));
      await tester.pumpAndSettle();
      // 요일은 계획의 모으는 날(처음에는 계획 카드를 연 날의 요일)이고, 알림 카드에서는 고르지 않는다.
      final weekdays = t.hodl_insights.goal_reminder_weekdays;
      expect(
        summary(),
        t.hodl_insights.goal_reminder_summary_weekly(weekday: weekdays[DateTime.thursday - 1], time: '21:00'),
      );
      expect(reminders.scheduled.last.$1.enabled, isTrue);
      expect(reminders.scheduled.last.$1.weekday, DateTime.thursday);
      expect(reminders.scheduled.last.$2, GoalPlanCycle.weekly);
      expect(reminders.scheduled.last.$3.title, t.hodl_insights.goal_reminder_title);
      for (final key in [
        'goal-reminder-weekday',
        'goal-reminder-day',
        'goal-reminder-cycle',
        'goal-reminder-cycle-options',
      ]) {
        expect(find.byKey(Key(key)), findsNothing);
      }
      // 마감일(3개월 뒤 2027-02-12) 전날까지 온다고 밝힌다.
      expect(
        tester.widget<Text>(find.byKey(const Key('goal-reminder-until'))).semanticsLabel,
        t.hodl_insights.goal_reminder_until(date: '2027.02.11'),
      );
      // 금액은 기본으로 넣지 않는다.
      expect(reminders.scheduled.last.$3.body, isNot(contains('BTC')));

      // 계획 카드에서 모으는 요일을 바꾸면 알림도 그 요일로 다시 예약한다.
      await tester.ensureVisible(find.byKey(const Key('goal-plan-weekday')));
      await tester.tap(find.byKey(const Key('goal-plan-weekday')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('goal-plan-weekday-5')));
      await tester.pumpAndSettle();
      expect(reminders.scheduled.last.$1.weekday, DateTime.friday);
      expect(
        summary(),
        t.hodl_insights.goal_reminder_summary_weekly(weekday: weekdays[DateTime.friday - 1], time: '21:00'),
      );

      await tester.ensureVisible(find.byKey(const Key('goal-reminder-amount-switch')));
      expect(find.byKey(const Key('goal-reminder-amount-disabled-reason')), findsNothing);
      await tester.tap(find.byKey(const Key('goal-reminder-amount-toggle')));
      await tester.pumpAndSettle();
      // 수량은 마지막으로 확인한 날 기준 계획 수량이다.
      expect(reminders.scheduled.last.$3.body, allOf(contains('BTC'), contains('2026.11.12')));
      expect(
        tester.widget<Text>(find.byKey(const Key('goal-reminder-preview-body'))).semanticsLabel,
        reminders.scheduled.last.$3.body,
      );

      // 모으기 계획 주기를 매월로 바꾸면 알림도 계획의 날짜로 매월 다시 예약한다.
      await tester.ensureVisible(find.byKey(const ValueKey('goal-plan-cycle-monthly')));
      await tester.tap(find.byKey(const ValueKey('goal-plan-cycle-monthly')));
      await tester.pumpAndSettle();
      expect(reminders.scheduled.last.$2, GoalPlanCycle.monthly);
      expect(reminders.scheduled.last.$1.dayOfMonth, 12);
      expect(summary(), t.hodl_insights.goal_reminder_summary_monthly(day: 12, time: '21:00'));

      final saved = GoalReminderSettings.fromJsonString(
        SharedPrefsRepository().getString(SharedPrefKeys.kGoalReminder),
      );
      expect(saved.enabled, isTrue);
      expect(saved.showAmount, isTrue);

      await tester.ensureVisible(find.byKey(const Key('goal-reminder-toggle')));
      await tester.tap(find.byKey(const Key('goal-reminder-toggle')));
      await tester.pumpAndSettle();
      expect(reminders.cancels, greaterThan(0));
      // 사용자가 끈 알림에는 이유를 붙이지 않는다.
      expect(find.byKey(const Key('goal-reminder-off-reason')), findsNothing);
      await _close(tester);
    });

    testWidgets('a denied notification permission shows a popup that opens the device settings', (tester) async {
      final reminders = _useFakeReminders(grant: false);
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(find.byKey(const Key('goal-reminder-toggle')));
      await tester.tap(find.byKey(const Key('goal-reminder-toggle')));
      await tester.pumpAndSettle();

      final popup = find.byKey(const Key('goal-reminder-permission-popup'));
      expect(popup, findsOneWidget);
      // 디자인 시스템 팝업이 아니라 앱 공통 팝업을 쓴다
      expect(tester.widget(popup), isA<CoconutPopup>());
      // 팝업은 한글 단어가 줄 중간에서 끊기지 않게 글자 사이에 보이지 않는 문자를 넣으므로 접근성 라벨로 찾는다.
      Finder popupText(String text) => find.descendant(
        of: popup,
        matching: find.byWidgetPredicate((w) => w is Text && (w.data == text || w.semanticsLabel == text)),
      );
      expect(popupText(t.hodl_insights.goal_reminder_permission_popup_title), findsOneWidget);
      await tester.tap(find.descendant(of: popup, matching: find.text(t.hodl_insights.goal_reminder_open_settings)));
      await tester.pumpAndSettle();
      expect(popup, findsNothing);
      expect(reminders.settingsOpened, 1);

      expect(
        tester.widget<Text>(find.byKey(const Key('goal-reminder-summary'))).semanticsLabel,
        t.hodl_insights.goal_reminder_off,
      );
      expect(reminders.scheduled.where((entry) => entry.$1.enabled), isEmpty);

      // 팝업을 닫아도 카드의 안내에서 다시 설정을 열 수 있다.
      expect(find.byKey(const Key('goal-reminder-permission-denied')), findsOneWidget);
      await tester.tap(find.byKey(const Key('goal-reminder-open-settings')));
      await tester.pump();
      expect(reminders.settingsOpened, 2);

      // 취소하면 설정을 열지 않는다.
      await tester.tap(find.byKey(const Key('goal-reminder-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(popupText(t.cancel));
      await tester.pumpAndSettle();
      expect(popup, findsNothing);
      expect(reminders.settingsOpened, 2);
      await _close(tester);
    });

    // 기기 QA 3번: 켜려다 거절 → 꺼진 채로 기기 설정에서 허용하고 앱으로 돌아오면 카드의 '알림이 꺼져 있어요' 안내가 없어진다
    testWidgets('allowing notifications in the device settings while the reminder is off clears the notice on return', (
      tester,
    ) async {
      final reminders = _useFakeReminders(grant: false);
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(find.byKey(const Key('goal-reminder-toggle')));
      await tester.tap(find.byKey(const Key('goal-reminder-toggle')));
      await tester.pumpAndSettle();
      final popup = find.byKey(const Key('goal-reminder-permission-popup'));
      await tester.tap(
        find.descendant(
          of: popup,
          matching: find.byWidgetPredicate((w) => w is Text && (w.data == t.cancel || w.semanticsLabel == t.cancel)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('goal-reminder-permission-denied')), findsOneWidget);
      // 기기 설정에서 허용하고 앱으로 돌아온다
      reminders.grant = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('goal-reminder-permission-denied')), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const Key('goal-reminder-summary'))).semanticsLabel,
        t.hodl_insights.goal_reminder_off,
      );
      await _close(tester);
    });

    testWidgets('without a goal there is no reminder card', (tester) async {
      _useFakeReminders();
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!, walletIds: const [2])),
      );
      await tester.pump(const Duration(milliseconds: 300));
      // 알림은 계획의 모으는 날을 따르므로, 계획이 없으면 알림 카드도 없다.
      expect(find.byKey(const Key('goal-plan-card')), findsNothing);
      expect(find.byKey(const Key('goal-reminder-card')), findsNothing);
      await _close(tester);
    });

    // Fable N7: 알림을 눌러 앱을 열면 지갑을 다 불러오기 전에 목표 화면이 뜰 수 있다. 그동안은 걸어 둔 예약을 바꾸지
    // 않는다(목표가 없어 보여 수량 없는 예약으로 바꾸지 않게, 6-2 A·앱 전체 맞춤과 같음)
    testWidgets('the goal screen leaves the booked reminders alone while wallets load', (tester) async {
      final reminders = _useFakeReminders();
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        loadState: WalletLoadState.loadingFromDB,
        initialPrefs: {
          SharedPrefKeys.kGoalReminder: jsonEncode(
            const GoalReminderSettings(enabled: true, showAmount: true).toJson(),
          ),
        },
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(reminders.scheduled, isEmpty);
      expect(reminders.cancels, 0);
      await _close(tester);
    });

    testWidgets('while the balance is hidden the amount stays out of reminders and the card says why', (tester) async {
      final reminders = _useFakeReminders();
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        initialPrefs: {
          SharedPrefKeys.kIsBalanceHidden: true,
          SharedPrefKeys.kGoalReminder: jsonEncode(
            const GoalReminderSettings(enabled: true, showAmount: true).toJson(),
          ),
        },
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(find.byKey(const Key('goal-reminder-amount-option')));
      // 보이는 글에는 줄바꿈 막는 문자가 들어가므로 화면 읽기용 원문으로 찾는다.
      final reason = find.byWidgetPredicate(
        (w) => w is Text && w.semanticsLabel == t.hodl_insights.goal_reminder_amount_disabled_hidden,
      );
      expect(reason, findsOneWidget);
      // 안내 아이콘은 문구 첫 줄의 세로 가운데에 있다.
      final reasonText = tester.getRect(reason);
      final iconBox = tester.getRect(find.byKey(const Key('goal-reminder-amount-disabled-icon')));
      final icon = tester.getRect(
        find.descendant(of: find.byKey(const Key('goal-reminder-amount-disabled-icon')), matching: find.byType(Icon)),
      );
      expect(iconBox.top, closeTo(reasonText.top, 0.5));
      expect(icon.center.dy, closeTo(iconBox.center.dy, 0.5));
      // 수량 넣기 줄은 비활성으로 읽히고, 켜 두었어도 잠금 화면 알림에 수량이 없다.
      expect(
        tester.getSemantics(find.byKey(const Key('goal-reminder-amount-toggle'))),
        containsSemantics(hasEnabledState: true, isEnabled: false, hasTapAction: false),
      );
      expect(reminders.scheduled.last.$3.body, isNot(contains('BTC')));
      await _close(tester);
    });

    testWidgets('a deposit still waiting for confirmation keeps the reminder on without the amount', (tester) async {
      final reminders = _useFakeReminders();
      // 1번 지갑 목표 0.1 BTC. 확인 0.09 + 확인 전 0.02 = 0.11 BTC
      _testBalances[1] = Balance(9000000, 2000000);
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        targetSatsOf: (id) => id == 1 ? 10000000 : null,
        initialPrefs: {
          SharedPrefKeys.kGoalReminder: jsonEncode(
            const GoalReminderSettings(enabled: true, showAmount: true).toJson(),
          ),
        },
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!, walletIds: const [1])),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      // 계획 카드는 '이미 채웠어요' 대신 확인 대기, 알림은 켜진 채 수량 없이
      expect(find.byKey(const Key('goal-plan-pending')), findsOneWidget);
      expect(find.byKey(const Key('goal-plan-reached')), findsNothing);
      // 요약의 남은 수량 줄도 '목표 달성' 대신 '확인 대기'
      expect(tester.widget<Text>(find.byKey(const Key('goal-remaining-amount'))).data, t.hodl_insights.goal_pending);
      expect(reminders.scheduled.last.$1.enabled, isTrue);
      expect(reminders.scheduled.last.$3.body, isNot(contains('BTC')));
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && w.semanticsLabel == t.hodl_insights.goal_reminder_amount_disabled_pending,
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('goal-reminder-off-reason')), findsNothing);
      await _close(tester);
    });

    testWidgets('the reminder amount is dated by the last balance sync, not today', (tester) async {
      final reminders = _useFakeReminders();
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        dataNow: DateTime(2026, 11, 12, 10),
        lastSyncedAt: () => DateTime(2026, 11, 10, 8),
        initialPrefs: {
          SharedPrefKeys.kGoalReminder: jsonEncode(
            const GoalReminderSettings(enabled: true, showAmount: true).toJson(),
          ),
        },
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      // 오프라인으로 열어 옛 잔액을 보여 줄 때 '오늘' 기준이라고 하지 않는다
      expect(reminders.scheduled.last.$3.body, contains('2026.11.10'));
      expect(reminders.scheduled.last.$3.body, isNot(contains('2026.11.12')));
      final preview = tester.widget<Text>(find.byKey(const Key('goal-reminder-preview-body')));
      expect(preview.semanticsLabel, contains('2026.11.10'));
      await _close(tester);
    });

    testWidgets('before the first balance sync the reminder leaves the amount out and says why', (tester) async {
      final reminders = _useFakeReminders();
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        lastSyncedAt: () => null,
        initialPrefs: {
          SharedPrefKeys.kGoalReminder: jsonEncode(
            const GoalReminderSettings(enabled: true, showAmount: true).toJson(),
          ),
        },
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('goal-reminder-amount-option')));
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && w.semanticsLabel == t.hodl_insights.goal_reminder_amount_disabled_unsynced,
        ),
        findsOneWidget,
      );
      expect(reminders.scheduled.last.$1.enabled, isTrue);
      expect(reminders.scheduled.last.$3.body, isNot(contains('BTC')));
      await _close(tester);
    });

    testWidgets('different goals on one account keep the amount out of reminders until they are tidied', (
      tester,
    ) async {
      final reminders = _useFakeReminders();
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        // 같은 지갑 정보(같은 계정). 목표 1 BTC·2 BTC → 큰 목표로 세고, 정리 전에는 알림에 수량을 넣지 않는다(결정 ⑦ 11/12)
        walletList: [WalletMock.createSingleSigWalletItem(id: 1), WalletMock.createSingleSigWalletItem(id: 2)],
        targetSatsOf: (id) => id == 1 ? 100000000 : 200000000,
        initialPrefs: {
          SharedPrefKeys.kGoalReminder: jsonEncode(
            const GoalReminderSettings(enabled: true, showAmount: true).toJson(),
          ),
        },
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(reminders.scheduled.last.$1.enabled, isTrue);
      expect(reminders.scheduled.last.$3.body, isNot(contains('BTC')));
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && w.semanticsLabel == t.hodl_insights.goal_reminder_amount_disabled_conflict,
        ),
        findsOneWidget,
      );
      await _close(tester);
    });

    // 카드 9(★ 고른 범위를 따르기, "화면과 알림 숫자가 늘 같아요"): 인사이트 선택을 저장한 적 없이 지갑 하나만 담은
    // 홈 위젯으로 들어오면 목표 화면은 그 위젯 범위로 보인다. 앱 전체 알림 맞춤(GoalReminderSync)도 같은 범위여야 한다.
    // 서로 다른 계정 A(1번) 0.5/1 BTC는 미달성, B(2번) 2/1 BTC. 전체로 보면 2.5/2 BTC라 달성으로 알림을 끌 수 있다
    // (Astra landing-ab)
    testWidgets('the app-wide reminder sync keeps the scope of the goal screen opened from a one-wallet widget', (
      tester,
    ) async {
      final reminders = _useFakeReminders();
      _testBalances[1] = Balance(50000000, 0);
      _testBalances[2] = Balance(200000000, 0);
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        dataNow: DateTime(2026, 11, 12, 10),
        withReminderSync: true,
        targetSatsOf: (id) => 100000000,
        // 홈 위젯이 자기 범위(1번 지갑)를 넘기고, 저장된 인사이트 선택은 없다(builtin_home_widgets의 인사이트 열기와 같음)
        screen:
            (_) => GoalAmountScreen(
              viewModel: HodlInsightsViewModel(
                _widgetsViewModel!,
                walletIds: const [1],
                selectionRepository: SharedPrefsRepository(),
              ),
            ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(SharedPrefsRepository().hasSavedHodlInsightsWalletSelection, isFalse);
      // 목표 화면: 1번 지갑만, 아직 50%
      expect(tester.widget<Text>(find.byKey(const Key('goal-progress-percent'))).data, '50.0%');
      await tester.ensureVisible(find.byKey(const Key('goal-reminder-card')));
      await tester.tap(find.byKey(const Key('goal-reminder-toggle')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('goal-reminder-amount-toggle')));
      await tester.tap(find.byKey(const Key('goal-reminder-amount-toggle')));
      await tester.pumpAndSettle();
      final screenBody = reminders.scheduled.last.$3.body;
      expect(screenBody, contains('BTC'));

      // 앱 전체 맞춤이 한 번 돈다(잔액·시세가 바뀌거나 앱으로 돌아올 때와 같음)
      await _reminderSync!.run();
      await tester.pumpAndSettle();
      final saved = GoalReminderSettings.fromJsonString(
        SharedPrefsRepository().getString(SharedPrefKeys.kGoalReminder),
      );
      // 화면 범위(1번 지갑, 미달성)와 같게: 알림은 켜진 채이고 수량도 화면이 건 것과 같다
      expect((saved.enabled, saved.offReason), (true, null));
      expect(reminders.scheduled.last.$3.body, screenBody);
      await _close(tester);
    });

    // B5 다시 걸기(home-claude Fold 11/16): 목표 화면을 연 채 오늘 알림 시각이 지나 다시 그려도 오늘 알림을 지우지 않는다
    testWidgets('the goal screen left open past the reminder time refills without clearing today\'s reminder', (
      tester,
    ) async {
      final reminders = _useFakeReminders();
      var clock = DateTime(2026, 11, 12, 20);
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        clock: () => clock,
        initialPrefs: {SharedPrefKeys.kGoalReminder: jsonEncode(const GoalReminderSettings(enabled: true).toJson())},
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      // 처음 거는 것은 전부 지우고 건다(목요일 21시, 매주)
      expect(reminders.keeps, [false]);
      // 21:01: 화면은 그대로이고 잔액·시세 갱신으로 다시 그린다
      clock = DateTime(2026, 11, 12, 21, 1);
      _widgetsViewModel!.refresh();
      await tester.pumpAndSettle();
      expect(reminders.keeps, [false, true]);
      expect(reminders.cancels, 0);
      expect(reminders.lastTimes.first, DateTime(2026, 11, 19, 21));
      await _close(tester);
    });

    // Astra P2(landing-ab 11/16): 범위 키 쓰기를 기기가 거절하면 캐시를 되돌린다. 저장된 범위처럼 남지 않고 다음 맞춤에서 다시 쓴다
    for (final throwsOnWrite in [false, true]) {
      testWidgets(
        'a goal reminder scope the device did not save is written again on the next redraw ($throwsOnWrite)',
        (tester) async {
          _useFakeReminders();
          late NavigatorState navigator;
          await _openWidgetsTab(
            tester,
            fake: false,
            disableAnimations: true,
            screen:
                (_) => Scaffold(
                  body: Builder(
                    builder: (context) {
                      navigator = Navigator.of(context);
                      return const SizedBox();
                    },
                  ),
                ),
          );
          final originalStore = SharedPreferencesStorePlatform.instance;
          final cache = await SharedPreferences.getInstance();
          final store = _FailingInsightsStore(
            {for (final key in cache.getKeys()) 'flutter.$key': cache.get(key)!},
            throwsOnWrite: throwsOnWrite,
            failingKey: SharedPrefKeys.kGoalReminderWalletIds,
          );
          SharedPreferencesStorePlatform.instance = store;
          addTearDown(() => SharedPreferencesStorePlatform.instance = originalStore);
          final prefs = SharedPrefsRepository();
          unawaited(
            navigator.push(
              MaterialPageRoute<void>(
                builder:
                    (_) => GoalAmountScreen(
                      viewModel: HodlInsightsViewModel(
                        _widgetsViewModel!,
                        walletIds: const [1],
                        selectionRepository: prefs,
                      ),
                    ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          // 거절된 범위는 캐시에도 남지 않는다
          expect(prefs.getGoalReminderWalletIds(), isNull);
          // 저장소가 다시 받으면 다음 맞춤(잔액·시세 갱신 등)에서 다시 쓴다
          store.fail = false;
          _widgetsViewModel!.refresh();
          await tester.pumpAndSettle();
          await prefs.sharedPrefs.reload();
          expect(prefs.getGoalReminderWalletIds(), [1]);
          expect(tester.takeException(), isNull);
          await _close(tester);
        },
      );
    }

    testWidgets('a goal reached with confirmed coins turns the reminder off, says why and keeps it off', (
      tester,
    ) async {
      final reminders = _useFakeReminders();
      _testBalances[1] = Balance(11000000, 0);
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        targetSatsOf: (id) => id == 1 ? 10000000 : null,
        initialPrefs: {SharedPrefKeys.kGoalReminder: jsonEncode(const GoalReminderSettings(enabled: true).toJson())},
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!, walletIds: const [1])),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      final saved = GoalReminderSettings.fromJsonString(
        SharedPrefsRepository().getString(SharedPrefKeys.kGoalReminder),
      );
      expect(saved.enabled, isFalse);
      expect(saved.offReason, GoalReminderOffReason.reached);
      expect(reminders.cancels, greaterThan(0));
      await tester.ensureVisible(find.byKey(const Key('goal-reminder-card')));
      expect(
        find.byWidgetPredicate((w) => w is Text && w.semanticsLabel == t.hodl_insights.goal_reminder_off_reached),
        findsOneWidget,
      );
      // 채운 동안에는 켤 수 없다.
      expect(
        tester.getSemantics(find.byKey(const Key('goal-reminder-toggle'))),
        containsSemantics(hasEnabledState: true, isEnabled: false, hasTapAction: false),
      );
      await _close(tester);
    });

    group('opening the goal amount screen from a reminder', () {
      late NavigatorState navigator;
      var created = 0;

      Future<void> openHome(WidgetTester tester) async {
        created = 0;
        await _openWidgetsTab(
          tester,
          fake: false,
          disableAnimations: true,
          screen:
              (_) => Scaffold(
                body: Builder(
                  builder: (context) {
                    navigator = Navigator.of(context);
                    return const Center(child: Text('HOME', key: Key('reminder-test-home')));
                  },
                ),
              ),
        );
        await tester.pump(const Duration(milliseconds: 300));
      }

      Future<void> tapReminder(WidgetTester tester) async {
        unawaited(
          GoalAmountScreen.pushFromReminder(navigator, () {
            created++;
            return HodlInsightsViewModel(_widgetsViewModel!, initialSection: HodlInsightsSection.goal);
          }),
        );
        await tester.pumpAndSettle();
      }

      testWidgets('stacks Hodl Insights under the goal screen so back returns through insights', (tester) async {
        _useFakeReminders();
        await openHome(tester);
        await tapReminder(tester);
        expect(find.byType(GoalAmountScreen), findsOneWidget);
        expect(find.byType(HodlInsightsScreen, skipOffstage: false), findsOneWidget);

        navigator.pop();
        await tester.pumpAndSettle();
        expect(find.byType(GoalAmountScreen), findsNothing);
        expect(find.byType(HodlInsightsScreen), findsOneWidget);
        expect(find.byKey(const Key('hodl-insights-goal-card')), findsOneWidget);

        navigator.pop();
        await tester.pumpAndSettle();
        expect(find.byType(HodlInsightsScreen), findsNothing);
        expect(find.byKey(const Key('reminder-test-home')), findsOneWidget);
        await _close(tester);
      });

      // 카드 9: 알림을 누르면 알림과 같은 범위로 연다. 인사이트 선택을 저장한 적 없으면 목표 화면이 마지막으로 맞춘 범위
      testWidgets('opens with the wallet scope the reminder follows', (tester) async {
        _useFakeReminders();
        await openHome(tester);
        await SharedPrefsRepository().setGoalReminderWalletIds(const [1]);
        unawaited(
          GoalAmountScreen.pushFromReminder(navigator, () => GoalAmountScreen.reminderViewModel(_widgetsViewModel!)),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<GoalAmountScreen>(find.byType(GoalAmountScreen)).viewModel.walletIds, [1]);
        // 인사이트 선택을 저장했으면 그쪽이 먼저다(인사이트 화면과 같음)
        await SharedPrefsRepository().setHodlInsightsWalletIds(const [2]);
        final saved = GoalAmountScreen.reminderViewModel(_widgetsViewModel!);
        addTearDown(saved.dispose);
        expect(saved.walletIds, [2]);
        await _close(tester);
      });

      testWidgets('does not open a second goal screen when one is already open', (tester) async {
        _useFakeReminders();
        await openHome(tester);
        await tapReminder(tester);
        await tapReminder(tester);
        expect(created, 1);
        expect(find.byType(GoalAmountScreen, skipOffstage: false), findsOneWidget);
        expect(find.byType(HodlInsightsScreen, skipOffstage: false), findsOneWidget);
        await _close(tester);
      });

      testWidgets('closes a sheet open over the goal screen instead of stacking another one', (tester) async {
        _useFakeReminders();
        await openHome(tester);
        await tapReminder(tester);
        await tester.tap(find.byKey(const Key('goal-amount-edit')));
        await tester.pumpAndSettle();
        expect(find.byType(WidgetConfigureSheet), findsOneWidget);

        await tapReminder(tester);
        expect(find.byType(WidgetConfigureSheet), findsNothing);
        expect(created, 1);
        expect(find.byType(GoalAmountScreen), findsOneWidget);
        await _close(tester);
      });
    });

    testWidgets('a goal on one wallet among selected wallets still shows no chips', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        disableAnimations: true,
        screen: (_) => GoalAmountScreen(viewModel: HodlInsightsViewModel(_widgetsViewModel!, walletIds: const [1, 2])),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('goal-amount-wallet-chips')), findsNothing);
      expect(find.byKey(const Key('goal-amount-by-wallet')), findsNothing);
      expect(find.byKey(const ValueKey('goal-segment-combined')), findsOneWidget);
      await _close(tester);
    });

    for (final accessible in [false, true]) {
      testWidgets(
        '${accessible ? 'accessible navigation' : 'reduced motion'} snaps a running highlight and fill to their settled state',
        (tester) async {
          addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
          await _openWidgetsTab(
            tester,
            fake: false,
            size: const Size(400, 800),
            screen:
                (_) => ChangeNotifierProvider(
                  create: (_) => HodlInsightsViewModel(_widgetsViewModel!, initialSection: HodlInsightsSection.utxo),
                  child: const HodlInsightsScreen(),
                ),
          );
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pump(const Duration(milliseconds: 50));
          Color overlay() =>
              (tester
                          .widget<DecoratedBox>(
                            find
                                .descendant(
                                  of: find.byKey(const ValueKey('hodl-insights-highlight-utxo')),
                                  matching: find.byType(DecoratedBox),
                                )
                                .first,
                          )
                          .decoration
                      as BoxDecoration)
                  .color!;
          double reveal() =>
              tester.widget<BalanceByWalletView>(find.byKey(const Key('hodl-insights-balance-by-wallet'))).reveal;
          expect(overlay().a, greaterThan(0));
          expect(reveal(), lessThan(1));
          tester.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(
            disableAnimations: !accessible,
            accessibleNavigation: accessible,
          );
          await tester.pump();
          expect(overlay().a, 0);
          expect(reveal(), 1);
          await tester.pump(const Duration(milliseconds: 1300));
          expect(overlay().a, 0);
          expect(reveal(), 1);
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
          await tester.pump();
          expect(overlay().a, 0);
          expect(reveal(), 1);
          expect(tester.takeException(), isNull);
          await _close(tester);
        },
      );

      testWidgets(
        '${accessible ? 'accessible navigation' : 'reduced motion'} enters with final values and no highlight veil',
        (tester) async {
          await _openWidgetsTab(
            tester,
            fake: false,
            disableAnimations: !accessible,
            accessibleNavigation: accessible,
            screen:
                (_) => ChangeNotifierProvider(
                  create: (_) => HodlInsightsViewModel(_widgetsViewModel!, initialSection: HodlInsightsSection.utxo),
                  child: const HodlInsightsScreen(),
                ),
          );
          await tester.pump(const Duration(milliseconds: 450));
          expect(
            tester.widget<BalanceByWalletView>(find.byKey(const Key('hodl-insights-balance-by-wallet'))).reveal,
            1,
          );
          final box = tester.widget<DecoratedBox>(
            find
                .descendant(
                  of: find.byKey(const ValueKey('hodl-insights-highlight-utxo')),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          );
          expect((box.decoration as BoxDecoration).color!.a, 0);
          expect(tester.takeException(), isNull);
          await _close(tester);
        },
      );
    }

    testWidgets('repeated scroll and edge pulls reuse settled section paint layers', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        size: const Size(400, 800),
        screen:
            (viewModel) => ScrollConfiguration(behavior: const CupertinoScrollBehavior(), child: insights(viewModel)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      final list = find.byKey(const Key('hodl-insights-list'));
      final boundaries = [
        for (final section in HodlInsightsSection.values)
          tester.renderObject<RenderRepaintBoundary>(find.byKey(ValueKey('hodl-insights-repaint-${section.name}'))),
      ];
      for (final boundary in boundaries) {
        boundary.debugResetMetrics();
      }
      for (var attempt = 0; attempt < 3; attempt++) {
        await tester.drag(list, const Offset(0, -100));
        await tester.pumpAndSettle();
        await tester.drag(list, const Offset(0, 240));
        await tester.pumpAndSettle();
      }
      expect(boundaries.first.debugAsymmetricPaintCount, greaterThan(0));
      expect(boundaries.first.debugSymmetricPaintCount, 0, reason: 'scroll moves the cached layer without repainting');
      for (final boundary in boundaries) {
        expect(boundary.debugNeedsPaint, isFalse);
      }
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('bitcoin balance stays informational while its price is loading', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        pricesAvailable: false,
        size: const Size(400, 800),
        screen: (viewModel) {
          final definition = viewModel.registry.byId(HomeItemIds.bitcoinBalanceByFiat)!;
          return Scaffold(
            body: SizedBox(
              width: 172,
              height: 172,
              child: Builder(
                builder:
                    (context) => definition.build(
                      context,
                      const HomeItem(
                        id: 'loading-balance',
                        definitionId: HomeItemIds.bitcoinBalanceByFiat,
                        kind: HomeItemKind.widget,
                        order: 0,
                        span: HomeSpan.small,
                      ),
                    ),
              ),
            ),
          );
        },
      );

      expect(find.byKey(const Key('home-widget-skeleton')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-widget-tap-loading-balance')), findsNothing);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('bitcoin balance stays informational in the editable home grid', (tester) async {
      await _openWidgetsTab(
        tester,
        fake: false,
        size: const Size(400, 800),
        screen:
            (viewModel) => Scaffold(
              body: HomeItemsView(
                configuration: HomeConfiguration(
                  items: const [
                    HomeItem(
                      id: 'balance-grid',
                      definitionId: HomeItemIds.bitcoinBalanceByFiat,
                      kind: HomeItemKind.widget,
                      order: 0,
                      span: HomeSpan.small,
                    ),
                  ],
                ),
                registry: viewModel.registry,
                onMoveToCell: (_, __) {},
                menuItemsOf: (_) => [],
              ),
            ),
      );

      expect(find.byType(BitcoinBalanceByFiatView), findsOneWidget);
      expect(find.byKey(const ValueKey('home-widget-tap-balance-grid')), findsNothing);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    for (final pair in [
      (CoconutThemeVariant.dark, CoconutThemeVariant.light),
      (CoconutThemeVariant.light, CoconutThemeVariant.coconutTheme),
      (CoconutThemeVariant.coconutTheme, CoconutThemeVariant.dark),
    ]) {
      testWidgets('theme changing during actual UTXO Hero keeps landing palette continuous $pair', (tester) async {
        Directory('.omo/evidence/theme-transition-frames').createSync(recursive: true);
        final changes = ValueNotifier(pair.$1);
        addTearDown(changes.dispose);
        await _openWidgetsTab(
          tester,
          fake: false,
          cupertinoShell: true,
          themeChanges: changes,
          captureKey: const ValueKey('theme-hero-capture'),
          size: const Size(344, 800),
          screen:
              (vm) => CupertinoPageScaffold(
                child: HomeCubePager(
                  allFeaturesBuilder: (_) => const SizedBox(),
                  home: Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: 174,
                      height: 174,
                      child: Builder(
                        builder:
                            (context) => vm.registry
                                .byId(HomeItemIds.utxoStatus)!
                                .build(
                                  context,
                                  const HomeItem(
                                    id: 'source',
                                    definitionId: HomeItemIds.utxoStatus,
                                    kind: HomeItemKind.widget,
                                    order: 0,
                                    span: HomeSpan.small,
                                  ),
                                ),
                      ),
                    ),
                  ),
                ),
              ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        changes.value = pair.$2;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 64));
        await tester.tap(find.byKey(const ValueKey('home-widget-tap-source')));
        await tester.pump();
        final colors = <String>[];
        for (var frame = 0; frame < 31; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          final paragraph = tester.renderObject<RenderParagraph>(find.byKey(const Key('hodl-insights-utxo-total')));
          expect(_heroTextOverlaps(tester), isEmpty);
          if (frame >= 29) {
            colors.add(paragraph.text.style!.color.toString());
            await tester.runAsync(() async {
              final image =
                  await tester
                      .renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('theme-hero-capture')))
                      .toImage();
              final png = await image.toByteData(format: ui.ImageByteFormat.png);
              File(
                '.omo/evidence/theme-transition-frames/hero-${pair.$1.name}-${pair.$2.name}-${(frame + 1) * 16}.png',
              ).writeAsBytesSync(png!.buffer.asUint8List());
              image.dispose();
            });
          }
        }
        File(
          '.omo/evidence/theme-transition-hero-${pair.$1.name}-${pair.$2.name}.json',
        ).writeAsStringSync(jsonEncode(colors));
        expect(colors[1], colors[0], reason: '480ms overlay and 496ms landed text must share final palette');
        await tester.pumpAndSettle();
        expect(find.text(t.hodl_insights.total_utxos(count: 2)), findsOneWidget);
        changes.value = pair.$1;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 64));
        Navigator.of(tester.element(find.byKey(const Key('hodl-insights-utxo-total')))).pop();
        for (var frame = 0; frame < 32; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(tester.takeException(), isNull, reason: 'live theme during reverse keeps original Hero context valid');
          final total = find.byKey(const Key('hodl-insights-utxo-total'));
          if (total.evaluate().isNotEmpty) {
            expect(
              tester.renderObject<RenderParagraph>(total).text.toPlainText(),
              t.hodl_insights.total_utxos(count: 2),
              reason: 'live theme reverse preserves already revealed count',
            );
          }
        }
        expect(find.byKey(const ValueKey('home-widget-tap-source')), findsOneWidget);
        changes.value = pair.$2;
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('home-widget-tap-source')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 112));
        Navigator.of(tester.element(find.byKey(const Key('hodl-insights-utxo-total')))).pop();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'theme and interrupted push cancel cleanly');
        expect(find.byKey(const ValueKey('home-widget-tap-source')), findsOneWidget);
        await _close(tester);
      });
    }

    for (final scenario in [
      for (final stall in [160, 240, 320, 400])
        (stall, HomeItemIds.utxoStatus, 'hodl-insights-utxo-total', const Size(414, 896)),
      (400, HomeItemIds.balanceByWallet, 'hodl-insights-balance-by-wallet', const Size(414, 1200)),
      (400, HomeItemIds.transactionActivity, 'hodl-insights-activity', const Size(414, 896)),
    ]) {
      final (stall, definition, targetKey, viewport) = scenario;
      testWidgets('cold first frame stall probe $definition $stall', (tester) async {
        const capture = ValueKey('cold-stall-capture');
        final evidenceDir = Platform.environment['HODL_COLD_EVIDENCE_DIR'];
        if (evidenceDir != null) Directory(evidenceDir).createSync(recursive: true);
        await _openWidgetsTab(
          tester,
          fake: false,
          cupertinoShell: true,
          size: viewport,
          captureKey: capture,
          screen:
              (vm) => CupertinoPageScaffold(
                child: HomeCubePager(
                  allFeaturesBuilder: (_) => const SizedBox(),
                  home: Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: definition == HomeItemIds.utxoStatus ? 174 : 348,
                      height: 174,
                      child: Builder(
                        builder:
                            (context) => vm.registry
                                .byId(definition)!
                                .build(
                                  context,
                                  HomeItem(
                                    id: 'source',
                                    definitionId: definition,
                                    kind: HomeItemKind.widget,
                                    order: 0,
                                    span: definition == HomeItemIds.utxoStatus ? HomeSpan.small : HomeSpan.wide,
                                  ),
                                ),
                      ),
                    ),
                  ),
                ),
              ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(const ValueKey('home-widget-tap-source')));
        await tester.pump();
        final records = <Map<String, Object?>>[];
        var elapsed = 0;
        for (final delta in [
          stall,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
          16,
        ]) {
          elapsed += delta;
          await tester.pump(Duration(milliseconds: delta));
          final total = find.byKey(ValueKey(targetKey));
          final rows = <Map<String, Object?>>[];
          for (final element in total.evaluate()) {
            final p = element.findRenderObject()! as RenderBox;
            final r = MatrixUtils.transformRect(p.getTransformTo(null), Offset.zero & p.size);
            var opacity = 1.0;
            element.visitAncestorElements((e) {
              if (e.widget is FadeTransition) opacity *= (e.widget as FadeTransition).opacity.value;
              return true;
            });
            rows.add({
              'text': p is RenderParagraph ? p.text.toPlainText() : targetKey,
              'rect': [r.left, r.top, r.right, r.bottom],
              'effectiveWidgetOpacity': opacity,
            });
          }
          records.add({'elapsedMs': elapsed, 'rows': rows});
          if (evidenceDir != null && records.length <= 3) {
            await tester.runAsync(() async {
              final image = await tester.renderObject<RenderRepaintBoundary>(find.byKey(capture)).toImage();
              final png = await image.toByteData(format: ui.ImageByteFormat.png);
              File('$evidenceDir/$definition-stall-$stall-$elapsed.png').writeAsBytesSync(png!.buffer.asUint8List());
              image.dispose();
            });
          }
        }
        if (evidenceDir != null) {
          File('$evidenceDir/$definition-stall-$stall.json').writeAsStringSync(jsonEncode(records));
        }
        final visible =
            records
                .where(
                  (f) =>
                      (f['rows'] as List).isNotEmpty &&
                      ((f['rows'] as List).first['effectiveWidgetOpacity'] as double) > .02,
                )
                .toList();
        expect(visible.length, greaterThan(1), reason: 'visible destination samples must not disappear');
        expect((visible.last['elapsedMs'] as int) - (visible[visible.length - 2]['elapsedMs'] as int), 16);
        for (var i = 1; i < visible.length; i++) {
          final prev = (visible[i - 1]['rows'] as List).first['rect'] as List;
          final next = (visible[i]['rows'] as List).first['rect'] as List;
          expect(
            ((next[1] as double) - (prev[1] as double)).abs(),
            lessThan(50),
            reason: 'cold high-opacity destination must not teleport between adjacent16ms frames',
          );
        }
        expect(tester.takeException(), isNull);
        final target = tester.element(find.byKey(ValueKey(targetKey)));
        final position = Scrollable.of(target).position;
        expect(position.pixels, inInclusiveRange(position.minScrollExtent, position.maxScrollExtent));
        if (definition == HomeItemIds.balanceByWallet) {
          final section = tester.getRect(find.byKey(const ValueKey('hodl-insights-repaint-balanceByWallet')));
          final viewportRect = tester.getRect(find.byType(CustomScrollView));
          final balance = tester.getRect(find.byKey(const ValueKey('hodl-insights-repaint-balance')));
          expect(
            (section.center.dy - viewportRect.center.dy).abs() < 1 ||
                (position.pixels == position.minScrollExtent && balance.top - viewportRect.top <= 8),
            isTrue,
            reason: 'the section is centered, or the list rests at the top with no space above the first card',
          );
          final before = position.pixels;
          await tester.drag(find.byKey(ValueKey(targetKey)), const Offset(0, -80));
          await tester.pump();
          expect(position.pixels, greaterThan(before), reason: 'the list still scrolls after initial positioning');
          final sectionFinder = find.byKey(const ValueKey('hodl-insights-repaint-balanceByWallet'));
          final shifted = tester.getRect(sectionFinder);
          final expectedOffset = (position.pixels +
                  shifted.top -
                  viewportRect.top -
                  (viewportRect.height - shifted.height) * .4)
              .clamp(position.minScrollExtent, position.maxScrollExtent);
          await Scrollable.ensureVisible(tester.element(sectionFinder), alignment: .4);
          await tester.pump();
          expect(
            position.pixels,
            closeTo(expectedOffset, 1),
            reason: 'ensureVisible includes the actual leading-space scroll offset',
          );
        }
        await _close(tester);
      });
    }

    for (final variant in CoconutThemeVariant.values) {
      for (final scale in [1.0, 1.3, 2.0]) {
        testWidgets('UTXO Hero landing preserves rendered text and paint continuity $variant ${scale}x', (
          tester,
        ) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final evidenceDir = Platform.environment['HODL_ENTRY_EVIDENCE_DIR'];
          final prefix = '${variant.name}-${scale}x';
          if (evidenceDir != null) Directory(evidenceDir).createSync(recursive: true);
          const capture = ValueKey('utxo-flight-capture');
          await _openWidgetsTab(
            tester,
            fake: false,
            variant: variant,
            cupertinoShell: true,
            size: const Size(344, 800),
            captureKey: capture,
            screen:
                (vm) => CupertinoPageScaffold(
                  child: HomeCubePager(
                    allFeaturesBuilder: (_) => const SizedBox(),
                    home: Align(
                      alignment: Alignment.topCenter,
                      child: SizedBox(
                        width: 174,
                        height: 174,
                        child: Builder(
                          builder:
                              (context) => vm.registry
                                  .byId(HomeItemIds.utxoStatus)!
                                  .build(
                                    context,
                                    const HomeItem(
                                      id: 'source',
                                      definitionId: HomeItemIds.utxoStatus,
                                      kind: HomeItemKind.widget,
                                      order: 0,
                                      span: HomeSpan.small,
                                    ),
                                  ),
                        ),
                      ),
                    ),
                  ),
                ),
          );
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text(t.home_widgets.utxo_count(count: 2)), findsOneWidget);
          if (evidenceDir != null) {
            final source = find.descendant(
              of: find.byKey(const ValueKey('home-widget-tap-source')),
              matching: find.byType(Text),
            );
            File('$evidenceDir/$prefix-source.json').writeAsStringSync(
              jsonEncode([
                for (final element in source.evaluate())
                  {
                    'text': (element.findRenderObject()! as RenderParagraph).text.toPlainText(),
                    'style': (element.findRenderObject()! as RenderParagraph).text.style.toString(),
                  },
              ]),
            );
          }
          await tester.tap(find.byKey(const ValueKey('home-widget-tap-source')));
          await tester.pump();
          final landingPixels = <List<int>>[];
          final records = <Map<String, Object?>>[];
          for (var frame = 0; frame < 50; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
            final finder = find.byKey(const Key('hodl-insights-utxo-total'));
            final values = <Map<String, Object?>>[];
            for (final element in finder.evaluate()) {
              final paragraph = element.findRenderObject()! as RenderParagraph;
              final rect = MatrixUtils.transformRect(paragraph.getTransformTo(null), Offset.zero & paragraph.size);
              values.add({
                'text': paragraph.text.toPlainText(),
                'rect': [rect.left, rect.top, rect.width, rect.height],
                'style': paragraph.text.style.toString(),
              });
            }
            final rowRects = <List<double>>[];
            final rowValues = <List<String>>[];
            for (var row = 0; row < 4; row++) {
              final label = find.descendant(
                of: find.byKey(ValueKey('hodl-insights-utxo-label-$row')),
                matching: find.byType(Text),
              );
              expect(label, findsOneWidget, reason: 'exactly one rendered destination label during flight');
              final paragraph = tester.renderObject<RenderParagraph>(label);
              final rect = MatrixUtils.transformRect(paragraph.getTransformTo(null), Offset.zero & paragraph.size);
              rowRects.add([rect.left, rect.top, rect.width, rect.height]);
              rowValues.add(
                find
                    .descendant(of: find.byKey(ValueKey('hodl-insights-utxo-row-$row')), matching: find.byType(Text))
                    .evaluate()
                    .map((e) => (e.findRenderObject()! as RenderParagraph).text.toPlainText())
                    .toList(),
              );
            }
            expect(values, hasLength(1), reason: 'one visible total per frame');
            records.add({
              'ms': (frame + 1) * 16,
              'total': values,
              'rowRects': rowRects,
              'rowValues': rowValues,
              'textOverlaps': _heroTextOverlaps(tester),
            });
            if ((frame >= 8 && frame <= 22) || (frame >= 26 && frame <= 33)) {
              await tester.runAsync(() async {
                final image = await tester.renderObject<RenderRepaintBoundary>(find.byKey(capture)).toImage();
                if (evidenceDir != null) {
                  final png = await image.toByteData(format: ui.ImageByteFormat.png);
                  File('$evidenceDir/$prefix-${(frame + 1) * 16}.png').writeAsBytesSync(png!.buffer.asUint8List());
                }
                if (frame == 14) {
                  final shuttle = find.byWidgetPredicate(
                    (widget) => widget is Stack && widget.children.whereType<FadeTransition>().length == 2,
                  );
                  final rect = tester.getRect(shuttle);
                  final point = Offset(rect.right - 8, rect.center.dy);
                  final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
                  final offset = (point.dy.floor() * image.width + point.dx.floor()) * 4;
                  final actual = Color.fromARGB(
                    raw!.getUint8(offset + 3),
                    raw.getUint8(offset),
                    raw.getUint8(offset + 1),
                    raw.getUint8(offset + 2),
                  );
                  final expected = HomeCardSurface.of(
                    tester.element(find.byKey(const Key('hodl-insights-utxo-total'))),
                  );
                  expect(actual, expected, reason: 'crossover keeps opaque card paint while text layers exchange');
                }
                if (frame == 29 || frame == 30) {
                  final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
                  final rect = tester.getRect(find.byKey(const Key('hodl-insights-utxo'))).inflate(12);
                  final dots = [
                    for (var row = 0; row < 4; row++)
                      tester.getRect(
                        find.descendant(
                          of: find.byKey(ValueKey('hodl-insights-utxo-row-$row')),
                          matching: find.byWidgetPredicate(
                            (widget) =>
                                widget is Container &&
                                widget.decoration is BoxDecoration &&
                                (widget.decoration! as BoxDecoration).shape == BoxShape.circle,
                          ),
                        ),
                      ),
                  ];
                  // Shuttle compositing changes only circle-edge antialiasing; retain exact text/interior pixels.
                  bool circleEdge(int x, int y) =>
                      dots.any((dot) => ((Offset(x + .5, y + .5) - dot.center).distance - dot.width / 2).abs() <= 1.25);
                  landingPixels.add([
                    for (
                      var y = rect.top.ceil().clamp(0, image.height);
                      y < rect.bottom.floor().clamp(0, image.height);
                      y++
                    )
                      for (
                        var x = rect.left.ceil().clamp(0, image.width);
                        x < rect.right.floor().clamp(0, image.width);
                        x++
                      )
                        if (!circleEdge(x, y))
                          for (var channel = 0; channel < 4; channel++)
                            raw!.getUint8((y * image.width + x) * 4 + channel),
                  ]);
                }
                image.dispose();
              });
            }
          }
          if (evidenceDir != null) File('$evidenceDir/$prefix-trace.json').writeAsStringSync(jsonEncode(records));
          final shownCounts = [
            for (final frame in records)
              int.parse(RegExp(r'\d+').firstMatch((frame['total'] as List).single['text'] as String)!.group(0)!),
          ];
          expect(shownCounts.first, 0, reason: 'selected Home UTXO Hero starts the fill from empty');
          for (var i = 1; i < shownCounts.length; i++) {
            expect(shownCounts[i], greaterThanOrEqualTo(shownCounts[i - 1]), reason: 'fill never goes backwards');
            expect(shownCounts[i], lessThanOrEqualTo(2), reason: 'fill never overshoots the real count');
          }

          expect(
            records.where((frame) => (frame['textOverlaps']! as List).isNotEmpty),
            isEmpty,
            reason: 'source and destination glyphs must never overlap while both painted',
          );
          final before = records[28]['total']! as List<Map<String, Object?>>;
          final after = records[30]['total']! as List<Map<String, Object?>>;
          expect(after.single['text'], before.single['text'], reason: 'landing must not reset visible count');
          expect(after.single['style'], before.single['style'], reason: 'landing must preserve actual text style');
          final landingBefore = records[29]['total']! as List<Map<String, Object?>>;
          expect(after.single['rect'], landingBefore.single['rect'], reason: 'actual total glyph bounds at handoff');
          expect(records[30]['rowRects'], records[29]['rowRects'], reason: 'actual four label glyph bounds at handoff');
          expect(
            landingPixels[1],
            orderedEquals(landingPixels[0]),
            reason: 'actual card paint must not flash at Hero removal',
          );
          await tester.pumpAndSettle();
          expect(
            find.text(t.hodl_insights.total_utxos(count: 2)),
            findsOneWidget,
            reason: 'entry count-up still reaches real data',
          );
          Navigator.of(tester.element(find.byKey(const Key('hodl-insights-list')))).pop();
          await tester.pump();
          for (var frame = 0; frame < 30; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
            expect(_heroTextOverlaps(tester), isEmpty, reason: 'reverse must not overlap source/destination glyphs');
            final total = find.byKey(const Key('hodl-insights-utxo-total'));
            if (total.evaluate().isNotEmpty) {
              final paragraph = tester.renderObject<RenderParagraph>(total);
              expect(
                paragraph.text.toPlainText(),
                t.hodl_insights.total_utxos(count: 2),
                reason: 'reverse flight preserves revealed values',
              );
              expect(
                paragraph.text.style!.decoration,
                TextDecoration.none,
                reason: 'reverse flight inherits Material text',
              );
            }
          }
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('home-widget-tap-source')), findsOneWidget);
          await _close(tester);
        });
      }
    }

    for (final variant in CoconutThemeVariant.values) {
      for (final interrupted in [false, true]) {
        testWidgets('UTXO route smoothly hides and reveals home siblings $variant interrupted=$interrupted', (
          tester,
        ) async {
          final samples = <List<List<int>>>[];
          for (final marker in [const Color(0xFFFF0000), const Color(0xFF00FF00)]) {
            const capture = ValueKey('utxo-flight-capture');
            await _openWidgetsTab(
              tester,
              fake: false,
              variant: variant,
              cupertinoShell: true,
              size: const Size(344, 800),
              captureKey: capture,
              sourceMarkerColor: marker,
              screen:
                  (vm) => CupertinoPageScaffold(
                    child: HomeCubePager(
                      allFeaturesBuilder: (_) => const SizedBox(),
                      home: Align(
                        alignment: Alignment.topCenter,
                        child: SizedBox(
                          width: 174,
                          height: 174,
                          child: Builder(
                            builder:
                                (context) => vm.registry
                                    .byId(HomeItemIds.utxoStatus)!
                                    .build(
                                      context,
                                      const HomeItem(
                                        id: 'source',
                                        definitionId: HomeItemIds.utxoStatus,
                                        kind: HomeItemKind.widget,
                                        order: 0,
                                        span: HomeSpan.small,
                                      ),
                                    ),
                          ),
                        ),
                      ),
                    ),
                  ),
            );

            await tester.pump(const Duration(milliseconds: 300));
            final frames = <List<int>>[];
            Future<void> captureFrame() async {
              await tester.runAsync(() async {
                final image = await tester.renderObject<RenderRepaintBoundary>(find.byKey(capture)).toImage();
                final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
                frames.add(bytes!.buffer.asUint8List().toList());
                image.dispose();
              });
            }

            await captureFrame();
            await tester.tap(find.byKey(const ValueKey('home-widget-tap-source')));
            await tester.pump();
            await captureFrame();
            await tester.pump(const Duration(milliseconds: 16));
            await captureFrame();
            await tester.pump(const Duration(milliseconds: 80));
            await captureFrame();
            await tester.pump(Duration(milliseconds: interrupted ? 16 : 804));
            await captureFrame();
            Navigator.of(tester.element(find.byKey(const Key('hodl-insights-list')))).pop();
            await tester.pump();
            await captureFrame();
            await tester.pump(Duration(milliseconds: interrupted ? 32 : 240));
            await captureFrame();
            await tester.pumpAndSettle();
            await captureFrame();
            expect(find.byKey(const ValueKey('home-widget-tap-source')), findsOneWidget);
            expect(tester.takeException(), isNull);
            samples.add(frames);
            await _close(tester);
          }
          // Changing only a non-Hero sibling's color measures how much of Home is
          // actually painted through the incoming route, independent of its palette.
          final visibility = <int>[];
          for (var frame = 0; frame < samples[0].length; frame++) {
            var changed = 0;
            for (var byte = 0; byte < samples[0][frame].length; byte++) {
              changed += (samples[0][frame][byte] - samples[1][frame][byte]).abs();
            }
            visibility.add(changed);
          }
          final evidenceDir = Platform.environment['HODL_SIBLING_EVIDENCE_DIR'];
          if (evidenceDir != null) {
            Directory(evidenceDir).createSync(recursive: true);
            File(
              '$evidenceDir/${variant.name}-interrupted-$interrupted.json',
            ).writeAsStringSync(jsonEncode({'visibility': visibility}));
          }
          expect(visibility[0], greaterThan(0));
          expect(visibility[1], visibility[0], reason: 'Home siblings must not disappear on the first push frame');
          expect(visibility[2], inExclusiveRange(0, visibility[0]), reason: 'entry gradually hides Home siblings');
          expect(visibility[3], inExclusiveRange(0, visibility[2]), reason: 'entry follows route progress');
          expect(visibility[4], interrupted ? greaterThan(0) : 0, reason: 'only a completed entry fully occludes Home');
          expect(visibility[5], visibility[4], reason: 'starting or interrupting pop must not flash Home siblings');
          expect(
            visibility[6],
            inExclusiveRange(visibility[5], visibility[0]),
            reason: 'return gradually reveals Home siblings before the route is removed',
          );
          expect(visibility[7], visibility[0], reason: 'return restores the exact original Home painting');
        });
      }
    }

    for (final popAt in [const Duration(milliseconds: 112), const Duration(milliseconds: 900)]) {
      testWidgets('UTXO Hero interrupted pop preserves visible progress at $popAt', (tester) async {
        const variant = CoconutThemeVariant.dark;
        const capture = ValueKey('utxo-flight-capture');
        await _openWidgetsTab(
          tester,
          fake: false,
          variant: variant,
          cupertinoShell: true,
          size: const Size(344, 800),
          captureKey: capture,
          screen:
              (vm) => CupertinoPageScaffold(
                child: HomeCubePager(
                  allFeaturesBuilder: (_) => const SizedBox(),
                  home: Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: 174,
                      height: 174,
                      child: Builder(
                        builder:
                            (context) => vm.registry
                                .byId(HomeItemIds.utxoStatus)!
                                .build(
                                  context,
                                  const HomeItem(
                                    id: 'source',
                                    definitionId: HomeItemIds.utxoStatus,
                                    kind: HomeItemKind.widget,
                                    order: 0,
                                    span: HomeSpan.small,
                                  ),
                                ),
                      ),
                    ),
                  ),
                ),
              ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(const ValueKey('home-widget-tap-source')));
        await tester.pump();

        for (var elapsed = 0; elapsed < popAt.inMilliseconds; elapsed += 16) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final total = find.byKey(const Key('hodl-insights-utxo-total'));
        final before = tester.renderObject<RenderParagraph>(total).text.toPlainText();
        Navigator.of(tester.element(find.byKey(const Key('hodl-insights-list')))).pop();
        await tester.pump();
        for (var frame = 0; frame < 32; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(_heroTextOverlaps(tester), isEmpty, reason: 'interrupted flight must not overlap glyph layers');
          if (total.evaluate().isNotEmpty) {
            final paragraph = tester.renderObject<RenderParagraph>(total);
            expect(paragraph.text.toPlainText(), before, reason: 'pop must retain the value visible at interruption');
            expect(paragraph.text.style!.decoration, TextDecoration.none);
          }
        }
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('home-widget-tap-source')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _close(tester);
      });
    }

    for (final target in [
      (
        HomeItemIds.balanceByWallet,
        HomeSpan.wide,
        'hodl-insights-balance-by-wallet',
        HodlInsightsSection.balanceByWallet,
      ),
      (HomeItemIds.transactionActivity, HomeSpan.wide, 'hodl-insights-activity', null),
      (HomeItemIds.savingsGoal, HomeSpan.small, 'hodl-insights-goal', HodlInsightsSection.goal),
      (HomeItemIds.utxoStatus, HomeSpan.small, 'hodl-insights-utxo', HodlInsightsSection.utxo),
    ]) {
      testWidgets('${target.$1} flies into its insights card and back', (tester) async {
        await _openWidgetsTab(
          tester,
          fake: false,
          size: const Size(400, 800),
          screen: (viewModel) {
            final definition = viewModel.registry.byId(target.$1)!;
            return Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: target.$2 == HomeSpan.wide ? 352 : 172,
                  height: 172,
                  child: Builder(
                    builder:
                        (context) => definition.build(
                          context,
                          HomeItem(
                            id: 'source',
                            definitionId: target.$1,
                            kind: HomeItemKind.widget,
                            order: 0,
                            span: target.$2,
                          ),
                        ),
                  ),
                ),
              ),
            );
          },
        );
        await tester.pump(const Duration(milliseconds: 300));

        expect(
          find.byWidgetPredicate((widget) => widget is Hero && widget.tag == insightsHeroTag('source')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('home-widget-tap-source')));
        await tester.pump();
        // Sliver scroll offsets are applied during layout; sample the flight's actual frames.
        // A single 240ms pump skips the layout/tick pair that retargets a moving Hero destination.
        Rect? previousRect;
        for (var frame = 0; frame < 15; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (target.$1 == HomeItemIds.balanceByWallet) {
            final context = tester.element(find.byKey(Key(target.$3)));
            expect(
              HomeCardSurface.of(context),
              context.coconutColors.homeBackground,
              reason: 'the flying wallet card retains its LowerBand surface override',
            );
            expect(
              find.text(t.hodl_insights.total_utxos(count: 0)),
              findsOneWidget,
              reason: 'non-selected UTXO summary retains its original entry count-up',
            );
          }
          final rect = tester.getRect(find.byKey(Key(target.$3)));
          expect(rect.left, greaterThanOrEqualTo(0), reason: '${target.$1} frame $frame');
          expect(rect.right, lessThanOrEqualTo(400), reason: '${target.$1} frame $frame');
          expect(rect.top, greaterThanOrEqualTo(0), reason: '${target.$1} frame $frame');
          expect(rect.bottom, lessThanOrEqualTo(800), reason: '${target.$1} frame $frame');
          if (previousRect != null) {
            expect(rect.top, greaterThanOrEqualTo(previousRect.top - .01), reason: 'flight must not reverse abruptly');
          }
          previousRect = rect;
        }
        expect(tester.takeException(), isNull);
        final targetRect = tester.getRect(find.byKey(Key(target.$3)));
        expect(targetRect.top, lessThan(800), reason: '${target.$1}: $targetRect');
        await tester.pump(HodlInsightsScreen.transitionDuration);
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byKey(Key(target.$3)), findsOneWidget);
        if (target.$4 case final HodlInsightsSection centeredSection) {
          final viewportCenter = tester.getRect(find.byKey(const Key('hodl-insights-list'))).center.dy;
          final highlight = find.byKey(ValueKey('hodl-insights-highlight-${centeredSection.name}'));
          final section = tester.element(highlight).findAncestorWidgetOfExactType<Column>()!;
          final sectionCenter = tester.getRect(find.byWidget(section)).center.dy;
          final list = tester.getRect(find.byKey(const Key('hodl-insights-list')));
          final balance = tester.getRect(find.byKey(const ValueKey('hodl-insights-repaint-balance')));
          final position = Scrollable.of(tester.element(highlight)).position;
          expect(
            (sectionCenter - viewportCenter).abs() < 10 ||
                (position.pixels == position.minScrollExtent && balance.top - list.top <= 8),
            isTrue,
            reason: '${target.$1} should be centered, or rest at the top with no space above the first card',
          );
        }
        expect(
          find.byWidgetPredicate((widget) => widget is Hero && widget.tag == insightsHeroTag('source')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        if (target.$1 == HomeItemIds.balanceByWallet) {
          await tester.pump(const Duration(seconds: 2));
          expect(
            find.text(t.hodl_insights.total_utxos(count: 2)),
            findsOneWidget,
            reason: 'non-selected UTXO summary still completes its delayed count-up',
          );
        }
        Navigator.of(tester.element(find.byKey(const Key('hodl-insights-list')))).pop();
        await tester.pump();
        await tester.pump(HodlInsightsScreen.transitionDuration);
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('home-widget-tap-source')), findsOneWidget);
        await _close(tester);
      });
    }

    test('a long period is drawn with at most the chart point limit and keeps the first and last day', () {
      final values = List.generate(400, (i) => i);
      final sampled = HodlInsightsViewModel.sampleEvenly(values, HodlInsightsViewModel.maxChartPoints);
      expect(sampled.length, HodlInsightsViewModel.maxChartPoints);
      expect(sampled.first, 0);
      expect(sampled.last, 399);
    });

    group('HODL real-font edge contract', () {
      for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
        for (final shortContent in [false, true]) {
          testWidgets(
            '$platform ${shortContent ? "short" : "long"} content preserves bounce across refresh, release and regrab',
            (tester) async {
              final size = Size(platform == TargetPlatform.iOS ? 390 : 360, shortContent ? 4000 : 800);
              const bottomInset = 34.0;
              tester.view.padding = const FakeViewPadding(bottom: bottomInset);
              tester.view.viewPadding = const FakeViewPadding(bottom: bottomInset);
              await _openWidgetsTab(
                tester,
                fake: false,
                size: size,
                platform: platform,
                screen:
                    (viewModel) =>
                        ScrollConfiguration(behavior: const CupertinoScrollBehavior(), child: insights(viewModel)),
              );
              await tester.pumpAndSettle();
              final list = find.byKey(const Key('hodl-insights-list'));
              final position =
                  tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable))).position;
              expect(position.physics, isA<BouncingScrollPhysics>());
              expect(position.maxScrollExtent, shortContent ? 0 : greaterThan(0));
              final viewport = tester.getRect(list);
              expect(viewport.bottom, lessThanOrEqualTo(size.height - bottomInset));
              for (final bottom in [false, true]) {
                final edge = bottom ? position.maxScrollExtent : position.minScrollExtent;
                for (final cancel in [false, true]) {
                  position.jumpTo(edge);
                  await tester.pumpAndSettle();
                  final card = find.byKey(const Key('transaction-activity-summary'));
                  if (bottom) {
                    final bounds = tester.getRect(card);
                    expect(bounds.top, greaterThanOrEqualTo(viewport.top));
                    expect(bounds.bottom, lessThanOrEqualTo(size.height - bottomInset));
                  }
                  final origin = Offset(viewport.left + 6, viewport.center.dy);
                  final gesture = await tester.startGesture(origin);
                  for (var step = 0; step < 6; step++) {
                    await gesture.moveBy(Offset(0, bottom ? -20 : 20));
                    await tester.pump(const Duration(milliseconds: 16));
                  }
                  final held = position.pixels;
                  if (shortContent) {
                    expect(held, edge, reason: 'native physics does not drag content that fits');
                  } else {
                    expect((held - edge).abs(), greaterThan(20), reason: 'keep the original outward pull effect');
                    expect(position.activity, isA<DragScrollActivity>());
                  }
                  final activity = position.activity;
                  final dimensions = [position.minScrollExtent, position.maxScrollExtent, position.viewportDimension];
                  final heldCard = tester.getRect(card);
                  for (var refresh = 0; refresh < 3; refresh++) {
                    _widgetsViewModel!.refresh();
                    await tester.pump(const Duration(milliseconds: 80));
                    expect(
                      position.pixels,
                      closeTo(held, .01),
                      reason: 'same-shaped refresh must not reset a held pull',
                    );
                    expect(position.activity, same(activity));
                    expect(tester.getRect(card), heldCard);
                    expect([
                      position.minScrollExtent,
                      position.maxScrollExtent,
                      position.viewportDimension,
                    ], dimensions);
                  }
                  await tester.pump(const Duration(milliseconds: 250));
                  final simulation = position.physics.createBallisticSimulation(position, 0);
                  if (cancel) {
                    await gesture.cancel();
                  } else {
                    await gesture.up();
                  }
                  final returning = position.activity;
                  var previousDistance = (held - edge).abs();
                  for (var frame = 0; frame < 45; frame++) {
                    if (frame % 3 == 0) _widgetsViewModel!.refresh();
                    await tester.pump(const Duration(milliseconds: 16));
                    final distance = (position.pixels - edge).abs();
                    expect(
                      distance,
                      lessThanOrEqualTo(previousDistance + .01),
                      reason: 'one continuous return, frame $frame',
                    );
                    if (!shortContent && !simulation!.isDone(frame * .016)) {
                      expect(
                        position.pixels,
                        closeTo(simulation.x(frame * .016), .02),
                        reason: 'relayout must not interrupt native spring at frame $frame',
                      );
                      expect(position.activity, same(returning));
                    }
                    previousDistance = distance;
                  }
                  await tester.pumpAndSettle();
                  expect(position.pixels, closeTo(edge, .01));
                  if (!shortContent) {
                    final pull = await tester.startGesture(origin);
                    for (var step = 0; step < 5; step++) {
                      await pull.moveBy(Offset(0, bottom ? -20 : 20));
                      await tester.pump(const Duration(milliseconds: 16));
                    }
                    await tester.pump(const Duration(milliseconds: 250));
                    await pull.up();
                    await tester.pump();
                    await tester.pump(const Duration(milliseconds: 64));
                    final beforeRegrab = position.pixels;
                    final regrab = await tester.startGesture(origin);
                    _widgetsViewModel!.refresh();
                    await tester.pump(const Duration(milliseconds: 64));
                    expect(
                      position.pixels,
                      closeTo(beforeRegrab, .01),
                      reason: 'pointer down must hold the current return position',
                    );
                    for (var step = 0; step < 3; step++) {
                      await regrab.moveBy(Offset(0, bottom ? 60 : -60));
                      await tester.pump(const Duration(milliseconds: 16));
                    }
                    expect(
                      position.pixels,
                      bottom ? lessThan(edge) : greaterThan(edge),
                      reason: 'reverse regrab follows the pointer into the content',
                    );
                    await regrab.cancel();
                    await tester.pumpAndSettle();
                  }
                }
              }
              expect(tester.takeException(), isNull);
              await _close(tester);
            },
          );
        }

        for (final bottom in [false, true]) {
          testWidgets('$platform ${bottom ? "bottom" : "top"} bounce stays held during entry reveal relayout', (
            tester,
          ) async {
            await _openWidgetsTab(
              tester,
              fake: false,
              size: Size(platform == TargetPlatform.iOS ? 390 : 360, 800),
              platform: platform,
              screen:
                  (viewModel) =>
                      ScrollConfiguration(behavior: const CupertinoScrollBehavior(), child: insights(viewModel)),
            );
            final list = find.byKey(const Key('hodl-insights-list'));
            final position =
                tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable))).position;
            final edge = bottom ? position.maxScrollExtent : position.minScrollExtent;
            position.jumpTo(edge);
            await tester.pump(const Duration(milliseconds: 150));
            final viewport = tester.getRect(list);
            final gesture = await tester.startGesture(Offset(viewport.left + 6, viewport.center.dy));
            for (var step = 0; step < 6; step++) {
              await gesture.moveBy(Offset(0, bottom ? -20 : 20));
              await tester.pump(const Duration(milliseconds: 16));
            }
            final held = position.pixels;
            expect((held - edge).abs(), greaterThan(20));
            final activity = position.activity;
            for (var frame = 0; frame < 120; frame++) {
              await tester.pump(const Duration(milliseconds: 16));
              expect(
                position.pixels,
                closeTo(held, .01),
                reason: 'entry reveal frame $frame must not reset held offset',
              );
              expect(position.activity, same(activity));
            }
            await gesture.up();
            await tester.pumpAndSettle();
            expect(position.pixels, closeTo(edge, .01));
            expect(tester.takeException(), isNull);
            await _close(tester);
          });
        }

        testWidgets('$platform native bounce survives a wallet filter changing content extent', (tester) async {
          await _openWidgetsTab(
            tester,
            fake: false,
            size: Size(platform == TargetPlatform.iOS ? 390 : 360, 800),
            platform: platform,
            screen:
                (viewModel) =>
                    ScrollConfiguration(behavior: const CupertinoScrollBehavior(), child: insights(viewModel)),
          );
          await tester.pumpAndSettle();
          final list = find.byKey(const Key('hodl-insights-list'));
          final state = tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable)));
          final position = state.position;
          expect(state.widget.controller, same(PrimaryScrollController.maybeOf(tester.element(list))));
          final viewModel = tester.element(list).read<HodlInsightsViewModel>();
          final viewport = tester.getRect(list);
          for (final ids in [
            <int>[2],
            <int>[1, 2],
          ]) {
            position.jumpTo(position.maxScrollExtent);
            await tester.pumpAndSettle();
            final oldExtent = position.maxScrollExtent;
            final gesture = await tester.startGesture(Offset(viewport.left + 6, viewport.center.dy));
            for (var step = 0; step < 6; step++) {
              await gesture.moveBy(const Offset(0, -20));
              await tester.pump(const Duration(milliseconds: 16));
            }
            expect(position.pixels, greaterThan(oldExtent));
            viewModel.setWalletIds(ids);
            await tester.pump();
            expect(
              position.maxScrollExtent,
              isNot(oldExtent),
              reason: 'fixture must exercise an actual content size change',
            );
            expect(state.position, same(position), reason: 'filter updates retain the scroll position object');
            await gesture.up();
            await tester.pumpAndSettle();
            expect(position.pixels, inInclusiveRange(position.minScrollExtent, position.maxScrollExtent));
            position.jumpTo(position.maxScrollExtent);
            await tester.pumpAndSettle();
            final card = tester.getRect(find.byKey(const Key('transaction-activity-summary')));
            expect(card.bottom, lessThanOrEqualTo(viewport.bottom));
          }
          expect(tester.takeException(), isNull);
          await _close(tester);
        });

        testWidgets('$platform initial section positioning remains visible with native bounce', (tester) async {
          for (final section in HodlInsightsSection.values) {
            await _openWidgetsTab(
              tester,
              fake: false,
              size: Size(platform == TargetPlatform.iOS ? 390 : 360, 800),
              platform: platform,
              screen:
                  (_) => ScrollConfiguration(
                    behavior: const CupertinoScrollBehavior(),
                    child: ChangeNotifierProvider(
                      create: (_) => HodlInsightsViewModel(_widgetsViewModel!, initialSection: section),
                      child: const HodlInsightsScreen(),
                    ),
                  ),
            );
            await tester.pumpAndSettle();
            final viewport = tester.getRect(find.byKey(const Key('hodl-insights-list')));
            final card = tester.getRect(find.byKey(ValueKey('hodl-insights-highlight-${section.name}')));
            expect(card.top, greaterThanOrEqualTo(viewport.top - .01));
            expect(card.bottom, lessThanOrEqualTo(viewport.bottom + .01));
            final position =
                tester
                    .state<ScrollableState>(
                      find.descendant(
                        of: find.byKey(const Key('hodl-insights-list')),
                        matching: find.byType(Scrollable),
                      ),
                    )
                    .position;
            position.jumpTo(position.maxScrollExtent);
            await tester.pumpAndSettle();
            final manuallySelectedOffset = position.pixels;
            _widgetsViewModel!.refresh();
            await tester.pumpAndSettle();
            expect(position.pixels, manuallySelectedOffset, reason: 'refresh must not rerun initial ensureVisible');
            expect(tester.takeException(), isNull);
            await _close(tester);
          }
        });
      }
    });
  });
}

class _FailingInsightsStore extends InMemorySharedPreferencesStore {
  _FailingInsightsStore(
    super.data, {
    required this.throwsOnWrite,
    this.failingKey = SharedPrefKeys.kHodlInsightsWalletIds,
  }) : super.withData();

  final bool throwsOnWrite;

  /// 쓰기를 거절할 키
  final String failingKey;
  bool fail = true;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (fail && key.endsWith(failingKey)) {
      if (throwsOnWrite) throw StateError('storage unavailable');
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}

class _SelectionPreferences extends Fake implements SharedPrefsRepository {
  bool saved = true;
  @override
  bool get hasSavedHodlInsightsWalletSelection => saved;
  final gate = Completer<void>();
  final writes = <List<int>?>[];

  @override
  List<int>? getHodlInsightsWalletIds({List<int>? fallback}) => saved ? [1] : fallback;

  @override
  Future<void> setHodlInsightsWalletIds(List<int>? ids) async {
    writes.add(ids);
    await gate.future;
  }
}

/// 모으기 계획 날짜 표시(yyyy.MM.dd)
String _dotted(DateTime date) =>
    '${date.year}.${date.month.toString().padLeft(2, '0')}.${date.day.toString().padLeft(2, '0')}';

class _FakeReminderScheduler implements GoalReminderScheduler {
  bool grant;
  final List<(GoalReminderSettings, GoalPlanCycle, GoalReminderContent)> scheduled = [];
  List<DateTime> lastTimes = const [];
  int cancels = 0;

  /// 예약마다 keepBooked(참이면 지우지 않고 채우기만)
  final List<bool> keeps = [];
  int settingsOpened = 0;

  _FakeReminderScheduler({this.grant = true});

  @override
  Future<bool?> hasPermission() async => grant;

  @override
  Future<bool> requestPermission() async => grant;

  @override
  Future<void> schedule(
    GoalReminderSettings settings,
    GoalPlanCycle cycle,
    GoalReminderContent content,
    List<DateTime> times, {
    bool keepBooked = false,
  }) async {
    scheduled.add((settings, cycle, content));
    keeps.add(keepBooked);
    lastTimes = times;
  }

  @override
  Future<void> cancel() async => cancels++;

  @override
  Future<void> openSettings() async => settingsOpened++;

  final StreamController<void> tapController = StreamController<void>.broadcast();
  bool launchedFromTap = false;

  @override
  Stream<void> get taps => tapController.stream;

  @override
  Future<bool> consumeLaunchTap() async {
    final launched = launchedFromTap;
    launchedFromTap = false;
    return launched;
  }
}

_FakeReminderScheduler _useFakeReminders({bool grant = true}) {
  final previous = GoalReminderScheduler.instance;
  final fake = _FakeReminderScheduler(grant: grant);
  GoalReminderScheduler.instance = fake;
  addTearDown(() => GoalReminderScheduler.instance = previous);
  return fake;
}
