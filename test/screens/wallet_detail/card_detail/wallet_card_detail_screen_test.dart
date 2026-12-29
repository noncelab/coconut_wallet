import 'package:coconut_wallet/services/payjoin/payjoin_receiver.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:coconut_wallet/screens/wallet_detail/card_detail/wallet_detail_card_carousel.dart';
import 'dart:async';
import 'package:shimmer/shimmer.dart';
import 'dart:convert';
import 'dart:io';

import 'package:coconut_wallet/app.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/model/node/node_provider_state.dart';
import 'package:coconut_wallet/model/node/wallet_update_info.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_background.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/wallet_appearance_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:coconut_wallet/utils/utxo_tier_theme.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/wallet_appearance_repository.dart';
import 'package:coconut_wallet/screens/wallet_detail/card_detail/wallet_card_detail_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/wallet/wallet_background_photo_store.dart';
import 'package:coconut_wallet/widgets/features/wallet/card/wallet_card_background.dart';
import 'package:coconut_wallet/screens/home/wallet_balance_history_screen.dart';
import 'package:coconut_wallet/widgets/wallet_balance_history_chart.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/widgets/features/wallet/card/wallet_security_banner.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coconut_wallet/widgets/features/payjoin/payjoin_status_mark.dart';
import 'package:coconut_wallet/widgets/features/payjoin/payjoin_receive_status.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_price.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_extension.dart';

import '../../../mock/transaction_mock.dart';
import '../../../mock/utxo_mock.dart';
import '../../../mock/wallet_mock.dart';
import 'package:coconut_wallet/repository/realm/converter/utxo.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/activity_widget_views.dart';

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  final List<WalletItemBase> wallets;
  List<UtxoState> utxos = const [];
  List<TransactionRecord> transactions = const [];
  final Map<int, int> balances = {};

  _Wallets(this.wallets);

  @override
  WalletLoadState get walletLoadState => WalletLoadState.loadCompleted;
  @override
  late final ValueNotifier<WalletLoadState> walletLoadStateNotifier = ValueNotifier(WalletLoadState.loadCompleted);
  @override
  late final ValueNotifier<List<WalletItemBase>> walletItemListNotifier = ValueNotifier(wallets);
  @override
  List<WalletItemBase> get walletItemList => wallets;
  @override
  WalletItemBase getWalletById(int id) => wallets.firstWhere((wallet) => wallet.id == id);
  @override
  Balance getWalletBalance(int walletId) => Balance(balances[walletId] ?? walletId * 10000000, 0);
  @override
  List<TransactionRecord> getTransactionRecordList(int walletId) => transactions;
  @override
  List<UtxoState> getUtxoList(int walletId) => utxos;

  void setHotWalletBackup(int index, {required bool verified}) {
    final wallet = wallets[index];
    wallets[index] = SinglesigWalletItem(
      id: wallet.id,
      name: wallet.name,
      descriptor: wallet.descriptor,
      colorIndex: wallet.colorIndex,
      iconIndex: wallet.iconIndex,
      hotWalletMetadata: HotWalletMetadata(
        walletId: wallet.id,
        secureStorageKey: 'test',
        masterFingerprint: '12345678',
        derivationPath: 'test',
        accountIndex: 0,
        backupVerified: verified,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.now(),
      ),
    );
    notifyListeners();
  }
}

class _Transactions extends Fake with ChangeNotifier implements TransactionProvider {
  final loadedWalletIds = <int>[];

  @override
  void initTxList(int walletId) => loadedWalletIds.add(walletId);
  @override
  List<TransactionRecord> get txList => const [];
}

class _Node extends Fake with ChangeNotifier implements NodeProvider {
  final bool syncing;
  _Node({this.syncing = false});
  @override
  NodeProviderState get state =>
      syncing
          ? const NodeProviderState(nodeSyncState: NodeSyncState.syncing, registeredWallets: {})
          : NodeProviderState.initial();
  @override
  Stream<WalletUpdateInfo> getWalletStateStream(int walletId) => const Stream.empty();
  @override
  Stream<NodeSyncState> get syncStateStream => const Stream.empty();
  @override
  final ValueNotifier<BlockTimestamp?> currentBlockNotifier = ValueNotifier(null);
  @override
  Future<bool> refreshWallet(WalletItemBase walletItem) async => true;
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  BitcoinUnit get currentUnit => BitcoinUnit.btc;
  @override
  FiatCode get selectedFiat => FiatCode.KRW;
  @override
  List<int> get walletOrder => const [];
  @override
  bool get isFakeBalanceActive => false;
  @override
  UtxoTierTheme get utxoTierTheme => UtxoTierThemes.pastelWallet;
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  int? getBitcoinPriceForFiat(FiatCode fiatCode) => 100000000;
  @override
  String getFiatPrice(int satoshiAmount, {FiatCode? fiatCode, bool showCurrencySymbol = true}) => '₩ $satoshiAmount';
}

class _Connectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  @override
  bool get isInternetOn => true;
}

