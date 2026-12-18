import 'dart:async';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/app_routes.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/ccos/ccos_feature_runtime.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/enums/utxo_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/node/node_provider_state.dart';
import 'package:coconut_wallet/model/node/wallet_update_info.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/wallet_address.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/view_model/send/send_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../repository/realm/test_realm_manager.dart';
import '../ccos/features/ark/ark_test_fakes.dart';
import 'fiat_quote_providers.dart';

class _Auth extends Fake with ChangeNotifier implements AuthProvider {
  @override
  bool get isAuthEnabled => true;

  // Keep the signing screen visible while the simulated biometric prompt is open.
  @override
  Future<bool> isBiometricsAuthValid() => Completer<bool>().future;
}

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  _Wallets(this.wallet, this.vault, this.utxos);
  final List<UtxoState> utxos;
  final WalletItemBase wallet;
  final SingleSignatureVault vault;

  WalletAddress _address(int index, bool change) => WalletAddress(
    vault.getAddress(index, isChange: change),
    '${vault.derivationPath}/${change ? 1 : 0}/$index',
    index,
    change,
    false,
    0,
    0,
    0,
  );

  @override
  List<WalletItemBase> get walletItemList => [wallet];
  @override
  WalletItemBase getWalletById(int id) => wallet;
  @override
  bool containsAddress(int walletId, String address, {bool? isChange}) => false;
  @override
  Map<int, WalletAddress> getReceiveAddressMap() => {wallet.id: _address(0, false)};
  @override
  WalletAddress getReceiveAddress(int walletId) => _address(0, false);
  @override
  WalletAddress getChangeAddress(int walletId) => _address(1, true);
  @override
  Future<List<WalletAddress>> getWalletAddressList(
    WalletItemBase wallet,
    int cursor,
    int count,
    bool isChange,
    bool showOnlyUnusedAddresses,
  ) async => List.generate(3, (index) => _address(index, false));
  @override
  List<UtxoState> getUtxoList(int walletId) => utxos;
  @override
  List<UtxoState> getUtxoListByStatus(int walletId, UtxoStatus utxoStatus) =>
      utxos.where((u) => u.status == utxoStatus).toList();
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  _Preferences(
    this.currentUnit,
    this.selectedFiat,
    this.language,
    this.isManualUtxoSelectionMode,
    this.hasSeenAddRecipientCard,
    this.fiatAmountInput,
  );
  @override
  final FiatCode selectedFiat;
  @override
  TransactionFeeLevel get defaultFeeLevel => TransactionFeeLevel.halfhour;
  @override
  final BitcoinUnit currentUnit;
  @override
  final String language;
  @override
  List<int> get walletOrder => const [1];
  @override
  final bool isManualUtxoSelectionMode;
  @override
  final bool hasSeenAddRecipientCard;
  @override
  final bool fiatAmountInput;
  @override
  UtxoOrder get utxoSortOrder => UtxoOrder.byAmountDesc;
  @override
  CcosFeatureAvailability getCcosFeatureAvailability(String id) => CcosFeatureAvailability(
    featureId: id,
    isVisible: false,
    isActivated: false,
    isEntitled: false,
    isAvailable: false,
  );
}

class _Node extends Fake with ChangeNotifier implements NodeProvider {
  @override
  NodeProviderState get state => const NodeProviderState(nodeSyncState: NodeSyncState.completed, registeredWallets: {});
  @override
  Stream<NodeSyncState> get syncStateStream => const Stream.empty();
  @override
  Stream<WalletUpdateInfo> getWalletStateStream(int walletId) => const Stream.empty();
}

class SendRouteObserver extends NavigatorObserver {
  final names = <String?>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => names.add(route.settings.name);
}

class SendFiatFixture {
  SendFiatFixture({
    QuotePrices? prices,
    this.priceOverride,
    QuoteConnectivity? connectivity,
    this.fiat = FiatCode.KRW,
    this.unit = BitcoinUnit.sats,
    this.locale = AppLocale.ko,
    this.analytics,
    this.initialSatsFromP2P,
    this.hotWallet = false,
    this.enterPassphraseWhenSigning = true,
    this.preselected = true,
    this.seenAddRecipientCard = true,
    this.fiatInput = true,
  }) : prices = prices ?? QuotePrices(fiat: fiat),
       connectivity = connectivity ?? QuoteConnectivity() {
    NetworkType.setNetworkType(NetworkType.regtest);
    LocaleSettings.setLocaleSync(locale);
    NumberFormatConfig.instance.applyPreset(NumberFormatPreset.fromLocale(locale.languageCode));
    addTearDown(() {
      manager.dispose();
      LocaleSettings.setLocaleSync(AppLocale.ko);
      NumberFormatConfig.instance.applyPreset(NumberFormatPreset.dotDecimal);
    });
  }

  final FiatCode fiat;
  final bool seenAddRecipientCard;
  final bool fiatInput;
  final QuotePrices prices;
  final PriceProvider? priceOverride;
  final QuoteConnectivity connectivity;
  final BitcoinUnit unit;
  final AppLocale locale;
  final AnalyticsService? analytics;
  final int? initialSatsFromP2P;
  final bool hotWallet;
  final bool enterPassphraseWhenSigning;
  final bool preselected;
  final manager = TestRealmManager();
  final sendInfo = SendInfoProvider();
  final _observer = SendRouteObserver();
  List<String?> get pushes => _observer.names;
  late final vault = SingleSignatureVault.fromEntropy(Uint8List(16));
  String address([int index = 5]) => vault.getAddress(index);
  SendViewModel vm(WidgetTester tester) => tester.element(find.byType(PageView).first).read<SendViewModel>();

