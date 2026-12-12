import 'package:coconut_wallet/utils/text_utils.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/analytics/analytics_screen_observer.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/constants/app_language.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/model/wallet/watch_only_wallet.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/home/wallet_add/air-gapped/airgap_wallet_add_scanner_screen.dart';
import 'package:coconut_wallet/screens/passphrase_hint/passphrase_hint_flows.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/utils/locale_util.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

class _FakeWalletProvider extends Fake implements WalletProvider {
  int syncCalls = 0;
  Object? syncError;
  Completer<ResultOfSyncFromVault>? syncGate;

  @override
  List<WalletItemBase> get walletItemList => const [];

  @override
  Future<ResultOfSyncFromVault> syncFromThirdParty(
    WatchOnlyWallet wallet, {
    bool allowExistingHotWallet = false,
  }) async {
    syncCalls++;
    if (syncGate != null) return await syncGate!.future;
    if (syncError != null) throw syncError!;
    return ResultOfSyncFromVault(result: WalletSyncResult.newWalletAdded, walletId: 77);
  }
}

class _FakePreferenceProvider extends Fake implements PreferenceProvider {
  _FakePreferenceProvider(this.language);

  @override
  final String language;
}

class _RouteObserver extends NavigatorObserver {
  final events = <String>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    events.add('push ${route.settings.name} after ${previousRoute?.settings.name}');
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    events.add('pop ${route.settings.name} to ${previousRoute?.settings.name}');
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    events.add('remove ${route.settings.name}');
  }
}

class _CameraPlatform extends MobileScannerPlatform {
  int starts = 0;
  int stops = 0;
  int disposals = 0;
  bool failNextStop = false;
  MobileScannerErrorCode? startError;

  @override
  Stream<BarcodeCapture?> get barcodesStream => const Stream.empty();

  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();

  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Widget buildCameraView() => const SizedBox.expand();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions options) async {
    starts++;
    if (startError != null) {
      throw MobileScannerException(errorCode: startError!);
    }
    return const MobileScannerViewAttributes(
      cameraDirection: CameraFacing.back,
      currentTorchMode: TorchState.off,
      numberOfCameras: 1,
      initialDeviceOrientation: DeviceOrientation.portraitUp,
      size: Size(640, 480),
    );
  }

  @override
  Future<void> stop() async {
    stops++;
    if (failNextStop) {
      failNextStop = false;
      throw PlatformException(code: 'camera_stop_failed');
    }
  }

  @override
  Future<void> updateScanWindow(Rect? window) async {}

  @override
  Future<void> dispose() async => disposals++;
}

class _Harness {
  bool readOnly = false;
  bool askFingerprint = true;

  /// 힌트 보관이 기기를 읽을 때 여는 방식 그대로 연다
  bool viaHintFlow = false;

  /// 실제 분석 관찰자가 남긴 화면 이름
  final screens = <String>[];
  Object? popped;
  final camera = _CameraPlatform();
  final wallets = _FakeWalletProvider();
  final navigatorKey = GlobalKey<NavigatorState>();
  final routes = _RouteObserver();
  final captureKey = GlobalKey();
  int getCalls = 0;
  int hasStringsCalls = 0;
  Future<Object?> Function()? clipboardRead;
  bool failNextHasStrings = false;
  late BuildContext screenContext;

