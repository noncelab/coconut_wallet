import 'dart:async';
import 'dart:convert';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/screens/common/pin_check_screen.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutPopup;
import 'package:coconut_wallet/app/router/app_routes.dart';
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/node/wallet_update_info.dart';
import 'package:coconut_wallet/model/utxo/utxo_tag.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_secret.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/secure_storage/hot_wallet_secret_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/safety_store.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/screens/common/hot_wallet_secret_view.dart';
import 'package:coconut_wallet/screens/common/yubikey_connection.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/home/wallet_add/hot_wallet/hot_wallet_mnemonic_backup_guide_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_info/hot_wallet_mnemonic_backup_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_info/hot_wallet_passphrase_check_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_info/mnemonic_backup_complete_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_info/mnemonic_backup_confirm_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_info/wallet_info_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fixtures/yubikey/yubikey_fakes.dart';
import '../../services/safety/safety_fakes.dart';
import '../safety/safety_test_harness.dart' show findText;

const _words = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';

/// 실제 PIN 시트를 그릴 수 있는 인증 대역. PIN은 어떤 값이든 맞다.
class _Auth extends ChangeNotifier implements AuthProvider {
  _Auth(this._keyRequests);

  final int Function() _keyRequests;
  final biometrics = Completer<bool>();
  bool unavailable = false;
  int calls = 0;
  int keysBefore = -1;

  @override
  bool get isAuthEnabled => true;
  @override
  bool get isBiometricsAuthEnabled => true;
  @override
  int get pinLength => 4;
  @override
  List<String> getShuffledNumberPad({bool isSettings = false}) => [
    '1',
    '2',
    '3',
    '4',
    '5',
    '6',
    '7',
    '8',
    '9',
    'bio',
    '0',
    '<',
  ];
  @override
  Future<bool> verifyPin(String pin) async => true;
  @override
  Future<void> checkDeviceBiometrics() async {}

  @override
  Future<bool> isBiometricsAuthValid() {
    calls++;
    keysBefore = _keyRequests();
    return unavailable ? Future.error(StateError('biometrics')) : biometrics.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Secrets extends Fake implements HotWalletSecretRepository {
  final handed = <HotWalletPlaintext>[];
  Completer<void>? gate;
  bool broken = false;

  @override
  Future<HotWalletPlaintext> unlockAfterAuthentication(String storageKey) async {
    final plaintext = HotWalletPlaintext(mnemonic: utf8.encode(_words), passphrase: Uint8List(0));
    handed.add(plaintext);
    await gate?.future;
    if (broken) throw StateError('secret unavailable');
    return plaintext;
  }

  bool get allWiped => handed.every((plaintext) => plaintext.mnemonic.every((byte) => byte == 0));
}

/// 핫월렛 하나. 디스크립터는 [_words]에 패스프레이즈 'pw'를 붙인 것이라 패스프레이즈 확인에서 'pw'가 맞다.
class _Wallets extends SafetyWalletsFake {
  _Wallets() : super([_wallet()]);

  static WalletItemBase _wallet() {
    final seed = Seed.fromMnemonic(utf8.encode(_words), passphrase: utf8.encode('pw'));
    final vault = SingleSignatureVault.fromSeed(seed);
    return SinglesigWalletItem(
      id: 1,
      name: 'Test',
      colorIndex: 0,
      iconIndex: 0,
      descriptor: vault.descriptor,
      hotWalletMetadata: HotWalletMetadata(
        walletId: 1,
        secureStorageKey: 'key',
        masterFingerprint: vault.keyStore.masterFingerprint,
        derivationPath: vault.derivationPath,
        accountIndex: 0,
        backupVerified: false,
        enterPassphraseWhenSigning: true,
        createdAt: DateTime(2026),
      ),
    );
  }

  bool backupRecorded = false;

  @override
  int getWatchedAddressCount(int id) => 0;

  @override
  Future<void> updateHotWalletBackupVerified(int walletId, {required bool backupVerified}) async =>
      backupRecorded = backupVerified;
}

class _Node extends Fake implements NodeProvider {
  @override
  Stream<WalletUpdateInfo> getWalletStateStream(int id) => const Stream.empty();
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  String get language => 'kr';
  @override
  BitcoinUnit get currentUnit => BitcoinUnit.btc;
}

class _Tags extends Fake implements UtxoTagProvider {
  @override
  List<UtxoTag> getUtxoTagList(int id) => [];
}

class _Analytics extends AnalyticsService {
  _Analytics() : super(null, true);

  @override
  Future<void> logEvent({required String eventName, Map<String, Object>? parameters}) async {}
}

/// 저장된 비밀을 보여 주는 두 진입점: 니모닉 백업 안내의 [백업 시작], 지갑 정보의 [패스프레이즈 확인]
enum _Entry {
  mnemonic(HotWalletMnemonicBackupScreen),
  passphrase(HotWalletPassphraseCheckScreen);

  const _Entry(this.secretScreen);
  final Type secretScreen;
}

void main() {
  late FakeYubikeyNative hardware;
  late _Auth auth;
  late _Secrets secrets;
  late YubikeyLockService lock;
  late FakeLockStorage lockStorage;
  late _Wallets wallets;
  late String recoveryCode;

  int keyRequests() => hardware.calls.where((call) => call.method == 'authenticate').length;

  // 연결 시트의 진행 표시와 안내 화면의 그림이 계속 돌아서 pumpAndSettle을 쓸 수 없다.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    // ignore: deprecated_member_use_from_same_package
    SharedPrefsRepository().setSharedPreferencesForTest(await SharedPreferences.getInstance());
  });
  tearDown(SafetyStore.resetForTest);

