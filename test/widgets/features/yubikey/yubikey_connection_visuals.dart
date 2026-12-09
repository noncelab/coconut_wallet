part of 'yubikey_visual_test.dart';

const _connectionMotionOutput = String.fromEnvironment('YUBIKEY_PR4H_CONNECTION_DIR');
const _sheetFrame = Duration(milliseconds: 40);

void _connectionVisuals() {
  final sheet = find.byType(BottomSheet);
  final content = find.byType(YubikeyConnectSheet);
  final art = find.descendant(of: content, matching: find.byType(YubikeyConnectionIllustration));
  final usbArt = find.descendant(
    of: content,
    matching: find.byWidgetPredicate((widget) => widget is YubikeyConnectionIllustration && !widget.frame().nfc),
  );
  final check = find.byKey(const ValueKey('yubikey-connection-verified'));
  Finder inSheet(String text) => find.descendant(
    of: content,
    matching: find.byWidgetPredicate(
      (widget) => widget is Text && widget.data?.replaceAll('\n', ' ') == text.replaceAll('\n', ' '),
    ),
  );

  for (final transport in YubikeyTransport.values) {
    for (final theme in _themes) {
      final name = 'connection-${transport.name}-${theme.name}';
      testWidgets('$name stays fixed through verification and leads directly to the recovery code', (tester) async {
        final hardware =
            FakeYubikeyNative()
              ..hold = Completer<void>()
              ..response = (call, defaults) {
                return call.method == 'register' ? {...defaults, 'transport': transport.name} : defaults;
              }
              ..install();
        var authenticationStarts = 0;
        final setup = _setup();
        final root = await _mount(
          tester,
          YubikeyEnableScreen(
            service: setup.service,
            requirements: setup.requirements,
            authenticateLocal: (_) async {
              authenticationStarts++;
              return true;
            },
          ),
          variant: theme,
        );
        final copy = t.yubikey_lock;
        var frame = 0;

        Future<void> capture() => _save(
          tester,
          root,
          '$name/${(frame++).toString().padLeft(3, '0')}',
          destination: theme == CoconutThemeVariant.dark ? _connectionMotionOutput : '',
        );

        Future<void> advance(int count, {Rect? bounds}) async {
          for (var index = 0; index < count; index++) {
            await tester.pump(_sheetFrame);
            if (bounds != null) expect(tester.getRect(sheet), bounds);
            final titles = [copy.connect, copy.nfc_reading, copy.key_checking, copy.usb_touch, copy.key_verified];
            expect(titles.where((title) => _paintedOpacity(inSheet(title)) > 0), hasLength(lessThanOrEqualTo(1)));
            final drawings = tester.widgetList<YubikeyConnectionIllustration>(art);
            expect(drawings.where((drawing) => !drawing.frame().nfc), hasLength(lessThanOrEqualTo(1)));
            await capture();
          }
        }

        await capture();
        await _tap(tester, copy.enrollment_flow.ready_connect);
        await advance(10);
        final bounds = tester.getRect(sheet);
        expect(bounds.height, YubikeyConnectSheet.height);
        final setupGuide = find.byType(YubikeyRegistrationGuide);
        expect(setupGuide, findsOneWidget);
        expect(_paintedOpacity(setupGuide), 0);
        final cancelBounds = tester.getRect(find.byType(CoconutUnderlinedButton));
        expect(inSheet(copy.connect), findsOneWidget);
        expect(inSheet(copy.nfc_placement), findsOneWidget);
        expect(inSheet(copy.usb_c_guide), findsOneWidget);
        expect(find.descendant(of: content, matching: find.byType(VerticalDivider)), findsOneWidget);
        expect(art, findsNWidgets(2));
        final request = setup.service.platform.activeRequestId!;
        await advance(42, bounds: bounds);
        expect(inSheet(copy.nfc_placement), findsOneWidget);

        final nfc = transport == YubikeyTransport.nfc;
        final waitingUsbPosition = tester.getCenter(usbArt);
        final action = nfc ? copy.nfc_reading : copy.usb_touch;
        final connected = nfc ? copy.nfc_reading : copy.key_checking;
        hardware.emit(request, YubikeyPhase.connected.name, transport: transport.name);
        await tester.pump();
        await advance(2, bounds: bounds);
        if (!nfc) {
          expect(tester.getCenter(usbArt).dx, inExclusiveRange(bounds.center.dx, waitingUsbPosition.dx));
          expect(tester.getCenter(usbArt).dy, waitingUsbPosition.dy);
        }
        expect(inSheet(copy.nfc_placement), findsOneWidget);
        expect(inSheet(connected), findsOneWidget);
        await advance(10, bounds: bounds);
        expect(inSheet(copy.nfc_placement), findsNothing);
        expect(inSheet(connected), findsOneWidget);
        if (!nfc) expect(inSheet(action), findsNothing);
        expect(art, findsOneWidget);
        if (!nfc) expect(tester.getCenter(usbArt), Offset(bounds.center.dx, waitingUsbPosition.dy));
        expect(tester.widget<YubikeyConnectionIllustration>(art).frame().nfc, nfc);
        expect(tester.widget<YubikeyConnectionIllustration>(art).contactHighlight, 0);

        hardware.emit(
          request,
          (nfc ? YubikeyPhase.reading : YubikeyPhase.touchRequired).name,
          transport: transport.name,
        );
        await tester.pump();
        await advance(3, bounds: bounds);
        expect(inSheet(action), findsOneWidget);
        if (!nfc) expect(tester.widget<YubikeyConnectionIllustration>(art).contactHighlight, 0);
        await advance(3, bounds: bounds);
        if (!nfc) expect(tester.widget<YubikeyConnectionIllustration>(art).contactHighlight, inExclusiveRange(0, 1));
        await advance(18, bounds: bounds);
        expect(tester.widget<YubikeyConnectionIllustration>(art).contactHighlight, nfc ? 0 : 1);
        expect(tester.getRect(find.byType(CoconutUnderlinedButton)), cancelBounds);
        expect(check, findsNothing);
        expect(authenticationStarts, 0);

        hardware.hold!.complete();
        await tester.pump();
        await advance(4, bounds: bounds);
        final progress = find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              (widget.data == copy.setup_in_progress ||
                  widget.data?.contains(copy.enrollment_flow.auth_status) == true),
        );
        expect(find.text(copy.enrollment_flow.step_key), findsOneWidget);
        expect(progress, findsOneWidget);
        expect(tester.getRect(progress).bottom, lessThan(bounds.top));
        await advance(3, bounds: bounds);
        expect(check, findsOneWidget);
        expect(inSheet(copy.key_verified), findsOneWidget);
        expect(authenticationStarts, 0);
        final recovery = find.byType(YubikeyRecoveryCodeScreen);
        for (var index = 0; index < 42; index++) {
          await tester.pump(_sheetFrame);
          expect(find.text(copy.key_verified).evaluate().length, inSheet(copy.key_verified).evaluate().length);
          expect(find.byType(InlineLoadingIndicator), findsNothing);
          if (sheet.evaluate().isEmpty) {
            expect(find.text(copy.enrollment_flow.ready_connect), findsNothing);
            if (recovery.evaluate().isEmpty) expect(progress, findsOneWidget);
          }
          await capture();
        }
        expect(sheet, findsNothing);
        expect(find.text(copy.recovery.write_down), findsOneWidget);
        _expectSettled(8);
        expect(ModalRoute.of(tester.element(recovery)), isA<MaterialPageRoute<void>>());
        expect(authenticationStarts, 1);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      });
    }
  }

  for (final locale in [AppLocale.ko, AppLocale.de]) {
    testWidgets('iOS USB NFC retry is legible and holds its sheet height in ${locale.name}', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        final compact = locale == AppLocale.de;
        final hardware =
            FakeYubikeyNative()
              ..ios = true
              ..hold = Completer<void>()
              ..install()
              ..response = (call, defaults) => call.method == 'capabilities' ? {...defaults, 'usb': true} : defaults;
        final setup = _setup();
        final root = await _mount(
          tester,
          setup,
          locale: locale,
          width: compact ? 320 : 390,
          height: compact ? 568 : 844,
          scale: compact ? 2 : 1,
          disabledAnimations: compact,
        );
        final copy = t.yubikey_lock;
        await _tap(tester, copy.enrollment_flow.ready_connect);
        await tester.pumpAndSettle();
        hardware.emit(setup.service.platform.activeRequestId!, 'connected', transport: 'usb');
        await tester.pumpAndSettle();
        final bounds = tester.getRect(sheet);
        expect(inSheet(copy.key_checking), findsOneWidget);

        hardware.error = PlatformException(code: 'UNSUPPORTED_KEY', details: {'reason': 'noFido2'});
        hardware.hold!.complete();
        await tester.pump();
        for (var frame = 0; frame < 10; frame++) {
          await tester.pump(_sheetFrame);
          expect(tester.getRect(sheet), bounds);
        }
        await tester.pumpAndSettle();
        expect(tester.getRect(sheet), bounds);
        final guide = inSheet(copy.ios_usb_use_nfc);
        expect(guide.hitTestable(), findsOneWidget);
        expect(inSheet(copy.key_checking), findsNothing);
        expect(art, findsOneWidget);
        expect(tester.widget<YubikeyConnectionIllustration>(art).frame().nfc, isTrue);
        final retry = inSheet(copy.retry);
        if (compact) await tester.ensureVisible(retry);
        expect(retry.hitTestable(), findsOneWidget);
        expect(inSheet(t.cancel).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        if (!compact) {
          await _save(
            tester,
            root,
            'connection-ios-usb-nfc-retry-ko-dark',
            destination: yubikeyDeltaRenderDir.isEmpty ? _output : yubikeyDeltaRenderDir,
          );
        }
        await _tap(tester, t.cancel);
        await tester.pumpAndSettle();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  for (final locale in AppLocale.values) {
    testWidgets('${locale.name} live connection sheet fits 320×568dp at double text size', (tester) async {
      final hardware =
          FakeYubikeyNative()
            ..hold = Completer<void>()
            ..install();
      final setup = _setup();
      final root = await _mount(
        tester,
        setup,
        locale: locale,
        width: 320,
        height: 568,
        scale: 2,
        disabledAnimations: true,
      );
      final copy = t.yubikey_lock;
      await _tap(tester, copy.enrollment_flow.ready_connect);
      await tester.pumpAndSettle();
      final bounds = tester.getRect(sheet);
      expect(bounds.height, lessThan(YubikeyConnectSheet.heightFor(tester.element(sheet))));
      final request = setup.service.platform.activeRequestId!;
      final scroller = find.descendant(of: content, matching: find.byType(Scrollable));
      final switcher = find.descendant(of: content, matching: find.byType(AnimatedSwitcher));
      expect(
        tester.widgetList<AnimatedSwitcher>(switcher).map((widget) => widget.duration),
        everyElement(Duration.zero),
      );
      expect(tester.state<ScrollableState>(scroller).position.maxScrollExtent, 0);
      for (final label in [copy.connect, copy.nfc_placement, copy.usb_c_guide, t.cancel]) {
        expect(inSheet(label).hitTestable(), findsOneWidget);
      }
      if (locale == AppLocale.ko || locale == AppLocale.de) {
        await _save(tester, root, 'connection-${locale.name}-320x568-2x-dark', destination: yubikeyDeltaRenderDir);
      }
      for (final (phase, transport, label) in [
        (YubikeyPhase.connected, 'nfc', copy.nfc_reading),
        (YubikeyPhase.reading, 'nfc', copy.nfc_reading),
        (YubikeyPhase.touchRequired, 'usb', copy.usb_touch),
      ]) {
        hardware.emit(request, phase.name, transport: transport);
        await tester.pumpAndSettle();
        expect(tester.getRect(sheet), bounds);
        expect(inSheet(label).hitTestable(), findsOneWidget);
        expect(tester.state<ScrollableState>(scroller).position.maxScrollExtent, 0);
      }

      await _tap(tester, t.cancel);
      hardware.hold!.complete();
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(check, findsNothing);
    });
  }

  testWidgets('dismissing the verification feedback cancels before local authentication', (tester) async {
    final hardware =
        FakeYubikeyNative()
          ..hold = Completer<void>()
          ..install();
    final setup = _setup();
    var authenticationStarts = 0;
    await _mount(
      tester,
      YubikeyEnableScreen(
        service: setup.service,
        requirements: setup.requirements,
        authenticateLocal: (_) async {
          authenticationStarts++;
          return false;
        },
      ),
    );
    await _tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
    await tester.pumpAndSettle();
    hardware.hold!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(check, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(authenticationStarts, 0);
  });
}
