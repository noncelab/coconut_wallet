import 'dart:async';

import 'package:coconut_wallet/app.dart' show AppEntryFlow;
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/visibility_provider.dart';
import 'package:coconut_wallet/screens/common/pin_check_screen.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/onboarding/yubikey_start_lock_screen.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/widgets/features/auth/pin/key_button.dart';
import 'package:coconut_wallet/widgets/features/auth/pin/pin_input_pad.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../fixtures/yubikey/yubikey_fakes.dart';

class _Visibility extends Fake with ChangeNotifier implements VisibilityProvider {
  int count = 1;

  @override
  int get walletCount => count;
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  String get language => 'kr';
}

class _Auth extends Fake with ChangeNotifier implements AuthProvider {
  bool pinSet = true;
  bool biometricsValid = false;
  Completer<bool>? biometrics;
  int biometricCalls = 0;

  /// 지갑 초기화: 실제처럼 유비키 잠금 자료를 지우고 PIN을 없앤다. 끝나는 때는 시험이 정한다.
  late YubikeyLockService lock;
  Completer<void>? resetGate;
  int resetCalls = 0;

  /// PIN 확인이 끝나는 때를 시험이 정한다.
  Completer<bool>? pinReply;
  int pinChecks = 0;

  /// 시작 PIN 화면의 생체 키. 넣으면 숫자판에 생체 키가 생기고, 답은 시험이 정한다.
  Completer<bool>? biometricKey;
  int biometricKeyCalls = 0;

  /// 지갑 초기화가 끝까지 가지 못한다(지갑 자료는 지워졌고 보안 저장소 정리가 남음).
  bool resetFails = false;

  @override
  Future<void> resetPassword() async {
    resetCalls++;
    await resetGate?.future;
    if (resetFails) throw StateError('cleanup pending');
    await lock.clearForWalletReset();
    pinSet = false;
  }

  @override
  bool get isAuthEnabled => pinSet;

  @override
  Future<PinStored> readPinStored() async => pinSet ? PinStored.present : PinStored.absent;

  @override
  bool get isBiometricsAuthEnabled => false;

  @override
  Future<bool> isBiometricsAuthValid() {
    biometricCalls++;
    return biometrics?.future ?? Future.value(biometricsValid);
  }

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
    biometricKey == null ? '' : 'bio',
    '0',
    '<',
  ];

  @override
  Future<bool> verifyPin(String inputPin) {
    pinChecks++;
    return pinReply?.future ?? Future.value(inputPin == '0000');
  }

  @override
  Future<bool> authenticateWithBiometrics({bool isSave = false}) {
    biometricKeyCalls++;
    return biometricKey!.future;
  }

  // 시작 PIN 화면은 앱으로 돌아올 때 기기의 생체 인증 상태를 다시 본다.
  @override
  Future<void> checkDeviceBiometrics() async {}
}

