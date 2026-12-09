import 'dart:async';
import 'dart:math';

import 'package:coconut_design_system/coconut_design_system.dart' show CoconutButton;
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/routes/route_observer.dart';
import 'package:coconut_wallet/screens/common/flutter_hot_wallet_authenticator.dart';
import 'package:coconut_wallet/screens/common/pin_check_screen.dart';
import 'package:coconut_wallet/screens/common/yubikey_connection.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_enable_screen.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/widgets/common/icon/coconut_logo_icon.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../fixtures/yubikey/yubikey_fakes.dart';
import '../../../fixtures/yubikey/yubikey_render.dart';

void main() {
  void lifecycleTest(
    String name,
    Future<void> Function(WidgetTester) body, {
    TargetPlatform platform = TargetPlatform.android,
  }) {
    testWidgets(name, (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        await body(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  lifecycleTest('preparing NFC before native registration keeps the ordinary inactive cover', (tester) async {
    final storage = _HeldRead();
    final hardware =
        FakeYubikeyNative()
          ..ios = true
          ..install();
    await _mount(tester, storage, guard: true);
    await _start(tester);
    expect(hardware.calls.map((call) => call.method), ['capabilities']);
    _state(tester, AppLifecycleState.inactive);
    await tester.pump();
    expect(find.byType(CoconutLogoIcon), findsOneWidget);
    _state(tester, AppLifecycleState.resumed);
    storage.resumeRead.complete();
    await tester.pumpAndSettle();
  }, platform: TargetPlatform.iOS);

  lifecycleTest('AppGuard restores its cover on the first resumed frame after an NFC background', (tester) async {
    final connectivity = _Connectivity();
    await _mount(tester, FakeLockStorage(), guard: true, connectivity: connectivity);
    final scope = Completer<void>();
    final bypass = AppGuard.runWithoutPrivacyScreen(() => scope.future, keepCoveredInBackground: true);
    _state(tester, AppLifecycleState.inactive);
    await tester.pump();
    expect(find.byType(CoconutLogoIcon), findsNothing);

    connectivity.resume = Completer<void>();
    _leave(tester);
    _return(tester);
    await tester.pump();
    expect(find.byType(CoconutLogoIcon), findsOneWidget);
    scope.complete();
    await bypass;
    connectivity.resume!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(CoconutLogoIcon), findsNothing);
  }, platform: TargetPlatform.iOS);

  lifecycleTest('NFC paints a safe background before Flutter suspends frames, without the inactive logo', (
    tester,
  ) async {
    final storage = FakeLockStorage();
    final hardware =
        FakeYubikeyNative()
          ..ios = true
          ..hold = Completer<void>()
          ..install();
    await _mount(tester, storage, guard: true);
    await _start(tester);
    expect(hardware.calls.map((call) => call.method), contains('register'));
    expect(find.text(t.yubikey_lock.enrollment_flow.step_key), findsNothing);
    expect(find.text(t.yubikey_lock.connect).hitTestable(), findsOneWidget);
    _state(tester, AppLifecycleState.inactive);
    await tester.pump();
    expect(find.byType(CoconutLogoIcon), findsNothing);
    expect(find.text(t.yubikey_lock.connect).hitTestable(), findsOneWidget);
    _leave(tester);
    expect(tester.binding.framesEnabled, isFalse);
    expect(find.text(t.yubikey_lock.enrollment_flow.step_key), findsNothing);
    _return(tester);
    hardware.hold!.complete();
    await tester.pumpAndSettle();
    _state(tester, AppLifecycleState.inactive);
    await tester.pump();
    expect(find.byType(CoconutLogoIcon), findsOneWidget);
    _state(tester, AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(storage.writes, 0);
  }, platform: TargetPlatform.iOS);

  lifecycleTest('iPhone NFC shows a safe waiting surface while the Apple sheet is pending', (tester) async {
    await tester.runAsync(loadYubikeyRenderFonts);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final root = GlobalKey();
    final hardware =
        FakeYubikeyNative()
          ..ios = true
          ..readerReady = Completer<void>()
          ..hold = Completer<void>()
          ..install();
    await _mount(tester, FakeLockStorage(), guard: true, renderRoot: root);
    Future<void> capture(int frame) => saveYubikeyRender(
      tester,
      root,
      '.frames/ios-nfc-start/${frame.toString().padLeft(3, '0')}',
      destination: yubikeyDeltaRenderDir,
    );
    final setupTitle = find.text(t.yubikey_lock.enrollment_flow.step_key);
    double opacityOf(Finder label) {
      if (label.evaluate().isEmpty) return 0;
      return tester
          .widgetList<Opacity>(find.ancestor(of: label, matching: find.byType(Opacity)))
          .fold(1.0, (value, widget) => value * widget.opacity);
    }

    var previousOpacity = 1.0;
    void checkFadeStep(int frame) {
      final opacity = opacityOf(setupTitle);
      expect((opacity - previousOpacity).abs(), lessThanOrEqualTo(.25), reason: 'registration frame $frame');
      previousOpacity = opacity;
    }

    const frameDuration = Duration(milliseconds: 40);
    const guideFrames = 50;
    const waitingEnd = guideFrames + 51;
    const revealFrames = 11;
    await tester.pump();
    await capture(0);
    for (var frame = 1; frame <= guideFrames; frame++) {
      await tester.pump(frameDuration);
      await capture(frame);
    }
    await tester.tap(find.text(t.yubikey_lock.enrollment_flow.ready_connect));
    await tester.pump();
    for (var frame = guideFrames + 1; frame <= waitingEnd; frame++) {
      await tester.pump(frameDuration);
      checkFadeStep(frame);
      if (frame <= guideFrames + 6) expect(hardware.calls.where((call) => call.method == 'register'), isEmpty);
      await capture(frame);
    }
    expect(hardware.calls.where((call) => call.method == 'register'), hasLength(1));
    expect(find.text(t.yubikey_lock.enrollment_flow.step_key), findsNothing);
    expect(find.text(t.yubikey_lock.connect).hitTestable(), findsOneWidget);
    _state(tester, AppLifecycleState.inactive);
    hardware.error = PlatformException(code: 'CANCELLED');
    hardware.readerReady!.complete();
    hardware.hold!.complete();
    await tester.pump();
    expect(find.text(t.yubikey_lock.connect).hitTestable(), findsOneWidget);
    _state(tester, AppLifecycleState.resumed);
    await tester.pump();
    for (var frame = waitingEnd + 1; frame <= waitingEnd + revealFrames + guideFrames; frame++) {
      await tester.pump(frameDuration);
      checkFadeStep(frame);
      await capture(frame);
    }
    expect(find.text(t.yubikey_lock.enrollment_flow.step_key).hitTestable(), findsOneWidget);
    expect(find.text(t.yubikey_lock.connect), findsNothing);
  }, platform: TargetPlatform.iOS);

  lifecycleTest('reduced motion keeps the Apple NFC backdrop still before native start', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final hardware =
        FakeYubikeyNative()
          ..ios = true
          ..hold = Completer<void>()
          ..install();
    await _mount(tester, FakeLockStorage(), guard: true);
    await tester.tap(find.text(t.yubikey_lock.enrollment_flow.ready_connect));
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump();
    }
    expect(hardware.calls.where((call) => call.method == 'register'), hasLength(1));
    expect(find.text(t.yubikey_lock.enrollment_flow.step_key), findsNothing);
    expect(find.text(t.yubikey_lock.connect).hitTestable(), findsOneWidget);
    hardware.error = PlatformException(code: 'CANCELLED');
    hardware.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text(t.yubikey_lock.connect), findsNothing);
    expect(find.text(t.yubikey_lock.enrollment_flow.step_key).hitTestable(), findsOneWidget);
  }, platform: TargetPlatform.iOS);

  for (final reduceMotion in [false, true]) {
    lifecycleTest('NFC keeps the payment channel under AppGuard (reduced motion: $reduceMotion)', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(reduceMotion: reduceMotion);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await _mount(tester, FakeLockStorage(), guard: true, wrapAppContent: (child) => _PaymentChannelProbe(child));
      await tester.pumpAndSettle();
      final probe = find.byType(_PaymentChannelProbe, skipOffstage: false);
      final original = tester.state(probe);
      Future<Object?> ping() async {
        Object? reply;
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          _PaymentChannelProbe.channel.name,
          const StandardMethodCodec().encodeMethodCall(const MethodCall('onBitcoinUri')),
          (data) => reply = data == null ? null : const StandardMethodCodec().decodeEnvelope(data),
        );
        return reply;
      }

      expect(await ping(), 'received');
      final release = AppGuard.holdYubikeyNfcBackdrop();
      try {
        await tester.pumpAndSettle();
      } finally {
        release();
        await tester.pumpAndSettle();
      }
      expect(tester.state(probe), same(original));
      expect(await ping(), 'received');
    }, platform: TargetPlatform.iOS);
  }

  lifecycleTest('NFC handoff waits if the app goes inactive during the reveal', (tester) async {
    final auth = _Auth();
    final storage = FakeLockStorage();
    final hardware =
        FakeYubikeyNative()
          ..ios = true
          ..hold = Completer<void>()
          ..install();
    await _mount(tester, storage, guard: true, auth: auth);
    await _start(tester);
    _state(tester, AppLifecycleState.inactive);
    hardware.hold!.complete();
    await tester.pump();
    _state(tester, AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    _state(tester, AppLifecycleState.inactive);
    await tester.pump(const Duration(milliseconds: 440));
    await tester.pump();
    expect(auth.biometricRequested, isFalse);
    _state(tester, AppLifecycleState.resumed);
    for (var frame = 0; frame < 12 && !auth.biometricRequested; frame++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(auth.biometricLifecycle, AppLifecycleState.resumed);
    auth.biometric.complete(true);
    await tester.pumpAndSettle();
    expect(storage.writes, 0);
  }, platform: TargetPlatform.iOS);

  lifecycleTest('a known NFC timeout survives backgrounding during dismissal', (tester) async {
    final hardware =
        FakeYubikeyNative()
          ..ios = true
          ..hold = Completer<void>()
          ..install();
    await _mount(tester, FakeLockStorage(), guard: true);
    await _start(tester);
    _state(tester, AppLifecycleState.inactive);
    hardware.error = PlatformException(code: 'TIMEOUT');
    hardware.hold!.complete();
    await tester.pump();
    _leave(tester);
    _return(tester);
    await tester.pumpAndSettle();
    final copy = t.yubikey_lock;
    expect(find.text(copy.errors.timeout), findsOneWidget);
    expect(find.text(copy.enrollment_flow.reconnect).hitTestable(), findsOneWidget);
    expect(find.text(copy.setup_cancelled), findsNothing);
  }, platform: TargetPlatform.iOS);

  for (final waitForStorage in [true, false]) {
    lifecycleTest('cancellation stays visible after a late ${waitForStorage ? 'storage' : 'capabilities'} error', (
      tester,
    ) async {
      final pending = Completer<void>();
      final storage = FakeLockStorage()..readGate = waitForStorage ? pending : null;
      final auth = _Auth();
      final hardware = FakeYubikeyNative()..install();
      if (!waitForStorage) {
        hardware.response = (call, defaults) async {
          expect(call.method, 'capabilities');
          await pending.future;
          throw PlatformException(code: 'INTERNAL');
        };
      }
      await _mount(tester, storage, auth: auth);
      final copy = t.yubikey_lock;
      await tester.tap(find.text(copy.enrollment_flow.ready_connect));
      await tester.pump();
      expect(storage.reads, 1);
      expect(hardware.calls.map((call) => call.method), waitForStorage ? isEmpty : ['capabilities']);
      _leave(tester);
      _return(tester);
      storage.failReads = waitForStorage;
      pending.complete();
      await tester.pumpAndSettle();
      expect(find.text(copy.setup_cancelled), findsOneWidget);
      expect(find.text(copy.enrollment_flow.reconnect).hitTestable(), findsOneWidget);
      expect(find.text(waitForStorage ? copy.errors.storage_error : copy.errors.internal), findsNothing);
      expect(find.text(copy.retry), findsNothing);
      expect(hardware.calls.map((call) => call.method), waitForStorage ? isEmpty : ['capabilities']);
      expect(auth.biometricRequested, isFalse);
      expect(storage.writes, 0);
    });
  }

  lifecycleTest('duplicate close shares the handoff even after the app goes inactive', (tester) async {
    final hardware = FakeYubikeyNative()..install();
    await _mount(tester, FakeLockStorage());
    final context = tester.element(find.byType(YubikeyEnableScreen));
    final platform = YubikeyPlatform.withRandom(Random(4));
    late YubikeyConnection ceremony;
    late Future<void> first;
    late Future<void> concurrent;
    Future<void>? repeated;
    var finished = false;
    YubikeyPlatformException? failure;
    final completed = runYubikeyConnection<void>(
      context,
      platform: platform,
      isCurrent: () => context.mounted,
      run: (connection) async {
        ceremony = connection;
        await platform.register(YubikeyRegisterRequest(ios: connection.ios, onStarted: connection.onStarted));
        first = connection.close();
        concurrent = connection.close();
        await first;
        await concurrent;
        _state(tester, AppLifecycleState.inactive);
        final again = repeated = connection.close();
        try {
          await again;
        } on YubikeyPlatformException catch (error) {
          failure = error;
        }
        finished = true;
      },
    );
    for (var frame = 0; frame < 40 && repeated == null; frame++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(repeated, isNotNull);
    _state(tester, AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    final returned = finished;
    if (!returned) ceremony.cancel();
    await tester.pumpAndSettle();
    await completed;
    expect(returned, isTrue);
    expect(concurrent, same(first));
    expect(repeated, same(first));
    expect(failure, isNull);
    expect(hardware.calls.where((call) => call.method == 'register'), hasLength(1));
  });

  for (final inactive in [false, true]) {
    lifecycleTest('NFC retry prepares a safe frame before native start (inactive: $inactive)', (tester) async {
      final storage = FakeLockStorage();
      final hardware =
          FakeYubikeyNative()
            ..ios = true
            ..hold = Completer<void>()
            ..install()
            ..response = (call, defaults) => call.method == 'capabilities' ? {...defaults, 'usb': true} : defaults;
      await _mount(tester, storage, guard: true);
      await _start(tester);
      final registrations = hardware.calls.where((call) => call.method == 'register');
      final first = (registrations.single.arguments as Map)['requestId'] as String;
      hardware.emit(first, 'connected', transport: 'usb');
      await tester.pumpAndSettle();
      hardware.error = PlatformException(code: 'UNSUPPORTED_KEY', details: {'reason': 'noFido2'});
      hardware.hold!.complete();
      await tester.pumpAndSettle();
      final retry = find.descendant(of: find.byType(YubikeyConnectSheet), matching: find.byType(CoconutButton));
      expect(retry.hitTestable(), findsOneWidget);

      var safeAtNativeStart = false;
      hardware
        ..error = null
        ..hold = Completer<void>()
        ..onCall = (call) {
          if (call.method != 'register') return;
          safeAtNativeStart =
              find.text(t.yubikey_lock.enrollment_flow.step_key).evaluate().isEmpty &&
              find.text(t.yubikey_lock.connect).hitTestable().evaluate().length == 1;
        };
      var reachedPreflight = false;
      storage.onRead = () {
        reachedPreflight = true;
        storage.onRead = null;
        if (inactive) _state(tester, AppLifecycleState.inactive);
      };
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(reachedPreflight, isTrue);
      if (inactive) {
        expect(registrations, hasLength(1));
        expect(find.byType(CoconutLogoIcon), findsOneWidget);
        _state(tester, AppLifecycleState.resumed);
      } else {
        expect(registrations, hasLength(2));
        expect(safeAtNativeStart, isTrue);
        _leave(tester);
        _return(tester);
      }
      hardware.hold!.complete();
      await tester.pumpAndSettle();
      expect(storage.writes, 0);
    }, platform: TargetPlatform.iOS);
  }

  for (final pinAlreadyOpen in [false, true]) {
    lifecycleTest(
      pinAlreadyOpen
          ? 'leaving enrollment closes its open PIN sheet'
          : 'late biometric denial after leaving cannot open PIN',
      (tester) async {
        final storage = FakeLockStorage();
        final auth = _Auth();
        FakeYubikeyNative().install();
        await _mount(tester, storage, auth: auth);
        await _start(tester, until: () => auth.biometricRequested);
        expect(auth.biometricRequested, isTrue);
        expect(find.textContaining(t.yubikey_lock.enrollment_flow.auth_status), findsOneWidget);
        if (pinAlreadyOpen) {
          auth.biometric.complete(false);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.byType(PinCheckScreen), findsOneWidget);
        }
        _leave(tester);
        _return(tester);
        if (!pinAlreadyOpen) auth.biometric.complete(false);
        await tester.pumpAndSettle();
        expect(find.byType(PinCheckScreen, skipOffstage: false), findsNothing);
        expect(storage.writes, 0);
      },
    );
  }
}

Future<void> _mount(
  WidgetTester tester,
  FakeLockStorage storage, {
  _Auth? auth,
  bool guard = false,
  _Connectivity? connectivity,
  GlobalKey? renderRoot,
  Widget Function(Widget)? wrapAppContent,
}) async {
  LocaleSettings.setLocaleSync(AppLocale.ko);
  _state(tester, AppLifecycleState.resumed);
  final local = auth ?? _Auth();
  final network = connectivity ?? _Connectivity();
  final wallets = _Wallets();
  final nodes = _Nodes();
  final prices = _Prices();
  for (final provider in <ChangeNotifier>[local, network, wallets, nodes, prices]) {
    addTearDown(provider.dispose);
  }
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('screencapture_method'),
    (_) async => true,
  );
  final app = MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: local),
      ChangeNotifierProvider<ConnectivityProvider>.value(value: network),
      ChangeNotifierProvider<WalletProvider>.value(value: wallets),
      ChangeNotifierProvider<NodeProvider>.value(value: nodes),
      ChangeNotifierProvider<PriceProvider>.value(value: prices),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
      navigatorObservers: [routeObserver],
      builder: (context, child) {
        final appContent = wrapAppContent?.call(child!) ?? child!;
        final content = guard ? AppGuard(child: appContent) : appContent;
        if (renderRoot == null) return content;
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(padding: const EdgeInsets.only(top: 25, bottom: 20)),
          child: content,
        );
      },
      home: YubikeyEnableScreen(
        service: YubikeyLockService.forTesting(
          repository: YubikeyLockRepository(storage: storage),
          platform: YubikeyPlatform.withRandom(Random(18)),
        ),
        requirements: () => (subscriptionIsActive: true, hasPin: true, allHotWalletsBackedUp: true),
        authenticateLocal:
            auth == null ? (_) async => true : (context) => FlutterHotWalletAuthenticator(context).authenticate(),
      ),
    ),
  );
  await tester.pumpWidget(renderRoot == null ? app : RepaintBoundary(key: renderRoot, child: app));
}

