import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:coconut_design_system/coconut_design_system.dart' show CoconutButton, CoconutSwitch;
import 'package:coconut_design_system/coconut_design_system.dart' as cds show CoconutToast;
import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/app.dart' show AppEntryFlow;
import 'package:coconut_wallet/app/bootstrap/localization_bootstrap.dart';
import 'package:coconut_wallet/app/router/app_routes.dart';
import 'package:coconut_wallet/constants/lottie_path.dart';
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_secret.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/view_model/settings/yubikey_management_view_model.dart';
import 'package:coconut_wallet/providers/view_model/settings/yubikey_recovery_view_model.dart';
import 'package:coconut_wallet/providers/visibility_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/realm_manager.dart';
import 'package:coconut_wallet/repository/secure_storage/hot_wallet_secret_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/routes/route_observer.dart';
import 'package:coconut_wallet/screens/common/hot_wallet_secret_view.dart';
import 'package:coconut_wallet/screens/common/pin_check_screen.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/home/wallet_add/hot_wallet/hot_wallet_mnemonic_backup_guide_screen.dart';
import 'package:coconut_wallet/screens/onboarding/yubikey_start_lock_screen.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart' show PaywallSource;
import 'package:coconut_wallet/screens/premium/premium_subscription_screen.dart';
import 'package:coconut_wallet/screens/settings/app_settings/app_settings_screen.dart';
import 'package:coconut_wallet/screens/settings/pin_setting_screen.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_completion.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_enable_screen.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_lock_screen.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_recovery_code_screen.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_recovery_entry.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_info/hot_wallet_mnemonic_backup_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_info/mnemonic_backup_complete_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_info/mnemonic_backup_confirm_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/premium/iap_entitlement_service.dart';
import 'package:coconut_wallet/services/security/yubikey_expiry_notice.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/services/security/yubikey_subscription.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/utils/hash_util.dart';
import 'package:coconut_wallet/widgets/common/buttons/bottom_action_bar.dart';
import 'package:coconut_wallet/widgets/common/buttons/single_button.dart';
import 'package:coconut_wallet/widgets/common/icon/coconut_logo_icon.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:coconut_wallet/widgets/features/auth/pin/key_button.dart';
import 'package:coconut_wallet/widgets/features/auth/pin/pin_length_toggle_button.dart';
import 'package:coconut_wallet/widgets/features/home/home_app_bar.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/wallet_widget_views.dart' show WalletEmptyCard;
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_sheet.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_recovery_reveal.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_setup_page.dart';
import 'package:flutter/foundation.dart' show ValueListenable, debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderAnimatedOpacity, RenderOffstage, RenderOpacity, RenderParagraph, RenderRepaintBoundary;
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:lottie/lottie.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../../fixtures/yubikey/yubikey_fakes.dart';
import '../../../fixtures/yubikey/yubikey_render.dart';

class _PendingPremium extends FakeEntitlementService implements StoreOwnershipObservationSource {
  _PendingPremium({super.initial});

  final _starts = StreamController<Future<void>>.broadcast();
  Future<void>? _lookup;

  set lookup(Future<void>? input) {
    _lookup = input;
    if (input == null) return;
    void finish() {
      if (identical(_lookup, input)) _lookup = null;
    }

    unawaited(input.then<void>((_) => finish(), onError: (Object _, StackTrace _) => finish()));
    _starts.add(input);
  }

  @override
  StoreOwnershipObservation observeStoreOwnership() {
    final initial = _lookup ?? Future<void>.value();
    if (_lookup == null) lookup = initial;
    return (
      starts: _starts.stream,
      pending: () => _lookup,
      refresh: () => _lookup ?? restore(),
      storeState: () => state.value,
      lastConfirmedStatus: null,
    );
  }

  @override
  void dispose() {
    unawaited(_starts.close());
    super.dispose();
  }
}

class _PauseStore extends Fake implements InAppPurchase {
  final _purchases = StreamController<List<PurchaseDetails>>.broadcast();
  List<PurchaseDetails> owned = [];
  Completer<void>? restoreGate;
  InAppPurchaseEntitlementService? entitlement;
  bool offline = false;
  int restores = 0;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => _purchases.stream;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<void> restorePurchases({String? applicationUserName}) async {
    restores++;
    await restoreGate?.future;
    if (offline) throw StateError('Store disconnected');
    _purchases.add([...owned]);
  }

  void closeOwnership() {
    entitlement?.dispose();
    entitlement = null;
  }

  Future<void> dispose() async {
    closeOwnership();
    await _purchases.close();
  }
}

PurchaseDetails _activeStorePurchase() => PurchaseDetails(
  purchaseID: 'expiry-fixture',
  productID: 'coconut_premium_yearly',
  verificationData: PurchaseVerificationData(
    localVerificationData: jsonEncode({
      'expiresDate': DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch,
    }),
    serverVerificationData: 'fixture',
    source: 'app_store',
  ),
  transactionDate: '0',
  status: PurchaseStatus.restored,
);

Future<InAppPurchaseEntitlementService> _withExpiredStore(
  _Harness h,
  _PauseStore store, {
  bool allowOverride = false,
}) async {
  store.owned = [_activeStorePurchase()];
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  final premium =
      store.entitlement = InAppPurchaseEntitlementService(
        iap: store,
        debugOverrideAllowed: allowOverride,
        appStoreSync: () async {},
      );
  addTearDown(store.dispose);
  h.watchPremium(premium);
  try {
    await h.settle();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
  expect(premium.state.value.status, PremiumStatus.active);
  store.owned = [];
  unawaited(premium.restore());
  await h.settle();
  expect(premium.state.value.status, PremiumStatus.expired);
  expect(h.subscription!.check, YubikeyOwnershipCheck.confirmed);
  return premium;
}

class _Realm extends Fake implements RealmManager {
  @override
  bool get hasPendingWalletReset => false;

  @override
  void reset({bool pendingSecureCleanup = false}) => throw StateError('fixture reset failure');
}

class _ControlledPinAuth extends Fake implements AuthProvider {
  _ControlledPinAuth(this.read);

  Future<YubikeyPinAccess> Function() read;

  @override
  Future<YubikeyPinAccess> readYubikeyPin() => read();
}

class _IndependentLockReads extends Fake implements YubikeyLockService {
  _IndependentLockReads(this.snapshot);

  @override
  final ValueListenable<YubikeyLockSnapshot> snapshot;

  Completer<YubikeyLockState>? pending;

  @override
  Future<YubikeyLockState> read() async => await pending?.future ?? snapshot.value.state!;
}

class _ChecklistWallet extends Fake implements WalletItemBase {
  _ChecklistWallet(this.id, this.name, {this.backedUp});

  @override
  final int id;
  @override
  final String name;
  final bool? backedUp;

  @override
  bool get hasLocalKey => backedUp != null;

  @override
  HotWalletMetadata? get hotWalletMetadata =>
      !hasLocalKey
          ? null
          : HotWalletMetadata(
            walletId: id,
            secureStorageKey: 'fixture-wallet-$id',
            masterFingerprint: '00000000',
            derivationPath: 'm',
            accountIndex: 0,
            backupVerified: backedUp!,
            enterPassphraseWhenSigning: false,
            createdAt: DateTime.utc(2026),
          );
}

class _ChecklistSecrets extends Fake implements HotWalletSecretRepository {
  final reads = <String>[];

  @override
  Future<HotWalletPlaintext> unlockAfterAuthentication(String storageKey) async {
    reads.add(storageKey);
    const words = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
    return HotWalletPlaintext(mnemonic: utf8.encode(words), passphrase: Uint8List(0));
  }
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  BitcoinUnit get currentUnit => BitcoinUnit.btc;
  @override
  FiatCode get selectedFiat => FiatCode.USD;
  @override
  String get language => LocaleSettings.currentLocale.languageCode;
  @override
  NumberFormatPreset get numberFormatPreset => NumberFormatPreset.dotDecimal;
  @override
  bool get isManualUtxoSelectionMode => false;
}

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  bool hotWalletWithBalance = false;
  @override
  final walletLoadStateNotifier = ValueNotifier(WalletLoadState.loadCompleted);
  @override
  final walletItemListNotifier = ValueNotifier<List<WalletItemBase>>([]);
  @override
  WalletLoadState get walletLoadState => walletLoadStateNotifier.value;
  @override
  List<WalletItemBase> get walletItemList => walletItemListNotifier.value;
  @override
  bool get hasHotWalletWithBalance => hotWalletWithBalance;

  final backupUpdates = <int>[];

  @override
  Future<void> updateHotWalletBackupVerified(int walletId, {required bool backupVerified}) async {
    backupUpdates.add(walletId);
    walletItemListNotifier.value = [
      for (final wallet in walletItemList)
        if (wallet.id == walletId) _ChecklistWallet(walletId, wallet.name, backedUp: backupVerified) else wallet,
    ];
  }

  @override
  void dispose() {
    walletLoadStateNotifier.dispose();
    walletItemListNotifier.dispose();
    super.dispose();
  }
}

class _Visibility extends Fake with ChangeNotifier implements VisibilityProvider {
  int count = 0;
  @override
  int get walletCount => count;
}

class _GuardPrices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  void pausePriceSources() {}

  @override
  void resumePriceSources({bool force = false}) {}
}

class _GuardNode extends Fake with ChangeNotifier implements NodeProvider {
  @override
  bool get isInitializing => true;
}

class _GuardConnectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  Completer<void>? resumeGate;

  @override
  Future<void> refreshConnectivity() async => await resumeGate?.future;
}

class _Harness {
  _Harness(this.tester);

  static const pin = '1234';
  static const startLost = '유비키를 잃어버렸어요';
  static const settingsLost = '키를 모두 잃어버렸어요';
  static const turnOff = '잠금 끄기';

  final WidgetTester tester;
  final navigator = GlobalKey<NavigatorState>();
  final boundary = GlobalKey();
  final storage = FakeLockStorage();
  final native = FakeYubikeyNative();
  final wallets = _Wallets();
  final visibility = _Visibility();
  final connectivity = _GuardConnectivity();
  final preferences = _Preferences();
  late final AuthProvider auth;
  late final YubikeyLockService service;
  late final String code;
  YubikeyExpiryNotice? expiry;
  YubikeySubscription? subscription;
  late String? pinHash;
  int pinDeletes = 0;
  bool failPinDelete = false;
  Future<void> Function()? beforePinDelete;
  int unlocked = 0;
  bool failPinRead = false;
  Future<void> Function()? beforePinRead;
  int resetFailures = 0;
  bool biometricAvailable = false;
  int biometricChecks = 0;
  int biometricStops = 0;
  Completer<bool>? biometricReply;
  DateTime wallTime = DateTime(2026, 12, 3, 13);

