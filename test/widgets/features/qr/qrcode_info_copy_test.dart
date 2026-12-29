import 'dart:async';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/common/qr_with_copy_text_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_detail_receive_address_screen.dart';
import 'package:coconut_wallet/widgets/common/buttons/copy_text_container.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:coconut_wallet/widgets/features/qr/adaptive_qr_image.dart';
import 'package:coconut_wallet/widgets/features/qr/input_and_share_overlay.dart';
import 'package:coconut_wallet/widgets/features/qr/qrcode_info.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../fixtures/fiat_quote_providers.dart';
import '../../../fixtures/receive_amount_app.dart';
import '../../../fixtures/receive_amount_fonts.dart';
import '../../../fixtures/receive_amount_wallet.dart';

void main() {
  final copied = <String>[];

  setUp(() {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    NetworkType.setNetworkType(NetworkType.regtest);
    copied.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      },
    );
  });

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );

  final captureKey = GlobalKey();
  Future<void> pumpQr(WidgetTester tester, {String data = receiveAmountTestAddress, bool isAddress = true}) =>
      tester.pumpWidget(
        receiveAmountApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: QrCodeInfo(qrData: data, isAddress: isAddress, qrCaptureKey: captureKey),
            ),
          ),
          prices: QuotePrices(),
        ),
      );

  final notice = find.text('주소가 복사됐어요');
  final qrNotice = find.descendant(of: find.byType(AnimatedScale), matching: notice);
  final boxNotice = find.descendant(
    of: find.ancestor(of: find.byType(CopyTextContainer), matching: find.byType(Stack)).first,
    matching: notice,
  );
  final toast = find.text(t.copied);

  Future<void> showNotice(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  // 알림 문구가 배치된 다음 프레임에 스크롤이 시작되므로 프레임을 하나 더 준 뒤 스크롤이 끝날 때까지 넘긴다.
  Future<void> settleReveal(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  // 한 번에 넘기면 타이머가 일찍 끝나도 사라지는 첫 프레임이라 문구가 남아 있다. 나눠서 사라질 시간을 준다.
  Future<void> passTwoSecondsFromShown(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 1350));
    await tester.pump(const Duration(milliseconds: 250));
    expect(notice, findsOne, reason: 'still shown just before 2 s');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 250));
  }

  testWidgets('address QR: tap copies the QR data and frosts the QR with the notice for 2 s', (tester) async {
    await pumpQr(tester);
    expect(notice, findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
    await tester.tap(find.byType(AdaptiveQrImage));
    await showNotice(tester);
    expect(copied, [receiveAmountTestAddress]);
    expect(qrNotice, findsOne);
    expect(boxNotice, findsNothing);
    expect(find.descendant(of: find.byType(AnimatedScale), matching: find.byType(BackdropFilter)), findsOne);
    expect(toast, findsNothing);
    expect(find.descendant(of: find.byKey(captureKey), matching: notice), findsNothing);
    await passTwoSecondsFromShown(tester);
    expect(notice, findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('address box: tap copies and shows the notice on the box, not the bottom toast', (tester) async {
    const uri = 'bitcoin:$receiveAmountTestAddress?amount=0.001';
    await pumpQr(tester, data: uri);
    await tester.tap(find.byType(CopyTextContainer));
    await showNotice(tester);
    expect(copied, [uri]);
    expect(boxNotice, findsOne);
    expect(qrNotice, findsNothing);
    expect(toast, findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.byType(AdaptiveQrImage));
    await showNotice(tester);
    expect(copied, [uri, uri]);
    expect(qrNotice, findsOne);
    expect(boxNotice, findsNothing);
    await passTwoSecondsFromShown(tester);
    expect(notice, findsNothing, reason: 'a new copy restarts the 2 s');
  });

  testWidgets('a new address or amount takes the notice down', (tester) async {
    await pumpQr(tester);
    await tester.tap(find.byType(AdaptiveQrImage));
    await showNotice(tester);
    expect(qrNotice, findsOne);
    await pumpQr(tester, data: 'bitcoin:$receiveAmountTestAddress?amount=0.001');
    await tester.pump(const Duration(milliseconds: 250));
    expect(notice, findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('pressing the QR shrinks it to 0.97 and releasing restores it', (tester) async {
    await pumpQr(tester);
    double scale() => tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;
    final gesture = await tester.startGesture(tester.getCenter(find.byType(AdaptiveQrImage)));
    await tester.pump(const Duration(milliseconds: 150));
    expect(scale(), 0.97);
    await gesture.up();
    await tester.pump();
    expect(scale(), 1);
    expect(copied, [receiveAmountTestAddress]);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('screen readers hear the address QR as a copy button that copies once', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpQr(tester);
    final button = find.semantics.byLabel('주소 복사');
    expect(button, findsOne);
    expect(button.evaluate().single, containsSemantics(isButton: true, hasTapAction: true));
    expect(find.semantics.byLabel('qr code'), findsNothing);
    expect(find.semantics.byLabel('주소가 복사됐어요'), findsNothing);
    tester.semantics.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(copied, [receiveAmountTestAddress]);
    expect(find.semantics.byLabel('주소가 복사됐어요'), findsOne);
    expect(
      find.semantics.byLabel('주소가 복사됐어요').evaluate().single,
      containsSemantics(isLiveRegion: true, isImage: false),
    );
    await tester.pump(const Duration(milliseconds: 1800));
    expect(find.semantics.byLabel('주소가 복사됐어요'), findsOne);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.semantics.byLabel('주소가 복사됐어요'), findsNothing);
    semantics.dispose();
  });

  testWidgets('non-address QR (backup data) keeps the old behavior', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpQr(tester, data: 'backup-data', isAddress: false);
    expect(notice, findsNothing);
    expect(find.semantics.byLabel('qr code'), findsOne);
    expect(find.semantics.byLabel('주소 복사'), findsNothing);
    expect(find.byType(AnimatedScale), findsNothing);
    await tester.tap(find.byType(AdaptiveQrImage));
    await tester.pump();
    expect(copied, isEmpty);
    await tester.tap(find.byType(CopyTextContainer));
    await tester.pump();
    expect(copied, ['backup-data']);
    expect(toast, findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    semantics.dispose();
  });

  // 받기 화면은 하단 버튼 영역(그라데이션 포함)이 본문 아래를 덮는다. 작은 화면에서는 주소 박스가 그 밑에 깔린다.
  for (final (phone, size, top, bottom, scrolls) in const [
    ('iPhone SE', Size(375, 667), 20.0, 0.0, true),
    ('iPhone 15', Size(393, 852), 59.0, 34.0, false),
  ]) {
    testWidgets(
      'receive screen on $phone: the copied box ${scrolls ? 'scrolls above' : 'stays clear of'} the buttons',
      (tester) async {
        tester.view
          ..devicePixelRatio = 3
          ..physicalSize = size * 3
          ..padding = FakeViewPadding(top: top * 3, bottom: bottom * 3)
          ..viewPadding = FakeViewPadding(top: top * 3, bottom: bottom * 3);
        addTearDown(tester.view.reset);
        await loadReceiveAmountFonts(tester);
        await tester.pumpWidget(
          ChangeNotifierProvider<WalletProvider>(
            create: (_) => ReceiveAmountWalletProvider(),
            child: receiveAmountApp(
              prices: QuotePrices(),
              theme: receiveAmountFontTheme(CoconutThemeVariant.dark),
              home: const ReceiveAddressScreen(id: 1),
            ),
          ),
        );
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 250));
        }
        final covered = InputAndShareOverlay.coveredHeightOf(tester.element(find.byType(QrCodeInfo)));
        expect(covered, greaterThan(0));
        final overlayTop = size.height - covered;
        final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
        final box = tester.getRect(find.byType(CopyTextContainer));
        expect(box.bottom > overlayTop, scrolls, reason: 'only a small screen starts with the box under the buttons');

        await tester.tapAt(Offset(box.right - 28, box.center.dy));
        await settleReveal(tester);
        expect(copied, [receiveAmountTestAddress]);
        expect(notice, findsOne);
        final boxBottom = tester.getRect(find.byType(CopyTextContainer)).bottom;
        expect(boxBottom, scrolls ? closeTo(overlayTop, 0.5) : lessThanOrEqualTo(overlayTop));
        expect(
          tester.getRect(notice).bottom,
          lessThan(tester.getRect(find.text(t.address_list_screen.set_amount)).top),
        );
        expect(scroll.pixels > 0, scrolls, reason: 'scroll only when the buttons cover the box');
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  // 주소 목록과 주소 검색은 QR을 90% 시트로 띄운다. 다중 서명 지갑 주소처럼 긴 주소를 쓴다.
  const longAddress = 'bcrt1qdgawn8wyfxvp9a4f0g7wcx5nf0z24d8j59aqv77455p84hk2km7qem666g';
  Future<Rect> openAddressSheet(
    WidgetTester tester, {
    required Size size,
    required double textScale,
    required bool withButtons,
  }) async {
    // 주소 목록은 버튼이 있는 끌어 내리는 시트, 주소 검색은 버튼 없는 고정 시트로 띄운다.
    Widget sheet([ScrollController? scrollController]) => QrWithCopyTextScreen(
      scrollController: scrollController,
      showBottomActions: withButtons,
      qrcodeTopWidget: const Text("m/48'/1'/0'/2'/0/0"),
      qrData: longAddress,
      isAddress: true,
      title: 'address',
      isBottom: true,
      showPulldownMenu: false,
    );
    tester.view
      ..devicePixelRatio = 3
      ..physicalSize = size * 3
      ..padding = const FakeViewPadding(top: 20 * 3)
      ..viewPadding = const FakeViewPadding(top: 20 * 3);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await loadReceiveAmountFonts(tester);
    await tester.pumpWidget(
      receiveAmountApp(
        prices: QuotePrices(),
        theme: receiveAmountFontTheme(CoconutThemeVariant.dark),
        home: Builder(
          builder:
              (context) => TextButton(
                onPressed:
                    () => CommonBottomSheets.showCustomHeightBottomSheet(
                      context: context,
                      screenName: 'address_qr',
                      heightRatio: 0.9,
                      child: withButtons ? null : sheet(),
                      childBuilder: withButtons ? (scrollController) => sheet(scrollController) : null,
                    ),
                child: const Text('Open'),
              ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    return tester.getRect(find.descendant(of: find.byType(QrWithCopyTextScreen), matching: find.byType(Scrollable)));
  }

  // 스크롤해서 보여 준 문구는 화면 가장자리에서 16 떨어져 있다.
  void expectNoticeInside(WidgetTester tester, Rect viewport) {
    final covered = InputAndShareOverlay.coveredHeightOf(tester.element(find.byType(QrCodeInfo)));
    final shown = tester.getRect(notice);
    expect(shown.top, greaterThanOrEqualTo(viewport.top + 16 - 0.5));
    expect(shown.bottom, lessThanOrEqualTo(viewport.bottom - covered - 16 + 0.5));
  }

  testWidgets('address list sheet: a QR tap scrolls only to bring its notice 16 inside the sheet', (tester) async {
    final viewport = await openAddressSheet(tester, size: const Size(360, 640), textScale: 1, withButtons: true);
    await tester.tap(find.text(t.address_list_screen.set_amount));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '0.001');
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.done));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: find.byType(QrWithCopyTextScreen), matching: find.byType(Scrollable)),
    );
    Future<void> tapQrAt(double y) async {
      await tester.tapAt(Offset(viewport.center.dx + 40, y));
      await settleReveal(tester);
    }

    Future<void> waitNoticeGone() async {
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 250));
      expect(notice, findsNothing);
    }

    // 처음 자리, 그리고 QR 위쪽만 잘린 자리에서는 알림이 보이므로 움직이지 않는다.
    for (final offset in [0.0, 160.0]) {
      scroll.position.jumpTo(offset);
      await tester.pump();
      await tapQrAt(tester.getRect(find.byType(AdaptiveQrImage)).center.dy);
      expect(scroll.position.pixels, offset);
      expectNoticeInside(tester, viewport);
      await waitNoticeGone();
    }

    // 끝까지 내리면 QR 가운데가 화면 위로 나간다. 남은 아래쪽을 누르면 알림이 보일 만큼 내려온다.
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    expect(tester.getRect(find.byType(AdaptiveQrImage)).center.dy, lessThan(viewport.top));
    final before = scroll.position.pixels;
    await tapQrAt(viewport.top + 20);
    expect(scroll.position.pixels, lessThan(before));
    expect(copied, List.filled(3, 'bitcoin:$longAddress?amount=0.001'));
    expect(qrNotice, findsOne);
    expectNoticeInside(tester, viewport);
    expect(tester.getRect(notice).top, closeTo(viewport.top + 16, 0.5), reason: 'scrolls no further than needed');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('address search sheet at text size 2.0: the box notice scrolls 16 inside the sheet', (tester) async {
    final viewport = await openAddressSheet(tester, size: const Size(320, 568), textScale: 2, withButtons: false);
    final box = tester.getRect(find.byType(CopyTextContainer));
    expect(box.bottom, greaterThan(viewport.bottom), reason: 'the long address runs below the sheet');

    await tester.tapAt(Offset(box.center.dx, box.top + 24));
    await settleReveal(tester);
    expect(copied, [longAddress]);
    expect(boxNotice, findsOne);
    expectNoticeInside(tester, viewport);
    expect(tester.getRect(notice).bottom, closeTo(viewport.bottom - 16, 0.5), reason: 'scrolls no further than needed');

    // 알림이 이미 보이면 다시 눌러도 움직이지 않는다.
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: find.byType(QrWithCopyTextScreen), matching: find.byType(Scrollable)),
    );
    final settled = scroll.position.pixels;
    await tester.tapAt(tester.getCenter(notice));
    await settleReveal(tester);
    expect(copied, [longAddress, longAddress]);
    expect(scroll.position.pixels, settled);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closing the screen before the clipboard answers does not throw', (tester) async {
    final answer = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') await answer.future;
        return null;
      },
    );
    await pumpQr(tester);
    await tester.tap(find.byType(CopyTextContainer));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    answer.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(notice, findsNothing);
  });
}
