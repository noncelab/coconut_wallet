import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/analytics/analytics_event_names.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/node/node_provider_state.dart';
import 'package:coconut_wallet/model/safety/safety_check.dart';
import 'package:coconut_wallet/model/safety/safety_incident.dart';
import 'package:coconut_wallet/model/safety/safety_inputs.dart';
import 'package:coconut_wallet/model/safety/safety_state.dart';
import 'package:coconut_wallet/model/safety/wallet_health_report.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/multisig_signer.dart';
import 'package:coconut_wallet/model/wallet/multisig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/wallet_lifecycle_event.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/providers/safety_provider.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/premium/iap_entitlement_service.dart';
import 'package:coconut_wallet/services/security/yubikey_expiry_notice.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/services/security/yubikey_subscription.dart';
import 'package:coconut_wallet/repository/shared_preference/safety_store.dart';
import 'package:coconut_wallet/services/safety/safety_assist.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:coconut_wallet/services/safety/wallet_verification.dart';
import 'package:coconut_wallet/services/safety/safety_inputs_collector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coconut_wallet/screens/safety/safety_alerts_screen.dart';
import 'package:coconut_wallet/screens/safety/security_guide_screen.dart';

import '../fixtures/yubikey/yubikey_fakes.dart';
import '../repository/realm/test_realm_manager.dart';
import '../services/safety/safety_fakes.dart';
import '../screens/safety/safety_test_harness.dart' as guide;

/// 구성이 온전한 2-of-2 다중서명 지갑
MultisigWalletItem _multisig({int id = 1}) {
  final keys = [
    for (final byte in [1, 2])
      KeyStore.fromSeed(Seed.fromEntropy(Uint8List.fromList(List.filled(16, byte))), AddressType.p2wsh),
  ];
  return MultisigWalletItem(
    id: id,
    name: 'Multi',
    colorIndex: 0,
    iconIndex: 0,
    descriptor: MultisignatureVault.fromKeyStoreList(keys, 2).descriptor,
    signers: [MultisigSigner(), MultisigSigner()],
    requiredSignatureCount: 2,
  );
}

class _Provider extends SafetyProvider {
  _Provider({
    required super.walletProvider,
    required super.nodeProvider,
    required super.authProvider,
    required super.connectivityProvider,
    required super.realmManager,
    required super.analytics,
    required super.store,
    required super.now,
    super.checkAppUpdate,
    super.probeServerCert,
    super.yubikeyLock,
    super.yubikeySubscription,
    super.logPremiumIncidentMode,
  });
  int vibrations = 0;
  bool isDisposed = false;
  @override
  void vibrateForIncident() => vibrations++;
  @override
  void dispose() {
    isDisposed = true;
    super.dispose();
  }
}

class _ObservedPremium extends FakeEntitlementService implements StoreOwnershipObservationSource {
  _ObservedPremium({this.lastConfirmedStatus});

  final PremiumStatus? lastConfirmedStatus;
  final _starts = StreamController<Future<void>>.broadcast();
  Completer<void>? _lookup;

  void beginLookup(PremiumStatus status) {
    final lookup = _lookup = Completer<void>();
    _starts.add(lookup.future);
    emit(PremiumState(status));
  }

  void finishLookup({bool offline = false}) {
    final lookup = _lookup!;
    _lookup = null;
    if (offline) {
      lookup.completeError(StateError('Store is offline'));
    } else {
      lookup.complete();
    }
  }

  @override
  StoreOwnershipObservation observeStoreOwnership() => (
    starts: _starts.stream,
    pending: () => _lookup?.future,
    refresh: () => _lookup?.future ?? restore(),
    storeState: () => state.value,
    lastConfirmedStatus: lastConfirmedStatus,
  );