  void secretTest(
    String name,
    _Entry entry,
    Future<void> Function(WidgetTester tester) run, {
    bool lockOn = true,
    bool newWallet = false,
  }) {
    testWidgets('${entry.name}: $name', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      LocaleSettings.setLocaleSync(AppLocale.ko);
      final network = NetworkType.currentNetworkType;
      NetworkType.setNetworkType(NetworkType.testnet);
      tester.view.physicalSize = const Size(390, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      hardware = FakeYubikeyNative()..install();
      lockStorage = FakeLockStorage();
      final enrolled = await testLock(lockStorage, enabled: lockOn);
      lock = enrolled.service;
      recoveryCode = enrolled.code;
      hardware.calls.clear();
      auth = _Auth(keyRequests);
      secrets = _Secrets();
      wallets = _Wallets();
      final original = YubikeyGate.service;
      YubikeyGate.service = lock;
      HotWalletSecretView.repository = secrets;
      final routes = buildAppRoutes();
      try {
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider<WalletProvider>.value(value: wallets),
              InheritedProvider<NodeProvider>.value(value: _Node()),
              ChangeNotifierProvider<PreferenceProvider>.value(value: _Preferences()),
              InheritedProvider<UtxoTagProvider>.value(value: _Tags()),
              Provider<AnalyticsService>.value(value: _Analytics()),
            ],
            child: MaterialApp(
              theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
              onGenerateRoute:
                  (settings) => MaterialPageRoute<Object?>(settings: settings, builder: routes[settings.name]!),
              home: const Scaffold(body: Text('below')),
            ),
          ),
        );
        // 앱에서처럼 다른 화면 위에 올린다: 끝나면 그 화면으로 돌아간다.
        unawaited(
          tester
              .state<NavigatorState>(find.byType(Navigator))
              .push(
                MaterialPageRoute<void>(
                  builder:
                      (_) => switch (entry) {
                        _Entry.mnemonic => HotWalletMnemonicBackupGuideScreen(
                          walletId: 1,
                          secureStorageKey: newWallet ? null : 'key',
                          mnemonic: newWallet ? utf8.encode(_words) : null,
                          passphrase: newWallet ? Uint8List(0) : null,
                          enterPassphraseWhenSigning: false,
                          showWalletCreatedIntro: false,
                          continueToAppLockGuide: false,
                          returnToPreviousOnExit: true,
                        ),
                        _Entry.passphrase => const LoaderOverlay(
                          child: WalletInfoScreen(id: 1, walletType: WalletType.singleSignature),
                        ),
                      },
                ),
              ),
        );
        await settle(tester);
        await run(tester);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      } finally {
        YubikeyGate.service = original;
        HotWalletSecretView.repository = null;
        AppGuard.enablePrivacyScreen();
        NetworkType.setNetworkType(network);
        debugDefaultTargetPlatformOverride = null;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }
    });
  }

  /// 사용자가 비밀을 보려고 누른다.
  Future<void> tapEntry(WidgetTester tester, _Entry entry) async {
    final setup = t.wallet_home_screen.hot_wallet_setup;
    final button = find.text(entry == _Entry.mnemonic ? setup.backup_start : setup.passphrase_check_title);
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await settle(tester);
  }

  void background(WidgetTester tester) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  }

  void foreground(WidgetTester tester) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }

  NavigatorState navigator(WidgetTester tester) => tester.state<NavigatorState>(find.byType(Navigator));

  for (final entry in _Entry.values) {
    final secretScreen = find.byType(entry.secretScreen);

    /// 유비키와 생체 인증을 통과해 비밀 화면까지 연다.
    Future<void> open(WidgetTester tester) async {
      auth.biometrics.complete(true);
      await tapEntry(tester, entry);
      expect(secretScreen, findsOneWidget);
    }

    secretTest('lock on asks the key, then biometrics/PIN, and only then reads and shows the secret', entry, (
      tester,
    ) async {
      hardware.hold = Completer<void>();
      await tapEntry(tester, entry);
      expect(find.byType(YubikeyConnectSheet), findsOneWidget);
      expect(keyRequests(), 1);
      expect(auth.calls, 0);

      hardware.hold!.complete();
      await settle(tester);
      expect(find.byType(YubikeyConnectSheet), findsNothing);
      expect(auth.calls, 1);
      expect(auth.keysBefore, 1);
      expect(secrets.handed, isEmpty);
      expect(secretScreen, findsNothing);

      auth.biometrics.complete(true);
      await settle(tester);
      expect(secretScreen, findsOneWidget);
      expect(secrets.handed, hasLength(1));
      expect(keyRequests(), 1);
    });

    secretTest('a cancelled key opens nothing and says nothing', entry, (tester) async {
      hardware.error = PlatformException(code: YubikeyError.cancelled.code);
      await tapEntry(tester, entry);
      expect(keyRequests(), 1);
      expect(auth.calls, 0);
      expect(secrets.handed, isEmpty);
      expect(secretScreen, findsNothing);
      expect(findText(t.send_confirm_screen.authentication_failed_title), findsNothing);
    });

    secretTest('a failed key opens nothing and gives its reason once', entry, (tester) async {
      hardware.error = PlatformException(code: YubikeyError.timeout.code);
      await tapEntry(tester, entry);
      expect(auth.calls, 0);
      expect(secrets.handed, isEmpty);
      expect(secretScreen, findsNothing);
      expect(findText(yubikeyErrorMessage(YubikeyError.timeout)), findsOneWidget);
    });

    secretTest('failed biometrics/PIN after the key opens nothing', entry, (tester) async {
      auth.unavailable = true;
      await tapEntry(tester, entry);
      expect(keyRequests(), 1);
      expect(auth.calls, 1);
      expect(secrets.handed, isEmpty);
      expect(secretScreen, findsNothing);
    });

    secretTest('lock off behaves as today: no key, and the screen stays through the background', entry, (tester) async {
      await tapEntry(tester, entry);
      expect(hardware.calls, isEmpty);
      expect(auth.calls, 1);
      expect(secrets.handed, isEmpty);

      auth.biometrics.complete(true);
      await settle(tester);
      expect(secretScreen, findsOneWidget);

      background(tester);
      foreground(tester);
      await settle(tester);
      expect(secretScreen, findsOneWidget);
      expect(secrets.allWiped, isFalse);
      expect(hardware.calls, isEmpty);
    }, lockOn: false);

    secretTest('a lock paused for expiry behaves like lock off', entry, (tester) async {
      expect(
        await lock.pauseForExpiry(
          YubikeyLockConfirmation.recovery(
            code: recoveryCode,
            authenticateLocal: () async => true,
            isCurrent: () => true,
          ),
          isStillExpired: () => true,
        ),
        isTrue,
      );
      hardware.calls.clear();
      await open(tester);
      background(tester);
      foreground(tester);
      await settle(tester);
      expect(secretScreen, findsOneWidget);
      expect(hardware.calls, isEmpty);
    });

    secretTest('M12 resuming leaves the open secret alone and the next view asks for a key', entry, (tester) async {
      expect(
        await lock.pauseForExpiry(
          YubikeyLockConfirmation.recovery(
            code: recoveryCode,
            authenticateLocal: () async => true,
            isCurrent: () => true,
          ),
          isStillExpired: () => true,
        ),
        isTrue,
      );
      await open(tester);
      expect(keyRequests(), 0);
      expect(
        await lock.resume(
          YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true),
          mayResume: () => true,
          confirmPinStored: () async => true,
        ),
        isTrue,
      );
      await settle(tester);
      expect(secretScreen, findsOneWidget);
      expect(secrets.allWiped, isFalse);
      navigator(tester).pop();
      await settle(tester);
      hardware.hold = Completer<void>();
      await tapEntry(tester, entry);
      expect(keyRequests(), 2);
      expect(find.byType(YubikeyConnectSheet), findsOneWidget);
      expect(secrets.handed, hasLength(1));
      hardware.hold!.complete();
      await settle(tester);
      expect(secretScreen, findsOneWidget);
    });

    secretTest('M12 a new secret request waits behind the resume save before asking for the key', entry, (
      tester,
    ) async {
      await lock.pauseForExpiry(
        YubikeyLockConfirmation.recovery(
          code: recoveryCode,
          authenticateLocal: () async => true,
          isCurrent: () => true,
        ),
        isStillExpired: () => true,
      );
      auth.biometrics.complete(true);
      final writing = lockStorage.writeStarted = Completer<void>();
      final save = lockStorage.writeGate = Completer<void>();
      final resuming = lock.resume(
        YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true),
        mayResume: () => true,
        confirmPinStored: () async => true,
      );
      await writing.future;
      hardware.hold = Completer<void>();
      await tapEntry(tester, entry);
      expect(find.byType(YubikeyConnectSheet), findsNothing);
      expect(keyRequests(), 1);
      expect(secrets.handed, isEmpty);
      save.complete();
      expect(await resuming, isTrue);
      await settle(tester);
      expect(keyRequests(), 2);
      expect(find.byType(YubikeyConnectSheet), findsOneWidget);
      expect(secrets.handed, isEmpty);
      hardware.hold!.complete();
      await settle(tester);
      expect(secretScreen, findsOneWidget);
    });

    secretTest('lock on closes the secret in the real background and asks again', entry, (tester) async {
      await open(tester);

      // NFC·USB 권한·생체 인증 창처럼 포커스만 잃은 것은 닫지 않는다.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(secretScreen, findsOneWidget);

      // 백그라운드에서는 프레임이 그려지지 않는다. 돌아와서 그리는 첫 프레임에 이미 없어야 한다.
      background(tester);
      foreground(tester);
      await tester.pump();
      expect(secretScreen, findsNothing);
      expect(secrets.allWiped, isTrue);
      await settle(tester);
      expect(secretScreen, findsNothing);

      // 다시 보려면 유비키부터 다시 통과해야 한다.
      hardware.hold = Completer<void>();
      await tapEntry(tester, entry);
      expect(keyRequests(), 2);
      expect(secretScreen, findsNothing);
      hardware.hold!.complete();
      await settle(tester);
      expect(secretScreen, findsOneWidget);
      expect(secrets.handed, hasLength(2));
    });

    secretTest('leaving while the secret is read shows nothing on return', entry, (tester) async {
      secrets.gate = Completer<void>();
      auth.biometrics.complete(true);
      await tapEntry(tester, entry);
      expect(secrets.handed, hasLength(1));

      background(tester);
      foreground(tester);
      secrets.gate!.complete();
      await settle(tester);
      expect(secretScreen, findsNothing);
      expect(secrets.allWiped, isTrue);
    });

    secretTest('a screen that covered the caller while the secret is read keeps it closed', entry, (tester) async {
      secrets.gate = Completer<void>();
      auth.biometrics.complete(true);
      await tapEntry(tester, entry);
      navigator(tester).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('deep link'))));
      await settle(tester);

      secrets.gate!.complete();
      await settle(tester);
      expect(secretScreen, findsNothing);
      expect(find.text('deep link'), findsOneWidget);
      expect(secrets.allWiped, isTrue);
    });

    secretTest('leaving before the secret screen draws its first frame still closes it', entry, (tester) async {
      secrets.gate = Completer<void>();
      auth.biometrics.complete(true);
      await tapEntry(tester, entry);
      secrets.gate!.complete();
      // 화면은 올라갔지만 아직 한 프레임도 그리지 않았다.
      await tester.idle();
      background(tester);
      foreground(tester);
      await tester.pump();
      expect(secretScreen, findsNothing);
      await settle(tester);
      expect(secretScreen, findsNothing);
      expect(secrets.allWiped, isTrue);
    });

    secretTest('tapping again while the secret is read starts nothing twice', entry, (tester) async {
      secrets.gate = Completer<void>();
      auth.biometrics.complete(true);
      await tapEntry(tester, entry);
      await tapEntry(tester, entry);
      expect(keyRequests(), 1);
      expect(secrets.handed, hasLength(1));

      secrets.gate!.complete();
      await settle(tester);
      expect(secretScreen, findsOneWidget);
      expect(keyRequests(), 1);
    });

    secretTest('a read that fails on the calling screen is still reported', entry, (tester) async {
      secrets.broken = true;
      auth.biometrics.complete(true);
      await tapEntry(tester, entry);
      expect(findText(t.alert.error_occurs), findsOneWidget);
    });

    for (final leave in ['covered', 'background']) {
      secretTest('a read that fails after the attempt ended ($leave) says nothing', entry, (tester) async {
        secrets
          ..gate = Completer<void>()
          ..broken = true;
        auth.biometrics.complete(true);
        await tapEntry(tester, entry);
        if (leave == 'covered') {
          unawaited(
            navigator(tester).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('deep link')))),
          );
          await settle(tester);
        } else {
          background(tester);
          foreground(tester);
        }
        secrets.gate!.complete();
        await settle(tester);
        expect(findText(t.alert.error_occurs), findsNothing);
        expect(secretScreen, findsNothing);
      });
    }

    for (final away in [Duration.zero, const Duration(seconds: 3)]) {
      secretTest(
        'leaving while the secret screen is still sliding away shows no secret on return '
        '(${away.inSeconds}s away)',
        entry,
        (tester) async {
          /// 닫히는 화면이 아직 비밀(단어, 입력한 패스프레이즈)을 그리고 있는가
          bool drawsSecret() =>
              find.text('about', skipOffstage: false).evaluate().isNotEmpty ||
              find
                  .descendant(
                    of: find.byType(HotWalletPassphraseCheckScreen, skipOffstage: false),
                    matching: find.byType(EditableText, skipOffstage: false),
                  )
                  .evaluate()
                  .any((input) => (input.widget as EditableText).controller.text.isNotEmpty);

          await open(tester);
          if (entry == _Entry.passphrase) {
            await tester.enterText(find.byType(EditableText), 'typed');
            await tester.pump();
          }
          navigator(tester).pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(drawsSecret(), isTrue);

          background(tester);
          // 남은 퇴장 시간보다 오래 나가 있으면, 돌아온 첫 프레임에 화면이 스스로 퇴장을 끝낸다.
          await tester.binding.delayed(away);
          foreground(tester);
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(drawsSecret(), isFalse);
          await settle(tester);
          expect(tester.takeException(), isNull);
          expect(find.byType(entry.secretScreen, skipOffstage: false), findsNothing);
        },
      );
    }

    secretTest('a cancelled read gives the privacy screen back at once, not when its answer arrives', entry, (
      tester,
    ) async {
      expect(AppGuard.isPrivacyEnabled, isTrue);
      secrets.gate = Completer<void>();
      auth.biometrics.complete(true);
      await tapEntry(tester, entry);
      expect(AppGuard.isPrivacyEnabled, isFalse);

      background(tester);
      foreground(tester);
      await tester.pump();
      expect(AppGuard.isPrivacyEnabled, isTrue);

      secrets.gate!.complete();
      await settle(tester);
      expect(secretScreen, findsNothing);
      expect(secrets.allWiped, isTrue);
      expect(AppGuard.isPrivacyEnabled, isTrue);
    });

    secretTest('coming back and tapping again is not swallowed by the read that was cancelled', entry, (tester) async {
      secrets.gate = Completer<void>();
      auth.biometrics.complete(true);
      await tapEntry(tester, entry);
      background(tester);
      foreground(tester);
      await tapEntry(tester, entry);
      expect(keyRequests(), 2);

      // 늦게 끝난 첫 읽기는 버리고, 다시 누른 시도만 연다.
      secrets.gate!.complete();
      await settle(tester);
      expect(secretScreen, findsOneWidget);
      expect(secrets.handed, hasLength(2));
    });

    for (final leave in ['covered', 'background']) {
      secretTest('an attempt that ended while the PIN sheet was closing ($leave) reads nothing', entry, (tester) async {
        auth.biometrics.complete(false);
        await tapEntry(tester, entry);
        for (final digit in ['1', '2', '3', '4']) {
          await tester.tap(find.descendant(of: find.byType(PinCheckScreen), matching: find.text(digit)));
          await tester.pump();
        }
        // PIN 시트가 내려가는 중
        await tester.pump(const Duration(milliseconds: 50));
        if (leave == 'covered') {
          unawaited(
            navigator(tester).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('deep link')))),
          );
        } else {
          background(tester);
          foreground(tester);
        }
        await settle(tester);
        expect(secrets.handed, isEmpty);
        expect(secretScreen, findsNothing);
      });
    }

    for (final lockOn in [true, false]) {
      final lock = lockOn ? 'on' : 'off';

      secretTest('closing the calling screen ends its read: the privacy screen is back at once (lock $lock)', entry, (
        tester,
      ) async {
        secrets.gate = Completer<void>();
        auth.biometrics.complete(true);
        await tapEntry(tester, entry);
        expect(AppGuard.isPrivacyEnabled, isFalse);

        // 읽기가 끝나기 전에 호출 화면을 닫는다.
        navigator(tester).pop();
        await settle(tester);
        expect(AppGuard.isPrivacyEnabled, isTrue);

        // 그 뒤 받기 화면: 지갑 선택 시트가 가림을 켜고, 시트가 닫히면 QR 화면이 다시 끈다.
        AppGuard.enablePrivacyScreen();
        expect(AppGuard.isPrivacyEnabled, isTrue);
        AppGuard.disablePrivacyScreen();

        // 늦게 끝난 읽기는 다른 화면이 정한 가림을 건드리지 않고, 평문은 지운다.
        secrets.gate!.complete();
        await settle(tester);
        expect(AppGuard.isPrivacyEnabled, isFalse);
        expect(secrets.allWiped, isTrue);
        expect(secretScreen, findsNothing);
        AppGuard.enablePrivacyScreen();
      }, lockOn: lockOn);

      secretTest('a read that finishes just as the calling screen is closed opens nothing (lock $lock)', entry, (
        tester,
      ) async {
        secrets.gate = Completer<void>();
        auth.biometrics.complete(true);
        await tapEntry(tester, entry);
        // 읽기가 먼저 끝났지만, 그 답을 받기 전에 뒤로 가기가 화면을 닫았다.
        secrets.gate!.complete();
        navigator(tester).pop();
        await settle(tester);
        expect(secretScreen, findsNothing);
        expect(secrets.allWiped, isTrue);
        expect(find.text('below'), findsOneWidget);
      }, lockOn: lockOn);

      secretTest('a screen that only covered the caller for a moment does not end its read (lock $lock)', entry, (
        tester,
      ) async {
        secrets.gate = Completer<void>();
        auth.biometrics.complete(true);
        await tapEntry(tester, entry);
        unawaited(
          navigator(tester).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('notice')))),
        );
        await settle(tester);
        navigator(tester).pop();
        await settle(tester);

        secrets.gate!.complete();
        await settle(tester);
        expect(secretScreen, findsOneWidget);
      }, lockOn: lockOn);

      /// 생체 인증을 통과하지 못해 기존 PIN 시트가 뜬다.
      Future<void> reachPinSheet(WidgetTester tester) async {
        auth.biometrics.complete(false);
        await tapEntry(tester, entry);
        expect(find.byType(PinCheckScreen), findsOneWidget);
      }

      secretTest('closing the PIN sheet opens nothing and says nothing (lock $lock)', entry, (tester) async {
        await reachPinSheet(tester);
        navigator(tester).pop();
        await settle(tester);
        expect(find.byType(CoconutPopup), findsNothing);
        expect(findText(t.send_confirm_screen.authentication_failed_title), findsNothing);
        expect(secrets.handed, isEmpty);
        expect(secretScreen, findsNothing);
      }, lockOn: lockOn);

      secretTest('the PIN opens the secret (lock $lock)', entry, (tester) async {
        await reachPinSheet(tester);
        for (final digit in ['1', '2', '3', '4']) {
          await tester.tap(find.descendant(of: find.byType(PinCheckScreen), matching: find.text(digit)));
          await tester.pump();
        }
        // 유비키를 물은 흐름에서는 PIN 시트가 다 내려간 뒤에 다음 화면이 올라온다.
        var together = 0;
        for (var frame = 0; frame < 90; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          final pin = find.byType(PinCheckScreen, skipOffstage: false).evaluate().isNotEmpty;
          final secret = find.byType(entry.secretScreen, skipOffstage: false).evaluate().isNotEmpty;
          if (pin && secret) together++;
        }
        expect(secretScreen, findsOneWidget);
        if (lockOn) expect(together, 0);
      }, lockOn: lockOn);
    }
  }

  /// 니모닉 화면에서 경고를 확인하고 [백업 확인]으로 단어 확인 화면을 연다.
  Future<void> openWordCheck(WidgetTester tester) async {
    final setup = t.wallet_home_screen.hot_wallet_setup;
    auth.biometrics.complete(true);
    await tapEntry(tester, _Entry.mnemonic);
    await tester.tap(find.text(setup.mnemonic_warning_confirm));
    await settle(tester);
    await tester.tap(find.text(setup.backup_check_button));
    await settle(tester);
    expect(find.byType(MnemonicBackupConfirmScreen), findsOneWidget);
  }

  /// 묻는 자리의 단어를 답한다. 시험 니모닉은 12번째만 about이다.
  Future<void> answerWord(WidgetTester tester) async {
    final setup = t.wallet_home_screen.hot_wallet_setup;
    final position = List.generate(
      12,
      (index) => index + 1,
    ).firstWhere((position) => find.text(setup.backup_question(position: position)).evaluate().isNotEmpty);
    final check = find.byType(MnemonicBackupConfirmScreen);
    await tester.enterText(
      find.descendant(of: check, matching: find.byType(EditableText)),
      position == 12 ? 'about' : 'abandon',
    );
    await tester.pump();
    await tester.tap(find.descendant(of: check, matching: find.text(t.complete)));
    await tester.pump();
  }

  /// 단어 확인을 끝까지 통과해 백업 완료 화면까지 간다.
  Future<void> passWordCheck(WidgetTester tester) async {
    await openWordCheck(tester);
    for (var question = 0; question < 3; question++) {
      await answerWord(tester);
      await settle(tester);
    }
    expect(find.byType(MnemonicBackupCompleteScreen), findsOneWidget);
  }

  /// 걷힌 화면은 다음 프레임까지 살아 있다. 그 State가 아직 비밀을 들고 있는지 묻는다.
  bool holdsSecret(WidgetTester tester, Type screen) =>
      // ignore: avoid_dynamic_calls
      (tester.state(find.byType(screen, skipOffstage: false)) as dynamic).holdsSecret as bool;

  secretTest('the word check opened from the mnemonic closes with it', _Entry.mnemonic, (tester) async {
    await openWordCheck(tester);

    background(tester);
    foreground(tester);
    await tester.pump();
    expect(find.byType(MnemonicBackupConfirmScreen), findsNothing);
    expect(find.byType(HotWalletMnemonicBackupScreen), findsNothing);
    expect(find.byType(HotWalletMnemonicBackupGuideScreen), findsOneWidget);
    expect(secrets.allWiped, isTrue);
  });

  secretTest('the real background drops every copy at once, before any frame', _Entry.mnemonic, (tester) async {
    await openWordCheck(tester);
    await tester.enterText(
      find.descendant(of: find.byType(MnemonicBackupConfirmScreen), matching: find.byType(EditableText)),
      'aban',
    );
    await tester.pump();
    expect(holdsSecret(tester, HotWalletMnemonicBackupScreen), isTrue);
    expect(holdsSecret(tester, MnemonicBackupConfirmScreen), isTrue);

    background(tester);
    // 프레임도 마이크로태스크도 돌기 전이다.
    expect(secrets.allWiped, isTrue);
    expect(holdsSecret(tester, HotWalletMnemonicBackupScreen), isFalse);
    expect(holdsSecret(tester, MnemonicBackupConfirmScreen), isFalse);
    foreground(tester);
    await settle(tester);
  });

  secretTest('the passphrase typed so far is dropped at once in the real background', _Entry.passphrase, (
    tester,
  ) async {
    auth.biometrics.complete(true);
    await tapEntry(tester, _Entry.passphrase);
    final input = find.descendant(of: find.byType(HotWalletPassphraseCheckScreen), matching: find.byType(EditableText));
    await tester.enterText(input, 'typed');
    await tester.pump();

    background(tester);
    expect(secrets.allWiped, isTrue);
    expect(tester.widget<EditableText>(input).controller.text, isEmpty);
    foreground(tester);
    await settle(tester);
  });

  secretTest(
    'the backup-complete screen has no secret: it stays, and finishing it still records the backup',
    _Entry.mnemonic,
    (tester) async {
      await passWordCheck(tester);

      background(tester);
      foreground(tester);
      await tester.pump();
      expect(find.byType(MnemonicBackupCompleteScreen), findsOneWidget);
      expect(find.byType(MnemonicBackupConfirmScreen, skipOffstage: false), findsNothing);
      expect(find.byType(HotWalletMnemonicBackupScreen, skipOffstage: false), findsNothing);
      expect(secrets.allWiped, isTrue);

      await tester.tap(find.text(t.confirm));
      await settle(tester);
      expect(wallets.backupRecorded, isTrue);
      // 완료 뒤에는 잠금이 꺼져 있을 때처럼 안내 화면도 닫히고 원래 화면으로 돌아간다.
      expect(find.byType(MnemonicBackupCompleteScreen), findsNothing);
      expect(find.byType(HotWalletMnemonicBackupGuideScreen), findsNothing);
      expect(find.text('below'), findsOneWidget);
      expect(keyRequests(), 1);
    },
  );

  secretTest('only the backup-complete screen answers for the backup, not a screen put over it', _Entry.mnemonic, (
    tester,
  ) async {
    await passWordCheck(tester);
    unawaited(navigator(tester).push(MaterialPageRoute<bool>(builder: (_) => const Scaffold(body: Text('notice')))));
    await settle(tester);

    background(tester);
    foreground(tester);
    await settle(tester);
    // 위에 올라온 화면이 무엇을 돌려주든 백업의 답이 아니다.
    navigator(tester).pop(true);
    await settle(tester);
    expect(find.byType(MnemonicBackupCompleteScreen), findsOneWidget);
    expect(wallets.backupRecorded, isFalse);

    await tester.tap(find.text(t.confirm));
    await settle(tester);
    expect(wallets.backupRecorded, isTrue);
    expect(find.byType(HotWalletMnemonicBackupGuideScreen), findsNothing);
    expect(find.text('below'), findsOneWidget);
  });

  secretTest(
    'leaving right after the last word does not let the closed word check open the next screen',
    _Entry.mnemonic,
    (tester) async {
      await openWordCheck(tester);
      await answerWord(tester);
      await settle(tester);
      await answerWord(tester);
      await settle(tester);
      await answerWord(tester);

      background(tester);
      // 백그라운드에서는 프레임 없이 시간만 흐른다: 걷힌 화면의 지연 이동이 이때 깨어난다.
      await tester.binding.delayed(const Duration(milliseconds: 700));
      foreground(tester);
      await settle(tester);
      expect(find.byType(MnemonicBackupCompleteScreen), findsNothing);
      expect(find.byType(HotWalletMnemonicBackupGuideScreen), findsOneWidget);
    },
  );

  for (final lockOn in [true, false]) {
    secretTest(
      'leaving right after the right passphrase keeps the wallet screen (lock ${lockOn ? 'on' : 'off'})',
      _Entry.passphrase,
      (tester) async {
        auth.biometrics.complete(true);
        await tapEntry(tester, _Entry.passphrase);
        await tester.enterText(
          find.descendant(of: find.byType(HotWalletPassphraseCheckScreen), matching: find.byType(EditableText)),
          'pw',
        );
        await tester.pump();
        await tester.tap(find.text(t.complete));
        await tester.pump();
        // 패스프레이즈 대조는 isolate에서 돈다.
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 800)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text(t.wallet_home_screen.hot_wallet_setup.passphrase_correct), findsOneWidget);

        background(tester);
        await tester.binding.delayed(const Duration(milliseconds: 950));
        foreground(tester);
        await settle(tester);
        expect(find.byType(WalletInfoScreen), findsOneWidget);
        expect(find.byType(HotWalletPassphraseCheckScreen), findsNothing);
      },
      lockOn: lockOn,
    );
  }

  secretTest('a screen someone else put over the secret is left alone, with no secret under it', _Entry.mnemonic, (
    tester,
  ) async {
    auth.biometrics.complete(true);
    await tapEntry(tester, _Entry.mnemonic);
    unawaited(navigator(tester).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('deep link')))));
    await settle(tester);

    background(tester);
    foreground(tester);
    await tester.pump();
    expect(find.text('deep link'), findsOneWidget);
    expect(find.byType(HotWalletMnemonicBackupScreen, skipOffstage: false), findsNothing);
    expect(secrets.allWiped, isTrue);
    navigator(tester).pop();
    await settle(tester);
    expect(find.byType(HotWalletMnemonicBackupGuideScreen), findsOneWidget);
  });

  secretTest('a new wallet still shows its first mnemonic without the key', _Entry.mnemonic, (tester) async {
    await tapEntry(tester, _Entry.mnemonic);
    expect(find.byType(HotWalletMnemonicBackupScreen), findsOneWidget);
    expect(hardware.calls, isEmpty);
    expect(auth.calls, 0);

    background(tester);
    foreground(tester);
    await settle(tester);
    expect(find.byType(HotWalletMnemonicBackupScreen), findsOneWidget);
  }, newWallet: true);
  testWidgets('a hidden passphrase card is handed only the mask', (tester) async {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
        home: HotWalletMnemonicBackupScreen(mnemonic: utf8.encode(_words), passphrase: utf8.encode('my passphrase')),
      ),
    );
    // ignore: avoid_dynamic_calls
    String handed() => (tester.widget(find.byKey(const ValueKey('passphrase-card'))) as dynamic).passphrase as String;
    expect(handed(), isNot(contains('my passphrase')));
    expect(find.text('my passphrase', skipOffstage: false), findsNothing);
  });
}
