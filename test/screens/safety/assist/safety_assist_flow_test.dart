import 'dart:async';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/analytics/analytics_parameter_names.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/safety/safety_incident.dart';
import 'package:coconut_wallet/model/safety/safety_state.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_address.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/model/wallet/wallet_lifecycle_event.dart';
import 'package:coconut_wallet/model/wallet/watch_only_wallet.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/node_provider/network_service.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/rescue_ready_provider.dart';
import 'package:coconut_wallet/providers/safety_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/transaction_repository.dart';
import 'package:coconut_wallet/routes/route_observer.dart';
import 'package:coconut_wallet/screens/safety/assist/assist_move_screens.dart';
import 'package:coconut_wallet/screens/safety/assist/safety_assist_screen.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/transaction_fee_bumping_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/safety/conflict_analyzer.dart';
import 'package:coconut_wallet/services/safety/rescue_fee_resolver.dart';
import 'package:coconut_wallet/services/safety/safety_assist.dart';
import 'package:coconut_wallet/services/safety/sweep_builder.dart';
import 'package:coconut_wallet/services/safety/wallet_verification.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:coconut_wallet/utils/custom_wallet_icons.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart'
    show PremiumActionCard, PremiumChip, PremiumHero, PremiumMark, SafetyIconCircle;
import 'package:coconut_wallet/screens/safety/help_channels_sheet.dart';
import 'package:coconut_wallet/screens/safety/security_guide_screen.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart' show formatHomeRelativeTime;
import 'package:coconut_wallet/widgets/features/safety/safety_address_entry_sheet.dart';
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:coconut_wallet/widgets/features/wallet/icon/wallet_icon_small.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:coconut_wallet/constants/lottie_path.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/screens/send/broadcasting_complete_screen.dart';
import 'package:coconut_wallet/screens/send/broadcasting_screen.dart';
import 'package:coconut_wallet/services/model/response/recommended_fee.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:lottie/lottie.dart';
import '../../../analytics/screen_view_recorder.dart';
import '../../../fixtures/m14_entitlement.dart';
import '../../../fixtures/yubikey/yubikey_render.dart';
import '../../../mock/utxo_mock.dart';
import '../../../repository/realm/test_realm_manager.dart';
import '../../../services/safety/safety_fakes.dart';
import '../safety_test_harness.dart' show useLocale, usePhoneSize;

/// R1(한국어 단어 안 줄바꿈 막기)의 이음 문자를 빼고 비교한다. 공용 부품이 글을 감싸는지와 무관하게 같은 글을 찾는다
String _plain(String text) => text.replaceAll('\u2060', '');
Finder _koText(String text) =>
    find.byWidgetPredicate((w) => w is RichText && _plain(w.text.toPlainText()) == _plain(text));
Finder _koTextContaining(String text) =>
    find.byWidgetPredicate((w) => w is RichText && _plain(w.text.toPlainText()).contains(_plain(text)));

const _attackTxid = 'a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1';

SinglesigWalletItem _wallet(int id, int seed) => SinglesigWalletItem(
  id: id,
  name: 'Wallet $id',
  colorIndex: 0,
  iconIndex: 0,
  descriptor: SingleSignatureVault.fromEntropy(Uint8List.fromList(List.filled(16, seed))).descriptor,
);

/// 이 기기에 이미 있는 다른 시드 핫월렛
SinglesigWalletItem _hotWallet(int id, int seed) {
  final vault = SingleSignatureVault.fromEntropy(Uint8List.fromList(List.filled(16, seed)));
  return SinglesigWalletItem(
    id: id,
    name: 'Wallet $id',
    colorIndex: 0,
    iconIndex: 0,
    descriptor: vault.descriptor,
    hotWalletMetadata: HotWalletMetadata(
      walletId: id,
      secureStorageKey: 'k$id',
      masterFingerprint: vault.keyStore.masterFingerprint,
      derivationPath: vault.derivationPath,
      accountIndex: 0,
      backupVerified: true,
      enterPassphraseWhenSigning: false,
      createdAt: DateTime(2026, 10, 20),
    ),
  );
}

UtxoState _utxo(WalletItemBase w, int i, int amount, {UtxoStatus status = UtxoStatus.unspent, String? spentBy}) =>
    UtxoState(
      transactionHash: (i + 1).toRadixString(16).padLeft(64, '0'),
      index: 0,
      amount: amount,
      derivationPath: '${w.walletBase.derivationPath}/0/$i',
      blockHeight: status == UtxoStatus.outgoing ? 0 : 100,
      to: '',
      timestamp: DateTime(2026),
      status: status,
      spentByTransactionHash: spentBy,
    );

class _Wallets extends Fake implements WalletProvider {
  _Wallets(this.wallets, this.utxos);
  final List<WalletItemBase> wallets;
  final List<UtxoState> utxos;

  @override
  List<WalletItemBase> get walletItemList => wallets;

  @override
  WalletItemBase getWalletById(int id) => wallets.firstWhere((w) => w.id == id);

  @override
  List<UtxoState> getUtxoList(int walletId) => walletId == 1 ? utxos : const [];

  @override
  bool containsAddress(int walletId, String address, {bool? isChange}) => false;

  @override
  WalletAddress getReceiveAddress(int walletId) => throw StateError('not generated');

  final records = <String, TransactionRecord>{};

  @override
  TransactionRecord? getTransactionRecord(int walletId, String transactionHash) =>
      walletId == 1 ? records[transactionHash] : null;

  final balances = <int, int>{};

  @override
  Balance getWalletBalance(int walletId) => Balance(balances[walletId] ?? 0, 0);

  final events = StreamController<WalletLifecycleEvent>.broadcast();

  @override
  Stream<WalletLifecycleEvent> get lifecycleEvents => events.stream;

  /// Assist 진행 화면의 새 핫월렛 만들기(비밀은 테스트용 SecureStorage에)
  @override
  Future<T> runHotWalletLifecycleOperation<T>(Future<T> Function() operation) => operation();

  @override
  Future<SinglesigWalletItem> addHotWallet(
    WatchOnlyWallet wallet, {
    required String secureStorageKey,
    required bool backupVerified,
    required bool enterPassphraseWhenSigning,
    required DateTime createdAt,
    int? watchOnlyWalletIdToConvert,
  }) async {
    final added = SinglesigWalletItem(
      id: 9,
      name: wallet.name,
      colorIndex: 0,
      iconIndex: 0,
      descriptor: wallet.descriptor,
    );
    wallets.add(added);
    return added;
  }
}

class _RescueWallets extends SafetyWalletsFake {
  _RescueWallets(super.wallets);

  @override
  WalletAddress getReceiveAddress(int walletId) => throw StateError('not generated');
}

class _Rescue extends Fake implements RescueReadyProvider {
  _Rescue(this.destination, {this.ready = false, this.draft});
  final RescueDestination destination;
  final bool ready;
  final RescueDraftSummary? draft;
  int moves = 0;
  @override
  final feeResolver = RescueFeeResolver();

  @override
  Map<int, RescueDraftSummary> get drafts => {if (draft != null) 1: draft!};

  @override
  RescueDestination? destinationOf(int walletId) => walletId == 1 ? destination : null;

  @override
  bool canMoveNow(int walletId) => ready && walletId == 1;

  @override
  Future<void> moveNow(BuildContext context, int walletId, {String? incidentId}) async => moves++;
}

class _Analytics extends AnalyticsService {
  _Analytics() : super(null, true);

  @override
  Future<void> logEvent({required String eventName, Map<String, Object>? parameters}) async {}
}

class _Analyzer extends Fake implements ConflictAnalyzer {
  _Analyzer(this.result);
  List<SweepConflict> result;
  int calls = 0;

  /// 있으면 분석이 이것을 기다린다(검토의 마지막 확인 중에 사용자가 뒤로 가는 경합)
  Completer<void>? gate;

  @override
  Future<List<SweepConflict>> analyze(int walletId, List<String> incidentTxids) async {
    calls++;
    await gate?.future;
    return result;
  }
}

class _Preferences extends ChangeNotifier implements PreferenceProvider {
  _Preferences({this.hidden = true, this.fake = false});
  final bool hidden, fake;

  @override
  BitcoinUnit get currentUnit => BitcoinUnit.btc;
  @override
  bool get isBalanceHidden => hidden;
  @override
  bool get isFakeBalanceActive => fake;
  @override
  double getFakeBalance(int walletId) => 777;
  @override
  FiatCode get selectedFiat => FiatCode.USD;
  @override
  String get language => 'ko';
  @override
  NumberFormatPreset get numberFormatPreset => NumberFormatPreset.dotDecimal;
  @override
  bool get isManualUtxoSelectionMode => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 페이월이 쓰는 값 + 새 핫월렛 게이트(기기 비밀번호 확인)를 몇 번 불렀는지
class _Auth extends ChangeNotifier implements AuthProvider {
  int passcodeChecks = 0;
  @override
  bool get isSetPin => false;
  @override
  bool get canCheckBiometrics => false;
  @override
  bool get isSetBiometrics => false;

  /// 있으면 기기 비밀번호 확인이 이것을 기다린다(없으면 바로 '있음')
  Completer<bool>? passcodeGate;
  @override
  Future<bool> isDevicePasscodeSet() async {
    passcodeChecks++;
    return passcodeGate?.future ?? true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _premiumProducts = [
  for (final period in [PremiumPeriod.yearly, PremiumPeriod.monthly])
    PremiumProduct(config: kAppStorePremiumProducts.firstWhere((c) => c.period == period), price: '₩39,000'),
];

class _RestorePremium extends FakeEntitlementService {
  _RestorePremium() : super(products: _premiumProducts);

  @override
  Future<void> restore() async {
    await super.restore();
    emit(const PremiumState(PremiumStatus.active, period: PremiumPeriod.monthly));
  }
}

class _PaywallPopObserver extends NavigatorObserver {
  _PaywallPopObserver(this.onPaywallClosed);

  final VoidCallback onPaywallClosed;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings.name == AppRouteNames.premiumPaywall) onPaywallClosed();
  }
}

class _TxRepo extends Fake implements TransactionRepository {
  @override
  TransactionRecord? getTransactionRecord(int walletId, String transactionHash) => null;
}

class _FeeEstimateNode extends SafetyNodeFake {
  _FeeEstimateNode(FeeEstimateElectrumFake electrum) : _network = NetworkService(electrum);

  final NetworkService _network;

  @override
  Future<Result<RecommendedFee>> getRecommendedFees() => _network.getRecommendedFees();
}

/// 서명·전송을 부르면 테스트가 실패한다
class _ThrowingNode extends Fake implements NodeProvider {
  @override
  Future<Result<String>> broadcast(Transaction signedTx) => throw StateError('never broadcast');
}

/// 실제 전송 화면(BroadcastingScreen)이 쓰는 노드: 연결돼 있고, 전송은 [sent]가 끝날 때 끝난다
class _BroadcastNode extends Fake implements NodeProvider {
  final sent = Completer<Result<String>>();
  int broadcasts = 0;
  @override
  String get host => 'localhost';
  @override
  Future<Result<BlockTimestamp>> getLatestBlock() async => Result.success(BlockTimestamp(100, DateTime(2026)));
  @override
  Future<bool> reconnectWithoutWaitingForSync() async => true;
  @override
  Future<Result<String>> broadcast(Transaction signedTx) {
    broadcasts++;
    return sent.future;
  }
}

class _Connectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  @override
  bool get isInternetOn => true;
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  String getFiatPrice(int satoshiAmount, {FiatCode? fiatCode, bool showCurrencySymbol = true}) => '';
}

Finder _iconIn(Finder of, String file) => find.descendant(
  of: of,
  matching: find.byWidgetPredicate(
    (w) =>
        w is SvgPicture &&
        w.bytesLoader is SvgAssetLoader &&
        (w.bytesLoader as SvgAssetLoader).assetName.endsWith(file),
  ),
);