  @override
  void dispose() {
    unawaited(_starts.close());
    super.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TestRealmManager realm;
  late SafetyWalletsFake wallets;
  late SafetyNodeFake node;
  late SafetyAuthFake auth;
  late SafetyConnectivityFake connectivity;
  late SafetyStoreFake store;
  late SafetyAnalyticsFake analytics;
  late _Provider provider;
  setUp(() {
    NetworkType.setNetworkType(NetworkType.testnet);
    realm = TestRealmManager();
    wallets = SafetyWalletsFake([safetyWallet()]);
    node = SafetyNodeFake();
    auth = SafetyAuthFake();
    connectivity = SafetyConnectivityFake();
    store = SafetyStoreFake();
    analytics = SafetyAnalyticsFake();
  });
  tearDown(() {
    if (!provider.isDisposed) provider.dispose();
    wallets.dispose();
    node.dispose();
    auth.dispose();
    connectivity.dispose();
    realm.dispose();
  });
  void create(
    WidgetTester tester, {
    bool checksThrow = false,
    Future<ServerCertObservation?> Function(NodeProvider)? probe,
    Future<AppUpdateStatus> Function()? update,
    SafetyStore? safetyStore,
    ValueListenable<YubikeyLockSnapshot>? yubikeyLock,
    YubikeySubscription? yubikeySubscription,
    bool logPremiumIncidentMode = true,
  }) {
    provider = _Provider(
      walletProvider: wallets,
      nodeProvider: node,
      authProvider: auth,
      connectivityProvider: connectivity,
      realmManager: realm,
      analytics: analytics,
      logPremiumIncidentMode: logPremiumIncidentMode,
      store: safetyStore ?? store,
      yubikeyLock: yubikeyLock,
      yubikeySubscription: yubikeySubscription,
      now: () => tester.binding.clock.now(),
      checkAppUpdate:
          update ??
          () async {
            if (checksThrow) throw StateError('offline');
            return AppUpdateStatus.upToDate;
          },
      probeServerCert:
          probe ??
          (_) async {
            if (checksThrow) throw StateError('offline');
            return const ServerCertObservation(applicable: false, caValid: false);
          },
    );
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  SafetyIncident incident(String txid) => SafetyIncident(walletId: 1, txid: txid, detectedAt: DateTime(2026));

  void useBackedUpHotWallet() {
    wallets.walletItemListNotifier.value = [safetyWallet(hot: true, backedUp: true)];
    wallets.balances[1] = Balance(100000, 0);
    wallets.records[1] = [safetyTx('received', type: TransactionType.received, height: 80)];
  }

  testWidgets('YubiKey enable and disable each collect once on regtest without Premium', (tester) async {
    NetworkType.setNetworkType(NetworkType.regtest);
    FakeYubikeyNative().install();
    useBackedUpHotWallet();
    final premium = FakeEntitlementService();
    addTearDown(premium.dispose);
    final storage = FakeLockStorage();
    final lock = (await testLock(storage, enabled: false)).service;
    create(tester, yubikeyLock: lock.snapshot);
    await settle(tester);
    final initialCollections = wallets.collections;
    final scores = <int?>[];
    provider.addListener(() => scores.add(provider.report?.score));
    expect(premium.state.value.status, PremiumStatus.none);
    expect(provider.report!.score, 98);

    String? recoveryCode;
    expect(
      await lock.enable(
        registration: const YubikeyRegisterRequest(ios: testAlerts),
        requirements:
            () => (subscriptionIsActive: yubikeySubscriptionOk(premium), hasPin: true, allHotWalletsBackedUp: true),
        isCurrent: () => true,
        authenticateLocal: () async => true,
        reenterCode: (draft) async => recoveryCode = draft.display,
      ),
      isTrue,
    );
    await settle(tester);
    expect(wallets.collections - initialCollections, 1);
    expect(scores, [100]);

    await lock.read();
    await settle(tester);
    expect(wallets.collections - initialCollections, 1);
    expect(
      await lock.disable(
        YubikeyLockConfirmation.recovery(
          code: recoveryCode!,
          authenticateLocal: () async => true,
          isCurrent: () => true,
        ),
      ),
      isTrue,
    );
    await settle(tester);
    expect(wallets.collections - initialCollections, 2);
    expect(scores, [100, 98]);
  });

  testWidgets('YubiKey restart and failed reads use only the last confirmed lock bit', (tester) async {
    FakeYubikeyNative().install();
    useBackedUpHotWallet();
    final storage = FakeLockStorage();
    await testLock(storage);
    final lock = (await testLock(storage, enabled: false)).service;
    create(tester, yubikeyLock: lock.snapshot);

    storage.failReads = true;
    await expectLater(lock.read(), throwsA(isA<YubikeyStorageException>()));
    await settle(tester);
    expect(provider.report!.score, 98);

    storage.failReads = false;
    final confirmed = await lock.read();
    await settle(tester);
    expect(provider.report!.score, 100);
    final collections = wallets.collections;

    storage.failReads = true;
    await expectLater(lock.read(), throwsA(isA<YubikeyStorageException>()));
    await settle(tester);
    expect(provider.report!.score, 100);
    expect(wallets.collections, collections);

    // A normal wallet-health refresh during the failure still uses the confirmed bit.
    await provider.refresh();
    expect(provider.report!.score, 100);
    expect(wallets.collections, collections + 1);

    storage.failReads = false;
    storage.value = jsonEncode(confirmed.updated().toJson());
    await lock.read();
    await settle(tester);
    expect(provider.report!.score, 100);
    expect(wallets.collections, collections + 1);

    provider.dispose();
    create(tester, yubikeyLock: lock.snapshot);
    await settle(tester);
    expect(provider.report!.score, 100);
  });

  testWidgets('M15 mainnet score follows only confirmed expiry and renewal with the lock still on', (tester) async {
    NetworkType.setNetworkType(NetworkType.mainnet);
    SharedPreferences.setMockInitialValues({});
    await SharedPrefsRepository().init();
    FakeYubikeyNative().install();
    useBackedUpHotWallet();
    final storage = FakeLockStorage();
    final lock = (await testLock(storage)).service;
    final writes = storage.writes;
    final premium = _ObservedPremium();
    addTearDown(premium.dispose);
    final subscription = YubikeySubscription(premium);
    addTearDown(subscription.dispose);
    final notice = YubikeyExpiryNotice(snapshot: lock.snapshot, subscription: subscription);
    addTearDown(notice.dispose);
    create(tester, yubikeyLock: lock.snapshot, yubikeySubscription: subscription);

    void expectScore(int score, int bonus) => expect(
      (provider.report!.score, provider.report!.yubikeyBonus, provider.report!.yubikeyBonusBlockedByExpiry),
      (score, bonus, bonus == 0),
    );

    premium.beginLookup(PremiumStatus.active);
    await settle(tester);
    premium.finishLookup();
    await settle(tester);
    expect(subscription.confirmsRenewal, isTrue);
    expectScore(100, 2);
    final activeCollections = wallets.collections;

    premium.beginLookup(PremiumStatus.expired);
    await settle(tester);
    expect(subscription.check, YubikeyOwnershipCheck.checking);
    expect(notice.banner, isNull);
    expectScore(100, 2);
    expect(wallets.collections, activeCollections);
    premium.finishLookup();
    await settle(tester);
    expect(subscription.confirmsExpiry, isTrue);
    expect(notice.banner, YubikeyExpiryBanner.expired);
    expectScore(98, 0);
    expect(wallets.collections, activeCollections + 1);
    final expiredCollections = wallets.collections;

    premium.beginLookup(PremiumStatus.verifying);
    await settle(tester);
    expectScore(98, 0);
    premium.finishLookup(offline: true);
    await settle(tester);
    expect(subscription.check, YubikeyOwnershipCheck.unavailable);
    expect(notice.banner, YubikeyExpiryBanner.expired);
    expectScore(98, 0);

    premium.beginLookup(PremiumStatus.verifying);
    await settle(tester);
    premium.finishLookup();
    await settle(tester);
    expect(subscription.confirmsExpiry, isFalse);
    expect(subscription.confirmsRenewal, isFalse);
    expectScore(98, 0);

    premium.beginLookup(PremiumStatus.pending);
    await settle(tester);
    premium.finishLookup();
    await settle(tester);
    expect(subscription.check, YubikeyOwnershipCheck.confirmed);
    expect(subscription.confirmsExpiry, isFalse);
    expect(subscription.confirmsRenewal, isFalse);
    expect(notice.banner, YubikeyExpiryBanner.expired);
    expectScore(98, 0);
    expect(wallets.collections, expiredCollections);

    premium.beginLookup(PremiumStatus.active);
    await settle(tester);
    expectScore(98, 0);
    expect(wallets.collections, expiredCollections);
    premium.finishLookup();
    await settle(tester);
    expect(subscription.confirmsRenewal, isTrue);
    expectScore(100, 2);
    expect(wallets.collections, expiredCollections + 1);
    final renewedCollections = wallets.collections;

    premium.beginLookup(PremiumStatus.verifying);
    await settle(tester);
    expectScore(100, 2);
    premium.finishLookup(offline: true);
    await settle(tester);
    expectScore(100, 2);
    expect(wallets.collections, renewedCollections);
    expect(premium.restoreCount, 0);
    expect(storage.writes, writes);
    expect(lock.snapshot.value.state?.isEnabled, isTrue);
  });

  testWidgets('M15 publishes 98 on startup with cached expiry while offline', (tester) async {
    NetworkType.setNetworkType(NetworkType.mainnet);
    SharedPreferences.setMockInitialValues({});
    await SharedPrefsRepository().init();
    FakeYubikeyNative().install();
    useBackedUpHotWallet();
    final lock = (await testLock(FakeLockStorage())).service;
    final premium = _ObservedPremium(lastConfirmedStatus: PremiumStatus.expired);
    addTearDown(premium.dispose);
    premium.beginLookup(PremiumStatus.verifying);
    final subscription = YubikeySubscription(premium);
    addTearDown(subscription.dispose);
    final notice = YubikeyExpiryNotice(snapshot: lock.snapshot, subscription: subscription);
    addTearDown(notice.dispose);
    create(tester, yubikeyLock: lock.snapshot, yubikeySubscription: subscription);
    final scores = <int>{};
    provider.addListener(() {
      final score = provider.report?.score;
      if (score != null) scores.add(score);
    });

    await settle(tester);
    expect(subscription.check, YubikeyOwnershipCheck.checking);
    expect(provider.report!.score, 98);
    expect(notice.banner, YubikeyExpiryBanner.expired);

    premium.finishLookup(offline: true);
    await settle(tester);
    expect(provider.report!.score, 98);
    expect(notice.banner, YubikeyExpiryBanner.expired);
    expect(scores, {98});
  });

  testWidgets('M15 regtest keeps the lock bonus without an active subscription', (tester) async {
    NetworkType.setNetworkType(NetworkType.regtest);
    FakeYubikeyNative().install();
    useBackedUpHotWallet();
    final lock = (await testLock(FakeLockStorage())).service;
    final premium = FakeEntitlementService();
    addTearDown(premium.dispose);
    final subscription = YubikeySubscription(premium);
    addTearDown(subscription.dispose);
    create(tester, yubikeyLock: lock.snapshot, yubikeySubscription: subscription);
    await settle(tester);
    final collections = wallets.collections;
    for (final status in [PremiumStatus.none, PremiumStatus.expired, PremiumStatus.verifying]) {
      premium.emit(PremiumState(status));
      await settle(tester);
      expect(subscription.confirmsExpiry, isFalse);
      expect((provider.report!.score, provider.report!.yubikeyBonus), (100, 2));
      expect(wallets.collections, collections);
    }
    expect(premium.restoreCount, 0);
  });

  testWidgets('M10 renewing a paused lock does not restore the bonus until manual resume', (tester) async {
    final network = NetworkType.currentNetworkType;
    NetworkType.setNetworkType(NetworkType.mainnet);
    addTearDown(() => NetworkType.setNetworkType(network));
    SharedPreferences.setMockInitialValues({});
    await SharedPrefsRepository().init();
    FakeYubikeyNative().install();
    useBackedUpHotWallet();
    final fixture = await testLock(FakeLockStorage());
    final lock = fixture.service;
    final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
    addTearDown(premium.dispose);
    final subscription = YubikeySubscription(premium);
    addTearDown(subscription.dispose);
    final notice = YubikeyExpiryNotice(snapshot: lock.snapshot, subscription: subscription);
    addTearDown(notice.dispose);
    create(tester, yubikeyLock: lock.snapshot, yubikeySubscription: subscription);
    await settle(tester);
    expect(provider.report!.score, 100);
    expect(notice.banner, isNull);
    final expiredCollections = wallets.collections;
    premium.emit(const PremiumState(PremiumStatus.expired));
    await settle(tester);
    expect(notice.banner, YubikeyExpiryBanner.expired);
    expect(wallets.collections, expiredCollections + 1);
    expect(provider.report!.score, 98);

    expect(
      await lock.pauseForExpiry(
        YubikeyLockConfirmation.recovery(
          code: fixture.code,
          authenticateLocal: () async => true,
          isCurrent: () => true,
        ),
        isStillExpired: () => subscription.confirmsExpiry,
      ),
      isTrue,
    );
    await settle(tester);
    expect(provider.report!.score, 98);
    expect(provider.report!.yubikeyBonusBlockedByExpiry, isFalse);
    final pausedCollections = wallets.collections;
    premium.emit(const PremiumState(PremiumStatus.active));
    await settle(tester);
    expect(notice.banner, YubikeyExpiryBanner.renewal);
    expect(wallets.collections, pausedCollections);
    expect(provider.report!.score, 98);
    expect(
      await lock.resume(
        YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true),
        mayResume: () => premium.state.value.isActive,
        confirmPinStored: () async => true,
      ),
      isTrue,
    );
    await settle(tester);
    expect(wallets.collections, pausedCollections + 1);
    expect(provider.report!.score, 100);
  });

  testWidgets('M02: guide resume reloads an incident response persisted after the last safety refresh', (tester) async {
    guide.usePhoneSize(tester);
    store.state = SafetyState(incidents: [incident('attack').respond(IncidentResponseMode.premium).withGuideStep(2)]);
    create(tester);
    await settle(tester);
    await tester.pumpWidget(guide.safetyTestApp(guide.origin(), safety: provider, wallets: wallets));
    await store.update((s) => s.copyWith(incidents: [s.incidents.single.withResponseTxid('response')]));
    expect(provider.state.incidents.single.responseTxid, isNull);
    unawaited(SecurityGuide.resume(guide.originContext(tester), '1:attack'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-guide-submitted')), findsOneWidget);
    expect(provider.state.incidents.single.guideStep, 3);
    expect(provider.state.incidents.single.responseTxid, 'response');
  });

  testWidgets('unknown external checks recover once on completed sync without querying on every burst', (tester) async {
    var updates = 0;
    var probes = 0;
    create(
      tester,
      update: () async => ++updates == 1 ? AppUpdateStatus.unknown : AppUpdateStatus.available,
      probe:
          (_) async =>
              ++probes == 1
                  ? const ServerCertObservation(applicable: true, pinned: 'pin', caValid: false)
                  : const ServerCertObservation(applicable: true, pinned: 'pin', actual: 'pin', caValid: true),
    );
    await settle(tester);
    expect(provider.report!.notIncluded.where((r) => r.outcome == SafetyOutcome.unknown), hasLength(2));
    for (var i = 0; i < 10; i++) {
      node.sync.add(NodeSyncState.completed);
    }
    await settle(tester);
    expect(updates, 2);
    expect(probes, 2);
    expect(provider.report!.notIncluded.where((r) => r.outcome == SafetyOutcome.unknown), isEmpty);
    expect(provider.report!.reviewItems.any((r) => r.id == SafetyCheckId.appUpdate), isTrue);
    node.sync.add(NodeSyncState.completed);
    await settle(tester);
    expect(updates, 2);
  });

  testWidgets('permanent lookup failure is bounded until reconnect, while manual check still retries', (tester) async {
    var updates = 0;
    create(
      tester,
      update: () async {
        updates++;
        return AppUpdateStatus.unknown;
      },
    );
    await settle(tester);
    for (var i = 0; i < 5; i++) {
      node.sync.add(NodeSyncState.completed);
      await settle(tester);
    }
    expect(updates, 2);
    connectivity.connected = false;
    connectivity.notifyListeners();
    connectivity.connected = true;
    connectivity.notifyListeners();
    node.sync.add(NodeSyncState.completed);
    await settle(tester);
    expect(updates, 3);
    final check = provider.checkAgain();
    await tester.pump(const Duration(milliseconds: 1200));
    await check;
    expect(updates, 4);
  });

  testWidgets('completed sync deduplicates pending external lookups and ignores late results after dispose', (
    tester,
  ) async {
    final pending = Completer<AppUpdateStatus>();
    var updates = 0;
    create(
      tester,
      update: () {
        updates++;
        return pending.future;
      },
    );
    for (var i = 0; i < 10; i++) {
      node.sync.add(NodeSyncState.completed);
    }
    await settle(tester);
    expect(updates, 1);
    provider.dispose();
    pending.complete(AppUpdateStatus.available);
    await settle(tester);
    expect(updates, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sync completion during a failed lookup queues one retry after the result arrives', (tester) async {
    final pending = Completer<AppUpdateStatus>();
    var updates = 0;
    create(tester, update: () => ++updates == 1 ? pending.future : Future.value(AppUpdateStatus.upToDate));
    node.sync.add(NodeSyncState.completed);
    await settle(tester);
    expect(updates, 1);
    pending.complete(AppUpdateStatus.unknown);
    await settle(tester);
    expect(updates, 2);
    expect(provider.report!.notIncluded.any((r) => r.id == SafetyCheckId.appUpdate), isFalse);
  });

  testWidgets('certificate-only failure retries after reconnect without replacing a later successful observation', (
    tester,
  ) async {
    var probes = 0;
    create(
      tester,
      probe:
          (_) async =>
              ++probes == 1
                  ? const ServerCertObservation(applicable: true, pinned: 'pin', caValid: false)
                  : const ServerCertObservation(applicable: true, pinned: 'pin', actual: 'pin', caValid: true),
    );
    await settle(tester);
    node.connected = false;
    node.notifyListeners();
    node.connected = true;
    node.notifyListeners();
    await settle(tester);
    expect(probes, 2);
    expect(provider.report!.allGoodItems.any((r) => r.id == SafetyCheckId.serverCert), isTrue);
    node.sync.add(NodeSyncState.completed);
    await settle(tester);
    expect(probes, 2);
  });

  testWidgets('debounce coalesces bursts and identical reports do not notify', (tester) async {
    create(tester);
    await settle(tester);
    var notifications = 0;
    provider.addListener(() => notifications++);
    final before = wallets.collections;
    wallets.notifyListeners();
    auth.notifyListeners();
    connectivity.notifyListeners();
    await tester.pump(const Duration(milliseconds: 399));
    expect(wallets.collections, before);
    await tester.pump(const Duration(milliseconds: 1));
    expect(wallets.collections, before + 1);
    expect(notifications, 0);
  });
  testWidgets('does not evaluate until wallets load', (tester) async {
    wallets.walletLoadStateNotifier.value = WalletLoadState.loadingFromDB;
    create(tester);
    await settle(tester);
    expect(provider.report, isNull);
    expect(wallets.collections, 0);
    expect(store.writes, 0);
    wallets.walletLoadStateNotifier.value = WalletLoadState.loadCompleted;
    await settle(tester);
    expect(provider.report, isNotNull);
  });
  testWidgets('height zero never establishes baseline or successful sync', (tester) async {
    node.height = 0;
    create(tester);
    node.sync.add(NodeSyncState.completed);
    await settle(tester);
    expect(store.state.baselines, isEmpty);
    expect(store.state.lastSuccessfulSyncAt, isNull);
  });
  testWidgets('completed first sync waits for a positive block height without losing its timestamp', (tester) async {
    node.height = 0;
    create(tester);
    final completedAt = tester.binding.clock.now();
    node.sync.add(NodeSyncState.completed);
    await settle(tester);
    expect(store.state.lastSuccessfulSyncAt, isNull);
    await provider.refresh();
    expect(store.state.lastSuccessfulSyncAt, isNull);
    node.height = 100;
    node.currentBlockNotifier.value = BlockTimestamp(100, completedAt);
    await settle(tester);
    expect(store.state.baselines.keys, [1]);
    expect(store.state.lastSuccessfulSyncAt, completedAt);
  });
  for (final change in ['server', 'connection', 'internet', 'sync session']) {
    testWidgets('pending sync completion is invalidated by a $change change', (tester) async {
      node.height = 0;
      create(tester);
      node.sync.add(NodeSyncState.completed);
      await settle(tester);
      switch (change) {
        case 'server':
          node.host = 'new.invalid';
          node.notifyListeners();
        case 'connection':
          node.connected = false;
          node.notifyListeners();
          node.connected = true;
        case 'internet':
          connectivity.connected = false;
          connectivity.notifyListeners();
          connectivity.connected = true;
        case 'sync session':
          node.sync.add(NodeSyncState.syncing);
          await tester.pump();
      }
      node.height = 100;
      node.currentBlockNotifier.value = BlockTimestamp(100, DateTime(2026));
      await settle(tester);
      expect(store.state.lastSuccessfulSyncAt, isNull);
      node.sync.add(NodeSyncState.completed);
      await settle(tester);
      expect(store.state.lastSuccessfulSyncAt, isNotNull);
    });
  }
  testWidgets('offline initial completed is not a successful sync', (tester) async {
    node.connected = false;
    create(tester);
    node.sync.add(NodeSyncState.completed);
    await settle(tester);
    expect(store.state.baselines, isEmpty);
    expect(store.state.lastSuccessfulSyncAt, isNull);
    node.connected = true;
    node.notifyListeners();
    await settle(tester);
    expect(store.state.lastSuccessfulSyncAt, isNull);
    node.sync.add(NodeSyncState.completed);
    await settle(tester);
    expect(store.state.baselines.keys, [1]);
    expect(store.state.lastSuccessfulSyncAt, isNotNull);
  });
  testWidgets('connected initial completed without registration is not successful', (tester) async {
    node.state = NodeProviderState.initial();
    create(tester);
    node.sync.add(NodeSyncState.completed);
    await settle(tester);
    expect(store.state.baselines, isEmpty);
    expect(store.state.lastSuccessfulSyncAt, isNull);
  });
  testWidgets('new critical incident vibrates once and persistence survives reevaluation', (tester) async {
    create(tester);
    await settle(tester);
    wallets.records[1] = [safetyTx('outgoing')];
    await provider.refresh();
    expect(provider.vibrations, 1);
    expect(store.state.incidents.single.txid, 'outgoing');
    expect(provider.hasUnreadAlerts, isTrue);
    await provider.refresh();
    await provider.refresh();
    expect(provider.vibrations, 1);
    await provider.markAlertsRead();
    expect(provider.hasUnreadAlerts, isFalse);
    expect(store.state.readItemIds, contains('incident:1:outgoing'));
  });
  // M08: 사용자가 기다리지 않는 감지 결과는 기기가 저장을 거절해도 숨기지 않는다(위급 알림이 뜬다).
  // 메모리에 남았다가 다음에 쓰기가 되면 함께 저장된다. 진짜 저장소(SafetyStore → shared_preferences → 기기 저장소)로 본다
  testWidgets('M08 a detected incident still alerts when the device rejects the write, and is saved later', (
    tester,
  ) async {
    final disk = SafetyDiskFake();
    addTearDown(SafetyStore.resetForTest);
    create(tester, safetyStore: await disk.open());
    await settle(tester);
    disk.accept = false;
    wallets.records[1] = [safetyTx('outgoing')];
    await provider.refresh();
    expect(provider.report!.criticalIncidents.single.txid, 'outgoing');
    expect(provider.vibrations, 1);
    expect(disk.durable.incidents, isEmpty);
    disk.accept = true;
    await provider.markAlertsRead();
    expect(disk.durable.incidents.single.txid, 'outgoing');
  });
  // M08: 기기 저장이 답하지 않아도(느린 기기) 새 위급 경고는 늦지 않는다. 감지 결과는 메모리에 먼저 들어가고 저장은 뒤에서 기다린다
  testWidgets('M08 a stalled device write never delays a new alert', (tester) async {
    final disk = SafetyDiskFake();
    addTearDown(SafetyStore.resetForTest);
    create(tester, safetyStore: await disk.open());
    await settle(tester);
    disk.hold = Completer<void>().future;
    wallets.records[1] = [safetyTx('outgoing')];
    unawaited(provider.refresh());
    await tester.pump();
    expect(provider.report!.criticalIncidents.map((i) => i.txid), ['outgoing']);
    expect(provider.vibrations, 1);
  });
  // M08 B4: 사용 주의 저장이 3초 상한을 넘겨 실패로 알린 뒤 늦게 성공하면 저장소의 확인된 상태로 맞춘다(목적지 목록도 따라온다).
  // 늦게 실패하면 아무것도 바뀌지 않는다. 어느 쪽이든 화면(provider)·저장소·디스크가 같은 값을 본다
  for (final lateSuccess in [true, false]) {
    testWidgets(
      'M08 a caution save that ${lateSuccess ? 'succeeds' : 'fails'} after the 3 s cap leaves provider, store and disk agreeing',
      (tester) async {
        final disk = SafetyDiskFake();
        addTearDown(SafetyStore.resetForTest);
        final real = await disk.open();
        create(tester, safetyStore: real);
        await settle(tester);
        final reply = Completer<void>();
        disk
          ..accept = lateSuccess
          ..hold = reply.future;
        Object? failure;
        unawaited(
          provider.setCaution(1, true).catchError((Object e) {
            failure = e;
          }),
        );
        await tester.pump(const Duration(seconds: 3));
        await tester.pump();
        expect(failure, isA<SafetyStoreWriteException>());
        expect(provider.isCaution(1), isFalse);
        disk.hold = null;
        reply.complete();
        await tester.pump();
        expect(provider.isCaution(1), lateSuccess);
        expect(real.load().cautionWalletIds.contains(1), lateSuccess);
        expect(disk.durable.cautionWalletIds.contains(1), lateSuccess);
        expect(SafetyAssist.unsafeWalletIds(provider.state, wallets.walletItemList).contains(1), lateSuccess);
      },
    );
  }
  testWidgets('previously persisted incidents do not vibrate again at startup', (tester) async {
    store.state = SafetyState(incidents: [incident('known')]);
    wallets.records[1] = [safetyTx('known')];
    create(tester);
    await settle(tester);
    expect(provider.vibrations, 0);
  });
  testWidgets('recognize persists state and exclusion txid', (tester) async {
    store.state = SafetyState(incidents: [incident('known')]);
    wallets.records[1] = [safetyTx('known')];
    create(tester);
    await settle(tester);
    await provider.recognizeIncident('1:known');
    expect(store.state.incidents.single.state, IncidentState.recognized);
    expect(store.state.recognizedTxids, {'known'});
    expect(provider.incidentFor(1, 'known')!.isOpen, isFalse);
    expect(provider.incidentFor(1, 'missing'), isNull);
  });
  // M05: 인지함으로 닫은 사건의 거래 상태는 리포트에 없다. 그 상태만 바뀌어도 한 번 알려야 열린 화면이 따라온다
  testWidgets('a closed incident whose transaction confirms notifies once though the report is unchanged', (
    tester,
  ) async {
    store.state = SafetyState(incidents: [incident('known')]);
    wallets.records[1] = [safetyTx('known')];
    create(tester);
    await settle(tester);
    await provider.recognizeIncident('1:known');
    final report = provider.report;
    var notifications = 0;
    provider.addListener(() => notifications++);
    wallets.records[1] = [safetyTx('known', height: 900)];
    await provider.refresh();
    expect(provider.incidentFor(1, 'known')!.txState, IncidentTxState.confirmed);
    expect(provider.report, report);
    expect(notifications, 1);
    await provider.refresh();
    expect(notifications, 1);
  });
  testWidgets('an open alerts screen moves a closed incident from pending to confirmed', (tester) async {
    guide.usePhoneSize(tester);
    store.state = SafetyState(incidents: [incident('known')]);
    wallets.records[1] = [safetyTx('known')];
    create(tester);
    await settle(tester);
    await provider.recognizeIncident('1:known');
    await tester.pumpWidget(guide.safetyTestApp(const SafetyAlertsScreen(), safety: provider, wallets: wallets));
    await tester.pumpAndSettle();
    final txStates = t.wallet_health.incident.tx_state;
    expect(guide.findTextContaining(txStates.unconfirmed), findsOneWidget);
    wallets.records[1] = [safetyTx('known', height: 900)];
    await provider.refresh();
    await tester.pump();
    expect(guide.findTextContaining(txStates.unconfirmed), findsNothing);
    expect(guide.findTextContaining(txStates.confirmed), findsOneWidget);
  });
  // 사용자 저장(홈 안내 닫기)과 닫힌 사건의 거래 상태 갱신이 같은 refresh에 함께 들어가도 같은 최종 상태로 두 번 알리지 않는다
  testWidgets('a user save that lands with a closed incident tx update notifies once', (tester) async {
    store.state = SafetyState(incidents: [incident('known')]);
    wallets.records[1] = [safetyTx('known')];
    create(tester);
    await settle(tester);
    await provider.recognizeIncident('1:known');
    final report = provider.report;
    var notifications = 0;
    provider.addListener(() => notifications++);
    wallets.records[1] = [safetyTx('known', height: 900)];
    await provider.dismissHomeHint();
    expect(provider.state.hintDismissed, isTrue);
    expect(provider.incidentFor(1, 'known')!.txState, IncidentTxState.confirmed);
    expect(provider.report, report);
    expect(notifications, 1);
  });
  // 지갑 삭제 정리도 같다: 그 refresh가 닫힌 사건 갱신으로 이미 알렸으면 정리 뒤에 다시 알리지 않는다
  testWidgets('removing a wallet while a closed incident tx updates notifies once', (tester) async {
    wallets.walletItemListNotifier.value = [safetyWallet(hot: true), safetyWallet(id: 2)];
    store.state = SafetyState(incidents: [incident('known')]);
    wallets.records[1] = [safetyTx('known')];
    create(tester);
    await settle(tester);
    await provider.recognizeIncident('1:known');
    await provider.setCaution(2, true);
    final report = provider.report;
    var notifications = 0;
    provider.addListener(() => notifications++);
    wallets.records[1] = [safetyTx('known', height: 900)];
    wallets.events.add(const WalletRemoved(2));
    await tester.pump();
    await settle(tester);
    expect(store.removed, [2]);
    expect(provider.isCaution(2), isFalse);
    expect(provider.incidentFor(1, 'known')!.txState, IncidentTxState.confirmed);
    expect(provider.report, report);
    expect(notifications, 1);
  });
  testWidgets('recognizing a shared transaction closes every open incident across wallets', (tester) async {
    wallets.walletItemListNotifier.value = [safetyWallet(hot: true), safetyWallet(id: 2)];
    store.state = SafetyState(
      incidents: [
        incident('shared'),
        SafetyIncident(walletId: 2, txid: 'shared', detectedAt: DateTime(2026)).respond(IncidentResponseMode.free),
      ],
    );
    wallets.records[1] = [safetyTx('shared')];
    wallets.records[2] = [safetyTx('shared')];
    create(tester);
    await settle(tester);
    await provider.recognizeIncident('1:shared');
    expect(store.state.incidents.map((i) => i.state), everyElement(IncidentState.recognized));
    expect(store.state.incidents.map((i) => i.resolvedAt).toSet().length, 1);
    expect(store.state.recognizedTxids, {'shared'});
  });
  testWidgets('completing a shared transaction stays per incident and recognition preserves closed incidents', (
    tester,
  ) async {
    wallets.walletItemListNotifier.value = [safetyWallet(hot: true), safetyWallet(id: 2)];
    store.state = SafetyState(
      incidents: [
        incident('shared').respond(IncidentResponseMode.free),
        SafetyIncident(walletId: 2, txid: 'shared', detectedAt: DateTime(2026)),
      ],
    );
    wallets.records[1] = [safetyTx('shared')];
    wallets.records[2] = [safetyTx('shared')];
    create(tester);
    await settle(tester);
    await provider.completeIncident('1:shared');
    expect(provider.incidentFor(1, 'shared')!.state, IncidentState.completed);
    expect(provider.incidentFor(2, 'shared')!.isOpen, isTrue);
    await provider.recognizeIncident('2:shared');
    expect(provider.incidentFor(1, 'shared')!.state, IncidentState.completed);
    expect(provider.incidentFor(2, 'shared')!.state, IncidentState.recognized);
  });
  testWidgets('baseline pending review can be acknowledged without inventing an incident', (tester) async {
    wallets.records[1] = [safetyTx('baseline')];
    create(tester);
    await settle(tester);
    expect(provider.state.incidents, isEmpty);
    expect(provider.report!.reviewItems.any((item) => item.id == SafetyCheckId.pendingOutgoingAtBaseline), isTrue);
    await provider.recognizeIncident('1:baseline');
    expect(store.state.recognizedTxids, {'baseline'});
    expect(provider.report!.reviewItems.any((item) => item.id == SafetyCheckId.pendingOutgoingAtBaseline), isFalse);
    await expectLater(provider.recognizeIncident('1:unknown'), throwsStateError);
  });
  testWidgets('a self transfer after the baseline is neither an incident nor a review item', (tester) async {
    create(tester);
    await settle(tester);
    wallets.records[1] = [safetyTx('self', type: TransactionType.self)];
    await provider.refresh();
    expect(store.state.incidents, isEmpty);
    expect(provider.report!.reviewItems.any((item) => item.id == SafetyCheckId.unexpectedSelfTransfer), isFalse);
    expect(provider.vibrations, 0);
  });
  testWidgets('app-created transaction recorded for another wallet is excluded', (tester) async {
    create(tester);
    await settle(tester);
    // 앱 생성 기록은 모든 지갑 공용(어느 지갑에서 만들었든 같은 txid면 조용)
    store.state = store.state.copyWith(appTxidPrefixes: {SafetyState.txidPrefix('shared')});
    wallets.records[1] = [safetyTx('shared')];
    await provider.refresh();
    expect(store.state.incidents, isEmpty);
    expect(provider.vibrations, 0);
  });
  testWidgets('baseline pending outgoing can start one persisted incident response', (tester) async {
    wallets.records[1] = [safetyTx('baseline')];
    create(tester);
    await settle(tester);
    await provider.markIncidentUnrecognized('1:baseline', IncidentResponseMode.free);
    expect(store.state.incidents.single.txid, 'baseline');
    expect(store.state.incidents.single.state, IncidentState.responding);
    expect(analytics.events.single.name, AnalyticsEventNames.incidentResponseStarted);
    await expectLater(provider.markIncidentUnrecognized('1:unknown', IncidentResponseMode.free), throwsStateError);
    expect(store.state.incidents.length, 1);
    expect(analytics.events.length, 1);
  });
  for (final alias in ['01:baseline', '+1:baseline']) {
    testWidgets('baseline incident actions reject noncanonical id $alias', (tester) async {
      wallets.records[1] = [safetyTx('baseline')];
      create(tester);
      await settle(tester);
      final before = store.state;
      await expectLater(provider.recognizeIncident(alias), throwsStateError);
      await expectLater(provider.markIncidentUnrecognized(alias, IncidentResponseMode.free), throwsStateError);
      expect(store.state, before);
      expect(analytics.events, isEmpty);
      await provider.markIncidentUnrecognized('1:baseline', IncidentResponseMode.free);
      expect(store.state.incidents.single.id, '1:baseline');
    });
  }
  testWidgets('mode switch preserves guide progress and does not start another response', (tester) async {
    store.state = SafetyState(incidents: [incident('known')]);
    wallets.records[1] = [safetyTx('known')];
    create(tester);
    await settle(tester);
    await provider.markIncidentUnrecognized('1:known', IncidentResponseMode.free);
    await provider.setIncidentGuideStep('1:known', 2, assistStartedAt: DateTime(2026));
    await provider.markIncidentUnrecognized('1:known', IncidentResponseMode.premium);
    expect(store.state.incidents.single.guideStep, 2);
    expect(store.state.incidents.single.assistStartedAt, DateTime(2026));
    expect(analytics.events.length, 1);
    await provider.completeIncident('1:known');
    expect(analytics.events.last.parameters, {'response_mode': 'premium'});
  });
  testWidgets('failed probe keeps the last certificate observation for the same server', (tester) async {
    store.state = SafetyState(
      serverCert: ServerCertRecord(
        host: node.host,
        port: node.port,
        fingerprint: 'AA:BB',
        caValid: false,
        observedAt: DateTime(2026),
      ),
    );
    create(tester, probe: (_) async => const ServerCertObservation(applicable: true, caValid: false));
    await settle(tester);
    expect(
      provider.report!.reviewItems.any(
        (item) => item.id == SafetyCheckId.serverCert && item.severity == SafetySeverity.critical,
      ),
      isTrue,
    );
  });
  testWidgets('changing servers while probing discards the old result and checks the new server', (tester) async {
    final first = Completer<ServerCertObservation?>();
    var probes = 0;
    create(
      tester,
      probe: (_) {
        probes++;
        return probes == 1
            ? first.future
            : Future.value(const ServerCertObservation(applicable: true, actual: 'new', pinned: 'new', caValid: true));
      },
    );
    node.host = 'new.invalid';
    node.notifyListeners();
    first.complete(const ServerCertObservation(applicable: true, actual: 'old', caValid: false));
    await settle(tester);
    expect(probes, 2);
    expect(store.state.serverCert!.host, 'new.invalid');
    expect(store.state.serverCert!.fingerprint, 'new');
  });
  test('owned TLS probe closes stalled transports on server switch and provider disposal', () async {
    final firstPeer = await SafetySilentTlsPeer.start();
    final secondPeer = await SafetySilentTlsPeer.start();
    addTearDown(firstPeer.close);
    addTearDown(secondPeer.close);
    node.host = '127.0.0.1';
    node.port = firstPeer.port;
    provider = _Provider(
      walletProvider: wallets,
      nodeProvider: node,
      authProvider: auth,
      connectivityProvider: connectivity,
      realmManager: realm,
      analytics: analytics,
      store: store,
      now: DateTime.now,
      checkAppUpdate: () async => AppUpdateStatus.upToDate,
    );
    await firstPeer.accepted.future.timeout(const Duration(seconds: 2));
    node.port = secondPeer.port;
    node.notifyListeners();
    await firstPeer.disconnected.future.timeout(const Duration(seconds: 1));
    await secondPeer.accepted.future.timeout(const Duration(seconds: 2));
    provider.dispose();
    await secondPeer.disconnected.future.timeout(const Duration(seconds: 1));
    expect(store.state.serverCert, isNull);
    expect(node.pinnedCertFingerprint, 'pin');
  });
  for (final mode in IncidentResponseMode.values) {
    testWidgets('response, guide step and completion persist and log only mode (${mode.name})', (tester) async {
      store.state = SafetyState(incidents: [incident('known')]);
      wallets.records[1] = [safetyTx('known')];
      create(tester);
      await settle(tester);
      await provider.markIncidentUnrecognized('1:known', mode);
      final started = DateTime(2026, 3);
      await provider.setIncidentGuideStep('1:known', 2, assistStartedAt: started);
      expect(store.state.incidents.single.guideStep, 2);
      expect(store.state.incidents.single.assistStartedAt, started);
      await provider.completeIncident('1:known');
      expect(store.state.incidents.single.state, IncidentState.completed);
      expect(store.state.incidents.single.responseMode, mode);
      expect(analytics.events.map((event) => event.name), [
        AnalyticsEventNames.incidentResponseStarted,
        AnalyticsEventNames.incidentResponseCompleted,
      ]);
      expect(analytics.events.map((event) => event.parameters), everyElement({'response_mode': mode.name}));
      await expectLater(provider.completeIncident('1:known'), throwsStateError);
      expect(analytics.events.length, 2);
    });
  }
  testWidgets('M14 learning incident analytics retains the assist mode locally without paid attribution', (
    tester,
  ) async {
    store.state = SafetyState(incidents: [incident('known')]);
    wallets.records[1] = [safetyTx('known')];
    create(tester, logPremiumIncidentMode: false);
    await settle(tester);
    await provider.markIncidentUnrecognized('1:known', IncidentResponseMode.premium);
    await provider.completeIncident('1:known');
    expect(store.state.incidents.single.responseMode, IncidentResponseMode.premium);
    expect(analytics.events.map((event) => event.name), [
      AnalyticsEventNames.incidentResponseStarted,
      AnalyticsEventNames.incidentResponseCompleted,
    ]);
    expect(analytics.events.map((event) => event.parameters), everyElement({'response_mode': 'free'}));
  });
  testWidgets('caution, verification records, recommendations and hint persist', (tester) async {
    create(tester);
    await settle(tester);
    await provider.setCaution(1, true);
    expect(provider.isCaution(1), isTrue);
    await provider.setCaution(1, false);
    expect(provider.isCaution(1), isFalse);
    await provider.recordPassphraseVerified(1);
    await provider.recordWatchOnlyVerification(
      1,
      method: VerificationMethod.qr,
      result: VerificationResult.match,
      matchedIndex: 19,
    );
    await provider.recordBsmsVerification(1, matched: true, configHash: 'config');
    await provider.setRecommendedDone(RecommendedCheckId.hotPhysicalBackup, true);
    expect(store.state.passphraseVerifiedAt[1], isNotNull);
    expect(
      store.state.watchOnlyVerifications[1]!.descriptorHash,
      WalletVerification.descriptorHash(wallets.walletItemList.single.descriptor),
    );
    expect(store.state.watchOnlyVerifications[1]!.matchedIndex, 19);
    expect(store.state.bsms[1]!.configHash, 'config');
    expect(store.state.recommendedDoneAt, contains(RecommendedCheckId.hotPhysicalBackup.key));
    await provider.setRecommendedDone(RecommendedCheckId.hotPhysicalBackup, false);
    expect(store.state.recommendedDoneAt, isEmpty);
    expect(provider.showsHomeHint, isTrue);
    await provider.dismissHomeHint();
    expect(provider.showsHomeHint, isFalse);
    expect(store.state.hintDismissed, isTrue);
  });
  testWidgets(
    'BSMS export keeps the collector\'s descriptor hash, shows exported · not verified, never verifies (R30)',
    (tester) async {
      wallets.walletItemListNotifier.value = [_multisig()];
      create(tester);
      await settle(tester);
      await provider.recordBsmsExport(1);
      final inputs = SafetyInputsCollector(
        walletProvider: wallets,
        nodeProvider: node,
        authProvider: auth,
        connectivityProvider: connectivity,
        realmManager: realm,
      ).collect(state: provider.state, now: DateTime(2026));
      expect(store.state.bsmsExports[1]!.configHash, inputs.wallets.single.descriptorHash);
      expect(store.state.bsms, isEmpty, reason: 'an export is not a verification');
      final bsms = provider.report!.reviewItems.singleWhere((item) => item.id == SafetyCheckId.bsmsBackup);
      expect(bsms.detail, SafetyCheckDetail.exportedNotVerified);
    },
  );
  testWidgets('recovery review keeps the status and the wallet kind\'s material, never moves the response (R33)', (
    tester,
  ) async {
    store.state = SafetyState(incidents: [incident('known')]);
    wallets.records[1] = [safetyTx('known')];
    create(tester);
    await settle(tester);
    await provider.markIncidentUnrecognized('1:known', IncidentResponseMode.free);
    await provider.setIncidentGuideStep('1:known', 4);
    // 노출 의심: 안내만 연다. 상태·단계·모드는 그대로
    await provider.recordRecoveryReview('1:known', RecoveryReviewStatus.exposureSuspected);
    final suspected = store.state.incidents.single;
    expect(
      (suspected.recoveryReview, suspected.recoveryMaterial),
      (RecoveryReviewStatus.exposureSuspected, RecoveryMaterialType.signerRecoveryMaterial),
      reason: 'watch-only wallet',
    );
    expect(
      (suspected.state, suspected.guideStep, suspected.responseMode),
      (IncidentState.responding, 4, IncidentResponseMode.free),
    );
    expect(provider.state.incidents.single.recoveryReview, RecoveryReviewStatus.exposureSuspected);
    // 종류는 기록할 때 지갑 종류에서 정한다
    for (final (wallet, material) in [
      (safetyWallet(hot: true), RecoveryMaterialType.mnemonic),
      (_multisig(), RecoveryMaterialType.multisigRecoveryMaterial),
    ]) {
      wallets.walletItemListNotifier.value = [wallet];
      await provider.recordRecoveryReview('1:known', RecoveryReviewStatus.completedByUser);
      final saved = store.state.incidents.single;
      expect((saved.recoveryReview, saved.recoveryMaterial), (RecoveryReviewStatus.completedByUser, material));
    }
    await expectLater(
      provider.recordRecoveryReview('1:missing', RecoveryReviewStatus.completedByUser),
      throwsStateError,
    );
  });
  testWidgets('h-notation descriptor hashes match the original stored wallet descriptor', (tester) async {
    final body = wallets.walletItemList.single.descriptor.split('#').first.replaceAll("'", 'h');
    final descriptor = '$body#${Checksum.getChecksum(body)}';
    wallets.walletItemListNotifier.value = [
      SinglesigWalletItem(id: 1, name: 'H notation', colorIndex: 0, iconIndex: 0, descriptor: descriptor),
    ];
    create(tester);
    await settle(tester);
    await provider.recordWatchOnlyVerification(
      1,
      method: VerificationMethod.qr,
      result: VerificationResult.match,
      matchedIndex: 0,
    );
    final inputs = SafetyInputsCollector(
      walletProvider: wallets,
      nodeProvider: node,
      authProvider: auth,
      connectivityProvider: connectivity,
      realmManager: realm,
    ).collect(state: provider.state, now: DateTime(2026));
    expect(store.state.watchOnlyVerifications[1]!.descriptorHash, inputs.wallets.single.descriptorHash);
    expect(inputs.wallets.single.descriptorHash, WalletVerification.descriptorHash(descriptor));
    expect(provider.report!.allGoodItems.any((item) => item.id == SafetyCheckId.watchOnlyVerify), isTrue);
  });
  testWidgets('failed persistence does not report a completed incident response', (tester) async {
    store.state = SafetyState(incidents: [incident('known')]);
    wallets.records[1] = [safetyTx('known')];
    create(tester);
    await settle(tester);
    store.failWrites = true;
    await expectLater(
      provider.markIncidentUnrecognized('1:known', IncidentResponseMode.free),
      throwsA(isA<SafetyStoreWriteException>()),
    );
    expect(analytics.events, isEmpty);
    expect(provider.state.incidents.single.state, IncidentState.detected);
  });
  testWidgets('checkAgain reconnects, coalesces duplicate requests, and lasts at least 1.2 seconds', (tester) async {
    create(tester);
    await settle(tester);
    final first = provider.checkAgain();
    expect(provider.checkAgain(), same(first));
    await tester.pump(const Duration(milliseconds: 1199));
    expect(provider.isChecking, isTrue);
    expect(node.reconnects, 1);
    await tester.pump(const Duration(milliseconds: 1));
    await first;
    expect(provider.isChecking, isFalse);
    expect(analytics.events.map((event) => event.name), [
      AnalyticsEventNames.safetyCheckStarted,
      AnalyticsEventNames.safetyCheckCompleted,
    ]);
    expect(analytics.events.every((event) => event.parameters == null), isTrue);
  });
  testWidgets('checkAgain publishes its shared future before listeners can reenter', (tester) async {
    create(tester);
    await settle(tester);
    Future<void>? reentered;
    var entered = false;
    provider.addListener(() {
      if (!entered && provider.isChecking) {
        entered = true;
        reentered = provider.checkAgain();
      }
    });
    final first = provider.checkAgain();
    expect(entered, isTrue);
    expect(reentered, same(first));
    await tester.pump(const Duration(milliseconds: 1200));
    await first;
    expect(node.reconnects, 1);
    expect(analytics.events.map((event) => event.name), [
      AnalyticsEventNames.safetyCheckStarted,
      AnalyticsEventNames.safetyCheckCompleted,
    ]);
  });
  testWidgets('refresh publishes its shared future before listeners can reenter', (tester) async {
    create(tester);
    await settle(tester);
    Future<void>? reentered;
    var entered = false;
    provider.addListener(() {
      if (!entered) {
        entered = true;
        reentered = provider.refresh();
      }
    });
    auth.enabled = false;
    final first = provider.refresh();
    expect(entered, isTrue);
    expect(reentered, same(first));
    await first;
    expect(provider.report!.reviewItems.any((item) => item.id == SafetyCheckId.appLock), isTrue);
  });
  testWidgets('back-to-back refreshes keep changes made after an evaluation body finishes', (tester) async {
    create(tester);
    await settle(tester);
    auth.enabled = false;
    final first = provider.refresh();
    auth.enabled = true;
    final second = provider.refresh();
    await Future.wait([first, second]);
    expect(provider.report!.allGoodItems.any((item) => item.id == SafetyCheckId.appLock), isTrue);
  });
  testWidgets('checkAgain still evaluates stored data when network checks fail', (tester) async {
    node.reconnectThrows = true;
    create(tester, checksThrow: true);
    await settle(tester);
    final done = provider.checkAgain();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    await done;
    expect(provider.isChecking, isFalse);
    expect(provider.report, isNotNull);
  });
  testWidgets('WalletRemoved cleans persisted state', (tester) async {
    create(tester);
    await settle(tester);
    await provider.setCaution(1, true);
    wallets.walletItemListNotifier.value = [];
    wallets.events.add(const WalletRemoved(1));
    await tester.pump();
    await settle(tester);
    expect(store.removed, [1]);
    expect(store.state.cautionWalletIds, isEmpty);
    expect(store.state.baselines, isEmpty);
    expect(provider.report!.status, WalletHealthStatus.noWallet);
  });
  testWidgets('fixed report only counts unread critical and action needed, never recommended or info', (tester) async {
    create(tester);
    await settle(tester);
    final info = incident('dropped').withTxState(IncidentTxState.dropped);
    final fixed = SafetyProvider.fixed(
      WalletHealthReport(
        status: WalletHealthStatus.notEnoughData,
        evaluatedAt: DateTime(2026),
        infoIncidents: [info],
        recommended: const [RecommendedItem(id: RecommendedCheckId.hotPhysicalBackup)],
        reviewItems: const [
          SafetyCheckResult(SafetyCheckId.metadataBackup, SafetyOutcome.failed, severity: SafetySeverity.recommended),
        ],
      ),
    );
    expect(fixed.alertItems.length, 1);
    expect(fixed.hasUnreadAlerts, isFalse);
    fixed.dispose();
    final action = SafetyProvider.fixed(
      WalletHealthReport(
        status: WalletHealthStatus.notEnoughData,
        evaluatedAt: DateTime(2026),
        reviewItems: const [
          SafetyCheckResult(SafetyCheckId.appLock, SafetyOutcome.failed, severity: SafetySeverity.actionNeeded),
        ],
      ),
    );
    expect(action.hasUnreadAlerts, isTrue);
    await action.markAlertsRead();
    expect(action.hasUnreadAlerts, isFalse);
    action.dispose();
  });
  testWidgets('full release version comparison includes minor and patch and ignores build metadata', (tester) async {
    create(tester);
    await settle(tester);
    expect(SafetyProvider.compareAppVersions('0.20.0', '0.20.1'), AppUpdateStatus.available);
    expect(SafetyProvider.compareAppVersions('0.20.9', '0.21.0'), AppUpdateStatus.available);
    expect(SafetyProvider.compareAppVersions('1.0.0', '0.99.0'), AppUpdateStatus.upToDate);
    expect(SafetyProvider.compareAppVersions('0.20.0+90', '0.20.0+91'), AppUpdateStatus.upToDate);
    expect(SafetyProvider.compareAppVersions('invalid', '0.20.0'), AppUpdateStatus.unknown);
    expect(SafetyProvider.compareAppVersions('0.20.0', 'garbage'), AppUpdateStatus.unknown);
  });
}
