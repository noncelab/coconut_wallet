import 'dart:async';

import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/utils/address_scan_util.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// 카메라 권한이 있는 가짜 카메라. 테스트가 [events]로 QR 인식 결과를 넣는다.
class _CameraPlatform extends MobileScannerPlatform {
  final events = StreamController<BarcodeCapture?>.broadcast(sync: true);

  @override
  Stream<BarcodeCapture?> get barcodesStream => Stream<BarcodeCapture?>.multi((sink) {
    final subscription = events.stream.listen(sink.addSync, onError: sink.addErrorSync, onDone: sink.closeSync);
    sink.onCancel = subscription.cancel;
  }, isBroadcast: true);

  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();

  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions options) async => const MobileScannerViewAttributes(
    cameraDirection: CameraFacing.back,
    currentTorchMode: TorchState.off,
    size: Size(640, 480),
  );

  @override
  Widget buildCameraView() => const SizedBox.expand();

  @override
  Future<void> updateScanWindow(Rect? window) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() => stop();
}

const _address = 'bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080';
const _capture = BarcodeCapture(barcodes: [Barcode(rawValue: _address)]);

void main() {
  late MobileScannerPlatform original;
  late _CameraPlatform camera;

  setUp(() {
    original = MobileScannerPlatform.instance;
    camera = _CameraPlatform();
    MobileScannerPlatform.instance = camera;
  });

  tearDown(() async {
    MobileScannerPlatform.instance = original;
    await camera.events.close();
  });

  final sendScreen = find.text('send-screen');

  /// 지갑 상세 위에 보내기 화면을 띄우고, 보내기 화면에서 스캔 시트를 연다.
  Future<List<String?>> openScanner(WidgetTester tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    final results = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: buildCoconutThemeData(),
        home: const Scaffold(body: Text('wallet-detail')),
      ),
    );
    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder:
            (context) => Scaffold(
              body: TextButton(
                onPressed: () async => results.add(await showAddressScannerBottomSheet(context, title: 'scan')),
                child: const Text('send-screen'),
              ),
            ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(sendScreen);
    await tester.pumpAndSettle();
    expect(find.byType(MobileScanner), findsOneWidget);
    expect(camera.events.hasListener, isTrue, reason: '카메라가 QR을 읽고 있어야 한다');
    return results;
  }

  testWidgets('QR이 한 번 읽히면 주소를 돌려주고 보내기 화면은 그대로다', (tester) async {
    final results = await openScanner(tester);
    camera.events.add(_capture);
    await tester.pumpAndSettle();

    expect(results, [_address]);
    expect(sendScreen, findsOneWidget);
    expect(find.byType(MobileScanner), findsNothing);
  });

  testWidgets('같은 프레임에 두 번 읽혀도 주소는 한 번만 돌려준다', (tester) async {
    final results = await openScanner(tester);
    camera.events
      ..add(_capture)
      ..add(_capture);
    await tester.pumpAndSettle();

    expect(results, [_address]);
    expect(sendScreen, findsOneWidget);
  });

  // 실제 아이폰에서는 첫 인식 0.235·0.248초 뒤, 시트가 다 내려가기 직전에 다시 읽혀 보내기 화면이 닫혔다.
  for (final ms in [50, 120, 190]) {
    testWidgets('시트가 닫히는 중(${ms}ms)에 같은 QR이 다시 읽혀도 보내기 화면은 그대로다', (tester) async {
      final results = await openScanner(tester);
      camera.events.add(_capture);
      await tester.pump();
      await tester.pump(Duration(milliseconds: ms));
      expect(find.byType(MobileScanner), findsOneWidget, reason: '아직 시트가 닫히는 중이어야 한다');
      expect(camera.events.hasListener, isTrue, reason: '닫히는 중에도 카메라가 QR을 읽고 있어야 한다');

      camera.events.add(_capture);
      await tester.pumpAndSettle();

      expect(results, [_address]);
      expect(sendScreen, findsOneWidget);
    });
  }

  testWidgets('뒤로 가기를 누른 직후 QR이 읽혀도 보내기 화면은 그대로다', (tester) async {
    final results = await openScanner(tester);
    await tester.tap(find.descendant(of: find.byType(AppBar), matching: find.byType(IconButton)).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(MobileScanner), findsOneWidget, reason: '아직 시트가 닫히는 중이어야 한다');
    expect(camera.events.hasListener, isTrue, reason: '닫히는 중에도 카메라가 QR을 읽고 있어야 한다');

    camera.events.add(_capture);
    await tester.pumpAndSettle();

    expect(results, [null]);
    expect(sendScreen, findsOneWidget);
  });

  testWidgets('아래로 쓸어 닫는 중에 QR이 읽혀도 보내기 화면은 그대로다', (tester) async {
    final results = await openScanner(tester);
    await tester.timedDrag(find.text('scan'), const Offset(0, 420), const Duration(milliseconds: 700));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    expect(find.byType(MobileScanner), findsOneWidget, reason: '아직 시트가 닫히는 중이어야 한다');
    expect(camera.events.hasListener, isTrue, reason: '닫히는 중에도 카메라가 QR을 읽고 있어야 한다');

    camera.events.add(_capture);
    await tester.pumpAndSettle();

    expect(results, [null]);
    expect(sendScreen, findsOneWidget);
  });

  // 보이스오버의 탭은 손가락 터치와 달리 화면이 바뀔 때 취소되지 않는다. QR을 읽어 시트가 닫히기 시작한 뒤,
  // 접근성 정보가 다음 프레임에 갱신되기 전에 뒤로 가기 탭이 도착하는 경우다.
  testWidgets('QR이 읽힌 직후 보이스오버로 뒤로 가기가 눌려도 보내기 화면은 그대로다', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final results = await openScanner(tester);
      final back = tester.getSemantics(
        find.descendant(of: find.byType(AppBar), matching: find.byType(IconButton)).first,
      );

      camera.events.add(_capture);
      await tester.idle(); // 인식 콜백까지만 처리하고 다음 프레임은 그리지 않는다.
      tester.binding.performSemanticsAction(
        SemanticsActionEvent(type: SemanticsAction.tap, viewId: tester.view.viewId, nodeId: back.id),
      );
      await tester.pumpAndSettle();

      expect(results, [_address]);
      expect(sendScreen, findsOneWidget);
    } finally {
      semantics.dispose();
    }
  });
}