  Future<void> setUp({
    bool enabled = true,
    bool pinSet = true,
    bool pinPresent = true,
    bool useBiometric = false,
    NetworkType? network,
    AppLocale locale = AppLocale.ko,
    Size viewport = const Size(390, 844),
    _PinPreferences? pinPrefs,
  }) async {
    final original = YubikeyGate.service;
    final previousNetwork = NetworkType.currentNetworkType;
    LocaleSettings.setLocaleSync(locale);
    NetworkType.setNetworkType(network ?? NetworkType.regtest);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = viewport;
    addTearDown(tester.view.reset);
    addTearDown(() {
      YubikeyGate.service = original;
      NetworkType.setNetworkType(previousNetwork);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    native.install();
    final start = tester.binding.clock.now();
    final enrolled = await testLock(
      storage,
      enabled: enabled,
      now: () => wallTime,
      monotonicNow: () => tester.binding.clock.now().difference(start),
    );
    service = YubikeyGate.service = enrolled.service;
    await service.read();
    code = enrolled.code;
    pinHash = pinPresent ? generateHashString(pin) : null;
    biometricAvailable = useBiometric;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (
      call,
    ) async {
      final key = call.arguments['key'];
      if (key != kSecureStoragePinKey) return null;
      if (call.method == 'read') {
        await beforePinRead?.call();
        if (failPinRead) throw PlatformException(code: 'UNREADABLE');
        return pinHash;
      }
      if (call.method == 'delete') {
        pinDeletes++;
        await beforePinDelete?.call();
        if (failPinDelete) throw PlatformException(code: 'DELETE_FAILED');
        pinHash = null;
        return null;
      }
      if (call.method == 'write') {
        pinHash = call.arguments['value'] as String;
        return null;
      }
      throw MissingPluginException();
    });
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/local_auth'), (call) async {
      if (call.method == 'getAvailableBiometrics') return biometricAvailable ? ['fingerprint'] : <String>[];
      if (call.method == 'stopAuthentication') {
        biometricStops++;
        return true;
      }
      if (call.method == 'authenticate') {
        biometricChecks++;
        return await biometricReply?.future ?? biometricAvailable;
      }
      return biometricAvailable;
    });
    SharedPreferences.setMockInitialValues({
      SharedPrefKeys.kIsSetPin: pinSet,
      SharedPrefKeys.kIsSetBiometrics: useBiometric,
    });
    if (pinPrefs != null) SharedPreferencesStorePlatform.instance = pinPrefs;
    await SharedPrefsRepository().init();
    auth = AuthProvider(realmManager: _Realm());
    addTearDown(() {
      auth.dispose();
      wallets.dispose();
      visibility.dispose();
      preferences.dispose();
    });
  }

  YubikeySubscription watchPremium(EntitlementService premium) {
    final current = subscription;
    if (current != null && identical(current.entitlement, premium)) return current;
    return subscription = YubikeySubscription(premium);
  }

  Future<void> show({
    bool startup = false,
    bool home = false,
    bool guarded = false,
    EntitlementService? premium,
    bool trackExpiry = false,
    CoconutThemeVariant theme = CoconutThemeVariant.dark,
    double scale = 1,
    bool reduceMotion = false,
    Map<String, WidgetBuilder> routes = const {},
  }) async {
    final observed = premium == null ? null : watchPremium(premium);
    if (trackExpiry) {
      final observer = expiry = YubikeyExpiryNotice(snapshot: service.snapshot, subscription: observed!);
      addTearDown(observer.dispose);
    }
    if (guarded) {
      AppGuard.enablePrivacyScreen();
      const channel = MethodChannel('screencapture_method');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PreferenceProvider>.value(value: preferences),
          ChangeNotifierProvider<WalletProvider>.value(value: wallets),
          ChangeNotifierProvider<VisibilityProvider>.value(value: visibility),
          Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
          if (premium != null) Provider<EntitlementService>.value(value: premium),
          if (observed != null) ChangeNotifierProvider<YubikeySubscription>(lazy: false, create: (_) => observed),
          if (expiry != null) ChangeNotifierProvider<YubikeyExpiryNotice>.value(value: expiry!),
          if (guarded) ...[
            ChangeNotifierProvider<PriceProvider>(create: (_) => _GuardPrices()),
            ChangeNotifierProvider<NodeProvider>(create: (_) => _GuardNode()),
            ChangeNotifierProvider<ConnectivityProvider>.value(value: connectivity),
          ],
        ],
        child: RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            navigatorKey: navigator,
            navigatorObservers: [routeObserver],
            routes: routes,
            theme: buildCoconutThemeData(variant: theme),
            builder:
                (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: reduceMotion),
                  child: guarded ? AppGuard(child: child!) : child!,
                ),
            home:
                startup
                    ? YubikeyStartLockScreen(
                      onComplete: (flow) {
                        expectSync(flow, AppEntryFlow.main);
                        unlocked++;
                      },
                      onResetFailed: () => resetFailures++,
                    )
                    : home
                    ? Builder(
                      builder:
                          (context) => Scaffold(
                            body: CustomScrollView(
                              slivers: [
                                HomeAppBar(
                                  networkStatus: NetworkStatus.online,
                                  showReconnected: false,
                                  isSyncing: false,
                                  isArranging: false,
                                  addWalletButtonLink: LayerLink(),
                                  onArrangeDone: () {},
                                  onEdit: () {},
                                  onAddWallet: () {},
                                  onSettings:
                                      () => Navigator.of(
                                        context,
                                      ).push(MaterialPageRoute<void>(builder: (_) => const AppSettingsScreen())),
                                  showYubikeyNotice: context.watch<YubikeyExpiryNotice>().showDot,
                                ),
                                SliverPadding(
                                  padding: const EdgeInsets.all(16),
                                  sliver: SliverToBoxAdapter(
                                    child: SizedBox(
                                      height: 160,
                                      child: WalletEmptyCard(
                                        emptyText: t.home_widgets.add_wallet,
                                        actionText: t.home_widgets.add_wallet,
                                        onPressed: () {},
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                    )
                    : const AppSettingsScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> settle([int ticks = 20]) async {
    for (var i = 0; i < ticks; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tapText(String text) async {
    final target = find.text(text).hitTestable();
    expect(target, findsOneWidget);
    await tester.tap(target);
    await tester.pump();
  }

  Future<void> manage() async {
    await tapText(t.yubikey_lock.title);
    await settle();
  }

  Future<void> lost({required bool startup}) async {
    if (startup) {
      await settle(4);
      final sheet = find.byType(YubikeyConnectSheet);
      if (sheet.evaluate().isNotEmpty) {
        tester.widget<YubikeyConnectSheet>(sheet).onCancel();
        await settle();
      }
    } else {
      await manage();
      await scrollTo(settingsLost);
    }
    await tapText(startup ? startLost : settingsLost);
    await settle();
  }

  Future<void> submit([String? value]) async {
    await tester.enterText(find.byType(EditableText), value ?? code);
    await tester.pump();
    await tapText(turnOff);
    await settle();
  }

  Future<void> scrollTo(String text) async {
    final scroll = find.descendant(of: find.byType(YubikeyLockScreen), matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(find.text(text), 125, scrollable: scroll.first);
    await tester.ensureVisible(find.text(text));
    await tester.pump();
  }

  Future<void> enterPin([String value = pin]) async {
    expect(find.byType(PinCheckScreen).hitTestable(), findsOneWidget);
    for (final digit in value.split('')) {
      await tapText(digit);
    }
    await settle();
  }

  Future<void> confirmExpiryPause({required bool useCode}) async {
    final copy = t.yubikey_lock.expiry;
    await tapText(copy.pause);
    await settle();
    await tapText(useCode ? copy.verify_recovery : copy.verify_key);
    await settle();
    if (useCode) {
      await tester.enterText(find.byType(EditableText), code);
      await tester.pump();
      await tapText(copy.pause);
      await settle();
    }
  }

  Future<void> tapPinSwitch() async {
    final row = find.ancestor(of: find.text(t.settings_screen.set_password), matching: find.byType(SingleButton));
    await tester.tap(find.descendant(of: row, matching: find.byType(CoconutSwitch)).hitTestable());
    await settle();
  }

  bool get pinSwitchOn {
    final row = find.ancestor(of: find.text(t.settings_screen.set_password), matching: find.byType(SingleButton));
    final pinSwitch = find.descendant(of: row, matching: find.byType(CoconutSwitch));
    return tester.widget<CoconutSwitch>(pinSwitch).isOn;
  }

  Future<void> tapLockSwitch() async {
    final target = find.descendant(of: find.byType(YubikeyLockScreen), matching: find.byType(CoconutSwitch));
    expect(target, findsOneWidget);
    if (target.hitTestable().evaluate().isNotEmpty) await tester.tap(target.hitTestable());
    await tester.pump();
  }

  Future<void> seedKeys(int total) async {
    final credentials = (await service.read()).credentials;
    final first = credentials.first;
    for (var i = credentials.length + 1; i <= total; i++) {
      final added = await service.addKey(
        YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true),
        mayEnroll: () => true,
        confirmPinStored: () async => true,
        register:
            (_) async => (
              requestId: 'fixture',
              credentialId: Uint8List.fromList([i]),
              publicKeyCose: first.key.publicKeyCose,
              signCount: 0,
              transport: YubikeyTransport.usb,
            ),
      );
      expect(added, isTrue);
    }
  }

  Future<void> seedPause() async {
    expect(
      await service.pauseForExpiry(
        YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true),
        isStillExpired: () => true,
      ),
      isTrue,
    );
  }

  void background() {
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  void resume() {
    final binding = tester.binding;
    if (binding.lifecycleState == AppLifecycleState.paused) {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    }
    if (binding.lifecycleState == AppLifecycleState.hidden) {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    }
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }

  Future<void> paint(String name, String destination, {double scale = 2}) =>
      saveYubikeyRender(tester, boundary, name, destination: destination, pixelRatio: scale);
}

class _PinPreferences extends InMemorySharedPreferencesStore {
  _PinPreferences({bool pinSet = true}) : super.withData({'flutter.${SharedPrefKeys.kIsSetPin}': pinSet});

  bool refuseLength = false;
  bool refuseUnset = false;
  Completer<void>? flagWriteStarted;
  Completer<void>? flagWriteReply;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (refuseLength && key == 'flutter.${SharedPrefKeys.kPinLength}') return false;
    if (refuseUnset && key == 'flutter.${SharedPrefKeys.kIsSetPin}' && value == false) return false;
    final reply = key == 'flutter.${SharedPrefKeys.kIsSetPin}' && value == true ? flagWriteReply : null;
    if (reply == null) return super.setValue(type, key, value);
    flagWriteReply = null;
    final saved = await super.setValue(type, key, value);
    flagWriteStarted!.complete();
    await reply.future;
    return saved;
  }
}

Finder popupWith(String title) => find.byWidgetPredicate((widget) => widget is CoconutPopup && widget.title == title);

bool _painted(Finder finder) => finder.evaluate().any((element) {
  double opacity = 1;
  RenderObject? current = element.findRenderObject();
  while (current != null) {
    if (current is RenderOffstage && current.offstage) return false;
    if (current is RenderOpacity) opacity *= current.opacity;
    if (current is RenderAnimatedOpacity) opacity *= current.opacity.value;
    final parent = current.parent;
    if (parent != null && !parent.paintsChild(current)) return false;
    current = parent;
  }
  return opacity > .05;
});

Set<int> _completionLiveRegions(WidgetTester tester, String label) {
  final result = <int>{};
  bool visit(SemanticsNode node) {
    final data = node.getSemanticsData();
    if (data.flagsCollection.isLiveRegion && data.label.contains(label)) result.add(node.id);
    node.visitChildren(visit);
    return true;
  }

  final root = tester.binding.renderViews.single.owner!.semanticsOwner!.rootSemanticsNode!;
  visit(root);
  return result;
}

void main() {
  for (final action in ['off', 'last key', 'delete', 'add', 'replace', 'settings recovery', 'startup recovery']) {
    for (final destination in [
      'stay',
      'lock',
      'app settings',
      'resume',
      'covered',
      'write failed',
      'privacy cover',
      'privacy cover then new route',
      'privacy cover then ordinary toast',
      'ordinary toast',
    ]) {
      testWidgets('Round 8 completion | $action | $destination', (tester) async {
        final h = _Harness(tester);
        final startup = action == 'startup recovery';
        final recovering = startup || action == 'settings recovery';
        await h.setUp(useBiometric: !recovering);
        if (action == 'delete') await h.seedKeys(2);
        final before = await h.service.read();
        if (startup) h.native.hold = Completer<void>();
        final protected = destination.startsWith('privacy cover');
        await h.show(startup: startup, guarded: protected);
        final origin = tester.element(find.byType(startup ? YubikeyStartLockScreen : AppSettingsScreen));
        final cover = Completer<void>();
        final copy = t.yubikey_lock.manage;
        final started = Completer<void>();
        final write = Completer<void>();
        void holdWrite() {
          h.storage
            ..writeStarted = started
            ..writeGate = write;
        }

        try {
          if (recovering) {
            await h.lost(startup: startup);
            await h.submit();
            holdWrite();
            await h.enterPin();
          } else {
            await h.manage();
            if (action == 'off' || action == 'delete' || action == 'last key') {
              if (action == 'off') {
                await h.tapLockSwitch();
              } else {
                final row = find.ancestor(
                  of: find.textContaining(t.yubikey_lock.key_name(number: action == 'delete' ? 2 : 1)),
                  matching: find.byType(Row),
                );
                await tester.tap(find.descendant(of: row, matching: find.text(copy.remove_action)).hitTestable());
                await tester.pump();
              }
              await h.settle(6);
              holdWrite();
              await h.tapText(action == 'delete' ? copy.remove_action : copy.disable_action);
            } else if (action == 'add') {
              await h.tapText(copy.add_key);
              await h.settle(6);
              await h.tapText(t.yubikey_lock.start);
              await h.settle();
              h.native.id[0] = 41;
              holdWrite();
              await h.tapText(copy.add_connect_action);
            } else {
              await h.tapText(copy.replace_code);
              await h.settle(6);
              await h.tapText(copy.replace_action);
              await h.settle();
              final draft =
                  tester.widget<YubikeyRecoveryCodeScreen>(find.byType(YubikeyRecoveryCodeScreen)).draft.display;
              await h.tapText(t.yubikey_lock.recovery.written_down);
              await h.settle(6);
              await tester.enterText(find.byType(EditableText), draft);
              await tester.pump();
              holdWrite();
              await h.tapText(t.confirm);
            }
          }
          await h.settle(28);
          expect(started.isCompleted, isTrue);
          final message = switch (action) {
            'delete' => copy.removed(key: t.yubikey_lock.key_name(number: 2)),
            'add' => copy.added(key: t.yubikey_lock.key_name(number: 2)),
            'replace' => copy.replaced,
            _ => copy.disabled,
          };
          final notice = startup ? popupWith(message) : find.text(message);
          expect(notice, findsNothing);
          final nav = h.navigator.currentState!;
          MaterialPageRoute<void>? unrelated;
          if (destination == 'lock' || destination == 'app settings' || destination == 'write failed') {
            if (recovering || action == 'replace' || action == 'add') {
              await tester.binding.handlePopRoute();
              await h.settle(6);
            }
            if (destination != 'lock') {
              await tester.binding.handlePopRoute();
              await h.settle(6);
              expect(find.byType(AppSettingsScreen), startup ? findsNothing : findsOneWidget);
            } else if (!startup) {
              expect(find.byType(YubikeyLockScreen), findsOneWidget);
            }
          } else if (destination == 'covered') {
            unrelated = MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Unrelated screen')));
            unawaited(nav.push(unrelated));
            await h.settle(6);
          } else if (destination == 'resume') {
            h.background();
            await tester.pump();
          }
          if (protected) {
            h.connectivity.resumeGate = cover;
            tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
            await tester.pump();
            expect(find.byType(CoconutLogoIcon), findsWidgets);
          }
          const ordinaryText = 'Ordinary toast while the save completes';
          if (destination == 'ordinary toast') {
            CoconutToast.showToast(context: origin, text: ordinaryText, seconds: 2);
            await tester.pump();
            expect(_painted(find.text(ordinaryText)), isTrue);
          }
          h.storage.rejectWrite = destination == 'write failed';
          write.complete();
          if (protected) {
            tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
            await h.settle(46);
            expect(find.byType(CoconutLogoIcon), findsWidgets);
            expect(notice, findsNothing, reason: 'the completion is still waiting for the privacy cover');
            if (destination == 'privacy cover then new route') {
              unrelated = MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Unrelated screen')));
              unawaited(nav.push(unrelated));
              await h.settle(6);
              expect(notice, findsNothing);
            }
            if (destination == 'privacy cover then ordinary toast') {
              CoconutToast.showToast(context: origin, text: ordinaryText, seconds: 5);
            }
            cover.complete();
          }
          if (destination == 'resume') {
            // Leave the completed save offscreen longer than the normal toast lifetime.
            await h.settle(45);
            h.resume();
          }
          final inline = action == 'replace' && destination != 'lock' && destination != 'app settings';
          final needsOrigin = startup || inline;
          if (unrelated != null && needsOrigin) {
            await h.settle(15);
            expect(notice, findsNothing, reason: 'the completion belongs to its original screen');
            expect(unrelated.isCurrent, isTrue);
            nav.pop();
            unrelated = null;
          }
          final seen = <Element>{};
          final watchOrdinary = destination.endsWith('ordinary toast');
          for (var frame = 0; frame < (watchOrdinary ? 84 : 24); frame++) {
            await tester.pump(const Duration(milliseconds: 80));
            seen.addAll(notice.evaluate());
          }
          final saved = h.service.snapshot.value.state!;
          if (destination == 'write failed') {
            expect(seen, isEmpty);
            expect(h.unlocked, 0);
            expect(saved.isEnabled, isTrue);
            expect(saved.credentials.map((key) => key.key.id), before.credentials.map((key) => key.key.id));
            expect(saved.recovery?.hash, before.recovery?.hash);
            return;
          }
          final shouldShowToast = destination == 'stay' || destination == 'lock';
          expect(seen, hasLength(needsOrigin || shouldShowToast ? 1 : 0));
          switch (action) {
            case 'delete':
              expect(saved.credentials.map((key) => key.displayNumber), [1]);
            case 'add':
              expect(saved.credentials.map((key) => key.displayNumber), [1, 2]);
            case 'replace':
              expect(saved.recovery?.hash, isNot(before.recovery?.hash));
            default:
              expect(saved.isEnabled, isFalse);
              expect(saved.credentials, isEmpty);
              expect(saved.recovery, isNull);
          }
          if (startup) {
            expect(h.unlocked, 0);
            expect(unrelated?.isActive, unrelated == null ? isNull : isTrue);
            await h.tapText(t.confirm);
            await h.settle(6);
            expect(h.unlocked, 1);
          } else if (inline) {
            expect(find.byType(YubikeyRecoveryCodeScreen), findsOneWidget);
            await h.tapText(t.confirm);
            await h.settle(6);
          }
          if (unrelated != null) {
            expect(unrelated.isCurrent, isTrue);
          } else if (!startup) {
            final isAppSettings = destination == 'app settings';
            final surface =
                isAppSettings ? find.byKey(const ValueKey('settings-yubikey-lock')) : find.byType(YubikeyLockScreen);
            expect(
              find.descendant(of: surface, matching: find.text(saved.isEnabled ? copy.on : copy.off)),
              findsOneWidget,
            );
          }
          await h.settle(35);
          expect(notice, findsNothing);
        } finally {
          if (!write.isCompleted) write.complete();
          if (!cover.isCompleted) cover.complete();
          if (tester.binding.lifecycleState != AppLifecycleState.resumed) h.resume();
          await h.settle(37);
        }
      });
    }
  }

  for (final style in ['app top', 'design system top', 'bottom']) {
    testWidgets('Round 8: ordinary $style interrupts a completion and suppresses the next save', (tester) async {
      final h = _Harness(tester);
      await h.setUp();
      await h.show();
      final origin = tester.element(find.byType(AppSettingsScreen));
      const first = 'First save';
      const ordinary = 'Ordinary toast';
      const second = 'Second save';
      showYubikeyCompletionToast(origin, first);
      await h.settle(3);
      expect(_painted(find.text(first)), isTrue);
      final announcements = _completionLiveRegions(tester, first);
      expect(announcements, hasLength(1));
      switch (style) {
        case 'app top':
          CoconutToast.showToast(context: origin, text: ordinary);
        case 'design system top':
          cds.CoconutToast.showToast(context: origin, text: ordinary);
        case 'bottom':
          CoconutToast.showBottomToast(context: origin, text: ordinary);
      }
      await tester.pump(const Duration(milliseconds: 16));
      expect(_painted(find.text(ordinary)), isTrue);
      showYubikeyCompletionToast(origin, second);
      var firstAgain = false;
      var secondShown = false;
      for (var frame = 0; frame < 95; frame++) {
        firstAgain |= _painted(find.text(first));
        secondShown |= _painted(find.text(second));
        announcements.addAll(_completionLiveRegions(tester, first));
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(firstAgain, isFalse, reason: 'there is no overlap or replay');
      expect(secondShown, isFalse, reason: 'a save during another toast is skipped');
      expect(announcements, hasLength(1));
      expect(find.text(ordinary), findsNothing);
    });
  }

  testWidgets('Round 8: a copy inserted during the lock-off save suppresses the notice and its announcement', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.setUp(useBiometric: true);
    await h.show();
    final origin = tester.element(find.byType(AppSettingsScreen));
    await h.manage();
    await h.tapLockSwitch();
    await h.settle(6);
    final started = h.storage.writeStarted = Completer<void>();
    final write = h.storage.writeGate = Completer<void>();
    final copy = t.yubikey_lock.manage;
    await h.tapText(copy.disable_action);
    await h.settle(25);
    expect(started.isCompleted, isTrue);
    const copied = 'Copied while saving';
    h.storage.onWrite = () => CoconutToast.showBottomToast(context: origin, text: copied);
    write.complete();

    var ordinaryWasShowing = false;
    var completionWasShowing = false;
    final announcements = <int>{};
    for (var frame = 0; frame < 160; frame++) {
      await tester.pump(const Duration(milliseconds: 40));
      ordinaryWasShowing |= _painted(find.text(copied));
      completionWasShowing |= _painted(find.text(copy.disabled));
      announcements.addAll(_completionLiveRegions(tester, copy.disabled));
    }
    expect(ordinaryWasShowing, isTrue);
    expect(completionWasShowing, isFalse);
    expect(announcements, isEmpty);
    expect(find.text(copy.off), findsOneWidget);
  });

  for (final backgroundTime in [null, const Duration(milliseconds: 400), const Duration(milliseconds: 1400)]) {
    testWidgets('Round 8: a displaced toast never returns | background ${backgroundTime?.inMilliseconds}', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.setUp();
      await h.show();
      final origin = tester.element(find.byType(AppSettingsScreen));
      const saved = 'YubiKey saved';
      const ordinary = 'Copied over completion';
      showYubikeyCompletionToast(origin, saved);
      final notice = find.text(saved);
      for (var frame = 0; frame < 30 && !_painted(notice); frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_painted(notice), isTrue);
      final announcements = _completionLiveRegions(tester, saved);
      expect(announcements, hasLength(1));
      await tester.pump(const Duration(milliseconds: 160));
      if (backgroundTime == null) {
        await tester.drag(notice, const Offset(0, -55));
      }
      CoconutToast.showBottomToast(context: origin, text: ordinary);
      if (backgroundTime != null) {
        h.background();
        await tester.pump(backgroundTime);
        h.resume();
      }
      var ordinaryWasShowing = false;
      var completionReturned = false;
      for (var frame = 0; frame < 180; frame++) {
        await tester.pump(const Duration(milliseconds: 40));
        ordinaryWasShowing |= _painted(find.text(ordinary));
        completionReturned |= _painted(notice);
        announcements.addAll(_completionLiveRegions(tester, saved));
      }
      expect(ordinaryWasShowing, isTrue);
      expect(completionReturned, isFalse);
      expect(announcements, hasLength(1));
      expect(notice, findsNothing);
    });
  }

  testWidgets('Round 8: a nested copy toast takes over immediately without a replay', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    await h.show();
    const contents = 'Nested screen';
    unawaited(
      h.navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder:
              (_) => RepaintBoundary(
                child: Navigator(
                  onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text(contents))),
                ),
              ),
        ),
      ),
    );
    await h.settle(6);
    final origin = tester.element(find.text(contents));
    const saved = 'YubiKey completion';
    const copied = 'Nested copied';
    showYubikeyCompletionToast(origin, saved);
    await h.settle(4);
    expect(_painted(find.text(saved)), isTrue);
    CoconutToast.showBottomToast(context: origin, text: copied);
    await tester.pump(const Duration(milliseconds: 16));
    expect(_painted(find.text(copied)), isTrue);
    var completionWasShowing = false;
    for (var frame = 0; frame < 100; frame++) {
      completionWasShowing |= _painted(find.text(saved));
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(completionWasShowing, isFalse);
    expect(find.text(copied), findsNothing);
  });

  testWidgets('Round 6: a completed YubiKey toast leaves ordinary CDS replacement rules intact', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    await h.show();
    final origin = tester.element(find.byType(AppSettingsScreen));
    const completed = 'YubiKey settings saved';
    const ordinary = 'Ordinary CDS toast';
    const skipped = 'Do not replace the ordinary CDS toast';
    showYubikeyCompletionToast(origin, completed);
    await h.settle(4);
    expect(_painted(find.text(completed)), isTrue);
    cds.CoconutToast.showToast(context: origin, text: ordinary, seconds: 5);
    await h.settle(34);
    expect(find.text(completed), findsNothing);
    expect(_painted(find.text(ordinary)), isTrue);
    cds.CoconutToast.showToast(context: origin, text: skipped, removePrevToast: false);
    await h.settle(2);
    final existing = find.text(ordinary).evaluate().length;
    final added = find.text(skipped).evaluate().length;
    await h.settle(60);
    expect(existing, 1);
    expect(added, 0, reason: 'CDS still knows its ordinary toast is showing');
  });

  for (final surface in ['management', 'add key', 'enrollment']) {
    testWidgets('Round 5 the latest resume releases $surface before a superseded password read', (tester) async {
      final h = _Harness(tester);
      final enabling = surface == 'enrollment';
      await h.setUp(enabled: !enabling);
      await h.show();
      await h.manage();
      final add = t.yubikey_lock.manage.add_key;
      if (enabling) {
        await h.tapLockSwitch();
        await h.settle(8);
      } else if (surface == 'add key') {
        await h.tapText(add);
        await h.settle(8);
      }
      final action = surface == 'management' ? add : t.yubikey_lock.start;
      final button = find.ancestor(
        of: find.text(action),
        matching: find.byType(surface == 'management' ? SingleButton : CoconutButton),
      );
      bool enabled() =>
          surface == 'management'
              ? tester.widget<SingleButton>(button).onPressed != null
              : tester.widget<CoconutButton>(button).isActive;
      expect(enabled(), isTrue);
      final first = Completer<void>();
      var reads = 0;
      h.beforePinRead = () => ++reads == 1 ? first.future : Future<void>.value();
      try {
        h.background();
        await tester.pump();
        h.resume();
        await h.settle(6);
        expect(reads, 1);
        expect(enabled(), isFalse);
        h.background();
        await tester.pump();
        h.resume();
        await h.settle(8);
        expect(reads, 2);
        expect(enabled(), isTrue, reason: 'the newest password and lock reads have finished');
        h.failPinRead = true;
        first.complete();
        await h.settle(6);
        expect(enabled(), isTrue, reason: 'the obsolete failed password read cannot replace the latest one');
      } finally {
        h.beforePinRead = null;
        if (!first.isCompleted) first.complete();
        await h.settle(8);
      }
    });
  }

  testWidgets('Round 5 the latest lock-only read releases management and ignores the obsolete result', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    final lock = _IndependentLockReads(h.service.snapshot);
    final model = YubikeyManagementViewModel(lock: lock, auth: h.auth, wallets: h.wallets, premium: null);
    addTearDown(model.dispose);
    await model.refresh();
    expect(model.canManage, isTrue);
    final older = lock.pending = Completer<YubikeyLockState>();
    final olderRead = model.refreshLock();
    expect(model.reading, isTrue);
    final newer = lock.pending = Completer<YubikeyLockState>();
    final newerRead = model.refreshLock();
    var notifications = 0;
    model.addListener(() => notifications++);
    try {
      newer.complete(lock.snapshot.value.state!);
      await newerRead;
      expect(model.reading, isFalse);
      expect(model.canManage, isTrue);
    } finally {
      final before = notifications;
      older.complete(lock.snapshot.value.state!);
      await olderRead;
      expect(notifications, before, reason: 'an obsolete read must not publish');
    }
  });

  testWidgets('Round 5 a password-only retry leaves the latest lock read in control', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    final lock = _IndependentLockReads(h.service.snapshot);
    final model = YubikeyManagementViewModel(lock: lock, auth: h.auth, wallets: h.wallets, premium: null);
    addTearDown(model.dispose);
    await model.refresh();
    final waitingLock = lock.pending = Completer<YubikeyLockState>();
    final olderPin = Completer<void>();
    final startedPin = Completer<void>();
    h.beforePinRead = () {
      startedPin.complete();
      return olderPin.future;
    };
    final olderRefresh = model.refresh();
    try {
      await startedPin.future;
      h.beforePinRead = null;
      expect(await model.confirmPinStored(), isTrue);
      expect(model.reading, isTrue);
      waitingLock.complete(lock.snapshot.value.state!);
      await tester.pump();
      expect(model.canManage, isTrue, reason: 'only the obsolete password read is still pending');
    } finally {
      h.failPinRead = true;
      if (!waitingLock.isCompleted) waitingLock.complete(lock.snapshot.value.state!);
      olderPin.complete();
      await olderRefresh;
    }
    expect(model.canManage, isTrue);
  });

  for (final newerFirst in [true, false]) {
    for (final staleIsError in [true, false]) {
      testWidgets('Round 5 recovery uses only the latest read | newest first $newerFirst | stale error $staleIsError', (
        tester,
      ) async {
        final h = _Harness(tester);
        await h.setUp();
        final auth = _ControlledPinAuth(() async => YubikeyPinAccess.ready);
        final model = YubikeyRecoveryViewModel(h.service, auth);
        addTearDown(model.dispose);
        await model.refresh();
        expect(model.canSubmit, isTrue);
        final older = Completer<YubikeyPinAccess>();
        final newer = Completer<YubikeyPinAccess>();
        auth.read = () => older.future;
        final olderRead = model.refresh();
        auth.read = () => newer.future;
        final newerRead = model.refresh();
        void completeOlder() {
          if (older.isCompleted) return;
          if (staleIsError) {
            older.completeError(StateError('obsolete read exception'));
          } else {
            older.complete(YubikeyPinAccess.absent);
          }
        }

        expect(model.canSubmit, isFalse);
        try {
          if (newerFirst) {
            newer.complete(YubikeyPinAccess.ready);
            await newerRead;
            expect(model.canSubmit, isTrue);
          } else {
            completeOlder();
            await olderRead;
            expect(model.reading, isTrue, reason: 'the newest read is still pending');
            expect(model.canEnterCode, isTrue, reason: 'the obsolete result cannot change confirmed content');
          }
        } finally {
          completeOlder();
          if (!newer.isCompleted) newer.complete(YubikeyPinAccess.ready);
          await Future.wait([olderRead, newerRead]);
        }
        expect(model.pin, YubikeyPinAccess.ready);
        expect(model.canSubmit, isTrue);
      });
    }
  }

  testWidgets('Round 5 an unexpected recovery read error releases actions and preserves confirmed content', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.setUp();
    final auth = _ControlledPinAuth(() async => YubikeyPinAccess.ready);
    final model = YubikeyRecoveryViewModel(h.service, auth);
    addTearDown(model.dispose);
    await model.refresh();
    final failure = StateError('fixture: unexpected password read error');
    auth.read = () async => throw failure;
    await expectLater(model.refresh(), throwsA(same(failure)));
    expect(model.reading, isFalse);
    expect(model.canSubmit, isTrue);
  });

  testWidgets('Round 5 recovery discards a submission password read that crossed the background', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    final auth = _ControlledPinAuth(() async => YubikeyPinAccess.ready);
    final model = YubikeyRecoveryViewModel(h.service, auth);
    addTearDown(model.dispose);
    await model.refresh();
    final waitingPin = Completer<YubikeyPinAccess>();
    auth.read = () => waitingPin.future;
    var confirmations = 0;
    final submission = model.submit(h.code, () async {
      confirmations++;
      return const YubikeyGateResult.passed(lockOn: true);
    });
    model.foregroundChanged(false);
    auth.read = () async => YubikeyPinAccess.ready;
    model.foregroundChanged(true);
    waitingPin.complete(YubikeyPinAccess.ready);
    expect(await submission, isNull);
    expect(confirmations, 0);
    expect(model.canSubmit, isTrue);
  });

  for (final readable in [true, false]) {
    testWidgets('Round 5 a slow wallet-reset recheck shows progress | readable $readable', (tester) async {
      final h = _Harness(tester);
      await h.setUp();
      h.visibility.count = 1;
      await h.show(startup: true);
      await h.settle();
      final pad = find.byType(PinCheckScreen);
      expect(pad.hitTestable(), findsOneWidget);
      await h.service.clearForWalletReset();
      h.visibility.count = 0;
      final pending = h.storage.readGate = Completer<void>();
      final before = h.storage.reads;
      final progress = find.byType(FullscreenLoadingIndicator);
      try {
        tester.widget<PinCheckScreen>(pad).onResetSucceeded!();
        for (var frame = 0; frame < 10; frame++) {
          await tester.pump(const Duration(milliseconds: 500));
          expect(_painted(progress), isTrue);
          expect(_painted(find.text(t.yubikey_lock.title)), isFalse);
          expect(h.unlocked, 0);
        }
        expect(h.storage.reads, greaterThan(before));
      } finally {
        h.storage.failReads = !readable;
        h.storage.readGate = null;
        pending.complete();
        await h.settle(6);
      }
      expect(h.unlocked, readable ? 1 : 0);
      if (!readable) {
        expect(progress, findsNothing);
        expect(find.text(t.yubikey_lock.errors.storage_error), findsOneWidget);
        expect(find.text(t.yubikey_lock.retry).hitTestable(), findsOneWidget);
      }
    });
  }

  testWidgets('Round 8: a save under the native cover leaves no pending toast', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    await h.show(guarded: true);
    final origin = tester.element(find.byType(AppSettingsScreen));
    final release = AppGuard.holdYubikeyNfcBackdrop();
    const saved = 'Saved under cover';
    final notice = find.text(saved);
    try {
      await h.settle(6);
      expect(AppGuard.coverVisibleOf(origin), isTrue);
      showYubikeyCompletionToast(origin, saved);
      await h.settle(6);
      expect(notice, findsNothing);
    } finally {
      release();
    }
    var shown = false;
    for (var frame = 0; frame < 50; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
      shown |= _painted(notice);
    }
    expect(shown, isFalse);
  });

  for (final startup in [false, true]) {
    for (final guarded in [false, true]) {
      for (final hadKeyboard in [false, true]) {
        testWidgets('Round 4 recovery restores focus | startup $startup | guard $guarded | keyboard $hadKeyboard', (
          tester,
        ) async {
          final h = _Harness(tester);
          await h.setUp();
          if (startup) h.native.hold = Completer<void>();
          await h.show(startup: startup, guarded: guarded);
          await h.lost(startup: startup);
          final field = find.byType(EditableText);
          final value = h.code.substring(0, 9);
          await tester.enterText(field, value);
          await tester.pump();
          final editor = tester.widget<EditableText>(field);
          const selection = TextSelection(baseOffset: 4, extentOffset: 4);
          editor.controller.selection = selection;
          if (hadKeyboard) {
            tester.view.viewInsets = const FakeViewPadding(bottom: 220);
          } else {
            tester.testTextInput.hide();
          }
          await tester.pump();
          expect(editor.focusNode.hasFocus, isTrue);
          expect(tester.testTextInput.isVisible, hadKeyboard);
          final cover = h.connectivity.resumeGate = Completer<void>();
          var reads = 0;
          h.beforePinRead = () async => reads++;
          try {
            tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
            await tester.pump();
            expect(_painted(field), isFalse);
            tester.view.resetViewInsets();
            expect(editor.controller.value, TextEditingValue(text: value, selection: selection));
            tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
            if (guarded) {
              await h.settle(5);
              expect(find.byType(CoconutLogoIcon), findsOneWidget);
              expect(editor.focusNode.hasFocus, isFalse);
            }
            cover.complete();
            await h.settle(6);
            expect(find.byType(CoconutLogoIcon), findsNothing);
            expect(editor.focusNode.hasPrimaryFocus, isTrue);
            expect(tester.testTextInput.isVisible, hadKeyboard);
            expect(editor.controller.value, TextEditingValue(text: value, selection: selection));
            expect(reads, 0);

            h.connectivity.resumeGate = null;
            h.background();
            await tester.pump();
            h.resume();
            await h.settle(8);
            expect(editor.controller.text, isEmpty);
            expect(editor.focusNode.hasFocus, isFalse);
            expect(tester.testTextInput.isVisible, isFalse);
            expect(reads, greaterThan(0));
          } finally {
            if (!cover.isCompleted) cover.complete();
            await h.settle(8);
          }
        });
      }
    }

    for (final reentering in [false, true]) {
      testWidgets('Round 4 recovery countdown follows the live deadline | startup $startup | resume $reentering', (
        tester,
      ) async {
        final h = _Harness(tester);
        await h.setUp();
        if (startup) h.native.hold = Completer<void>();
        await h.show(startup: startup);
        await h.lost(startup: startup);
        final copy = t.yubikey_lock.manage;
        final wrong = '${h.code[0] == 'A' ? 'B' : 'A'}${h.code.substring(1)}';
        for (var index = 0; index < 5; index++) {
          await h.submit(wrong);
        }
        final status = await h.service.recoveryStatus();
        await tester.pump(status.wait - const Duration(milliseconds: 900));
        await tester.pump(const Duration(milliseconds: 300));
        final lastSecond = find.text(copy.recover_wait(time: '0:01'));
        expect(lastSecond, findsOneWidget);
        final gate = h.storage.readGate = Completer<void>();
        const starter = Duration(milliseconds: 100);
        try {
          if (reentering) {
            h.background();
            await tester.pump();
            h.resume();
            await tester.pump(starter);
            expect(_painted(lastSecond), isTrue);
          } else {
            unawaited(h.service.read());
            await tester.pump(starter);
          }
          await tester.pump(const Duration(seconds: 3));
          await tester.pump(const Duration(milliseconds: 400));
          expect(_painted(lastSecond), isFalse);
          final field = find.byType(EditableText);
          expect(field, findsOneWidget);
          expect(tester.widget<EditableText>(field).readOnly, reentering);
          if (reentering) expect(find.byType(YubikeyReadingNotice), findsOneWidget);
        } finally {
          gate.complete();
          h.storage.readGate = null;
          await h.settle(10);
        }
        expect(tester.widget<EditableText>(find.byType(EditableText)).readOnly, isFalse);
      });
    }
  }

  testWidgets('Round 4 start wallet reset rechecks the lock and reaches home without a guidance flash', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    h.visibility.count = 1;
    await h.show(startup: true);
    await h.settle();
    final pad = find.byType(PinCheckScreen);
    expect(pad.hitTestable(), findsOneWidget);
    await h.service.clearForWalletReset();
    h.visibility.count = 0;
    tester.widget<PinCheckScreen>(pad).onResetSucceeded!();

    var guidanceFrames = 0;
    var progressFrames = 0;
    var frames = 0;
    while (h.unlocked == 0 && frames < 45) {
      await tester.pump(const Duration(milliseconds: 16));
      frames++;
      if (h.unlocked == 0 && _painted(find.text(t.yubikey_lock.title))) guidanceFrames++;
      if (_painted(find.byType(FullscreenLoadingIndicator))) progressFrames++;
    }
    expect(h.unlocked, 1);
    expect(frames, lessThanOrEqualTo(2));
    expect(guidanceFrames, 0);
    expect(progressFrames, 0);
  });

  for (final startup in [true, false]) {
    for (final previous in ['missing', 'error', 'mismatch']) {
      for (final trigger in ['resume', if (previous == 'error') 'retry', if (previous == 'missing') 'resume failure']) {
        testWidgets('Round 3 pending recovery read | $startup | $previous | $trigger', (tester) async {
          final h = _Harness(tester);
          await h.setUp(pinSet: previous != 'mismatch', pinPresent: previous != 'missing');
          h.failPinRead = previous == 'error';
          if (startup) h.native.hold = Completer<void>();
          await h.show(startup: startup);
          await h.lost(startup: startup);
          final copy = t.yubikey_lock.manage;
          final advice = find.text(switch (previous) {
            'missing' => copy.recover_no_pin,
            'mismatch' => copy.pin_flag_mismatch,
            _ => t.yubikey_lock.errors.storage_error,
          });
          expect(advice, findsOneWidget);
          final previousMessage = tester.getRect(advice);
          h.failPinRead = false;
          h.pinHash = generateHashString(_Harness.pin);
          final read = Completer<void>();
          final pending = h.storage.readGate = Completer<void>();
          h.storage.onRead = () {
            if (!read.isCompleted) read.complete();
          };
          try {
            if (trigger == 'retry') {
              await h.tapText(t.yubikey_lock.retry);
            } else {
              h.background();
              await tester.pump();
              h.resume();
            }
            await h.settle(7);
            expect(read.isCompleted, isTrue);
            expect(_painted(advice), isFalse);
            expect(find.byType(YubikeySetupForm), findsOneWidget);
            final body = tester.getRect(find.byType(YubikeySetupForm));
            expect(body.contains(previousMessage.center), isTrue);
            expect(find.byType(EditableText), findsNothing);
          } finally {
            h.storage.failReads = trigger == 'resume failure';
            pending.complete();
            h.storage.readGate = null;
            await h.settle(6);
          }
          if (trigger == 'resume failure') {
            expect(find.text(t.yubikey_lock.errors.storage_error), findsOneWidget);
            expect(advice, findsNothing);
          } else if (previous == 'mismatch') {
            expect(advice, findsOneWidget);
          } else {
            expect(find.byType(EditableText), findsOneWidget);
            expect(advice, findsNothing);
          }
        });
      }
    }
  }

  for (final screen in ['lock record', 'lock password', 'add key']) {
    for (final trigger in ['resume', if (screen != 'add key') 'retry']) {
      testWidgets('Round 3 pending management read | $screen | $trigger', (tester) async {
        final h = _Harness(tester);
        await h.setUp();
        await h.show();
        await h.manage();
        final copy = t.yubikey_lock.manage;
        final storageError = find.text(t.yubikey_lock.errors.storage_error);
        final key = find.textContaining(t.yubikey_lock.key_name(number: 1));
        if (screen == 'add key') {
          await h.tapText(copy.add_key);
          await h.settle(6);
        }
        if (screen == 'lock record') {
          h.storage.failReads = true;
        } else {
          h.failPinRead = true;
        }
        h.background();
        await tester.pump();
        h.resume();
        await h.settle(10);
        expect(storageError, findsOneWidget);
        h.storage.failReads = false;
        h.failPinRead = false;
        final readStarted = Completer<void>();
        final pending = Completer<void>();
        void started() {
          if (!readStarted.isCompleted) readStarted.complete();
        }

        if (screen == 'lock record') {
          h.storage.readGate = pending;
          h.storage.onRead = started;
        } else {
          h.beforePinRead = () {
            started();
            return pending.future;
          };
        }
        try {
          if (trigger == 'retry') {
            await h.tapText(t.yubikey_lock.retry);
          } else {
            h.background();
            await tester.pump();
            h.resume();
          }
          await h.settle(8);
          expect(readStarted.isCompleted, isTrue);
          expect(_painted(storageError), isFalse);
          expect(screen == 'add key' ? find.text(copy.add_verify) : key, findsOneWidget);
          expect(find.text(copy.recover_no_pin), findsNothing);
          if (screen == 'add key') {
            final button = find.ancestor(of: find.text(t.yubikey_lock.start), matching: find.byType(CoconutButton));
            expect(tester.widget<CoconutButton>(button).isActive, isFalse);
          } else {
            final lost = find.ancestor(of: find.text(copy.lost_all_keys), matching: find.byType(TextButton));
            expect(tester.widget<TextButton>(lost).onPressed, isNull);
            final add = find.ancestor(of: find.text(copy.add_key), matching: find.byType(SingleButton));
            final replace = find.ancestor(of: find.text(copy.replace_code), matching: find.byType(SingleButton));
            expect(tester.widget<SingleButton>(add).onPressed, isNull);
            expect(tester.widget<SingleButton>(replace).onPressed, isNull);
          }
        } finally {
          pending.complete();
          await h.settle(6);
        }
        expect(storageError, findsNothing);
      });
    }
  }

  testWidgets('Round 3 enrollment keeps its confirmed content through resume and retry', (tester) async {
    final h = _Harness(tester);
    await h.setUp(enabled: false);
    await h.show();
    await h.manage();
    await h.tapLockSwitch();
    await h.settle();
    final copy = t.yubikey_lock;
    final description = find.text(copy.setup_description);
    final advice = find.text(copy.pin_required);
    final storageError = find.text(copy.errors.storage_error);
    expect(description, findsOneWidget);

    h.failPinRead = true;
    final firstRead = Completer<void>();
    h.beforePinRead = () => firstRead.future;
    h.background();
    await tester.pump();
    h.resume();
    await h.settle(6);
    try {
      expect(description, findsOneWidget);
      expect(_painted(advice), isFalse);
      expect(_painted(storageError), isFalse);
    } finally {
      firstRead.complete();
      await h.settle(6);
    }
    expect(storageError, findsOneWidget);
    expect(advice, findsNothing);

    h.failPinRead = false;
    final retry = Completer<void>();
    h.beforePinRead = () => retry.future;
    await h.tapText(copy.retry);
    await h.settle(6);
    try {
      expect(description, findsOneWidget);
      expect(_painted(advice), isFalse);
      expect(_painted(storageError), isFalse);
    } finally {
      retry.complete();
      h.beforePinRead = null;
      await h.settle(6);
    }
    expect(find.text(copy.start), findsOneWidget);
    expect(storageError, findsNothing);
  });

  for (final startup in [true, false]) {
    testWidgets('Round 3 retry fades its old storage error before reading | startup $startup', (tester) async {
      final h = _Harness(tester);
      await h.setUp(enabled: startup);
      h.storage.failReads = startup;
      await h.show(startup: startup);
      if (!startup) {
        await h.manage();
        await h.tapLockSwitch();
        await h.settle();
        h.storage.failReads = true;
        await h.tapText(t.yubikey_lock.start);
      }
      await h.settle();
      final copy = t.yubikey_lock;
      final error = find.text(copy.errors.storage_error);
      expect(error, findsOneWidget);
      h.storage.failReads = false;
      final pending = Completer<void>();
      final began = Completer<void>();
      h.storage.readGate = pending;
      h.storage.onRead = () {
        if (!began.isCompleted) began.complete();
      };
      try {
        await h.tapText(copy.retry);
        var staleError = false;
        for (int frame = 0; frame < 32; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          staleError |= began.isCompleted && _painted(error);
        }
        expect(began.isCompleted, isTrue);
        expect(staleError, isFalse);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        pending.complete();
        await h.settle();
      }
    });
  }

  testWidgets('Round 3 settings keeps its confirmed row while password removal retries lock storage', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    await h.show();
    h.storage.failReads = true;
    await h.tapPinSwitch();
    final copy = t.yubikey_lock;
    final popup = popupWith(t.settings_screen.set_password);
    expect(popup, findsOneWidget);
    expect(tester.widget<CoconutPopup>(popup).description, copy.errors.storage_error);
    h.storage.failReads = false;
    final pending = Completer<void>();
    h.storage.readGate = pending;
    await h.tapText(copy.retry);
    await h.settle(6);
    try {
      expect(popup, findsNothing);
      expect(h.pinSwitchOn, isTrue);
      expect(h.pinDeletes, 0);
    } finally {
      pending.complete();
      await h.settle(6);
    }
    expect(popupWith(copy.manage.pin_blocked_title), findsOneWidget);
    expect(h.pinDeletes, 0);
  });

  for (final fade in ['route', 'swap']) {
    testWidgets('Round 3 transparent $fade cannot take pointers or focus', (tester) async {
      var taps = 0;
      final focus = FocusNode();
      final step = ValueNotifier(false);
      addTearDown(focus.dispose);
      addTearDown(step.dispose);
      late BuildContext origin;
      Widget action() => Center(
        key: const ValueKey(true),
        child: TextButton(focusNode: focus, onPressed: () => taps++, child: const Text('Incoming action')),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              origin = context;
              return Scaffold(
                body: ValueListenableBuilder(
                  valueListenable: step,
                  builder:
                      (_, active, _) => YubikeyFadeSwap(
                        duration: const Duration(milliseconds: 300),
                        child: active ? action() : const SizedBox.expand(key: ValueKey(false)),
                      ),
                ),
              );
            },
          ),
        ),
      );
      if (fade == 'route') {
        unawaited(
          Navigator.of(
            origin,
          ).push(yubikeyFadeRoute<void>(origin, background: Colors.black, builder: (_) => Scaffold(body: action()))),
        );
      } else {
        step.value = true;
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 48));
      final incoming = find.text('Incoming action');
      expect(_painted(incoming), isFalse);
      await tester.tapAt(tester.getCenter(incoming));
      focus.requestFocus();
      await tester.pump();
      expect(taps, 0);
      expect(focus.hasFocus, isFalse);
      await tester.pumpAndSettle();
      focus.requestFocus();
      await tester.tap(incoming);
      await tester.pump();
      expect(taps, 1);
      expect(focus.hasFocus, isTrue);
    });
  }

  testWidgets('Round 3 the unpainted add-key action cannot open its page', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    await h.seedKeys(5);
    await h.show();
    await h.manage();
    final credentials = (await h.service.read()).credentials;
    expect(
      await h.service.removeKey(
        YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true),
        credentialId: credentials.last.key.id,
      ),
      isTrue,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 144));
    final copy = t.yubikey_lock.manage;
    final label = find.text(copy.add_key);
    expect(_painted(label), isFalse);
    await tester.tapAt(tester.getCenter(label));
    await h.settle(7);
    expect(find.text(copy.add_verify), findsNothing);
    await h.tapText(copy.add_key);
    await h.settle(6);
    expect(find.text(copy.add_verify), findsOneWidget);
  });

  for (final kind in ['route', 'swap']) {
    for (final returning in [false, true]) {
      testWidgets('Round 3 $kind transition gap | returning $returning', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(240, 400);
        addTearDown(tester.view.reset);
        final boundary = GlobalKey();
        final destination = ValueNotifier(false);
        addTearDown(destination.dispose);
        late BuildContext origin;

        Widget page(bool second) => ColoredBox(
          key: ValueKey(second),
          color: Colors.black,
          child: Align(
            alignment: Alignment(second ? .6 : -.6, 0),
            child: const SizedBox(width: 20, height: 20, child: ColoredBox(color: Colors.white)),
          ),
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              home: Builder(
                builder: (context) {
                  origin = context;
                  return ValueListenableBuilder(
                    valueListenable: destination,
                    builder:
                        (_, second, _) =>
                            YubikeyFadeSwap(duration: const Duration(milliseconds: 300), child: page(second)),
                  );
                },
              ),
            ),
          ),
        );

        void goForward() {
          if (kind == 'swap') {
            destination.value = true;
          } else {
            unawaited(
              Navigator.of(
                origin,
              ).push(yubikeyFadeRoute<void>(origin, background: Colors.black, builder: (_) => page(true))),
            );
          }
        }

        if (returning) {
          goForward();
          await tester.pumpAndSettle();
          if (kind == 'swap') {
            destination.value = false;
          } else {
            Navigator.of(origin).pop();
          }
        } else {
          goForward();
        }

        var blank = 0;
        var longest = 0;
        var overlap = false;
        for (var frame = 0; frame < 25; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          final visible = await tester.runAsync(() async {
            final paint = tester.renderObject<RenderRepaintBoundary>(find.byKey(boundary));
            final image = await paint.toImage();
            try {
              final pixels = (await image.toByteData())!;
              final first = pixels.getUint8((200 * 240 + 54) * 4) > 12;
              final second = pixels.getUint8((200 * 240 + 186) * 4) > 12;
              return (first, second);
            } finally {
              image.dispose();
            }
          });
          final (first, second) = visible!;
          overlap |= first && second;
          blank = first || second ? 0 : blank + 16;
          if (blank > longest) longest = blank;
        }
        expect(overlap, isFalse);
        expect(longest, lessThanOrEqualTo(32));
      });
    }
  }

  for (final biometrics in [false, true]) {
    testWidgets('Round 3 startup recovery uses a normal transition gap | biometrics $biometrics', (tester) async {
      final h = _Harness(tester);
      await h.setUp(useBiometric: biometrics);
      h.native.hold = Completer<void>();
      await h.show(startup: true);
      await h.lost(startup: true);
      final copy = t.yubikey_lock.manage;
      final form = find.text(copy.recover_title);
      final pad = find.byType(PinCheckScreen);
      final done = popupWith(copy.disabled);
      if (biometrics) {
        final reply = h.biometricReply = Completer<bool>();
        await h.submit();
        reply.complete(true);
      } else {
        await h.submit();
        for (final digit in _Harness.pin.split('')) {
          await h.tapText(digit);
        }
      }
      var blank = 0;
      var longest = 0;
      var seen = false;
      for (var frame = 0; frame < 55; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (_painted(done)) {
          expect(_painted(form) || _painted(pad), isFalse);
          seen = true;
          break;
        }
        if (_painted(form) || _painted(pad)) {
          blank = 0;
        } else {
          blank += 16;
          if (blank > longest) longest = blank;
        }
      }
      expect(seen, isTrue);
      expect(longest, lessThanOrEqualTo(32));
      expect(h.unlocked, 0);
      await h.tapText(t.confirm);
      await h.settle(6);
    });
  }

  setupPluralResolvers();

  testWidgets('Round 2 AppGuard covers actual backgrounding and preserves only the active recovery during focus loss', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.setUp();
    AppGuard.enablePrivacyScreen();
    final messenger = tester.binding.defaultBinaryMessenger;
    const screenCapture = MethodChannel('screencapture_method');
    messenger.setMockMethodCallHandler(screenCapture, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(screenCapture, null));
    await h.show(guarded: true);
    try {
      await h.lost(startup: false);
      final field = find.byType(EditableText);
      final value = h.code.substring(0, 9);
      await tester.enterText(field, value);
      await tester.pump();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(find.byType(CoconutLogoIcon), findsWidgets);
      expect(field.hitTestable(), findsNothing);
      expect(_painted(field), isFalse);
      expect(AppGuard.isPrivacyEnabled, isTrue);
      expect(tester.widget<EditableText>(field).controller.text, value);

      h.background();
      await tester.pump();
      expect(find.byType(CoconutLogoIcon), findsWidgets);
      expect(tester.widget<EditableText>(field).controller.text, isEmpty);
      h.resume();
      await h.settle();
      expect(find.byType(CoconutLogoIcon), findsNothing);

      final unrelated = MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Unrelated screen')));
      unawaited(h.navigator.currentState!.push(unrelated));
      await h.settle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(find.byType(CoconutLogoIcon), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await h.settle();
      h.navigator.currentState!.pop();
      await h.settle();
      expect(field, findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('Round 2 a refused preference write after key entry still permits a new app password', (tester) async {
    final h = _Harness(tester);
    final prefs = _PinPreferences()..refuseUnset = true;
    await h.setUp(pinPresent: false, pinPrefs: prefs);
    h.visibility.count = 1;
    await h.show(startup: true);
    await h.settle();
    expect(h.unlocked, 1);
    expect(await h.auth.readPinStored(), PinStored.absent);
    expect((await prefs.getAll())['flutter.${SharedPrefKeys.kIsSetPin}'], isTrue);

    await h.show();
    expect(h.pinSwitchOn, isFalse);
    await h.tapPinSwitch();
    expect(find.byType(PinSettingScreen), findsOneWidget);
    expect(popupWith(t.yubikey_lock.manage.pin_blocked_title), findsNothing);
    for (var entry = 0; entry < 2; entry++) {
      for (final digit in _Harness.pin.split('')) {
        await h.tapText(digit);
      }
      await h.settle();
    }
    expect(await h.auth.verifyPin(_Harness.pin), isTrue);
    expect(h.auth.isSetPin, isTrue);
    expect((await h.service.read()).isEnabled, isTrue);
  });

  testWidgets('Round 2 settings recovery closes its own route when a different screen opens during the write', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.setUp();
    await h.show();
    await h.lost(startup: false);
    await h.submit();
    final started = h.storage.writeStarted = Completer<void>();
    final reply = h.storage.writeGate = Completer<void>();
    await h.enterPin();
    expect(started.isCompleted, isTrue);
    final unrelated = MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Unrelated screen')));
    unawaited(h.navigator.currentState!.push(unrelated));
    await h.settle();
    reply.complete();
    await h.settle(11);
    expect((await h.service.read()).isEnabled, isFalse);
    expect(unrelated.isCurrent, isTrue);
    expect(find.byType(YubikeyRecoveryEntry, skipOffstage: false), findsNothing);
    final notice = find.text(t.yubikey_lock.manage.disabled);
    expect(notice, findsNothing);
    h.navigator.currentState!.pop();
    await h.settle(10);
    expect(find.byType(YubikeyLockScreen), findsOneWidget);
    expect(find.text(t.yubikey_lock.manage.off), findsOneWidget);
    expect(notice, findsNothing);
  });

  for (final ordinaryToast in [false, true]) {
    testWidgets('Settings recovery exit keeps the form quiet | ordinary toast $ordinaryToast', (tester) async {
      final h = _Harness(tester);
      await h.setUp();
      await h.show();
      await h.lost(startup: false);
      final copy = t.yubikey_lock.manage;
      final wrong = '${h.code[0] == 'A' ? 'B' : 'A'}${h.code.substring(1)}';
      await h.submit(wrong);
      expect(find.text(copy.recover_incorrect(count: 4)), findsOneWidget);
      await h.submit();
      final writeStarted = h.storage.writeStarted = Completer<void>();
      final write = h.storage.writeGate = Completer<void>();
      await h.enterPin();
      expect(writeStarted.isCompleted, isTrue);

      const other = 'Ordinary toast before the recovery save';
      if (ordinaryToast) {
        CoconutToast.showToast(context: tester.element(find.byType(YubikeyRecoveryEntry)), text: other, seconds: 0);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        expect(_painted(find.text(other)), isTrue);
      }

      final form = find.byType(YubikeyRecoveryEntry, skipOffstage: false);
      final formTitle = find.descendant(of: form, matching: find.text(copy.recover_title, skipOffstage: false));
      final remaining = find.descendant(of: form, matching: find.text(copy.recover_attempts_left(count: 4)));
      final lock = find.byType(YubikeyLockScreen);
      final off = find.descendant(of: lock, matching: find.text(copy.off));
      final toast = find.text(copy.disabled);
      final seen = <Element>{};
      final early = <String>{};
      write.complete();
      for (var frame = 0; frame < 38; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        final saved = h.service.snapshot.value.state?.isEnabled == false;
        if (saved && _painted(formTitle) && _painted(remaining)) early.add('remaining attempts');
        if (_painted(toast)) {
          seen.addAll(toast.evaluate());
          if (_painted(formTitle) || !_painted(off)) early.add('toast before the lock screen');
        }
      }
      expect(form, findsNothing);
      expect(find.text(other), findsNothing);
      expect(off, findsOneWidget);
      expect(early, isEmpty);
      expect(seen, hasLength(ordinaryToast ? 0 : 1));
      await h.settle(40);
      expect(toast, findsNothing);
    });
  }

  for (final outcome in ['success', 'wrong code', 'cancel']) {
    testWidgets('Settings recovery keeps its progress and helper until the outcome | $outcome', (tester) async {
      final h = _Harness(tester);
      await h.setUp();
      await h.show();
      await h.lost(startup: false);
      final copy = t.yubikey_lock.manage;
      final wrong = '${h.code[0] == 'A' ? 'B' : 'A'}${h.code.substring(1)}';
      await h.submit(wrong);
      final form = find.byType(YubikeyRecoveryEntry);
      final helper = find.descendant(of: form, matching: find.text(copy.recover_attempts_left(count: 4)));
      final progress = find.descendant(of: form, matching: find.byType(InlineLoadingIndicator));
      final field = find.descendant(of: form, matching: find.byType(EditableText));
      await tester.enterText(field, outcome == 'wrong code' ? wrong : h.code);
      await h.settle(6);
      expect(_painted(helper), isTrue);
      expect(progress, findsNothing);
      final helperStyle = tester.widget<Text>(helper).style;
      final readStarted = Completer<void>();
      final pinRead = Completer<void>();
      h.beforePinRead = () {
        if (!readStarted.isCompleted) readStarted.complete();
        return pinRead.future;
      };

      final feedback = <(bool, bool, bool)>[];
      void recordSubmissionFeedback() {
        feedback.add((
          _painted(progress),
          _painted(helper) && tester.widget<Text>(helper).style == helperStyle,
          tester.widget<EditableText>(field).controller.text.isEmpty,
        ));
      }

      try {
        await h.tapText(copy.recover_action);
        expect(readStarted.isCompleted, isTrue);
        expect(find.byType(PinCheckScreen), findsNothing);
        recordSubmissionFeedback();
        await tester.pump(const Duration(milliseconds: 2500));
        recordSubmissionFeedback();
      } finally {
        h.beforePinRead = null;
        pinRead.complete();
        await h.settle(6);
      }

      if (outcome == 'wrong code') {
        expect(find.byType(PinCheckScreen), findsNothing);
        expect(find.text(copy.recover_incorrect(count: 3)), findsOneWidget);
      } else if (outcome == 'cancel') {
        expect(find.byType(PinCheckScreen), findsOneWidget);
        await tester.binding.handlePopRoute();
        await h.settle(6);
        expect(helper, findsOneWidget);
      } else {
        final writeStarted = h.storage.writeStarted = Completer<void>();
        final write = h.storage.writeGate = Completer<void>();
        try {
          await h.enterPin();
          expect(writeStarted.isCompleted, isTrue);
          recordSubmissionFeedback();
        } finally {
          write.complete();
          await h.settle(7);
        }
        expect(form, findsNothing);
        expect(find.text(copy.disabled), findsOneWidget);
        await h.settle(40);
      }
      expect(progress, findsNothing);
      expect(
        feedback,
        everyElement((true, true, true)),
        reason: 'keep progress and the same helper visible while the submitted code stays cleared',
      );
    });
  }

  testWidgets('Round 2 the parent reports key addition once after back during the final write', (tester) async {
    final h = _Harness(tester);
    await h.setUp(useBiometric: true);
    await h.show();
    await h.manage();
    final copy = t.yubikey_lock.manage;
    await h.tapText(copy.add_key);
    await h.settle();
    await h.tapText(t.yubikey_lock.start);
    await h.settle();
    h.native.id[0] = 41;
    final started = h.storage.writeStarted = Completer<void>();
    final reply = h.storage.writeGate = Completer<void>();
    await h.tapText(copy.add_connect_action);
    await h.settle();
    expect(started.isCompleted, isTrue);
    await tester.binding.handlePopRoute();
    await h.settle();
    expect(find.text(copy.add_connect), findsNothing);
    final notice = find.text(copy.added(key: t.yubikey_lock.key_name(number: 2)));
    expect(notice, findsNothing);
    reply.complete();
    await h.settle(11);
    expect((await h.service.read()).credentials, hasLength(2));
    expect(notice, findsOneWidget);
    await h.settle(35);
  });

  for (final startup in [false, true]) {
    final entry = startup ? 'startup' : 'settings';
    testWidgets('Round 2 the $entry parent reports recovery once after back during the final write', (tester) async {
      final h = _Harness(tester);
      await h.setUp();
      if (startup) h.native.hold = Completer<void>();
      await h.show(startup: startup);
      await h.lost(startup: startup);
      await h.submit();
      final started = h.storage.writeStarted = Completer<void>();
      final reply = h.storage.writeGate = Completer<void>();
      await h.enterPin();
      expect(started.isCompleted, isTrue);
      await tester.binding.handlePopRoute();
      await h.settle();
      expect(find.byType(YubikeyRecoveryEntry, skipOffstage: false), findsNothing);
      final copy = t.yubikey_lock.manage;
      final notice = startup ? popupWith(copy.disabled) : find.text(copy.disabled);
      expect(notice, findsNothing);
      reply.complete();
      await h.settle(11);
      expect((await h.service.read()).isEnabled, isFalse);
      expect(notice, findsOneWidget);
      if (startup) {
        expect(h.unlocked, 0);
        await h.tapText(t.confirm);
        await h.settle();
        expect(h.unlocked, 1);
      } else {
        expect(find.byType(YubikeyLockScreen), findsOneWidget);
        await h.settle(35);
      }
    });

    testWidgets('Round 2 brief focus loss keeps $entry recovery content and does not read again', (tester) async {
      final h = _Harness(tester);
      await h.setUp();
      if (startup) h.native.hold = Completer<void>();
      await h.show(startup: startup);
      await h.lost(startup: startup);
      final field = find.byType(EditableText);
      final description = find.text(t.yubikey_lock.manage.recover_description);
      final value = h.code.substring(0, 9);
      await tester.enterText(field, value);
      await tester.pump();
      var reads = 0;
      final gate = Completer<void>();
      h.beforePinRead = () {
        reads++;
        return gate.future;
      };
      try {
        for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
          tester.binding.handleAppLifecycleStateChanged(state);
          await tester.pump();
          final active = state == AppLifecycleState.resumed;
          expect(find.byType(CoconutLogoIcon), active ? findsNothing : findsOneWidget);
          expect(description.hitTestable(), active ? findsOneWidget : findsNothing);
          expect(_painted(field), active);
          expect(description, findsOneWidget);
          expect(tester.widget<EditableText>(field).controller.text, value);
        }
        expect(reads, 0);
      } finally {
        h.beforePinRead = null;
        gate.complete();
        await tester.pump();
      }
    });

    testWidgets('Round 2 real resume keeps the $entry recovery form while the password read is pending', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.setUp();
      if (startup) h.native.hold = Completer<void>();
      await h.show(startup: startup);
      await h.lost(startup: startup);
      await tester.enterText(find.byType(EditableText), h.code.substring(0, 9));
      await tester.pump();
      final readStarted = Completer<void>();
      final gate = Completer<void>();
      h.beforePinRead = () {
        if (!readStarted.isCompleted) readStarted.complete();
        return gate.future;
      };
      try {
        h.background();
        await tester.pump();
        expect(find.byType(CoconutLogoIcon), findsOneWidget);
        expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);
        expect(readStarted.isCompleted, isFalse);
        h.resume();
        await tester.pump();
        expect(readStarted.isCompleted, isTrue);
        expect(find.text(t.yubikey_lock.manage.recover_description), findsOneWidget);
        expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);
      } finally {
        h.beforePinRead = null;
        gate.complete();
        await h.settle(5);
      }
    });

    testWidgets('Round 2 $entry recovery fades out without flashing an Off form', (tester) async {
      final h = _Harness(tester);
      await h.setUp();
      if (startup) h.native.hold = Completer<void>();
      await h.show(startup: startup);
      await h.lost(startup: startup);
      await h.submit();
      final copy = t.yubikey_lock.manage;
      final recovery = find.byType(YubikeyRecoveryEntry, skipOffstage: false);
      final status = find.descendant(of: recovery, matching: find.text(copy.off, skipOffstage: false));
      for (final digit in _Harness.pin.split('')) {
        await h.tapText(digit);
      }
      var overlappedCompletion = false;
      var flashedOff = false;
      for (var i = 0; i < 55; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        flashedOff |= status.evaluate().isNotEmpty;
        if (startup && _painted(popupWith(copy.disabled))) {
          final recoveryTitle = find.descendant(of: recovery, matching: find.text(copy.recover_title));
          overlappedCompletion |= _painted(recoveryTitle);
        }
      }
      expect(flashedOff, isFalse);
      expect(overlappedCompletion, isFalse);
      expect(recovery, findsNothing);
      expect(startup ? popupWith(copy.disabled) : find.text(copy.disabled), findsOneWidget);
      if (startup) await h.tapText(t.confirm);
      await h.settle(35);
    });
  }

  testWidgets('Astra P1 startup PIN restoration offers PIN only and cannot unlock the wallet', (tester) async {
    final h = _Harness(tester);
    await h.setUp(pinSet: false, useBiometric: true);
    h.native.hold = Completer<void>();
    await h.show(startup: true);
    await h.lost(startup: true);
    await h.tapText(t.yubikey_lock.manage.verify_existing_pin);
    await h.settle();
    expect(find.byType(PinCheckScreen).hitTestable(), findsOneWidget);
    final biometricKey = find.byWidgetPredicate((widget) => widget is KeyButton && widget.keyValue == 'bio');
    if (biometricKey.evaluate().isNotEmpty) {
      await tester.tap(biometricKey);
      await h.settle();
    }
    expect(h.unlocked, 0);
    expect(biometricKey, findsNothing);
    expect(await h.auth.readPinStored(), PinStored.present);
    expect((await h.service.read()).isEnabled, isTrue);
    await h.enterPin();
    expect(find.byType(EditableText), findsOneWidget);
    expect(h.auth.isSetPin, isTrue);
    expect(h.unlocked, 0);
  });

  testWidgets('Astra P2 startup can restore an existing six-digit PIN with no stored length', (tester) async {
    final h = _Harness(tester);
    await h.setUp(pinSet: false);
    h.pinHash = generateHashString('123456');
    h.native.hold = Completer<void>();
    await h.show(startup: true);
    await h.lost(startup: true);
    await h.tapText(t.yubikey_lock.manage.verify_existing_pin);
    await h.settle();
    final lengthToggle = find.byType(PinLengthToggleButton).hitTestable();
    expect(lengthToggle, findsOneWidget);
    await tester.tap(lengthToggle);
    await tester.pump();
    await h.enterPin('123456');
    expect(h.auth.pinLength, 6);
    expect(h.auth.isSetPin, isTrue);
    expect(find.byType(EditableText), findsOneWidget);
    expect(h.unlocked, 0);
  });

  testWidgets('Astra P2 PIN restore retries the length write even when preferences cached it', (tester) async {
    final h = _Harness(tester);
    final prefs = _PinPreferences(pinSet: false)..refuseLength = true;
    await h.setUp(pinSet: false, pinPrefs: prefs);
    h.pinHash = generateHashString('123456');
    await expectLater(
      h.auth.verifyExistingPinAndRestoreFlag('123456', isCurrent: () => true),
      throwsA(isA<PinFlagStorageException>()),
    );
    expect(h.auth.isSetPin, isFalse);
    prefs.refuseLength = false;
    expect(await h.auth.verifyExistingPinAndRestoreFlag('123456', isCurrent: () => true), isTrue);
    await SharedPrefsRepository().sharedPrefs.reload();
    final restarted = AuthProvider(realmManager: _Realm());
    addTearDown(restarted.dispose);
    expect(restarted.isSetPin, isTrue);
    expect(restarted.pinLength, 6);
  });

  for (final startup in [true, false]) {
    final entry = startup ? 'startup' : 'settings';
    testWidgets('Astra P2 $entry recovery requires a fresh enabled record to advise reinstalling', (tester) async {
      final h = _Harness(tester);
      await h.setUp(pinPresent: false);
      if (startup) h.native.hold = Completer<void>();
      await h.show(startup: startup);
      await h.lost(startup: startup);
      final reinstall = find.text(t.yubikey_lock.manage.recover_no_pin);
      expect(reinstall, findsOneWidget);
      h.background();
      h.storage.failReads = true;
      h.resume();
      await h.settle();
      expect(reinstall, findsNothing);
      expect(find.text(t.yubikey_lock.errors.storage_error), findsOneWidget);
      h.storage.failReads = false;
      await h.tapText(t.yubikey_lock.retry);
      await h.settle();
      expect(reinstall, findsOneWidget);

      await h.service.clearForWalletReset();
      h.background();
      h.resume();
      await h.settle();
      expect(reinstall, findsNothing);
    });

    testWidgets('Astra P2 system back clears $entry recovery input before the exit animation', (tester) async {
      final h = _Harness(tester);
      await h.setUp();
      if (startup) h.native.hold = Completer<void>();
      await h.show(startup: startup);
      await h.lost(startup: startup);
      final field = find.byType(EditableText);
      final controller = tester.widget<EditableText>(field).controller;
      await tester.enterText(field, h.code.substring(0, 4));
      await tester.pump();
      expect(controller.text, isNotEmpty);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(controller.text, isEmpty);
      await h.settle();
      expect(field, findsNothing);
    });

    testWidgets('Astra P2 leaving $entry recovery cancels its pending local authentication', (tester) async {
      final h = _Harness(tester);
      await h.setUp(useBiometric: true);
      h.biometricReply = Completer<bool>();
      if (startup) h.native.hold = Completer<void>();
      await h.show(startup: startup);
      await h.lost(startup: startup);
      await h.submit();
      final writes = h.storage.writes;
      await tester.binding.handlePopRoute();
      await tester.pump();
      h.biometricReply!.complete(true);
      await h.settle();
      expect((await h.service.read()).isEnabled, isTrue);
      expect(h.storage.writes, writes);
      expect(h.unlocked, 0);
    });
  }

  testWidgets('Leaving settings during the opening lock read never starts the ordinary PIN flow', (tester) async {
    final h = _Harness(tester);
    await h.setUp(enabled: false, useBiometric: true);
    await h.show();
    final reading = Completer<void>();
    final reply = Completer<void>();
    h.storage.readGate = reply;
    h.storage.onRead = () {
      if (!reading.isCompleted) reading.complete();
    };
    await h.tapPinSwitch();
    expect(reading.isCompleted, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    reply.complete();
    await h.settle();
    expect(h.pinDeletes, 0);
    expect(h.biometricChecks, 0);
    expect(h.auth.isSetPin, isTrue);
    expect(h.pinHash, isNotNull);
  });

  for (final destination in ['covered', 'returned', 'resumed']) {
    testWidgets('Round 8: a late ordinary PIN removal read cannot start authentication | $destination', (tester) async {
      final h = _Harness(tester);
      await h.setUp(enabled: false);
      await h.show();
      final pending = h.storage.readGate = Completer<void>();
      final started = Completer<void>();
      h.storage.onRead = () {
        if (!started.isCompleted) started.complete();
      };
      await h.tapPinSwitch();
      expect(started.isCompleted, isTrue);
      final navigator = h.navigator.currentState!;
      if (destination == 'resumed') {
        h.background();
        await tester.pump();
        h.resume();
      } else {
        unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Other route')))));
        await h.settle(6);
        if (destination == 'returned') {
          navigator.pop();
          await h.settle(6);
        }
      }
      pending.complete();
      await h.settle(12);
      expect(find.byType(PinCheckScreen), findsNothing);
      expect(find.byType(CoconutPopup), findsNothing);
      expect(h.pinDeletes, 0);
      if (destination == 'covered') expect(find.text('Other route'), findsOneWidget);
    });
  }

  for (final action in [
    'set absent',
    'set existing',
    'set unreadable',
    'remove',
    'retry removal',
    'begin enrollment',
  ]) {
    testWidgets('Round 8: a stored response from before backgrounding cannot open $action', (tester) async {
      final h = _Harness(tester);
      final setting = action.startsWith('set ');
      final enrolling = action == 'begin enrollment';
      await h.setUp(enabled: !enrolling, pinSet: !setting, pinPresent: action != 'set absent');
      await h.show();
      if (enrolling) await h.manage();
      final pending = Completer<void>();
      var started = false;
      if (setting || enrolling) {
        h.beforePinRead = () {
          started = true;
          return pending.future;
        };
      } else {
        if (action == 'retry removal') {
          h.storage.failReads = true;
          await h.tapPinSwitch();
          expect(popupWith(t.settings_screen.set_password), findsOneWidget);
          h.storage.failReads = false;
        }
        h.storage
          ..readGate = pending
          ..onRead = () => started = true;
      }
      if (enrolling) {
        await h.tapLockSwitch();
      } else if (action == 'retry removal') {
        await h.tapText(t.yubikey_lock.retry);
      } else {
        await h.tapPinSwitch();
      }
      await h.settle(6);
      expect(started, isTrue);
      h.background();
      await tester.pump();
      h.resume();
      h.failPinRead = action == 'set unreadable';
      pending.complete();
      await h.settle(12);
      expect(find.byType(CoconutPopup), findsNothing);
      expect(find.byType(PinCheckScreen), findsNothing);
      expect(find.byType(PinSettingScreen), findsNothing);
      expect(find.byType(YubikeyEnableScreen), findsNothing);
      expect(h.pinDeletes, 0);
    });
  }

  for (final previouslyEnrolled in [false, true]) {
    testWidgets('Round 8: cancelling ordinary PIN removal ends it without rereading | prior lock $previouslyEnrolled', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.setUp(enabled: previouslyEnrolled);
      if (previouslyEnrolled) {
        expect(
          await h.service.disable(
            YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true),
          ),
          isTrue,
        );
      }
      await h.show();
      await h.tapPinSwitch();
      expect(find.byType(PinCheckScreen).hitTestable(), findsOneWidget);
      final reads = h.storage.reads;
      h.storage.failReads = true;
      await tester.binding.handlePopRoute();
      await h.settle(12);
      expect(find.byType(PinCheckScreen), findsNothing);
      expect(find.byType(CoconutPopup), findsNothing);
      expect(h.storage.reads, reads);
      expect(h.pinSwitchOn, isTrue);
      expect(h.pinDeletes, 0);
    });
  }

  testWidgets('Round 8: enrollment drops a late password read after leaving its authentication screen', (tester) async {
    final h = _Harness(tester);
    await h.setUp(enabled: false);
    await h.show();
    await h.manage();
    await h.tapLockSwitch();
    await h.settle(6);
    final waiting = Completer<void>();
    var reads = 0;
    h.beforePinRead = () => ++reads == 2 ? waiting.future : Future<void>.value();
    await h.tapText(t.yubikey_lock.start);
    await h.settle();
    expect(reads, 2);
    final navigator = h.navigator.currentState!;
    unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Other route')))));
    await h.settle(6);
    waiting.complete();
    await h.settle(6);
    expect(find.text('Other route'), findsOneWidget);
    navigator.pop();
    await h.settle(10);
    expect(find.byType(YubikeyEnableScreen), findsOneWidget);
    expect(find.byType(PinCheckScreen), findsNothing);
    expect(find.byType(YubikeyRecoveryCodeScreen), findsNothing);
  });

  testWidgets('PIN removal reads the saved enrollment before choosing its confirmation', (tester) async {
    final h = _Harness(tester);
    await h.setUp(enabled: false);
    final enrolled = FakeLockStorage();
    await testLock(enrolled);
    h.wallets.hotWalletWithBalance = true;
    await h.show();
    h.storage.value = enrolled.value;
    await h.tapPinSwitch();
    expect(popupWith(t.settings_screen.disable_app_lock_title), findsNothing);
    expect(popupWith(t.yubikey_lock.manage.pin_blocked_title), findsOneWidget);
    expect(find.byType(PinCheckScreen), findsNothing);
    expect(h.pinDeletes, 0);
    h.background();
    await tester.pump();
    h.resume();
    await h.settle(5);
    expect(popupWith(t.yubikey_lock.manage.pin_blocked_title), findsNothing);
  });

  for (final popup in [false, true]) {
    testWidgets('Round 9: a same-turn route does not consume startup recovery acknowledgement | popup $popup', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.setUp();
      h.native.hold = Completer<void>();
      await h.show(startup: true);
      await h.lost(startup: true);
      await h.submit();
      await h.enterPin();
      final done = popupWith(t.yubikey_lock.manage.disabled);
      final navigator = h.navigator.currentState!;
      const unrelated = Text('Unrelated screen');
      final route =
          popup
              ? DialogRoute<void>(context: navigator.context, builder: (_) => const Dialog(child: unrelated))
              : MaterialPageRoute<void>(builder: (_) => const Scaffold(body: unrelated));
      tester.widget<CoconutPopup>(done).onTapRight();
      unawaited(navigator.push(route));
      await h.settle(8);
      expect(h.unlocked, 0);
      expect(route.isCurrent, isTrue);
      navigator.pop();
      await h.settle(10);
      expect(h.unlocked, 1);
      expect(done, findsNothing);
      await h.settle(6);
      expect(h.unlocked, 1);
    });
  }

  for (final enrolledOnRetry in [false, true]) {
    testWidgets(
      'Round 9: a kept storage error restarts PIN removal with a fresh lock read | enrolled $enrolledOnRetry',
      (tester) async {
        final h = _Harness(tester);
        await h.setUp(enabled: false);
        await h.show();
        h.storage.failReads = true;
        await h.tapPinSwitch();
        final error = popupWith(t.settings_screen.set_password);
        expect(tester.widget<CoconutPopup>(error).description, t.yubikey_lock.errors.storage_error);
        final previous = tester.element(error);
        h.background();
        await tester.pump();
        h.resume();
        await h.settle(6);
        expect(tester.element(error), same(previous));
        h.storage.failReads = false;
        h.wallets.hotWalletWithBalance = true;
        if (enrolledOnRetry) {
          final other = FakeLockStorage();
          await testLock(other);
          h.storage.value = other.value;
        }
        final reads = h.storage.reads;
        await h.tapText(t.yubikey_lock.retry);
        await h.settle(7);
        expect(h.storage.reads, reads + 1);
        expect(error, findsNothing);
        expect(
          popupWith(
            enrolledOnRetry ? t.yubikey_lock.manage.pin_blocked_title : t.settings_screen.disable_app_lock_title,
          ),
          findsOneWidget,
        );
        expect(find.byType(PinCheckScreen), findsNothing);
      },
    );
  }

  for (final existing in [false, true]) {
    for (final olderFirst in [false, true]) {
      testWidgets('Round 9: the latest registered PIN setup wins | existing $existing | older first $olderFirst', (
        tester,
      ) async {
        final h = _Harness(tester);
        await h.setUp(pinSet: false, pinPresent: existing);
        await h.show();
        final oldRead = Completer<void>();
        final currentRead = Completer<void>();
        var reads = 0;
        h.beforePinRead = () => ++reads == 1 ? oldRead.future : currentRead.future;
        final screen = find.byType(existing ? PinCheckScreen : PinSettingScreen);
        try {
          await h.tapPinSwitch();
          expect(reads, 1);
          h.background();
          await tester.pump();
          h.resume();
          await h.tapPinSwitch();
          expect(reads, 2);
          if (olderFirst) {
            oldRead.complete();
            await h.settle(5);
            expect(screen, findsNothing);
            await h.tapPinSwitch();
            expect(reads, 2, reason: 'older cleanup cannot clear the active request');
          }
          currentRead.complete();
          await h.settle(8);
          final shown = tester.element(screen);
          if (!olderFirst) {
            h.failPinRead = true;
            oldRead.complete();
            await h.settle(8);
            expect(tester.element(screen), same(shown));
          }
          expect(find.byType(CoconutPopup), findsNothing);
        } finally {
          if (!oldRead.isCompleted) oldRead.complete();
          if (!currentRead.isCompleted) currentRead.complete();
          await h.settle(6);
        }
      });
    }
  }

  for (final enrolled in [false, true]) {
    for (final delay in [0, 80, 145, 220]) {
      testWidgets('Round 10: leaving after PIN removal retry drops its response | enrolled $enrolled | ${delay}ms', (
        tester,
      ) async {
        final h = _Harness(tester);
        await h.setUp(enabled: false);
        await h.show();
        h.storage.failReads = true;
        await h.tapPinSwitch();
        final popup = popupWith(t.settings_screen.set_password);
        expect(tester.widget<CoconutPopup>(popup).description, t.yubikey_lock.errors.storage_error);

        h.storage.failReads = false;
        if (enrolled) {
          final other = FakeLockStorage();
          await testLock(other);
          h.storage.value = other.value;
        }
        final reads = h.storage.reads;
        final reply = h.storage.readGate = Completer<void>();
        await tester.tap(find.text(t.yubikey_lock.retry));
        if (delay > 0) {
          await tester.pump();
          await tester.pump(Duration(milliseconds: delay));
        }
        h.background();
        await tester.pump();
        h.resume();
        await h.settle(5);
        h.storage.readGate = null;
        reply.complete();
        await h.settle(8);

        final pin = find.byType(PinCheckScreen);
        final guidance = popupWith(t.yubikey_lock.manage.pin_blocked_title);
        expect(popup, findsNothing);
        expect(pin, findsNothing);
        expect(guidance, findsNothing);
        expect(h.pinDeletes, 0);
        expect(h.storage.reads, reads + (delay == 220 ? 1 : 0));

        await h.tapPinSwitch();
        expect(enrolled ? guidance : pin, findsOneWidget);
      });
    }
  }

  for (final departure in ['still away', 'returned', 'same turn']) {
    testWidgets('Round 9: enrollment discards a stale transport reply | $departure', (tester) async {
      final h = _Harness(tester);
      await h.setUp(enabled: false);
      await h.show();
      await h.manage();
      await h.tapLockSwitch();
      await h.settle(6);
      final transport = Completer<void>();
      h.native.response = (call, value) => call.method == 'capabilities' ? transport.future.then((_) => value) : value;
      await h.tapText(t.yubikey_lock.start);
      await h.settle(6);
      expect(h.native.calls.where((call) => call.method == 'capabilities'), hasLength(1));
      final navigator = h.navigator.currentState!;
      final other = MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Unrelated screen')));
      unawaited(navigator.push(other));
      if (departure == 'same turn') {
        navigator.pop();
      } else {
        await h.settle(6);
        if (departure == 'returned') navigator.pop();
      }
      await h.settle(6);
      transport.complete();
      var showedConnection = false;
      for (var frame = 0; frame < 45; frame++) {
        await tester.pump(const Duration(milliseconds: 40));
        showedConnection |= find.byType(YubikeyConnectSheet).evaluate().isNotEmpty;
      }
      expect(showedConnection, isFalse);
      expect(h.native.calls.where((call) => call.method == 'register'), isEmpty);
      if (departure == 'still away') {
        expect(other.isCurrent, isTrue);
        navigator.pop();
        await h.settle(6);
      }
      expect(find.byType(YubikeyEnableScreen), findsOneWidget);
      expect(find.byType(PinCheckScreen), findsNothing);
    });
  }

  testWidgets('Round 9: startup discards a transport reply across a same-turn route round trip', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    final transport = Completer<void>();
    h.native.response = (call, value) => call.method == 'capabilities' ? transport.future.then((_) => value) : value;
    final before = h.native.calls.where((call) => call.method == 'authenticate').length;
    await h.show(startup: true);
    await h.settle(6);
    expect(h.native.calls.where((call) => call.method == 'capabilities'), hasLength(1));
    final navigator = h.navigator.currentState!;
    unawaited(navigator.push<void>(MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Other route')))));
    navigator.pop();
    transport.complete();
    await h.settle(12);
    expect(h.native.calls.where((call) => call.method == 'authenticate'), hasLength(before));
    expect(find.byType(YubikeyConnectSheet), findsNothing);
    expect(find.text(t.yubikey_lock.retry).hitTestable(), findsOneWidget);
    expect(h.unlocked, 0);
  });

  testWidgets('Round 9: a pending legacy PIN removal does not admit a concurrent enrollment', (tester) async {
    final h = _Harness(tester);
    await h.setUp(enabled: false, useBiometric: true);
    final reply = h.biometricReply = Completer<bool>();
    await h.show();
    await h.tapPinSwitch();
    expect(h.biometricChecks, 1);
    try {
      final enabled = await h.service.enable(
        registration: const YubikeyRegisterRequest(ios: testAlerts),
        requirements: () => (subscriptionIsActive: true, hasPin: h.pinHash != null, allHotWalletsBackedUp: true),
        isCurrent: () => true,
        authenticateLocal: () async => true,
        reenterCode: (draft) async => draft.display,
      );
      expect(enabled, isFalse);
      expect(h.native.calls.where((call) => call.method == 'register'), isEmpty);
    } finally {
      reply.complete(true);
      await h.settle(8);
    }
    expect(h.pinDeletes, 1);
    expect((await h.service.read()).isEnabled, isFalse);
  });

  testWidgets('Round 9: enrollment rechecks a legacy PIN removal before saving', (tester) async {
    final h = _Harness(tester);
    await h.setUp(enabled: false, useBiometric: true);
    final reply = h.biometricReply = Completer<bool>();
    final reachedDraft = Completer<void>();
    final confirmDraft = Completer<void>();
    await h.show();
    final enabled = h.service.enable(
      registration: const YubikeyRegisterRequest(ios: testAlerts),
      requirements: () => (subscriptionIsActive: true, hasPin: h.pinHash != null, allHotWalletsBackedUp: true),
      isCurrent: () => true,
      authenticateLocal: () async => true,
      reenterCode: (draft) async {
        reachedDraft.complete();
        await confirmDraft.future;
        return draft.display;
      },
    );
    try {
      await h.settle(6);
      expect(reachedDraft.isCompleted, isTrue);
      await h.tapPinSwitch();
      expect(h.biometricChecks, 1);
      confirmDraft.complete();
      expect(await enabled, isFalse);
      expect((await h.service.read()).isEnabled, isFalse);
    } finally {
      if (!confirmDraft.isCompleted) confirmDraft.complete();
      reply.complete(true);
      await h.settle(8);
    }
    expect(h.pinDeletes, 1);
  });

  testWidgets('Round 9: a stale registered PIN read cannot launch startup biometrics', (tester) async {
    final h = _Harness(tester);
    await h.setUp(useBiometric: true);
    h.visibility.count = 1;
    final read = Completer<void>();
    final reachedPin = Completer<void>();
    h.beforePinRead = () {
      if (!reachedPin.isCompleted) reachedPin.complete();
      return read.future;
    };
    await h.show(startup: true);
    await h.settle();
    expect(reachedPin.isCompleted, isTrue);
    expect(h.biometricChecks, 0);
    h.background();
    await tester.pump();
    h.resume();
    read.complete();
    await h.settle(10);
    expect(h.biometricChecks, 0);
    expect(h.unlocked, 0);
    expect(find.text(t.yubikey_lock.retry).hitTestable(), findsOneWidget);
  });

  testWidgets('Round 9: an old local-auth reply after reset cannot release the next enrollment', (tester) async {
    final h = _Harness(tester);
    await h.setUp(enabled: false);
    final oldReply = Completer<bool>();
    final newReply = Completer<bool>();
    var prompted = 0;
    Future<bool> enroll(Future<bool> Function() reply) => h.service.enable(
      registration: const YubikeyRegisterRequest(ios: testAlerts),
      requirements: () => (subscriptionIsActive: true, hasPin: true, allHotWalletsBackedUp: true),
      isCurrent: () => true,
      authenticateLocal: () {
        prompted++;
        return reply();
      },
      reenterCode: (draft) async => draft.display,
    );
    final old = enroll(() => oldReply.future);
    await h.settle(6);
    expect(prompted, 1);
    await h.service.clearForWalletReset();
    final next = enroll(() => newReply.future);
    try {
      await h.settle(6);
      expect(prompted, 2, reason: 'reset released the abandoned authentication');
      oldReply.complete(true);
      expect(await old, isFalse);
      expect(await enroll(() async => true), isFalse);
      expect(prompted, 2, reason: 'the late reply cannot clear the newer authentication');
    } finally {
      if (!oldReply.isCompleted) oldReply.complete(true);
      newReply.complete(true);
      await h.settle(6);
    }
    expect(await next, isTrue);
  });

  testWidgets('Round 9: a late flag repair cannot replace the length of a newer password', (tester) async {
    final h = _Harness(tester);
    final preferences = _PinPreferences(pinSet: false);
    await h.setUp(pinSet: false, pinPrefs: preferences);
    h.pinHash = generateHashString('123456');
    final started = preferences.flagWriteStarted = Completer<void>();
    final reply = preferences.flagWriteReply = Completer<void>();
    final repair = h.auth.verifyExistingPinAndRestoreFlag('123456', isCurrent: () => true);
    await started.future;
    await h.auth.savePinSet(generateHashString('4321'), 4);
    expect(h.auth.pinLength, 4);
    reply.complete();
    expect(await repair, isFalse);
    expect(h.auth.pinLength, 4);
    expect(await h.auth.verifyPin('4321'), isTrue);
  });

  testWidgets('Astra P2 closing the startup recovery completion dialog also opens home', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    h.native.hold = Completer<void>();
    await h.show(startup: true);
    await h.lost(startup: true);
    await h.submit();
    await h.enterPin();
    expect(popupWith(t.yubikey_lock.manage.disabled), findsOneWidget);
    expect((await h.service.read()).isEnabled, isFalse);
    expect(h.unlocked, 0);
    await tester.binding.handlePopRoute();
    await h.settle();
    expect(h.unlocked, 1);
  });

  testWidgets('Astra P3 the add-key screen disables its action and explains lost eligibility', (tester) async {
    final h = _Harness(tester);
    await h.setUp(network: NetworkType.mainnet);
    final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
    addTearDown(premium.dispose);
    await h.show(premium: premium);
    await h.manage();
    await h.tapText(t.yubikey_lock.manage.add_key);
    await h.settle();
    final button = find.ancestor(of: find.text(t.yubikey_lock.start), matching: find.byType(CoconutButton));
    expect(tester.widget<CoconutButton>(button).isActive, isTrue);
    premium.emit(const PremiumState(PremiumStatus.expired));
    await h.settle();
    expect(tester.widget<CoconutButton>(button).isActive, isFalse);
    expect(find.text(t.yubikey_lock.premium_required), findsOneWidget);
    premium.emit(const PremiumState(PremiumStatus.active));
    await h.settle();
    expect(tester.widget<CoconutButton>(button).isActive, isTrue);
    expect(find.text(t.yubikey_lock.premium_required), findsNothing);
  });

  // The wording checks cover the authored YubiKey translations. Thai and Indonesian
  // use the base fallback until their YubiKey copy is available.
  const attemptsCopy = {
    AppLocale.ko: ('1번', '2번'),
    AppLocale.en: ('1 more incorrect attempt.', '2 more incorrect attempts.'),
    AppLocale.de: ('1 weiteren Fehlversuch ', '2 weiteren Fehlversuchen '),
    AppLocale.es: ('1 intento fallido más', '2 intentos fallidos más'),
    AppLocale.ja: ('1回', '2回'),
  };
  for (final MapEntry(key: locale, value: (one, many)) in attemptsCopy.entries) {
    test('Astra P3 ${locale.languageCode} key and attempt copy works with different numbers', () {
      final strings = locale.translations.yubikey_lock;
      final copy = strings.manage;
      for (final number in [1, 2]) {
        final key = strings.key_name(number: number);
        for (final label in [copy.remove_title(key: key), copy.added(key: key), copy.removed(key: key)]) {
          expect(label, contains(key));
          if (locale == AppLocale.ko) expect(label, isNot(contains('$key를')));
        }
      }
      expect(copy.recover_incorrect(count: 1), contains(one));
      expect(copy.recover_incorrect(count: 2), contains(many));
    });
  }

  testWidgets('Opus 3 confirms code replacement saved during background and resume', (tester) async {
    final h = _Harness(tester);
    await h.setUp(useBiometric: true);
    final before = (await h.service.read()).recovery!.hash;
    await h.show();
    await h.manage();
    final copy = t.yubikey_lock.manage;
    await h.tapText(copy.replace_code);
    await h.settle();
    await h.tapText(copy.replace_action);
    await h.settle();
    final draft = tester.widget<YubikeyRecoveryCodeScreen>(find.byType(YubikeyRecoveryCodeScreen)).draft.display;
    await h.tapText(t.yubikey_lock.recovery.written_down);
    await h.settle();
    await tester.enterText(find.byType(EditableText), draft);
    await tester.pump();
    final started = h.storage.writeStarted = Completer<void>();
    final gate = h.storage.writeGate = Completer<void>();
    await h.tapText(t.confirm);
    await h.settle(4);
    expect(started.isCompleted, isTrue);
    h.background();
    await tester.pump();
    h.resume();
    await tester.pump();
    gate.complete();
    await h.settle(20);
    expect((await h.service.read()).recovery!.hash, isNot(before));
    expect(find.text(copy.replaced), findsOneWidget);
    await h.tapText(t.confirm);
    await h.settle();
    expect(find.byType(YubikeyLockScreen), findsOneWidget);
  });

  testWidgets('Opus 3 confirms a key added during background and resume', (tester) async {
    final h = _Harness(tester);
    await h.setUp(useBiometric: true);
    await h.show();
    await h.manage();
    final copy = t.yubikey_lock.manage;
    await h.tapText(copy.add_key);
    await h.settle();
    await h.tapText(t.yubikey_lock.start);
    await h.settle();
    h.native.id[0] = 41;
    final started = h.storage.writeStarted = Completer<void>();
    final gate = h.storage.writeGate = Completer<void>();
    await h.tapText(copy.add_connect_action);
    await h.settle();
    expect(started.isCompleted, isTrue);
    h.background();
    await tester.pump();
    h.resume();
    await tester.pump();
    gate.complete();
    await h.settle(10);
    expect((await h.service.read()).credentials, hasLength(2));
    expect(find.text(copy.add_verify), findsNothing);
    expect(find.text(copy.added(key: t.yubikey_lock.key_name(number: 2))), findsOneWidget);
    await h.settle(35);
  });

  for (final (total, remaining) in [(2, 1), (5, 4), (1, 2), (4, 5)]) {
    testWidgets('Round 3 key list $total to $remaining fades the changed row and moves all controls once', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.setUp();
      await h.seedKeys(total);
      await h.show();
      await h.manage();
      final copy = t.yubikey_lock.manage;
      final offsets = {
        for (final label in [copy.add_key, copy.replace_code, copy.spare_key, copy.key_limit, copy.lost_all_keys])
          label: <double>[],
      };
      void checkVisibleTextFits(Finder label) {
        final sizes = find.ancestor(of: label, matching: find.byType(SizeTransition));
        if (sizes.evaluate().isEmpty) return;
        final size = sizes.first;
        final fade = find.descendant(of: size, matching: find.byType(FadeTransition)).first;
        if (tester.widget<FadeTransition>(fade).opacity.value <= .01) return;
        expect(tester.getRect(label).bottom, lessThanOrEqualTo(tester.getRect(size).bottom + .5), reason: '$label');
      }

      void sampleOffsets() {
        for (final MapEntry(:key, :value) in offsets.entries) {
          final label = find.text(key);
          if (label.evaluate().isEmpty) continue;
          value.add(tester.getTopLeft(label).dy);
          checkVisibleTextFits(label);
        }
      }

      sampleOffsets();
      final keys = (await h.service.read()).credentials;
      final removing = remaining < total;
      final changedNumber = removing ? keys.last.displayNumber : remaining;
      final changed = find.textContaining(t.yubikey_lock.key_name(number: changedNumber));
      if (removing) {
        expect(
          await h.service.removeKey(
            YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true),
            credentialId: keys.last.key.id,
          ),
          isTrue,
        );
      } else {
        await h.seedKeys(remaining);
      }
      await tester.pump();
      sampleOffsets();
      var fading = false;
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        sampleOffsets();
        checkVisibleTextFits(changed);
        final transitions = find.ancestor(of: changed, matching: find.byType(FadeTransition));
        fading |= tester
            .widgetList<FadeTransition>(transitions)
            .any((transition) => transition.opacity.value > 0 && transition.opacity.value < 1);
      }
      for (final MapEntry(:key, :value) in offsets.entries) {
        if (key == copy.key_limit && total < 5 && remaining < 5) continue;
        if (key == copy.spare_key && total > 1 && remaining > 1) continue;
        expect(value.length, greaterThan(1), reason: key);
        final movement = value.last - value.first;
        for (var i = 1; i < value.length; i++) {
          final delta = value[i] - value[i - 1];
          expect(delta.abs(), lessThan(18), reason: '$key: $value');
          if (movement.abs() <= .5) {
            expect(value[i], closeTo(value.first, .5), reason: '$key: $value');
          } else {
            expect(delta * movement.sign, greaterThanOrEqualTo(-.5), reason: '$key: $value');
          }
        }
      }
      if (remaining < 5) expect((offsets[copy.add_key]!.last - offsets[copy.add_key]!.first).abs(), greaterThan(30));
      expect(fading, isTrue);
      expect(changed, removing ? findsNothing : findsOneWidget);
    });
  }

  testWidgets('Opus 5 only the latest wrong submission shows the incorrect-code message', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    await h.show();
    await h.lost(startup: false);
    await h.submit('0000-0000-0000-0000-0000-0000-0000-0000');
    final wrong = find.text(t.yubikey_lock.manage.recover_incorrect(count: 4));
    expect(wrong, findsOneWidget);
    await tester.enterText(find.byType(EditableText), h.code.substring(0, 4));
    await h.settle(5);
    expect(wrong, findsNothing);
    Text remaining() => tester.widget<Text>(find.text('남은 시도 4번'));
    final neutralColor = remaining().style?.color;
    await tester.binding.handlePopRoute();
    await h.settle();
    await h.scrollTo(_Harness.settingsLost);
    await h.tapText(_Harness.settingsLost);
    await h.settle();
    expect(wrong, findsNothing);
    expect(remaining().style?.color, neutralColor);
  });

  const lockPasswordCopy = {
    AppLocale.ko: ('비밀번호 설정하기', '비밀번호 바꾸기', '비밀번호'),
    AppLocale.en: ('Set Password', 'Change Password', 'password'),
    AppLocale.ja: ('パスワード設定', 'パスワード変更', 'パスワード'),
    AppLocale.es: ('Establecer contraseña', 'Cambiar contraseña', 'contraseña'),
    AppLocale.de: ('Passwort festlegen', 'Passwort ändern', 'passwort'),
  };
  for (final MapEntry(key: locale, value: (set, change, password)) in lockPasswordCopy.entries) {
    test('Opus 6 ${locale.languageCode} uses the existing app password terminology', () {
      final copy = locale.translations;
      expect(copy.settings_screen.set_password, set);
      expect(copy.settings_screen.change_password, change);
      final lock = copy.yubikey_lock;
      for (final message in [
        lock.pin_required,
        lock.manage.pin_flag_mismatch,
        lock.manage.verify_existing_pin,
        lock.manage.recover_no_pin,
        lock.manage.pin_blocked_description,
        lock.expiry.pin_erase_description,
        lock.expiry.pin_delete_failed,
      ]) {
        expect(message.toLowerCase(), contains(password));
        expect(message, isNot(contains('PIN')));
      }
    });
  }

  for (final previouslyEnrolled in [false, true]) {
    testWidgets('Opus 7 ordinary password removal keeps the existing flow after enrollment=$previouslyEnrolled', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.setUp(enabled: previouslyEnrolled);
      if (previouslyEnrolled) {
        expect(
          await h.service.disable(
            YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true),
          ),
          isTrue,
        );
      }
      h.wallets.hotWalletWithBalance = true;
      var pinReads = 0;
      h.beforePinRead = () async => pinReads++;
      await h.show();
      await h.tapPinSwitch();
      expect(popupWith(t.settings_screen.disable_app_lock_title), findsOneWidget);
      expect(pinReads, 0);
      expect(h.pinDeletes, 0);
      await h.tapText(t.settings_screen.disable_app_lock_confirm);
      await h.settle();
      expect(find.byType(PinCheckScreen).hitTestable(), findsOneWidget);
      expect(pinReads, 0);
      await h.enterPin();
      expect(h.pinDeletes, 1);
      expect(pinReads, 1);
      expect(h.pinSwitchOn, isFalse);
      expect(find.byType(CoconutPopup), findsNothing);
      expect(find.text('PIN을 없앴어요'), findsNothing);
    });
  }

  testWidgets('Opus 9 startup PIN fades out before the recovery completion dialog', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    h.native.hold = Completer<void>();
    await h.show(startup: true);
    await h.lost(startup: true);
    await h.submit();
    final pad = find.byType(PinCheckScreen);
    final dialog = popupWith(t.yubikey_lock.manage.disabled);
    for (final digit in _Harness.pin.split('')) {
      await h.tapText(digit);
    }
    expect(pad, findsOneWidget);
    expect(dialog, findsNothing);
    var fading = false;
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(dialog, findsNothing);
      final fade = tester.widget<Opacity>(find.ancestor(of: pad, matching: find.byType(Opacity)).first);
      fading |= fade.opacity > 0 && fade.opacity < 1;
    }
    expect(fading, isTrue);
    await h.settle();
    expect(pad, findsNothing);
    expect(dialog, findsOneWidget);
  });

  testWidgets('Opus 9 the narrow German settings title wraps instead of scaling down', (tester) async {
    await tester.runAsync(loadYubikeyRenderFonts);
    final h = _Harness(tester);
    await h.setUp(locale: AppLocale.de, viewport: const Size(320, 740));
    await h.show(theme: CoconutThemeVariant.light, scale: 2);
    final title = find.text(t.yubikey_lock.title);
    final scaledTitle = find.ancestor(of: title, matching: find.byType(FittedBox));
    expect(scaledTitle, findsNothing);
  });

  testWidgets('Round 2 the narrow German screen names the recovery code and only breaks words at valid points', (
    tester,
  ) async {
    await tester.runAsync(loadYubikeyRenderFonts);
    final h = _Harness(tester);
    await h.setUp(locale: AppLocale.de, viewport: const Size(320, 740));
    await h.show(theme: CoconutThemeVariant.light, scale: 2);
    await h.manage();
    await h.scrollTo(t.yubikey_lock.manage.lost_all_keys);
    await h.tapText(t.yubikey_lock.manage.lost_all_keys);
    await h.settle();
    expect(t.yubikey_lock.manage.recover_title, isNot(contains('YubiKey-Code')));
    final description = t.yubikey_lock.manage.recover_description;
    final paragraph = tester.renderObject<RenderParagraph>(find.text(description));
    const firstPart = 'Wiederherstellungs-';
    final compound = description.indexOf('${firstPart}Code');
    expect(compound, isNonNegative);
    final hyphenated = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: compound, extentOffset: compound + firstPart.length),
    );
    final code = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: compound + firstPart.length, extentOffset: compound + firstPart.length + 'Code'.length),
    );
    expect(hyphenated.map((box) => box.top).toSet(), hasLength(1));
    expect(code.first.top, greaterThan(hyphenated.first.top));
    for (final word in RegExp(r'[\w\u00C0-\u024F]+').allMatches(description)) {
      final boxes = paragraph.getBoxesForSelection(TextSelection(baseOffset: word.start, extentOffset: word.end));
      expect(boxes.map((box) => box.top).toSet(), hasLength(1), reason: word.group(0));
    }
  });

  for (final startup in [true, false]) {
    testWidgets('zero-wallet ${startup ? 'startup' : 'settings'} recovery needs a visible successful PIN', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.setUp();
      if (startup) h.native.hold = Completer<void>();
      await h.show(startup: startup);
      await h.lost(startup: startup);
      await h.submit();
      expect((await h.service.read()).isEnabled, isTrue);
      expect(h.unlocked, 0);
      await h.enterPin();
      expect((await h.service.read()).isEnabled, isFalse);
      if (startup) {
        await h.tapText(t.confirm);
        await h.settle();
        expect(h.unlocked, 1);
      } else {
        expect(find.text('꺼짐'), findsOneWidget);
        expect(find.text(t.yubikey_lock.title), findsOneWidget);
        await h.settle(30);
      }
    });

    testWidgets('${startup ? 'startup' : 'settings'} incorrect PIN storage blocks recovery before any code attempt', (
      tester,
    ) async {
      for (final unreadable in [true, false]) {
        final h = _Harness(tester);
        await h.setUp(pinPresent: unreadable);
        if (startup) h.native.hold = Completer<void>();
        await h.show(startup: startup);
        if (startup) await h.settle(3);
        h.failPinRead = unreadable;
        final writes = h.storage.writes;
        await h.lost(startup: startup);
        expect(find.byType(EditableText), findsNothing);
        expect(
          find.text(unreadable ? t.yubikey_lock.errors.storage_error : t.yubikey_lock.manage.recover_no_pin),
          findsOneWidget,
        );
        expect(h.storage.writes, writes);
        await tester.pumpWidget(const SizedBox.shrink());
        await h.settle();
      }
    });
  }

  testWidgets('the regular key entry still reaches home when no PIN was set', (tester) async {
    final h = _Harness(tester);
    await h.setUp(pinSet: false, pinPresent: false);
    await h.show(startup: true);
    await h.settle();
    expect(h.unlocked, 1);
    expect((await h.service.read()).isEnabled, isTrue);
    await h.show();
    await h.manage();
    expect(find.text(t.yubikey_lock.pin_required), findsOneWidget);
  });

  testWidgets('a read error makes the startup retry the key path without offering recovery', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    h.storage.failReads = true;
    await h.show(startup: true);
    await h.settle();
    expect(find.text(_Harness.startLost), findsNothing);
    expect(find.text(t.yubikey_lock.errors.storage_error), findsOneWidget);
  });

  testWidgets('regtest settings row is independent of entitlement and app PIN removal stops at the active lock', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.setUp();
    await h.show();
    expect(find.text('켜짐'), findsOneWidget);
    await h.tapPinSwitch();
    expect(popupWith(t.yubikey_lock.manage.pin_blocked_title), findsOneWidget);
    expect(h.pinDeletes, 0);
    await h.tapText('유비키 잠금 열기');
    await h.settle();
    expect(find.text('등록한 유비키'), findsOneWidget);
  });

  for (final startup in [true, false]) {
    testWidgets(
      'a stored PIN with a missing flag must be verified before ${startup ? 'startup' : 'settings'} recovery',
      (tester) async {
        final h = _Harness(tester);
        await h.setUp(pinSet: false);
        if (startup) h.native.hold = Completer<void>();
        await h.show(startup: startup);
        final writes = h.storage.writes;
        await h.lost(startup: startup);
        expect(find.byType(EditableText), findsNothing);
        expect(find.text(t.yubikey_lock.manage.recover_no_pin), findsNothing);
        await h.tapText(t.yubikey_lock.manage.verify_existing_pin);
        await h.settle();
        await h.enterPin();
        expect(h.auth.isSetPin, isTrue);
        expect(h.storage.writes, writes);
        expect(find.byType(EditableText), findsOneWidget);
        expect(h.unlocked, 0);
      },
    );

    testWidgets('${startup ? 'startup' : 'settings'} recovery covers inactive and clears on background or submit', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.setUp();
      if (startup) h.native.hold = Completer<void>();
      await h.show(startup: startup);
      await h.lost(startup: startup);
      final edit = find.byType(EditableText, skipOffstage: false);
      for (final (index, value) in [h.code.substring(0, 4), h.code].indexed) {
        final editable = find.byType(EditableText);
        expect(await h.auth.readYubikeyPin(), YubikeyPinAccess.ready);
        expect(h.service.snapshot.value.unreadable, isFalse);
        expect(editable, findsOneWidget, reason: 'Recovery input is visible before pass ${index + 1}.');
        await tester.enterText(editable, value);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        expect(find.byType(CoconutLogoIcon), findsOneWidget);
        expect(_painted(editable), isFalse);
        expect(tester.widget<EditableText>(edit).controller.text, value);
        h.background();
        await tester.pump();
        expect(find.byType(CoconutLogoIcon), findsOneWidget);
        expect(tester.widget<EditableText>(edit).controller.text, isEmpty);
        h.resume();
        await h.settle();
      }
      await h.submit();
      expect(tester.widget<EditableText>(edit).controller.text, isEmpty);
      h.background();
      h.resume();
      await h.settle();
      expect(tester.widget<EditableText>(edit).controller.text, isEmpty);
      expect((await h.service.read()).isEnabled, isTrue);
    });
  }

  testWidgets('a known missing PIN after key verification repairs the stale flag before asking for a PIN', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.setUp(pinPresent: false);
    h.visibility.count = 1;
    await h.show(startup: true);
    await h.settle();
    expect(h.unlocked, 1);
    expect(h.auth.isSetPin, isFalse);
    expect(find.byType(PinCheckScreen), findsNothing);
    expect((await h.service.read()).isEnabled, isTrue);
  });

  testWidgets('startup shares its three PIN attempts and reset failure with the recovery path', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    h.visibility.count = 1;
    await h.show(startup: true);
    await h.settle();
    await h.enterPin('1111');
    h.background();
    h.resume();
    await h.settle();
    await h.lost(startup: true);
    await h.submit();
    await h.enterPin('1111');
    await h.enterPin('1111');
    expect(find.text(t.errors.pin_check_error.failed), findsOneWidget);
    await h.enterPin();
    expect(h.unlocked, 0);
    final resetButton = find.text(t.alert.forgot_password.btn_reset);
    expect(resetButton, findsNothing);
    await h.tapText(t.forgot_password);
    await h.settle();
    await h.tapText(t.alert.forgot_password.btn_reset);
    await h.settle();
    expect(h.resetFailures, 1);
    expect((await h.service.read()).isEnabled, isTrue);
  });

  for (final network in [NetworkType.regtest, NetworkType.mainnet]) {
    testWidgets('설정의 유비키 잠금은 페이드 없이 밀려 들어오고 가장자리 스와이프로 돌아간다 | $network', (tester) async {
      final h = _Harness(tester);
      await h.setUp(enabled: false, network: network);
      final premium =
          network == NetworkType.mainnet
              ? FakeEntitlementService(initial: const PremiumState(PremiumStatus.active))
              : null;
      if (premium != null) addTearDown(premium.dispose);
      await tester.runAsync(loadYubikeyRenderFonts);
      await h.show(premium: premium);
      await h.tapText(t.yubikey_lock.title);
      await tester.pump();
      final page = find.byType(YubikeyLockScreen, skipOffstage: false);
      final width = tester.getSize(page).width;
      final positions = <Offset>[];
      final fadedFrames = <int>[];
      for (var ms = 0; ms <= 512; ms += 16) {
        if (ms > 0) await tester.pump(const Duration(milliseconds: 16));
        positions.add(tester.getTopLeft(page));
        final fades = tester.widgetList<FadeTransition>(find.ancestor(of: page, matching: find.byType(FadeTransition)));
        if (fades.any((fade) => fade.opacity.value < 1)) fadedFrames.add(ms);
        await saveYubikeyRender(tester, h.boundary, '$network-push-$ms', destination: yubikeyDeltaRenderDir);
      }
      expect(fadedFrames, isEmpty);
      expect(positions.first, Offset(width, 0));
      expect(positions.last, Offset.zero);
      expect(positions[1].dx, inExclusiveRange(0, width));
      for (var i = 1; i < positions.length; i++) {
        expect(positions[i].dy, 0);
        expect(positions[i].dx, lessThanOrEqualTo(positions[i - 1].dx));
      }

      final swipe = await tester.startGesture(const Offset(1, 300));
      await swipe.moveBy(const Offset(30, 0));
      await swipe.moveBy(Offset(width * .65, 0));
      await tester.pump();
      expect(tester.getTopLeft(page).dx, inExclusiveRange(0, width));
      await swipe.up();
      await tester.pumpAndSettle();
      expect(page, findsNothing);
      expect(find.byType(AppSettingsScreen), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets('mainnet off rows open the appropriate destination as Premium resolves', (tester) async {
    final h = _Harness(tester);
    await h.setUp(enabled: false, network: NetworkType.mainnet);
    final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.verifying));
    addTearDown(premium.dispose);
    await tester.runAsync(loadYubikeyRenderFonts);
    await h.show(premium: premium);
    final row = find.byKey(const ValueKey('settings-yubikey-lock'));
    Color? titleColor() => tester.widget<Text>(find.text(t.yubikey_lock.title)).style?.color;
    final activeColor = tester.widget<Text>(find.text(t.settings_screen.change_password)).style!.color;
    final muted = titleColor();
    expect(muted, isNot(activeColor));
    final scenarios = <(PremiumState, bool, bool)>[
      (const PremiumState(PremiumStatus.verifying), false, false),
      (const PremiumState(PremiumStatus.pending), false, false),
      (PremiumState(PremiumStatus.active, expiresAt: DateTime.utc(2000)), false, false),
      (const PremiumState(PremiumStatus.active), true, false),
      (const PremiumState(PremiumStatus.expired), false, true),
      (const PremiumState(PremiumStatus.none), false, true),
    ];
    for (final (state, entitled, opensPremium) in scenarios) {
      premium.emit(state);
      await h.settle(5);
      expect(tester.widget<SingleButton>(row).rightElement != null, entitled);
      expect(titleColor(), entitled ? activeColor : muted);
      if (entitled) await h.paint('premium-row-store', yubikeyDeltaRenderDir);
      await h.manage();
      expect(find.byType(PremiumSubscriptionScreen), opensPremium ? findsOneWidget : findsNothing);
      expect(find.byType(YubikeyLockScreen), opensPremium ? findsNothing : findsOneWidget);
      if (!opensPremium && !entitled) expect(find.text(t.yubikey_lock.premium_required), findsOneWidget);
      h.navigator.currentState!.pop();
      await h.settle();
    }
    final forcePremium = find.descendant(
      of: find.byKey(const Key('app-settings-premium-debug')),
      matching: find.byType(CoconutSwitch),
    );
    await tester.ensureVisible(forcePremium);
    await tester.tap(forcePremium);
    await h.settle();
    expect(premium.debugOverride, isTrue);
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable)).position;
    scroll.jumpTo(scroll.minScrollExtent);
    await h.settle();
    await h.paint('premium-row-forced', yubikeyDeltaRenderDir);
    expect(titleColor(), activeColor);
    expect(find.descendant(of: row, matching: find.text(t.yubikey_lock.manage.off)), findsOneWidget);
    await h.manage();
    expect(find.text(t.yubikey_lock.premium_required), findsNothing);
    await h.tapLockSwitch();
    await h.settle();
    expect(find.byType(YubikeyEnableScreen), findsOneWidget);
    await h.tapText(t.yubikey_lock.start);
    await h.settle();
    await h.enterPin();
    final draft = tester.widget<YubikeyRecoveryCodeScreen>(find.byType(YubikeyRecoveryCodeScreen)).draft.display;
    await h.tapText(t.yubikey_lock.recovery.written_down);
    await h.settle();
    await tester.enterText(find.byType(EditableText), draft);
    await tester.pump();
    await h.tapText(t.confirm);
    await h.settle();
    expect((await h.service.read()).isEnabled, isTrue);
    await h.tapText(t.confirm);
    await h.settle();
    h.navigator.currentState!.pop();
    await h.settle();

    await tester.ensureVisible(forcePremium);
    await tester.tap(forcePremium);
    await h.settle();
    expect(premium.state.value.status, PremiumStatus.none);
    await tester.ensureVisible(row);
    await h.settle();
    expect(titleColor(), activeColor);
    expect(find.descendant(of: row, matching: find.text(t.yubikey_lock.manage.on)), findsOneWidget);
    await h.manage();
    expect(find.text(t.yubikey_lock.manage.add_key), findsNothing);
    expect(find.text(t.yubikey_lock.expiry.pause), findsNothing);
    await h.scrollTo(_Harness.settingsLost);
    await h.tapText(_Harness.settingsLost);
    await h.settle();
    await h.submit(draft);
    await h.enterPin();
    expect((await h.service.read()).isEnabled, isFalse);
  });

  testWidgets('만료로 멈춘 잠금은 강제 켜기에서 재개하고 해제 후 다시 만료 인증으로 멈춘다', (tester) async {
    final h = _Harness(tester);
    await h.setUp(network: NetworkType.mainnet);
    await h.seedPause();
    final store = _PauseStore();
    final premium = await _withExpiredStore(h, store, allowOverride: true);
    await h.show(premium: premium, trackExpiry: true);
    await h.settle();
    await premium.setDebugOverride(true);
    await h.settle();
    expect(find.text(t.yubikey_lock.expiry.paused), findsOneWidget);
    expect(h.expiry!.banner, YubikeyExpiryBanner.renewal);
    await h.manage();
    await h.tapText(t.yubikey_lock.expiry.resume);
    await h.settle();
    await h.enterPin();
    expect((await h.service.read()).isEnabled, isTrue);
    await h.settle();
    await premium.setDebugOverride(false);
    await h.settle();
    expect(premium.state.value.status, PremiumStatus.expired);
    expect(h.expiry!.banner, YubikeyExpiryBanner.expired);
    await h.confirmExpiryPause(useCode: false);
    await h.enterPin();
    expect((await h.service.read()).pausedForExpiry, isTrue);
  });

  testWidgets('active mainnet rows remain on during verifying, offline and expired states', (tester) async {
    final h = _Harness(tester);
    await h.setUp(network: NetworkType.mainnet);
    final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.verifying));
    addTearDown(premium.dispose);
    await h.show(premium: premium);
    final row = find.byKey(const ValueKey('settings-yubikey-lock'));
    final activeColor = tester.widget<SingleButton>(row).titleStyle?.color;
    for (final status in [PremiumStatus.verifying, PremiumStatus.none, PremiumStatus.expired, PremiumStatus.active]) {
      premium.emit(PremiumState(status));
      await h.settle(5);
      expect(tester.widget<SingleButton>(row).titleStyle?.color, activeColor);
      expect(find.text(t.yubikey_lock.manage.on), findsOneWidget);
      await h.manage();
      expect(find.text(t.yubikey_lock.manage.add_key), status == PremiumStatus.active ? findsOneWidget : findsNothing);
      expect(find.text(t.yubikey_lock.manage.replace_code), findsOneWidget);
      h.navigator.currentState!.pop();
      await h.settle();
    }
    expect(h.storage.writes, 1);
  });

  testWidgets('PR6-2 regtest shows manual resume for a paused record without expiry or a paywall', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    expect(
      await h.service.pauseForExpiry(
        YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true),
        isStillExpired: () => true,
      ),
      isTrue,
    );
    await h.show();
    expect(find.text('멈춤'), findsOneWidget);
    await h.manage();
    expect(find.text(t.yubikey_lock.manage.paused_description), findsOneWidget);
    expect(find.byType(PremiumSubscriptionScreen), findsNothing);
    expect(find.byType(CoconutSwitch), findsNothing);
    expect(find.text('구독을 확인했어요. 유비키 잠금은 아직 멈춰 있어요.'), findsNothing);
    expect(find.text('잠금 멈추기'), findsNothing);
    await h.tapText('다시 켜기');
    await h.settle();
    await h.enterPin();
    expect((await h.service.read()).isEnabled, isTrue);
    expect(find.text('유비키 잠금을 다시 켰어요.'), findsOneWidget);
  });

  const noticeDot = ValueKey('yubikey-notice-dot');
  for (final initial in [PremiumStatus.expired, PremiumStatus.active]) {
    testWidgets('PR6-2 the home and settings dots clear only after seeing the ${initial.name} notice', (tester) async {
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet);
      if (initial == PremiumStatus.active) await h.seedPause();
      final premium = FakeEntitlementService(initial: PremiumState(initial));
      addTearDown(premium.dispose);
      await h.show(premium: premium, trackExpiry: true, home: true);
      await h.settle();
      expect(find.byKey(noticeDot), findsOneWidget);
      final semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(find.byKey(const Key('home-settings-button'))).getSemanticsData().hint,
        contains(t.yubikey_lock.expiry.new_notice),
      );
      semantics.dispose();
      await tester.tap(find.byKey(const Key('home-settings-button')));
      await h.settle();
      expect(find.byKey(noticeDot), findsOneWidget);
      expect(h.expiry!.showDot, isTrue);
      await h.manage();
      final copy = t.yubikey_lock.expiry;
      expect(
        find.text(initial == PremiumStatus.active ? copy.renewal_description : copy.expired_description),
        findsOneWidget,
      );
      expect(h.expiry!.showDot, isFalse);
      h.navigator.currentState!.pop();
      await h.settle();
      expect(find.byKey(noticeDot), findsNothing);
      if (initial == PremiumStatus.active) expect(find.text(copy.paused), findsOneWidget);
      h.navigator.currentState!.pop();
      await h.settle();
      expect(find.byKey(noticeDot), findsNothing);
    });
  }

  for (final obstruction in ['route', 'viewport', 'privacy', 'unreadable']) {
    testWidgets('PR6-2 a $obstruction obstruction does not acknowledge the banner', (tester) async {
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet, viewport: const Size(390, 560));
      await h.seedKeys(5);
      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.expired));
      addTearDown(premium.dispose);
      await h.show(premium: premium, trackExpiry: true, guarded: obstruction == 'privacy');
      await h.settle();
      expect(h.expiry!.showDot, isTrue);
      if (obstruction == 'unreadable') h.storage.failReads = true;
      await h.tapText(t.yubikey_lock.title);
      if (obstruction == 'route') {
        unawaited(
          h.navigator.currentState!.push<void>(
            MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Over the notice'))),
          ),
        );
      } else if (obstruction == 'privacy') {
        h.background();
      }
      await tester.pump(const Duration(milliseconds: 300));
      ScrollPosition? position;
      if (obstruction == 'viewport') {
        final scroll = find.descendant(of: find.byType(YubikeyLockScreen), matching: find.byType(Scrollable)).first;
        position = tester.state<ScrollableState>(scroll).position;
        expect(position.maxScrollExtent, greaterThan(100));
        position.jumpTo(position.maxScrollExtent);
      }
      await h.settle();
      expect(SharedPrefsRepository().getBool(SharedPrefKeys.kYubikeyExpirySeen), isFalse);
      switch (obstruction) {
        case 'route':
          h.navigator.currentState!.pop();
        case 'viewport':
          position!.jumpTo(0);
        case 'privacy':
          h.resume();
        case 'unreadable':
          h.storage.failReads = false;
          await h.tapText(t.yubikey_lock.retry);
      }
      await h.settle();
      expect(SharedPrefsRepository().getBool(SharedPrefKeys.kYubikeyExpirySeen), isTrue);
      expect(find.text(t.yubikey_lock.expiry.expired_description), findsOneWidget);
    });
  }

  testWidgets('PR6-2 a paused row offers the paywall until Premium is confirmed', (tester) async {
    final h = _Harness(tester);
    await h.setUp(network: NetworkType.mainnet);
    await h.seedPause();
    final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.expired));
    addTearDown(premium.dispose);
    await h.show(premium: premium, trackExpiry: true);
    await h.settle();
    expect(find.text(t.yubikey_lock.expiry.paused), findsNothing);
    expect(find.byKey(noticeDot), findsNothing);
    await h.tapText(t.yubikey_lock.title);
    await h.settle();
    expect(find.byType(PremiumSubscriptionScreen), findsOneWidget);
    // 플랜 보기로 여는 소개 화면이 유비키 잠금을 맨 위에 올리도록 경로를 넘긴다
    expect(
      tester.widget<PremiumSubscriptionScreen>(find.byType(PremiumSubscriptionScreen)).paywallSource,
      PaywallSource.yubikey,
    );
    h.navigator.currentState!.pop();
    await h.settle();
    premium.emit(const PremiumState(PremiumStatus.active));
    await h.settle();
    expect(find.text(t.yubikey_lock.expiry.paused), findsOneWidget);
    await h.manage();
    expect(find.byType(PremiumSubscriptionScreen), findsNothing);
    expect(find.text(t.yubikey_lock.expiry.resume), findsOneWidget);
  });

  for (final surface in ['home', 'settings', 'lock screen']) {
    testWidgets('PR6-2 r5 a paused wallet loses renewal access at the known expiry | $surface', (tester) async {
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet);
      await h.seedPause();
      final premium = _PendingPremium(initial: const PremiumState(PremiumStatus.active));
      addTearDown(premium.dispose);
      await h.show(premium: premium, trackExpiry: true, home: surface == 'home');
      await h.settle();
      if (surface == 'lock screen') await h.manage();
      final row = find.byKey(const ValueKey('settings-yubikey-lock'));
      final paused = find.text(t.yubikey_lock.expiry.paused);
      final lost = find.text(_Harness.settingsLost);
      final dot = find.byKey(const ValueKey('yubikey-notice-dot'));
      final expiresAt = DateTime.now().add(const Duration(seconds: 2));
      final confirmed = Completer<void>();
      final recheck = Completer<void>();
      try {
        premium.lookup = confirmed.future;
        premium.emit(PremiumState(PremiumStatus.active, expiresAt: expiresAt));
        confirmed.complete();
        await h.settle(5);

        premium.lookup = recheck.future;
        premium.emit(const PremiumState(PremiumStatus.verifying));
        await h.settle(5);
        final activeColor = surface == 'settings' ? tester.widget<SingleButton>(row).titleStyle?.color : null;
        expect(surface == 'lock screen' ? lost : dot, findsOneWidget);
        if (surface == 'settings') expect(paused, findsOneWidget);
        final previousTap = switch (surface) {
          'settings' => tester.widget<SingleButton>(row).onPressed,
          'lock screen' => tester.widget<TextButton>(find.widgetWithText(TextButton, _Harness.settingsLost)).onPressed,
          _ => null,
        };

        await tester.runAsync(() async {
          await Future<void>.delayed(expiresAt.difference(DateTime.now()) + const Duration(milliseconds: 30));
        });
        await h.settle();
        expect(h.subscription!.check, YubikeyOwnershipCheck.checking);
        expect(dot, findsNothing);
        expect(lost, findsNothing);
        expect(paused, findsNothing);
        if (surface == 'settings') {
          expect(tester.widget<SingleButton>(row).titleStyle?.color, isNot(activeColor));
          previousTap!();
          await h.settle();
          expect(find.byType(PremiumSubscriptionScreen), findsOneWidget);
          expect(find.byType(YubikeyLockScreen), findsNothing);
          h.navigator.currentState!.pop();
          await h.settle();
        } else if (surface == 'lock screen') {
          previousTap!();
          await h.settle();
          expect(find.byType(YubikeyRecoveryEntry), findsNothing);
        }
        expect((await h.service.read()).pausedForExpiry, isTrue);

        premium.emit(const PremiumState(PremiumStatus.active));
        await h.settle(5);
        expect(surface == 'lock screen' ? lost : dot, findsNothing);
        recheck.complete();
        await h.settle();
        expect(surface == 'lock screen' ? lost : dot, findsOneWidget);
        if (surface == 'settings') expect(paused, findsOneWidget);
      } finally {
        if (!recheck.isCompleted) recheck.complete();
        await h.settle();
      }
    });
  }

  testWidgets('PR6-2 the renewal dot preserves the paused row color transition', (tester) async {
    final h = _Harness(tester);
    await h.setUp(network: NetworkType.mainnet);
    await h.seedPause();
    final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.expired));
    addTearDown(premium.dispose);
    await h.show(premium: premium, trackExpiry: true);
    await h.settle();
    final row = find.byKey(const ValueKey('settings-yubikey-lock'));
    Color? titleColor() => tester.widget<SingleButton>(row).titleStyle?.color;
    final faded = titleColor();
    premium.emit(const PremiumState(PremiumStatus.active));
    await tester.pump();
    expect(find.byKey(noticeDot), findsOneWidget);
    expect(titleColor(), faded);
    await tester.pump(const Duration(milliseconds: 150));
    final midpoint = titleColor();
    expect(midpoint, isNot(faded));
    await h.settle();
    expect(titleColor(), isNot(midpoint));
  });

  for (final problem in ['missing', 'flag mismatch', 'unreadable']) {
    testWidgets('PR6-2 $problem PIN disables resume, and paused recovery never advises reinstall', (tester) async {
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet, pinSet: problem != 'flag mismatch', pinPresent: problem != 'missing');
      await h.seedPause();
      h.failPinRead = problem == 'unreadable';
      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
      addTearDown(premium.dispose);
      await h.show(premium: premium);
      await h.manage();
      final copy = t.yubikey_lock;
      expect(tester.widget<TextButton>(find.widgetWithText(TextButton, copy.expiry.resume)).onPressed, isNull);
      expect(
        find.text(switch (problem) {
          'missing' => copy.pin_required,
          'flag mismatch' => copy.manage.pin_flag_mismatch,
          _ => copy.errors.storage_error,
        }),
        findsOneWidget,
      );
      await h.scrollTo(copy.manage.lost_all_keys);
      await h.tapText(copy.manage.lost_all_keys);
      await h.settle();
      expect(find.text(copy.manage.recover_no_pin), findsNothing);
      if (problem == 'missing') expect(find.text(copy.pin_required), findsOneWidget);
      expect((await h.service.read()).pausedForExpiry, isTrue);
    });
  }

  for (final useCode in [false, true]) {
    testWidgets('PR6-2 expiry pauses by ${useCode ? 'code' : 'key'}, then renews without resuming', (tester) async {
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet);
      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.expired));
      addTearDown(premium.dispose);
      final before = await h.service.read();
      await h.show(premium: premium);
      await h.manage();
      expect(find.text('Premium 구독이 끝났어요. 유비키 잠금은 계속 켜져 있어요.'), findsOneWidget);
      expect(find.text(t.yubikey_lock.manage.add_key), findsNothing);
      await h.tapText('잠금 멈추기');
      await h.settle();
      final approval = popupWith('유비키 잠금을 멈출까요?');
      expect(approval, findsOneWidget);
      expect(
        tester.widget<CoconutPopup>(approval).descriptionSpan?.toPlainText(),
        contains('다시 구독해도 저절로 켜지지 않아요. 유비키 잠금 화면에서 직접 다시 켜야 해요.'),
      );
      if (useCode) {
        await h.tapText('복구 코드로 확인');
        await h.settle();
        await tester.enterText(find.byType(EditableText), h.code);
        await tester.pump();
        await h.tapText('잠금 멈추기');
      } else {
        await h.tapText('유비키로 확인');
      }
      await h.settle();
      expect((await h.service.read()).isEnabled, isTrue);
      await h.enterPin();
      final paused = await h.service.read();
      expect(paused.pausedForExpiry, isTrue);
      expect(paused.recovery!.hash, before.recovery!.hash);
      expect(paused.credentials.map((c) => c.key.id), before.credentials.map((c) => c.key.id));
      expect(find.text(t.yubikey_lock.manage.paused_description), findsOneWidget);
      final notice = tester.getRect(find.text(t.yubikey_lock.manage.paused_description));
      final toast = tester.getRect(find.text(t.yubikey_lock.expiry.paused_success));
      expect(notice.overlaps(toast), isFalse);
      premium.emit(const PremiumState(PremiumStatus.active));
      await h.settle();
      expect((await h.service.read()).pausedForExpiry, isTrue);
      expect(find.text('다시 켜기'), findsOneWidget);
      await h.scrollTo(_Harness.settingsLost);
      await h.tapText(_Harness.settingsLost);
      await h.settle();
      await h.submit();
      await h.enterPin();
      expect((await h.service.read()).enabledIntent, isFalse);
    });
  }

  for (final departure in ['cancel', 'renewed', 'left']) {
    testWidgets('PR6-2 pause makes no transition after $departure during key confirmation', (tester) async {
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet, useBiometric: true);
      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.expired));
      addTearDown(premium.dispose);
      await h.show(premium: premium);
      await h.manage();
      final before = h.storage.value;
      h.native.hold = Completer<void>();
      h.native.deliverLateReply = true;
      final copy = t.yubikey_lock.expiry;
      await h.tapText(copy.pause);
      await h.settle();
      await h.tapText(copy.verify_key);
      await h.settle();
      expect(find.byType(YubikeyConnectSheet), findsOneWidget);
      switch (departure) {
        case 'cancel':
          tester.widget<YubikeyConnectSheet>(find.byType(YubikeyConnectSheet)).onCancel();
        case 'renewed':
          premium.emit(const PremiumState(PremiumStatus.active));
        case 'left':
          h.background();
          await tester.pump();
          h.resume();
      }
      h.native.hold!.complete();
      await h.settle();
      expect(h.storage.value, before);
      expect(h.biometricChecks, 0);
      expect(find.text(copy.paused_success), findsNothing);
    });
  }

  testWidgets('PR6-2 review closes an idle recovery form when the store confirms renewal', (tester) async {
    final h = _Harness(tester);
    await h.setUp(network: NetworkType.mainnet);
    final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.expired));
    addTearDown(premium.dispose);
    await h.show(premium: premium);
    await h.manage();
    final copy = t.yubikey_lock.expiry;
    await h.tapText(copy.pause);
    await h.settle();
    await h.tapText(copy.verify_recovery);
    await h.settle();
    await tester.enterText(find.byType(EditableText), h.code);
    premium.emit(const PremiumState(PremiumStatus.active));
    await h.settle();
    expect(find.byType(YubikeyRecoveryEntry), findsNothing);
    expect(find.text('구독을 확인했어요. 유비키 잠금은 계속 켜져 있어요.'), findsOneWidget);
    expect((await h.service.read()).isEnabled, isTrue);
  });

  for (final useCode in [false, true]) {
    testWidgets('PR6-2 r3 pause rechecks the recovered network without a foreground event | code $useCode', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet);
      final store = _PauseStore();
      final premium = await _withExpiredStore(h, store);
      await h.show(premium: premium);
      await h.manage();
      store.offline = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      h.resume();
      await h.settle();
      expect(h.subscription!.check, YubikeyOwnershipCheck.unavailable);
      expect(h.subscription!.pending, isNull);
      store.offline = false;
      final restores = store.restores;
      final reply = store.restoreGate = Completer<void>();
      try {
        await h.confirmExpiryPause(useCode: useCode);
        await h.enterPin();
        expect(store.restores, restores + 1);
        expect(h.subscription!.check, YubikeyOwnershipCheck.checking);
        final progress =
            useCode
                ? find.descendant(of: find.byType(YubikeyRecoveryEntry), matching: find.byType(InlineLoadingIndicator))
                : find.byKey(const ValueKey('yubikey-pause-progress'));
        expect(_painted(progress), isTrue);
        expect((await h.service.read()).isEnabled, isTrue);
      } finally {
        reply.complete();
        await h.settle();
      }
      expect((await h.service.read()).pausedForExpiry, isTrue);
      expect(find.text(t.yubikey_lock.expiry.paused_success), findsOneWidget);
    });
  }

  for (final outcome in ['expired', 'renewed', 'unavailable']) {
    testWidgets('PR6-2 r3 queued store replies retain the expiry banner and its spinner until $outcome', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet);
      final store = _PauseStore();
      final premium = await _withExpiredStore(h, store);
      await h.show(premium: premium, trackExpiry: true);
      await h.manage();
      final copy = t.yubikey_lock.expiry;
      final keys = find.text(t.yubikey_lock.manage.registered_keys);
      final position = tester.getTopLeft(keys);
      await h.confirmExpiryPause(useCode: false);
      final first = store.restoreGate = Completer<void>();
      final finalReply = Completer<void>();
      store.owned = [_activeStorePurchase()];
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        for (var index = 0; index < 2; index++) {
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          h.resume();
          await tester.pump();
        }
        await h.enterPin();
        final progress = find.byKey(const ValueKey('yubikey-pause-progress'));
        expect(_painted(progress), isTrue);
        final firstSpinner = tester.element(progress);
        store.restoreGate = finalReply;
        first.complete();
        await tester.pump();
        for (var frame = 0; frame < 18; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
          expect(h.subscription!.check, YubikeyOwnershipCheck.checking);
          expect(tester.getTopLeft(keys), position);
          expect(_painted(find.text(copy.expired_description)), isTrue);
          expect(_painted(progress), isTrue);
          expect(tester.element(progress), same(firstSpinner));
        }
        store.owned = outcome == 'renewed' ? [_activeStorePurchase()] : [];
        store.offline = outcome == 'unavailable';
      } finally {
        if (!first.isCompleted) first.complete();
        finalReply.complete();
        await h.settle();
        debugDefaultTargetPlatformOverride = null;
      }
      expect(_painted(find.byKey(const ValueKey('yubikey-pause-progress'))), isFalse);
      expect((await h.service.read()).pausedForExpiry, outcome == 'expired');
      expect(
        find.text(switch (outcome) {
          'expired' => copy.paused_success,
          'renewed' => copy.pause_renewed,
          _ => copy.pause_unconfirmed,
        }),
        findsOneWidget,
      );
      store.closeOwnership();
    });
  }

  for (final home in [false, true]) {
    testWidgets('PR6-2 r3 an intermediate expiry does not flash a dot | home $home', (tester) async {
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet);
      final store = _PauseStore();
      final premium = await _withExpiredStore(h, store);
      final lastReply = Completer<void>();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        store.owned = [_activeStorePurchase()];
        unawaited(premium.restore());
        await h.settle();
        expect(premium.state.value.status, PremiumStatus.active);
        await h.show(premium: premium, trackExpiry: true, home: home);
        await h.settle();
        final dot = find.byKey(const ValueKey('yubikey-notice-dot'));
        expect(dot, findsNothing);
        final first = store.restoreGate = Completer<void>();
        store.owned = [];
        for (var index = 0; index < 2; index++) {
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          h.resume();
          await tester.pump();
        }
        store.restoreGate = lastReply;
        first.complete();
        await tester.pump();
        await h.settle(14);
        expect(h.subscription!.check, YubikeyOwnershipCheck.checking);
        expect(dot, findsNothing);
        store.owned = [_activeStorePurchase()];
      } finally {
        lastReply.complete();
        await h.settle();
        debugDefaultTargetPlatformOverride = null;
      }
      expect(premium.state.value.status, PremiumStatus.active);
      expect(find.byKey(const ValueKey('yubikey-notice-dot')), findsNothing);
      store.closeOwnership();
    });
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final useCode in [false, true]) {
      for (final outcome in ['success', 'failure', 'cancel']) {
        testWidgets('PR6-2 r4 renewal waits for the system biometric $outcome | $platform | code $useCode', (
          tester,
        ) async {
          final h = _Harness(tester);
          await h.setUp(network: NetworkType.mainnet, useBiometric: true);
          final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.expired));
          addTearDown(premium.dispose);
          final biometric = h.biometricReply = Completer<bool>();
          debugDefaultTargetPlatformOverride = platform;
          final copy = t.yubikey_lock.expiry;
          final apple = platform == TargetPlatform.iOS;
          final network = Completer<void>();
          try {
            await h.show(premium: premium, guarded: apple);
            await h.manage();
            await h.confirmExpiryPause(useCode: useCode);
            expect(h.biometricChecks, 1);
            final beforeRenewal = h.storage.value;
            if (apple) {
              tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
            }
            premium.emit(const PremiumState(PremiumStatus.active));
            await h.settle(60);
            expect(h.biometricStops, 0);
            expect(find.text(copy.pause_renewed), findsNothing);
            if (useCode) expect(find.byType(YubikeyRecoveryEntry), findsOneWidget);
            expect(find.byType(PinCheckScreen), findsNothing);
            expect(h.storage.value, beforeRenewal);

            if (outcome == 'cancel') {
              biometric.completeError(PlatformException(code: 'UserCanceled'));
            } else {
              biometric.complete(outcome == 'success');
            }
            if (apple) {
              await tester.pump();
              expect(find.text(copy.pause_renewed), findsNothing);
              h.connectivity.resumeGate = network;
              h.resume();
              await h.settle(8);
              expect(find.byType(CoconutLogoIcon), findsOneWidget);
              expect(find.text(copy.pause_renewed), findsNothing);
              network.complete();
            }
            await h.settle(8);
            expect(h.biometricStops, 0);
            expect(h.biometricChecks, 1);
            expect(find.byType(PinCheckScreen), findsNothing);
            expect(find.byType(YubikeyRecoveryEntry), findsNothing);
            expect(find.text(copy.pause_renewed), findsOneWidget);
            expect(find.text(copy.paused_success), findsNothing);
            expect(h.storage.value, beforeRenewal);
          } finally {
            if (!biometric.isCompleted) biometric.complete(false);
            if (!network.isCompleted) network.complete();
            h.resume();
            await h.settle();
            debugDefaultTargetPlatformOverride = null;
          }
        });
      }
    }
  }

  for (final stage in ['approval', 'connection', 'key PIN', 'recovery PIN']) {
    testWidgets('PR6-2 r2 confirmed renewal dismisses the $stage without further input', (tester) async {
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet);
      final premium = _PendingPremium(initial: const PremiumState(PremiumStatus.expired));
      addTearDown(premium.dispose);
      await h.show(premium: premium);
      await h.manage();
      final copy = t.yubikey_lock.expiry;
      final visible = switch (stage) {
        'approval' => popupWith(copy.pause_title),
        'connection' => find.byType(YubikeyConnectSheet),
        _ => find.byType(PinCheckScreen),
      };
      if (stage == 'approval' || stage == 'connection') {
        await h.tapText(copy.pause);
        await h.settle();
        if (stage == 'connection') {
          h.native.hold = Completer<void>();
          h.native.deliverLateReply = true;
          await h.tapText(copy.verify_key);
          await h.settle();
        }
      } else {
        await h.confirmExpiryPause(useCode: stage == 'recovery PIN');
      }
      expect(visible.hitTestable(), findsOneWidget);
      final beforeRenewal = h.storage.value;
      final receipt = Completer<void>();
      premium.lookup = receipt.future;
      premium.emit(const PremiumState(PremiumStatus.active));
      await h.settle(4);
      expect(visible.hitTestable(), findsOneWidget);
      expect(find.text(copy.pause_renewed), findsNothing);
      receipt.complete();
      try {
        await h.settle(6);
        expect(visible, findsNothing);
        expect(find.byType(YubikeyRecoveryEntry), findsNothing);
        expect(find.text(copy.pause_renewed), findsOneWidget);
        expect(find.text(copy.paused_success), findsNothing);
      } finally {
        h.native.hold?.complete();
        // Release an old implementation's gate even when a red assertion failed.
        if (find.byType(PinCheckScreen).hitTestable().evaluate().isNotEmpty) {
          await h.enterPin();
        } else {
          await h.settle(4);
        }
      }
      expect(find.byType(PinCheckScreen), findsNothing);
      expect(h.storage.value, beforeRenewal);
    });
  }

  for (final useCode in [false, true]) {
    testWidgets('PR6-2 r2 a pause already writing settles before notice | code $useCode', (tester) async {
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet);
      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.expired));
      addTearDown(premium.dispose);
      await h.show(premium: premium);
      await h.manage();
      await h.confirmExpiryPause(useCode: useCode);
      final gate = h.storage.writeGate = Completer<void>();
      final started = h.storage.writeStarted = Completer<void>();
      final copy = t.yubikey_lock.expiry;
      try {
        await h.enterPin();
        expect(started.isCompleted, isTrue);
        premium.emit(const PremiumState(PremiumStatus.active));
        await h.settle(5);
        expect(find.text(copy.pause_renewed), findsNothing);
        expect(find.text(copy.paused_success), findsNothing);
      } finally {
        gate.complete();
        await h.settle(6);
      }
      expect((await h.service.read()).pausedForExpiry, isTrue);
      expect(find.text(copy.pause_renewed), findsNothing);
      expect(find.text(copy.paused_success), findsOneWidget);
    });
  }

  testWidgets('PR6-2 r2 foreground store checks keep the expired banner and registered-key position', (tester) async {
    final h = _Harness(tester);
    await h.setUp(network: NetworkType.mainnet);
    final store = _PauseStore();
    final premium = await _withExpiredStore(h, store);
    await h.show(premium: premium, trackExpiry: true);
    await h.manage();
    final copy = t.yubikey_lock.expiry;
    final banner = find.text(copy.expired_description);
    final keys = find.text(t.yubikey_lock.manage.registered_keys);
    final position = tester.getTopLeft(keys);
    final restores = store.restores;
    store.restoreGate = Completer<void>();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    h.resume();
    // Sample through the interval when the old banner finished collapsing.
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(banner, findsOneWidget, reason: 'during lookup at ${i * 100} ms');
      expect(tester.getTopLeft(keys), position);
    }
    expect(store.restores, greaterThan(restores));
    expect(h.subscription!.check, YubikeyOwnershipCheck.checking);
    store.restoreGate!.complete();
    await h.settle();
    expect(h.subscription!.check, YubikeyOwnershipCheck.confirmed);
    expect(tester.getTopLeft(keys), position);
  });

  for (final home in [false, true]) {
    testWidgets('PR6-2 r2 the ${home ? 'home' : 'settings'} dot survives a failed foreground re-check', (tester) async {
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet);
      final store = _PauseStore();
      final premium = await _withExpiredStore(h, store);
      await h.show(premium: premium, trackExpiry: true, home: home);
      await h.settle();
      final dot = find.byKey(const ValueKey('yubikey-notice-dot'));
      expect(dot, findsOneWidget);
      store.restoreGate = Completer<void>();
      store.offline = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      h.resume();
      await h.settle(5);
      expect(h.subscription!.check, YubikeyOwnershipCheck.checking);
      expect(dot, findsOneWidget);
      store.restoreGate!.complete();
      await h.settle();
      expect(h.subscription!.check, YubikeyOwnershipCheck.unavailable);
      expect(dot, findsOneWidget);
      if (!home) {
        await h.manage();
        final copy = t.yubikey_lock.expiry;
        expect(find.text(copy.expired_description), findsOneWidget);
        expect(tester.widget<TextButton>(find.widgetWithText(TextButton, copy.pause)).onPressed, isNotNull);
      }
    });
  }

  for (final useCode in [false, true]) {
    testWidgets('PR6-2 r2 a stuck sequence of store checks releases ${useCode ? 'code' : 'key'} pause', (tester) async {
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet);
      final premium = _PendingPremium(initial: const PremiumState(PremiumStatus.expired));
      addTearDown(premium.dispose);
      await h.show(premium: premium);
      await h.manage();
      final copy = t.yubikey_lock.expiry;
      final keys = find.text(t.yubikey_lock.manage.registered_keys);
      final position = tester.getTopLeft(keys);
      await h.confirmExpiryPause(useCode: useCode);
      final first = Completer<void>();
      final later = Completer<void>();
      premium.lookup = first.future;
      try {
        await h.enterPin();
        if (useCode) {
          expect(
            find.descendant(of: find.byType(YubikeyRecoveryEntry), matching: find.byType(InlineLoadingIndicator)),
            findsOneWidget,
          );
        } else {
          expect(find.byKey(const ValueKey('yubikey-pause-progress')), findsOneWidget);
          expect(find.text(copy.expired_description), findsOneWidget);
          expect(tester.getTopLeft(keys), position);
        }

        await tester.pump(const Duration(seconds: 4));
        premium.lookup = later.future;
        first.complete();
        await tester.pump();
        await tester.pump(const Duration(seconds: 5));
        await h.settle(8);
        expect(find.byType(YubikeyRecoveryEntry), findsNothing);
        expect(find.byKey(const ValueKey('yubikey-pause-progress')), findsNothing);
        expect(find.text(copy.pause_unconfirmed), findsOneWidget);
        expect(find.text(copy.expired_description), findsOneWidget);
        expect(tester.getTopLeft(keys), position);
        expect(tester.widget<TextButton>(find.widgetWithText(TextButton, copy.pause)).onPressed, isNotNull);
      } finally {
        premium.lookup = null;
        if (!first.isCompleted) first.complete();
        later.complete();
        await h.settle();
      }
      await h.settle();
      expect((await h.service.read()).isEnabled, isTrue);
      expect(find.text(copy.paused_success), findsNothing);
    });
  }

  for (final useCode in [false, true]) {
    for (final outcome in ['still expired', 'renewed', 'offline']) {
      testWidgets('PR6-2 waits outside the record queue for the store | code $useCode | $outcome', (tester) async {
        final h = _Harness(tester);
        await h.setUp(network: NetworkType.mainnet);
        final premium = _PendingPremium(initial: const PremiumState(PremiumStatus.expired));
        addTearDown(premium.dispose);
        await h.show(premium: premium);
        await h.manage();
        await h.confirmExpiryPause(useCode: useCode);
        final reply = Completer<void>();
        premium.lookup = reply.future;
        await h.enterPin();

        YubikeyLockState? record;
        unawaited(h.service.read().then((state) => record = state));
        await tester.pump();
        expect(record?.isEnabled, isTrue);
        expect(find.byType(CoconutPopup), findsNothing);
        premium.lookup = null;
        if (outcome == 'renewed') premium.emit(const PremiumState(PremiumStatus.active));
        if (outcome == 'offline') {
          reply.completeError(StateError('Store disconnected'));
        } else {
          reply.complete();
        }
        await h.settle();
        expect(find.byType(CoconutPopup), findsNothing);
        expect(find.byType(YubikeyRecoveryEntry), findsNothing);
        final copy = t.yubikey_lock.expiry;
        expect(
          find.text(switch (outcome) {
            'offline' => copy.pause_unconfirmed,
            'renewed' => copy.pause_renewed,
            _ => copy.paused_success,
          }),
          findsOneWidget,
        );
        expect((await h.service.read()).pausedForExpiry, outcome == 'still expired');
      });
    }
  }

  for (final removingPassword in [false, true]) {
    testWidgets('PR6-2 review uses the Coconut popup and keeps Korean words together | erase $removingPassword', (
      tester,
    ) async {
      await tester.runAsync(loadYubikeyRenderFonts);
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet);
      if (removingPassword) {
        await h.seedPause();
        h.wallets.hotWalletWithBalance = true;
      }
      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.expired));
      addTearDown(premium.dispose);
      await h.show(premium: premium);
      final copy = t.yubikey_lock.expiry;
      if (removingPassword) {
        await h.tapPinSwitch();
      } else {
        await h.manage();
        await h.tapText(copy.pause);
        await h.settle();
      }
      final popup = popupWith(removingPassword ? copy.pin_erase_title : copy.pause_title);
      expect(popup, findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      final body = find.descendant(
        of: popup,
        matching: find.byWidgetPredicate((widget) {
          if (widget is! RichText) return false;
          final text = widget.text.toPlainText().replaceAll('\u2060', '');
          return text.contains(removingPassword ? copy.pin_erase_description : copy.pause_description);
        }),
      );
      final paragraph = tester.renderObject<RenderParagraph>(body);
      final text = paragraph.text.toPlainText(includeSemanticsLabels: false);
      for (final word in RegExp(r'\S+').allMatches(text)) {
        if (word.group(0)!.replaceAll('\u2060', '').isEmpty) continue;
        final boxes = paragraph.getBoxesForSelection(TextSelection(baseOffset: word.start, extentOffset: word.end));
        expect(boxes.map((box) => box.top).toSet(), hasLength(1), reason: word.group(0));
      }
      if (removingPassword) {
        await h.tapText(copy.pin_erase_action);
        await h.settle();
        expect(popupWith(t.settings_screen.disable_app_lock_title), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
      }
    });
  }

  for (final removingPassword in [false, true]) {
    testWidgets('PR6-2 review German popup scrolls at 320 dp and 2x | erase $removingPassword', (tester) async {
      await tester.runAsync(loadYubikeyRenderFonts);
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet, locale: AppLocale.de, viewport: const Size(320, 568));
      if (removingPassword) await h.seedPause();
      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.expired));
      addTearDown(premium.dispose);
      await h.show(premium: premium, scale: 2);
      final copy = t.yubikey_lock.expiry;
      if (removingPassword) {
        await h.tapPinSwitch();
      } else {
        await h.manage();
        await h.tapText(copy.pause);
        await h.settle();
        expect(find.text(copy.verify_recovery).hitTestable(), findsOneWidget);
      }
      final popup = popupWith(removingPassword ? copy.pin_erase_title : copy.pause_title);
      expect(popup, findsOneWidget);
      expect(find.descendant(of: popup, matching: find.byType(ScrollEdgeFade)), findsOneWidget);
      final body = find.descendant(of: popup, matching: find.byType(Scrollable));
      final scroll = tester.state<ScrollableState>(body).position;
      expect(scroll.viewportDimension, greaterThan(100));
      expect(scroll.maxScrollExtent, greaterThan(0));
      scroll.jumpTo(scroll.maxScrollExtent);
      await h.settle(4);
      expect(scroll.pixels, scroll.maxScrollExtent);
      for (final label in [
        t.cancel,
        if (removingPassword) copy.pin_erase_action else ...[copy.verify_key, copy.verify_recovery],
      ]) {
        final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
        for (final word in RegExp(r'[^\s\u00ad\u200b\u2060-]+').allMatches(label)) {
          final boxes = paragraph.getBoxesForSelection(TextSelection(baseOffset: word.start, extentOffset: word.end));
          expect(boxes.map((box) => box.top).toSet(), hasLength(1), reason: word.group(0));
        }
      }
    });
  }

  for (final outcome in ['ack lost', 'not written', 'unreadable', 'other toast']) {
    testWidgets('PR6-2 manual resume confirms the saved outcome before announcing | $outcome', (tester) async {
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet, useBiometric: true);
      await h.seedPause();
      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
      addTearDown(premium.dispose);
      await h.show(premium: premium);
      await h.manage();
      final copy = t.yubikey_lock.expiry;
      h.storage.loseWriteReply = outcome != 'other toast';
      h.storage.rejectWrite = outcome == 'not written';
      if (outcome == 'unreadable') h.storage.onWrite = () => h.storage.failReads = true;
      final saving = h.storage.writeStarted = Completer<void>();
      final save = h.storage.writeGate = Completer<void>();
      await h.tapText(copy.resume);
      await h.settle();
      expect(saving.isCompleted, isTrue);
      expect(find.byKey(const ValueKey('yubikey-resume-progress')), findsOneWidget);
      expect(find.text(copy.renewal_description), findsOneWidget);
      if (outcome == 'other toast') {
        CoconutToast.showBottomToast(context: tester.element(find.byType(YubikeyLockScreen)), text: 'Other toast');
        await tester.pump();
      }
      save.complete();
      await h.settle(5);
      expect(find.byKey(const ValueKey('yubikey-resume-progress')), findsNothing);
      expect(find.text(copy.resumed_success), outcome == 'ack lost' ? findsOneWidget : findsNothing);
      switch (outcome) {
        case 'ack lost':
        case 'other toast':
          expect((await h.service.read()).isEnabled, isTrue);
        case 'not written':
          expect((await h.service.read()).pausedForExpiry, isTrue);
        case 'unreadable':
          expect(h.service.snapshot.value.unreadable, isTrue);
          h.storage.failReads = false;
          await h.tapText(t.yubikey_lock.retry);
          await h.settle();
          expect((await h.service.read()).isEnabled, isTrue);
          expect(find.text(copy.resumed_success), findsNothing);
      }
      await h.settle();
    });
  }

  testWidgets('PR6-2 a PIN changed during the fresh resume read cannot restart protection', (tester) async {
    final h = _Harness(tester);
    await h.setUp(network: NetworkType.mainnet, useBiometric: true);
    await h.seedPause();
    final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
    addTearDown(premium.dispose);
    await h.show(premium: premium);
    await h.manage();
    final pinRead = Completer<void>();
    final hold = Completer<void>();
    h.beforePinRead = () async {
      if (h.biometricChecks == 0 || pinRead.isCompleted) return;
      pinRead.complete();
      await hold.future;
    };
    await h.tapText(t.yubikey_lock.expiry.resume);
    await h.settle();
    expect(pinRead.isCompleted, isTrue);
    await h.auth.savePinSet(generateHashString('9876'), 4);
    hold.complete();
    await h.settle();
    expect((await h.service.read()).pausedForExpiry, isTrue);
    expect(find.text(t.yubikey_lock.errors.storage_error), findsOneWidget);
    expect(find.text(t.yubikey_lock.expiry.resumed_success), findsNothing);
  });

  testWidgets('PR6-2 a resume saved while the erase warning is open blocks PIN removal', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    await h.seedPause();
    await h.show();
    await h.tapPinSwitch();
    final copy = t.yubikey_lock.expiry;
    expect(popupWith(copy.pin_erase_title), findsOneWidget);
    expect(
      await h.service.resume(
        YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true),
        mayResume: () => true,
        confirmPinStored: () async => true,
      ),
      isTrue,
    );
    await h.tapText(copy.pin_erase_action);
    await h.settle();
    expect(popupWith(t.yubikey_lock.manage.pin_blocked_title), findsOneWidget);
    expect(find.byType(PinCheckScreen), findsNothing);
    expect(h.pinDeletes, 0);
  });

  for (final outcome in [
    'success',
    'unconfirmed record',
    'PIN delete rejected',
    'balance covered',
    'PIN covered',
    'reset during PIN delete',
  ]) {
    testWidgets('PR6-2 paused PIN removal owns its balance and PIN routes | $outcome', (tester) async {
      final h = _Harness(tester);
      await h.setUp();
      await h.seedPause();
      h.wallets.hotWalletWithBalance = true;
      final enrolled = h.storage.value;
      h.storage.rejectWrite = outcome == 'unconfirmed record';
      h.failPinDelete = outcome == 'PIN delete rejected';
      final deleting = Completer<void>();
      final pinReply = outcome == 'reset during PIN delete' ? Completer<void>() : null;
      h.beforePinDelete = () async {
        expect(h.service.snapshot.value.state!.enabledIntent, isFalse);
        deleting.complete();
        await pinReply?.future;
      };
      await h.show();
      await h.tapPinSwitch();
      expect(popupWith('멈춘 유비키 잠금도 지워져요'), findsOneWidget);
      await h.tapText('비밀번호 없애기');
      await h.settle();
      expect(popupWith(t.settings_screen.disable_app_lock_title), findsOneWidget);
      if (outcome == 'balance covered' || outcome == 'PIN covered') {
        if (outcome == 'PIN covered') {
          await h.tapText(t.settings_screen.disable_app_lock_confirm);
          await h.settle();
          expect(find.byType(PinCheckScreen), findsOneWidget);
        }
        h.background();
        await tester.pump();
        h.resume();
        await h.settle();
        expect(find.byType(PinCheckScreen), findsNothing);
        expect(popupWith(t.settings_screen.disable_app_lock_title), findsNothing);
        expect(h.pinDeletes, 0);
        expect(h.storage.value, enrolled);
        return;
      }
      await h.tapText(t.settings_screen.disable_app_lock_confirm);
      await h.settle();
      await h.enterPin();
      if (pinReply != null) {
        expect(deleting.isCompleted, isTrue);
        var resetFinished = false;
        final reset = h.service.clearForWalletReset().then((_) => resetFinished = true);
        await h.settle();
        expect(resetFinished, isFalse);
        expect(h.storage.calls, isNot(contains('deleteAll')));
        pinReply.complete();
        await reset;
        await h.settle();
        expect(h.pinDeletes, 1);
        expect(h.pinHash, isNull);
        expect(h.storage.value, isNull);
        return;
      }
      final notice = popupWith(t.settings_screen.set_password);
      if (outcome == 'unconfirmed record') {
        expect(tester.widget<CoconutPopup>(notice).description, t.yubikey_lock.errors.storage_error);
        expect(h.pinDeletes, 0);
        expect(h.storage.value, enrolled);
      } else if (outcome == 'PIN delete rejected') {
        expect(tester.widget<CoconutPopup>(notice).description, t.yubikey_lock.expiry.pin_delete_failed);
        expect(h.pinDeletes, 1);
        expect(h.pinHash, isNotNull);
        expect((await h.service.read()).enabledIntent, isFalse);
        await h.tapText(t.confirm);
        await h.settle();
        h.failPinDelete = false;
        await h.tapPinSwitch();
        expect(popupWith('멈춘 유비키 잠금도 지워져요'), findsNothing);
        expect(popupWith(t.settings_screen.disable_app_lock_title), findsOneWidget);
      } else {
        expect(h.pinDeletes, 1);
        expect(h.pinHash, isNull);
        expect((await h.service.read()).enabledIntent, isFalse);
        expect(h.pinSwitchOn, isFalse);
      }
    });
  }

  testWidgets('locking cannot be enabled in regtest without a PIN or while wallets are still loading', (tester) async {
    final h = _Harness(tester);
    await h.setUp(enabled: false, pinSet: false, pinPresent: false);
    h.wallets.walletLoadStateNotifier.value = WalletLoadState.loadingFromDB;
    await h.show();
    await h.manage();
    expect(find.text(t.yubikey_lock.wallets_loading), findsOneWidget);
    expect(find.text('켜기 전에 할 일'), findsNothing);
    final original = h.storage.writes;
    await h.tapLockSwitch();
    await h.settle();
    expect(find.byType(YubikeyEnableScreen), findsNothing);
    expect(h.storage.writes, original);
    await h.auth.savePinSet(generateHashString(_Harness.pin), 4);
    h.wallets.walletLoadStateNotifier.value = WalletLoadState.loadCompleted;
    h.wallets.walletItemListNotifier.value = [_ChecklistWallet(1, '매일 쓰는 지갑', backedUp: false)];
    await h.settle();
    expect(find.text('켜기 전에 할 일'), findsOneWidget);
    await h.tapLockSwitch();
    expect(find.byType(YubikeyEnableScreen), findsNothing);
    h.wallets.walletItemListNotifier.value = [];
    await h.settle();
    await h.tapLockSwitch();
    await h.settle();
    expect(find.byType(YubikeyEnableScreen), findsOneWidget);
  });

  group('M16 enrollment checklist', () {
    const title = '켜기 전에 할 일';
    const reason = '유비키와 복구 코드를 모두 잃으면 초기화해야 해서, 먼저 니모닉을 적어 두는 거예요.';
    const reviewRenders = String.fromEnvironment('YUBIKEY_M16_REVIEW_RENDER_DIR');

    for (final walletCount in [0, 1, 2]) {
      testWidgets('can enroll when all prerequisites are met (wallet case $walletCount)', (tester) async {
        final h = _Harness(tester);
        await h.setUp(enabled: false);
        h.wallets.walletItemListNotifier.value = [
          if (walletCount >= 1) _ChecklistWallet(1, '보기 전용 지갑'),
          if (walletCount >= 2) _ChecklistWallet(2, '백업한 지갑', backedUp: true),
        ];
        await h.show();
        await h.manage();

        expect(find.text(title), findsNothing);
        expect(find.text(reason), findsNothing);
        await h.tapLockSwitch();
        await h.settle();
        expect(find.byType(YubikeyEnableScreen), findsOneWidget);
      });
    }

    testWidgets('opens the selected wallet backup and collapses smoothly after returning', (tester) async {
      final render = reviewRenders.isNotEmpty;
      if (render) await tester.runAsync(loadYubikeyRenderFonts);
      final h = _Harness(tester);
      await h.setUp(enabled: false);
      h.wallets.walletItemListNotifier.value = [
        _ChecklistWallet(1, '저축 지갑', backedUp: true),
        _ChecklistWallet(2, '매일 쓰는 지갑', backedUp: false),
        _ChecklistWallet(3, '보기 전용 지갑'),
      ];
      final secrets = _ChecklistSecrets();
      final saved = HotWalletSecretView.repository;
      HotWalletSecretView.repository = secrets;
      addTearDown(() => HotWalletSecretView.repository = saved);
      await h.show(routes: buildAppRoutes());
      await h.manage();

      final lock = find.byType(YubikeyLockScreen);
      final slot = find.byKey(const ValueKey('yubikey-enrollment-checklist-slot'), skipOffstage: false);
      expect(find.text(title), findsOneWidget);
      expect(find.text(reason), findsOneWidget);
      expect(find.text('저축 지갑'), findsOneWidget);
      expect(find.text('매일 쓰는 지갑'), findsOneWidget);
      expect(find.text('보기 전용 지갑'), findsNothing);
      expect(find.text(t.done), findsOneWidget);
      if (render) await h.paint('backup-frames/00-checklist', reviewRenders, scale: 1);
      await h.tapText(t.done);
      expect(lock, findsOneWidget);
      await h.tapLockSwitch();
      expect(find.byType(YubikeyEnableScreen), findsNothing);
      await h.tapText('백업');
      await h.settle();

      final guide = tester.widget<HotWalletMnemonicBackupGuideScreen>(find.byType(HotWalletMnemonicBackupGuideScreen));
      expect(guide.walletId, 2);
      expect(guide.returnToPreviousOnExit, isTrue);
      expect(guide.mnemonic, isNull);
      if (render) await h.paint('backup-frames/01-guide', reviewRenders, scale: 1);
      final copy = t.wallet_home_screen.hot_wallet_setup;
      await h.tapText(copy.backup_start);
      await h.settle();
      await h.enterPin();
      expect(secrets.reads, ['fixture-wallet-2']);
      expect(find.byType(HotWalletMnemonicBackupScreen), findsOneWidget);
      await h.tapText(copy.mnemonic_warning_confirm);
      await h.settle();
      await h.tapText(copy.backup_check_button);
      await h.settle();

      final check = find.byType(MnemonicBackupConfirmScreen);
      for (var question = 0; question < 3; question++) {
        expect(check, findsOneWidget);
        final position = List.generate(
          12,
          (i) => i + 1,
        ).firstWhere((i) => find.text(copy.backup_question(position: i)).evaluate().isNotEmpty);
        await tester.enterText(
          find.descendant(of: check, matching: find.byType(EditableText)),
          position == 12 ? 'about' : 'abandon',
        );
        await tester.pump();
        await h.tapText(t.complete);
        await h.settle();
      }
      expect(find.byType(MnemonicBackupCompleteScreen), findsOneWidget);
      if (render) await h.paint('backup-frames/02-confirmed', reviewRenders, scale: 1);

      final initialHeight = tester.getSize(slot).height;
      await h.tapText(t.confirm);
      final heights = <double>[];
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (lock.hitTestable().evaluate().isEmpty) continue;
        heights.add(tester.getSize(slot).height);
        if (render) {
          final name = heights.length.toString().padLeft(2, '0');
          await h.paint('backup-frames/return-$name', reviewRenders, scale: 1);
        }
      }
      expect(h.wallets.backupUpdates, [2]);
      expect(lock.hitTestable(), findsOneWidget);
      expect(heights.last, 0);
      expect(heights.any((height) => height > 0 && height < initialHeight), isTrue);
      for (var frame = 1; frame < heights.length; frame++) {
        expect(heights[frame], lessThanOrEqualTo(heights[frame - 1]));
      }
      expect(find.text(title), findsNothing);
      await h.tapLockSwitch();
      await h.settle();
      expect(find.byType(YubikeyEnableScreen), findsOneWidget);
    });

    testWidgets('opens existing PIN setup and returns to the lock screen after saving', (tester) async {
      final h = _Harness(tester);
      await h.setUp(enabled: false, pinSet: false, pinPresent: false);
      h.wallets.walletItemListNotifier.value = [_ChecklistWallet(1, '저축 지갑', backedUp: true)];
      await tester.runAsync(() => AssetLottie(AuthLottiePath.pinLockedSuccess).load());
      await h.show();
      await h.manage();
      expect(find.text(title), findsOneWidget);
      expect(find.text('저축 지갑'), findsOneWidget);
      expect(find.text(t.done), findsOneWidget);
      expect(find.text('비밀번호'), findsOneWidget);
      await h.tapLockSwitch();
      expect(find.byType(YubikeyEnableScreen), findsNothing);
      await h.tapText('설정하기');
      await h.settle();
      expect(find.byType(PinSettingScreen), findsOneWidget);

      for (final digit in '${_Harness.pin}${_Harness.pin}'.split('')) {
        await h.tapText(digit);
      }
      await h.settle(45);
      expect(h.auth.isSetPin, isTrue);
      expect(find.byType(PinSettingScreen), findsNothing);
      expect(find.byType(YubikeyLockScreen).hitTestable(), findsOneWidget);
      expect(find.text(title), findsNothing);
      await h.tapLockSwitch();
      await h.settle();
      expect(find.byType(YubikeyEnableScreen), findsOneWidget);
    });

    for (final afterSheet in [false, true]) {
      testWidgets(
        'M16 review uses the latest PIN read ${afterSheet ? 'after closing setup' : 'before opening setup'}',
        (tester) async {
          if (reviewRenders.isNotEmpty) await tester.runAsync(loadYubikeyRenderFonts);
          final h = _Harness(tester);
          await h.setUp(enabled: false, pinSet: false, pinPresent: false);
          h.wallets.walletItemListNotifier.value = [_ChecklistWallet(1, '저축 지갑', backedUp: false)];
          await h.show(routes: buildAppRoutes());
          await h.manage();

          final copy = t.yubikey_lock.before_enabling;
          final sheet = find.byType(PinSettingScreen);
          bool canTap(String label) {
            final row = find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first;
            return tester.widget<InkWell>(row).onTap != null;
          }

          if (afterSheet) {
            await h.tapText(copy.set_up);
            await h.settle();
            expect(sheet, findsOneWidget);
          }
          final old = Completer<void>();
          final latest = Completer<void>();
          var reads = 0;
          h.beforePinRead =
              () => switch (++reads) {
                1 => old.future,
                2 => latest.future,
                _ => Future<void>.value(),
              };
          try {
            if (afterSheet) {
              h.navigator.currentState!.pop();
              await h.settle();
            } else {
              await h.tapText(copy.set_up);
            }
            expect(reads, 1);
            expect(sheet, findsNothing);

            h.background();
            await tester.pump();
            h.resume();
            await h.settle();
            expect(reads, 2);
            expect(canTap(copy.set_up), isFalse);
            expect(canTap(copy.backup), isFalse);

            latest.complete();
            await h.settle();
            await h.paint(afterSheet ? 'pin-postflight-resumed' : 'pin-preflight-resumed', reviewRenders);
            expect(canTap(copy.set_up), isTrue);
            expect(canTap(copy.backup), isTrue);
            expect(sheet, findsNothing);

            await h.tapText(copy.backup);
            await h.settle();
            expect(find.byType(HotWalletMnemonicBackupGuideScreen), findsOneWidget);
            h.navigator.currentState!.pop();
            await h.settle();
            await h.tapText(copy.set_up);
            await h.settle();
            expect(sheet, findsOneWidget);

            h.failPinRead = true;
            old.complete();
            await h.settle();
            expect(sheet, findsOneWidget);

            h.failPinRead = false;
            h.navigator.currentState!.pop();
            await h.settle();
            expect(sheet, findsNothing);
            expect(canTap(copy.set_up), isTrue);
            expect(canTap(copy.backup), isTrue);
            expect(find.text(t.yubikey_lock.errors.storage_error), findsNothing);
          } finally {
            h.beforePinRead = null;
            h.failPinRead = false;
            if (!old.isCompleted) old.complete();
            if (!latest.isCompleted) latest.complete();
            await h.settle();
          }
        },
      );
    }

    for (final reduceMotion in [false, true]) {
      testWidgets('M16 review shrinks the PIN row while the checklist stays (reduce motion: $reduceMotion)', (
        tester,
      ) async {
        final render = reviewRenders.isNotEmpty && !reduceMotion;
        if (render) await tester.runAsync(loadYubikeyRenderFonts);
        final h = _Harness(tester);
        await h.setUp(enabled: false, pinSet: false, pinPresent: false);
        h.wallets.walletItemListNotifier.value = [_ChecklistWallet(1, '저축 지갑', backedUp: false)];
        await tester.runAsync(() => AssetLottie(AuthLottiePath.pinLockedSuccess).load());
        await h.show(reduceMotion: reduceMotion);
        await h.manage();

        final slot = find.byKey(const ValueKey('yubikey-enrollment-checklist-slot'), skipOffstage: false);
        final lock = find.byType(YubikeyLockScreen).hitTestable();
        final copy = t.yubikey_lock.before_enabling;
        final setUp = find.text(copy.set_up);
        final pinFade = find.ancestor(of: setUp, matching: find.byType(FadeTransition));
        final initialHeight = tester.getSize(slot).height;
        if (render) await h.paint('pin-row-start', reviewRenders);
        await h.tapText(copy.set_up);
        await h.settle();
        expect(find.byType(PinSettingScreen), findsOneWidget);
        for (final digit in '${_Harness.pin}${_Harness.pin}'.split('')) {
          await h.tapText(digit);
        }

        final heights = <double>[];
        var fadesAsItShrinks = false;
        for (var frame = 0; frame < 90; frame++) {
          await tester.pump(const Duration(milliseconds: 50));
          if (lock.evaluate().isEmpty || find.byType(PinSettingScreen).evaluate().isNotEmpty) continue;
          final height = tester.getSize(slot).height;
          if (height < initialHeight) {
            fadesAsItShrinks |= tester.widgetList<FadeTransition>(pinFade).any((fade) {
              final opacity = fade.opacity.value;
              return opacity > 0 && opacity < 1;
            });
          }
          heights.add(height);
          if (render && heights.length <= 10) {
            final name = heights.length.toString().padLeft(2, '0');
            await h.paint('pin-row-frames/$name', reviewRenders, scale: 1);
          }
        }

        expect(heights, isNotEmpty);
        final finalHeight = heights.last;
        expect(finalHeight, greaterThan(0));
        expect(finalHeight, lessThan(initialHeight));
        expect(find.text(copy.backup), findsOneWidget);
        expect(setUp.hitTestable(), findsNothing);
        if (render) await h.paint('pin-row-end', reviewRenders);
        expect(heights.any((height) => height > finalHeight && height < initialHeight), !reduceMotion);
        expect(fadesAsItShrinks, !reduceMotion);
        for (var frame = 1; frame < heights.length; frame++) {
          final step = heights[frame - 1] - heights[frame];
          expect(step, isNonNegative);
          if (!reduceMotion) expect(step, lessThan((initialHeight - finalHeight) / 2));
        }
      });
    }

    for (final width in [375.0, 393.0, 412.0, 430.0]) {
      testWidgets('M16 review keeps the German recovery code on one line at ${width.toInt()} dp and 1×', (
        tester,
      ) async {
        await tester.runAsync(loadYubikeyRenderFonts);
        final h = _Harness(tester);
        await h.setUp(enabled: false, locale: AppLocale.de, viewport: Size(width, 740));
        h.wallets.walletItemListNotifier.value = [_ChecklistWallet(1, 'Ersparnisse', backedUp: false)];
        await h.show();
        await h.manage();

        final reason = t.yubikey_lock.before_enabling.reason;
        await h.scrollTo(reason);
        await h.paint('de-${width.toInt()}-1x-reason', reviewRenders);
        const word = 'Wiederherstellungscode';
        final start = reason.indexOf(word);
        expect(start, isNonNegative);
        final paragraph = tester.renderObject<RenderParagraph>(find.text(reason));
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: start + word.length),
        );
        expect(boxes.map((box) => box.top).toSet(), hasLength(1));
      });
    }

    testWidgets('keeps the PIN storage error and shows setup only after confirming the PIN is absent', (tester) async {
      final h = _Harness(tester);
      await h.setUp(enabled: false, pinSet: false, pinPresent: false);
      h.failPinRead = true;
      await h.show();
      await h.manage();
      expect(find.text(t.yubikey_lock.errors.storage_error), findsOneWidget);
      expect(find.text(title), findsNothing);
      expect(find.byType(PinSettingScreen), findsNothing);

      h.failPinRead = false;
      await h.tapText(t.yubikey_lock.retry);
      await h.settle();
      expect(find.text(title), findsOneWidget);
      expect(find.text('설정하기'), findsOneWidget);
      expect(find.text(t.yubikey_lock.errors.storage_error), findsNothing);
    });

    testWidgets('refreshes absent PIN and wallet rows after returning from the background', (tester) async {
      final h = _Harness(tester);
      await h.setUp(enabled: false);
      h.wallets.walletItemListNotifier.value = [_ChecklistWallet(1, '저축 지갑', backedUp: false)];
      await h.show(routes: buildAppRoutes());
      await h.manage();
      await h.tapText('백업');
      await h.settle();
      h.background();
      h.pinHash = null;
      h.wallets.walletItemListNotifier.value = [_ChecklistWallet(1, '저축 지갑', backedUp: true)];
      h.resume();
      await h.settle();
      h.navigator.currentState!.pop();
      await h.settle();

      expect(find.text(title), findsOneWidget);
      expect(find.text('백업'), findsNothing);
      expect(find.text(t.done), findsOneWidget);
      expect(find.text('설정하기'), findsOneWidget);
      await h.tapLockSwitch();
      expect(find.byType(YubikeyEnableScreen), findsNothing);
      expect(h.service.snapshot.value.state?.isEnabled, isFalse);
    });
  });

  testWidgets('an unreadable lock shows retry and renders the confirmed state on recovery', (tester) async {
    final h = _Harness(tester);
    await h.setUp();
    h.storage.failReads = true;
    await expectLater(h.service.read(), throwsA(anything));
    await h.show();
    await h.manage();
    expect(find.text(t.yubikey_lock.errors.storage_error), findsOneWidget);
    expect(find.byType(CoconutSwitch), findsNothing);
    h.storage.failReads = false;
    await h.tapText(t.yubikey_lock.retry);
    await h.settle();
    expect(find.text(t.yubikey_lock.manage.registered_keys), findsOneWidget);
  });

  for (final action in ['add', 'replace']) {
    for (final background in [false, true]) {
      testWidgets('$action ignores late biometrics after ${background ? 'backgrounding' : 'unrelated navigation'}', (
        tester,
      ) async {
        final h = _Harness(tester);
        await h.setUp(useBiometric: true);
        h.biometricReply = Completer<bool>();
        final writes = h.storage.writes;
        await h.show();
        final copy = t.yubikey_lock.manage;
        await h.manage();
        if (action == 'add') {
          await h.tapText(copy.add_key);
          await h.settle();
          await h.tapText(t.yubikey_lock.start);
        } else {
          await h.tapText(copy.replace_code);
          await h.settle();
          await h.tapText(copy.replace_action);
        }
        await h.settle();
        if (background) {
          h.background();
          await tester.pump();
          h.resume();
        } else {
          unawaited(
            h.navigator.currentState!.push<void>(
              MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Other route'))),
            ),
          );
          await h.settle();
        }
        h.biometricReply!.complete(true);
        await h.settle();
        expect(find.byType(YubikeyRecoveryCodeScreen), findsNothing);
        expect(find.text(copy.add_connect), findsNothing);
        expect(h.pinDeletes, 0);
        expect(h.storage.writes, writes);
      });
    }
  }

  for (final background in [false, true]) {
    testWidgets('Enrollment stays blocked throughout legacy removal | background $background', (tester) async {
      final h = _Harness(tester);
      await h.setUp(enabled: false, useBiometric: true);
      final reply = h.biometricReply = Completer<bool>();
      await h.show();
      await h.tapPinSwitch();
      expect(h.biometricChecks, 1);
      if (background) {
        h.background();
        await tester.pump();
        h.resume();
      } else {
        unawaited(
          h.navigator.currentState!.push<void>(
            MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Other route'))),
          ),
        );
      }
      await h.settle();
      final enrolled = await h.service.enable(
        registration: const YubikeyRegisterRequest(ios: testAlerts),
        requirements: () => (subscriptionIsActive: true, hasPin: h.pinHash != null, allHotWalletsBackedUp: true),
        isCurrent: () => true,
        authenticateLocal: () async => true,
        reenterCode: (draft) async => draft.display,
      );
      expect(enrolled, isFalse);
      expect(h.native.calls.where((call) => call.method == 'register'), isEmpty);
      reply.complete(true);
      await h.settle();
      expect(h.pinDeletes, 1);
      expect(h.pinHash, isNull);
      expect((await h.service.read()).isEnabled, isFalse);
      expect(popupWith(t.yubikey_lock.manage.pin_blocked_title), findsNothing);
      if (!background) {
        expect(find.text('Other route'), findsOneWidget);
      }
    });
  }

  for (final error in [YubikeyError.cancelled, YubikeyError.noMatchingCredential, YubikeyError.timeout]) {
    testWidgets('management key error ${error.name} is shown at most once and retains all data', (tester) async {
      final h = _Harness(tester);
      await h.setUp();
      h.native.error = PlatformException(code: error.code);
      final before = h.storage.value;
      final copy = t.yubikey_lock.manage;
      await h.show();
      await h.manage();
      await h.tapLockSwitch();
      await h.settle();
      await h.tapText(copy.disable_action);
      await h.settle();
      expect(find.byType(CoconutPopup), error == YubikeyError.cancelled ? findsNothing : findsOneWidget);
      expect(h.storage.value, before);
    });
  }

  testWidgets('lost-key retry display follows the same deadline after a wall-clock change and re-entry', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.setUp();
    await h.show();
    await h.lost(startup: false);
    final wrong = '${h.code[0] == 'A' ? 'B' : 'A'}${h.code.substring(1)}';
    for (var fails = 1; fails < 5; fails++) {
      await h.submit(wrong);
      expect(find.text(t.yubikey_lock.manage.recover_incorrect(count: 5 - fails)), findsOneWidget);
    }
    await tester.enterText(find.byType(EditableText), wrong);
    await tester.pump();
    await h.tapText(_Harness.turnOff);
    await h.settle(10);
    final before = await h.service.recoveryStatus();
    expect(before.failures, 5);
    expect(before.wait.inSeconds, inInclusiveRange(28, 29));
    h.wallTime = h.wallTime.add(const Duration(days: 3));
    h.navigator.currentState!.pop();
    await h.settle(5);
    await h.scrollTo(t.yubikey_lock.manage.lost_all_keys);
    await h.tapText(t.yubikey_lock.manage.lost_all_keys);
    await h.settle(5);
    final after = await h.service.recoveryStatus();
    expect(after.wait < before.wait, isTrue);
    expect(after.wait.inSeconds, inInclusiveRange(26, 29));
    final seconds = (after.wait.inMicroseconds / Duration.microsecondsPerSecond).ceil();
    expect(find.text(t.yubikey_lock.manage.recover_wait(time: '0:$seconds')), findsOneWidget);
    expect(tester.widget<EditableText>(find.byType(EditableText)).readOnly, isTrue);
    h.wallTime = h.wallTime.subtract(const Duration(days: 6));
    await tester.pump(after.wait + const Duration(milliseconds: 300));
    await h.settle(5);
    expect((await h.service.recoveryStatus()).wait, Duration.zero);
    await h.submit();
    h.navigator.currentState!.pop(); // Cancel the PIN sheet.
    await h.settle();
    expect((await h.service.recoveryStatus()).failures, 5);
    await h.submit(); // The previous cancellation released the gate.
    await h.enterPin();
    expect((await h.service.read()).isEnabled, isFalse);
    await h.settle(40);
  });

  testWidgets('a duplicate new key returns to the original-key step before another registration', (tester) async {
    final h = _Harness(tester);
    await h.setUp(useBiometric: true);
    await h.show();
    await h.manage();
    final copy = t.yubikey_lock.manage;
    final before = h.storage.value;
    await h.tapText(copy.add_key);
    await h.settle();
    await h.tapText(t.yubikey_lock.start);
    await h.settle();
    await h.tapText(copy.add_connect_action);
    await h.settle();
    expect(
      tester.widget<CoconutPopup>(find.byType(CoconutPopup)).description,
      t.yubikey_lock.errors.already_registered,
    );
    expect(h.storage.value, before);
    await h.tapText(t.OK);
    await h.settle();
    expect(find.text(copy.add_verify), findsOneWidget);
    await h.tapText(t.yubikey_lock.start);
    await h.settle();
    h.native.id[0] = 23;
    await h.tapText(copy.add_connect_action);
    await h.settle();
    expect((await h.service.read()).credentials, hasLength(2));
    expect(h.native.calls.where((call) => call.method == 'authenticate'), hasLength(2));
    await h.settle(40);
  });

  testWidgets('an unrelated route interrupts new-key registration even if it leaves before the native reply', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.setUp(useBiometric: true);
    final before = h.storage.value;
    await h.show();
    await h.manage();
    final copy = t.yubikey_lock.manage;
    await h.tapText(copy.add_key);
    await h.settle();
    await h.tapText(t.yubikey_lock.start);
    await h.settle();
    h.native.id[0] = 31;
    final held = h.native.hold = Completer<void>();
    h.native.deliverLateReply = true;
    await h.tapText(copy.add_connect_action);
    await h.settle();
    expect(h.native.calls.where((call) => call.method == 'register'), hasLength(2));
    unawaited(
      h.navigator.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Other route'))),
      ),
    );
    await h.settle();
    h.navigator.currentState!.pop();
    await h.settle();
    held.complete();
    await h.settle();
    expect(h.storage.value, before);
    expect(find.text(copy.add_verify), findsOneWidget);
  });

  testWidgets('code replacement keeps its draft through its own native share and commits under its code route', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.setUp(useBiometric: true);
    final before = (await h.service.read()).recovery!.hash;
    final root = (await tester.runAsync(() => Directory.systemTemp.createTemp('coconut-pr6-share-')))!;
    addTearDown(() => root.delete(recursive: true));
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => root.path);
    final arrived = Completer<void>.sync();
    final shareReply = Completer<String>.sync();
    messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/share'), (_) async {
      arrived.complete();
      return shareReply.future;
    });
    final left = Completer<bool>.sync();
    messenger.setMockMethodCallHandler(const MethodChannel('onl.coconut.wallet/yubikey/recovery-share'), (call) async {
      return call.method == 'didLeave' ? left.future : true;
    });

    await h.show();
    await h.manage();
    final copy = t.yubikey_lock.manage;
    await h.tapText(copy.replace_code);
    await h.settle();
    await h.tapText(copy.replace_action);
    await h.settle();
    final route = find.byType(YubikeyRecoveryCodeScreen);
    final draft = tester.widget<YubikeyRecoveryCodeScreen>(route).draft.display;
    final download = find.ancestor(
      of: find.text(t.yubikey_lock.recovery.download),
      matching: find.byType(BottomActionButton),
    );
    final onTap = tester.widget<BottomActionButton>(download.first).onTap;
    Future<void>? done;
    await tester.runAsync(() async {
      done = Function.apply(onTap, []) as Future<void>?;
    });
    await tester.pump();
    await tester.runAsync(() => arrived.future.timeout(const Duration(seconds: 10)));
    final writes = h.storage.writes;
    h.background();
    await tester.pump();
    expect(find.byType(CoconutLogoIcon), findsOneWidget);
    shareReply.complete('');
    h.resume();
    left.complete(false);
    await tester.runAsync(() async {
      await done?.timeout(const Duration(seconds: 10));
    });
    await h.settle();
    expect(h.storage.writes, writes);
    expect(tester.widget<YubikeyRecoveryCodeScreen>(route).draft.display == draft, isTrue);
    await h.tapText(t.yubikey_lock.recovery.written_down);
    await h.settle();
    await tester.enterText(find.byType(EditableText), draft);
    await tester.pump();
    await h.tapText(t.confirm);
    await h.settle();
    expect(find.text(copy.replaced), findsOneWidget);
    expect((await h.service.read()).recovery!.hash, isNot(before));
    await h.tapText(t.confirm);
    await h.settle();
    expect(find.byType(YubikeyLockScreen), findsOneWidget);
    expect(find.byType(YubikeyRecoveryCodeScreen), findsNothing);
  });

  for (final locale in AppLocale.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('320 dp management and recovery work for ${locale.languageCode} at $scale×', (tester) async {
        await tester.runAsync(loadYubikeyRenderFonts);
        final h = _Harness(tester);
        await h.setUp(locale: locale, viewport: const Size(320, 740));
        await h.show(scale: scale, reduceMotion: true);
        await h.manage();
        await h.scrollTo(t.yubikey_lock.manage.lost_all_keys);
        await h.tapText(t.yubikey_lock.manage.lost_all_keys);
        await h.settle();
        final input = find.byType(EditableText);
        await tester.ensureVisible(input);
        await tester.pump();
        expect(input.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  const expiryDestination = String.fromEnvironment('YUBIKEY_PR62_RENDER_DIR');
  if (expiryDestination.isNotEmpty) {
    testWidgets('PR6-2 render home, settings, expiry and renewal notices', (tester) async {
      await tester.runAsync(loadYubikeyRenderFonts);
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet);
      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.expired));
      addTearDown(premium.dispose);
      await h.show(premium: premium, trackExpiry: true, home: true);
      await h.settle();
      await h.paint('home-expiry-dot', expiryDestination);
      await tester.tap(find.byKey(const Key('home-settings-button')));
      await h.settle();
      await h.paint('settings-expiry-dot', expiryDestination);
      await h.manage();
      await h.paint('lock-expiry', expiryDestination);
      h.navigator.currentState!.pop();
      await h.settle();
      await h.seedPause();
      await h.settle();
      await h.paint('settings-paused-unsubscribed', expiryDestination);
      premium.emit(const PremiumState(PremiumStatus.active));
      await h.settle();
      await h.paint('settings-paused-renewed', expiryDestination);
      await h.tapPinSwitch();
      await h.paint('pin-erase', expiryDestination);
    });

    testWidgets('PR6-2 render the German pause confirmation at 320 dp and 2x text', (tester) async {
      await tester.runAsync(loadYubikeyRenderFonts);
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet, locale: AppLocale.de, viewport: const Size(320, 780));
      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.expired));
      addTearDown(premium.dispose);
      await h.show(premium: premium, scale: 2);
      await h.manage();
      await h.paint('lock-expiry-de-320-2x', expiryDestination);
      await h.tapText(t.yubikey_lock.expiry.pause);
      tester.view.physicalSize = const Size(320, 568);
      await h.settle();
      await h.paint('pause-confirm-de-320-2x', expiryDestination);
    });

    testWidgets('PR6-2 render expiry foreground re-check strip', (tester) async {
      await tester.runAsync(loadYubikeyRenderFonts);
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet);
      final store = _PauseStore();
      final premium = await _withExpiredStore(h, store);
      await h.show(premium: premium, trackExpiry: true);
      await h.manage();
      final keys = find.text(t.yubikey_lock.manage.registered_keys);
      final position = tester.getTopLeft(keys);
      Future<void> capture(String name) async {
        expect(find.text(t.yubikey_lock.expiry.expired_description), findsOneWidget);
        expect(tester.getTopLeft(keys), position);
        await h.paint('foreground-recheck/$name', expiryDestination, scale: 1);
      }

      await capture('0000');
      store.restoreGate = Completer<void>();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      h.resume();
      await tester.pump(const Duration(milliseconds: 400));
      for (final time in ['0400', '0800', '1200']) {
        expect(h.subscription!.check, YubikeyOwnershipCheck.checking);
        await capture(time);
        if (time != '1200') await tester.pump(const Duration(milliseconds: 400));
      }
      store.restoreGate!.complete();
      await h.settle();
      expect(h.subscription!.check, YubikeyOwnershipCheck.confirmed);
      await capture('3200');
    });

    for (final action in ['pause', 'resume', 'recover-paused']) {
      testWidgets('PR6-2 render $action motion', (tester) async {
        await tester.runAsync(loadYubikeyRenderFonts);
        final h = _Harness(tester);
        await h.setUp(network: NetworkType.mainnet);
        final pausing = action == 'pause';
        final recovering = action == 'recover-paused';
        if (!pausing) await h.seedPause();
        final premium = _PendingPremium(initial: PremiumState(pausing ? PremiumStatus.expired : PremiumStatus.active));
        addTearDown(premium.dispose);
        await h.show(premium: premium, trackExpiry: true);
        await h.manage();
        var frame = 0;
        Future<void> paintFrames(int count) async {
          for (var i = 0; i < count; i++) {
            await tester.pump(const Duration(milliseconds: 50));
            await h.paint('frames/$action/${(frame++).toString().padLeft(4, '0')}', expiryDestination, scale: 1);
          }
        }

        final copy = t.yubikey_lock.expiry;
        await paintFrames(6);
        if (recovering) {
          await h.scrollTo(t.yubikey_lock.manage.lost_all_keys);
          await h.tapText(t.yubikey_lock.manage.lost_all_keys);
          await paintFrames(10);
          await tester.enterText(find.byType(EditableText), h.code);
          await tester.pump();
          await paintFrames(7);
          await h.tapText(t.yubikey_lock.manage.recover_action);
        } else {
          if (pausing) {
            await h.tapText(copy.pause);
            await paintFrames(22);
          }
          h.native.hold = Completer<void>();
          await h.tapText(pausing ? copy.verify_key : copy.resume);
          await paintFrames(22);
          h.native.hold!.complete();
        }
        await paintFrames(22);
        final storeReply = pausing ? Completer<void>() : null;
        if (storeReply != null) {
          premium.lookup = storeReply.future;
        }
        for (final digit in _Harness.pin.split('')) {
          await h.tapText(digit);
          await paintFrames(2);
        }
        if (storeReply != null) {
          await paintFrames(12);
          final lastReply = Completer<void>();
          final spinner = find.byKey(const ValueKey('yubikey-pause-progress'));
          final element = tester.element(spinner);
          premium.lookup = lastReply.future;
          premium.emit(const PremiumState(PremiumStatus.active));
          storeReply.complete();
          await paintFrames(12);
          expect(tester.element(spinner), same(element));
          expect(_painted(spinner), isTrue);
          premium.lookup = null;
          premium.emit(const PremiumState(PremiumStatus.expired));
          lastReply.complete();
        }
        await paintFrames(80);
        expect(tester.takeException(), isNull);
      });
    }
  }

  const destination = String.fromEnvironment('YUBIKEY_PR6_RENDER_DIR');
  if (destination.isNotEmpty) {
    testWidgets('PR6 PNG settings rows and lock screens', (tester) async {
      await tester.runAsync(loadYubikeyRenderFonts);
      final h = _Harness(tester);
      await h.setUp(enabled: false, network: NetworkType.mainnet);
      final premium = FakeEntitlementService();
      addTearDown(premium.dispose);
      await h.show(premium: premium);
      for (final status in [PremiumStatus.verifying, PremiumStatus.none, PremiumStatus.expired, PremiumStatus.active]) {
        premium.emit(PremiumState(status));
        await h.settle(5);
        await h.paint('row-off-${status.name}', destination);
      }
      await h.manage();
      await h.paint('lock-off', destination);
    });

    testWidgets('PR6 PNG enabled, five keys, paused and unreadable', (tester) async {
      await tester.runAsync(loadYubikeyRenderFonts);
      final h = _Harness(tester);
      await h.setUp(network: NetworkType.mainnet);
      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
      addTearDown(premium.dispose);
      await h.show(premium: premium);
      await h.settle(5);
      await h.paint('row-on-subscribed', destination);
      for (final status in [PremiumStatus.expired, PremiumStatus.verifying]) {
        premium.emit(PremiumState(status));
        await h.settle(5);
        await h.paint('row-on-${status.name}', destination);
      }
      premium.emit(const PremiumState(PremiumStatus.active));
      await h.settle(5);
      await h.manage();
      await h.paint('lock-on', destination);
      await h.seedKeys(5);
      await h.settle(5);
      await h.paint('lock-five-keys', destination);
      h.navigator.currentState!.pop();
      await h.settle(5);
      await h.service.pauseForExpiry(
        YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true),
        isStillExpired: () => true,
      );
      premium.emit(const PremiumState(PremiumStatus.expired));
      await h.settle(5);
      await h.paint('row-paused', destination);
      h.storage.failReads = true;
      await expectLater(h.service.read(), throwsA(anything));
      await h.settle(5);
      await h.paint('row-unreadable', destination);
      await h.manage();
      await h.paint('lock-unreadable', destination);
    });

    testWidgets('PR6 PNG light, 320 dp German and double text', (tester) async {
      await tester.runAsync(loadYubikeyRenderFonts);
      final h = _Harness(tester);
      await h.setUp(locale: AppLocale.de, viewport: const Size(320, 740));
      await h.show(theme: CoconutThemeVariant.light, scale: 2);
      await h.settle(5);
      await h.paint('row-on-de-light-320-2x', destination);
      await h.manage();
      await h.paint('lock-on-de-light-320-2x', destination);
      await h.scrollTo(t.yubikey_lock.manage.lost_all_keys);
      await h.tapText(t.yubikey_lock.manage.lost_all_keys);
      await h.settle(5);
      await h.paint('recovery-de-light-320-2x', destination);
      await tester.ensureVisible(find.byType(EditableText));
      await h.settle(5);
      await h.paint('recovery-de-light-320-2x-input', destination);
    });

    for (final action in ['disable', 'remove-key', 'add-key', 'replace-code', 'recover-start', 'recover-settings']) {
      testWidgets('PR6 GIF $action', (tester) async {
        await tester.runAsync(loadYubikeyRenderFonts);
        final h = _Harness(tester);
        final isStartup = action == 'recover-start';
        final isRecovery = isStartup || action == 'recover-settings';
        await h.setUp();
        final copy = t.yubikey_lock.manage;
        if (action == 'remove-key') await h.seedKeys(2);
        if (isStartup) h.native.hold = Completer<void>();
        await h.show(startup: isStartup);
        var index = 0;
        Future<void> frames(int count) async {
          for (var i = 0; i < count; i++) {
            await tester.pump(const Duration(milliseconds: 60));
            final name = (index++).toString().padLeft(4, '0');
            await h.paint('frames/$action/$name', destination, scale: 1);
          }
        }

        if (isStartup) {
          await frames(9);
          tester.widget<YubikeyConnectSheet>(find.byType(YubikeyConnectSheet)).onCancel();
          await frames(10);
          await h.tapText(copy.lost_key);
        } else {
          await h.manage();
          await frames(3);
          if (action == 'disable') {
            await h.tapLockSwitch();
          } else if (action == 'remove-key') {
            final keyRow = find.ancestor(
              of: find.textContaining(t.yubikey_lock.key_name(number: 2)),
              matching: find.byType(Row),
            );
            await tester.tap(find.descendant(of: keyRow, matching: find.text(copy.remove_action)).hitTestable());
            await tester.pump();
          } else if (isRecovery) {
            await h.scrollTo(copy.lost_all_keys);
            await h.tapText(copy.lost_all_keys);
          } else {
            await h.tapText(action == 'add-key' ? copy.add_key : copy.replace_code);
          }
        }
        await frames(action == 'add-key' ? 15 : 8);

        if (isRecovery) {
          final wrong = '${h.code[0] == 'A' ? 'B' : 'A'}${h.code.substring(1)}';
          await tester.enterText(find.byType(EditableText), wrong);
          await tester.pump();
          await h.tapText(copy.recover_action);
          await frames(10);
          await tester.enterText(find.byType(EditableText), h.code);
          await tester.pump();
          await frames(4);
          await h.tapText(copy.recover_action);
        } else {
          final label = switch (action) {
            'disable' => copy.disable_action,
            'remove-key' => copy.remove_action,
            'add-key' => t.yubikey_lock.start,
            _ => copy.replace_action,
          };
          final held = h.native.hold = Completer<void>();
          await h.tapText(label);
          await frames(12);
          held.complete();
        }
        await frames(18);
        for (final digit in _Harness.pin.split('')) {
          await h.tapText(digit);
          await frames(1);
        }
        await frames(action == 'replace-code' ? 38 : 17);

        if (action == 'add-key') {
          h.native.id[0] = 19;
          final held = h.native.hold = Completer<void>();
          await h.tapText(copy.add_connect_action);
          await frames(10);
          held.complete();
          await frames(23);
          expect((await h.service.read()).credentials, hasLength(2));
        } else if (action == 'replace-code') {
          final draft = tester.widget<YubikeyRecoveryReveal>(find.byType(YubikeyRecoveryReveal)).groups.join('-');
          await h.tapText(t.yubikey_lock.recovery.written_down);
          await frames(8);
          await tester.enterText(find.byType(EditableText), draft);
          await tester.pump();
          final write = h.storage.writeGate = Completer<void>();
          await h.tapText(t.confirm);
          await frames(10);
          write.complete();
          await frames(32);
          expect(find.text(copy.replaced), findsOneWidget);
          await h.tapText(t.confirm);
          await frames(7);
          expect(find.byType(YubikeyLockScreen), findsOneWidget);
        } else if (isStartup) {
          expect(popupWith(copy.disabled), findsOneWidget);
        } else if (action == 'remove-key') {
          expect((await h.service.read()).credentials, hasLength(1));
        } else {
          expect((await h.service.read()).isEnabled, isFalse);
        }
        await h.settle(40);
      });
    }
  }
}