void main() {
  late FakeLockStorage storage;
  late FakeYubikeyNative hardware;
  late _Visibility visibility;
  late _Auth auth;
  late int resetFailures;
  late int unlocked;

  int keyRequests() => hardware.calls.where((call) => call.method == 'authenticate').length;

  // 연결 시트와 로딩 표시가 계속 돌아서 pumpAndSettle을 쓸 수 없다. 시트의 확인 표시, 시트 닫힘, PIN 페이드까지 넉넉히 민다.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  void lockTest(String name, Future<void> Function(WidgetTester tester) run, {bool enabled = true}) {
    testWidgets(name, (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      LocaleSettings.setLocaleSync(AppLocale.ko);
      storage = FakeLockStorage();
      hardware = FakeYubikeyNative()..install();
      final lock = await testLock(storage, enabled: enabled);
      hardware.calls.clear();
      visibility = _Visibility();
      auth = _Auth()..lock = lock.service;
      resetFailures = 0;
      unlocked = 0;
      final original = YubikeyGate.service;
      YubikeyGate.service = lock.service;
      try {
        await run(tester);
      } finally {
        YubikeyGate.service = original;
        debugDefaultTargetPlatformOverride = null;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }
    });
  }

  /// 첫 화면만 그린다.
  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<VisibilityProvider>.value(value: visibility),
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PreferenceProvider>.value(value: _Preferences()),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          home: YubikeyStartLockScreen(
            onComplete: (flow) {
              expectSync(flow, AppEntryFlow.main);
              unlocked++;
            },
            onResetFailed: () => resetFailures++,
          ),
        ),
      ),
    );
  }

  Future<void> open(WidgetTester tester) async {
    await show(tester);
    await settle(tester);
  }

  Future<void> enterPin(WidgetTester tester, String digit) async {
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.text(digit));
      await tester.pump();
    }
    await settle(tester);
  }

  /// 시작 PIN 화면이 얼마나 나타났는지(0 = 안 보임, 1 = 다 보임)
  double pinOpacity(WidgetTester tester) =>
      tester.widget<Opacity>(find.ancestor(of: find.byType(PinCheckScreen), matching: find.byType(Opacity))).opacity;

  /// 연결 시트가 아니라 잠금 화면 자신이 보여 주는 글
  Finder noticeText(String text) => find.descendant(of: find.byType(YubikeyStartLockScreen), matching: find.text(text));

  /// 시작 PIN 화면에 지금 들어가 있는 숫자
  String pinInput(WidgetTester tester) => tester.widget<PinInputPad>(find.byType(PinInputPad)).pin;

  void leave(WidgetTester tester) {
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  void comeBack(WidgetTester tester) {
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  void leaveAndReturn(WidgetTester tester) {
    leave(tester);
    comeBack(tester);
  }

  /// 시작 PIN 화면에서 [비밀번호가 기억나지 않나요?] → [다시 설정]을 누른 상태
  Future<void> confirmReset(WidgetTester tester) async {
    auth.resetGate = Completer<void>();
    await open(tester);
    expect(find.byType(PinCheckScreen), findsOneWidget);
    await tester.tap(find.text(t.forgot_password));
    await settle(tester);
    await tester.tap(find.text(t.alert.forgot_password.btn_reset).last);
    await tester.pump();
    expect(auth.resetCalls, 1);
  }

  lockTest('asks the key on its own once, then the start PIN, and opens main once after both', (tester) async {
    await open(tester);
    expect(keyRequests(), 1);
    expect(find.byType(PinCheckScreen), findsOneWidget);
    expect(unlocked, 0);
    expect(pinOpacity(tester), 1);

    await enterPin(tester, '0');
    expect(unlocked, 1);
    expect(keyRequests(), 1);
  });

  lockTest('a wrong start PIN keeps the attempt rule and stays locked', (tester) async {
    await open(tester);
    await enterPin(tester, '1');
    expect(find.text(t.errors.pin_check_error.trial_count(count: 2)), findsOneWidget);
    expect(unlocked, 0);
  });

  lockTest('leaving the app during the start PIN goes back to the key and never opens main', (tester) async {
    await open(tester);
    expect(find.byType(PinCheckScreen), findsOneWidget);

    leaveAndReturn(tester);
    await settle(tester);
    expect(find.byType(PinCheckScreen), findsNothing);
    expect(find.text(t.yubikey_lock.retry), findsOneWidget);
    expect(unlocked, 0);
    // 취소 뒤에는 사용자가 다시 눌러야 유비키부터 다시 한다.
    expect(keyRequests(), 1);

    await tester.tap(find.text(t.yubikey_lock.retry));
    await settle(tester);
    expect(keyRequests(), 2);
    expect(find.byType(PinCheckScreen), findsOneWidget);
    expect(unlocked, 0);
  });

  lockTest('biometrics after the key open main without the PIN pad', (tester) async {
    auth.biometricsValid = true;
    await open(tester);
    expect(unlocked, 1);
    expect(keyRequests(), 1);
    expect(find.byType(PinCheckScreen), findsNothing);
  });

  lockTest('a biometric success that arrives after leaving the app does not open main', (tester) async {
    auth.biometrics = Completer<bool>();
    await open(tester);
    expect(auth.biometricCalls, 1);

    leaveAndReturn(tester);
    auth.biometrics!.complete(true);
    await settle(tester);
    expect(unlocked, 0);
    expect(find.text(t.yubikey_lock.retry), findsOneWidget);
  });

  lockTest('with no wallet the key alone opens main, as the existing shortcut does', (tester) async {
    visibility.count = 0;
    await open(tester);
    expect(keyRequests(), 1);
    expect(unlocked, 1);
    expect(auth.biometricCalls, 0);
  });

  lockTest('a key failure shows its reason and stays locked until the user retries', (tester) async {
    hardware.error = PlatformException(code: 'TIMEOUT');
    await open(tester);
    expect(find.text(t.yubikey_lock.errors.timeout), findsOneWidget);
    expect(unlocked, 0);
    expect(auth.biometricCalls, 0);
    await settle(tester);
    expect(keyRequests(), 1);

    hardware.error = null;
    auth.biometricsValid = true;
    await tester.tap(find.text(t.yubikey_lock.retry));
    await settle(tester);
    expect(keyRequests(), 2);
    expect(unlocked, 1);
  });

  lockTest('closing the key sheet stays locked without a message', (tester) async {
    hardware.hold = Completer<void>();
    await open(tester);
    expect(find.byType(YubikeyConnectSheet), findsOneWidget);
    await tester.tap(find.text(t.cancel));
    await settle(tester);
    expect(find.byType(YubikeyConnectSheet), findsNothing);
    expect(find.text(t.yubikey_lock.connect), findsOneWidget);
    expect(unlocked, 0);
  });

  lockTest('an unreadable lock record stays locked with the storage reason', (tester) async {
    storage.failReads = true;
    await open(tester);
    expect(find.text(t.yubikey_lock.errors.storage_error), findsOneWidget);
    expect(hardware.calls, isEmpty);
    expect(unlocked, 0);
  });

  lockTest('a wallet reset confirmed on the start PIN opens main once the reset has finished', (tester) async {
    await confirmReset(tester);
    expect(unlocked, 0);
    auth.resetGate!.complete();
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(unlocked, 1);
    expect(find.text(t.alert.forgot_password.btn_reset), findsNothing);
  });

  // 게이트는 자기 인증이 연 화면만 닫는다. 시작 PIN 화면의 초기화 팝업은 PIN 화면의 것이다.
  lockTest('a wallet reset that finishes while the app is away closes its own popup and opens main', (tester) async {
    await confirmReset(tester);
    leave(tester);
    await tester.pump(const Duration(milliseconds: 100));
    auth.resetGate!.complete();
    await tester.pump(const Duration(milliseconds: 100));
    comeBack(tester);
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(YubikeyStartLockScreen), findsOneWidget);
    expect(find.text(t.alert.forgot_password.btn_reset), findsNothing);
    expect(unlocked, 1);
    expect(keyRequests(), 1);
  });

  lockTest('a wallet reset confirmed before leaving the app opens main only after it has finished', (tester) async {
    await confirmReset(tester);
    leaveAndReturn(tester);
    await settle(tester);
    expect(unlocked, 0);
    auth.resetGate!.complete();
    await settle(tester);
    if (find.text(t.yubikey_lock.retry).evaluate().isNotEmpty) {
      await tester.tap(find.text(t.yubikey_lock.retry));
      await settle(tester);
    }

    expect(tester.takeException(), isNull);
    expect(unlocked, 1);
    expect(find.text(t.alert.forgot_password.btn_reset), findsNothing);
  });

  // 초기화가 끝까지 가지 못하면 홈을 열지 않고 앱에 알린다. 앱은 정리 재시도 화면으로 보낸다.
  lockTest('a wallet reset that fails is handed to the app and never opens main', (tester) async {
    auth.resetFails = true;
    await confirmReset(tester);
    auth.resetGate!.complete();
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(resetFailures, 1);
    expect(unlocked, 0);
    expect(find.text(t.alert.forgot_password.btn_reset), findsNothing);
  });

  // 기존 시작 PIN은 앱을 켠 동안 3회다. 유비키를 다시 대도 새로 3회가 생기지 않는다.
  lockTest('three wrong start PINs stay spent after leaving the app and passing the key again', (tester) async {
    await open(tester);
    for (var i = 0; i < 3; i++) {
      await enterPin(tester, '1');
    }
    expect(find.text(t.errors.pin_check_error.failed), findsOneWidget);

    leaveAndReturn(tester);
    await settle(tester);
    await tester.tap(find.text(t.yubikey_lock.retry));
    await settle(tester);
    expect(keyRequests(), 2);
    expect(find.byType(PinCheckScreen), findsOneWidget);
    expect(find.text(t.errors.pin_check_error.failed), findsOneWidget);

    await enterPin(tester, '0');
    expect(unlocked, 0);
  });

  lockTest('a biometric failure that arrives after leaving the app does not bring up the PIN pad', (tester) async {
    auth.biometrics = Completer<bool>();
    await open(tester);
    expect(auth.biometricCalls, 1);
    leaveAndReturn(tester);
    await settle(tester);
    expect(find.text(t.yubikey_lock.retry), findsOneWidget);

    auth.biometrics!.complete(false);
    await settle(tester);
    expect(find.byType(PinCheckScreen), findsNothing);
    expect(find.text(t.yubikey_lock.retry), findsOneWidget);
    expect(unlocked, 0);

    // 다시 시도하면 유비키부터 다시 하고, 맞는 PIN으로 들어간다.
    auth.biometrics = null;
    await tester.tap(find.text(t.yubikey_lock.retry));
    await settle(tester);
    expect(keyRequests(), 2);
    await enterPin(tester, '0');
    expect(unlocked, 1);
  });

  // 시작 PIN 화면은 남겨 두지만(3회 제한), 입력하던 숫자는 시도마다 비운다.
  lockTest('a digit typed before leaving the app is not part of the PIN typed after the key again', (tester) async {
    await open(tester);
    await tester.tap(find.text('2'));
    await tester.pump();
    expect(pinInput(tester), '2');

    leaveAndReturn(tester);
    await settle(tester);
    await tester.tap(find.text(t.yubikey_lock.retry));
    await settle(tester);
    expect(pinInput(tester), isEmpty);

    await enterPin(tester, '0');
    expect(find.text(t.errors.pin_check_error.trial_count(count: 2)), findsNothing);
    expect(unlocked, 1);
  });

  // 취소 뒤에는 사용자가 [다시 시도]를 눌러야 유비키를 다시 묻는다. 끝난 시도의 PIN이 늦게 맞아도 마찬가지다.
  lockTest('a start PIN verified after leaving the app does not ask the key again on its own', (tester) async {
    await open(tester);
    auth.pinReply = Completer<bool>();
    await enterPin(tester, '0');
    expect(auth.pinChecks, 1);

    leaveAndReturn(tester);
    await settle(tester);
    expect(find.text(t.yubikey_lock.retry), findsOneWidget);
    auth.pinReply!.complete(true);
    await settle(tester);
    expect(keyRequests(), 1);
    expect(unlocked, 0);

    // 다시 누르면 유비키부터 다시 하고, 비어 있는 PIN 화면에 다시 넣어야 들어간다.
    auth.pinReply = null;
    await tester.tap(find.text(t.yubikey_lock.retry));
    await settle(tester);
    expect(keyRequests(), 2);
    expect(pinInput(tester), isEmpty);
    expect(unlocked, 0);
    await enterPin(tester, '0');
    expect(unlocked, 1);
  });

  // 취소와 같은 순간(다음 화면이 그려지기 전)에 도착한 PIN 성공도 마찬가지다.
  lockTest('a start PIN verified in the same moment as the cancel does not ask the key again', (tester) async {
    await open(tester);
    auth.pinReply = Completer<bool>();
    await enterPin(tester, '0');
    expect(auth.pinChecks, 1);

    leaveAndReturn(tester);
    await tester.idle();
    auth.pinReply!.complete(true);
    await settle(tester);
    expect(keyRequests(), 1);
    expect(unlocked, 0);
    expect(find.text(t.yubikey_lock.retry), findsOneWidget);
  });

  // PIN·생체의 성공은 그것을 요청한 시도에만 닿는다. 다음 시도는 자기 PIN·생체를 다시 받는다.
  lockTest('a start PIN verified late does not pass the next attempt in its place', (tester) async {
    await open(tester);
    auth.pinReply = Completer<bool>();
    await enterPin(tester, '0');
    expect(auth.pinChecks, 1);

    leaveAndReturn(tester);
    await settle(tester);
    await tester.tap(find.text(t.yubikey_lock.retry));
    await settle(tester);
    expect(keyRequests(), 2);
    expect(find.byType(PinCheckScreen), findsOneWidget);

    auth.pinReply!.complete(true);
    await settle(tester);
    expect(unlocked, 0);

    auth.pinReply = null;
    await enterPin(tester, '0');
    expect(unlocked, 1);
  });

  lockTest('the biometric key of the start PIN, answered late, does not pass the next attempt in its place', (
    tester,
  ) async {
    auth.biometricKey = Completer<bool>();
    await open(tester);
    await tester.tap(find.byWidgetPredicate((widget) => widget is KeyButton && widget.keyValue == 'bio'));
    await tester.pump();
    expect(auth.biometricKeyCalls, 1);

    leaveAndReturn(tester);
    await settle(tester);
    await tester.tap(find.text(t.yubikey_lock.retry));
    await settle(tester);
    expect(keyRequests(), 2);
    expect(find.byType(PinCheckScreen), findsOneWidget);

    auth.biometricKey!.complete(true);
    await settle(tester);
    expect(unlocked, 0);

    await enterPin(tester, '0');
    expect(unlocked, 1);
  });

  // 시도하는 동안에는 바탕만 둔다. 연결 시트나 애플 NFC 시트가 잠금 안내의 아이콘·글자를 반쯤 가리지 않고,
  // 처음 뜰 때 [다시 시도]가 켜졌다 꺼지지도 않는다.
  lockTest('the lock notice is on screen only while no attempt runs', (tester) async {
    hardware.hold = Completer<void>();
    await show(tester);
    expect(find.text(t.yubikey_lock.title), findsNothing);
    expect(find.text(t.yubikey_lock.retry), findsNothing);

    await settle(tester);
    expect(find.byType(YubikeyConnectSheet), findsOneWidget);
    expect(find.text(t.yubikey_lock.title), findsNothing);
    expect(find.text(t.yubikey_lock.retry), findsNothing);

    await tester.tap(find.text(t.cancel));
    await settle(tester);
    expect(find.text(t.yubikey_lock.title), findsOneWidget);
    expect(find.text(t.yubikey_lock.retry), findsOneWidget);

    // [다시 시도]를 누르면 안내가 한 번에 사라지지 않고 옅어지며 나가고, 연결 시트는 그 뒤에 올라온다.
    await tester.tap(find.text(t.yubikey_lock.retry));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(t.yubikey_lock.title), findsOneWidget);
    expect(find.byType(YubikeyConnectSheet), findsNothing);
    await settle(tester);
    expect(find.byType(YubikeyConnectSheet), findsOneWidget);
    expect(keyRequests(), 2);
    expect(find.text(t.yubikey_lock.title), findsNothing);

    // 기다리는 유비키 요청을 닫고 끝낸다. 게이트는 한 번에 하나라서, 남겨 두면 다음 시험이 취소된다.
    await tester.tap(find.text(t.cancel));
    await settle(tester);
    expect(find.text(t.yubikey_lock.retry), findsOneWidget);
  });

  lockTest('timeout retry fades out the failure before a slower connection sheet entrance', (tester) async {
    hardware.hold = Completer<void>();
    await open(tester);
    hardware.elapse(const Duration(seconds: 60));
    await settle(tester);
    final copy = t.yubikey_lock;
    expect(find.text(copy.errors.timeout), findsOneWidget);
    await tester.tap(find.text(copy.retry));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.text(copy.errors.timeout), findsOneWidget);
    expect(find.byType(YubikeyConnectSheet), findsNothing);
    expect(keyRequests(), 1);

    for (var i = 0; i < 15 && find.byType(YubikeyConnectSheet).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    final route = ModalRoute.of(tester.element(find.byType(YubikeyConnectSheet)))!;
    expect(find.text(copy.errors.timeout), findsNothing);
    expect(route.transitionDuration.inMilliseconds, greaterThanOrEqualTo(480));
    await tester.pump(const Duration(milliseconds: 300));
    expect(route.animation!.isCompleted, isFalse);
    await settle(tester);
    expect(route.animation!.isCompleted, isTrue);
    expect(keyRequests(), 2);
    await tester.tap(find.text(t.cancel));
    await settle(tester);
  });

  for (final viewport in [const Size(800, 600), const Size(400, 844)]) {
    lockTest('fast retry failure waits for the timeout notice to leave (${viewport.height}dp tall)', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = viewport;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      hardware.hold = Completer<void>();
      await open(tester);
      hardware.elapse(const Duration(seconds: 60));
      await settle(tester);
      final copy = t.yubikey_lock;
      final timeout = noticeText(copy.errors.timeout);
      final failure = noticeText(copy.errors.storage_error);
      expect(timeout, findsOneWidget);
      storage.failReads = true;

      bool isVisible(Finder notice) {
        final fades = find.ancestor(of: notice, matching: find.byType(FadeTransition));
        return notice.evaluate().isNotEmpty &&
            tester.widgetList<FadeTransition>(fades).every((fade) => fade.opacity.value > 0);
      }

      await tester.tap(find.text(copy.retry));
      await tester.pump();
      for (var ms = 0; ms <= 840; ms += 40) {
        expect(isVisible(timeout) && isVisible(failure), isFalse, reason: 'retry +${ms}ms');
        await tester.pump(const Duration(milliseconds: 40));
      }

      expect(timeout, findsNothing);
      expect(isVisible(failure), isTrue);
      expect(find.byType(YubikeyConnectSheet), findsNothing);
      expect(keyRequests(), 1);
      expect(unlocked, 0);
    });
  }

  lockTest('while biometrics is pending after the key, the notice says the key is verified and offers no retry', (
    tester,
  ) async {
    auth.biometrics = Completer<bool>();
    await open(tester);
    expect(auth.biometricCalls, 1);
    expect(find.byType(YubikeyConnectSheet), findsNothing);
    expect(find.text(t.yubikey_lock.title), findsOneWidget);
    expect(find.text(t.yubikey_lock.key_verified), findsOneWidget);
    expect(find.text(t.yubikey_lock.connect), findsNothing);
    // [다시 시도]는 자리만 남고 보이지도 눌리지도 않는다.
    expect(find.text(t.yubikey_lock.retry).hitTestable(), findsNothing);

    auth.biometrics!.complete(true);
    await settle(tester);
    expect(unlocked, 1);
  });

  lockTest('when biometrics fails after the key, the verified notice gives way to the start PIN', (tester) async {
    auth.biometrics = Completer<bool>();
    await open(tester);
    expect(find.text(t.yubikey_lock.key_verified), findsOneWidget);

    auth.biometrics!.complete(false);
    await settle(tester);
    expect(find.byType(PinCheckScreen), findsOneWidget);
    expect(find.text(t.yubikey_lock.key_verified), findsNothing);
    await enterPin(tester, '0');
    expect(unlocked, 1);
  });

  // 유비키를 묻지 않은 시도(지갑 초기화로 잠금이 지워진 뒤 등)는 확인했다고 말하지 않는다.
  lockTest('an attempt that never asked the key does not say it was verified', enabled: false, (tester) async {
    auth.biometrics = Completer<bool>();
    await open(tester);
    expect(auth.biometricCalls, 1);
    expect(keyRequests(), 0);
    expect(find.text(t.yubikey_lock.key_verified), findsNothing);

    auth.biometrics!.complete(true);
    await settle(tester);
    expect(unlocked, 1);
  });

  lockTest('the start PIN fades in after the key instead of popping in', (tester) async {
    hardware.hold = Completer<void>();
    await open(tester);
    hardware.hold!.complete();
    // 연결 시트가 다 내려간 뒤에 PIN 화면이 나타나기 시작한다.
    var frames = 0;
    while (find.byType(PinCheckScreen).evaluate().isEmpty && frames++ < 40) {
      await tester.pump(const Duration(milliseconds: 16));
      // 생체 인증을 기다리지 않을 때는 잠금 화면에 "유비키를 확인했어요"가 스치지 않고 바로 PIN이 나타난다.
      // (연결 시트는 닫히기 전에 같은 문구를 잠깐 보여 준다.)
      expect(noticeText(t.yubikey_lock.key_verified), findsNothing);
    }
    expect(find.byType(YubikeyConnectSheet), findsNothing);
    expect(pinOpacity(tester), lessThan(0.5));
    await settle(tester);
    expect(pinOpacity(tester), 1);

    await enterPin(tester, '0');
    expect(unlocked, 1);
  });

  group('room above the connect sheet', () {
    void screen(WidgetTester tester, Size size, {double textScale = 1}) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }

    Rect titleRect(WidgetTester tester) => tester.getRect(noticeText(t.yubikey_lock.title));

    // 390 × 844: 연결 시트 위에 아이콘과 제목이 들어갈 자리가 남는다. 기다리는 동안에도 다 보이고, 상태가 바뀌어도 그 자리다.
    lockTest('the icon and title stay whole above the sheet, in one place, through the attempt', (tester) async {
      screen(tester, const Size(390, 844));
      hardware.hold = Completer<void>();
      await show(tester);
      expect(noticeText(t.yubikey_lock.title), findsOneWidget);
      expect(find.text(t.yubikey_lock.retry).hitTestable(), findsNothing);

      await settle(tester);
      final sheetTop = tester.getRect(find.byType(BottomSheet)).top;
      final icon = tester.getRect(
        find.descendant(of: find.byType(YubikeyStartLockScreen), matching: find.byType(SvgPicture)),
      );
      final title = titleRect(tester);
      expect(icon.top, greaterThanOrEqualTo(24));
      expect(title.bottom, lessThanOrEqualTo(sheetTop - 24));
      expect(noticeText(t.yubikey_lock.connect), findsNothing);

      // 취소: 아이콘과 제목은 그 자리 그대로이고, 안내와 [다시 시도]가 나타난다.
      await tester.tap(find.text(t.cancel));
      await settle(tester);
      expect(titleRect(tester), title);
      expect(noticeText(t.yubikey_lock.connect), findsOneWidget);
      expect(find.text(t.yubikey_lock.retry).hitTestable(), findsOneWidget);

      // 다시 시도: 아이콘과 제목은 남고, 안내가 다 사라진 뒤에 시트가 올라온다.
      await tester.tap(find.text(t.yubikey_lock.retry));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(YubikeyConnectSheet), findsNothing);
      expect(titleRect(tester), title);
      await settle(tester);
      expect(find.byType(YubikeyConnectSheet), findsOneWidget);
      expect(titleRect(tester), title);
      expect(noticeText(t.yubikey_lock.connect), findsNothing);

      // 통과: 같은 자리에 "유비키를 확인했어요"가 더해진다.
      auth.biometrics = Completer<bool>();
      hardware.hold!.complete();
      await settle(tester);
      expect(find.byType(YubikeyConnectSheet), findsNothing);
      expect(titleRect(tester), title);
      expect(noticeText(t.yubikey_lock.key_verified), findsOneWidget);
      auth.biometrics!.complete(true);
      await settle(tester);
      expect(unlocked, 1);
    });

    // 글자가 커지면 시트도 커진다(heightFor). 자리가 모자라면 기다리는 동안 바탕만 둔다.
    lockTest('with large text the taller sheet leaves no room, so the screen stays plain while the key is awaited', (
      tester,
    ) async {
      screen(tester, const Size(390, 844), textScale: 2);
      hardware.hold = Completer<void>();
      await open(tester);
      expect(find.byType(YubikeyConnectSheet), findsOneWidget);
      expect(noticeText(t.yubikey_lock.title), findsNothing);

      await tester.tap(find.text(t.cancel));
      await settle(tester);
      expect(noticeText(t.yubikey_lock.title), findsOneWidget);
      expect(find.text(t.yubikey_lock.retry).hitTestable(), findsOneWidget);
    });
  });
}