void main() {
  setUpAll(() => NetworkType.setNetworkType(NetworkType.regtest));
  tearDown(() {
    SafetyAssistFlow.analyzerOverride = null;
    SafetyAssistFlow.fastFeeRateOverride = null;
    SafetyAssistFlow.nodeFeeRateOverride = null;
    SafetyAssistFlow.resetFeeResolver();
  });

  final incident = _wallet(1, 1);
  final destination = _wallet(2, 2);

  final rescueAt = DateTime(2026, 10, 20);

  ({RescueReadyProvider provider, SafetyStoreFake store, FakeEntitlementService premium}) realRescue({
    RescueDraftSummary? draft,
    ConfirmedRescueFee? confirmedFee,
    SafetyNodeFake? feeNode,
  }) {
    final store = SafetyStoreFake();
    store.state = store.state.copyWith(
      rescue: {1: (destination: RescueDestination(walletId: 2, setAt: rescueAt), draft: draft)},
      confirmedRescueFee: confirmedFee,
    );
    final wallets = _RescueWallets([incident, destination]);
    final node = feeNode ?? SafetyNodeFake();
    final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
    final provider = RescueReadyProvider(
      walletProvider: wallets,
      nodeProvider: node,
      entitlement: premium,
      store: store,
    );
    addTearDown(() {
      provider.dispose();
      wallets.dispose();
      node.dispose();
      premium.dispose();
    });
    return (provider: provider, store: store, premium: premium);
  }

  RescueDraftSummary legacyRescueDraft() => RescueDraftSummary(
    destinationAddress: destination.walletBase.getAddress(0),
    amount: 49754,
    fee: 246,
    inputCount: 1,
    feeRate: 2,
    preparedAt: rescueAt,
  );

  Future<
    ({
      SendInfoProvider sendInfo,
      List<String> pushed,
      Future<AssistExit?> Function() start,
      BuildContext Function() host,
      _Wallets wallets,
      _Analyzer analyzer,
      _Auth auth,
      SafetyProvider safety,
      _Rescue? rescue,
    })
  >
  pump(
    WidgetTester tester, {
    required List<SweepConflict> conflicts,
    required List<UtxoState> utxos,
    double? fastFee = 3,
    List<WalletItemBase>? wallets,
    Map<int, ({RescueDestination destination, RescueDraftSummary? draft})> rescue = const {},
    RescueDestination? rescueReady,
    bool rescueCanMoveNow = false,
    EntitlementService? premium,
    Map<int, WatchOnlyVerification> verifications = const {},
    bool withIncident = true,
    List<SafetyIncident> incidents = const [],
    String? responseTxid,
    Map<int, WalletBaseline> baselines = const {},
    _Preferences? preferences,
    double textScale = 1,
    RescueDraftSummary? rescueDraft,
    ScreenViewRecorder? recorder,
    GlobalKey? renderKey,
    NavigatorObserver? navigatorObserver,
    NodeProvider? node,
    List<SingleChildWidget> extraProviders = const [],
  }) async {
    final auth = _Auth();
    final rescueProvider =
        rescueReady == null ? null : _Rescue(rescueReady, ready: rescueCanMoveNow, draft: rescueDraft);
    final analyzer = _Analyzer(conflicts);
    SafetyAssistFlow.analyzerOverride = (_) => analyzer;
    SafetyAssistFlow.fastFeeRateOverride = () async => fastFee;
    final sendInfo = SendInfoProvider();
    final pushed = <String>[];
    final safety = SafetyProvider.fixed(
      null,
      state: SafetyState.initial().copyWith(
        incidents: [
          if (withIncident)
            SafetyIncident(
              walletId: 1,
              txid: _attackTxid,
              detectedAt: DateTime(2026, 10, 20),
              state: IncidentState.responding,
              responseMode: IncidentResponseMode.premium,
              guideStep: 2,
              responseTxid: responseTxid,
            ),
          ...incidents,
        ],
        rescue: rescue,
        watchOnlyVerifications: verifications,
        baselines: baselines,
      ),
    );
    final walletProvider = _Wallets(wallets ?? [incident, destination], utxos);
    late BuildContext host;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          InheritedProvider<WalletProvider>.value(value: walletProvider),
          Provider<AnalyticsService>.value(value: recorder ?? _Analytics()),
          if (rescueProvider != null) InheritedProvider<RescueReadyProvider>.value(value: rescueProvider),
          InheritedProvider<NodeProvider>.value(value: node ?? _ThrowingNode()),
          ChangeNotifierProvider<PreferenceProvider>.value(value: preferences ?? _Preferences()),
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<TransactionProvider>.value(value: TransactionProvider(_TxRepo())),
          ChangeNotifierProvider<SafetyProvider>.value(value: safety),
          Provider<SendInfoProvider>.value(value: sendInfo),
          Provider<EntitlementService>.value(
            value: premium ?? FakeEntitlementService(initial: const PremiumState(PremiumStatus.active)),
          ),
          ...extraProviders,
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(),
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
                child: renderKey == null ? child! : RepaintBoundary(key: renderKey, child: child!),
              ),
          navigatorObservers: [
            routeObserver,
            if (recorder != null) recorder.observer,
            if (navigatorObserver != null) navigatorObserver,
          ],
          home: Builder(
            builder: (context) {
              host = context;
              return const Scaffold(body: Text('guide'));
            },
          ),
          onGenerateRoute: (settings) {
            pushed.add(settings.name!);
            return MaterialPageRoute(builder: (_) => const Text('send confirm'), settings: settings);
          },
        ),
      ),
    );
    return (
      sendInfo: sendInfo,
      pushed: pushed,
      start: () => SafetyAssistFlow.start(host, '1:$_attackTxid'),
      host: () => host,
      wallets: walletProvider,
      analyzer: analyzer,
      auth: auth,
      safety: safety,
      rescue: rescueProvider,
    );
  }

  for (final network in [NetworkType.regtest, NetworkType.mainnet]) {
    for (final external in [false, true]) {
      testWidgets('M14 rescue destination uses its wallet or address icon on $network (external: $external)', (
        tester,
      ) async {
        final (:service, :storeCalls) = await m14Entitlement(tester, network);
        if (!service.state.value.isActive) await service.setDebugOverride(true);
        useLocale(AppLocale.ko);
        usePhoneSize(tester);
        await tester.runAsync(loadM14Fonts);
        final renderKey = GlobalKey();
        final rescue = RescueDestination(
          walletId: external ? null : 2,
          address: external ? destination.walletBase.getAddress(0) : null,
          setAt: DateTime(2026, 10, 20),
        );
        final env = await pump(
          tester,
          premium: service,
          renderKey: renderKey,
          utxos: [_utxo(incident, 1, 50000)],
          conflicts: const [],
          rescueReady: rescue,
        );
        unawaited(env.start());
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('safety-guide-button')));
        await tester.pumpAndSettle();
        final row = find.byKey(
          Key(external ? 'safety-assist-destination-rescue-address' : 'safety-assist-destination-wallet-2'),
        );
        expect(find.descendant(of: row, matching: _koText(t.safety_guide.step2.move_to_rescue)), findsOneWidget);
        await saveM14Render(
          tester,
          renderKey,
          network,
          external ? 'assist-destination-address' : 'assist-destination-wallet',
        );
        if (external) {
          expect(_iconIn(row, FeatureWalletIconPath.walletOutlined), findsOneWidget);
        } else {
          expect(find.descendant(of: row, matching: find.byType(WalletIconSmall)), findsOneWidget);
        }
        final title = find.descendant(of: row, matching: _koText(t.safety_guide.step2.move_to_rescue));
        final addressRow = find.byKey(const Key('safety-assist-destination-address'));
        final addressTitle = find.descendant(of: addressRow, matching: _koText(t.premium.destination.enter_address));
        expect(tester.getTopLeft(title).dx, tester.getTopLeft(addressTitle).dx);
        if (m14Training(network)) {
          expectNoPremiumCopy();
          expect(storeCalls, isEmpty);
        }
      });
    }

    for (final locale in AppLocale.values) {
      testWidgets('M14 guide response entry for $network in ${locale.name}', (tester) async {
        final (:service, :storeCalls) = await m14Entitlement(tester, network);
        useLocale(locale);
        usePhoneSize(tester);
        if (locale == AppLocale.ko) await tester.runAsync(loadM14Fonts);
        final renderKey = GlobalKey();
        final recorder = ScreenViewRecorder();
        final env = await pump(
          tester,
          premium: service,
          renderKey: renderKey,
          recorder: recorder,
          utxos: [
            _utxo(incident, 0, 90000, status: UtxoStatus.outgoing, spentBy: _attackTxid),
            _utxo(incident, 1, 30000),
          ],
          conflicts: const [SweepConflict(txid: _attackTxid, fee: 1410, vSize: 141, signalsRbf: true)],
        );
        unawaited(SecurityGuide.resume(env.host(), '1:$_attackTxid'));
        await tester.pumpAndSettle();
        final row = find.byKey(const Key('safety-guide-step2-premium'));
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        if (locale == AppLocale.ko) await saveM14Render(tester, renderKey, network, 'guide');
        final training = m14Training(network);
        if (training) expectNoPremiumCopy();
        final hadBadge = _koText(t.premium.badge).evaluate().isNotEmpty;
        await tester.tap(row);
        await tester.pumpAndSettle();
        if (locale == AppLocale.ko) await saveM14Render(tester, renderKey, network, 'guide-response');

        expect(find.byType(PremiumPaywallScreen), training ? findsNothing : findsOneWidget);
        expect(hadBadge, !training);
        if (training) {
          expect(find.byKey(const Key('safety-assist-options')), findsOneWidget);
          expect(_koText(t.premium.assist.available), findsOneWidget);
          expectNoPremiumCopy();
          final help = find.byKey(const Key('safety-assist-help'));
          await tester.ensureVisible(help);
          await tester.tap(help);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('help-channel-discord')), findsOneWidget);
          expectNoPremiumCopy();
          expect(recorder.names.where((name) => name.startsWith('/premium/')), isEmpty);
          expect(recorder.names, contains('/safety-guide/help'));
          expect(storeCalls, isEmpty);
        }
      });
    }

    testWidgets('M14 prepared rescue step brand for $network', (tester) async {
      final (:service, :storeCalls) = await m14Entitlement(tester, network);
      if (!service.state.value.isActive) await service.setDebugOverride(true);
      useLocale(AppLocale.ko);
      usePhoneSize(tester);
      await tester.runAsync(loadM14Fonts);
      final renderKey = GlobalKey();
      final env = await pump(
        tester,
        premium: service,
        renderKey: renderKey,
        utxos: [_utxo(incident, 1, 50000)],
        conflicts: const [],
        rescueReady: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
        rescueCanMoveNow: true,
        rescueDraft: RescueDraftSummary(
          destinationAddress: destination.walletBase.getAddress(0),
          amount: 49000,
          fee: 1000,
          inputCount: 1,
          feeRate: 3,
          preparedAt: DateTime.now().subtract(const Duration(minutes: 3)),
        ),
      );
      unawaited(env.start());
      await tester.pumpAndSettle();
      await saveM14Render(tester, renderKey, network, 'assist-prepared');
      expect(find.byKey(const Key('safety-assist-rescue-ready')), findsOneWidget);
      final diamond = find.byWidgetPredicate(
        (w) =>
            w is SvgPicture &&
            w.bytesLoader is SvgAssetLoader &&
            (w.bytesLoader as SvgAssetLoader).assetName == CustomWalletIcons.diamond,
      );
      final training = m14Training(network);
      expect(diamond, training ? findsNothing : findsOneWidget);
      if (training) {
        expectNoPremiumCopy();
        expect(storeCalls, isEmpty);
      }
    });
  }

  testWidgets('대체 가능: 분석 → 대체 거래 준비 → 보기 전용 목적지 → 검토(대체 안내) → 기존 보내기 확인, 서명·전송 없음', (tester) async {
    final stolen = _utxo(incident, 0, 90000, status: UtxoStatus.outgoing, spentBy: _attackTxid);
    final locked = _utxo(incident, 1, 30000, status: UtxoStatus.locked);
    final env = await pump(
      tester,
      utxos: [stolen, locked],
      conflicts: const [SweepConflict(txid: _attackTxid, fee: 1410, vSize: 141, signalsRbf: false)],
    );
    env.start();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('safety-assist-options')), findsOneWidget);
    expect(find.text(t.premium.assist.available), findsOneWidget);
    // H7: 도움 받기 부제 + 완료 화면과 같은 사기 예방 줄
    expect(
      find.descendant(
        of: find.byKey(const Key('safety-assist-help')),
        matching: _koText((t.safety_guide.help_center.subtitle)),
      ),
      findsOneWidget,
    );
    expect(find.byType(HelpCenterNeverAsksNote), findsOneWidget);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('safety-assist-destination')), findsOneWidget);
    // 사고 지갑은 목록에 없다
    expect(find.byKey(const Key('safety-assist-destination-wallet-1')), findsNothing);
    await tester.tap(find.byKey(const Key('safety-assist-destination-wallet-2')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
    expect(find.byKey(const Key('safety-assist-review-replace-warning')), findsOneWidget);
    expect(find.byKey(const Key('safety-assist-review-locked')), findsOneWidget);
    expect(find.byKey(const Key('safety-assist-review-no-rbf')), findsOneWidget);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();

    expect(env.pushed.last, AppRouteNames.sendConfirm);
    final tx = env.sendInfo.transaction!;
    expect(tx.outputs.single.getAddress(), destination.walletBase.getAddress(0));
    expect(tx.inputs.length, 2);
    expect(tx.inputs.every((i) => i.sequence == SweepBuilder.rbfSequence), isTrue);
    expect(env.sendInfo.safetyIncidentId, '1:$_attackTxid');
    expect(env.sendInfo.isMaxMode, isTrue);
    expect(env.sendInfo.txWaitingForSign, isNull);
    expect(env.sendInfo.signedResult, isNull);
    // 충돌 거래 기록이 로컬에 없으면 확정 확인 경로를 켜지 않는다
    expect(env.sendInfo.feeBumpingType, isNull);
    expect(env.sendInfo.feeBumpingType, isNot(FeeBumpingType.cpfp));
  });

  testWidgets('M02: reopening prepare response twice preserves the response through the real guide summary', (
    tester,
  ) async {
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const [], responseTxid: 'response');
    for (var attempt = 0; attempt < 2; attempt++) {
      // This is also the entry point invoked by S3's prepare-response button.
      unawaited(env.start());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('safety-assist-unavailable')), findsOneWidget);
      Navigator.of(env.host()).popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();
      expect(env.safety.incidentFor(1, _attackTxid)!.responseTxid, 'response');
    }
    unawaited(SecurityGuide.resume(env.host(), '1:$_attackTxid'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-guide-submitted')), findsOneWidget);
    for (final text in [
      t.safety_guide.continue_review,
      t.safety_guide.step3.mark,
      t.safety_guide.next_step,
      t.safety_guide.step4.complete,
    ]) {
      await tester.tap(_koText(text));
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const Key('safety-guide-done')), findsOneWidget);
    expect(_koText(t.safety_guide.complete.sent), findsOneWidget);
    expect(_koText(t.safety_guide.complete.none), findsNothing);
  });

  for (final afterPaywallPop in [false, true]) {
    testWidgets(
      'Final W4: the security guide preserves free response mode if entitlement is lost ${afterPaywallPop ? 'on paywall pop' : 'before OK'}',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
        final premium = _RestorePremium();
        void loseEntitlement() => premium.emit(const PremiumState(PremiumStatus.verifying));
        final env = await pump(
          tester,
          utxos: [_utxo(incident, 1, 50000)],
          conflicts: const [],
          premium: premium,
          navigatorObserver: afterPaywallPop ? _PaywallPopObserver(loseEntitlement) : null,
          withIncident: false,
          incidents: [
            SafetyIncident(
              walletId: 1,
              txid: _attackTxid,
              detectedAt: DateTime(2026, 10, 20),
              state: IncidentState.responding,
              responseMode: IncidentResponseMode.free,
              guideStep: 2,
            ),
          ],
        );
        unawaited(SecurityGuide.resume(env.host(), '1:$_attackTxid'));
        await tester.pumpAndSettle();
        final guidePremium = find.byKey(const Key('safety-guide-step2-premium'));
        await tester.ensureVisible(guidePremium);
        await tester.pumpAndSettle();
        await tester.tap(guidePremium);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('premium-paywall-restore')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('premium-result-purchased')), findsOneWidget);
        if (!afterPaywallPop) {
          loseEntitlement();
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text(t.confirm));
        await tester.pumpAndSettle();
        expect(env.safety.incidentFor(1, _attackTxid)!.responseMode, IncidentResponseMode.free);
        expect(guidePremium, findsOneWidget);
        expect(find.byKey(const Key('premium-paywall')), findsNothing);
      },
    );
  }

  testWidgets('확정된 충돌 → 대체 불가(P6) → 남은 비트코인 보호는 남은 코인만', (tester) async {
    final env = await pump(
      tester,
      utxos: [_utxo(incident, 1, 50000)],
      conflicts: const [SweepConflict(txid: _attackTxid, fee: 1410, vSize: 141, signalsRbf: true, confirmed: true)],
    );
    env.start();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('safety-assist-unavailable')), findsOneWidget);
    // H11: 이유는 따로 한 줄
    expect(
      find.descendant(
        of: find.byKey(const Key('safety-assist-unavailable-reason')),
        matching: _koText((t.premium.protect.reason_confirmed)),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-assist-destination-wallet-2')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('safety-assist-review-replace-warning')), findsNothing);
    expect(find.byKey(const Key('safety-assist-review-move-warning')), findsOneWidget);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    expect(env.sendInfo.transaction!.inputs.length, 1);
  });

  testWidgets('옮길 것이 없으면 보안 점검 계속하기로 닫힘', (tester) async {
    final env = await pump(tester, utxos: const [], conflicts: const []);
    final result = env.start();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('safety-assist-nothing')), findsOneWidget);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    expect(await result, AssistExit.continueReview);
    expect(find.text('guide'), findsOneWidget);
  });

  testWidgets('목적지에서 나중에 계속하기 → later로 닫힘', (tester) async {
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const []);
    final result = env.start();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('safety-assist-destination-later')), 200);
    await tester.tap(find.byKey(const Key('safety-assist-destination-later')));
    await tester.pumpAndSettle();
    expect(await result, AssistExit.later);
    expect(env.pushed, isNot(contains(AppRouteNames.sendConfirm)));
  });

  testWidgets('수수료를 못 가져오면 실패 표시 + 다시 시도(자동 재시도 없음)', (tester) async {
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const [], fastFee: null);
    env.start();
    await tester.pumpAndSettle();
    expect(_koText((t.safety_guide.move.prepare_failed)), findsOneWidget);
    expect(find.byKey(const Key('safety-guide-button')), findsOneWidget);
    expect(env.pushed, isNot(contains(AppRouteNames.sendConfirm)));
  });

  testWidgets('지금 이동(비상 목적지): 분석 → 바로 검토(수수료 조회 시각) → 기존 보내기 확인(home)', (tester) async {
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const []);
    env.sendInfo.setSafetyIncidentId('1:$_attackTxid'); // Earlier cancelled Assist must not leak into moveNow.
    final moving = SafetyAssistFlow.moveNow(
      env.host(),
      walletId: 1,
      destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 1)),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
    expect(_koText(t.premium.rescue.fee_quoted(time: t.relative_time.just_now)), findsOneWidget);
    expect(find.byKey(const Key('safety-assist-review-excludes')), findsNothing); // 빠진 코인 없음
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    expect(env.sendInfo.safetyIncidentId, isNull);
    expect(env.pushed.last, AppRouteNames.sendConfirm);
    expect(env.sendInfo.sendEntryPoint, SendEntryPoint.home);
    expect(env.sendInfo.transaction!.outputs.single.getAddress(), destination.walletBase.getAddress(0));

    // 보내기 확인·검토에서 뒤로 가면 흐름이 닫힌다
    Navigator.of(env.host()).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
    Navigator.of(env.host()).pop();
    await tester.pumpAndSettle();
    await moving;
    expect(find.text('guide'), findsOneWidget);
  });

  testWidgets('새 지갑 추가: 추가 흐름에서 돌아오면 추가됨 화면, 같은 니모닉 지갑은 거절', (tester) async {
    final sameSeed = SinglesigWalletItem(
      id: 3,
      name: 'Same seed',
      colorIndex: 0,
      iconIndex: 0,
      descriptor: SingleSignatureVault.fromEntropy(Uint8List.fromList(List.filled(16, 1)), accountIndex: 1).descriptor,
    );
    final env = await pump(
      tester,
      utxos: [_utxo(incident, 1, 50000)],
      conflicts: const [],
      wallets: [incident, destination, sameSeed],
    );
    final session = AssistSession(wallet: incident, incidentTxids: const [], entryPoint: SendEntryPoint.home)
      ..remaining = SweepBuilder.plan(
        wallet: incident,
        utxos: [_utxo(incident, 1, 50000)],
        conflicts: const [],
        fastFeeRate: 2,
      );
    Navigator.of(env.host()).push(
      assistRoute(
        'add-wallet',
        AssistAddWalletScreen(
          sourceWallet: session.wallet,
          onAdded:
              (context, wallet) => Navigator.of(
                context,
              ).pushReplacement(assistRoute('wallet-added', AssistWalletAddedScreen(session: session, wallet: wallet))),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> addViaScanner(int walletId) async {
      await tester.tap(find.byKey(const Key('safety-guide-button')));
      await tester.pumpAndSettle();
      expect(env.pushed.last, AppRouteNames.walletAddScanner);
      env.wallets.events.add(WalletAdded(walletId));
      await tester.pump();
      Navigator.of(env.host()).pop();
      await tester.pumpAndSettle();
    }

    await addViaScanner(3);
    final banner = find.byKey(const Key('safety-assist-add-same-seed'));
    expect(banner, findsOneWidget);
    for (final text in [t.premium.destination.excluded_wallet_title, t.premium.destination.excluded_wallet_body]) {
      expect(find.descendant(of: banner, matching: _koText((text))), findsOneWidget);
    }
    expect(find.byKey(const Key('safety-assist-wallet-added')), findsNothing);

    await addViaScanner(2);
    expect(find.byKey(const Key('safety-assist-wallet-added')), findsOneWidget);
    await tester.tap(find.byKey(const Key('safety-result-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
  });

  testWidgets('새 지갑 추가: 열린 사건(확인 전 대체됨)이 있는 다른 지갑과 같은 시드인 새 지갑은 거절(M08)', (tester) async {
    // 지갑 4는 사고 지갑이 아니고 사건도 위급이 아니다(대체됨). 새 지갑 5는 지갑 4와 시드가 같다(계정만 다름).
    // 사고 지갑과 새 지갑만 보면 지갑 4를 몰라 통과시키므로, 전체 지갑 목록으로 봐야 걸러진다
    final sameSeedAsOpen = SinglesigWalletItem(
      id: 5,
      name: 'Same seed as 4',
      colorIndex: 0,
      iconIndex: 0,
      descriptor: SingleSignatureVault.fromEntropy(Uint8List.fromList(List.filled(16, 4)), accountIndex: 1).descriptor,
    );
    final env = await pump(
      tester,
      utxos: [_utxo(incident, 1, 50000)],
      conflicts: const [],
      wallets: [incident, destination, _wallet(4, 4), sameSeedAsOpen],
      incidents: [
        SafetyIncident(
          walletId: 4,
          txid: 'b2' * 32,
          detectedAt: DateTime(2026, 10, 20),
          txState: IncidentTxState.replaced,
        ),
      ],
    );
    final session = AssistSession(wallet: incident, incidentTxids: const [], entryPoint: SendEntryPoint.home)
      ..remaining = SweepBuilder.plan(
        wallet: incident,
        utxos: [_utxo(incident, 1, 50000)],
        conflicts: const [],
        fastFeeRate: 2,
      );
    Navigator.of(env.host()).push(
      assistRoute(
        'add-wallet',
        AssistAddWalletScreen(
          sourceWallet: session.wallet,
          onAdded:
              (context, wallet) => Navigator.of(
                context,
              ).pushReplacement(assistRoute('wallet-added', AssistWalletAddedScreen(session: session, wallet: wallet))),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    env.wallets.events.add(WalletAdded(5));
    await tester.pump();
    Navigator.of(env.host()).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-add-same-seed')), findsOneWidget);
    expect(find.byKey(const Key('safety-assist-wallet-added')), findsNothing);
  });

  testWidgets('지금 이동: 직전에 바뀐 비상 목적지로 보낸다(예전 상태 값은 안 씀)', (tester) async {
    final newDestination = _wallet(4, 4);
    final env = await pump(
      tester,
      utxos: [_utxo(incident, 1, 50000)],
      conflicts: const [],
      wallets: [incident, destination, newDestination],
      // SafetyProvider 상태에는 예전 목적지(지갑 2)가 남아 있다
      rescue: {1: (destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 1)), draft: null)},
    );
    SafetyAssistFlow.moveNow(
      env.host(),
      walletId: 1,
      destination: RescueDestination(walletId: 4, setAt: DateTime(2026, 10, 20)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-review-address')), findsOneWidget);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();

    final paid = env.sendInfo.transaction!.outputs.single.getAddress();
    expect(paid, newDestination.walletBase.getAddress(0));
    expect(paid, isNot(destination.walletBase.getAddress(0)));
  });

  for (final (nodeRate, expectedFee) in [(33.0, 3813), (2.0, 246), (15.0, 1845), (70.0, 3813), (null, 3813)]) {
    testWidgets('W3 review corroborates the API spike before sending, Electrum: $nodeRate', (tester) async {
      final rescue = realRescue(draft: legacyRescueDraft());
      final env = await pump(
        tester,
        utxos: [_utxo(incident, 1, 50000)],
        conflicts: const [],
        fastFee: 31,
        premium: rescue.premium,
        extraProviders: [ChangeNotifierProvider<RescueReadyProvider>.value(value: rescue.provider)],
      );
      var nodeChecks = 0;
      SafetyAssistFlow.nodeFeeRateOverride = () async {
        nodeChecks++;
        return nodeRate;
      };
      unawaited(rescue.provider.moveNow(env.host(), 1));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
      expect(_koText(t.premium.rescue.fee_quoted(time: t.relative_time.just_now)), findsOneWidget);
      await tester.tap(find.byKey(const Key('safety-guide-button')));
      await tester.pumpAndSettle();
      final tx = env.sendInfo.transaction!;
      expect(tx.totalInputAmount - tx.outputs.single.amount, expectedFee);
      expect(rescue.store.state.confirmedRescueFee?.rate, nodeRate == null ? null : expectedFee / 123);
      expect(nodeChecks, 1);
    });
  }

  testWidgets('Astra W3 other ways corroborates a spike against a persisted rescue draft before sending', (
    tester,
  ) async {
    final utxo = _utxo(incident, 1, 50000);
    final rescue = realRescue(draft: legacyRescueDraft());
    final env = await pump(
      tester,
      utxos: [utxo],
      conflicts: const [],
      fastFee: 31,
      premium: rescue.premium,
      extraProviders: [ChangeNotifierProvider<RescueReadyProvider>.value(value: rescue.provider)],
    );
    var nodeChecks = 0;
    double? electrumRate = 2;
    SafetyAssistFlow.nodeFeeRateOverride = () async {
      nodeChecks++;
      return electrumRate;
    };
    unawaited(env.start());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-rescue-ready')), findsOneWidget);
    await tester.tap(find.byKey(const Key('safety-assist-other-options')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-assist-destination-wallet-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();

    expect(env.pushed, contains(AppRouteNames.sendConfirm));
    expect(env.sendInfo.feeRate, 2);
    final transaction = env.sendInfo.transaction!;
    expect(transaction.totalInputAmount - transaction.outputs.single.amount, 246);
    expect(nodeChecks, 1);
    final confirmation = rescue.store.state.confirmedRescueFee;
    expect(confirmation?.rate, 2);
    expect(rescue.store.state.rescue[1]!.draft!.preparedAt, rescueAt);

    Navigator.of(env.host()).popUntil((route) => route.isFirst);
    await tester.pumpAndSettle();
    electrumRate = null;
    unawaited(rescue.provider.moveNow(env.host(), 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
    final time = formatHomeRelativeTime(confirmation!.at, DateTime.now());
    expect(_koText(t.premium.rescue.fee_quoted(time: time)), findsOneWidget);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    final moved = env.sendInfo.transaction!;
    expect(moved.totalInputAmount - moved.outputs.single.amount, 246);
    expect(rescue.store.state.confirmedRescueFee, confirmation);
    expect(nodeChecks, 2);
  });

  for (final (label, prior, apiRate, histogram, expectedFee) in <(String, double?, double, List<List<num>>, int)>[
    (
      'Astra overpay',
      2,
      31,
      [
        [35, 1000],
      ],
      246,
    ),
    ('Astra underpay', 31, 31, [], 3813),
    ('Opus without history', null, 15, [], 1845),
  ]) {
    testWidgets('W3-R4 $label uses the real quote before send confirmation', (tester) async {
      final electrum = FeeEstimateElectrumFake()..histogram = histogram;
      final node = _FeeEstimateNode(electrum);
      final confirmedAt = DateTime.now().toUtc().subtract(const Duration(days: 3, hours: 1));
      final confirmation = prior == null ? null : (rate: prior, at: confirmedAt);
      final rescue = realRescue(confirmedFee: confirmation, feeNode: node);
      final env = await pump(
        tester,
        utxos: [_utxo(incident, 1, 50000)],
        conflicts: const [],
        fastFee: apiRate,
        node: node,
        premium: rescue.premium,
      );
      unawaited(rescue.provider.moveNow(env.host(), 1));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
      final time = prior == null ? t.relative_time.just_now : formatHomeRelativeTime(confirmedAt, DateTime.now());
      final showedQuoteTime = _koText(t.premium.rescue.fee_quoted(time: time)).evaluate().isNotEmpty;
      final showedRecalculated = _koText(t.premium.rescue.recalculated).evaluate().isNotEmpty;

      await tester.tap(find.byKey(const Key('safety-guide-button')));
      await tester.pumpAndSettle();
      expect(env.pushed.last, AppRouteNames.sendConfirm);
      final tx = env.sendInfo.transaction!;
      expect(tx.totalInputAmount - tx.outputs.single.amount, expectedFee);
      expect(rescue.store.state.confirmedRescueFee, confirmation);
      expect(showedQuoteTime, isTrue);
      expect(showedRecalculated, isFalse);
    });
  }

  for (final (apiFirst, nodeRate, expectedFee) in [(31.0, 15.0, 1845), (null, 2.0, 246)]) {
    testWidgets('W3-R3 Astra round 2 rechecks Move Now before sending (first API: $apiFirst)', (tester) async {
      final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const [], fastFee: apiFirst);
      var nodeCalls = 0;
      SafetyAssistFlow.nodeFeeRateOverride = () async {
        nodeCalls++;
        return nodeRate;
      };
      Future<int> reviewedFee({double? fallback}) async {
        unawaited(
          SafetyAssistFlow.moveNow(
            env.host(),
            walletId: 1,
            destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
            fallbackFeeRate: fallback,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('safety-guide-button')));
        await tester.pumpAndSettle();
        final tx = env.sendInfo.transaction!;
        return tx.totalInputAmount - tx.outputs.single.amount;
      }

      expect(await reviewedFee(fallback: 2), expectedFee);
      Navigator.of(env.host()).popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();

      SafetyAssistFlow.fastFeeRateOverride = () async => 31;
      expect(await reviewedFee(), expectedFee);
      expect(nodeCalls, 2);
    });
  }

  for (final electrumAnswers in [false, true]) {
    testWidgets('Opus W3 real Move Now after Electrum fallback 1 (Electrum answers: $electrumAnswers)', (tester) async {
      final rescue = realRescue();
      final env = await pump(
        tester,
        utxos: [_utxo(incident, 1, 50000)],
        conflicts: const [],
        fastFee: null,
        premium: rescue.premium,
        extraProviders: [ChangeNotifierProvider<RescueReadyProvider>.value(value: rescue.provider)],
      );
      var nodeChecks = 0;
      double? electrumRate = 1;
      SafetyAssistFlow.nodeFeeRateOverride = () async {
        nodeChecks++;
        return electrumRate;
      };
      Future<int> move() async {
        unawaited(rescue.provider.moveNow(env.host(), 1));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('safety-guide-button')));
        await tester.pumpAndSettle();
        final tx = env.sendInfo.transaction!;
        return tx.totalInputAmount - tx.outputs.single.amount;
      }

      expect(await move(), 123);
      expect(rescue.store.state.confirmedRescueFee, isNull);
      Navigator.of(env.host()).popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();

      electrumRate = electrumAnswers ? 1 : null;
      SafetyAssistFlow.fastFeeRateOverride = () async => 15;
      expect(await move(), electrumAnswers ? 123 : 1845);
      expect(rescue.store.state.confirmedRescueFee?.rate, electrumAnswers ? 1.0 : null);
      expect(nodeChecks, 2);
    });
  }

  testWidgets('지금 이동: 조회 기록 없이 옛 수수료를 쓰면 조회 시각을 표시하지 않는다', (tester) async {
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const [], fastFee: null);
    SafetyAssistFlow.moveNow(
      env.host(),
      walletId: 1,
      destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
      fallbackFeeRate: 4,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
    expect(find.byKey(const Key('safety-assist-review-fee-quoted')), findsNothing);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    expect(env.sendInfo.feeRate, greaterThanOrEqualTo(4));
  });

  testWidgets('비상 목적지(Rescue-ready 값)는 목적지 맨 위 "비상 목적지로 옮기기" 행', (tester) async {
    final env = await pump(
      tester,
      utxos: [_utxo(incident, 1, 50000)],
      conflicts: const [],
      rescueReady: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
    );
    env.start();
    await tester.pumpAndSettle();
    // H3: Health S3와 같은 Premium 행동 카드, 칩·밑줄 버튼 없음
    final card = find.byKey(const Key('safety-assist-rescue-card'));
    expect(tester.widget(card), isA<PremiumActionCard>());
    expect(find.descendant(of: card, matching: find.byType(PremiumChip)), findsNothing);
    expect(find.descendant(of: card, matching: find.byType(PremiumMark)), findsNothing);
    expect(find.descendant(of: card, matching: find.byType(CoconutUnderlinedButton)), findsNothing);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();

    final row = find.byKey(const Key('safety-assist-destination-wallet-2'));
    expect(find.descendant(of: row, matching: _koText((t.safety_guide.step2.move_to_rescue))), findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    expect(env.sendInfo.transaction!.outputs.single.getAddress(), destination.walletBase.getAddress(0));
  });

  group('G-R4: 페이월 결과가 true여도 그 사이 만료되면 새 자동화를 시작하지 않음', () {
    Future<void> subscribeThenExpire(WidgetTester tester, FakeEntitlementService premium) async {
      expect(find.byKey(const Key('premium-paywall')), findsOneWidget);
      await tester.tap(_koText(t.premium.paywall.subscribe));
      await tester.pumpAndSettle();
      expect(_koText(t.premium.purchased.title), findsOneWidget);
      // 결과 화면이 열린 사이 갱신 확인에서 만료·취소
      premium.emit(const PremiumState(PremiumStatus.expired));
      await tester.tap(_koText(t.confirm));
      await tester.pumpAndSettle();
    }

    testWidgets('대응 시작(대체 자동 준비)', (tester) async {
      final premium = FakeEntitlementService(products: _premiumProducts);
      final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const [], premium: premium);
      final started = env.start();
      await tester.pumpAndSettle();
      await subscribeThenExpire(tester, premium);

      expect(await started, isNull);
      expect(find.byKey(const Key('safety-assist-analyzing')), findsNothing);
      expect(env.analyzer.calls, 0);
      expect(find.text('guide'), findsOneWidget);
    });

    testWidgets('새 핫월렛 자동 생성', (tester) async {
      final premium = FakeEntitlementService(
        products: _premiumProducts,
        initial: const PremiumState(PremiumStatus.active),
      );
      final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const [], premium: premium);
      env.start();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('safety-guide-button'))); // 남은 비트코인 보호
      await tester.pumpAndSettle();
      premium.emit(const PremiumState(PremiumStatus.expired));
      final newHot = find.byKey(const Key('safety-assist-destination-new-hot'));
      await tester.scrollUntilVisible(newHot, 200);
      await tester.tap(newHot);
      await tester.pumpAndSettle();
      await subscribeThenExpire(tester, premium);

      expect(env.auth.passcodeChecks, 0); // 지갑 생성 게이트까지 가지 않음
      expect(find.byKey(const Key('safety-assist-move-progress')), findsNothing);
      expect(find.byKey(const Key('safety-assist-destination')), findsOneWidget);
    });
  });

  testWidgets('AH1: 검토를 연 뒤 목적지 지갑이 사용 주의가 되면 넘기지 않고 목적지 선택으로', (tester) async {
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const []);
    env.start();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-assist-destination-wallet-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);

    await env.safety.setCaution(2, true);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    expect(env.pushed, isNot(contains(AppRouteNames.sendConfirm)));
    expect(env.sendInfo.transaction, isNull);
    expect(find.byKey(const Key('safety-assist-destination')), findsOneWidget);
    expect(find.byKey(const Key('safety-assist-destination-wallet-2')), findsNothing);
    await tester.pump(const Duration(seconds: 4)); // 토스트
  });

  testWidgets('AH2: 검토 뒤 받는 중 UTXO가 확정되면 바뀐 검토를 다시 승인받고 함께 옮김', (tester) async {
    final confirmed = _utxo(incident, 1, 50000);
    final incoming = _utxo(incident, 2, 30000, status: UtxoStatus.incoming);
    final env = await pump(tester, utxos: [confirmed, incoming], conflicts: const []);
    env.start();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-assist-destination-wallet-2')));
    await tester.pumpAndSettle();

    // 지갑을 만들러 다녀온 사이 동기화로 확정됨
    env.wallets.utxos[1] = _utxo(incident, 2, 30000);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    expect(env.pushed, isNot(contains(AppRouteNames.sendConfirm)));
    expect(find.byKey(const Key('safety-assist-review-updated')), findsOneWidget);

    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    expect(env.pushed.last, AppRouteNames.sendConfirm);
    expect(env.sendInfo.transaction!.inputs.length, 2);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('AH2: 검토 뒤 충돌(자손 수수료)이 바뀌면 바뀐 수수료로 다시 승인', (tester) async {
    // 금액을 크게 둬서 수수료 20% 상한(Grok §4)에 걸리지 않게
    final stolen = _utxo(incident, 0, 900000, status: UtxoStatus.outgoing, spentBy: _attackTxid);
    const before = SweepConflict(txid: _attackTxid, fee: 1410, vSize: 141, signalsRbf: true);
    final env = await pump(tester, utxos: [stolen, _utxo(incident, 1, 30000)], conflicts: const [before]);
    env.start();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button'))); // 대체 거래 준비
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-assist-destination-wallet-2')));
    await tester.pumpAndSettle();

    env.analyzer.result = const [
      SweepConflict(
        txid: _attackTxid,
        fee: 1410,
        vSize: 141,
        signalsRbf: true,
        descendants: [
          (
            txid:
                'ef'
                'efefefefefefefefefefefefefefefefefefefefefefefefefefefefefefef',
            fee: 20000,
            vSize: 110.0,
          ),
        ],
      ),
    ];
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-review-updated')), findsOneWidget);
    expect(env.pushed, isNot(contains(AppRouteNames.sendConfirm)));
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    final tx = env.sendInfo.transaction!;
    expect(tx.totalInputAmount - tx.outputs.single.amount, greaterThan(1410 + 20000));
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('AH4: 음수 수수료 응답은 조회 실패로(대체 수수료가 없으면 실패·다시 시도)', (tester) async {
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const [], fastFee: -1);
    env.start();
    await tester.pumpAndSettle();
    expect(_koText((t.safety_guide.move.prepare_failed)), findsOneWidget);
    expect(find.byKey(const Key('safety-guide-button')), findsOneWidget);
  });

  testWidgets('AH4: 음수 수수료 응답 + 옛 수수료가 있으면(지금 이동) 그 값으로, 조회 시각은 없음', (tester) async {
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const [], fastFee: -1);
    SafetyAssistFlow.moveNow(
      env.host(),
      walletId: 1,
      destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
      fallbackFeeRate: 4,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
    expect(find.byKey(const Key('safety-assist-review-fee-quoted')), findsNothing);
  });

  testWidgets('AH8: 준비된 비상 이동은 분석 전에 먼저(수수료 조회 실패와 무관), 다른 방법 보기 → 분석', (tester) async {
    final env = await pump(
      tester,
      utxos: [_utxo(incident, 1, 50000)],
      conflicts: const [],
      fastFee: null,
      rescueReady: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
      rescueCanMoveNow: true,
    );
    env.start();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-rescue-ready')), findsOneWidget);
    expect(env.analyzer.calls, 0);

    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    expect(env.rescue!.moves, 1); // Track I의 검증된 지금 이동으로

    await tester.tap(find.byKey(const Key('safety-assist-other-options')));
    await tester.pumpAndSettle();
    expect(env.analyzer.calls, 1);
    expect(find.byKey(const Key('safety-assist-analyzing')), findsOneWidget); // 수수료 실패 → 실패 상태(분석 화면)
  });

  testWidgets('Grok §3: 지금 이동에서 대체가 막히면 이유를 먼저, 그 다음 남은 코인 검토(의심 거래 코인 빠짐 안내)', (tester) async {
    final env = await pump(
      tester,
      utxos: [_utxo(incident, 1, 50000)],
      conflicts: const [SweepConflict(txid: _attackTxid, fee: 1410, vSize: 141, signalsRbf: true, confirmed: true)],
    );
    SafetyAssistFlow.moveNow(
      env.host(),
      walletId: 1,
      destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-unavailable')), findsOneWidget);
    expect(find.byKey(const Key('safety-assist-review')), findsNothing);
    expect(_koText((t.premium.protect.reason_confirmed)), findsOneWidget);

    await tester.tap(find.byKey(const Key('safety-guide-button'))); // 남은 비트코인 보호 → 바로 검토
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
    expect(find.byKey(const Key('safety-assist-review-excludes')), findsOneWidget);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    expect(env.pushed.last, AppRouteNames.sendConfirm);
  });

  /// 흐름을 여는 화면(비상 이동 준비 화면 자리). 흐름이 닫힌 뒤 이 화면이 남아 있어야 한다(두 번 닫히면 사라진다)
  Future<BuildContext> pushOpener(WidgetTester tester, BuildContext host) async {
    late BuildContext opener;
    unawaited(
      Navigator.of(host).push(
        MaterialPageRoute<void>(
          builder: (context) {
            opener = context;
            return const Scaffold(body: Text('opener'));
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    return opener;
  }

  // 지금 이동에서 다시 확인한 비상 목적지가 그사이 무효가 됐으면(사고·같은 시드·사용 주의, 여기서는 지워짐) 조용히 멈추지 않고
  // "목적지를 다시 정해 주세요"를 알린 뒤 흐름만 닫는다(검토 화면이 거절할 때와 같은 방식). M08로 빠지는 지갑이 늘어 더 자주 생긴다
  testWidgets('지금 이동: 수수료를 받는 사이 목적지가 무효가 되면 알리고 닫는다', (tester) async {
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const []);
    final opener = await pushOpener(tester, env.host());
    final fee = Completer<double?>();
    SafetyAssistFlow.fastFeeRateOverride = () => fee.future;
    SafetyAssistFlow.moveNow(
      opener,
      walletId: 1,
      destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600)); // 분석 → 수수료 조회에서 기다림
    env.wallets.wallets.remove(destination);
    fee.complete(3);
    await tester.pumpAndSettle();

    expect(_koText(t.premium.rescue.destination_invalid), findsOneWidget);
    expect(find.byKey(const Key('safety-assist-unavailable')), findsNothing, reason: '흐름을 닫는다');
    expect(find.text('opener'), findsOneWidget, reason: '흐름을 연 화면은 남는다(한 번만 닫힘)');
    expect(find.byKey(const Key('safety-assist-review')), findsNothing);
    expect(env.pushed, isNot(contains(AppRouteNames.sendConfirm)));
    await tester.pump(const Duration(seconds: 4)); // 토스트
  });

  testWidgets('지금 이동: 대체가 막힌 화면에서 남은 비트코인 옮기기를 누를 때 목적지가 무효면 알리고 닫는다', (tester) async {
    final env = await pump(
      tester,
      utxos: [_utxo(incident, 1, 50000)],
      conflicts: const [SweepConflict(txid: _attackTxid, fee: 1410, vSize: 141, signalsRbf: true, confirmed: true)],
    );
    final opener = await pushOpener(tester, env.host());
    SafetyAssistFlow.moveNow(
      opener,
      walletId: 1,
      destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-unavailable')), findsOneWidget);
    env.wallets.wallets.remove(destination);
    await tester.tap(find.byKey(const Key('safety-guide-button'))); // 남은 비트코인 옮기기
    await tester.pumpAndSettle();

    expect(_koText(t.premium.rescue.destination_invalid), findsOneWidget);
    expect(find.byKey(const Key('safety-assist-unavailable')), findsNothing, reason: '흐름을 닫는다');
    expect(find.text('opener'), findsOneWidget, reason: '흐름을 연 화면은 남는다(한 번만 닫힘)');
    expect(find.byKey(const Key('safety-assist-review')), findsNothing);
    expect(env.pushed, isNot(contains(AppRouteNames.sendConfirm)));
    await tester.pump(const Duration(seconds: 4)); // 토스트
  });

  // 분석 마지막 대기 중 사용자가 뒤로 가면, 닫히는 전환 동안 흐름 화면은 아직 mounted다. 그때 분석이 끝나도 흐름을 연 화면을
  // 한 번 더 닫거나(목적지 무효) 그 위에 검토를 띄우면(목적지 유효) 안 된다(Codex·Claude 리뷰 재현)
  for (final invalid in [true, false]) {
    testWidgets('지금 이동: 분석 마지막 대기 중 뒤로 가면 흐름을 연 화면에 그대로 남는다(목적지 ${invalid ? '무효' : '유효'})', (tester) async {
      final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const []);
      final opener = await pushOpener(tester, env.host());
      final fee = Completer<double?>();
      SafetyAssistFlow.fastFeeRateOverride = () => fee.future;
      final moving = SafetyAssistFlow.moveNow(
        opener,
        walletId: 1,
        destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600)); // 분석 → 수수료 조회에서 기다림
      final flow = ModalRoute.of(tester.element(find.byKey(const Key('safety-assist-analyzing'))))!;
      if (invalid) env.wallets.wallets.remove(destination);
      fee.complete(3);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250)); // 마지막 단계 대기 중
      flow.navigator!.pop(); // 사용자가 뒤로
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250)); // 닫히는 전환(0.5초) 중에 분석이 끝난다
      // 경합 구간: 이미 맨 위가 아닌 흐름이 아직 그려지고 있고(mounted), 분석이 끝나 다음 단계를 그렸다
      expect(flow.isCurrent, isFalse);
      expect(find.byKey(const Key('safety-assist-unavailable')), findsOneWidget);
      await tester.pumpAndSettle();
      await moving;

      expect(find.byKey(const Key('safety-assist-review')), findsNothing, reason: '떠난 흐름이 검토를 띄우지 않는다');
      expect(find.text('opener'), findsOneWidget, reason: '흐름을 연 화면은 그대로');
      expect(_koText(t.premium.rescue.destination_invalid), findsNothing, reason: '이미 떠난 흐름은 알리지도 않는다');
      expect(env.pushed, isNot(contains(AppRouteNames.sendConfirm)));
    });
  }

  /// 사용자가 검토에서 뒤로 간다. 닫히는 전환 동안 검토는 아직 mounted다
  Future<void> userBack(WidgetTester tester) async {
    ModalRoute.of(tester.element(find.byKey(const Key('safety-assist-review'))))!.navigator!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  // 검토에서 확인을 누른 뒤 마지막 확인(코인·충돌 다시 읽기)을 기다리는 사이 사용자가 뒤로 가면, 그 뒤 확인이 끝나도 떠난 검토가
  // 한 화면을 더 닫거나(목적지 거절·옮길 것 없음: 흐름을 연 화면까지 닫혔다) 보내기 확인을 띄우면(유효: 연 화면 위에 떴다) 안 된다
  for (final outcome in ['rejected', 'nothing left', 'valid']) {
    testWidgets('지금 이동: 검토의 마지막 확인을 기다리는 중 뒤로 가면 흐름을 연 화면에 남는다($outcome)', (tester) async {
      final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const []);
      final opener = await pushOpener(tester, env.host());
      SafetyAssistFlow.moveNow(
        opener,
        walletId: 1,
        destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
      );
      await tester.pumpAndSettle();
      env.analyzer.gate = Completer<void>();
      if (outcome == 'rejected') await env.safety.setCaution(2, true);
      if (outcome == 'nothing left') env.wallets.utxos.clear();
      await tester.tap(find.byKey(const Key('safety-guide-button')));
      await tester.pump();
      await userBack(tester);
      env.analyzer.gate!.complete();
      await tester.pumpAndSettle();

      expect(find.text('opener'), findsOneWidget, reason: '흐름을 연 화면은 그대로');
      expect(env.pushed, isNot(contains(AppRouteNames.sendConfirm)), reason: '떠난 검토는 보내기 확인을 띄우지 않는다');
      await tester.pump(const Duration(seconds: 4)); // 고치기 전에는 거절 토스트가 떴다
    });
  }

  testWidgets('사건 대응: 검토의 마지막 확인을 기다리는 중 뒤로 가면 목적지 화면에 남는다', (tester) async {
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const []);
    env.start();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-assist-destination-wallet-2')));
    await tester.pumpAndSettle();
    env.analyzer.gate = Completer<void>();
    await env.safety.setCaution(2, true);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pump();
    await userBack(tester);
    env.analyzer.gate!.complete();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('safety-assist-destination')), findsOneWidget, reason: '목적지 화면에 남는다');
    await tester.pump(const Duration(seconds: 4));
  });

  // 직접 입력 주소는 마지막에 제외 지갑에서 도출되는지 실제 Isolate.run으로 확인한다. 그 사이 뒤로 가면, 거절이든(그 아래 화면을
  // 하나 더 닫았다) 통과든(보내기 확인을 띄웠다) 떠난 검토는 아무것도 하지 않는다
  for (final (name, derives) in [('rejected', true), ('valid', false)]) {
    testWidgets('지금 이동: 직접 입력 주소의 도출 검사를 기다리는 중 뒤로 가면 흐름을 연 화면에 남는다($name)', (tester) async {
      final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const []);
      final opener = await pushOpener(tester, env.host());
      final openerRoute = ModalRoute.of(opener)!;
      // 거절: 사고 지갑의 아직 만들지 않은 주소. 통과: 이 기기에 없는 지갑의 주소
      final address = (derives ? incident : _wallet(9, 9)).walletBase.getAddress(3);
      SafetyAssistFlow.moveNow(
        opener,
        walletId: 1,
        destination: RescueDestination(address: address, setAt: DateTime(2026, 10, 20)),
      );
      await tester.pumpAndSettle();
      final review = ModalRoute.of(tester.element(find.byKey(const Key('safety-assist-review'))))!;
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('safety-guide-button'))); // 검사가 실제 isolate에서 시작된다
        review.navigator!.pop(); // 검사 중에 사용자가 뒤로
      });
      // 앱에서처럼 먼저 흐름이 닫혀(맨 위였다) 연 화면이 맨 위가 된 뒤에 검사 결과가 닿게 한다(가짜 시계가 멈춰 검토는 닫히는 중)
      await tester.pump();
      expect(openerRoute.isCurrent, isTrue);
      await tester.runAsync(() async {
        // 같은 검사를 한 번 더 돌려 끝날 때까지 기다린 뒤(먼저 시작한 검토 쪽이 먼저 끝난다) 결과가 닿을 시간을 조금 둔다
        final result = await SafetyAssist.derivesFromExcludedWallet(
          env.wallets,
          incidentWallet: incident,
          address: address,
          safetyState: env.safety.state,
        );
        expect(result, derives);
        for (var i = 0; i < 50 && openerRoute.isActive && !env.pushed.contains(AppRouteNames.sendConfirm); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();

      expect(openerRoute.isActive, isTrue, reason: '흐름을 연 화면은 그대로');
      expect(env.pushed, isNot(contains(AppRouteNames.sendConfirm)), reason: '떠난 검토는 보내기 확인을 띄우지 않는다');
      await tester.pump(const Duration(seconds: 4));
    });
  }

  // 검토가 끝난 뒤 흐름은 자기 화면만 닫는다. 그냥 뒤로 가면 흐름이 맨 위라 닫고, popUntil처럼 여러 화면을 한꺼번에 치우면
  // 흐름은 아직 mounted지만 맨 위가 아니라 닫지 않는다(고치기 전에는 흐름을 연 화면까지 닫았다)
  for (final mode in ['back', 'popUntil']) {
    testWidgets('지금 이동: 검토가 $mode로 닫히면 흐름만 닫히고 연 화면은 남는다', (tester) async {
      final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const []);
      final opener = await pushOpener(tester, env.host());
      final openerRoute = ModalRoute.of(opener)!;
      final moving = SafetyAssistFlow.moveNow(
        opener,
        walletId: 1,
        destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
      );
      await tester.pumpAndSettle();
      final review = ModalRoute.of(tester.element(find.byKey(const Key('safety-assist-review'))))!;
      if (mode == 'back') {
        review.navigator!.pop();
      } else {
        review.navigator!.popUntil((route) => route == openerRoute);
      }
      await tester.pumpAndSettle();
      await moving;

      expect(find.text('opener'), findsOneWidget);
      expect(find.byKey(const Key('safety-assist-review')), findsNothing);
      expect(find.byKey(const Key('safety-assist-unavailable')), findsNothing, reason: '흐름은 닫혔다');
    });
  }

  // 새 핫월렛을 만든 뒤 진행 단계(300ms × 4)를 도는 중 사용자가 뒤로 가면, 닫히는 진행 화면이 마지막에 검토로 바꿔 끼우며
  // 그 아래 목적지 화면을 검토로 바꿨다(pushReplacement는 맨 위 화면을 바꾼다)
  testWidgets('새 핫월렛: 진행 단계 중 뒤로 가면 목적지 화면에 남는다', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const []);
    env.start();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button'))); // 남은 비트코인 옮기기 → 목적지
    await tester.pumpAndSettle();
    final newHot = find.byKey(const Key('safety-assist-destination-new-hot'));
    await tester.scrollUntilVisible(newHot, 200);
    await tester.tap(newHot);
    await tester.pump();
    // 지갑 재료는 실제 isolate(compute)에서 만든다
    for (var i = 0; i < 200 && env.wallets.wallets.length < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(env.wallets.wallets.length, 3, reason: '새 핫월렛을 만들었다');
    await tester.pump(const Duration(milliseconds: 900)); // 진행 단계 넷 중 셋
    final progress = ModalRoute.of(tester.element(find.byKey(const Key('safety-assist-move-progress'))))!;
    progress.navigator!.pop(); // 마지막 단계 중 사용자가 뒤로(닫히는 전환 0.5초 동안 진행 화면은 아직 mounted)
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('safety-assist-destination')), findsOneWidget, reason: '목적지 화면에 남는다');
    expect(find.byKey(const Key('safety-assist-review')), findsNothing, reason: '떠난 진행 화면이 검토를 띄우지 않는다');
  });

  // 새 핫월렛: 기기 비밀번호를 확인하는(수 ms) 사이 뒤로 가고 비밀번호가 없다고 나오면, 떠난 진행 화면은 안내를 띄우지 않는다
  // (고치기 전: 안내가 아래 목적지 화면 위에 떴고, 진행 화면이 사라진 뒤 그 [닫기]가 예외를 냈다)
  testWidgets('새 핫월렛: 기기 비밀번호 확인 중 뒤로 가면 비밀번호 안내를 띄우지 않는다', (tester) async {
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const []);
    env.auth.passcodeGate = Completer<bool>();
    env.start();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button'))); // 남은 비트코인 옮기기 → 목적지
    await tester.pumpAndSettle();
    final newHot = find.byKey(const Key('safety-assist-destination-new-hot'));
    await tester.scrollUntilVisible(newHot, 200);
    await tester.tap(newHot);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700)); // 진행 화면, 기기 비밀번호 확인 대기
    expect(env.auth.passcodeChecks, 1);
    ModalRoute.of(tester.element(find.byKey(const Key('safety-assist-move-progress'))))!.navigator!.pop(); // 사용자가 뒤로
    await tester.pump();
    env.auth.passcodeGate!.complete(false); // 기기 비밀번호 없음
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text(t.go_to_settings), findsNothing, reason: '떠난 진행 화면은 비밀번호 안내를 띄우지 않는다');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-destination')), findsOneWidget, reason: '목적지 화면에 남는다');
  });

  // 지금 이동으로 실제로 보내면 전송 화면이 보내기 완료로 넘어가며(pushAndRemoveUntil) 흐름의 화면들을 한꺼번에 치운다. 이때
  // 검토를 기다리던 흐름이 아직 mounted라 자기 자리를 닫으려 하면, 이미 맨 위가 된 보내기 완료 화면을 닫는다
  testWidgets('지금 이동: 실제 전송이 끝나면 보내기 완료 화면이 남는다', (tester) async {
    final realm = TestRealmManager();
    addTearDown(realm.dispose);
    await tester.runAsync(() => AssetLottie(TransactionLottiePath.checkSpinning).load());
    final node = _BroadcastNode();
    final recorder = ScreenViewRecorder();
    final utxoRepository = UtxoRepository(realm);
    final tags = UtxoTagProvider(utxoRepository);
    addTearDown(tags.dispose);
    final env = await pump(
      tester,
      utxos: [_utxo(incident, 1, 50000)],
      conflicts: const [],
      node: node,
      recorder: recorder,
      extraProviders: [
        ChangeNotifierProvider<ConnectivityProvider>.value(value: _Connectivity()),
        ChangeNotifierProvider<PriceProvider>.value(value: _Prices()),
        ChangeNotifierProvider<UtxoTagProvider>.value(value: tags),
        Provider<UtxoRepository>.value(value: utxoRepository),
        Provider<TransactionDraftRepository>.value(value: TransactionDraftRepository(realm)),
      ],
    );
    final opener = await pushOpener(tester, env.host());
    SafetyAssistFlow.moveNow(
      opener,
      walletId: 1,
      destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button'))); // 검토 → 보내기 확인
    await tester.pumpAndSettle();
    expect(env.pushed.last, AppRouteNames.sendConfirm);

    // 보내기 확인에서 서명한 뒤처럼 서명된 거래로 실제 전송 화면을 연다(지금 이동은 홈에서 시작한 보내기)
    final vault = SingleSignatureVault.fromEntropy(Uint8List.fromList(List.filled(16, 1)));
    final inputHash = 'c' * 64;
    final tx = Transaction.withInputsAndOutputs(
      [TransactionInput.forPayment(inputHash, 0, sequence: 0xfffffffd)],
      [
        TransactionOutput.forPayment(
          999000,
          vault.getAddress(1, isChange: true),
          derivationPath: '${vault.derivationPath}/1/1',
          isChangeOutput: true,
        ),
      ],
      AddressType.p2wpkh,
    );
    tx.utxoList.add(Utxo(inputHash, 0, 1000000, '${vault.derivationPath}/0/0'));
    tx.changeAddressDerivationPath = '${vault.derivationPath}/1/1';
    final psbt = Psbt.fromTransaction(tx, vault);
    final signed = Psbt.parse(vault.addSignatureToPsbt(psbt.serialize())).getSignedTransaction(AddressType.p2wpkh);
    realm.realm.write(
      () => realm.realm.add(
        UtxoMock.createUnspentRealmUtxo(walletId: 1, address: vault.getAddress(0), transactionHash: inputHash),
      ),
    );
    expect(env.sendInfo.sendEntryPoint, SendEntryPoint.home);
    env.sendInfo
      ..setWalletId(1)
      ..setTxWaitingForSign(psbt.serialize())
      ..setSignedResult(signed.serialize());
    unawaited(
      Navigator.of(
        env.host(),
      ).push(MaterialPageRoute<void>(builder: (_) => const LoaderOverlay(child: BroadcastingScreen()))),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.text(t.broadcasting_screen.btn_submit));
    for (var frame = 0; frame < 30 && node.broadcasts == 0; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(node.broadcasts, 1);
    node.sent.complete(Result.success(signed.transactionHash));
    // 전송 뒤 Realm 기록은 실제 비동기 시간이 필요하다
    var opened = false;
    for (var attempt = 0; attempt < 100 && !opened; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      opened = find.byType(BroadcastingCompleteScreen).evaluate().isNotEmpty;
    }
    expect(opened, isTrue, reason: '보내기 완료 화면이 열렸다');
    final complete = ModalRoute.of(tester.element(find.byType(BroadcastingCompleteScreen)))!;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(complete.isActive, isTrue, reason: '흐름이 보내기 완료 화면을 닫지 않는다');
    expect(find.byType(BroadcastingCompleteScreen), findsOneWidget);
    expect(recorder.names.last, AppRouteNames.broadcastingComplete, reason: '마지막으로 보인 화면');
  });

  testWidgets('Grok §4: 수수료 API 값이 비정상이면 노드 추정으로 계산하고 검토에 알림', (tester) async {
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const [], fastFee: 5000);
    SafetyAssistFlow.nodeFeeRateOverride = () async => 3;
    env.start();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-assist-destination-wallet-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-review-fee-fallback')), findsOneWidget);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    expect(env.sendInfo.feeRate, lessThan(10));
  });

  testWidgets('Grok §4: 수수료가 받는 금액의 20%를 넘으면 막고, 더 낮은 수수료로 다시 계산한 뒤에만 넘김', (tester) async {
    final env = await pump(tester, utxos: [_utxo(incident, 1, 2000)], conflicts: const [], fastFee: 10);
    env.start();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-assist-destination-wallet-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-review-fee-excessive')), findsOneWidget);

    for (var i = 0; i < 4 && find.byKey(const Key('safety-assist-review-fee-excessive')).evaluate().isNotEmpty; i++) {
      await tester.tap(find.byKey(const Key('safety-guide-button'))); // 더 낮은 수수료로 다시 계산
      await tester.pumpAndSettle();
      expect(env.pushed, isNot(contains(AppRouteNames.sendConfirm)));
    }
    expect(find.byKey(const Key('safety-assist-review-fee-excessive')), findsNothing);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    final tx = env.sendInfo.transaction!;
    final fee = tx.totalInputAmount - tx.outputs.single.amount;
    expect(fee * 100, lessThanOrEqualTo(tx.outputs.single.amount * SweepFee.maxSharePercent));
  });

  group('lead: 대체 하한 20% 예외', () {
    // 상대가 약 110 vB를 200 sat/vB로(수수료 22,000) 가져가는 중. 되찾으려면 하한만으로도 받는 금액의 20%를 넘는다
    SweepConflict attack({required bool verified}) =>
        SweepConflict(txid: _attackTxid, fee: 22000, vSize: 110, signalsRbf: true, feeVerified: verified);
    late UtxoState stolen, rest;
    setUp(() {
      stolen = _utxo(incident, 0, 100000, status: UtxoStatus.outgoing, spentBy: _attackTxid);
      rest = _utxo(incident, 1, 30000);
    });
    int feeOf(Transaction tx) => tx.totalInputAmount - tx.outputs.single.amount;
    Finder button(String text) =>
        find.descendant(of: find.byKey(const Key('safety-guide-button')), matching: find.text(text));

    Future<void> openReview(WidgetTester tester, Future<AssistExit?> Function() start) async {
      start();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('safety-guide-button'))); // 대체 거래 준비
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('safety-assist-destination-wallet-2')));
      await tester.pumpAndSettle();
    }

    testWidgets('확인한 하한이 20%를 넘으면 수수료·비율 경고, 첫 누름은 넘기지 않고 두 번째에 하한 수수료로 넘김', (tester) async {
      final env = await pump(tester, utxos: [stolen, rest], conflicts: [attack(verified: true)]);
      await openReview(tester, env.start);
      final floor = SweepBuilder.plan(
        wallet: incident,
        utxos: [stolen, rest],
        conflicts: [attack(verified: true)],
        fastFeeRate: 0,
      );
      expect(SweepFee.isExcessive(floor), isTrue);
      final percent = (floor.fee * 100 / floor.amount).ceil();
      expect(
        find.descendant(
          of: find.byKey(const Key('safety-assist-review-replacement-fee-high')),
          matching: _koText((t.premium.assist.replacement_fee_high(percent: percent))),
        ),
        findsOneWidget,
      );
      // 정확한 수수료는 버튼 위 네트워크 수수료 줄
      expect(
        tester.widget<Text>(find.byKey(const Key('safety-assist-review-fee-amount'))).data,
        BitcoinUnit.btc.displayBitcoinAmount(floor.fee, withUnit: true),
      );
      expect(find.byKey(const Key('safety-assist-review-fee-excessive')), findsNothing);
      // 남은 코인만 옮기기는 따로 고를 때만
      expect(
        find.descendant(
          of: find.byKey(const Key('safety-assist-review-remaining-only')),
          matching: find.text(t.premium.assist.move_remaining_only),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('safety-guide-button')));
      await tester.pumpAndSettle();
      expect(env.pushed, isNot(contains(AppRouteNames.sendConfirm)));
      expect(button(t.premium.assist.replacement_fee_confirm), findsOneWidget);

      await tester.tap(find.byKey(const Key('safety-guide-button')));
      await tester.pumpAndSettle();
      expect(env.pushed.last, AppRouteNames.sendConfirm);
      final tx = env.sendInfo.transaction!;
      expect(feeOf(tx), floor.feeFloor);
      expect(tx.inputs.map((i) => i.transactionHash), contains(stolen.transactionHash)); // 계속 대체
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('고른 수수료율 때문에 20%를 넘으면(하한은 아래) 더 낮은 수수료 → 하한, 계속 대체', (tester) async {
      const cheap = SweepConflict(txid: _attackTxid, fee: 1410, vSize: 141, signalsRbf: true);
      final env = await pump(tester, utxos: [stolen, rest], conflicts: const [cheap], fastFee: 300);
      await openReview(tester, env.start);
      expect(find.byKey(const Key('safety-assist-review-fee-excessive')), findsOneWidget);
      expect(button(t.premium.assist.recalculate_lower_fee), findsOneWidget);

      await tester.tap(find.byKey(const Key('safety-guide-button')));
      await tester.pumpAndSettle();
      expect(env.pushed, isNot(contains(AppRouteNames.sendConfirm)));
      expect(find.byKey(const Key('safety-assist-review-fee-excessive')), findsNothing);
      expect(find.byKey(const Key('safety-assist-review-updated')), findsOneWidget);
      expect(find.byKey(const Key('safety-assist-review-replace-warning')), findsOneWidget);
      expect(find.byKey(const Key('safety-assist-review-excludes')), findsNothing);

      await tester.tap(find.byKey(const Key('safety-guide-button')));
      await tester.pumpAndSettle();
      expect(env.pushed.last, AppRouteNames.sendConfirm);
      final tx = env.sendInfo.transaction!;
      final floor = SweepBuilder.plan(
        wallet: incident,
        utxos: [stolen, rest],
        conflicts: const [cheap],
        fastFeeRate: 0,
      );
      expect(feeOf(tx), floor.feeFloor);
      expect(tx.inputs.map((i) => i.transactionHash), contains(stolen.transactionHash));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('값을 모르는 입력이 있는 충돌이면 하한이어도 20%로 막고, 남은 코인만은 직접 골라야 바뀜', (tester) async {
      final env = await pump(tester, utxos: [stolen, rest], conflicts: [attack(verified: false)]);
      await openReview(tester, env.start);
      expect(find.byKey(const Key('safety-assist-review-fee-excessive')), findsOneWidget);
      expect(find.byKey(const Key('safety-assist-review-replacement-fee-high')), findsNothing);

      // 하한이라 대체한 채로 더 낮출 수 없다(버튼 비활성), 남은 코인만으로 자동으로 바꾸지 않는다
      await tester.tap(find.byKey(const Key('safety-guide-button')), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(env.pushed, isNot(contains(AppRouteNames.sendConfirm)));
      expect(find.byKey(const Key('safety-assist-review-replace-warning')), findsOneWidget);
      expect(find.byKey(const Key('safety-assist-review-excludes')), findsNothing);

      await tester.ensureVisible(find.byKey(const Key('safety-assist-review-remaining-only')));
      await tester.tap(find.byKey(const Key('safety-assist-review-remaining-only')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('safety-assist-review-updated')), findsOneWidget);
      expect(find.byKey(const Key('safety-assist-review-excludes')), findsOneWidget);
      await tester.tap(find.byKey(const Key('safety-guide-button')));
      await tester.pumpAndSettle();
      expect(env.pushed.last, AppRouteNames.sendConfirm);
      expect(env.sendInfo.transaction!.inputs.single.transactionHash, rest.transactionHash);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  // Grok §5 + POLISH H8/R21: 받는 지갑 검증 줄은 목적지 줄과 검토 둘 다, 확인 방법으로 고른다(직접 비교는 검증처럼 보이지 않게)
  for (final (name, method, text, asset) in [
    ('미검증', null, t.premium.destination.not_verified, 'circle-info.svg'),
    ('주소 QR 일치', VerificationMethod.qr, t.premium.destination.verified_on(date: '26.10.19'), 'shield-check.svg'),
    ('직접 비교', VerificationMethod.user, t.premium.destination.confirmed_on(date: '26.10.19'), 'circle-check.svg'),
  ]) {
    testWidgets('Grok §5·R21: 받는 지갑 검증 상태를 확인 방법대로($name)', (tester) async {
      final env = await pump(
        tester,
        utxos: [_utxo(incident, 1, 50000)],
        conflicts: const [],
        verifications: {
          if (method != null)
            2: WatchOnlyVerification(
              method: method,
              result: VerificationResult.match,
              descriptorHash: WalletVerification.descriptorHash(destination.descriptor),
              at: DateTime(2026, 10, 19),
            ),
        },
      );
      env.start();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('safety-guide-button')));
      await tester.pumpAndSettle();
      final row = find.byKey(const Key('safety-assist-destination-wallet-2'));
      expect(find.descendant(of: row, matching: _koText(text)), findsOneWidget);
      expect(_iconIn(row, asset), findsWidgets);
      if (method == VerificationMethod.user) expect(_iconIn(row, 'shield-check.svg'), findsNothing); // 검증 아이콘 아님
      await tester.tap(row);
      await tester.pumpAndSettle();
      final line = find.byKey(const Key('safety-assist-review-verification'));
      expect(find.descendant(of: line, matching: _koText(text)), findsOneWidget);
      expect(_iconIn(line, asset), findsOneWidget);
    });
  }

  group('Grok G6: 열린 기준점 검토 거래(사용자 거래일 수 있어 대체 안 함)', () {
    const reviewTxid = 'c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3';
    final baselines = {
      1: WalletBaseline(height: 100, at: DateTime(2026, 10, 1), pendingSentAtBaseline: const {reviewTxid}),
    };
    final reviewRecord = TransactionRecord(
      reviewTxid,
      DateTime(2026, 10, 1),
      0,
      TransactionType.sent,
      null,
      -40000,
      200,
      const [],
      const [],
      110,
      DateTime(2026, 10, 1),
    );
    Finder line(String key, String text) => find.descendant(of: find.byKey(Key(key)), matching: _koText((text)));
    Future<void> moveNow(WidgetTester tester, BuildContext host) async {
      SafetyAssistFlow.moveNow(
        host,
        walletId: 1,
        destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('검토 거래만 빠지면 중립 안내(확인 중인 거래), 그 거래 코인은 넣지 않음', (tester) async {
      final rest = _utxo(incident, 1, 50000);
      final env = await pump(
        tester,
        utxos: [_utxo(incident, 0, 40000, status: UtxoStatus.outgoing, spentBy: reviewTxid), rest],
        conflicts: const [],
        withIncident: false,
        baselines: baselines,
      );
      env.wallets.records[reviewTxid] = reviewRecord;
      await moveNow(tester, env.host());

      expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
      expect(line('safety-assist-review-excludes-review', t.premium.assist.excludes_under_review), findsOneWidget);
      expect(find.byKey(const Key('safety-assist-review-excludes')), findsNothing); // 의심 거래 안내는 아님
      await tester.tap(find.byKey(const Key('safety-guide-button')));
      await tester.pumpAndSettle();
      expect(env.pushed.last, AppRouteNames.sendConfirm);
      final tx = env.sendInfo.transaction!;
      expect(tx.inputs.single.transactionHash, rest.transactionHash);
      expect(tx.inputs.every((i) => i.sequence == SweepBuilder.rbfSequence), isTrue);
    });

    testWidgets('사건 코인과 검토 거래 코인이 함께 빠지면 두 안내 모두', (tester) async {
      final env = await pump(
        tester,
        utxos: [_utxo(incident, 0, 40000, status: UtxoStatus.outgoing, spentBy: reviewTxid), _utxo(incident, 1, 50000)],
        conflicts: const [SweepConflict(txid: _attackTxid, fee: 1410, vSize: 141, signalsRbf: true, confirmed: true)],
        baselines: baselines,
      );
      env.wallets.records[reviewTxid] = reviewRecord;
      await moveNow(tester, env.host());
      await tester.tap(find.byKey(const Key('safety-guide-button'))); // 대체 불가(P6) → 남은 비트코인 검토
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
      expect(line('safety-assist-review-excludes', t.premium.assist.excludes_suspicious), findsOneWidget);
      expect(line('safety-assist-review-excludes-review', t.premium.assist.excludes_under_review), findsOneWidget);
    });
  });

  group('H1: 가짜 잔액이면 Assist에 실제 금액을 보이지 않음(safetyHidesAmounts), 옛 잔액 숨김은 따르지 않음(M28)', () {
    for (final (mode, hidden, fake) in const [('표시', false, false), ('가짜 잔액', false, true), ('옛 잔액 숨김', true, false)]) {
      testWidgets(mode, (tester) async {
        final shows = !fake;
        final env = await pump(
          tester,
          utxos: [
            _utxo(incident, 0, 90000, status: UtxoStatus.outgoing, spentBy: _attackTxid),
            _utxo(incident, 1, 30000, status: UtxoStatus.locked),
          ],
          conflicts: const [SweepConflict(txid: _attackTxid, fee: 1410, vSize: 141, signalsRbf: true)],
          preferences: _Preferences(hidden: hidden, fake: fake),
        );
        env.wallets.balances[1] = 120000;
        env.start();
        await tester.pumpAndSettle();
        // P2 요약의 남은 비트코인(잠긴 30,000)
        expect(
          find.text(BitcoinUnit.btc.displayBitcoinAmount(30000, withUnit: true)),
          shows ? findsOneWidget : findsNothing,
        );
        expect(find.text(t.premium.assist.hidden), shows ? findsNothing : findsOneWidget);

        await tester.tap(find.byKey(const Key('safety-guide-button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('safety-assist-destination-wallet-2')));
        await tester.pumpAndSettle();
        // 검토의 보내는 지갑 카드 잔액. 가짜 잔액이면 실제 대신 가짜 금액(앱 잔액 표시 설정과 같게)
        expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
        expect(
          find.text(BitcoinUnit.btc.displayBitcoinAmount(120000, withUnit: true)),
          shows ? findsOneWidget : findsNothing,
        );
        expect(
          find.text(BitcoinUnit.btc.displayBitcoinAmount(777, withUnit: true)),
          fake ? findsWidgets : findsNothing,
        );
      });
    }
  });

  testWidgets('H2: 받는 주소는 줄 수 제한 없이 끝까지(320dp·2.0배 글자에서도 대조할 마지막 글자가 남음)', (tester) async {
    tester.view.physicalSize = const Size(320 * 3, 2000 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const [], textScale: 2);
    env.start();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button'))); // 대체 없음(P6) → 남은 비트코인
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-assist-destination-wallet-2')));
    await tester.pumpAndSettle();

    final address = find.descendant(
      of: find.byKey(const Key('safety-assist-review-address')),
      matching: find.byWidgetPredicate(
        (w) =>
            w is RichText &&
            RegExp(r'^(bc|tb|bcrt)1[02-9ac-hj-np-z]{8,}$').hasMatch(w.text.toPlainText().replaceAll(' ', '')),
      ),
    );
    expect(address, findsOneWidget);
    await tester.ensureVisible(address);
    await tester.pumpAndSettle();
    final paragraph = tester.renderObject<RenderParagraph>(address);
    expect(tester.widget<RichText>(address).maxLines, isNull);
    expect(paragraph.didExceedMaxLines, isFalse);
    // 여러 줄로 감싸여도 마지막 묶음(굵게)까지 그려진다
    final last = tester.widget<RichText>(address).text.toPlainText().split(' ').last;
    expect(
      paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: paragraph.text.toPlainText().length - last.length,
          extentOffset: paragraph.text.toPlainText().length,
        ),
      ),
      isNotEmpty,
    );
  });

  testWidgets('H5: 이미 있는 다른 시드 핫월렛 목적지의 부제는 지갑 종류(새 니모닉 안내 아님)', (tester) async {
    final env = await pump(
      tester,
      utxos: [_utxo(incident, 1, 50000)],
      conflicts: const [],
      wallets: [incident, destination, _hotWallet(3, 3)],
    );
    env.start();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();

    final row = find.byKey(const Key('safety-assist-destination-wallet-3'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: _koText((t.wallet_home_screen.wallet_filter.hot))), findsOneWidget);
    expect(find.descendant(of: row, matching: _koText((t.premium.destination.new_hot_wallet_body))), findsNothing);
    // 새 핫월렛 줄은 그대로 새 니모닉 안내
    expect(
      find.descendant(
        of: find.byKey(const Key('safety-assist-destination-new-hot')),
        matching: _koTextContaining((t.premium.destination.new_hot_wallet_body)),
      ),
      findsOneWidget,
    );
  });

  testWidgets('H3: 준비된 이동 카드의 버튼은 비상 목적지로 바로 검토', (tester) async {
    final env = await pump(
      tester,
      utxos: [_utxo(incident, 1, 50000)],
      conflicts: const [],
      rescueReady: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
    );
    env.start();
    await tester.pumpAndSettle();
    final button = find.descendant(
      of: find.byKey(const Key('safety-assist-rescue-card')),
      matching: _koText((t.premium.rescue.move_now)),
    );
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
    await tester.tap(find.byKey(const Key('safety-guide-button')));
    await tester.pumpAndSettle();
    expect(env.sendInfo.transaction!.outputs.single.getAddress(), destination.walletBase.getAddress(0));
  });

  testWidgets('H12: 준비된 비상 이동 단계는 초안 있음 → 마지막 갱신 · 검토할 때 다시 계산', (tester) async {
    final preparedAt = DateTime.now().subtract(const Duration(minutes: 3));
    final env = await pump(
      tester,
      utxos: [_utxo(incident, 1, 50000)],
      conflicts: const [],
      rescueReady: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
      rescueCanMoveNow: true,
      rescueDraft: RescueDraftSummary(
        destinationAddress: destination.walletBase.getAddress(0),
        amount: 49000,
        fee: 1000,
        inputCount: 1,
        feeRate: 3,
        preparedAt: preparedAt,
      ),
    );
    env.start();
    await tester.pumpAndSettle();
    // H4: Premium "순간" 머리(회색 원 위 다이아 아님)
    final page = find.byKey(const Key('safety-assist-rescue-ready'));
    expect(find.descendant(of: page, matching: find.byType(PremiumHero)), findsOneWidget);
    expect(find.descendant(of: page, matching: find.byType(SafetyIconCircle)), findsNothing);
    final r = t.premium.rescue;
    final description = [
      r.card_body,
      [r.last_updated(time: formatHomeRelativeTime(preparedAt, DateTime.now())), r.recalc_note].join(' · '),
    ].join('\n');
    expect(
      find.descendant(of: find.byKey(const Key('safety-assist-rescue-ready')), matching: _koText((description))),
      findsOneWidget,
    );
  });

  testWidgets('H6: 주소 직접 입력은 공용 시트(형식이 틀리면 확인 비활성, 맞으면 활성)', (tester) async {
    final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const []);
    env.start();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('safety-guide-button'))); // P6 → 목적지
    await tester.pumpAndSettle();
    final manual = find.byKey(const Key('safety-assist-destination-address'));
    await tester.ensureVisible(manual);
    await tester.pumpAndSettle();
    await tester.tap(manual);
    await tester.pumpAndSettle();
    expect(find.byType(SafetyAddressEntry), findsOneWidget);
    bool confirmActive() =>
        tester.widget<InlineActionButton>(find.byKey(const Key('safety-assist-address-confirm'))).isActive;

    await tester.enterText(find.byKey(const Key('safety-assist-address-field')), 'nope');
    await tester.pump();
    expect(confirmActive(), isFalse);
    await tester.enterText(
      find.byKey(const Key('safety-assist-address-field')),
      'bcrt1qxa3vg30kvqsd73knsv0dj8z26jx223chv8fzcx',
    );
    await tester.pump();
    expect(confirmActive(), isTrue);
    expect(env.analyzer.calls, 1);
  });

  testWidgets('GPT M6: 독일어·2.0배·320dp에서도 Assist 요약 줄이 넘치지 않음', (tester) async {
    final previous = LocaleSettings.currentLocale;
    LocaleSettings.setLocaleSync(AppLocale.de);
    addTearDown(() => LocaleSettings.setLocaleSync(previous));
    tester.view.physicalSize = const Size(320 * 3, 2400 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final env = await pump(
      tester,
      utxos: [
        _utxo(incident, 0, 90000, status: UtxoStatus.outgoing, spentBy: _attackTxid),
        _utxo(incident, 1, 30000, status: UtxoStatus.locked),
      ],
      conflicts: const [SweepConflict(txid: _attackTxid, fee: 1410, vSize: 141, signalsRbf: true)],
      preferences: _Preferences(hidden: false),
      textScale: 2,
    );
    env.start();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-assist-options')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('POLISH §10 iOS 시뮬레이터 검토(320dp)', () {
    final utxos = [
      _utxo(incident, 0, 90000, status: UtxoStatus.outgoing, spentBy: _attackTxid),
      _utxo(incident, 1, 30000, status: UtxoStatus.locked),
    ];
    const conflicts = [SweepConflict(txid: _attackTxid, fee: 1410, vSize: 141, signalsRbf: true)];

    Future<void> openOptions(WidgetTester tester, double textScale, {double height = 2400}) async {
      tester.view.physicalSize = Size(320 * 3, height * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final env = await pump(
        tester,
        utxos: utxos,
        conflicts: conflicts,
        preferences: _Preferences(hidden: false),
        textScale: textScale,
      );
      env.start();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('safety-assist-options')), findsOneWidget);
    }

    List<TextBox> glyphBoxes(WidgetTester tester, Finder text) {
      final paragraph = tester.renderObject<RenderParagraph>(text);
      return paragraph.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: paragraph.text.toPlainText().length),
      );
    }

    /// 글자(상자 아님)가 실제로 끝나는 x
    double glyphRight(WidgetTester tester, Finder text) =>
        tester
            .renderObject<RenderParagraph>(text)
            .localToGlobal(Offset(glyphBoxes(tester, text).map((b) => b.right).reduce((a, b) => a > b ? a : b), 0))
            .dx;

    /// 그려진 줄 수
    int lines(WidgetTester tester, Finder text) => glyphBoxes(tester, text).map((b) => b.top.round()).toSet().length;

    testWidgets('W1 German Assist footer wraps at 320dp and 2x without shrinking', (tester) async {
      final previous = LocaleSettings.currentLocale;
      LocaleSettings.setLocaleSync(AppLocale.de);
      addTearDown(() => LocaleSettings.setLocaleSync(previous));
      await tester.runAsync(loadYubikeyRenderFonts);
      await openOptions(tester, 2, height: 844);

      final link = find.byKey(const Key('safety-assist-protect-remaining'));
      expect(link.hitTestable(), findsOneWidget);
      final label = find.descendant(of: link, matching: find.byType(RichText));
      final paragraph = tester.renderObject<RenderParagraph>(label);
      expect(tester.getRect(label).width / paragraph.size.width, closeTo(1, 0.001));
      expect(lines(tester, label), greaterThan(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('X6: "대응 방법" 요약 값은 1.0·2.0배 모두 상자 오른쪽 끝, 2.0배에서도 이름이 한 줄', (tester) async {
      for (final scale in [1.0, 2.0]) {
        await openOptions(tester, scale);
        final row = find.byKey(const Key('safety-assist-replacement-state'));
        final value = find.descendant(of: row, matching: find.text(t.premium.assist.available));
        expect(glyphRight(tester, value), moreOrLessEquals(tester.getRect(row).right, epsilon: 0.5), reason: '×$scale');
        final label = find.descendant(of: row, matching: _koText(t.premium.assist.replacement));
        expect(lines(tester, label), 1, reason: '×$scale');
        // 남은 비트코인 줄(쌓인 모양이어도) 값은 한 줄(금액+단위가 갈리지 않음, X2·R2)이고 끝이 같은 오른쪽 끝
        final remaining = find.descendant(
          of: find.byKey(const Key('safety-assist-options')),
          matching: find.text(BitcoinUnit.btc.displayBitcoinAmount(30000, withUnit: true)),
        );
        expect(lines(tester, remaining), 1, reason: '×$scale');
        expect(
          glyphRight(tester, remaining),
          moreOrLessEquals(tester.getRect(row).right, epsilon: 0.5),
          reason: '×$scale',
        );
        expect(tester.takeException(), isNull);
      }
    });

    /// 대응 방법 → 대체 거래 준비 → 받는 지갑 → 검토
    Future<void> openReviewFromOptions(WidgetTester tester) async {
      final prepare = find.descendant(
        of: find.byKey(const Key('safety-guide-button')),
        matching: find.text(t.premium.assist.prepare_replacement),
      );
      await tester.tap(prepare.hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('safety-assist-destination-wallet-2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
    }

    testWidgets('X1: 2.0배 검토 화면에서 페이드의 불투명한 아래 절반이 수수료 줄 위에서 시작(실제 화면)', (tester) async {
      await openOptions(tester, 2);
      await openReviewFromOptions(tester);
      // 페이드는 위 투명 → 높이 절반에서 불투명(stops 0·0.5). 수수료 줄은 그 불투명한 구간 안에 있어야 지나가는 내용과 겹쳐 보이지 않는다
      final fade = tester.getRect(find.byKey(const Key('safety-guide-fade')));
      final fee = tester.getRect(find.byKey(const Key('safety-assist-review-fee')));
      expect(fade.top + fade.height / 2, lessThanOrEqualTo(fee.top), reason: 'fade $fade, fee $fee');
      expect(tester.takeException(), isNull);
    });

    testWidgets('X2: 2.0배 검토의 네트워크 수수료·보낼 금액은 금액+단위가 한 덩어리로 한 줄', (tester) async {
      await openOptions(tester, 2);
      await openReviewFromOptions(tester);
      for (final key in ['safety-assist-review-fee', 'safety-assist-review-amount']) {
        // 금액(숫자 묶음 사이 빈칸 포함)으로 끝나는 글이 하나, 그 글은 한 줄로 그려진다
        final amount = find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byWidgetPredicate((w) => w is RichText && RegExp(r'\d BTC$').hasMatch(w.text.toPlainText())),
        );
        expect(amount, findsOneWidget, reason: key);
        expect(lines(tester, amount), 1, reason: key);
      }
      expect(tester.takeException(), isNull);
    });
  });

  // T5-01: Assist는 단계마다 이름(/safety-guide/assist/<단계>)으로, 사건 대응인지 지금 이동인지는 source로 남는다
  group('analytics: Assist steps', () {
    List<(String, Object?)> assistViews(ScreenViewRecorder recorder) => [
      for (final (name, parameters) in recorder.views)
        if (name.startsWith('/safety-guide/assist')) (name, parameters[AnalyticsParameterNames.source]),
    ];

    testWidgets('analytics: replaceable conflict → analyzing, options', (tester) async {
      final recorder = ScreenViewRecorder();
      final env = await pump(
        tester,
        utxos: [
          _utxo(incident, 0, 90000, status: UtxoStatus.outgoing, spentBy: _attackTxid),
          _utxo(incident, 1, 30000, status: UtxoStatus.locked),
        ],
        conflicts: const [SweepConflict(txid: _attackTxid, fee: 1410, vSize: 141, signalsRbf: false)],
        recorder: recorder,
      );
      env.start();
      await tester.pumpAndSettle();
      expect(assistViews(recorder), [
        ('/safety-guide/assist/analyzing', 'incident'),
        ('/safety-guide/assist/options', 'incident'),
      ]);
    });

    testWidgets('analytics: confirmed conflict → analyzing, unavailable', (tester) async {
      final recorder = ScreenViewRecorder();
      final env = await pump(
        tester,
        utxos: [_utxo(incident, 1, 50000)],
        conflicts: const [SweepConflict(txid: _attackTxid, fee: 1410, vSize: 141, signalsRbf: true, confirmed: true)],
        recorder: recorder,
      );
      env.start();
      await tester.pumpAndSettle();
      expect(assistViews(recorder), [
        ('/safety-guide/assist/analyzing', 'incident'),
        ('/safety-guide/assist/unavailable', 'incident'),
      ]);
    });

    testWidgets('analytics: nothing to move → analyzing, nothing-to-move', (tester) async {
      final recorder = ScreenViewRecorder();
      final env = await pump(tester, utxos: const [], conflicts: const [], recorder: recorder);
      env.start();
      await tester.pumpAndSettle();
      expect(assistViews(recorder), [
        ('/safety-guide/assist/analyzing', 'incident'),
        ('/safety-guide/assist/nothing-to-move', 'incident'),
      ]);
    });

    testWidgets('analytics: no fee → analyzing, failed', (tester) async {
      final recorder = ScreenViewRecorder();
      final env = await pump(
        tester,
        utxos: [_utxo(incident, 1, 50000)],
        conflicts: const [],
        fastFee: null,
        recorder: recorder,
      );
      env.start();
      await tester.pumpAndSettle();
      expect(assistViews(recorder), [
        ('/safety-guide/assist/analyzing', 'incident'),
        ('/safety-guide/assist/failed', 'incident'),
      ]);
    });

    testWidgets('analytics: a prepared rescue move shows first as rescue-ready', (tester) async {
      final recorder = ScreenViewRecorder();
      final env = await pump(
        tester,
        utxos: [_utxo(incident, 1, 50000)],
        conflicts: const [],
        fastFee: null,
        rescueReady: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)),
        rescueCanMoveNow: true,
        recorder: recorder,
      );
      env.start();
      await tester.pumpAndSettle();
      expect(assistViews(recorder), [('/safety-guide/assist/rescue-ready', 'incident')]);
    });

    // 지금 이동은 분석 뒤 바로 검토 화면이 덮어서, 가려진 채 바뀐 단계는 그때 남기지 않는다
    testWidgets('analytics: move now is recorded with source moveNow', (tester) async {
      final recorder = ScreenViewRecorder();
      final env = await pump(tester, utxos: [_utxo(incident, 1, 50000)], conflicts: const [], recorder: recorder);
      unawaited(
        SafetyAssistFlow.moveNow(
          env.host(),
          walletId: 1,
          destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 1)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('safety-assist-review')), findsOneWidget);
      expect(assistViews(recorder), [('/safety-guide/assist/analyzing', 'moveNow')]);
    });
  });

  // T5-05: Assist에서 연 페이월은 source=assist로 남는다
  testWidgets('analytics: Assist opens the paywall with source assist', (tester) async {
    final recorder = ScreenViewRecorder();
    final env = await pump(
      tester,
      utxos: [_utxo(incident, 1, 50000)],
      conflicts: const [],
      premium: FakeEntitlementService(initial: const PremiumState(PremiumStatus.none)),
      recorder: recorder,
    );
    env.start();
    await tester.pumpAndSettle();
    expect(
      {
        for (final (name, parameters) in recorder.views)
          if (name == '/premium/paywall') parameters[AnalyticsParameterNames.source],
      },
      {'assist'},
    );
  });
}