  Future<void> open(WidgetTester tester, {TransitionBuilder? builder, ThemeData? theme}) async {
    final wallet = SinglesigWalletItem(
      id: 1,
      name: 'Coconut',
      colorIndex: 0,
      iconIndex: 0,
      descriptor: vault.descriptor,
      hotWalletMetadata:
          hotWallet
              ? HotWalletMetadata(
                walletId: 1,
                secureStorageKey: 'fixture',
                masterFingerprint: vault.keyStore.masterFingerprint,
                derivationPath: vault.derivationPath,
                accountIndex: 0,
                backupVerified: true,
                enterPassphraseWhenSigning: enterPassphraseWhenSigning,
                createdAt: DateTime(2026),
              )
              : null,
    );
    final utxos = [
      UtxoState(
        transactionHash: 'a' * 64,
        index: 0,
        amount: 3000000000,
        derivationPath: '${vault.derivationPath}/0/0',
        blockHeight: 100,
        to: address(0),
        timestamp: DateTime(2026),
      ),
    ];
    await openSendTestApp(
      tester,
      wallet: wallet,
      vault: vault,
      manager: manager,
      utxos: utxos,
      sendInfo: sendInfo,
      observer: _observer,
      prices: priceOverride ?? prices,
      connectivity: connectivity,
      fiat: fiat,
      unit: unit,
      locale: locale,
      analytics: analytics,
      seenAddRecipientCard: seenAddRecipientCard,
      fiatInput: fiatInput,
      theme: theme,
      builder: builder,
      args: SendRouteArgs(
        id: 1,
        sendEntryPoint: SendEntryPoint.walletDetail,
        selectedUtxoList: preselected ? utxos : null,
        initialSatsFromP2P: initialSatsFromP2P,
      ),
    );
  }
}

/// Open the production Send route with isolated providers and a real in-memory draft repository.
Future<void> openSendTestApp(
  WidgetTester tester, {
  required WalletItemBase wallet,
  required SingleSignatureVault vault,
  required TestRealmManager manager,
  required SendRouteArgs args,
  required SendRouteObserver observer,
  required PriceProvider prices,
  List<UtxoState> utxos = const [],
  SendInfoProvider? sendInfo,
  ConnectivityProvider? connectivity,
  FiatCode fiat = FiatCode.KRW,
  BitcoinUnit unit = BitcoinUnit.sats,
  AppLocale locale = AppLocale.ko,
  AnalyticsService? analytics,
  bool manualMode = false,
  bool seenAddRecipientCard = true,
  bool fiatInput = true,
  ThemeData? theme,
  TransitionBuilder? builder,
}) async {
  final repository = UtxoRepository(manager);
  final ark = await fakeArkWalletProvider();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>(create: (_) => _Auth()),
        Provider<SendInfoProvider>.value(value: sendInfo ?? SendInfoProvider()),
        ChangeNotifierProvider<WalletProvider>(create: (_) => _Wallets(wallet, vault, utxos)),
        ChangeNotifierProvider<PreferenceProvider>(
          create: (_) => _Preferences(unit, fiat, locale.languageCode, manualMode, seenAddRecipientCard, fiatInput),
        ),
        ChangeNotifierProvider<ConnectivityProvider>.value(value: connectivity ?? QuoteConnectivity()),
        ChangeNotifierProvider<NodeProvider>(create: (_) => _Node()),
        ChangeNotifierProvider<ArkWalletProvider>.value(value: ark),
        ChangeNotifierProvider<PriceProvider>.value(value: prices),
        ChangeNotifierProvider<UtxoTagProvider>(create: (_) => UtxoTagProvider(repository)),
        Provider<UtxoRepository>.value(value: repository),
        Provider<TransactionDraftRepository>.value(value: TransactionDraftRepository(manager)),
        Provider<AnalyticsService>.value(value: analytics ?? AnalyticsService(null, true)),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme ?? buildCoconutThemeData(variant: CoconutThemeVariant.dark),
        locale: locale.flutterLocale,
        supportedLocales: AppLocaleUtils.supportedLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: builder,
        navigatorObservers: [observer],
        routes: buildAppRoutes(),
        initialRoute: AppRouteNames.send,
        onGenerateInitialRoutes:
            (_) => [
              MaterialPageRoute<void>(
                settings: RouteSettings(name: AppRouteNames.send, arguments: args),
                builder: buildAppRoutes()[AppRouteNames.send]!,
              ),
            ],
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 800));
  await tester.pump(const Duration(milliseconds: 500));
}

/// Send can keep scheduling frames while its focused input and fee placeholders animate.
Future<void> pumpSendTransition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

/// The unsigned PSBT is prepared on an isolate before the route shows its signing UI.
Future<void> pumpUntilSigningShows(WidgetTester tester, Finder signingWidget) async {
  for (var frame = 0; frame < 120 && signingWidget.evaluate().isEmpty; frame++) {
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
  }
}