Future<void> _start(WidgetTester tester, {bool Function()? until}) async {
  final button = find.text(t.yubikey_lock.enrollment_flow.ready_connect);
  await tester.ensureVisible(button);
  await tester.tap(button);
  if (until == null) {
    await tester.pumpAndSettle();
    return;
  }
  for (var frame = 0; frame < 30 && !until(); frame++) {
    await tester.pump(const Duration(milliseconds: 40));
  }
}

void _state(WidgetTester tester, AppLifecycleState state) => tester.binding.handleAppLifecycleStateChanged(state);

void _leave(WidgetTester tester) {
  _state(tester, AppLifecycleState.inactive);
  _state(tester, AppLifecycleState.hidden);
  _state(tester, AppLifecycleState.paused);
}

void _return(WidgetTester tester) {
  _state(tester, AppLifecycleState.hidden);
  _state(tester, AppLifecycleState.inactive);
  _state(tester, AppLifecycleState.resumed);
}

class _Auth extends Fake with ChangeNotifier implements AuthProvider {
  final biometric = Completer<bool>();
  bool biometricRequested = false;
  AppLifecycleState? biometricLifecycle;
  @override
  bool get isAuthEnabled => true;
  @override
  Future<bool> isBiometricsAuthValid() {
    biometricRequested = true;
    biometricLifecycle = WidgetsBinding.instance.lifecycleState;
    return biometric.future;
  }

