import 'dart:async';
import 'dart:math';

import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/app/bootstrap/platform_channels.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/view_model/settings/yubikey_management_view_model.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/routes/route_observer.dart';
import 'package:coconut_wallet/screens/common/yubikey_connection.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_enable_screen.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_recovery_code_screen.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/services/security/yubikey_recovery_code.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutPopup;
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_sheet.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_registration_guide.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../fixtures/yubikey/yubikey_fakes.dart';
import '../../../fixtures/yubikey/yubikey_render.dart';

const _iosUsbNfcCopy = '이 유비키는 꽂아서 쓸 수 없어요.\n유비키를 뽑은 뒤 휴대폰 위쪽 뒷면에 대 주세요';

void main() {
  test('the common cancellation copy refers to the key check', () {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    expect(yubikeyErrorMessage(YubikeyError.cancelled), '유비키 확인을 취소했어요.');
  });
  test('setup progress copy describes turning on the lock without terminal punctuation', () {
    for (final locale in AppLocale.values) {
      LocaleSettings.setLocaleSync(locale);
      expect(t.yubikey_lock.setup_in_progress, isNot(matches(r'[.。]$')));
    }
    LocaleSettings.setLocaleSync(AppLocale.ko);
    expect(t.yubikey_lock.setup_in_progress, '유비키 잠금을 켜고 있어요');
  });
  test('iOS fallback follows the sheet heading punctuation in every locale', () {
    for (final locale in AppLocale.values) {
      LocaleSettings.setLocaleSync(locale);
      final heading = t.yubikey_lock.ios_usb_use_nfc;
      expect(heading, isNot(matches(r'[.。]$')), reason: locale.name);
      expect(heading.split('\n').first, matches(r'[.。]$'), reason: locale.name);
    }
    LocaleSettings.setLocaleSync(AppLocale.ko);
  });
  test('settings enrollment can start without Premium in regtest only', () {
    final original = NetworkType.currentNetworkType;
    addTearDown(() => NetworkType.setNetworkType(original));
    for (final network in [NetworkType.mainnet, NetworkType.testnet, NetworkType.regtest]) {
      NetworkType.setNetworkType(network);
      expect(yubikeySubscriptionOk(null), network == NetworkType.regtest);
    }
  });

  late FakeLockStorage storage;
  late FakeYubikeyNative hardware;
  late YubikeyLockService service;
  late YubikeyEnrollmentRequirements requirements;
  late Completer<bool> localAuth;
  late int authenticationStarts;

  void flowTest(String name, Future<void> Function(WidgetTester) run) {
    testWidgets(name, (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      LocaleSettings.setLocaleSync(AppLocale.ko);
      storage = FakeLockStorage();
      hardware = FakeYubikeyNative()..install();
      service = YubikeyLockService.forTesting(
        repository: YubikeyLockRepository(storage: storage),
        platform: YubikeyPlatform.withRandom(Random(4)),
      );
      requirements = (subscriptionIsActive: true, hasPin: true, allHotWalletsBackedUp: true);
      localAuth = Completer<bool>();
      authenticationStarts = 0;
      try {
        await run(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  Future<void> pumpSetup(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
        navigatorObservers: [routeObserver],
        home: YubikeyEnableScreen(
          service: service,
          requirements: () => requirements,
          authenticateLocal: (_) {
            authenticationStarts++;
            return localAuth.future;
          },
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.tap(find.text(label));
    await tester.pump();
    if (label == t.yubikey_lock.recovery.written_down) await tester.pumpAndSettle();
  }

  Future<void> pumpUntilLocalAuth(WidgetTester tester) async {
    for (var frame = 0; frame < 30 && authenticationStarts == 0; frame++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<YubikeyRecoveryCode> reachRecovery(WidgetTester tester) async {
    localAuth.complete(true);
    await pumpSetup(tester);
    await tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
    await tester.pumpAndSettle();
    expect(find.text(t.yubikey_lock.recovery.write_down), findsOneWidget);
    expect(storage.writes, 0);
    return tester.widget<YubikeyRecoveryCodeScreen>(find.byType(YubikeyRecoveryCodeScreen)).draft;
  }

  void holdIosUsbRequest() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    hardware
      ..ios = true
      ..hold = Completer<void>()
      ..response = (call, defaults) => call.method == 'capabilities' ? {...defaults, 'usb': true} : defaults;
  }

  Future<void> pumpKeyCheck(WidgetTester tester, void Function(Future<bool>) onResult) => tester.pumpWidget(
    MaterialApp(
      key: const ValueKey('saved-key-check'),
      theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
      home: Builder(
        builder:
            (context) => Scaffold(
              body: TextButton(
                onPressed:
                    () => onResult(
                      runYubikeyConnection(
                        context,
                        platform: service.platform,
                        isCurrent: () => context.mounted,
                        run: (connection) async {
                          final verified = await service.authenticateKey(
                            ios: connection.ios,
                            isCurrent: connection.isCurrent,
                            onStarted: connection.onStarted,
                          );
                          if (verified) await connection.close();
                          return verified;
                        },
                      ),
                    ),
                child: const Text('Authenticate'),
              ),
            ),
      ),
    ),
  );

  flowTest('requires backups and a PIN before the platform is contacted', (tester) async {
    requirements = (subscriptionIsActive: true, hasPin: false, allHotWalletsBackedUp: false);
    await pumpSetup(tester);
    expect(find.text(t.yubikey_lock.pin_required), findsOneWidget);
    expect(find.text(t.yubikey_lock.backup_required), findsOneWidget);
    await tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
    expect(hardware.calls, isEmpty);
    expect(storage.writes, 0);
  });

  flowTest('Android registration shows both connection captions without a visible alternative label', (tester) async {
    await pumpSetup(tester);
    final copy = t.yubikey_lock;
    final visibleText = tester.widgetList<Text>(find.byType(Text).hitTestable()).map((label) => label.data);
    expect(
      visibleText,
      unorderedEquals([
        copy.title,
        copy.enrollment_flow.step_key,
        '1/4',
        copy.nfc_placement,
        copy.usb_c_guide,
        copy.enrollment_flow.ready_connect,
      ]),
    );
  });

  flowTest('no available transport blocks registration', (tester) async {
    LocaleSettings.setLocaleSync(AppLocale.de);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    hardware
      ..nfcEnabled = false
      ..usb = false;
    await pumpSetup(tester);
    await tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
    await tester.pumpAndSettle();
    final copy = t.yubikey_lock;
    final notice = find.text(copy.errors.nfc_unavailable);
    final guide = find.byType(YubikeyRegistrationGuide);
    expect(guide, findsNothing);
    expect(find.byType(TextButton).hitTestable(), findsNothing);
    expect(tester.widget<Text>(notice).style?.color, tester.element(notice).coconutColors.dangerText);
    expect(find.text(copy.enrollment_flow.reconnect).hitTestable(), findsOneWidget);
    final scrollable = find.ancestor(of: notice, matching: find.byType(Scrollable));
    expect(tester.state<ScrollableState>(scrollable).position.maxScrollExtent, greaterThan(0));
    await tester.ensureVisible(notice);
    await tester.pumpAndSettle();
    expect(notice.hitTestable(), findsOneWidget);
    expect(hardware.calls.map((call) => call.method), ['capabilities']);
    expect(storage.writes, 0);
  });

  flowTest('timeout retry keeps its notice until it fades and then raises the sheet slowly', (tester) async {
    hardware.hold = Completer<void>();
    await pumpSetup(tester);
    final copy = t.yubikey_lock;
    await tap(tester, copy.enrollment_flow.ready_connect);
    await tester.pump(const Duration(milliseconds: 300));
    hardware.elapse(const Duration(seconds: 60));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text(copy.errors.timeout), findsOneWidget);
    final registerCalls = hardware.calls.where((call) => call.method == 'register');
    expect(registerCalls, hasLength(1));
    await tap(tester, copy.enrollment_flow.reconnect);
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.text(copy.errors.timeout), findsOneWidget);
    expect(find.text(copy.enrollment_flow.reconnect).hitTestable(), findsNothing);
    expect(find.byType(YubikeyConnectSheet), findsNothing);
    expect(registerCalls, hasLength(1));

    for (var i = 0; i < 15 && find.byType(YubikeyConnectSheet).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    final route = ModalRoute.of(tester.element(find.byType(YubikeyConnectSheet)))!;
    expect(find.text(copy.errors.timeout), findsNothing);
    expect(route.transitionDuration.inMilliseconds, greaterThanOrEqualTo(480));
    await tester.pump(const Duration(milliseconds: 300));
    expect(route.animation!.isCompleted, isFalse);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(route.animation!.isCompleted, isTrue);
    expect(registerCalls, hasLength(2));
    await tap(tester, t.cancel);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  });

  for (final alreadyEnabled in [false, true]) {
    final reason = alreadyEnabled ? 'already enabled' : 'unreadable storage';
    flowTest('fast retry failure waits for the timeout notice to leave ($reason)', (tester) async {
      hardware.hold = Completer<void>();
      await pumpSetup(tester);
      final copy = t.yubikey_lock;
      await tap(tester, copy.enrollment_flow.ready_connect);
      await tester.pump(const Duration(milliseconds: 300));
      hardware.elapse(const Duration(seconds: 60));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final timeout = find.text(copy.errors.timeout);
      expect(timeout, findsOneWidget);
      if (alreadyEnabled) {
        hardware.hold = null;
        final enrolled = await service.enable(
          registration: const YubikeyRegisterRequest(ios: testAlerts),
          requirements: () => requirements,
          isCurrent: () => true,
          authenticateLocal: () async => true,
          reenterCode: (draft) async => draft.display,
        );
        expect(enrolled, isTrue);
      } else {
        storage.failReads = true;
      }
      final nativeCalls = hardware.calls.length;
      final failure = find.text(alreadyEnabled ? copy.already_enabled : copy.errors.storage_error);

      await tap(tester, copy.enrollment_flow.reconnect);
      for (var ms = 0; ms <= 480; ms += 40) {
        if (timeout.evaluate().isNotEmpty) expect(failure, findsNothing, reason: 'retry +${ms}ms');
        await tester.pump(const Duration(milliseconds: 40));
      }

      expect(timeout, findsNothing);
      expect(failure, findsOneWidget);
      expect(find.byType(YubikeyConnectSheet), findsNothing);
      expect(hardware.calls, hasLength(nativeCalls));
    });
  }

  for (final cancel in [true, false]) {
    flowTest('the reconnect button stays reachable after retry and ${cancel ? 'cancellation' : 'a shorter error'}', (
      tester,
    ) async {
      LocaleSettings.setLocaleSync(AppLocale.de);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      hardware.hold = Completer<void>();
      await pumpSetup(tester);
      final copy = t.yubikey_lock;
      await tap(tester, copy.enrollment_flow.ready_connect);
      await tester.pump(const Duration(milliseconds: 300));
      hardware.elapse(const Duration(seconds: 60));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final timeout = find.text(copy.errors.timeout);
      expect(timeout, findsOneWidget);
      final timeoutHeight = tester.getSize(timeout).height;

      final reconnect = find.text(copy.enrollment_flow.reconnect);
      final footer = tester.getRect(reconnect);
      expect(reconnect.hitTestable(), findsOneWidget);
      expect(find.byType(TextButton).hitTestable(), findsNothing);
      await tap(tester, copy.enrollment_flow.reconnect);
      await tester.pumpAndSettle();
      final sheet = find.byType(YubikeyConnectSheet);
      expect(ModalRoute.of(tester.element(sheet))!.animation!.isCompleted, isTrue);
      if (cancel) {
        await tap(tester, t.cancel);
      } else {
        hardware.error = PlatformException(code: YubikeyError.alreadyRegistered.code);
        hardware.hold!.complete();
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(tester.getRect(reconnect), footer);
      expect(sheet, findsNothing);
      final notice = find.text(cancel ? copy.setup_cancelled : copy.errors.already_registered);
      expect(notice, findsOneWidget);
      expect(tester.getSize(notice).height, lessThan(timeoutHeight));
    });
  }

  flowTest('NFC disabled with USB available shows both the NFC setting hint and USB instructions', (tester) async {
    hardware
      ..nfcEnabled = false
      ..hold = Completer<void>();
    await pumpSetup(tester);
    await tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.textContaining('NFC'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(YubikeyConnectSheet), matching: find.text(t.yubikey_lock.usb_c_guide)),
      findsOneWidget,
    );
    expect(find.byType(CoconutUnderlinedButton), findsOneWidget);
    await tap(tester, t.cancel);
    hardware.hold!.complete();
    await tester.pumpAndSettle();
  });

  for (final error in [YubikeyError.invalidResponse, YubikeyError.unsupportedKey, YubikeyError.alreadyRegistered]) {
    flowTest('failed native register/confirmation (${error.code}) never starts local auth', (tester) async {
      hardware.error = PlatformException(code: error.code, details: {'reason': 'confirmFailed'});
      await pumpSetup(tester);
      await tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
      await tester.pumpAndSettle();
      await tester.pump();
      final errors = t.yubikey_lock.errors;
      expect(
        find.text(switch (error) {
          YubikeyError.unsupportedKey => errors.unsupported_key,
          YubikeyError.alreadyRegistered => errors.already_registered,
          _ => errors.invalid_response,
        }),
        findsOneWidget,
      );
      expect(authenticationStarts, 0);
      expect(storage.writes, 0);
    });
  }

  flowTest('native events control NFC and USB instructions, then cancellation ignores late success', (tester) async {
    hardware
      ..hold = Completer<void>()
      ..deliverLateReply = true;
    await pumpSetup(tester);
    await tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final requestId = service.platform.activeRequestId!;
    hardware.emit('other-request', 'reading', transport: 'nfc');
    await tester.pump();
    expect(find.text(t.yubikey_lock.nfc_reading), findsNothing);
    hardware.emit(requestId, 'connected', transport: 'nfc');
    hardware.emit(requestId, 'reading', transport: 'nfc');
    await tester.pumpAndSettle();
    expect(find.text(t.yubikey_lock.nfc_reading), findsOneWidget);
    hardware.emit(requestId, 'touchRequired', transport: 'usb');
    await tester.pumpAndSettle();
    expect(find.text(t.yubikey_lock.usb_touch), findsOneWidget);
    await tap(tester, t.cancel);
    hardware.hold!.complete();
    await tester.pumpAndSettle();
    await tester.pump();
    final copy = t.yubikey_lock;
    final notice = find.text(copy.setup_cancelled);
    final guide = find.byType(YubikeyRegistrationGuide);
    expect(guide, findsNothing);
    expect(find.byType(TextButton).hitTestable(), findsNothing);
    expect(tester.widget<Text>(notice).style?.color, tester.element(notice).coconutColors.secondaryText);
    expect(find.text(copy.enrollment_flow.reconnect).hitTestable(), findsOneWidget);
    expect(find.text(copy.retry), findsNothing);
    expect(authenticationStarts, 0);
    expect(storage.writes, 0);
  });

  flowTest('local authentication cancellation issues no draft', (tester) async {
    localAuth.complete(false);
    await pumpSetup(tester);
    await tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
    await tester.pumpAndSettle();
    expect(authenticationStarts, 1);
    expect(find.byType(YubikeyRecoveryCodeScreen), findsNothing);
    expect(storage.writes, 0);
  });

  for (final error in [YubikeyError.cancelled, YubikeyError.timeout]) {
    flowTest('the connection error offers a retry after ${error.code}', (tester) async {
      hardware.hold = Completer<void>();
      await pumpSetup(tester);
      final copy = t.yubikey_lock;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 8000));
      await tester.pump(const Duration(milliseconds: 460));
      expect(find.text(copy.recovery.confirm_code), findsNothing);
      expect(find.text('확인하면 잠금이 켜져요.'), findsOneWidget);
      expect(hardware.calls.where((call) => call.method == 'register'), isEmpty);
      await tap(tester, copy.enrollment_flow.ready_connect);
      await tester.pumpAndSettle();
      hardware.error = PlatformException(code: error.code);
      hardware.hold!.complete();
      final notice = find.text(error == YubikeyError.cancelled ? copy.setup_cancelled : copy.errors.timeout);
      for (var frame = 0; frame < 12 && notice.evaluate().isEmpty; frame++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(notice, findsOneWidget);
      expect(find.text(copy.setup_lock_guide), findsNothing);
      expect(find.text(copy.enrollment_flow.reconnect), findsOneWidget);
      expect(find.byType(TextButton).hitTestable(), findsNothing);
    });
  }

  flowTest('a slow local check shows progress before a recovery draft can open', (tester) async {
    await pumpSetup(tester);
    final copy = t.yubikey_lock;
    await tap(tester, copy.enrollment_flow.ready_connect);
    await pumpUntilLocalAuth(tester);
    expect(authenticationStarts, 1);
    expect(find.textContaining(copy.enrollment_flow.auth_status), findsOneWidget);
    expect(find.byType(InlineLoadingIndicator), findsNothing);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(InlineLoadingIndicator), findsOneWidget);
    expect(find.text(copy.enrollment_flow.ready_connect), findsNothing);
    expect(find.byType(YubikeyRecoveryCodeScreen), findsNothing);
    expect(storage.writes, 0);

    localAuth.complete(true);
    await tester.pumpAndSettle();
    expect(find.byType(YubikeyRecoveryCodeScreen), findsOneWidget);
    expect(storage.writes, 0);
  });

  flowTest('a slow save shows progress after the recovery code was confirmed', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final draft = await reachRecovery(tester);
    final resultCallback = tester.widget<YubikeyRecoveryCodeScreen>(find.byType(YubikeyRecoveryCodeScreen)).onConfirmed;
    final copy = t.yubikey_lock;
    final correct = draft.display;
    storage
      ..writeGate = Completer<void>()
      ..writeStarted = Completer<void>();
    await tap(tester, copy.recovery.written_down);
    await tester.pumpAndSettle();
    final input = find.byType(EditableText);
    await tester.enterText(input, correct);
    final controller = tester.widget<CoconutTextField>(find.byType(CoconutTextField)).controller;
    await tap(tester, t.confirm);
    await tester.pump();
    expect(find.text(t.confirm).hitTestable(), findsOneWidget);
    expect(controller.text, correct);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(controller.text, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 500));
    expect(storage.writeStarted!.isCompleted, isTrue);
    expect(find.text(copy.setup_in_progress), findsOneWidget);
    expect(find.byType(InlineLoadingIndicator), findsOneWidget);
    expect(find.text(copy.title), findsNothing);
    expect(find.byType(EditableText), findsNothing);
    expect(find.text(copy.enrollment_flow.ready_connect), findsNothing);
    expect(storage.writes, 0);
    final recoveryScreen = find.byType(YubikeyRecoveryCodeScreen);
    await Navigator.of(tester.element(recoveryScreen)).maybePop();
    await tester.pump();
    expect(recoveryScreen, findsOneWidget);

    storage.writeGate!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text(copy.enabled), findsOneWidget);
    expect(find.text(copy.setup_in_progress), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text(copy.enabled), findsOneWidget);
    expect(() => resultCallback(correct), returnsNormally);
    expect(storage.writes, 1);
  });

  for (final duringCapabilities in [true, false]) {
    flowTest('navigation cancels key setup before native register (capabilities: $duringCapabilities)', (tester) async {
      final caps = Completer<void>();
      hardware.hold = Completer<void>();
      if (duringCapabilities) {
        hardware.response =
            (call, defaults) => call.method == 'capabilities' ? caps.future.then((_) => defaults) : defaults;
      }
      await pumpSetup(tester);
      final navigator = Navigator.of(tester.element(find.byType(YubikeyEnableScreen)));
      final other = MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Notification destination')));
      if (!duringCapabilities) {
        storage.onRead = () {
          if (storage.reads == 1) unawaited(navigator.push(other));
        };
      }
      await tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
      if (duringCapabilities) {
        expect(hardware.calls.map((call) => call.method), ['capabilities']);
        unawaited(navigator.push(other));
        await tester.pumpAndSettle();
        caps.complete();
      }
      await tester.pumpAndSettle();
      expect(other.isCurrent, isTrue);
      expect(find.byType(YubikeyConnectSheet, skipOffstage: false), findsNothing);
      expect(hardware.calls.where((call) => call.method == 'register'), isEmpty);
      expect(authenticationStarts, 0);
      expect(storage.writes, 0);
    });
  }

  flowTest('an iOS USB event after a deep link cancels the key request without opening a sheet', (tester) async {
    holdIosUsbRequest();
    await pumpSetup(tester);
    final navigator = Navigator.of(tester.element(find.byType(YubikeyEnableScreen)));
    await tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
    await tester.pumpAndSettle();
    final id = service.platform.activeRequestId!;
    final deepLink = MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Deep link destination')));
    unawaited(navigator.push(deepLink));
    await tester.pumpAndSettle();
    hardware.emit(id, 'connected', transport: 'usb');
    await tester.pumpAndSettle();
    expect(deepLink.isCurrent, isTrue);
    expect(find.byType(YubikeyConnectSheet, skipOffstage: false), findsNothing);
    expect(hardware.calls.where((call) => call.method == 'cancel'), hasLength(1));
    hardware.hold!.complete();
    await tester.pumpAndSettle();
    expect(authenticationStarts, 0);
    expect(storage.writes, 0);
  });

  flowTest('inactive can return, but local authentication succeeding after background cannot issue a draft', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    hardware.ios = true;
    await pumpSetup(tester);
    await tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
    await pumpUntilLocalAuth(tester);
    expect(authenticationStarts, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    localAuth.complete(true);
    await tester.pumpAndSettle();
    expect(find.byType(YubikeyRecoveryCodeScreen), findsNothing);
    expect(storage.writes, 0);
  });

  flowTest('iPhone NFC uses localized Apple alerts and waits for resume before local authentication', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    hardware
      ..ios = true
      ..hold = Completer<void>();
    await pumpSetup(tester);
    await tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
    await tester.pumpAndSettle();
    expect(find.byType(YubikeyConnectSheet), findsNothing);
    final args = hardware.calls.singleWhere((call) => call.method == 'register').arguments as Map;
    final copy = t.yubikey_lock;
    expect(args['ios'], {
      'alertWaiting': copy.ios_waiting,
      'alertReading': copy.nfc_reading,
      'alertDone': copy.key_verified,
      'alertFailed': copy.ios_failed,
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    hardware.hold!.complete();
    await tester.pumpAndSettle();
    expect(authenticationStarts, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpUntilLocalAuth(tester);
    expect(authenticationStarts, 1);
    localAuth.complete(false);
    await tester.pumpAndSettle();
    expect(storage.writes, 0);
  });

  for (final usbEnabled in [false, true]) {
    flowTest('iPhone guide shows both choices and the live connection honors USB capability $usbEnabled', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      hardware
        ..ios = true
        ..hold = Completer<void>()
        ..response = (call, defaults) => call.method == 'capabilities' ? {...defaults, 'usb': usbEnabled} : defaults;
      await pumpSetup(tester);
      final copy = t.yubikey_lock;
      expect(find.text(copy.ios_nfc_guide), findsOneWidget);
      expect(find.text(copy.usb_c_guide), findsOneWidget);
      expect(hardware.calls, isEmpty);

      await tap(tester, copy.enrollment_flow.ready_connect);
      await tester.pumpAndSettle();
      expect(find.byType(YubikeyConnectSheet), findsNothing);
      hardware.emit(service.platform.activeRequestId!, 'connected', transport: 'usb');
      await tester.pumpAndSettle();
      expect(find.byType(YubikeyConnectSheet), usbEnabled ? findsOneWidget : findsNothing);

      localAuth.complete(false);
      hardware.hold!.complete();
      await tester.pumpAndSettle();
      expect(authenticationStarts, 1);
    });
  }

  flowTest('iOS USB noFido2 lets registration retry by NFC from the same sheet', (tester) async {
    holdIosUsbRequest();
    final copy = t.yubikey_lock;
    final sheet = find.byType(YubikeyConnectSheet);
    await pumpSetup(tester);
    await tap(tester, copy.enrollment_flow.ready_connect);
    await tester.pumpAndSettle();
    final failedId = service.platform.activeRequestId!;
    hardware.emit(failedId, 'connected', transport: 'usb');
    await tester.pumpAndSettle();
    final sheetRoute = ModalRoute.of(tester.element(sheet));
    final sheetBounds = tester.getRect(sheet);

    hardware.error = PlatformException(code: 'UNSUPPORTED_KEY', details: {'reason': 'noFido2'});
    hardware.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.descendant(of: sheet, matching: find.text(_iosUsbNfcCopy)), findsOneWidget);
    expect(find.text(copy.errors.unsupported_key), findsNothing);
    expect(ModalRoute.of(tester.element(sheet)), same(sheetRoute));
    expect(tester.getRect(sheet), sheetBounds);
    expect(service.platform.activeRequestId, isNull);
    expect(hardware.calls.where((call) => call.method == 'register'), hasLength(1));
    expect(authenticationStarts, 0);
    expect(storage.writes, 0);

    hardware
      ..error = null
      ..hold = Completer<void>();
    await tap(tester, copy.retry);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    final retryId = service.platform.activeRequestId!;
    expect(retryId, isNot(failedId));
    final registrations = hardware.calls.where((call) => call.method == 'register').toList();
    expect(registrations, hasLength(2));
    final firstArgs = registrations.first.arguments as Map;
    final retryArgs = registrations.last.arguments as Map;
    expect(retryArgs['clientDataHash'], isNot(firstArgs['clientDataHash']));
    expect(retryArgs['confirmClientDataHash'], isNot(firstArgs['confirmClientDataHash']));
    hardware.emit(retryId, 'connected', transport: 'nfc');
    hardware.hold!.complete();
    await tester.pumpAndSettle();
    expect(authenticationStarts, 1);
    localAuth.complete(false);
    await tester.pumpAndSettle();
    expect(storage.writes, 0);
  });

  for (final timing in ['before the error', 'while waiting for retry', 'when the sheet is removed']) {
    flowTest('iOS USB fallback cancelled $timing releases the registration attempt', (tester) async {
      holdIosUsbRequest();
      final copy = t.yubikey_lock;
      final sheet = find.byType(YubikeyConnectSheet);
      await pumpSetup(tester);
      final navigator = Navigator.of(tester.element(find.byType(YubikeyEnableScreen)));
      await tap(tester, copy.enrollment_flow.ready_connect);
      await tester.pumpAndSettle();
      final first = service.platform.activeRequestId!;
      hardware.emit(first, 'connected', transport: 'usb');
      await tester.pumpAndSettle();
      final sheetRoute = ModalRoute.of(tester.element(sheet))!;
      final coveringRoute = MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Next page')));
      Future<void> cover() async {
        unawaited(navigator.push(coveringRoute));
        await tester.pumpAndSettle();
      }

      if (timing == 'before the error') await cover();
      hardware.error = PlatformException(code: 'UNSUPPORTED_KEY', details: {'reason': 'noFido2'});
      hardware.hold!.complete();
      await tester.pumpAndSettle();
      if (timing != 'before the error') {
        expect(find.text(copy.ios_usb_use_nfc).hitTestable(), findsOneWidget);
        if (timing == 'when the sheet is removed') {
          navigator.removeRoute(sheetRoute);
        } else {
          await cover();
        }
        await tester.pumpAndSettle();
      }
      expect(find.byType(YubikeyConnectSheet, skipOffstage: false), findsNothing);
      expect(authenticationStarts, 0);
      if (coveringRoute.isCurrent) navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text(copy.setup_cancelled), findsOneWidget);
      hardware
        ..error = null
        ..hold = Completer<void>();
      await tap(tester, copy.enrollment_flow.reconnect);
      await tester.pumpAndSettle();
      expect(hardware.calls.where((call) => call.method == 'register'), hasLength(2));
      expect(service.platform.activeRequestId, isNot(first));
      hardware.error = PlatformException(code: 'CANCELLED');
      hardware.hold!.complete();
      await tester.pumpAndSettle();
      expect(storage.writes, 0);
    });
  }

  for (final (isIos, transport, reason) in [
    (false, 'usb', 'noFido2'),
    (true, null, 'noFido2'),
    (true, 'nfc', 'noFido2'),
    (true, 'usb', 'alwaysUv'),
  ]) {
    flowTest('USB NFC guidance is limited to iOS USB noFido2 ($isIos, $transport, $reason)', (tester) async {
      if (isIos) {
        holdIosUsbRequest();
      } else {
        hardware.hold = Completer<void>();
      }
      await pumpSetup(tester);
      await tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
      await tester.pumpAndSettle();
      if (transport != null) {
        hardware.emit(service.platform.activeRequestId!, 'connected', transport: transport);
        await tester.pump();
      }
      hardware.error = PlatformException(code: 'UNSUPPORTED_KEY', details: {'reason': reason});
      hardware.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(YubikeyConnectSheet), findsNothing);
      expect(find.text(t.yubikey_lock.errors.unsupported_key), findsOneWidget);
      expect(find.text(_iosUsbNfcCopy), findsNothing);
      expect(authenticationStarts, 0);
    });
  }

  for (final background in [false, true]) {
    flowTest('an iOS USB fallback can end without retrying (background: $background)', (tester) async {
      holdIosUsbRequest();
      await pumpSetup(tester);
      await tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
      await tester.pumpAndSettle();
      // Native sends connected before replying, even if Flutter has not drawn the USB sheet yet.
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        eventChannelYubikey,
        const StandardMethodCodec().encodeSuccessEnvelope({
          'requestId': service.platform.activeRequestId!,
          'phase': 'connected',
          'transport': 'usb',
        }),
        null,
      );
      hardware.error = PlatformException(code: 'UNSUPPORTED_KEY', details: {'reason': 'noFido2'});
      hardware.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text(_iosUsbNfcCopy), findsOneWidget);
      if (background) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      } else {
        await tap(tester, t.cancel);
      }
      await tester.pumpAndSettle();
      expect(find.byType(YubikeyConnectSheet), findsNothing);
      expect(find.text(t.yubikey_lock.setup_cancelled), findsOneWidget);
      expect(hardware.calls.where((call) => call.method == 'register'), hasLength(1));
      expect(authenticationStarts, 0);
      expect(storage.writes, 0);
    });
  }

  for (final missing in ['PIN', 'backup', 'Premium']) {
    flowTest('commit rechecks $missing after a complete and correct re-entry', (tester) async {
      final draft = await reachRecovery(tester);
      final correct = draft.display;
      final copy = t.yubikey_lock;
      await tap(tester, copy.recovery.written_down);
      requirements = (
        subscriptionIsActive: missing != 'Premium',
        hasPin: missing != 'PIN',
        allHotWalletsBackedUp: missing != 'backup',
      );
      await tester.enterText(find.byType(EditableText), correct);
      await tap(tester, t.confirm);
      await tester.pumpAndSettle();
      expect(
        find.text(switch (missing) {
          'PIN' => copy.pin_required,
          'backup' => copy.backup_required,
          _ => copy.premium_required,
        }),
        findsOneWidget,
      );
      expect(storage.writes, 0);
      expect(() => draft.display, throwsStateError);
    });
  }

  flowTest('a storage write failure never reports success', (tester) async {
    final draft = await reachRecovery(tester);
    final current = draft.display;
    storage.rejectWrite = true;
    await tap(tester, t.yubikey_lock.recovery.written_down);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), current);
    final controller = tester.widget<CoconutTextField>(find.byType(CoconutTextField)).controller;
    await tap(tester, t.confirm);
    await tester.pumpAndSettle();
    expect(find.text(t.yubikey_lock.errors.storage_error), findsOneWidget);
    expect(find.text(t.yubikey_lock.enabled), findsNothing);
    expect(controller.text, isEmpty);
    expect(await service.read().then((state) => state.isEnabled), isFalse);
  });

  flowTest('fast confirmation stays disabled until the enabled title has entered', (tester) async {
    final draft = await reachRecovery(tester);
    final copy = t.yubikey_lock;
    await tap(tester, copy.recovery.written_down);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), draft.display);
    final confirm = find.text(t.confirm);
    await tester.tap(confirm);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(storage.writes, 1);
    expect(tester.widget<InlineActionButton>(find.byType(InlineActionButton)).isActive, isFalse);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.text(copy.enabled).hitTestable(), findsOneWidget);
    expect(tester.widget<InlineActionButton>(find.byType(InlineActionButton)).isActive, isTrue);
  });

  flowTest('the shared connection runs a saved-key assertion and reports its result', (tester) async {
    final draft = await reachRecovery(tester);
    final correct = draft.display;
    await tap(tester, t.yubikey_lock.recovery.written_down);
    await tester.enterText(find.byType(EditableText), correct);
    await tap(tester, t.confirm);
    await tester.pumpAndSettle();
    expect(find.text(t.yubikey_lock.enabled), findsOneWidget);
    hardware
      ..signCount = 1
      ..hold = Completer<void>();
    late Future<bool> result;
    await pumpKeyCheck(tester, (outcome) => result = outcome);
    await tap(tester, 'Authenticate');
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(YubikeyConnectSheet), findsOneWidget);
    hardware.hold!.complete();
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    expect(find.byType(YubikeyConnectSheet), findsNothing);
    expect(hardware.calls.where((call) => call.method == 'authenticate'), hasLength(1));
  });

  flowTest('iOS USB noFido2 lets a saved-key assertion retry by NFC', (tester) async {
    final draft = await reachRecovery(tester);
    final correct = draft.display;
    await tap(tester, t.yubikey_lock.recovery.written_down);
    await tester.enterText(find.byType(EditableText), correct);
    await tap(tester, t.confirm);
    await tester.pumpAndSettle();
    holdIosUsbRequest();
    late Future<bool> result;
    await pumpKeyCheck(tester, (outcome) => result = outcome.onError<YubikeyPlatformException>((_, _) => false));
    await tap(tester, 'Authenticate');
    await tester.pumpAndSettle();
    final failedId = service.platform.activeRequestId!;
    hardware.emit(failedId, 'connected', transport: 'usb');
    hardware.emit(failedId, 'touchRequired', transport: 'usb');
    await tester.pumpAndSettle();
    hardware.error = PlatformException(code: 'UNSUPPORTED_KEY', details: {'reason': 'noFido2'});
    hardware.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text(_iosUsbNfcCopy), findsOneWidget);
    expect(hardware.calls.where((call) => call.method == 'authenticate'), hasLength(1));
    expect(storage.writes, 1);

    hardware
      ..error = null
      ..hold = Completer<void>()
      ..signCount = 1;
    await tap(tester, t.yubikey_lock.retry);
    await tester.pumpAndSettle();
    final retryId = service.platform.activeRequestId!;
    expect(retryId, isNot(failedId));
    hardware.emit(retryId, 'connected', transport: 'nfc');
    hardware.hold!.complete();
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    expect(find.byType(YubikeyConnectSheet), findsNothing);
    expect(hardware.calls.where((call) => call.method == 'authenticate'), hasLength(2));
  });

  flowTest('a different iOS USB key keeps the wrong-key error', (tester) async {
    final draft = await reachRecovery(tester);
    final correct = draft.display;
    await tap(tester, t.yubikey_lock.recovery.written_down);
    await tester.enterText(find.byType(EditableText), correct);
    await tap(tester, t.confirm);
    await tester.pumpAndSettle();
    holdIosUsbRequest();
    YubikeyError? error;
    await pumpKeyCheck(tester, (outcome) {
      unawaited(
        outcome.onError<YubikeyPlatformException>((failure, _) {
          error = failure.error;
          return false;
        }),
      );
    });
    await tap(tester, 'Authenticate');
    await tester.pumpAndSettle();
    hardware.emit(service.platform.activeRequestId!, 'connected', transport: 'usb');
    await tester.pumpAndSettle();
    hardware.error = PlatformException(code: 'NO_MATCHING_CREDENTIAL');
    hardware.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(YubikeyConnectSheet), findsNothing);
    expect(error, YubikeyError.noMatchingCredential);
    expect(yubikeyErrorMessage(error!), t.yubikey_lock.errors.wrong_key);
    expect(hardware.calls.where((call) => call.method == 'authenticate'), hasLength(1));
  });

  flowTest('malformed and old codes do not activate; the current 32 characters activate once', (tester) async {
    final draft = await reachRecovery(tester);
    final recovery = t.yubikey_lock.recovery;
    final old = draft.display;
    for (var i = 0; i < 6; i++) {
      await tap(tester, recovery.new_code);
      await tester.pumpAndSettle();
      await tap(tester, i == 0 ? t.cancel : t.confirm);
      await tester.pumpAndSettle();
      if (i == 0) expect(draft.display, old);
    }
    final correct = draft.display.toLowerCase().replaceAll('0', 'o').replaceAll('1', 'l').replaceAll('-', ' \n');
    expect(draft.display, isNot(old));
    await tap(tester, recovery.written_down);
    final input = find.byType(EditableText);
    await tester.enterText(input, '1234');
    await tap(tester, t.confirm);
    expect(find.text(recovery.invalid_format), findsOneWidget);
    expect(storage.writes, 0);
    await tester.enterText(input, old);
    await tap(tester, t.confirm);
    expect(find.text(recovery.incorrect), findsOneWidget);
    expect(storage.writes, 0);
    await tester.enterText(input, correct);
    await tap(tester, t.confirm);
    await tester.pumpAndSettle();
    expect(find.text(t.yubikey_lock.enabled), findsOneWidget);
    expect(storage.writes, 1);
    expect(await service.read().then((state) => state.isEnabled), isTrue);
    expect(() => draft.display, throwsStateError);
  });

  flowTest('real background discards the active code with a reroll popup open', (tester) async {
    final draft = await reachRecovery(tester);
    final recovery = t.yubikey_lock.recovery;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byType(YubikeyRecoveryCodeScreen), findsOneWidget);
    await tap(tester, recovery.new_code);
    await tester.pumpAndSettle();
    expect(find.byType(CoconutPopup), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(YubikeyRecoveryCodeScreen), findsNothing);
    expect(find.byType(CoconutPopup), findsNothing);
    expect(() => draft.display, throwsStateError);
    expect(storage.writes, 0);
  });

  flowTest('the app observer keeps an owned popup and discards a draft when another route covers it', (tester) async {
    final draft = await reachRecovery(tester);
    final displayed = draft.display;
    final recovery = t.yubikey_lock.recovery;
    await tap(tester, recovery.new_code);
    await tester.pumpAndSettle();
    expect(find.byType(CoconutPopup), findsOneWidget);
    expect(draft.display == displayed, isTrue);
    await tap(tester, t.cancel);
    await tester.pumpAndSettle();
    final navigator = Navigator.of(tester.element(find.byType(YubikeyRecoveryCodeScreen)));
    unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Other route')))));
    await tester.pumpAndSettle();
    expect(find.text('Other route'), findsOneWidget);
    expect(find.byType(YubikeyRecoveryCodeScreen, skipOffstage: false), findsNothing);
    expect(() => draft.display, throwsStateError);
    expect(storage.writes, 0);
  });

  flowTest('re-entry uses the app text field without keyboard learning', (tester) async {
    await reachRecovery(tester);
    await tap(tester, t.yubikey_lock.recovery.written_down);
    expect(find.byType(CoconutTextField), findsOneWidget);
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.enableIMEPersonalizedLearning, isFalse);
    expect(editable.smartDashesType, SmartDashesType.disabled);
    expect(editable.smartQuotesType, SmartQuotesType.disabled);
  });

  for (final changeTextScale in [true, false]) {
    final change = changeTextScale ? 'the text scale' : 'the viewport width';
    flowTest('registration remeasures the notice area when $change changes', (tester) async {
      await tester.runAsync(loadYubikeyRenderFonts);
      LocaleSettings.setLocaleSync(AppLocale.de);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      hardware.hold = Completer<void>();
      await pumpSetup(tester);
      final copy = t.yubikey_lock;

      Future<void> advanceAnimations() async {
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      Future<void> cancelConnection() async {
        expect(find.byType(YubikeyConnectSheet), findsOneWidget);
        await tap(tester, t.cancel);
        await advanceAnimations();
        expect(find.byType(YubikeyConnectSheet), findsNothing);
        expect(find.text(copy.setup_cancelled), findsOneWidget);
      }

      ScrollPosition scrollPosition() {
        final scroll = find.ancestor(of: find.text(copy.enrollment_flow.step_key), matching: find.byType(Scrollable));
        return tester.state<ScrollableState>(scroll).position;
      }

      await tap(tester, copy.enrollment_flow.ready_connect);
      await tester.pump(const Duration(milliseconds: 300));
      hardware.elapse(const Duration(seconds: 60));
      await advanceAnimations();
      expect(find.text(copy.errors.timeout), findsOneWidget);
      final position = scrollPosition();
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      await tap(tester, copy.enrollment_flow.reconnect);
      await advanceAnimations();
      await cancelConnection();

      if (changeTextScale) {
        tester.platformDispatcher.textScaleFactorTestValue = 1;
      } else {
        tester.view.physicalSize = const Size(460, 700);
      }
      await tester.pump();
      expect(scrollPosition(), same(position));
      final resizedExtent = position.maxScrollExtent;

      // A fresh cancellation at the new dimensions gives the natural scroll extent.
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpSetup(tester);
      await tap(tester, copy.enrollment_flow.ready_connect);
      await advanceAnimations();
      await cancelConnection();
      final naturalExtent = scrollPosition().maxScrollExtent;
      if (changeTextScale) expect(naturalExtent, 0);
      expect(resizedExtent, closeTo(naturalExtent, 0.01));
    });
  }
}
