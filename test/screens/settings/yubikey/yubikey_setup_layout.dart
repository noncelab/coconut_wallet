part of 'yubikey_management_flow_test.dart';

Map<String, double> _pinDigitHeights(WidgetTester tester) {
  final keys = find.descendant(of: find.byType(KeyButton), matching: find.byType(RichText));
  return {
    for (final digit in tester.renderObjectList<RenderParagraph>(keys))
      if (RegExp(r'^\d$').hasMatch(digit.text.toPlainText())) digit.text.toPlainText(): digit.size.height,
  };
}

double _paintedFontSize(RenderParagraph paragraph) {
  final local = paragraph.textScaler.scale(paragraph.text.style!.fontSize!);
  return (paragraph.localToGlobal(Offset(0, local)) - paragraph.localToGlobal(Offset.zero)).distance;
}

void _setupLayoutTests() {
  group('Enrollment layout with device fonts', () {
    setUpAll(() async {
      await loadYubikeyRenderFonts();
      await loadCjkTestFont();
      await loadThaiTestFont();
    });

    for (final (locale, wallet) in [
      (AppLocale.ko, '생활비 지갑'),
      (AppLocale.en, 'Daily wallet'),
      (AppLocale.ja, '生活費用のウォレット'),
      (AppLocale.es, 'Gastos diarios'),
      (AppLocale.de, 'Alltagswallet'),
      (AppLocale.th, 'กระเป๋ารายวัน'),
      (AppLocale.id, 'Dompet harian'),
    ]) {
      for (final compact in [false, true]) {
        final size = compact ? const Size(320, 568) : const Size(393, 852);
        final name = '${locale.languageCode}/${compact ? '320x568-2x' : '393x852'}';
        testWidgets(name, (tester) async {
          final h = _Harness(tester);
          await h.setUp(enabled: false, pinSet: false, pinPresent: false, locale: locale, viewport: size);
          h.wallets.walletItemListNotifier.value = [_ChecklistWallet(1, wallet, backedUp: false)];
          await h.show(scale: compact ? 2 : 1, useSystemFonts: true);
          final settings = find.byKey(const ValueKey('settings-yubikey-lock'));
          await Scrollable.ensureVisible(tester.element(settings), alignment: .45);
          await h.settle(4);
          await h.manage();
          final copy = t.yubikey_lock;
          final flow = copy.enrollment_flow;

          final appBarSizes = <String, double>{};
          Finder footer(String label) => find.descendant(
            of: find.byWidgetPredicate((w) => w is CoconutButton || w is InlineActionButton),
            matching: find.text(label),
          );
          Future<void> capture(String state, {String? action}) async {
            expect(tester.takeException(), isNull, reason: '$name/$state');
            expect(
              find.text(copy.recovery.confirm_code),
              state == 'reenter' ? findsOneWidget : findsNothing,
              reason: '$name/$state',
            );
            if (const {'pin', 'backup', 'ready', 'setup', 'cancel', 'error', 'record', 'reenter'}.contains(state)) {
              final appBar = find.widgetWithText(AppBar, copy.title);
              final title = find.descendant(of: appBar, matching: find.text(copy.title));
              final paragraph = tester.renderObject<RenderParagraph>(
                find.descendant(of: title, matching: find.byType(RichText)),
              );
              appBarSizes[state] = _paintedFontSize(paragraph);
              expect(tester.widget<AppBar>(appBar).toolbarHeight, kToolbarHeight, reason: '$name/$state');
            }
            if (state == 'pin') {
              final row = tester.renderObject<RenderParagraph>(
                find.descendant(of: find.text(flow.pin), matching: find.byType(RichText)),
              );
              expect(_paintedFontSize(row), closeTo(compact ? 28 : 14, .01));
              expect(find.text(copy.manage.off), findsNothing);
            }
            if (action != null) {
              final button = footer(action).hitTestable();
              expect(button, findsOneWidget, reason: '$name/$state');
              final bounds = tester.getRect(button);
              expect(bounds.top, greaterThanOrEqualTo(0));
              expect(bounds.bottom, lessThanOrEqualTo(size.height));
            }
            const output = String.fromEnvironment('YUBIKEY_SETUP_RENDER_DIR');
            await h.paint('$name/$state', output, scale: 1);
          }

          Future<void> tapButton(String label) async {
            await tester.tap(footer(label).hitTestable());
            await h.settle(24);
          }

          expect(find.text(copy.manage.off), findsNothing);
          if (locale == AppLocale.th) expectThaiGlyphs(tester, find.byType(YubikeyLockScreen));
          if (locale == AppLocale.ja) {
            final text = find.descendant(of: find.text(flow.pin), matching: find.byType(RichText));
            final style = tester.renderObject<RenderParagraph>(text).text.style!;
            expect(await glyphsDiffer(tester, style, '鍵', '録'), isTrue);
          }
          await capture('pin', action: flow.pin_action);
          if (compact) {
            final primary = footer(flow.pin_action);
            final bounds = tester.getRect(primary);
            await tester.ensureVisible(find.text(flow.register));
            await tester.pump();
            expect(tester.getRect(primary), bounds);
            await tester.ensureVisible(find.text(copy.before_enabling.title));
          }
          await h.auth.savePinSet(generateHashString(_Harness.pin), 4);
          await h.settle();
          await capture('backup', action: flow.backup_action);
          h.wallets.walletItemListNotifier.value = [_ChecklistWallet(1, wallet, backedUp: true)];
          await h.settle();
          await capture('ready', action: flow.start);
          final ordinaryAuth =
              FlutterHotWalletAuthenticator(
                tester.element(find.byType(YubikeyLockScreen)),
                requireStoredPin: true,
              ).authenticate();
          await h.settle();
          final ordinaryDigits = _pinDigitHeights(tester);
          expect(ordinaryDigits, hasLength(10));
          await tester.binding.handlePopRoute();
          await h.settle();
          expect(await ordinaryAuth, isFalse);
          await tapButton(flow.start);
          await capture('setup', action: flow.ready_connect);
          // The connection page has already been visible for 2.4 seconds.
          await h.settle(59);
          expect(find.text(copy.setup_lock_guide), findsOneWidget);
          await capture('setup-lock', action: flow.ready_connect);
          expect(find.byType(EditableText), findsNothing);
          h.native.hold = Completer<void>();
          await tapButton(flow.ready_connect);
          await capture('key');
          await h.tapText(t.cancel);
          await h.settle();
          expect(find.text(copy.setup_cancelled), findsOneWidget);
          await capture('cancel', action: flow.reconnect);
          h.native.hold = null;
          h.native.error = PlatformException(code: 'TIMEOUT');
          await tapButton(flow.reconnect);
          expect(find.text(copy.errors.timeout), findsOneWidget);
          await capture('error', action: flow.reconnect);
          h.native.error = null;
          await tapButton(flow.reconnect);
          expect(find.byType(PinCheckScreen), findsOneWidget);
          await capture('auth');
          final enrollmentDigits = _pinDigitHeights(tester);
          for (final digit in ordinaryDigits.entries) {
            expect(enrollmentDigits[digit.key], closeTo(digit.value, .01), reason: '$name PIN ${digit.key}');
          }
          await h.enterPin();
          expect(find.byType(YubikeyRecoveryReveal), findsOneWidget);
          await capture('record', action: copy.recovery.written_down);
          await tapButton(copy.recovery.written_down);
          expect(find.byType(EditableText), findsOneWidget);
          await capture('reenter', action: t.confirm);
          for (final entry in appBarSizes.entries) {
            expect(entry.value, closeTo(appBarSizes['record']!, .01), reason: '$name/${entry.key} app bar');
          }
          await tester.binding.handlePopRoute();
          await h.settle();
        }, skip: locale == AppLocale.th && !hasThaiTestFont || locale == AppLocale.ja && !hasCjkTestFont);
      }
    }
  });
}
