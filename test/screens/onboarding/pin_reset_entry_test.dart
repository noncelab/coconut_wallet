import 'dart:async';
import 'dart:io';

import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/app.dart';
import 'package:coconut_wallet/constants/realm_constants.dart';
import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/realm_manager.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/screens/common/pin_check_screen.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/home/home_screen.dart';
import 'package:coconut_wallet/screens/onboarding/start_screen.dart';
import 'package:coconut_wallet/services/goal_reminder/goal_reminder.dart';
import 'package:coconut_wallet/utils/hash_util.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/features/auth/pin/pin_input_pad.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:realm/realm.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fixtures/yubikey/yubikey_fakes.dart';

class _Reminders extends Fake implements GoalReminderScheduler {
  @override
  Future<void> cancel() async {}
  @override
  Stream<void> get taps => const Stream.empty();
  @override
  Future<bool> consumeLaunchTap() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Completer<String?> pinReply;
  late Completer<bool> biometricReply;
  Completer<void>? bulkReply;
  var bulkCalls = 0;
  var verifying = false;

  Future<RealmManager> openPin(
    WidgetTester tester, {
    bool cleanupSucceeds = false,
    bool retryUnreadableLock = false,
  }) async {
    final directory = Directory.systemTemp.createTempSync('wallet-entry-test');
    final original = Configuration.defaultRealmPath;
    Configuration.defaultRealmPath = '${directory.path}/entry.realm';
    addTearDown(() {
      Configuration.defaultRealmPath = original;
      directory.deleteSync(recursive: true);
    });
    final realm = Realm(Configuration.local(realmAllSchemas, schemaVersion: kRealmVersion));
    const descriptor =
        "wpkh([D45AA182/84'/1'/0']"
        "vpub5YtEovN9MqeUZxWqdpUKngsiaLCPFY34KpWGQVk9Tjq8G5SYcRFj9s5aCKeAQYGunG7LrFkA5obtH8kPJiv92JtWHfRvnir6PDvhd4p93Pp/<0;1>/*)#rcn2hj6y";
    realm.write(() => realm.add(RealmWalletBase(1, 0, 0, descriptor, 'wallet', 'singleSignature')));
    realm.close();
    SharedPreferences.setMockInitialValues({
      SharedPrefKeys.kHasLaunchedBefore: true,
      SharedPrefKeys.kWalletCount: 1,
      SharedPrefKeys.kIsSetPin: true,
      SharedPrefKeys.kIsSetBiometrics: true,
      SharedPrefKeys.kLastRunAppVersion: '1.0.0',
    });
    await SharedPrefsRepository().init();
    PackageInfo.setMockInitialValues(
      appName: 'test',
      packageName: 'test',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    CoconutWalletApp.kFaucetHost = 'http://localhost';
    CoconutWalletApp.kIsFirebaseAnalyticsUsed = false;
    CoconutWalletApp.kNetworkType = NetworkType.testnet;
    NetworkType.setNetworkType(NetworkType.testnet);
    pinReply = Completer<String?>();
    biometricReply = Completer<bool>();
    bulkReply = null;
    bulkCalls = 0;
    verifying = false;
    for (final name in [
      'bitbox02/connectivity',
      'trezor/connectivity',
      'dev.fluttercommunity.plus/connectivity_status',
      'screencapture_method',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/local_auth'), (call) async {
      if (call.method == 'authenticate') {
        verifying = true;
        return biometricReply.future;
      }
      return call.method == 'getAvailableBiometrics' ? <String>['fingerprint'] : false;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => directory.path,
    );
    messenger.setMockMethodCallHandler(const MethodChannel('onl.coconut.wallet/os'), (_) async => null);
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (_) async => ['none'],
    );
    const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    messenger.setMockMethodCallHandler(storage, (call) async {
      if (call.method == 'deleteAll') {
        bulkCalls++;
        await bulkReply?.future;
        if (cleanupSucceeds) return null;
        throw PlatformException(code: 'LOCKED');
      }
      if (call.method == 'read') {
        // 시작할 때 유비키 잠금 레코드도 읽는다: 없음(꺼짐).
        if (call.arguments['key'] == SecureStorageKeys.yubikeyLock) return null;
        verifying = true;
        return pinReply.future;
      }
      return call.method == 'containsKey';
    });
    final lockStorage = retryUnreadableLock ? (FakeLockStorage()..failReads = true) : null;
    if (lockStorage != null) {
      final original = YubikeyGate.service;
      YubikeyGate.service = (await testLock(lockStorage, enabled: false)).service;
      addTearDown(() => YubikeyGate.service = original);
    }
    await tester.pumpWidget(CoconutWalletApp(realmManager: RealmManager()));
    tester
        .widget<StartScreen>(find.byType(StartScreen))
        .onComplete(retryUnreadableLock ? AppEntryFlow.yubikey : AppEntryFlow.pinCheck);
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    if (lockStorage != null) {
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text(t.yubikey_lock.errors.storage_error), findsOneWidget);
      lockStorage.failReads = false;
      biometricReply.complete(false);
      final retry = find.text(t.yubikey_lock.retry).hitTestable();
      expect(retry, findsOneWidget);
      await tester.tap(retry);
      for (var frame = 0; frame < 12; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
    final pin = find.byType(PinCheckScreen);
    expect(pin, findsOneWidget);
    if (cleanupSucceeds) {
      final network = tester.element(pin).read<ConnectivityProvider>();
      await tester.pump();
      expect(network.isInternetOff, isTrue);
    }
    final manager = tester.element(pin).read<RealmManager>();
    addTearDown(manager.dispose);
    return manager;
  }

  Future<void> expectRetry(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PinCheckScreen), findsNothing);
    expect(find.byType(HomeScreen), findsNothing);
    expect(find.descendant(of: find.byType(StartScreen), matching: find.byType(FixedBottomButton)), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  testWidgets('forgotten PIN cleanup offers retry on failure and enters home when the in-flight reset finishes', (
    tester,
  ) async {
    final oldReminders = GoalReminderScheduler.instance;
    GoalReminderScheduler.instance = _Reminders();
    addTearDown(() => GoalReminderScheduler.instance = oldReminders);
    Future<void> confirmReset({
      bool dismiss = false,
      bool authenticateDuringReset = false,
      bool succeeds = false,
    }) async {
      final manager = await openPin(tester, cleanupSucceeds: succeeds);
      bulkReply = Completer<void>();
      await tester.tap(find.text(t.forgot_password));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.alert.forgot_password.btn_reset));
      await tester.pump();
      expect(bulkCalls, 1);
      if (dismiss) {
        await tester.tap(find.text(t.cancel));
        await tester.pumpAndSettle();
        expect(find.byType(PinCheckScreen), findsOneWidget);
      }
      if (authenticateDuringReset) {
        tester.widget<PinInputPad>(find.byType(PinInputPad)).onKeyTap('bio');
        await tester.pump();
        biometricReply.complete(true);
        await tester.pump();
        expect(find.byType(StartScreen), findsOneWidget);
        expect(manager.hasPendingWalletReset, isTrue);
        expect(find.byType(HomeScreen), findsNothing);
        expect(find.byType(FixedBottomButton), findsNothing);
      }
      bulkReply!.complete();
      if (succeeds) {
        // Let the photo directory lookup complete on the real event loop.
        for (var i = 0; i < 60 && manager.hasPendingWalletReset; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        }
        expect(manager.hasPendingWalletReset, isFalse);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(bulkCalls, 1);
      } else {
        await expectRetry(tester);
        expect(bulkCalls, 1);
        expect(manager.realm.find<RealmWalletReset>(0), isNotNull);
        expect(manager.realm.all<RealmWalletBase>(), isEmpty);
        await tester.tap(find.text(t.retry));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await expectRetry(tester);
        expect(bulkCalls, 2);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 400));
    }

    await confirmReset();
    await confirmReset(dismiss: true);
    await confirmReset(dismiss: true, authenticateDuringReset: true);
    await confirmReset(dismiss: true, authenticateDuringReset: true, succeeds: true);
  });

  testWidgets('a successful biometric result reaches the caller after its in-app PIN sheet closes', (tester) async {
    await openPin(tester);
    final navigator = Navigator.of(tester.element(find.byType(PinCheckScreen)));
    var completions = 0;
    for (final alreadyDisposed in [true, false]) {
      biometricReply = Completer<bool>();
      navigator.push(MaterialPageRoute<void>(builder: (_) => PinCheckScreen(onComplete: () => completions++)));
      await tester.pumpAndSettle();
      tester.widget<PinInputPad>(find.byType(PinInputPad)).onKeyTap('bio');
      await tester.pump();
      navigator.pop();
      if (alreadyDisposed) await tester.pumpAndSettle();
      biometricReply.complete(true);
      await tester.pumpAndSettle();
      expect(completions, alreadyDisposed ? 1 : 2);
      expect(find.byType(PinCheckScreen), findsOneWidget);
      expect(navigator.canPop(), isFalse);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  for (final biometrics in [false, true]) {
    testWidgets('late ${biometrics ? "biometric" : "PIN"} success after S1 cannot open home', (tester) async {
      final manager = await openPin(tester);
      final pad = tester.widget<PinInputPad>(find.byType(PinInputPad));
      if (biometrics) {
        pad.onKeyTap('bio');
      } else {
        for (final digit in '1234'.split('')) {
          pad.onKeyTap(digit);
        }
      }
      await tester.pump();
      expect(verifying, isTrue);
      manager.reset(pendingSecureCleanup: true);
      await expectLater(YubikeyLockRepository().clearWithWallet(), throwsA(isA<PlatformException>()));
      expect(bulkCalls, 1);
      expect(manager.realm.find<RealmWalletReset>(0), isNotNull);
      if (biometrics) {
        biometricReply.complete(true);
      } else {
        pinReply.complete(generateHashString('1234'));
      }
      await expectRetry(tester);
      await tester.pumpWidget(const SizedBox());
    });
  }

  // The cleanup tests above use the process-wide lock queue from their fake clock.
  for (final retryUnreadableLock in [false, true]) {
    testWidgets('Round 10: one correct startup PIN after an app switch | storage retry $retryUnreadableLock', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await openPin(tester, retryUnreadableLock: retryUnreadableLock);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      final pad = tester.widget<PinInputPad>(find.byType(PinInputPad));
      for (final digit in '1234'.split('')) {
        pad.onKeyTap(digit);
      }
      await tester.pump();
      expect(verifying, isTrue);
      pinReply.complete(generateHashString('1234'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(PinCheckScreen), findsNothing);
      expect(find.text(t.yubikey_lock.retry), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
