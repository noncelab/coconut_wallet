import 'dart:async';

import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/screens/common/yubikey_connection.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/services/security/yubikey_recovery_code.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutPopup;
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../fixtures/yubikey/yubikey_fakes.dart';

/// 잠금 레코드 읽기가 끝나는 때를 시험이 정할 수 있는 저장소
class _SlowLockStorage extends FakeLockStorage {
  Completer<void>? nextRead;

  @override
  Future<String?> read({required String key}) async {
    await nextRead?.future;
    return super.read(key: key);
  }
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  String get language => 'kr';
}

void main() {
  late _SlowLockStorage storage;
  late FakeYubikeyNative hardware;
  late YubikeyLockService service;
  late String code;
  late BuildContext host;
  late VoidCallback action;
  late Completer<bool> local;
  late int localCalls;
  late int keysBeforeLocal;

  int keyRequests() => hardware.calls.where((call) => call.method == 'authenticate').length;
  int cancels() => hardware.calls.where((call) => call.method == 'cancel').length;

  /// 기존 생체/PIN 자리. 답이 이미 있으면 생체 인증처럼 시트 없이 끝나고, 아니면 PIN 시트처럼 답과 함께 닫힌다.
  /// 공통 인증기처럼, 올린 PIN 시트를 게이트에 알린다.
  Future<bool> authenticate(YubikeyLocalStep step) async {
    localCalls++;
    keysBeforeLocal = keyRequests();
    if (local.isCompleted) return local.future;
    final sheet = ModalBottomSheetRoute<void>(builder: (_) => const Text('pin sheet'), isScrollControlled: false);
    final navigator = Navigator.of(host)..push(sheet);
    step.openedSheet();
    try {
      return await local.future;
    } finally {
      if (sheet.isActive) navigator.removeRoute(sheet);
    }
  }

  void gateTest(String name, Future<void> Function(WidgetTester tester) run, {bool enabled = true}) {
    testWidgets(name, (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      LocaleSettings.setLocaleSync(AppLocale.ko);
      storage = _SlowLockStorage();
      hardware = FakeYubikeyNative()..install();
      final lock = await testLock(storage, enabled: enabled);
      service = lock.service;
      code = lock.code;
      hardware.calls.clear();
      local = Completer<bool>();
      localCalls = 0;
      keysBeforeLocal = -1;
      final original = YubikeyGate.service;
      YubikeyGate.service = service;
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
            home: Builder(
              builder: (context) {
                host = context;
                return Scaffold(body: TextButton(onPressed: () => action(), child: const Text('host')));
              },
            ),
          ),
        );
        await run(tester);
      } finally {
        YubikeyGate.service = original;
        debugDefaultTargetPlatformOverride = null;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }
    });
  }

  /// 연결 시트의 진행 표시가 계속 돌아서 pumpAndSettle을 쓸 수 없다. 시트 여닫이와 확인 표시(0.36초)보다 넉넉히 민다.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// 화면의 버튼으로 시작한다. 테스트 본문에서 바로 부르면, 펌프 도중에 도는 가짜 저장소의 expect를 flutter_test가 막는다.
  Future<Future<YubikeyGateResult?> Function()> press(
    WidgetTester tester,
    Future<YubikeyGateResult> Function() gate,
  ) async {
    YubikeyGateResult? result;
    action = () => gate().then((value) => result = value);
    await tester.tap(find.text('host'));
    return () async {
      await settle(tester);
      return result;
    };
  }

  Future<Future<YubikeyGateResult?> Function()> start(
    WidgetTester tester, {
    bool localWhenOff = true,
    bool Function()? isCurrent,
    Future<void> Function()? beforeKey,
    Future<void>? cancelled,
  }) => press(
    tester,
    () => YubikeyGate.run(
      host,
      local: authenticate,
      localWhenOff: localWhenOff,
      isCurrent: isCurrent,
      beforeKey: beforeKey,
      cancelled: cancelled,
    ),
  );

  /// 시작해서 끝까지 펌프한 결과
  Future<YubikeyGateResult> finish(
    WidgetTester tester, {
    bool localWhenOff = true,
    Future<void> Function()? beforeKey,
  }) async => (await (await start(tester, localWhenOff: localWhenOff, beforeKey: beforeKey))())!;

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

  Future<YubikeyLockState> record() => service.read();

  group('lock on', () {
    gateTest('asks the key first, then biometrics/PIN, and passes only after both', (tester) async {
      hardware.hold = Completer<void>();
      final result = await start(tester);
      expect(await result(), isNull);
      expect(find.byType(YubikeyConnectSheet), findsOneWidget);
      expect(keyRequests(), 1);
      expect(localCalls, 0);

      hardware.hold!.complete();
      expect(await result(), isNull);
      expect(find.byType(YubikeyConnectSheet), findsNothing);
      expect(localCalls, 1);
      expect(keysBeforeLocal, 1);

      local.complete(true);
      final passed = (await result())!;
      expect(passed.outcome, YubikeyGateOutcome.passed);
      expect(passed.lockOn, isTrue);
      expect(keyRequests(), 1);
    });

    gateTest('a biometric/PIN failure is a failure without a reason', (tester) async {
      local.complete(false);
      final failed = await finish(tester);
      expect(failed.outcome, YubikeyGateOutcome.failed);
      expect(failed.message, isNull);
      expect(failed.lockOn, isTrue);
    });

    gateTest('a biometric/PIN error is a failure without a key reason', (tester) async {
      final result = await start(tester);
      expect(await result(), isNull);
      local.completeError(StateError('biometrics'));
      final failed = (await result())!;
      expect(failed.outcome, YubikeyGateOutcome.failed);
      expect(failed.message, isNull);
    });

    for (final error in [
      YubikeyError.timeout,
      YubikeyError.tagLost,
      YubikeyError.noMatchingCredential,
      YubikeyError.upMissing,
      YubikeyError.invalidResponse,
      YubikeyError.busy,
      YubikeyError.usbPermissionDenied,
      YubikeyError.internal,
    ]) {
      gateTest('a key failure (${error.code}) reports its reason and never reaches biometrics/PIN', (tester) async {
        final before = await record();
        hardware.error = PlatformException(code: error.code);
        final failed = await finish(tester);
        expect(failed.outcome, YubikeyGateOutcome.failed);
        expect(failed.message, yubikeyErrorMessage(error));
        expect(localCalls, 0);
        expect(find.byType(YubikeyConnectSheet), findsNothing);
        final after = await record();
        expect(after.isEnabled, isTrue);
        expect(after.credentials.map((c) => c.key.id), before.credentials.map((c) => c.key.id));
        expect(after.recovery!.hash, before.recovery!.hash);

        // 다시 시도는 새 요청이다.
        hardware.error = null;
        local.complete(true);
        expect((await finish(tester)).isPassed, isTrue);
        final requests = hardware.calls.where((call) => call.method == 'authenticate').toList();
        expect(requests, hasLength(2));
        expect((requests[0].arguments as Map)['requestId'], isNot((requests[1].arguments as Map)['requestId']));
        expect(
          (requests[0].arguments as Map)['clientDataHash'],
          isNot((requests[1].arguments as Map)['clientDataHash']),
        );
      });
    }

    gateTest('a decreasing signature counter is a key failure', (tester) async {
      hardware.signCount = 5;
      local.complete(true);
      expect((await finish(tester)).isPassed, isTrue);
      local = Completer<bool>()..complete(true);
      hardware.signCount = 4;
      final failed = await finish(tester);
      expect(failed.message, t.yubikey_lock.errors.invalid_response);
      expect(localCalls, 1);
    });

    gateTest('no usable transport fails before any key request', (tester) async {
      hardware
        ..nfcEnabled = false
        ..usb = false;
      final failed = await finish(tester);
      expect(failed.message, t.yubikey_lock.errors.nfc_unavailable);
      expect(keyRequests(), 0);
      expect(localCalls, 0);
    });

    gateTest('closing the key sheet is a silent cancel', (tester) async {
      hardware.hold = Completer<void>();
      final result = await start(tester);
      await result();
      await tester.tap(find.text(t.cancel));
      final cancelled = (await result())!;
      expect(cancelled.outcome, YubikeyGateOutcome.cancelled);
      expect(cancelled.message, isNull);
      expect(cancels(), 1);
      expect(localCalls, 0);
      expect(find.byType(YubikeyConnectSheet), findsNothing);
    });

    gateTest('an unreadable lock record fails closed instead of behaving as off', (tester) async {
      storage.failReads = true;
      final failed = await finish(tester);
      expect(failed.outcome, YubikeyGateOutcome.failed);
      expect(failed.message, t.yubikey_lock.errors.storage_error);
      expect(hardware.calls, isEmpty);
      expect(localCalls, 0);
    });

    gateTest('leaving the app while the key is awaited cancels its own request', (tester) async {
      hardware.hold = Completer<void>();
      final result = await start(tester);
      await result();
      final requestId = service.platform.activeRequestId;
      background(tester);
      foreground(tester);
      expect((await result())!.outcome, YubikeyGateOutcome.cancelled);
      expect(hardware.calls.where((call) => call.method == 'cancel').single.arguments, {'requestId': requestId});
      expect(localCalls, 0);
      expect(find.byType(YubikeyConnectSheet), findsNothing);
    });

    gateTest('leaving the app while the lock is read is not missed', (tester) async {
      final result = await press(tester, () {
        final pending = YubikeyGate.run(host, local: authenticate);
        // 읽기가 끝나기 전에 나갔다 돌아온다.
        background(tester);
        foreground(tester);
        return pending;
      });
      expect((await result())!.outcome, YubikeyGateOutcome.cancelled);
      expect(hardware.calls, isEmpty);
      expect(localCalls, 0);
    });

    gateTest('inactive alone keeps the attempt', (tester) async {
      hardware.hold = Completer<void>();
      final result = await start(tester);
      await result();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      hardware.hold!.complete();
      await result();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      local.complete(true);
      expect((await result())!.isPassed, isTrue);
      expect(cancels(), 0);
    });

    gateTest('a late biometric/PIN success after leaving the app is discarded and its sheet is closed', (tester) async {
      final result = await start(tester);
      expect(await result(), isNull);
      expect(find.text('pin sheet'), findsOneWidget);

      background(tester);
      // 취소는 생체/PIN의 답을 기다리지 않고, 게이트가 자기 시트를 닫는다.
      expect((await result())!.outcome, YubikeyGateOutcome.cancelled);
      foreground(tester);
      await settle(tester);
      expect(find.text('pin sheet'), findsNothing);
      local.complete(true);
      await settle(tester);
      expect(find.text('host'), findsOneWidget);

      // 자리가 바로 비어 다음 게이트는 유비키부터 다시 한다.
      local = Completer<bool>()..complete(true);
      expect((await finish(tester)).isPassed, isTrue);
      expect(keyRequests(), 2);
    });

    gateTest('a cancel closes only the sheet that biometrics/PIN opened; popups of others above it stay', (
      tester,
    ) async {
      final result = await start(tester);
      expect(await result(), isNull);
      expect(find.text('pin sheet'), findsOneWidget);
      final dialog = DialogRoute<void>(context: host, builder: (_) => const AlertDialog(title: Text('reset popup')));
      final sheet = ModalBottomSheetRoute<void>(isScrollControlled: false, builder: (_) => const Text('other sheet'));
      Navigator.of(host)
        ..push(dialog)
        ..push(sheet);
      await settle(tester);

      background(tester);
      foreground(tester);
      expect((await result())!.outcome, YubikeyGateOutcome.cancelled);
      expect(dialog.isActive, isTrue);
      expect(sheet.isActive, isTrue);
      expect(find.text('pin sheet'), findsNothing);
      local.complete(false);
      await settle(tester);
    });

    gateTest('a caller covered during biometrics gets no PIN sheet and ends as a silent cancel', (tester) async {
      final biometrics = Completer<bool>();
      var pinSheets = 0;
      final result = await press(
        tester,
        () => YubikeyGate.run(
          host,
          local: (step) async {
            if (await biometrics.future) return true;
            if (!step.isCurrent()) return false;
            pinSheets++;
            return false;
          },
        ),
      );
      expect(await result(), isNull);
      Navigator.of(host).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('deep link'))));
      await settle(tester);

      biometrics.complete(false);
      expect((await result())!.outcome, YubikeyGateOutcome.cancelled);
      expect(pinSheets, 0);
    });

    gateTest('a new key request waits until the app is active again instead of starting while inactive', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      hardware.ios = true;
      final result = await press(tester, () {
        final pending = YubikeyGate.run(host, local: authenticate);
        // 잠금을 읽는 동안 다른 시스템 창이 포커스를 가져갔다. 우리 NFC 시트는 아직 없다.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        return pending;
      });
      expect(await result(), isNull);
      expect(hardware.calls, isEmpty);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      local.complete(true);
      expect((await result())!.isPassed, isTrue);
      expect(keyRequests(), 1);
    });

    gateTest('the wait for the active app also covers the connection lookup right before the key request', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      hardware.ios = true;
      // 연결 방식 조회가 끝나는 때를 시험이 정한다.
      final lookup = Completer<void>();
      hardware.response = (_, capabilities) => lookup.future.then((_) => capabilities);
      final result = await start(tester);
      expect(await result(), isNull);
      expect(hardware.calls.single.method, 'capabilities');

      // 조회하는 동안 다른 시스템 창이 포커스를 가져갔다. 우리 NFC 시트는 아직 없다.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      lookup.complete();
      expect(await result(), isNull);
      expect(keyRequests(), 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      local.complete(true);
      expect((await result())!.isPassed, isTrue);
      expect(keyRequests(), 1);
    });

    gateTest('on iPhone the biometric/PIN step waits for the NFC sheet to finish closing, up to a limit', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      hardware
        ..ios = true
        ..hold = Completer<void>();
      final result = await start(tester);
      await result();
      // 애플 NFC 시트가 화면이라 우리 연결 시트는 없고, 앱은 inactive다.
      expect(find.byType(YubikeyConnectSheet), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      hardware.hold!.complete();
      expect(await result(), isNull);
      expect(localCalls, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(await result(), isNull);
      expect(localCalls, 1);
      local.complete(true);
      expect((await result())!.isPassed, isTrue);

      local = Completer<bool>();
      hardware.hold = Completer<void>();
      final stuck = await start(tester);
      await stuck();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      hardware.hold!.complete();
      expect(await stuck(), isNull);
      await tester.pump(YubikeyGate.closeLimit);
      expect((await stuck())!.outcome, YubikeyGateOutcome.cancelled);
      expect(localCalls, 1);
    });

    gateTest('only one gate runs at a time, for run and confirm alike', (tester) async {
      hardware.hold = Completer<void>();
      final first = await start(tester);
      await first();
      final second = await YubikeyGate.run(host, local: authenticate);
      expect(second.outcome, YubikeyGateOutcome.cancelled);
      final change = await YubikeyGate.confirm(host, local: authenticate, change: service.disable);
      expect(change.outcome, YubikeyGateOutcome.cancelled);
      expect(keyRequests(), 1);
      expect((await record()).isEnabled, isTrue);

      hardware.hold!.complete();
      local.complete(true);
      expect((await first())!.isPassed, isTrue);
    });

    gateTest('a screen pushed over the caller cancels without asking biometrics/PIN', (tester) async {
      hardware.hold = Completer<void>();
      final result = await start(tester);
      await result();
      Navigator.of(host).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('deep link'))));
      await settle(tester);
      hardware.hold!.complete();
      expect((await result())!.outcome, YubikeyGateOutcome.cancelled);
      expect(localCalls, 0);
      expect(find.text('deep link'), findsOneWidget);
    });

    for (final error in [YubikeyError.noMatchingCredential, YubikeyError.timeout]) {
      gateTest('a key failure (${error.code}) on a covered caller is a silent cancel', (tester) async {
        hardware.hold = Completer<void>();
        final result = await start(tester);
        await result();
        Navigator.of(host).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('deep link'))));
        await settle(tester);
        hardware.error = PlatformException(code: error.code);
        hardware.hold!.complete();
        final cancelled = (await result())!;
        expect(cancelled.outcome, YubikeyGateOutcome.cancelled);
        expect(cancelled.message, isNull);
        expect(localCalls, 0);
        expect(find.byType(YubikeyConnectSheet), findsNothing);
      });
    }

    gateTest('a caller condition that no longer holds cancels after the key', (tester) async {
      var sameTransaction = true;
      hardware.hold = Completer<void>();
      final result = await start(tester, isCurrent: () => sameTransaction);
      await result();
      sameTransaction = false;
      hardware.hold!.complete();
      expect((await result())!.outcome, YubikeyGateOutcome.cancelled);
      expect(localCalls, 0);
    });

    gateTest("the caller's cancel signal stops the key step and the biometric/PIN step", (tester) async {
      hardware.hold = Completer<void>();
      final duringKey = Completer<void>();
      final keyStep = await start(tester, cancelled: duringKey.future);
      await keyStep();
      duringKey.complete();
      expect((await keyStep())!.outcome, YubikeyGateOutcome.cancelled);
      expect(cancels(), 1);
      expect(localCalls, 0);

      hardware.hold = null;
      final duringLocal = Completer<void>();
      final localStep = await start(tester, cancelled: duringLocal.future);
      expect(await localStep(), isNull);
      expect(find.text('pin sheet'), findsOneWidget);
      duringLocal.complete();
      expect((await localStep())!.outcome, YubikeyGateOutcome.cancelled);
      expect(find.text('pin sheet'), findsNothing);
    });

    // 아이폰에서 꽂은 키를 USB로 쓸 수 없으면(noFido2) 실행부는 같은 시트에서 NFC로 다시 하라고 안내하고 [재시도]를 기다린다.
    // 그 안내를 기다리는 동안에도 호출자의 취소가 닿아야 한다.
    gateTest("the caller's cancel signal also closes the iPhone USB-to-NFC retry guidance", (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      hardware
        ..ios = true
        ..hold = Completer<void>()
        ..response = (call, defaults) => call.method == 'capabilities' ? {...defaults, 'usb': true} : defaults;
      final cancelled = Completer<void>();
      final result = await start(tester, cancelled: cancelled.future);
      expect(await result(), isNull);
      hardware.emit(service.platform.activeRequestId!, 'connected', transport: 'usb');
      await settle(tester);
      hardware.error = PlatformException(code: 'UNSUPPORTED_KEY', details: {'reason': 'noFido2'});
      hardware.hold!.complete();
      expect(await result(), isNull);
      expect(find.text(t.yubikey_lock.ios_usb_use_nfc), findsOneWidget);

      cancelled.complete();
      expect((await result())!.outcome, YubikeyGateOutcome.cancelled);
      expect(find.byType(YubikeyConnectSheet), findsNothing);
      expect(keyRequests(), 1);
    });

    gateTest('the caller hides its input after the lock is read and before the key request', (tester) async {
      final order = <String>[];
      local.complete(true);
      final readsBefore = storage.reads;
      final passed = await finish(
        tester,
        beforeKey: () async {
          order.add('hide after ${storage.reads - readsBefore} read, ${hardware.calls.length} native calls');
          await tester.binding.endOfFrame;
        },
      );
      expect(passed.isPassed, isTrue);
      expect(order, ['hide after 1 read, 0 native calls']);
    });

    gateTest('a caller that is already gone is cancelled', (tester) async {
      final gone = host;
      await tester.pumpWidget(const SizedBox());
      final result = await YubikeyGate.run(gone, local: (_) async => true);
      expect(result.outcome, YubikeyGateOutcome.cancelled);
      expect(hardware.calls, isEmpty);
    });
  });

  testWidgets('a failure is announced on the caller, but never over a screen that covered it', (tester) async {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    late BuildContext caller;
    await tester.pumpWidget(
      ChangeNotifierProvider<PreferenceProvider>(
        create: (_) => _Preferences(),
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          home: Builder(
            builder: (context) {
              caller = context;
              return const Scaffold();
            },
          ),
        ),
      ),
    );
    final failed = YubikeyGateResult.failed(message: t.yubikey_lock.errors.wrong_key, lockOn: true);

    unawaited(showYubikeyGateFailure(caller, failed));
    await tester.pumpAndSettle();
    expect(find.byType(CoconutPopup), findsOneWidget);
    Navigator.of(caller).pop();
    await tester.pumpAndSettle();

    Navigator.of(caller).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('deep link'))));
    await tester.pumpAndSettle();
    unawaited(showYubikeyGateFailure(caller, failed));
    await tester.pumpAndSettle();
    expect(find.byType(CoconutPopup), findsNothing);
    expect(find.text('deep link'), findsOneWidget);

    // 잠금을 읽지 못한 보호 오류는 잠금이 켜져 있는지 몰라도 덮은 화면 위에 띄우지 않는다.
    unawaited(showYubikeyGateFailure(caller, YubikeyGateResult.failed(message: t.yubikey_lock.errors.storage_error)));
    await tester.pumpAndSettle();
    expect(find.byType(CoconutPopup), findsNothing);

    // 잠금이 꺼져 있으면 지금 동작 그대로: 덮여 있어도 기존 인증 실패 안내가 뜬다.
    unawaited(showYubikeyGateFailure(caller, const YubikeyGateResult.failed()));
    await tester.pumpAndSettle();
    expect(find.byType(CoconutPopup), findsOneWidget);
  });

  group('lock off or paused for expiry', () {
    gateTest('only the existing biometrics/PIN runs, as today', enabled: false, (tester) async {
      final result = await start(tester);
      expect(await result(), isNull);
      // 지금처럼 백그라운드 뒤의 늦은 성공도 통과하고, 겹친 호출도 막지 않는다.
      background(tester);
      foreground(tester);
      final overlapping = await YubikeyGate.run(host, local: (_) async => false);
      expect(overlapping.outcome, YubikeyGateOutcome.failed);
      expect(overlapping.message, isNull);
      local.complete(true);
      final passed = (await result())!;
      expect(passed.isPassed, isTrue);
      expect(passed.lockOn, isFalse);
      expect(localCalls, 1);
      expect(hardware.calls, isEmpty);
    });

    gateTest('a caller that went away while the lock was read is not asked for biometrics/PIN', enabled: false, (
      tester,
    ) async {
      storage.nextRead = Completer<void>();
      final result = await start(tester);
      await tester.pumpWidget(const SizedBox());
      storage.nextRead!.complete();
      final gone = (await result())!;
      expect(gone.outcome, YubikeyGateOutcome.cancelled);
      expect(gone.lockOn, isFalse);
      expect(localCalls, 0);
    });

    gateTest('a watch-only send is not asked anything', enabled: false, (tester) async {
      final passed = await finish(tester, localWhenOff: false);
      expect(passed.isPassed, isTrue);
      expect(passed.lockOn, isFalse);
      expect(localCalls, 0);
      expect(hardware.calls, isEmpty);
    });

    gateTest('a lock paused for expiry does not ask the key', (tester) async {
      expect(
        await service.pauseForExpiry(
          YubikeyLockConfirmation.recovery(code: code, authenticateLocal: () async => true, isCurrent: () => true),
          isStillExpired: () => true,
        ),
        isTrue,
      );
      local.complete(true);
      final passed = await finish(tester);
      expect(passed.isPassed, isTrue);
      expect(passed.lockOn, isFalse);
      expect(hardware.calls, isEmpty);
      expect((await finish(tester, localWhenOff: false)).isPassed, isTrue);
      expect(localCalls, 1);
    });

    for (final localWhenOff in [true, false]) {
      gateTest('M12 a new gate waits for the resume write | local when off $localWhenOff', (tester) async {
        await service.pauseForExpiry(
          YubikeyLockConfirmation.recovery(code: code, authenticateLocal: () async => true, isCurrent: () => true),
          isStillExpired: () => true,
        );
        local.complete(true);
        final before = await finish(tester, localWhenOff: localWhenOff);
        expect(before.isPassed, isTrue);
        expect(before.lockOn, isFalse);
        expect(keyRequests(), 0);

        final writing = storage.writeStarted = Completer<void>();
        final save = storage.writeGate = Completer<void>();
        final resuming = service.resume(
          YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true),
          mayResume: () => true,
          confirmPinStored: () async => true,
        );
        await writing.future;
        final startedDuringSave = await start(tester, localWhenOff: localWhenOff);
        expect(await startedDuringSave(), isNull);
        expect(keyRequests(), 1);
        expect(before.isPassed, isTrue);
        save.complete();
        expect(await resuming, isTrue);
        final after = (await startedDuringSave())!;
        expect(after.isPassed, isTrue);
        expect(after.lockOn, isTrue);
        expect(keysBeforeLocal, 2);
      });
    }
  });

  group('confirm', () {
    Future<Future<YubikeyGateResult?> Function()> confirm(
      WidgetTester tester, {
      Future<bool> Function(YubikeyLockConfirmation)? change,
      String? recoveryCode,
    }) => press(
      tester,
      () =>
          YubikeyGate.confirm(host, local: authenticate, change: change ?? service.disable, recoveryCode: recoveryCode),
    );

    Future<void> expectUnchanged(YubikeyLockState before) async {
      final after = await record();
      expect(after.isEnabled, isTrue);
      expect(after.credentials.map((c) => c.key.id), before.credentials.map((c) => c.key.id));
      expect(after.recovery!.hash, before.recovery!.hash);
    }

    gateTest('turning the lock off is one attempt: key once, biometrics/PIN, then the save', (tester) async {
      hardware.hold = Completer<void>();
      final result = await confirm(tester);
      expect(await result(), isNull);
      expect(find.byType(YubikeyConnectSheet), findsOneWidget);
      expect(localCalls, 0);
      hardware.hold!.complete();
      expect(await result(), isNull);
      expect(localCalls, 1);
      expect(keysBeforeLocal, 1);
      expect((await record()).isEnabled, isTrue);

      local.complete(true);
      final passed = (await result())!;
      expect(passed.isPassed, isTrue);
      expect(keyRequests(), 1);
      expect((await record()).enabledIntent, isFalse);
    });

    gateTest('the key request of a change also waits for the active app after the connection lookup', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      hardware.ios = true;
      final lookup = Completer<void>();
      hardware.response = (_, capabilities) => lookup.future.then((_) => capabilities);
      final result = await confirm(tester);
      expect(await result(), isNull);
      expect(hardware.calls.single.method, 'capabilities');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      lookup.complete();
      expect(await result(), isNull);
      expect(keyRequests(), 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      local.complete(true);
      expect((await result())!.isPassed, isTrue);
      expect(keyRequests(), 1);
      expect((await record()).enabledIntent, isFalse);
    });

    gateTest('pausing for expiry keeps the keys and the recovery record', (tester) async {
      final before = await record();
      local.complete(true);
      final passed =
          (await (await confirm(tester, change: (c) => service.pauseForExpiry(c, isStillExpired: () => true)))())!;
      expect(passed.isPassed, isTrue);
      final after = await record();
      expect(after.pausedForExpiry, isTrue);
      expect(after.isEnabled, isFalse);
      expect(after.credentials.map((c) => c.key.id), before.credentials.map((c) => c.key.id));
      expect(after.recovery!.hash, before.recovery!.hash);
    });

    gateTest('a cancel, another key, a biometric/PIN failure or leaving the app changes nothing', (tester) async {
      final before = await record();

      hardware.hold = Completer<void>();
      final closed = await confirm(tester);
      await closed();
      await tester.tap(find.text(t.cancel));
      expect((await closed())!.outcome, YubikeyGateOutcome.cancelled);
      await expectUnchanged(before);

      hardware
        ..hold = null
        ..error = PlatformException(code: YubikeyError.noMatchingCredential.code);
      final wrongKey = (await (await confirm(tester))())!;
      expect(wrongKey.message, t.yubikey_lock.errors.wrong_key);
      expect(localCalls, 0);
      await expectUnchanged(before);

      hardware.error = null;
      local.complete(false);
      final localFailed = (await (await confirm(tester))())!;
      expect(localFailed.outcome, YubikeyGateOutcome.failed);
      expect(localFailed.message, isNull);
      await expectUnchanged(before);

      local = Completer<bool>();
      final left = await confirm(tester);
      expect(await left(), isNull);
      background(tester);
      await tester.pump();
      foreground(tester);
      local.complete(true);
      expect((await left())!.outcome, YubikeyGateOutcome.cancelled);
      expect(find.text('pin sheet'), findsNothing);
      await expectUnchanged(before);
    });

    gateTest('a caller covered right before biometrics/PIN is a cancel, not a failure', (tester) async {
      final before = await record();
      void cover() =>
          Navigator.of(host).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('deep link'))));

      // 유효한 키: 키를 기다리는 동안 덮인다.
      hardware.hold = Completer<void>();
      final byKey = await confirm(tester);
      await byKey();
      cover();
      await settle(tester);
      hardware.hold!.complete();
      expect((await byKey())!.outcome, YubikeyGateOutcome.cancelled);
      expect(localCalls, 0);
      await expectUnchanged(before);
      Navigator.of(host).pop();
      await settle(tester);

      // 유효한 복구 코드: 코드를 확인하는 동안 덮인다.
      storage.nextRead = Completer<void>();
      final byCode = await confirm(tester, recoveryCode: code);
      cover();
      await settle(tester);
      storage.nextRead!.complete();
      storage.nextRead = null;
      expect((await byCode())!.outcome, YubikeyGateOutcome.cancelled);
      expect(localCalls, 0);
      await expectUnchanged(before);
    });

    gateTest('the recovery code path never asks the key, and a wrong code reaches the caller', (tester) async {
      final before = await record();
      final wrong = '${code[0] == 'A' ? 'B' : 'A'}${code.substring(1)}';
      Object? thrown;
      action =
          () => YubikeyGate.confirm(
            host,
            local: authenticate,
            change: service.disable,
            recoveryCode: wrong,
          ).then<void>((_) {}, onError: (Object error) => thrown = error);
      await tester.tap(find.text('host'));
      await settle(tester);
      expect(thrown, isA<YubikeyRecoveryException>());
      expect(localCalls, 0);
      await expectUnchanged(before);

      // 틀린 뒤에도 자리는 비어 있다.
      local.complete(true);
      final passed = (await (await confirm(tester, recoveryCode: code))())!;
      expect(passed.isPassed, isTrue);
      expect(hardware.calls, isEmpty);
      expect(localCalls, 1);
      expect((await record()).enabledIntent, isFalse);
    });

    for (final error in [YubikeyError.timeout, YubikeyError.tagLost, YubikeyError.cancelled]) {
      gateTest('a key result (${error.code}) from a later step on its own screen reaches the caller', (tester) async {
        local.complete(true);
        final result = await confirm(
          tester,
          change: (confirmation) async {
            if (!await confirmation.authenticateLocal()) return false;
            // 새 키 등록처럼 인증 뒤에 자기 화면을 올리는 단계
            unawaited(
              Navigator.of(host).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('add key')))),
            );
            await Future<void>.delayed(const Duration(milliseconds: 500));
            throw YubikeyPlatformException(error);
          },
        );
        final ended = (await result())!;
        expect(find.text('add key'), findsOneWidget);
        if (error == YubikeyError.cancelled) {
          expect(ended.outcome, YubikeyGateOutcome.cancelled);
        } else {
          expect(ended.outcome, YubikeyGateOutcome.failed);
          expect(ended.message, yubikeyErrorMessage(error));
        }
      });
    }

    gateTest('after biometrics/PIN ends, leaving the app is no longer a gate cancel', (tester) async {
      final reentry = Completer<void>();
      local.complete(true);
      final result = await confirm(
        tester,
        change: (confirmation) async {
          if (!await confirmation.authenticateLocal()) return false;
          // 새 복구 코드 재입력처럼 인증 뒤에 이어지는 단계
          await reentry.future;
          return confirmation.isCurrent();
        },
      );
      expect(await result(), isNull);
      background(tester);
      foreground(tester);
      reentry.complete();
      expect((await result())!.isPassed, isTrue);
    });
  });
}
