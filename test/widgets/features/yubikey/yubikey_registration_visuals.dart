part of 'yubikey_visual_test.dart';

const _registrationOutput = String.fromEnvironment('YUBIKEY_PR4F_RENDER_DIR');
const _registrationFrame = Duration(milliseconds: 40);
const _registrationLoop = Duration(milliseconds: 9820);
final _holdRing = find.byKey(const ValueKey('yubikey-nfc-hold-ring'));
final _registrationPanel = find.byKey(const ValueKey('yubikey-registration-panel'));
final _nfcPicture = find.byKey(const ValueKey('yubikey-registration-nfc'));
final _usbPicture = find.byKey(const ValueKey('yubikey-registration-usb'));

Future<void> _saveRegistration(WidgetTester tester, GlobalKey boundary, String name) =>
    _save(tester, boundary, name, destination: _registrationOutput);

double _drawnNfcSweep(WidgetTester tester) {
  final canvas = TestRecordingCanvas();
  tester.widget<CustomPaint>(_holdRing).painter!.paint(canvas, tester.getSize(_holdRing));
  final arc = canvas.invocations.singleWhere((record) => record.invocation.memberName == #drawArc);
  return arc.invocation.positionalArguments[2] as double;
}

List<RRect> _connectionOutlines(WidgetTester tester, Finder picture) {
  final art = find.descendant(of: picture, matching: find.byType(CustomPaint));
  final canvas = TestRecordingCanvas();
  tester.widget<CustomPaint>(art).painter!.paint(canvas, tester.getSize(art));
  return [
    for (final record in canvas.invocations)
      if (record.invocation.memberName == #drawRRect) record.invocation.positionalArguments.first as RRect,
  ];
}

void _expectAlignedConnection(WidgetTester tester) {
  final panel = tester.getRect(_registrationPanel);
  expect(panel.height, 248);
  final divider = find.byType(VerticalDivider);
  expect(divider, findsOneWidget);
  final stroke = find.descendant(of: divider, matching: find.byType(DecoratedBox));
  final strokeRect = tester.getRect(stroke);
  final context = tester.element(divider);
  expect(strokeRect.center, panel.center);
  expect(strokeRect.top, greaterThan(panel.top));
  expect(strokeRect.bottom, lessThan(panel.bottom));
  expect(strokeRect.width, Divider.createBorderSide(context).width);
  expect(tester.widget<VerticalDivider>(divider).color, context.coconutColors.dividerStrong);
  expect(find.text(t.yubikey_lock.connection_or), findsNothing);
  expect(tester.getSize(_nfcPicture), tester.getSize(_usbPicture));
  expect(tester.getBottomLeft(_nfcPicture).dy, tester.getBottomLeft(_usbPicture).dy);
  expect(tester.getCenter(_nfcPicture).dx, lessThan(strokeRect.center.dx));
  expect(tester.getCenter(_usbPicture).dx, greaterThan(strokeRect.center.dx));
  expect(tester.getCenter(_holdRing).dx, lessThan(strokeRect.center.dx));
}

void _registrationVisuals() {
  group('Registration guide', () {
    testWidgets('German 320×568dp scrolled registration stays anchored across scenes at double text size', (
      tester,
    ) async {
      await _mount(tester, _setup(), locale: AppLocale.de, width: 320, height: 568, scale: 2);
      final scroller = find.ancestor(of: _registrationPanel, matching: find.byType(Scrollable)).first;
      final position = tester.state<ScrollableState>(scroller).position;
      expect(position.maxScrollExtent, greaterThan(0));
      position.jumpTo(position.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 5500));
      final offset = position.pixels;
      final panelTop = tester.getTopLeft(_registrationPanel).dy;
      for (var frame = 0; frame < 76; frame++) {
        await tester.pump(_registrationFrame);
        expect(position.pixels, closeTo(offset, .5));
        expect(tester.getTopLeft(_registrationPanel).dy, closeTo(panelTop, .5));
      }
      expect(find.text(t.yubikey_lock.setup_lock_guide), findsOneWidget);
    });

    testWidgets('the NFC ring shrinks continuously within one digit and stops after three seconds', (tester) async {
      await _mount(tester, _setup());
      await tester.pump();

      final timerLabel = find.text(t.yubikey_lock.nfc_hold_guide);
      double timerOpacity() {
        final opacity = _paintedOpacity(_holdRing);
        expect(_paintedOpacity(timerLabel), opacity);
        return opacity;
      }

      expect(timerOpacity(), 0);
      final initialNfc = _connectionOutlines(tester, _nfcPicture);
      final initialUsb = _connectionOutlines(tester, _usbPicture);
      expect(initialNfc[4].left - initialNfc.first.right, greaterThan(45));
      expect(initialUsb.first.top - initialUsb[4].bottom, greaterThan(24));
      await tester.pump(const Duration(milliseconds: 600));
      final nfcMid = tester.widget<YubikeyConnectionIllustration>(_nfcPicture).frame().approach;
      expect(nfcMid, inExclusiveRange(0, 1));
      expect(tester.widget<YubikeyConnectionIllustration>(_usbPicture).frame().approach, nfcMid);
      final midUsb = _connectionOutlines(tester, _usbPicture);
      expect(midUsb.first.top, lessThan(initialUsb.first.top));
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.widget<YubikeyConnectionIllustration>(_nfcPicture).frame().approach, 1);
      expect(tester.widget<YubikeyConnectionIllustration>(_usbPicture).frame().approach, 1);
      expect(timerOpacity(), closeTo(0, .0001));
      await tester.pump(const Duration(milliseconds: 50));
      expect(timerOpacity(), inExclusiveRange(0, .25));
      expect(find.text('3'), findsOneWidget);
      final firstSweep = _drawnNfcSweep(tester);

      await tester.pump(const Duration(milliseconds: 400));
      expect(timerOpacity(), 1);
      expect(find.text('3'), findsOneWidget);
      final secondSweep = _drawnNfcSweep(tester);
      expect(firstSweep - secondSweep, closeTo(2 * pi * 400 / 3000, .0001));
      expect(tester.widget<YubikeyConnectionIllustration>(_usbPicture).contactHighlight, greaterThan(0));

      await tester.pump(const Duration(milliseconds: 2300));
      expect(timerOpacity(), closeTo(1, .0001));
      await tester.pump(const Duration(milliseconds: 240));
      expect(timerOpacity(), inExclusiveRange(0, .08));
      expect(find.text('1'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 10));
      expect(timerOpacity(), closeTo(0, .0001));
      expect(find.text('0'), findsNothing);
      expect(tester.widget<YubikeyConnectionIllustration>(_usbPicture).contactHighlight, 0);
      expect(find.text(t.yubikey_lock.nfc_placement), findsOneWidget);
      expect(find.text(t.yubikey_lock.usb_c_guide), findsOneWidget);
    });

    testWidgets('the Android connection alternatives align and give way to centered full-width scenes', (tester) async {
      await _mount(tester, _setup());
      await tester.pump();
      final copy = t.yubikey_lock;
      _expectAlignedConnection(tester);
      final nfcCaption = find.text(copy.nfc_placement);
      final usbCaption = find.text(copy.usb_c_guide);
      expect(tester.getTopLeft(nfcCaption).dy, tester.getTopLeft(usbCaption).dy);

      await tester.pump(const Duration(milliseconds: 5680));
      expect(find.text(copy.recovery.write_down), findsNothing);
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.text(copy.recovery.write_down), findsOneWidget);
      expect(nfcCaption, findsOneWidget);
      final guide = find.byType(YubikeyRegistrationGuide);
      final switcher = find.descendant(of: guide, matching: find.byType(AnimatedSwitcher));
      expect(tester.widget<AnimatedSwitcher>(switcher).duration, const Duration(milliseconds: 450));

      final art = find.descendant(of: guide, matching: find.byType(CustomPaint));
      Future<void> checkCentered(String caption) async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 460));
        final panel = tester.getRect(_registrationPanel);
        expect(_nfcPicture, findsNothing);
        expect(_usbPicture, findsNothing);
        expect(find.byType(VerticalDivider), findsNothing);
        expect(tester.getCenter(art), panel.center);
        expect(tester.getTopLeft(find.text(caption)).dy, greaterThan(panel.bottom));
      }

      await checkCentered(copy.recovery.write_down);
      await tester.pump(const Duration(milliseconds: 1400));
      await checkCentered(copy.setup_lock_guide);
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      final apple = platform == TargetPlatform.iOS;
      final platformVariant = TargetPlatformVariant.only(platform);
      for (final theme in _themes) {
        final name = 'registration-${platform.name.toLowerCase()}-${theme.name}';
        testWidgets('$name shows both choices with the platform-specific NFC position', (tester) async {
          final boundary = await _mount(tester, _setup(), variant: theme);
          await tester.pump();
          final copy = t.yubikey_lock;
          expect(find.text(apple ? copy.ios_nfc_guide : copy.nfc_placement), findsOneWidget);
          expect(tester.widget<YubikeyConnectionIllustration>(_nfcPicture).nfcNearTop, apple);
          _expectAlignedConnection(tester);
          await _saveRegistration(tester, boundary, '$name/.frames/000');
          final count = (_registrationLoop.inMilliseconds / _registrationFrame.inMilliseconds).ceil();
          final captions = [
            find.text(copy.usb_c_guide),
            find.text(copy.recovery.write_down),
            find.text(copy.setup_lock_guide),
          ];
          final centeredScene = find.byWidgetPredicate((widget) => widget is Column && widget.key != null);
          final pictures = [
            _nfcPicture,
            for (final caption in captions.skip(1))
              find.descendant(
                of: find.ancestor(of: caption, matching: centeredScene),
                matching: find.byType(CustomPaint),
              ),
          ];
          for (var frame = 1; frame <= count; frame++) {
            await tester.pump(_registrationFrame);
            if (frame == 155) expect(find.text(copy.recovery.write_down), findsOneWidget);
            if (frame == 215) expect(find.text(copy.setup_lock_guide), findsOneWidget);
            final opacities = captions.map(_paintedOpacity).toList();
            expect(opacities.where((opacity) => opacity > 0), hasLength(lessThanOrEqualTo(1)), reason: 'frame $frame');
            expect(pictures.map(_paintedOpacity), orderedEquals(opacities), reason: 'frame $frame');
            expect(_paintedOpacity(_usbPicture), opacities.first, reason: 'frame $frame');
            await _saveRegistration(tester, boundary, '$name/.frames/${frame.toString().padLeft(3, '0')}');
          }
          expect(find.text(copy.usb_c_guide), findsOneWidget);
          expect(find.text(copy.setup_lock_guide), findsNothing);
        }, variant: platformVariant);
      }

      testWidgets('${platform.name} screen reader announces the static connection choices in order', (tester) async {
        await _mount(tester, _setup(), screenReader: true);
        await tester.pump(const Duration(seconds: 12));
        expect(tester.binding.hasScheduledFrame, isFalse);
        _expectAlignedConnection(tester);
        expect(tester.widget<YubikeyConnectionIllustration>(_nfcPicture).frame().approach, 1);
        expect(tester.widget<YubikeyConnectionIllustration>(_usbPicture).frame().approach, 1);
        expect(_drawnNfcSweep(tester), closeTo(2 * pi, .0001));
        expect(_paintedOpacity(_holdRing), 1);
        final copy = t.yubikey_lock;
        final nfcCaption = apple ? copy.ios_nfc_guide : copy.nfc_placement;
        final label = '$nfcCaption, ${copy.nfc_hold_guide}, ${copy.connection_or} ${copy.usb_c_guide}';
        expect(find.bySemanticsLabel(label), findsOneWidget);
        expect(find.bySemanticsLabel(nfcCaption), findsNothing);
        expect(find.bySemanticsLabel(copy.usb_c_guide), findsNothing);
      }, variant: platformVariant);
      testWidgets('${platform.name} German captions stay readable at 320dp with double text size', (tester) async {
        final boundary = await _mount(
          tester,
          _setup(),
          locale: AppLocale.de,
          variant: CoconutThemeVariant.light,
          width: 320,
          scale: 2,
          disabledAnimations: true,
        );
        final copy = t.yubikey_lock;
        final timer = find.text(copy.nfc_hold_guide);
        await tester.ensureVisible(timer);
        await tester.pump();
        _expectAlignedConnection(tester);
        final scroller = find.ancestor(of: _registrationPanel, matching: find.byType(SingleChildScrollView));
        expect(tester.getRect(_registrationPanel).top, greaterThanOrEqualTo(tester.getRect(scroller).top));
        final nfcCaption = apple ? copy.ios_nfc_guide : copy.nfc_placement;
        for (final caption in [nfcCaption, copy.usb_c_guide, copy.nfc_hold_guide]) {
          final label = find.text(caption);
          expect(label.hitTestable(), findsOneWidget);
          expect(
            tester.getBottomLeft(label).dy,
            lessThan(tester.getTopLeft(find.text(copy.enrollment_flow.ready_connect)).dy),
          );
          final richText = find.descendant(of: label, matching: find.byType(RichText));
          final paragraph = tester.renderObject<RenderParagraph>(richText);
          for (final word in RegExp(r'\S+').allMatches(caption)) {
            final selection = TextSelection(baseOffset: word.start, extentOffset: word.end);
            final lines = paragraph.getBoxesForSelection(selection).map((box) => box.top).toSet();
            expect(lines, hasLength(1), reason: word.group(0));
          }
        }
        if (!apple) await _saveRegistration(tester, boundary, 'registration-android-light-de-320-2x');
      }, variant: platformVariant);
    }
  });
}
