import 'dart:async';
import 'dart:convert';

import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/screens/common/flutter_hot_wallet_authenticator.dart';
import 'package:coconut_wallet/screens/common/pin_check_screen.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/send/hot_wallet_passphrase_input_sheet.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_sheet.dart';
import 'package:flutter/cupertino.dart' show CupertinoTextField;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../fixtures/yubikey/yubikey_fakes.dart';
import '../safety/safety_test_harness.dart' show findText;

/// 잠금 레코드 읽기가 끝나는 때를 시험이 정할 수 있는 저장소
class _SlowLockStorage extends FakeLockStorage {
  Completer<void>? nextRead;

  @override
  Future<String?> read({required String key}) async {
    await nextRead?.future;
    return super.read(key: key);
  }
}

class _Auth extends Fake with ChangeNotifier implements AuthProvider {
  bool pinSet = false;
  int biometricCalls = 0;

  /// 생체 인증의 답. [pending]이 있으면 그 답을 기다린다.
  bool biometricsValid = true;
  Completer<bool>? pending;

  @override
  bool get isAuthEnabled => pinSet;

  @override
  Future<bool> isBiometricsAuthValid() {
    biometricCalls++;
    return pending?.future ?? Future.value(biometricsValid);
  }

  // PIN 시트가 뜰 때 필요한 것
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
    '',
    '0',
    '<',
  ];
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  String get language => 'kr';
}