class _Auth extends Fake with ChangeNotifier implements AuthProvider {
  _Auth(this.isAuthEnabled);

  @override
  final bool isAuthEnabled;
}

class _Analytics extends Fake implements AnalyticsService {
  final events = <String>[];

  @override
  Future<void> logEvent({required String eventName, Map<String, Object>? parameters}) async => events.add(eventName);
}

void main() {
  late _Wallets walletProvider;
  late WalletAppearanceProvider appearances;
  late _Analytics analytics;
  late _Transactions transactions;
  late List<String> pushedRoutes;

  setUpAll(() => CoconutWalletApp.kFaucetHost = 'https://faucet.invalid');

  setUp(() async {
    SharedPreferences.setMockInitialValues({SharedPrefKeys.kBalanceHistoryGestureGuideDismissed: true});
    final prefs = SharedPrefsRepository()..setSharedPreferencesForTest(await SharedPreferences.getInstance());
    walletProvider = _Wallets([
      WalletMock.createSingleSigWalletItem(id: 1, name: 'First'),
      WalletMock.createSingleSigWalletItem(id: 2, name: 'Second'),
    ]);
    appearances = WalletAppearanceProvider(
      repository: WalletAppearanceRepository(prefs),
      photoStore: WalletBackgroundPhotoStore(),
    );
    analytics = _Analytics();
    transactions = _Transactions();
    pushedRoutes = [];
  });

  Future<void> pump(
    WidgetTester tester, {
    int id = 1,
    bool syncing = false,
    bool isAuthEnabled = true,
    bool focusRecentTransactions = false,
    String? focusedTransactionHash,
    Size size = const Size(390, 1400),
    CoconutThemeVariant variant = CoconutThemeVariant.light,
    double textScale = 1,
    bool pushed = false,
    PayjoinSessionManager? payjoinSessions,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final screen = WalletCardDetailScreen(
      id: id,
      focusRecentTransactions: focusRecentTransactions,
      focusedTransactionHash: focusedTransactionHash,
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<WalletProvider>.value(value: walletProvider),
          ChangeNotifierProvider<TransactionProvider>.value(value: transactions),
          ChangeNotifierProvider<NodeProvider>.value(value: _Node(syncing: syncing)),
          ChangeNotifierProvider<PreferenceProvider>.value(value: _Preferences()),
          ChangeNotifierProvider<PriceProvider>.value(value: _Prices()),
          ChangeNotifierProvider<ConnectivityProvider>.value(value: _Connectivity()),
          ChangeNotifierProvider<AuthProvider>.value(value: _Auth(isAuthEnabled)),
          ChangeNotifierProvider<WalletAppearanceProvider>.value(value: appearances),
          Provider<AnalyticsService>.value(value: analytics),
          ChangeNotifierProvider<PayjoinSessionManager>.value(value: payjoinSessions ?? _PayjoinSessions()),
          Provider<UtxoRepository>.value(value: _Utxos()),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: variant),
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
                child: child!,
              ),
          home:
              pushed
                  ? Builder(
                    builder:
                        (context) => TextButton(
                          onPressed:
                              () => Navigator.of(
                                context,
                              ).push(PageRouteBuilder<void>(pageBuilder: (_, __, ___) => screen)),
                          child: const Text('open'),
                        ),
                  )
                  : screen,
          onGenerateRoute: (settings) {
            pushedRoutes.add(settings.name!);
            return MaterialPageRoute(settings: settings, builder: (_) => const Scaffold());
          },
        ),
      ),
    );
    await tester.pump();
    if (pushed) {
      await tester.tap(find.text('open'));
      await tester.pump();
    }
  }

  testWidgets('syncing keeps detail balance readable without a flashing shader', (tester) async {
    await pump(tester, syncing: true);
    final card = find.byKey(const ValueKey('wallet-detail-card-1'));
    expect(card, findsOneWidget);
    expect(find.descendant(of: card, matching: find.byType(Shimmer)), findsNothing);
  });

  testWidgets('real fonts: large detail card keeps chart, neighbor and collapse geometry', (tester) async {
    await tester.runAsync(() async {
      for (final family in ['Pretendard', 'SpaceGrotesk']) {
        final loader = FontLoader(family);
        for (final weight in ['Regular', 'Bold']) {
          loader.addFont(
            Future.value(ByteData.sublistView(File('assets/fonts/$family-$weight.ttf').readAsBytesSync())),
          );
        }
        await loader.load();
      }
    });
    await pump(tester, size: const Size(320, 700), textScale: 1.3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final front = find.byKey(const ValueKey('wallet-detail-card-1'));
    final cardRect = tester.getRect(front);
    await tester.tap(find.byKey(const Key('wallet-detail-action-chart')).hitTestable());
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const Key('wallet-detail-chart-card'))), cardRect);
    await tester.tap(find.byKey(const Key('wallet-detail-chart-back')));
    await tester.pumpAndSettle();
    expect(tester.getRect(front), cardRect);
    await tester.drag(find.byKey(const Key('wallet-detail-carousel')), const Offset(-280, 0));
    await tester.pumpAndSettle();
    final neighborRect = tester.getRect(find.byKey(const ValueKey('wallet-detail-card-2')));
    expect(neighborRect, rectMoreOrLessEquals(cardRect, epsilon: 1e-8));
    final scroll = tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
    scroll.jumpTo(cardRect.height * 0.425);
    await tester.pump();
    final collapsed = find.byKey(const Key('wallet-detail-appbar-balance'));
    final opacity = tester.widget<Opacity>(find.ancestor(of: collapsed, matching: find.byType(Opacity)).first);
    final evidence = Platform.environment['DETAIL_FONT_EVIDENCE_DIR'];
    if (evidence != null) {
      Directory(evidence).createSync(recursive: true);
      File('$evidence/screen-integration.json').writeAsStringSync(
        jsonEncode({
          'cardHeight': cardRect.height,
          'neighborEdgeDeltas': [
            neighborRect.left - cardRect.left,
            neighborRect.top - cardRect.top,
            neighborRect.right - cardRect.right,
            neighborRect.bottom - cardRect.bottom,
          ],
          'scrollOffset': scroll.offset,
          'collapseOpacity': opacity.opacity,
        }),
      );
    }
    expect(opacity.opacity, closeTo(Curves.easeInOutCubic.transform(0.5), 1e-8));
    scroll.jumpTo(0);
    await tester.pump();
    expect(collapsed, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows the focused wallet card, UTXO and recent transaction sections', (tester) async {
    await pump(tester);

    expect(find.byKey(const ValueKey('wallet-detail-card-1')), findsOneWidget);
    expect(find.byKey(const Key('wallet-detail-utxo-header')), findsOneWidget);
    expect(find.byKey(const Key('wallet-detail-transactions-header')), findsOneWidget);
    expect(find.byKey(const Key('wallet-detail-payjoin-header')), findsNothing);
    expect(find.byKey(const Key('wallet-detail-move-to-vault')), findsNothing);
    expect(tester.widget<RecentTransactionsView>(find.byType(RecentTransactionsView)).showWalletName, isFalse);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('wallet-detail-card-1')),
        matching: find.byKey(const Key('wallet-card-glyph-watch-only')),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('lists every Payjoin in progress under its own section', (tester) async {
    walletProvider.transactions = [
      TransactionMock.createMockTransactionRecord(transactionHash: 'tx', timestamp: DateTime.now()),
    ];
    await pump(
      tester,
      payjoinSessions: _PayjoinSessions(
        receives: {
          'a': const PayjoinReceiveNeedsSignature('psbt-a'),
          'b': const PayjoinReceiveNeedsSignature('psbt-b'),
          'c': const PayjoinReceiveProposalSent('txid'),
        },
        sends: const ['d', 'e'],
      ),
    );

    expect(find.byKey(const Key('wallet-detail-payjoin-header')), findsOneWidget);
    expect(find.byKey(const ValueKey('payjoin-receive-sign')), findsNWidgets(2));
    expect(find.byKey(const ValueKey('payjoin-receive-stop')), findsOneWidget);
    expect(find.byKey(const ValueKey('payjoin-send-now')), findsNWidgets(2));
    final card = tester.getRect(find.byKey(const Key('wallet-detail-payjoin-card')));
    final transactions = tester.getRect(find.byType(RecentTransactionsView));
    expect((card.left, card.right), (transactions.left, transactions.right));
    final txRow = find.byKey(const ValueKey('recent-transactions-row-0'));
    final txIcon = tester.getRect(find.descendant(of: txRow, matching: find.byType(SvgPicture)).first);
    final txText = tester.getRect(find.descendant(of: txRow, matching: find.byType(Text)).first).left;
    for (final title in [t.payjoin.receive.needs_sign, t.payjoin.send.interrupted]) {
      final row = find.ancestor(of: find.text(title).first, matching: find.byType(PayjoinStatusPanel));
      final mark = tester.getRect(find.descendant(of: row, matching: find.byType(PayjoinStatusMark)));
      expect(mark.center.dx, closeTo(txIcon.center.dx, 0.5));
      expect(tester.getRect(find.text(title).first).left, closeTo(txText, 0.5));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('chart card flips in place and opens one week history for the focused wallet', (tester) async {
    await SharedPrefsRepository().setWalletTargetSats(2, 50000000);
    await pump(tester, id: 2);
    await tester.pumpAndSettle();
    expect(find.byType(WalletBalanceHistoryChart), findsNothing);
    final front = find.byKey(const ValueKey('wallet-detail-card-2'));
    final frontRect = tester.getRect(front);
    expect(find.descendant(of: front, matching: find.byKey(const Key('wallet-detail-action-details'))), findsNothing);
    await tester.tap(find.byKey(const Key('wallet-detail-action-chart')).hitTestable());
    await tester.pump(const Duration(milliseconds: 150));
    final transform = tester.widget<Transform>(
      find.ancestor(of: front, matching: find.byKey(const Key('wallet-detail-card-flip'))).first,
    );
    expect(transform.transform.entry(3, 2), isNot(0));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const Key('wallet-detail-chart-card'))), frontRect);
    final chart = tester.widget<WalletBalanceHistoryChart>(find.byType(WalletBalanceHistoryChart));
    expect(chart.targetSats, 50000000);
    expect(chart.cardPresentation, isTrue);
    expect(chart.points.last.balance, 20000000);
    expect(chart.points.length, HomeWidgetPeriod.week.days);
    final previewLine = tester.widget<HomeSparkline>(
      find.descendant(of: find.byType(WalletBalanceHistoryChart), matching: find.byType(HomeSparkline)),
    );
    expect(previewLine.selectedIndex, isNull);
    expect(
      find.descendant(of: find.byKey(const Key('wallet-balance-chart-value-axis')), matching: find.byType(Text)),
      findsNWidgets(3),
    );
    expect(
      find.descendant(of: find.byKey(const Key('wallet-balance-chart-dates')), matching: find.byType(Text)),
      findsNWidgets(3),
    );
    expect(
      tester.getTopLeft(find.byKey(const Key('wallet-balance-chart-dates'))).dy,
      lessThan(tester.getTopLeft(find.byType(HomeSparkline)).dy),
    );
    expect(find.byKey(const Key('wallet-detail-balance-goal')), findsOneWidget);
    await tester.tap(find.byKey(const Key('wallet-detail-balance-history')));
    await tester.pumpAndSettle();
    final history = tester.widget<WalletBalanceHistoryScreen>(find.byType(WalletBalanceHistoryScreen));
    expect(find.byKey(const ValueKey('balance-history-wallet-all')), findsNothing);
    expect(find.byKey(const ValueKey('balance-history-wallet-1')), findsNothing);
    expect(find.text(t.wallet_balance_history_screen.period_summary), findsOneWidget);
    expect(history.viewModel.walletIds, [2]);
    expect(history.viewModel.balancePeriod, HomeWidgetPeriod.week);
    expect(find.byKey(const Key('balance-history-wallet-chips')), findsNothing);
    expect(find.byKey(const ValueKey('balance-history-wallet-2')), findsNothing);
    Navigator.of(tester.element(find.byType(WalletBalanceHistoryScreen))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('wallet-detail-chart-back')));
    await tester.pumpAndSettle();
    expect(front, findsOneWidget);
    expect(find.byKey(const Key('wallet-detail-chart-card')), findsNothing);
    await tester.tap(find.byKey(const Key('wallet-detail-action-chart')).hitTestable());
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(const Key('wallet-detail-carousel')), const Offset(300, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('wallet-detail-action-chart')).hitTestable());
    await tester.pumpAndSettle();
    final switchedChart = tester.widget<WalletBalanceHistoryChart>(find.byType(WalletBalanceHistoryChart));
    expect(switchedChart.points.last.balance, 10000000);
    expect(switchedChart.targetSats, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chart goal summary updates its completion percentage', (tester) async {
    await SharedPrefsRepository().setWalletTargetSats(1, 10000000);
    await pump(tester);
    await tester.tap(find.byKey(const Key('wallet-detail-action-chart')).hitTestable());
    await tester.pumpAndSettle();
    final label = find.byKey(const Key('wallet-detail-balance-goal'));
    final trendButton = find.byKey(const Key('wallet-detail-balance-history'));
    final trendText = find.descendant(of: trendButton, matching: find.byType(Text));
    expect(tester.getTopLeft(trendText).dx, closeTo(tester.getTopLeft(label).dx, 0.01));
    expect(tester.getTopLeft(trendButton).dx, closeTo(tester.getTopLeft(label).dx - 8, 0.01));
    expect(tester.widget<InkWell>(trendButton).borderRadius, BorderRadius.circular(12));
    expect(tester.widget<Text>(label).data, endsWith('100%'));
    for (final balance in [15000000, 5000000]) {
      walletProvider.balances[1] = balance;
      walletProvider.walletItemListNotifier.notifyListeners();
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(label).data, endsWith('${balance ~/ 100000}%'));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('chart card has no goal when the focused wallet has no target', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('wallet-detail-action-chart')).hitTestable());
    await tester.pumpAndSettle();
    expect(tester.widget<WalletBalanceHistoryChart>(find.byType(WalletBalanceHistoryChart)).targetSats, isNull);
    expect(find.byKey(const Key('wallet-detail-balance-goal')), findsNothing);
  });

  testWidgets('chart card fits a narrow dark screen in English with reduced motion', (tester) async {
    final previousLocale = LocaleSettings.currentLocale;
    LocaleSettings.setLocale(AppLocale.en);
    addTearDown(() => LocaleSettings.setLocale(previousLocale));
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await SharedPrefsRepository().setWalletTargetSats(1, 10000000);
    await pump(tester, size: const Size(320, 900), variant: CoconutThemeVariant.dark);
    expect(tester.takeException(), isNull);
    final chartButtonSize = tester.getSize(find.byKey(const Key('wallet-detail-action-chart')).hitTestable());
    await tester.tap(find.byKey(const Key('wallet-detail-action-chart')).hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Wallet Card'), findsNothing);
    expect(tester.getSize(find.byKey(const Key('wallet-detail-chart-back'))), chartButtonSize);
    expect(find.text('View balance trend'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('wallet-detail-chart-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('wallet-detail-card-1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final unbacked in [false, true]) {
    testWidgets('home transaction entry scrolls and highlights with unbacked warning: $unbacked', (tester) async {
      if (unbacked) {
        walletProvider.setHotWalletBackup(0, verified: false);
      }
      walletProvider.transactions = [
        TransactionMock.createMockTransactionRecord(transactionHash: 'selected', timestamp: DateTime.now()),
        TransactionMock.createMockTransactionRecord(transactionHash: 'other', timestamp: DateTime.now()),
      ];
      await pump(tester, size: const Size(390, 800), focusRecentTransactions: true, focusedTransactionHash: 'selected');
      final scroll = tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(); // Apply the measured, expanded card height before automatic scrolling.
      await tester.pump(const Duration(milliseconds: 249));
      await tester.pump();
      expect(scroll.offset, 0);
      final initialExtent = scroll.position.maxScrollExtent;
      if (unbacked) {
        expect(find.byKey(const Key('wallet-security-banner')), findsOneWidget);
        expect(find.byKey(const Key('wallet-settings-backup-dot')), findsOneWidget);
      }
      var highlighted = false;
      var peaks = 0;
      var previousAlpha = 0.0;
      var rising = false;
      for (var frame = 0; frame < 45; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(scroll.position.maxScrollExtent, closeTo(initialExtent, 1));
        expect(scroll.offset, inInclusiveRange(scroll.position.minScrollExtent, scroll.position.maxScrollExtent));
        final row = find.byKey(const ValueKey('recent-transaction-highlight-selected'));
        if (row.evaluate().isNotEmpty) {
          final decoration = tester.widget<DecoratedBox>(row).decoration as BoxDecoration;
          expect(decoration.border, isNull);
          final alpha = decoration.color?.a ?? 0;
          highlighted |= alpha > 0;
          if (alpha > previousAlpha) rising = true;
          if (alpha < previousAlpha && rising) {
            peaks++;
            rising = false;
          }
          previousAlpha = alpha;
        }
        expect(find.byKey(const ValueKey('recent-transaction-highlight-other')), findsNothing);
      }
      expect(highlighted, isTrue);
      expect(peaks, 1);
      final header = find.byKey(const Key('wallet-detail-transactions-header'));
      expect(tester.getRect(header).top, greaterThanOrEqualTo(kToolbarHeight));
      expect(tester.getRect(header).bottom, lessThan(800));
      final decoration =
          tester.widget<DecoratedBox>(find.byKey(const ValueKey('recent-transaction-highlight-selected'))).decoration
              as BoxDecoration;
      expect(decoration.color!.a, 0);
      expect(find.byKey(const Key('wallet-detail-transactions-highlight')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final balance in [0, 1]) {
    testWidgets('remembered backup dismissal with app lock off and balance $balance', (tester) async {
      await SharedPrefsRepository().setInt(
        SharedPrefKeys.kUnbackedHotWalletWarningDismissedAt,
        DateTime.now().millisecondsSinceEpoch,
      );
      walletProvider.balances[1] = balance;
      walletProvider.setHotWalletBackup(0, verified: false);
      await pump(tester, isAuthEnabled: false);
      await tester.pumpAndSettle();
      expect(find.text(t.wallet_home_screen.unbacked_hot_wallet_warning.title).hitTestable(), findsNothing);
      expect(
        find.text(t.wallet_home_screen.app_lock_warning.title).hitTestable(),
        balance > 0 ? findsOneWidget : findsNothing,
      );
      expect(find.byKey(const Key('wallet-settings-backup-dot')), balance > 0 ? findsOneWidget : findsNothing);
    });
  }

  for (final nextNeedsBackup in [false, true]) {
    testWidgets('security strip hides throughout carousel movement and returns after settling: $nextNeedsBackup', (
      tester,
    ) async {
      for (var index = 0; index < (nextNeedsBackup ? 2 : 1); index++) {
        walletProvider.setHotWalletBackup(index, verified: false);
      }
      await pump(tester);
      // The viewport must track the card in this frame, rather than clipping one frame behind.
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        final container = find.byKey(const ValueKey('wallet-detail-card-container-1'));
        final carousel = find.byKey(const Key('wallet-detail-carousel'));
        expect(tester.getSize(carousel).height, closeTo(tester.getSize(container).height + 16, 0.1));
      }
      await tester.pumpAndSettle();
      final strip = find.byKey(const Key('wallet-security-banner'));
      expect(find.descendant(of: find.byKey(const Key('wallet-detail-carousel')), matching: strip), findsOneWidget);
      final banner = find.byType(WalletSecurityBanner);
      final sizeTransition = find.descendant(of: banner, matching: find.byType(SizeTransition));
      double progress() => tester.widget<SizeTransition>(sizeTransition).sizeFactor.value;
      expect(progress(), 1);
      expect(tester.getSize(strip).height, 40);
      final card = find.byKey(const ValueKey('wallet-detail-card-1'));
      expect(tester.widget<WalletDetailCard>(card).borderRadius.bottomLeft, Radius.zero);
      final container = find.byKey(const ValueKey('wallet-detail-card-container-1'));
      expect(
        tester.widget<ClipRRect>(container).borderRadius,
        const BorderRadius.vertical(top: Radius.circular(28), bottom: Radius.circular(16)),
      );
      expect(find.descendant(of: container, matching: strip), findsOneWidget);
      expect(find.descendant(of: container, matching: card), findsOneWidget);
      expect(tester.getSize(container).height, closeTo(tester.getSize(card).height + 40, 0.1));
      expect(tester.getTopLeft(strip).dy, closeTo(tester.getBottomLeft(card).dy, 0.1));
      final top = tester.getTopLeft(strip).dy;
      final colors = tester.element(banner).coconutColors;
      expect(tester.widget<Material>(strip).color, colors.appLockWarningBackground);
      expect(find.byKey(const Key('wallet-settings-backup-dot')), findsOneWidget);
      final gesture = await tester.startGesture(tester.getCenter(find.byKey(const Key('wallet-detail-carousel'))));
      await gesture.moveBy(const Offset(-30, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(progress(), 0);
      // Even after the focused wallet changes, a held drag must keep the strip hidden.
      await gesture.moveBy(const Offset(-240, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(progress(), 0);
      expect(find.byKey(const Key('wallet-settings-backup-dot')), nextNeedsBackup ? findsOneWidget : findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(progress(), nextNeedsBackup ? 1 : 0);
      if (nextNeedsBackup) {
        expect(tester.getTopLeft(strip).dy, top);
        // A canceled swipe must restore this same wallet after snapping back.
        final canceled = await tester.startGesture(tester.getCenter(find.byKey(const Key('wallet-detail-carousel'))));
        await canceled.moveBy(const Offset(30, 0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await canceled.up();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 220));
        await tester.pumpAndSettle();
        expect(progress(), 1);
        await tester.tap(find.byKey(const Key('wallet-security-banner-close')));
        await tester.pumpAndSettle();
        expect(progress(), 0);
        expect(find.byKey(const Key('wallet-settings-backup-dot')), findsOneWidget);
        final restoredCard = find.byKey(const ValueKey('wallet-detail-card-2'));
        final restoredContainer = find.byKey(const ValueKey('wallet-detail-card-container-2'));
        expect(
          tester.widget<ClipRRect>(restoredContainer).borderRadius,
          const BorderRadius.vertical(top: Radius.circular(28), bottom: Radius.circular(28)),
        );
        expect(tester.getSize(restoredContainer).height, closeTo(tester.getSize(restoredCard).height, 0.1));
        walletProvider.setHotWalletBackup(1, verified: true);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('wallet-settings-backup-dot')), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('opens on the wallet it was entered with', (tester) async {
    await pump(tester, id: 2);

    final carousel = tester.widget<PageView>(find.byKey(const Key('wallet-detail-carousel')));
    expect(carousel.controller!.initialPage, 1);
  });

  testWidgets('a pushed detail keeps the entered card focused and its actions tappable', (tester) async {
    walletProvider = _Wallets([
      WalletMock.createSingleSigWalletItem(id: 1, name: 'First'),
      WalletMock.createSingleSigWalletItem(id: 2, name: 'Second'),
      WalletMock.createSingleSigWalletItem(id: 3, name: 'Third'),
    ]);
    await pump(tester, id: 3, pushed: true);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('wallet-detail-action-receive')).hitTestable());
    await tester.pumpAndSettle();
    expect(pushedRoutes, [AppRouteNames.receiveAddress]);
  });

  testWidgets('flipping the card wheel focuses the next wallet and its background', (tester) async {
    await appearances.setBackground(2, const WalletSkinBackground('mint'));
    await pump(tester);
    expect(find.byType(WalletCardBackground), findsNothing);

    await tester.drag(find.byKey(const Key('wallet-detail-carousel')), const Offset(-300, 0));
    await tester.pumpAndSettle();

    expect(find.byType(WalletCardBackground), findsWidgets);
  });

  testWidgets('card actions open receive, send, organize and details', (tester) async {
    await pump(tester);

    for (final key in ['receive', 'send', 'organize', 'details']) {
      await tester.tap(find.byKey(Key('wallet-detail-action-$key')).first);
      await tester.pumpAndSettle();
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
    }

    expect(pushedRoutes, [
      AppRouteNames.receiveAddress,
      AppRouteNames.send,
      AppRouteNames.utxoOrganizer,
      AppRouteNames.walletInfo,
    ]);
  });

  testWidgets('section headers open the UTXO overview and transaction list', (tester) async {
    walletProvider.utxos = [mapRealmToUtxoState(UtxoMock.createMockUtxo(walletId: 1, address: 'a', amount: 1000))];
    walletProvider.transactions = [TransactionMock.createMockTransactionRecord()];
    await pump(tester);

    await tester.tap(
      find.descendant(of: find.byKey(const Key('wallet-detail-utxo-header')), matching: find.byType(GestureDetector)),
    );
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('wallet-detail-transactions-header')),
        matching: find.byType(GestureDetector),
      ),
    );
    await tester.pumpAndSettle();

    expect(pushedRoutes, [AppRouteNames.utxoOverview, AppRouteNames.transactionList]);
  });

  testWidgets('the default background fills the whole screen with the wallet list background color', (tester) async {
    await pump(tester);

    final screen = tester.getSize(find.byType(WalletCardDetailScreen));
    final background = find.byWidgetPredicate((widget) => widget is ColoredBox && widget.child == null);
    expect(tester.getSize(background.first), screen);
    final colors = tester.element(find.byType(WalletCardDetailScreen)).coconutColors;
    expect(tester.widget<ColoredBox>(background.first).color, colors.homeBackground);
  });

  testWidgets('pulling down reloads the focused wallet', (tester) async {
    await pump(tester);
    expect(transactions.loadedWalletIds, [1]);

    await tester.fling(find.byKey(const Key('wallet-detail-carousel')), const Offset(0, 400), 1500);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(transactions.loadedWalletIds, [1, 1]);
  });

  testWidgets('the UTXO card uses the same summary as Hodl Insights', (tester) async {
    walletProvider.utxos = [
      UtxoMock.createMockUtxoState(id: 'u20000000', amount: 20000000),
      UtxoMock.createMockUtxoState(id: 'u2000000', amount: 2000000),
      UtxoMock.createMockUtxoState(id: 'u3000000', amount: 3000000),
      UtxoMock.createMockUtxoState(id: 'u50000', amount: 50000),
    ];
    await pump(tester);

    expect(find.byKey(const Key('wallet-detail-utxo')), findsOneWidget);
    expect(find.text(t.hodl_insights.total_utxos(count: 4)), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const ValueKey('wallet-detail-utxo-count-1')), matching: find.text('2 (50.0%)')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('"more" is disabled when there are no UTXOs or transactions', (tester) async {
    await pump(tester);

    await tester.tap(find.byKey(const ValueKey(('more', Key('wallet-detail-utxo-header')))));
    await tester.tap(find.byKey(const ValueKey(('more', Key('wallet-detail-transactions-header')))));
    await tester.pumpAndSettle();

    expect(pushedRoutes, isEmpty);
  });

  testWidgets('the type label sits as far from the right edge as from the top', (tester) async {
    await pump(tester);

    final card = find.byKey(const ValueKey('wallet-detail-card-1'));
    final cardRect = tester.getRect(card);
    final label = tester.getRect(
      find.descendant(of: card, matching: find.byKey(const Key('wallet-card-glyph-watch-only'))),
    );
    expect(cardRect.right - label.right, moreOrLessEquals(label.top - cardRect.top, epsilon: 0.5));
  });

  testWidgets('scrolling the card away shows its balance and fiat value in the app bar', (tester) async {
    await pump(tester, size: const Size(390, 700));

    double appBarOpacity() =>
        tester
            .widget<Opacity>(
              find
                  .ancestor(of: find.byKey(const Key('wallet-detail-appbar-balance')), matching: find.byType(Opacity))
                  .first,
            )
            .opacity;
    expect(find.byKey(const Key('wallet-detail-appbar-balance')), findsNothing);

    await tester.drag(find.byKey(const Key('wallet-detail-utxo-header')), const Offset(0, -400));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('wallet-detail-appbar-balance')), findsOneWidget);
    expect(appBarOpacity(), 1);
    expect(
      find.descendant(of: find.byKey(const Key('wallet-detail-appbar-balance')), matching: find.byType(FiatPrice)),
      findsOneWidget,
    );

    await tester.drag(find.byKey(const Key('wallet-detail-utxo-header')), const Offset(0, 600));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wallet-detail-appbar-balance')), findsNothing);
  });

  testWidgets('an empty wallet card offers receive and chart with details in the app bar', (tester) async {
    walletProvider.balances[1] = 0;
    await pump(tester);

    final card = find.byKey(const ValueKey('wallet-detail-card-1'));
    Finder action(String name) => find.descendant(of: card, matching: find.byKey(Key('wallet-detail-action-$name')));
    expect(action('receive'), findsOneWidget);
    expect(action('details'), findsNothing);
    expect(action('chart'), findsOneWidget);
    expect(find.byKey(const Key('wallet-detail-action-details')), findsOneWidget);
    expect(action('send'), findsNothing);
    expect(action('organize'), findsNothing);
  });

  testWidgets('background paint opacity follows fractional scroll across the focus midpoint', (tester) async {
    await appearances.setBackground(1, WalletColorBackground.of(Colors.white));
    await appearances.setBackground(2, WalletColorBackground.of(Colors.black));
    await pump(tester);
    final carousel = find.byKey(const Key('wallet-detail-carousel'));
    final pageView = tester.widget<PageView>(carousel);
    final gesture = await tester.startGesture(tester.getCenter(carousel));
    await gesture.moveBy(const Offset(-20, 0));
    await tester.pump();
    var crossedMidpoint = false;
    for (var step = 0; step < 40; step++) {
      await gesture.moveBy(const Offset(-8, 0));
      await tester.pump();
      final page = pageView.controller!.page!;
      if (page <= 0 || page >= 1) continue;
      final overlay = find.byKey(const ValueKey(('wallet-detail-background', 2)));
      expect(overlay, findsOneWidget);
      expect(tester.widget(overlay), isA<Opacity>(), reason: 'A fractional page must not replace the blended base');
      expect(tester.renderObject<RenderOpacity>(overlay).opacity, closeTo(page, 0.000001));
      if (page > 0.5) crossedMidpoint = true;
      if (page > 0.7) break;
    }
    expect(crossedMidpoint, isTrue);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('the background blends with the swipe and settles on the next wallet', (tester) async {
    const red = Color(0xFFFF0000);
    const blue = Color(0xFF0000FF);
    await appearances.setBackground(1, WalletColorBackground.of(red));
    await appearances.setBackground(2, WalletColorBackground.of(blue));
    await pump(tester);
    List<Color> backgrounds() =>
        tester
            .widgetList<WalletCardBackground>(find.byType(WalletCardBackground))
            .map((widget) => (widget.background as WalletColorBackground).color)
            .toList();
    expect(backgrounds(), [red]);

    final gesture = await tester.startGesture(tester.getCenter(find.byKey(const Key('wallet-detail-carousel'))));
    await gesture.moveBy(const Offset(-80, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-80, 0));
    await tester.pump();
    expect(backgrounds(), [red, blue]);
    final blend = tester.widget<Opacity>(
      find.ancestor(of: find.byType(WalletCardBackground), matching: find.byType(Opacity)).first,
    );
    expect(blend.opacity, inExclusiveRange(0, 1));

    await gesture.moveBy(const Offset(-120, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(backgrounds(), [blue]);
  });

  Color headerColor(WidgetTester tester) =>
      tester
          .widget<Text>(
            find.descendant(of: find.byKey(const Key('wallet-detail-utxo-header')), matching: find.byType(Text)).first,
          )
          .style!
          .color!;

  testWidgets('cards keep the app theme over a light skin, text flips only when it would vanish', (tester) async {
    await appearances.setBackground(1, const WalletSkinBackground('mint'));
    await pump(tester, variant: CoconutThemeVariant.dark);

    final card = find.byKey(const ValueKey('wallet-detail-card-1'));
    final cardBox = tester.widget<DecoratedBox>(find.descendant(of: card, matching: find.byType(DecoratedBox)).first);
    expect((cardBox.decoration as BoxDecoration).color, CoconutThemeExtension.dark().colors.homeSurface);
    expect(headerColor(tester), CoconutThemeExtension.light().colors.primaryText);
  });

  testWidgets('text that already stands out keeps the theme color', (tester) async {
    await appearances.setBackground(1, const WalletSkinBackground('mint'));
    await pump(tester, variant: CoconutThemeVariant.coconutTheme);

    expect(headerColor(tester), CoconutThemeExtension.coconutTheme().colors.primaryText);
  });

  testWidgets('cards are lifted with a shadow only when the background swallows their edge', (tester) async {
    Finder outline() => find.byKey(const Key('wallet-detail-lifted-surface'));
    await pump(tester, variant: CoconutThemeVariant.dark);
    expect(outline(), findsNothing);

    await appearances.setBackground(1, WalletColorBackground.of(CoconutThemeExtension.dark().colors.homeSurface));
    await tester.pump();
    expect(outline(), findsWidgets);
  });
}

class _Utxos extends Fake implements UtxoRepository {}

class _PayjoinSessions extends ChangeNotifier implements PayjoinSessionManager {
  _PayjoinSessions({this.receives = const {}, this.sends = const []});

  final Map<String, PayjoinReceiveProgress> receives;
  final List<String> sends;

  @override
  List<String> receivesInProgress(int walletId) => receives.keys.toList();

  @override
  PayjoinReceiveProgress? receiveProgress(String sessionId) => receives[sessionId];

  @override
  DateTime? signatureRequestedAt(String sessionId) => null;

  @override
  List<String> interruptedSends(int walletId) => sends;

  @override
  List<String> pendingSends(int walletId) => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
