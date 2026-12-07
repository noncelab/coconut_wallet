import 'dart:async';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/constants/lottie_path.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/shared_preference/safety_store.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/send/send_confirm_screen.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
// The plugin exposes its replaceable platform only through this test dependency.
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:lottie/lottie.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fixtures/yubikey/yubikey_fakes.dart';
import '../../services/safety/safety_fakes.dart';
import '../safety/safety_test_harness.dart' show findText;

const _inputHash = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

class _Auth extends Fake with ChangeNotifier implements AuthProvider {
  bool pinSet = false;

  /// PIN이 있으면 생체 인증의 답을 시험이 정한다.
  final biometrics = Completer<bool>();
  int biometricCalls = 0;

  @override
  bool get isAuthEnabled => pinSet;

  @override
  Future<bool> isBiometricsAuthValid() {
    biometricCalls++;
    return biometrics.future;
  }
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  String get language => 'kr';
}

class _Connectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  @override
  bool get isInternetOn => true;
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  String getFiatPrice(int satoshiAmount, {FiatCode? fiatCode, bool showCurrencySymbol = true}) => '';
}

class _HeldSecretRead extends TestFlutterSecureStoragePlatform {
  _HeldSecretRead() : super({});

  final started = Completer<void>();
  final reply = Completer<String?>();

  @override
  Future<String?> read({required String key, required Map<String, String> options}) {
    if (key != 'unused') return super.read(key: key, options: options);
    if (!started.isCompleted) started.complete();
    return reply.future;
  }
}