  Future<void> mount(
    WidgetTester tester, {
    bool pushScanner = false,
    WalletImportSource source = WalletImportSource.extendedPublicKey,
    CoconutThemeVariant? theme,
    double textScale = 1,
    AppLanguage language = AppLanguage.ko,
  }) async {
    NetworkType.setNetworkType(NetworkType.regtest);
    LocaleSettings.setLocaleSync(resolveAppLocale(language.code));
    addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previousCamera = MobileScannerPlatform.instance;
    MobileScannerPlatform.instance = camera;
    addTearDown(() => MobileScannerPlatform.instance = previousCamera);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.hasStrings') {
          hasStringsCalls++;
          if (failNextHasStrings) {
            failNextHasStrings = false;
            throw PlatformException(code: 'clipboard_unavailable');
          }
          return {'value': true};
        }
        if (call.method == 'Clipboard.getData') {
          getCalls++;
          return await clipboardRead?.call();
        }
        return null;
      },
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });
    Widget scanner() => LoaderOverlay(
      child: Builder(
        builder: (context) {
          screenContext = context;
          return WalletAddScannerScreen(importSource: source, readOnly: readOnly, askFingerprint: askFingerprint);
        },
      ),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          InheritedProvider<WalletProvider>.value(value: wallets),
          InheritedProvider<PreferenceProvider>.value(value: _FakePreferenceProvider(language.code)),
          Provider<AnalyticsService>.value(value: AnalyticsService(null, true)),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          navigatorObservers: [
            routes,
            AnalyticsScreenObserver(logScreenView: (name) => name == '/' ? null : screens.add(name)),
          ],
          theme: buildCoconutThemeData(variant: theme),
          builder:
              (context, child) => RepaintBoundary(
                key: captureKey,
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
                  child: child!,
                ),
              ),
          routes: {'/wallet-detail': (_) => const Scaffold(body: Text('imported wallet'))},
          home: pushScanner ? const Scaffold(body: Text('wallet home')) : scanner(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (pushScanner) {
      final Future<Object?> result =
          viaHintFlow
              ? PassphraseHintFlows.readWallet(navigatorKey.currentContext!, source, base: !askFingerprint)
              : navigatorKey.currentState!.push<Object?>(
                MaterialPageRoute<Object?>(
                  settings: const RouteSettings(name: AppRouteNames.walletAddScanner),
                  builder: (_) => scanner(),
                ),
              );
      unawaited(result.then((result) => popped = result));
      await tester.pumpAndSettle();
    }
  }

  Future<void> capture(WidgetTester tester, String name) async {
    final directory = Platform.environment['CAMERA_IMPORT_EVIDENCE_DIR'];
    if (directory == null) return;
    final boundary = captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(directory).create(recursive: true);
        await File('$directory/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    });
  }

  Future<void> paste(WidgetTester tester) async {
    await tester.tap(find.text(t.wallet_add_scanner_screen.paste.paste_button));
    await tester.pumpAndSettle();
  }

  Future<void> dismissError(WidgetTester tester) async {
    await tester.tap(find.text(t.confirm));
    await tester.pumpAndSettle();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fontLoader =
        FontLoader('Pretendard')
          ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Pretendard-Bold.ttf'));
    await fontLoader.load();
  });
  const publicTestKey =
      'tpubDDMbU29QrSafD2Ui4yGv31Xp3PPSMvudreoohYjR8xLTng7hbsjYwUTeRhiKULFqX16M5M8zZh9siw5i6RRyisc6LtWjr1FwBYTiZUGGYJN';

  for (final cancel in [true, false]) {
    testWidgets('camera denied manual paste survives ${cancel ? 'cancel' : 'barrier dismissal'} and imports', (
      tester,
    ) async {
      final harness = _Harness()..clipboardRead = () async => {'text': publicTestKey};
      harness.camera.startError = MobileScannerErrorCode.permissionDenied;
      await harness.mount(tester, pushScanner: true);
      expect(
        find.text(TextUtils.preventLineBreakInsideWords(t.coconut_qr_scanner.camera_error.need_camera_permission)),
        findsOneWidget,
      );
      await harness.capture(tester, 'denied-${cancel ? 'cancel' : 'barrier'}-dialog');
      if (cancel) {
        await tester.tap(find.text(t.cancel));
      } else {
        await tester.tapAt(const Offset(5, 5));
      }
      await tester.pumpAndSettle();
      await harness.capture(tester, 'denied-${cancel ? 'cancel' : 'barrier'}-dismissed');
      expect(find.byType(WalletAddScannerScreen), findsOneWidget);
      expect(find.text(t.wallet_add_scanner_screen.paste.paste_button).hitTestable(), findsOneWidget);
      expect(tester.widget<MobileScanner>(find.byType(MobileScanner)).controller!.value.isRunning, isFalse);
      await harness.paste(tester);
      await tester.tap(find.text(t.wallet_add_scanner_screen.paste.mfp_skip));
      await tester.pumpAndSettle();
      expect(harness.wallets.syncCalls, 1);
      expect(find.text('imported wallet'), findsOneWidget);
      debugPrint('denied manual import navigation: ${harness.routes.events}');
      expect(harness.camera.disposals, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('wallet home'), findsOneWidget);
      expect(find.byType(WalletAddScannerScreen), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('camera denied manual import can go back after dismissing permission dialog', (tester) async {
    final harness = _Harness();
    harness.camera.startError = MobileScannerErrorCode.permissionDenied;
    await harness.mount(tester, pushScanner: true);
    await tester.tap(find.text(t.cancel));
    await tester.pumpAndSettle();
    expect(find.byType(WalletAddScannerScreen), findsOneWidget);
    await tester.tap(find.byTooltip(MaterialLocalizations.of(harness.screenContext).closeButtonTooltip));
    await tester.pumpAndSettle();
    expect(find.text('wallet home'), findsOneWidget);
    expect(harness.camera.disposals, 1);
    expect(harness.wallets.syncCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('camera denied manual import clears its routes after delayed persistence', (tester) async {
    final harness = _Harness()..clipboardRead = () async => {'text': publicTestKey};
    harness.camera.startError = MobileScannerErrorCode.permissionDenied;
    final gate = Completer<ResultOfSyncFromVault>();
    harness.wallets.syncGate = gate;
    await harness.mount(tester, pushScanner: true);
    await tester.tap(find.text(t.cancel));
    await tester.pumpAndSettle();
    await harness.paste(tester);
    await tester.tap(find.text(t.wallet_add_scanner_screen.paste.mfp_skip));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(harness.wallets.syncCalls, 1);
    expect(harness.screenContext.loaderOverlay.visible, isTrue);
    gate.complete(ResultOfSyncFromVault(result: WalletSyncResult.newWalletAdded, walletId: 77));
    await tester.pumpAndSettle();
    expect(find.text('imported wallet'), findsOneWidget);
    expect(harness.camera.disposals, 1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('wallet home'), findsOneWidget);
    expect(find.byType(WalletAddScannerScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('camera denied QR-only import still closes after permission dialog', (tester) async {
    final harness = _Harness();
    harness.camera.startError = MobileScannerErrorCode.permissionDenied;
    await harness.mount(tester, pushScanner: true, source: WalletImportSource.coconutVault);
    expect(find.text(t.wallet_add_scanner_screen.paste.paste_button), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    harness.camera.startError = null;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(harness.camera.starts, 1);
    expect(tester.widget<MobileScanner>(find.byType(MobileScanner)).controller!.value.isRunning, isFalse);
    await tester.tap(find.text(t.cancel));
    await tester.pumpAndSettle();
    expect(find.byType(WalletAddScannerScreen), findsNothing);
    expect(find.text('wallet home'), findsOneWidget);
    expect(harness.camera.disposals, 1);
    expect(tester.takeException(), isNull);
  });

  for (final scale in [0.8, 2.0]) {
    testWidgets('camera denied dark manual import remains reachable at text scale $scale', (tester) async {
      final previousErrorHandler = FlutterError.onError;
      FlutterError.onError = (details) {
        FlutterError.dumpErrorToConsole(details, forceReport: true);
        previousErrorHandler?.call(details);
      };
      addTearDown(() => FlutterError.onError = previousErrorHandler);
      final harness = _Harness()..clipboardRead = () async => {'text': publicTestKey};
      harness.camera.startError = MobileScannerErrorCode.permissionDenied;
      await harness.mount(tester, pushScanner: true, theme: CoconutThemeVariant.dark, textScale: scale);
      await tester.tap(find.text(t.cancel));
      await tester.pumpAndSettle();
      await harness.capture(tester, 'denied-dark-scale-$scale');
      expect(find.text(t.wallet_add_scanner_screen.paste.paste_button).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await harness.paste(tester);
      await harness.capture(tester, 'denied-dark-scale-$scale-mfp');
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(t.wallet_add_scanner_screen.paste.mfp_skip));
      await tester.pumpAndSettle();
      expect(harness.wallets.syncCalls, 1);
      expect(find.text('imported wallet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('camera denied manual import recovers scanning after grant and resume', (tester) async {
    final harness = _Harness();
    harness.camera.startError = MobileScannerErrorCode.permissionDenied;
    await harness.mount(tester, pushScanner: true);
    await tester.tap(find.text(t.go_to_settings));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    harness.camera.startError = null;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    final camera = tester.widget<MobileScanner>(find.byType(MobileScanner));
    expect(camera.controller!.value.isRunning, isFalse);
    expect(harness.camera.starts, 1);
    await tester.tap(find.text(t.cancel));
    await tester.pumpAndSettle();
    expect(camera.controller!.value.isRunning, isTrue);
    expect(harness.camera.starts, 2);
    camera.onDetect!(const BarcodeCapture(barcodes: [Barcode(rawValue: publicTestKey)]));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.wallet_add_scanner_screen.paste.mfp_skip));
    await tester.pumpAndSettle();
    expect(harness.getCalls, 0);
    expect(harness.wallets.syncCalls, 1);
    expect(find.text('imported wallet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disposing manual import while permission dialog is open leaves no pending route pop', (tester) async {
    final harness = _Harness();
    harness.camera.startError = MobileScannerErrorCode.permissionDenied;
    await harness.mount(tester, pushScanner: true);
    expect(
      find.text(TextUtils.preventLineBreakInsideWords(t.coconut_qr_scanner.camera_error.need_camera_permission)),
      findsOneWidget,
    );
    harness.navigatorKey.currentState!.removeRoute(ModalRoute.of(harness.screenContext)!);
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.cancel));
    await tester.pumpAndSettle();
    expect(find.text('wallet home'), findsOneWidget);
    expect(find.byType(WalletAddScannerScreen), findsNothing);
    expect(harness.camera.disposals, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('camera unavailable manual paste remains usable', (tester) async {
    final harness = _Harness()..clipboardRead = () async => {'text': publicTestKey};
    harness.camera.startError = MobileScannerErrorCode.genericError;
    await harness.mount(tester, pushScanner: true);
    expect(
      find.text(TextUtils.preventLineBreakInsideWords(t.coconut_qr_scanner.camera_error.need_camera_permission)),
      findsNothing,
    );
    await harness.paste(tester);
    await tester.tap(find.text(t.wallet_add_scanner_screen.paste.mfp_skip));
    await tester.pumpAndSettle();
    expect(harness.wallets.syncCalls, 1);
    expect(find.text('imported wallet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('camera allowed manual-capable import still accepts scanned public key', (tester) async {
    final harness = _Harness();
    await harness.mount(tester, pushScanner: true);
    final camera = tester.widget<MobileScanner>(find.byType(MobileScanner));
    expect(camera.controller!.value.isRunning, isTrue);
    camera.onDetect!(const BarcodeCapture(barcodes: [Barcode(rawValue: publicTestKey)]));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.wallet_add_scanner_screen.paste.mfp_skip));
    await tester.pumpAndSettle();
    expect(harness.getCalls, 0);
    expect(harness.wallets.syncCalls, 1);
    expect(harness.camera.stops, 1);
    expect(find.text('imported wallet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('clipboard platform failure displays an error and allows another paste attempt', (tester) async {
    final harness = _Harness();
    harness.clipboardRead = () async {
      if (harness.getCalls == 1) throw PlatformException(code: 'paste_denied');
      return null;
    };
    await harness.mount(tester);
    await harness.paste(tester);
    final firstError = tester.takeException();
    if (find.text(t.confirm).evaluate().isNotEmpty) await harness.dismissError(tester);
    await harness.paste(tester);
    expect(harness.getCalls, 2);
    expect(firstError, isNull);
    expect(tester.takeException(), isNull);
    expect(find.text(t.confirm), findsOneWidget);
    expect(harness.screenContext.loaderOverlay.visible, isFalse);
  });

  testWidgets('camera stop failure is caught and does not permanently lock clipboard import', (tester) async {
    final harness = _Harness();
    await harness.mount(tester);
    harness.camera.failNextStop = true;
    await harness.paste(tester);
    final firstError = tester.takeException();
    if (find.text(t.confirm).evaluate().isNotEmpty) await harness.dismissError(tester);
    await harness.paste(tester);
    expect(harness.getCalls, 1);
    expect(firstError, isNull);
    expect(tester.takeException(), isNull);
    expect(find.text(t.confirm), findsOneWidget);
  });

  testWidgets('clipboard availability failure does not throw and a later resume can enable paste', (tester) async {
    final harness = _Harness()..failNextHasStrings = true;
    await harness.mount(tester);
    expect(tester.takeException(), isNull);
    expect(find.text(t.wallet_add_scanner_screen.paste.paste_button), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text(t.wallet_add_scanner_screen.paste.paste_button), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final clipboardResult in [
    null,
    <String, String>{'text': ''},
    <String, String>{'text': 'not-a-wallet-key'},
  ]) {
    testWidgets('denied empty or invalid clipboard remains retryable: $clipboardResult', (tester) async {
      final harness = _Harness()..clipboardRead = () async => clipboardResult;
      await harness.mount(tester);
      await harness.paste(tester);
      expect(find.text(t.confirm), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(harness.camera.stops, 1);
      await harness.dismissError(tester);
      expect(harness.camera.starts, 2);
      expect(harness.screenContext.loaderOverlay.visible, isFalse);
      await harness.paste(tester);
      expect(harness.getCalls, 2);
      expect(find.text(t.confirm), findsOneWidget);
      await harness.dismissError(tester);
    });
  }

  testWidgets('rapid duplicate paste taps share one in-flight clipboard request', (tester) async {
    final gate = Completer<Object?>();
    final harness = _Harness()..clipboardRead = () => gate.future;
    await harness.mount(tester);
    await tester.tap(find.text(t.wallet_add_scanner_screen.paste.paste_button));
    await tester.pump();
    await tester.tap(find.text(t.wallet_add_scanner_screen.paste.paste_button));
    await tester.pump();
    expect(harness.getCalls, 1);
    expect(harness.camera.stops, 1);
    gate.complete(null);
    await tester.pumpAndSettle();
    expect(find.text(t.confirm), findsOneWidget);
    await harness.dismissError(tester);
    expect(harness.camera.starts, 2);
    expect(tester.takeException(), isNull);
  });

  for (final failure in [false, true]) {
    testWidgets('leaving during clipboard ${failure ? 'failure' : 'read'} does not use disposed context', (
      tester,
    ) async {
      final gate = Completer<Object?>();
      final harness = _Harness()..clipboardRead = () => gate.future;
      await harness.mount(tester);
      await tester.tap(find.text(t.wallet_add_scanner_screen.paste.paste_button));
      await tester.pump();
      expect(harness.getCalls, 1);
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      if (failure) {
        gate.completeError(PlatformException(code: 'paste_denied'));
      } else {
        gate.complete(null);
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(harness.camera.disposals, 1);
    });
  }

  for (final fromCamera in [true, false]) {
    testWidgets('읽기 전용: ${fromCamera ? '카메라' : '붙여넣기'}로 읽은 지갑을 들고 닫기만 하고 추가하지 않는다', (tester) async {
      final harness =
          _Harness()
            ..readOnly = true
            ..clipboardRead = () async => {'text': publicTestKey};
      await harness.mount(tester, pushScanner: true);
      if (fromCamera) {
        tester.widget<MobileScanner>(find.byType(MobileScanner)).onDetect!(
          const BarcodeCapture(barcodes: [Barcode(rawValue: publicTestKey)]),
        );
        await tester.pumpAndSettle();
      } else {
        await harness.paste(tester);
      }
      await tester.tap(find.text(t.wallet_add_scanner_screen.paste.mfp_skip));
      await tester.pumpAndSettle();
      expect(harness.wallets.syncCalls, 0);
      expect(harness.popped, isA<WatchOnlyWallet>());
      expect(find.text('wallet home'), findsOneWidget);
      expect(find.text('imported wallet'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final fromCamera in [true, false]) {
    testWidgets('읽기 전용, 기본 지갑: ${fromCamera ? '카메라' : '붙여넣기'}로 xpub을 읽어도 마스터 핑거프린트를 묻지 않는다', (tester) async {
      final harness =
          _Harness()
            ..readOnly = true
            ..askFingerprint = false
            ..clipboardRead = () async => {'text': publicTestKey};
      await harness.mount(tester, pushScanner: true);
      if (fromCamera) {
        tester.widget<MobileScanner>(find.byType(MobileScanner)).onDetect!(
          const BarcodeCapture(barcodes: [Barcode(rawValue: publicTestKey)]),
        );
        await tester.pumpAndSettle();
      } else {
        await harness.paste(tester);
      }
      expect(find.text(t.wallet_add_scanner_screen.paste.mfp_skip), findsNothing);
      expect(harness.popped, isA<WatchOnlyWallet>());
      expect(harness.wallets.syncCalls, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('읽기 전용: 디스크립터를 붙여 넣어 만든 지갑도 붙여넣기로 읽고, 추가하지 않는다', (tester) async {
    final harness =
        _Harness()
          ..viaHintFlow = true
          ..askFingerprint = false
          ..clipboardRead = () async => {'text': publicTestKey};
    await harness.mount(tester, pushScanner: true, source: WalletImportSource.descriptor);
    expect(find.text(t.wallet_add_scanner_screen.paste.paste_button), findsOneWidget);
    await harness.paste(tester);
    expect(harness.wallets.syncCalls, 0);
    expect(harness.popped, isA<WatchOnlyWallet>());
    expect(find.text('wallet home'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('읽기 전용: 힌트 찾기에서 xpub을 붙여 넣어도 화면 이름은 힌트 보관 하나뿐이다', (tester) async {
    final harness =
        _Harness()
          ..viaHintFlow = true
          ..clipboardRead = () async => {'text': publicTestKey};
    await harness.mount(tester, pushScanner: true);
    await harness.paste(tester);
    expect(find.text(t.wallet_add_scanner_screen.paste.mfp_skip), findsOneWidget);
    expect(harness.screens.toSet(), {PassphraseHintFlows.routeName});
    await tester.tap(find.text(t.wallet_add_scanner_screen.paste.mfp_skip));
    await tester.pumpAndSettle();
    expect(harness.popped, isA<WatchOnlyWallet>());
    expect(harness.screens.toSet(), {PassphraseHintFlows.routeName});
  });

  testWidgets('지갑 추가: 마스터 핑거프린트 시트는 원래 화면 이름으로 남는다', (tester) async {
    final harness = _Harness()..clipboardRead = () async => {'text': publicTestKey};
    await harness.mount(tester, pushScanner: true);
    await harness.paste(tester);
    expect(harness.screens, [AppRouteNames.walletAddScanner, AnalyticsScreenNames.walletAddAirgapMfpSheet]);
    await tester.tap(find.text(t.wallet_add_scanner_screen.paste.mfp_skip));
    await tester.pumpAndSettle();
  });

  testWidgets('읽기 전용: 읽지 못하면 "지갑 추가 실패"가 아니라 읽지 못했다고 말한다', (tester) async {
    final harness =
        _Harness()
          ..readOnly = true
          ..clipboardRead = () async => {'text': 'not a wallet'};
    await harness.mount(tester, pushScanner: true);
    await harness.paste(tester);
    expect(tester.widget<CoconutPopup>(find.byType(CoconutPopup)).title, t.alert.wallet_add.read_failed);
    await harness.dismissError(tester);
    expect(harness.popped, isNull);
  });

  testWidgets('valid public key imports once after the optional fingerprint sheet', (tester) async {
    final harness = _Harness()..clipboardRead = () async => {'text': publicTestKey};
    await harness.mount(tester);
    await harness.paste(tester);
    await tester.tap(find.text(t.wallet_add_scanner_screen.paste.mfp_skip));
    await tester.pumpAndSettle();
    expect(harness.wallets.syncCalls, 1);
    expect(find.text('imported wallet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wallet persistence failure hides the loader and leaves the scanner retryable', (tester) async {
    final harness = _Harness()..clipboardRead = () async => {'text': publicTestKey};
    final gate = Completer<ResultOfSyncFromVault>();
    harness.wallets.syncGate = gate;
    await harness.mount(tester);
    await harness.paste(tester);
    await tester.tap(find.text(t.wallet_add_scanner_screen.paste.mfp_skip));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(harness.screenContext.loaderOverlay.visible, isTrue);
    expect(harness.wallets.syncCalls, 1);
    gate.completeError(StateError('storage unavailable'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(t.confirm), findsOneWidget);
    await harness.dismissError(tester);
    expect(harness.screenContext.loaderOverlay.visible, isFalse);
    expect(tester.widget<MobileScanner>(find.byType(MobileScanner)).controller!.value.isRunning, isTrue);
    expect(tester.takeException(), isNull);
    harness.wallets.syncGate = null;
    await harness.paste(tester);
    await tester.tap(find.text(t.wallet_add_scanner_screen.paste.mfp_skip));
    await tester.pumpAndSettle();
    expect(harness.wallets.syncCalls, 2);
    expect(find.text('imported wallet'), findsOneWidget);
  });

  testWidgets('leaving while wallet persistence finishes does not navigate or restart a disposed scanner', (
    tester,
  ) async {
    final harness = _Harness()..clipboardRead = () async => {'text': publicTestKey};
    final gate = Completer<ResultOfSyncFromVault>();
    harness.wallets.syncGate = gate;
    await harness.mount(tester);
    await harness.paste(tester);
    await tester.tap(find.text(t.wallet_add_scanner_screen.paste.mfp_skip));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(harness.screenContext.loaderOverlay.visible, isTrue);
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    gate.complete(ResultOfSyncFromVault(result: WalletSyncResult.newWalletAdded, walletId: 77));
    await tester.pumpAndSettle();
    expect(find.text('imported wallet'), findsNothing);
    expect(harness.camera.disposals, 1);
    expect(harness.camera.starts, 1);
    expect(tester.takeException(), isNull);
  });

  // 안내 글은 조각을 이어 붙인다. 영어 어순 언어(en·es·de·th·id)는 "선택" 뒤에 메뉴 이름, 한국어 어순 언어(ko·ja)는 메뉴 이름
  // 뒤에 "선택"이 온다. 조각의 문구가 아니라 붙이는 순서만 본다
  for (final language in AppLanguage.values) {
    testWidgets('SeedSigner guide in ${language.code} puts the menu name '
        '${language.hasEnglishWordOrder ? 'after' : 'before'} "select"', (tester) async {
      final harness = _Harness();
      await harness.mount(tester, source: WalletImportSource.seedSigner, language: language);
      final guide = t.wallet_add_scanner_screen.guide_seedsigner;
      final select = t.wallet_add_scanner_screen.select;

      final texts =
          tester
              .widgetList<RichText>(find.byType(RichText))
              .map((richText) => richText.text.toPlainText())
              .where((text) => text.contains(guide.step6))
              .toList();
      expect(texts, hasLength(1));
      for (final (step, menu) in [
        (guide.step1, guide.step1_em),
        (guide.step2, guide.step2_em),
        (guide.step3, guide.step3_em),
      ]) {
        expect(texts.single, contains(language.hasEnglishWordOrder ? '$step$select$menu' : '$step$menu$select'));
      }
      expect(tester.takeException(), isNull);
    });
  }

  // 태국어·인도네시아어 조각이 코드가 붙이는 자리에 맞는지 화면에 나온 안내 글로 본다: 공백이 겹치지 않고 "선택"이 거듭 나오지 않는다
  for (final language in [AppLanguage.th, AppLanguage.id]) {
    for (final (source, marker) in <(WalletImportSource, String Function())>[
      (WalletImportSource.seedSigner, () => t.wallet_add_scanner_screen.guide_seedsigner.step6),
      (WalletImportSource.keystone, () => t.wallet_add_scanner_screen.guide_keystone.step0),
      (WalletImportSource.jade, () => t.wallet_add_scanner_screen.guide_jade.step0_preposition),
      (WalletImportSource.coldCard, () => t.wallet_add_scanner_screen.guide_coldcard.step4_preposition),
      (WalletImportSource.krux, () => t.wallet_add_scanner_screen.guide_krux.step0),
      (WalletImportSource.passport, () => t.wallet_add_scanner_screen.guide_passport.note),
    ]) {
      testWidgets('${language.code} ${source.name} guide joins its parts with single spaces', (tester) async {
        final harness = _Harness();
        await harness.mount(tester, source: source, language: language);
        final select = RegExp.escape(t.wallet_add_scanner_screen.select);

        final guides =
            tester
                .widgetList<RichText>(find.byType(RichText))
                .map((richText) => richText.text.toPlainText())
                .where((text) => text.contains(marker()))
                .toList();
        expect(guides, hasLength(1));
        expect(guides.single, contains(t.wallet_add_scanner_screen.select));
        for (final line in guides.single.split('\n')) {
          expect(line.trim(), isNot(matches(RegExp(' {2,}|$select\\s*$select'))), reason: '"$line"');
        }
        expect(tester.takeException(), isNull);
      });
    }
  }
}