void main() {
  testWidgets('visibility button sits at the field edge and toggles masking in place', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCoconutThemeData(),
        home: Scaffold(
          body: HotWalletPassphraseInputSheet(
            requiresAuthentication: false,
            showIncorrectError: true,
            onAuthenticationStarted: () async {},
            onPassphraseInputResumed: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    final field = find.byType(CupertinoTextField);
    final toggle = find.byType(IconButton);
    final fieldRect = tester.getRect(field);
    expect(tester.getRect(toggle).right, fieldRect.right);
    expect(tester.getCenter(toggle).dy, fieldRect.center.dy);
    expect(tester.widget<CupertinoTextField>(field).obscureText, isTrue);

    await tester.enterText(field, 'test');
    for (final obscured in [false, true]) {
      await tester.tap(toggle);
      await tester.pump();
      final input = tester.widget<CupertinoTextField>(field);
      expect(input.obscureText, obscured);
      expect(input.controller!.text, 'test');
      expect(input.focusNode!.hasFocus, isTrue);
      expect(tester.getRect(toggle).right, fieldRect.right);
    }
  });

  late FakeYubikeyNative hardware;
  late _SlowLockStorage storage;
  late _Auth auth;
  late int stages;
  late int resumed;
  late bool closed;
  HotWalletPassphraseSubmission? result;

  int keyRequests() => hardware.calls.where((call) => call.method == 'authenticate').length;
  EditableText input(WidgetTester tester) => tester.widget<EditableText>(find.byType(EditableText));

  // 연결 시트의 진행 표시가 계속 돌아서 pumpAndSettle을 쓸 수 없다.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  void sheetTest(String name, Future<void> Function(WidgetTester tester) run, {required bool lockOn}) {
    testWidgets(name, (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      LocaleSettings.setLocaleSync(AppLocale.ko);
      hardware = FakeYubikeyNative()..install();
      storage = _SlowLockStorage();
      final lock = await testLock(storage, enabled: lockOn);
      hardware.calls.clear();
      auth = _Auth();
      stages = 0;
      resumed = 0;
      closed = false;
      result = null;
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

  void leaveAndReturn(WidgetTester tester) {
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
  }

  String? submittedText() => result == null ? null : utf8.decode(result!.passphrase);

  Future<void> open(WidgetTester tester, {bool requiresAuthentication = false}) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PreferenceProvider>.value(value: _Preferences()),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await CommonBottomSheets.showBottomSheet<HotWalletPassphraseSubmission>(
                    context: context,
                    screenName: 'passphrase',
                    title: 'passphrase',
                    child: HotWalletPassphraseInputSheet(
                      requiresAuthentication: requiresAuthentication,
                      showIncorrectError: false,
                      onAuthenticationStarted: () async => stages++,
                      onPassphraseInputResumed: () => resumed++,
                    ),
                  );
                  closed = true;
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    await tester.enterText(find.byType(EditableText), 'secret');
    await tester.pump();
  }

  sheetTest(
    'lock on: the shown passphrase is hidden before the key is asked, and the submitted text is what is signed',
    lockOn: true,
    (tester) async {
      await open(tester);
      await tester.tap(find.byType(IconButton));
      await tester.pump();
      expect(input(tester).obscureText, isFalse);

      hardware.hold = Completer<void>();
      await tester.tap(find.text(t.sign));
      // 가려진 화면이 그려지기 전에는 유비키 쪽을 부르지 않는다.
      expect(hardware.calls, isEmpty);
      await tester.pump();
      expect(input(tester).obscureText, isTrue);
      expect(keyRequests(), 0);

      await settle(tester);
      expect(find.byType(YubikeyConnectSheet), findsOneWidget);
      expect(keyRequests(), 1);
      expect(closed, isFalse);

      // PIN이 없어도 유비키는 묻고, 인증하는 동안 입력이 바뀌어도 제출한 글자를 넘긴다.
      input(tester).controller.text = 'changed';
      hardware.hold!.complete();
      await settle(tester);
      expect(closed, isTrue);
      expect(submittedText(), 'secret');
      expect(result!.lockOn, isTrue);
      expect(stages, 0);
    },
  );

  sheetTest(
    'lock on: every submission asks the key again; a cancel is silent and a failure shows its reason once',
    lockOn: true,
    (tester) async {
      auth.pinSet = true;
      await open(tester, requiresAuthentication: true);

      hardware.hold = Completer<void>();
      await tester.tap(find.text(t.sign));
      await settle(tester);
      expect(stages, 1);
      await tester.tap(find.text(t.cancel));
      await settle(tester);
      expect(closed, isFalse);
      expect(resumed, 1);
      expect(findText(t.send_confirm_screen.authentication_failed_title), findsNothing);

      hardware
        ..hold = null
        ..error = PlatformException(code: 'TIMEOUT');
      await tester.tap(find.text(t.sign));
      await settle(tester);
      expect(findText(t.send_confirm_screen.authentication_failed_title), findsOneWidget);
      expect(findText(t.yubikey_lock.errors.timeout), findsOneWidget);
      await tester.tap(findText(t.OK));
      await settle(tester);
      expect(findText(t.yubikey_lock.errors.timeout), findsNothing);
      expect(closed, isFalse);
      expect(resumed, 2);
      // 생체/PIN은 유비키를 통과한 뒤에만 묻는다.
      expect(auth.biometricCalls, 0);

      hardware.error = null;
      await tester.tap(find.text(t.sign));
      await settle(tester);
      expect(keyRequests(), 3);
      expect(auth.biometricCalls, 1);
      expect(closed, isTrue);
      expect(submittedText(), 'secret');
    },
  );

  sheetTest('lock off: nothing changes — no key, and without a PIN the sheet closes at once', lockOn: false, (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text(t.sign));
    await settle(tester);
    expect(closed, isTrue);
    expect(submittedText(), 'secret');
    expect(result!.lockOn, isFalse);
    expect(hardware.calls, isEmpty);
    expect(stages, 0);
    expect(auth.biometricCalls, 0);
  });

  sheetTest('lock off with a PIN: the existing biometrics/PIN alone, as today', lockOn: false, (tester) async {
    auth.pinSet = true;
    await open(tester, requiresAuthentication: true);
    await tester.tap(find.text(t.sign));
    await settle(tester);
    expect(stages, 1);
    expect(auth.biometricCalls, 1);
    expect(closed, isTrue);
    expect(hardware.calls, isEmpty);
  });

  // 니모닉·패스프레이즈 보기와 지갑 전환이 쓰는 공통 인증기에는 유비키를 걸지 않는다(Max 11/18).
  sheetTest('lock on: the shared authenticator alone still asks only biometrics/PIN', lockOn: true, (tester) async {
    auth.pinSet = true;
    await open(tester);
    final context = tester.element(find.byType(HotWalletPassphraseInputSheet));
    expect(await FlutterHotWalletAuthenticator(context).authenticate(), isTrue);
    expect(auth.biometricCalls, 1);
    expect(hardware.calls, isEmpty);
  });

  // 잠금을 읽는 새 대기 동안 시트가 덮이거나 닫혀도, 제출한 값이 다른 화면으로 가지 않는다.
  sheetTest(
    'lock off: a sheet covered while the lock is read hands nothing over and can be submitted again',
    lockOn: false,
    (tester) async {
      await open(tester);
      storage.nextRead = Completer<void>();
      await tester.tap(find.text(t.sign));
      await tester.pump();
      final navigator = Navigator.of(tester.element(find.byType(HotWalletPassphraseInputSheet)));
      final other = MaterialPageRoute<Object?>(builder: (_) => const Scaffold(body: Text('another screen')));
      Object? handedToOther = 'nothing';
      navigator.push(other).then((value) => handedToOther = value);
      await settle(tester);

      storage.nextRead!.complete();
      await settle(tester);
      expect(other.isActive, isTrue);
      expect(handedToOther, 'nothing');
      expect(closed, isFalse);

      navigator.pop();
      await settle(tester);
      await tester.tap(find.text(t.sign));
      await settle(tester);
      expect(closed, isTrue);
      expect(submittedText(), 'secret');
    },
  );

  for (final lockOn in [true, false]) {
    sheetTest(
      'lock ${lockOn ? 'on' : 'off'}: a lock read that fails after the sheet is covered shows no error over that screen',
      lockOn: lockOn,
      (tester) async {
        await open(tester);
        storage.nextRead = Completer<void>();
        await tester.tap(find.text(t.sign));
        await tester.pump();
        final navigator = Navigator.of(tester.element(find.byType(HotWalletPassphraseInputSheet)));
        navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('another screen'))));
        await settle(tester);

        storage.failReads = true;
        storage.nextRead!.complete();
        storage.nextRead = null;
        await settle(tester);
        expect(find.text('another screen'), findsOneWidget);
        expect(findText(t.send_confirm_screen.authentication_failed_title), findsNothing);
        expect(findText(t.yubikey_lock.errors.storage_error), findsNothing);
        expect(closed, isFalse);
        expect(hardware.calls, isEmpty);
        expect(auth.biometricCalls, 0);

        // 덮이지 않았으면 사유를 한 번 알린다.
        navigator.pop();
        await settle(tester);
        await tester.tap(find.text(t.sign));
        await settle(tester);
        expect(findText(t.yubikey_lock.errors.storage_error), findsOneWidget);
        expect(closed, isFalse);
      },
    );
  }

  sheetTest('lock off: closing the sheet while the lock is read ends quietly', lockOn: false, (tester) async {
    await open(tester);
    storage.nextRead = Completer<void>();
    await tester.tap(find.text(t.sign));
    await tester.pump();
    Navigator.of(tester.element(find.byType(HotWalletPassphraseInputSheet))).pop();
    await settle(tester);

    storage.nextRead!.complete();
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(closed, isTrue);
    expect(result, isNull);
    expect(auth.biometricCalls, 0);
  });

  sheetTest('lock on: leaving the app with the PIN sheet open closes that PIN sheet only', lockOn: true, (
    tester,
  ) async {
    auth
      ..pinSet = true
      ..biometricsValid = false;
    await open(tester, requiresAuthentication: true);
    await tester.tap(find.text(t.sign));
    await settle(tester);
    expect(find.byType(PinCheckScreen), findsOneWidget);

    leaveAndReturn(tester);
    await settle(tester);
    expect(find.byType(PinCheckScreen), findsNothing);
    expect(find.byType(HotWalletPassphraseInputSheet), findsOneWidget);
    expect(closed, isFalse);
    expect(resumed, 1);
  });

  sheetTest(
    'lock on: a biometric failure that arrives after leaving the app does not open the PIN sheet',
    lockOn: true,
    (tester) async {
      auth
        ..pinSet = true
        ..pending = Completer<bool>();
      await open(tester, requiresAuthentication: true);
      await tester.tap(find.text(t.sign));
      await settle(tester);
      expect(auth.biometricCalls, 1);

      leaveAndReturn(tester);
      await settle(tester);
      expect(closed, isFalse);
      auth.pending!.complete(false);
      await settle(tester);
      expect(find.byType(PinCheckScreen), findsNothing);
      expect(find.byType(HotWalletPassphraseInputSheet), findsOneWidget);
    },
  );
}