  @override
  Future<void> checkDeviceBiometrics() async {}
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
}

class _PaymentChannelProbe extends StatefulWidget {
  const _PaymentChannelProbe(this.child);

  static const channel = MethodChannel('test/wallet/payment');
  final Widget child;

  @override
  State<_PaymentChannelProbe> createState() => _PaymentChannelProbeState();
}

class _PaymentChannelProbeState extends State<_PaymentChannelProbe> {
  @override
  void initState() {
    super.initState();
    _PaymentChannelProbe.channel.setMethodCallHandler((_) async => 'received');
  }

  @override
  void dispose() {
    _PaymentChannelProbe.channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  void pausePriceSources() {}
  @override
  void resumePriceSources({bool force = false}) {}
}

class _Nodes extends Fake with ChangeNotifier implements NodeProvider {
  @override
  bool get isInitializing => true;
}

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  @override
  List<WalletItemBase> get walletItemList => [];
}

class _Connectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  Completer<void>? resume;
  @override
  Future<void> refreshConnectivity() async {
    await resume?.future;
  }
}

class _HeldRead extends FakeLockStorage {
  final resumeRead = Completer<void>();

  @override
  Future<String?> read({required String key}) async {
    if (reads == 1 && !resumeRead.isCompleted) await resumeRead.future;
    return super.read(key: key);
  }
}