void main() {
  late FakeYubikeyNative hardware;
  late FakeLockStorage storage;
  late SendInfoProvider send;
  late _Auth auth;

  int keyRequests() => hardware.calls.where((call) => call.method == 'authenticate').length;

  // 연결 시트와 서명 애니메이션이 계속 돌아서 pumpAndSettle을 쓸 수 없다.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  setUp(() async {
    // 핫월렛 비밀은 없다: 패스프레이즈 검증이나 서명까지 가면 실패 안내가 뜬다.
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    // ignore: deprecated_member_use_from_same_package
    SharedPrefsRepository().setSharedPreferencesForTest(await SharedPreferences.getInstance());
  });
  tearDown(SafetyStore.resetForTest);

  /// 핫월렛의 보내기 확인 화면. 서명을 시작하면 미서명 거래가 SendInfo에 먼저 써진다.
  void signTest(
    String name,
    Future<void> Function(WidgetTester tester) run, {
    required bool lockOn,
    bool pin = false,
    bool passphrase = false,
  }) {
    testWidgets(name, (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      LocaleSettings.setLocaleSync(AppLocale.ko);
      final network = NetworkType.currentNetworkType;
      NetworkType.setNetworkType(NetworkType.testnet);
      hardware = FakeYubikeyNative()..install();
      storage = FakeLockStorage();
      final lock = await testLock(storage, enabled: lockOn);
      hardware.calls.clear();
      auth = _Auth()..pinSet = pin;
      final original = YubikeyGate.service;
      YubikeyGate.service = lock.service;
      try {
        // 서명 애니메이션 파일과 isolate의 미서명 거래 준비는 가짜 시계 밖에서 끝나야 한다.
        await tester.runAsync(() => AssetLottie(ActionLottiePath.signature).load());
        final vault = SingleSignatureVault.fromEntropy(Uint8List(16));
        final transaction = Transaction.withInputsAndOutputs(
          [TransactionInput.forPayment(_inputHash, 0)],
          [TransactionOutput.forPayment(999000, vault.getAddress(5))],
          AddressType.p2wpkh,
        );
        transaction.utxoList.add(
          UtxoState(
            transactionHash: _inputHash,
            index: 0,
            amount: 1000000,
            derivationPath: '${vault.derivationPath}/0/0',
            blockHeight: 1,
            to: vault.getAddress(0),
            timestamp: DateTime(2026),
          ),
        );
        send =
            SendInfoProvider()
              ..setWalletId(1)
              ..setTransaction(transaction);
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<SendInfoProvider>.value(value: send),
              ChangeNotifierProvider<WalletProvider>.value(
                value: SafetyWalletsFake([safetyWallet(hot: true, passphrase: passphrase)]),
              ),
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider<PreferenceProvider>.value(value: _Preferences()),
              ChangeNotifierProvider<ConnectivityProvider>.value(value: _Connectivity()),
              ChangeNotifierProvider<PriceProvider>.value(value: _Prices()),
            ],
            child: MaterialApp(
              theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
              home: const LoaderOverlay(child: SendConfirmScreen(currentUnit: BitcoinUnit.btc)),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
        await settle(tester);
        await run(tester);
      } finally {
        YubikeyGate.service = original;
        NetworkType.setNetworkType(network);
        debugDefaultTargetPlatformOverride = null;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }
    });
  }

  Future<void> tapSign(WidgetTester tester) async {
    await tester.tap(find.text(t.sign));
    await settle(tester);
  }

  NavigatorState navigator(WidgetTester tester) => tester.state<NavigatorState>(find.byType(Navigator));

  void cover(WidgetTester tester) {
    navigator(tester).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('deep link'))));
  }

  /// 생체 인증이 성공해 게이트가 통과를 돌려준 바로 다음 프레임에 다른 화면이 덮는다.
  /// 게이트의 마지막 확인은 그 프레임 전에 끝나므로, 이 뒤를 막는 것은 화면의 확인뿐이다.
  Future<void> passBiometricsThenCover(WidgetTester tester) async {
    tester.binding.addPostFrameCallback((_) => cover(tester));
    auth.biometrics.complete(true);
    await settle(tester);
    expect(find.text('deep link'), findsOneWidget);
  }

  /// 패스프레이즈 시트를 열어 제출한다. 유비키는 바로 통과하고 생체 인증에서 멈춘다.
  Future<void> submitPassphrase(WidgetTester tester) async {
    await tester.tap(find.text(t.send_confirm_screen.passphrase_input_title));
    await settle(tester);
    await tester.enterText(find.byType(EditableText), 'secret');
    await tester.pump();
    await tester.tap(find.text(t.sign));
    await settle(tester);
    expect(auth.biometricCalls, 1);
  }

  /// 패스프레이즈 검증까지 갔는가: 비밀이 없으면 복원 안내가 나오고, 검증이 틀리면 재입력으로 돌아간다.
  bool passphraseWasChecked() =>
      findText(t.wallet_home_screen.hot_wallet_restore.secret_unavailable_title).evaluate().isNotEmpty ||
      find.text(t.wallet_home_screen.hot_wallet_setup.passphrase_incorrect).evaluate().isNotEmpty;

  signTest('M12 a new signing attempt waits for resume to save and then requires the key', lockOn: true, (
    tester,
  ) async {
    final lock = YubikeyGate.service;
    YubikeyLockConfirmation key() =>
        YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true);
    expect(await lock.pauseForExpiry(key(), isStillExpired: () => true), isTrue);
    hardware.calls.clear();
    final writing = storage.writeStarted = Completer<void>();
    final save = storage.writeGate = Completer<void>();
    final resume = lock.resume(key(), mayResume: () => true, confirmPinStored: () async => true);
    await writing.future;
    hardware.hold = Completer<void>();
    await tapSign(tester);
    expect(send.txWaitingForSign, isNull);
    expect(keyRequests(), 1);
    save.complete();
    expect(await resume, isTrue);
    await settle(tester);
    expect(keyRequests(), 2);
    expect(find.byType(YubikeyConnectSheet), findsOneWidget);
    expect(send.txWaitingForSign, isNull);
    hardware.hold!.complete();
    await settle(tester);
    expect(send.txWaitingForSign, isNotNull);
  });

  signTest('M12 resuming leaves an already authenticated signing attempt running', lockOn: true, pin: true, (
    tester,
  ) async {
    final lock = YubikeyGate.service;
    YubikeyLockConfirmation key() =>
        YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true);
    expect(await lock.pauseForExpiry(key(), isStillExpired: () => true), isTrue);
    hardware.calls.clear();
    await tapSign(tester);
    expect(auth.biometricCalls, 1);
    expect(keyRequests(), 0);
    final writing = storage.writeStarted = Completer<void>();
    final save = storage.writeGate = Completer<void>();
    final resuming = lock.resume(key(), mayResume: () => true, confirmPinStored: () async => true);
    await writing.future;
    auth.biometrics.complete(true);
    for (var frame = 0; frame < 12 && send.txWaitingForSign == null; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(send.txWaitingForSign, isNotNull);
    expect(lock.snapshot.value.state!.pausedForExpiry, isTrue);
    save.complete();
    expect(await resuming, isTrue);
    await settle(tester);
    // This fixture has no signing secret, so the restore prompt means the attempt continued.
    expect(findText(t.wallet_home_screen.hot_wallet_restore.secret_unavailable_title), findsOneWidget);
    expect(keyRequests(), 1);
  });

  signTest('lock on without a PIN: signing starts only after one passed key on this screen', lockOn: true, (
    tester,
  ) async {
    // 닫기: 조용히 원래 화면으로
    hardware.hold = Completer<void>();
    await tapSign(tester);
    expect(find.byType(YubikeyConnectSheet), findsOneWidget);
    expect(keyRequests(), 1);
    expect(send.txWaitingForSign, isNull);
    await tester.tap(find.text(t.cancel));
    await settle(tester);
    expect(send.txWaitingForSign, isNull);
    expect(findText(t.send_confirm_screen.authentication_failed_title), findsNothing);

    // 다른 키: 사유를 한 번 알리고 서명하지 않는다
    hardware
      ..hold = null
      ..error = PlatformException(code: 'NO_MATCHING_CREDENTIAL');
    await tapSign(tester);
    expect(findText(t.yubikey_lock.errors.wrong_key), findsOneWidget);
    expect(send.txWaitingForSign, isNull);
    await tester.tap(findText(t.OK));
    await settle(tester);

    // 유비키를 기다리는 동안 다른 화면이 덮으면, 통과해도 서명하지 않는다
    hardware
      ..error = null
      ..hold = Completer<void>();
    await tapSign(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('deep link'))));
    await settle(tester);
    hardware.hold!.complete();
    await settle(tester);
    expect(send.txWaitingForSign, isNull);
    navigator.pop();
    await settle(tester);

    // 통과: 그때 서명을 시작한다
    hardware.hold = null;
    await tapSign(tester);
    expect(keyRequests(), 4);
    expect(send.txWaitingForSign, isNotNull);
  });

  for (final lockOn in [true, false]) {
    signTest(
      'lock ${lockOn ? 'on' : 'off'}: a lock read that fails after the screen is covered shows no error over that screen',
      lockOn: lockOn,
      (tester) async {
        storage.readGate = Completer<void>();
        await tapSign(tester);
        cover(tester);
        await settle(tester);

        storage.failReads = true;
        storage.readGate!.complete();
        storage.readGate = null;
        await settle(tester);
        expect(find.text('deep link'), findsOneWidget);
        expect(findText(t.send_confirm_screen.authentication_failed_title), findsNothing);
        expect(findText(t.yubikey_lock.errors.storage_error), findsNothing);
        expect(hardware.calls, isEmpty);
        expect(send.txWaitingForSign, isNull);

        // 덮이지 않았으면 사유를 한 번 알린다.
        navigator(tester).pop();
        await settle(tester);
        await tapSign(tester);
        expect(findText(t.yubikey_lock.errors.storage_error), findsOneWidget);
        expect(send.txWaitingForSign, isNull);
      },
    );
  }

  for (final covered in [false, true]) {
    signTest(
      'missing signing secret after the key: restore prompt only on the signing screen (covered: $covered)',
      lockOn: true,
      (tester) async {
        final previous = FlutterSecureStoragePlatform.instance;
        final secret = _HeldSecretRead();
        FlutterSecureStoragePlatform.instance = secret;
        addTearDown(() => FlutterSecureStoragePlatform.instance = previous);
        await tapSign(tester);

        expect(secret.started.isCompleted, isTrue);
        expect(keyRequests(), 1);
        if (covered) {
          cover(tester);
          await settle(tester);
        }
        secret.reply.complete(null);
        await settle(tester);

        final restorePrompt = findText(t.wallet_home_screen.hot_wallet_restore.secret_unavailable_title);
        expect(restorePrompt, covered ? findsNothing : findsOneWidget);
        if (covered) expect(find.text('deep link'), findsOneWidget);
      },
    );
  }

  signTest('lock off without a PIN: signing starts at once with no key, as today', lockOn: false, (tester) async {
    await tapSign(tester);
    expect(hardware.calls, isEmpty);
    expect(send.txWaitingForSign, isNotNull);
  });

  // 잠금을 켠 적 없는 사용자의 서명은 이전과 같다: 생체 인증 중에 다른 화면이 덮어도 서명은 이어진다.
  signTest(
    'lock off with a PIN: a screen covering the confirm screen during biometrics does not stop signing',
    lockOn: false,
    pin: true,
    (tester) async {
      await tapSign(tester);
      expect(auth.biometricCalls, 1);
      cover(tester);
      await settle(tester);
      auth.biometrics.complete(true);
      await settle(tester);
      expect(hardware.calls, isEmpty);
      expect(send.txWaitingForSign, isNotNull);
    },
  );

  signTest('lock on with a PIN: signing starts after the key and biometrics', lockOn: true, pin: true, (tester) async {
    await tapSign(tester);
    expect(keyRequests(), 1);
    expect(auth.biometricCalls, 1);
    expect(send.txWaitingForSign, isNull);
    auth.biometrics.complete(true);
    await settle(tester);
    expect(send.txWaitingForSign, isNotNull);
  });

  signTest(
    'lock on: a screen that covers the confirm screen after the gate passed stops the signature',
    lockOn: true,
    pin: true,
    (tester) async {
      await tapSign(tester);
      expect(keyRequests(), 1);
      expect(auth.biometricCalls, 1);
      await passBiometricsThenCover(tester);
      expect(send.txWaitingForSign, isNull);
    },
  );

  signTest(
    'lock on with a passphrase: the passphrase is checked after the key and biometrics',
    lockOn: true,
    pin: true,
    passphrase: true,
    (tester) async {
      await submitPassphrase(tester);
      expect(keyRequests(), 1);
      expect(passphraseWasChecked(), isFalse);
      auth.biometrics.complete(true);
      await settle(tester);
      expect(passphraseWasChecked(), isTrue);
    },
  );

  signTest(
    'lock on with a passphrase: a screen that covers the confirm screen after the sheet returned stops before the passphrase is checked',
    lockOn: true,
    pin: true,
    passphrase: true,
    (tester) async {
      await submitPassphrase(tester);
      await passBiometricsThenCover(tester);
      expect(passphraseWasChecked(), isFalse);
      expect(send.txWaitingForSign, isNull);
    },
  );

  signTest(
    'lock off with a passphrase: a screen covering the confirm screen after the sheet returned does not stop the passphrase check',
    lockOn: false,
    pin: true,
    passphrase: true,
    (tester) async {
      await submitPassphrase(tester);
      await passBiometricsThenCover(tester);
      expect(hardware.calls, isEmpty);
      expect(passphraseWasChecked(), isTrue);
    },
  );
}
