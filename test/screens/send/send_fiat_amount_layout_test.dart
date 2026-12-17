import 'dart:async';

import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/send/hot_wallet_passphrase_input_sheet.dart';
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_wallet/utils/fiat_input_quote.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_swap_line.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/features/home/all_features_hint.dart';
import 'package:coconut_wallet/widgets/features/send/send_amount_header.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/cjk_test_font.dart';
import '../../fixtures/receive_amount_fonts.dart';
import '../../fixtures/recommended_fee_http.dart';
import '../../fixtures/send_fiat_amount_app.dart';
import '../../fixtures/thai_test_font.dart';

({double pageHeight, double maxTop, double feeTop}) _recipientGeometry(WidgetTester tester) {
  final maxButton =
      find
          .ancestor(of: find.text(t.send_screen.input_maximum_amount), matching: find.byType(ShrinkAnimationButton))
          .first;
  final feeBoard = find.ancestor(of: find.text(t.send_screen.estimated_fee), matching: find.byType(Positioned)).first;
  return (
    pageHeight: tester.getSize(find.byType(PageView)).height,
    maxTop: tester.getTopLeft(maxButton).dy,
    feeTop: tester.getTopLeft(feeBoard).dy,
  );
}

void main() {
  Future<void> openReadyRecipient(
    WidgetTester tester,
    SendFiatFixture app, {
    Size size = const Size(393, 852),
    double topInset = 0,
    TargetPlatform? platform,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..viewPadding = FakeViewPadding(top: topInset)
      ..padding = FakeViewPadding(top: topInset);
    addTearDown(tester.view.reset);
    await loadReceiveAmountFonts(tester);
    await app.open(tester, theme: receiveAmountFontTheme(CoconutThemeVariant.dark).copyWith(platform: platform));
    final vm = app.vm(tester);
    vm.setAmountText(100000, 0);
    vm.setAddressText(app.address(), 0);
    vm.setFeeRateText('1');
    vm.validateAllFieldsOnFocusLost();
    vm.updateFeeBoardVisibility();
    await pumpSendTransition(tester);
    expect(vm.canGoNext, isTrue);
  }

  for (final locale in [AppLocale.ko, AppLocale.de]) {
    for (final (size, topInset, keyboardHeight, platform) in [
      (const Size(360, 720), 24.0, 291.0, TargetPlatform.android),
      (const Size(375, 667), 20.0, 260.0, TargetPlatform.iOS),
      (const Size(393, 852), 59.0, 336.0, TargetPlatform.iOS),
    ]) {
      testWidgets('${locale.name} $size keeps the focused fee rate visible above the keyboard toolbar', (tester) async {
        try {
          useTestRecommendedFees();
          final app = SendFiatFixture(locale: locale, unit: BitcoinUnit.btc, preselected: false);
          await openReadyRecipient(tester, app, size: size, topInset: topInset, platform: platform);
          final feeControl = find.ancestor(
            of: find.text(t.send_screen.fee_rate_suffix),
            matching: find.byType(CoconutTextField),
          );
          final field = find.descendant(of: feeControl, matching: find.byType(EditableText));
          await tester.enterText(field, '1');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await pumpSendTransition(tester);
          final editable = tester.state<EditableTextState>(field);
          final scroll = Scrollable.of(tester.element(find.byType(PageView)), axis: Axis.vertical).position;
          final cards = _recipientGeometry(tester);
          final initialField = tester.getRect(field);
          expect(editable.widget.controller.text, '1');
          expect(scroll.pixels, 0);
          await tester.tap(field);
          await tester.pump();
          expect(editable.widget.focusNode.hasFocus, isTrue);
          tester.view.viewInsets = FakeViewPadding(bottom: keyboardHeight);
          await pumpSendTransition(tester);
          final toolbar = tester.getRect(find.byKey(const ValueKey('send-keyboard-toolbar')));
          final render = editable.renderEditable;
          final box =
              render
                  .getBoxesForSelection(
                    TextSelection(baseOffset: 0, extentOffset: editable.widget.controller.text.length),
                  )
                  .single;
          final number = MatrixUtils.transformRect(render.getTransformTo(null), box.toRect());
          expect(toolbar.bottom, size.height - keyboardHeight);
          expect(number.top, greaterThanOrEqualTo(tester.getBottomLeft(find.byType(AppBar)).dy));
          expect(number.bottom, lessThanOrEqualTo(toolbar.top), reason: 'The whole fee rate must be above $toolbar');
          expect(tester.getRect(feeControl).bottom, lessThanOrEqualTo(toolbar.top));
          if (size.height == 852) {
            expect(toolbar, const Rect.fromLTRB(0, 450, 393, 516));
            expect(tester.getRect(field), initialField);
            expect(_recipientGeometry(tester), cards);
            expect(scroll.pixels, 0);
          }
          expect(field.hitTestable(), findsOneWidget);
          await tester.tapAt(tester.getCenter(field));
          await tester.pump();
          expect(editable.widget.focusNode.hasFocus, isTrue);
          await tester.testTextInput.receiveAction(TextInputAction.done);
          tester.view.resetViewInsets();
          await pumpSendTransition(tester);
          expect(scroll.pixels, 0);
          expect(_recipientGeometry(tester), cards);
        } finally {
          await tester.pumpWidget(const SizedBox());
        }
      });
    }
  }

  testWidgets('the add-recipient hint stays centered on the send-max button', (tester) async {
    try {
      await openReadyRecipient(tester, SendFiatFixture(preselected: false, seenAddRecipientCard: false));
      await tester.pump(const Duration(milliseconds: 400)); // The hint appears 300 ms after the first frame.
      await tester.pump(const Duration(milliseconds: 600));
      final maxButton =
          find
              .ancestor(of: find.text(t.send_screen.input_maximum_amount), matching: find.byType(ShrinkAnimationButton))
              .first;
      // PR head already sat 2.5 px above the button center; moving the conversion up must not add to it.
      expect(tester.getCenter(find.byType(AllFeaturesHint)).dy, closeTo(tester.getCenter(maxButton).dy, 4));
    } finally {
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('recipient, send-max and fee board keep their height during a swipe to the add card', (tester) async {
    try {
      await openReadyRecipient(tester, SendFiatFixture(preselected: false));
      final page = find.byType(PageView);
      final controller = tester.widget<PageView>(page).controller!;
      final start = _recipientGeometry(tester);
      final width = tester.getSize(page).width;
      final gesture = await tester.startGesture(tester.getRect(page).centerRight - const Offset(8, 0));
      await gesture.moveBy(const Offset(-24, 0)); // Win the horizontal drag before measuring its progress.
      await tester.pump();
      for (final fraction in [0.4, 0.6, 0.4]) {
        await gesture.moveBy(Offset((controller.page! - fraction) * width, 0));
        await tester.pump();
        expect(controller.page, closeTo(fraction, 0.001));
        expect(_recipientGeometry(tester), start, reason: 'swipe at $fraction');
        expect(tester.getSize(find.byType(FiatSwapLine)).height, 44);
      }
      await gesture.moveBy(Offset((controller.page! - 1) * width, 0));
      await gesture.up();
      await pumpSendTransition(tester);
      expect(controller.page, closeTo(1, 0.001));
      final add = find.ancestor(
        of: find.text(t.send_screen.add_recipient),
        matching: find.byType(ShrinkAnimationButton),
      );
      expect(tester.getSize(add.first).height, 161);
    } finally {
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the recipient stays in place as the hot-wallet signing header appears', (tester) async {
    try {
      await openReadyRecipient(tester, SendFiatFixture(hotWallet: true, preselected: false));
      final start = _recipientGeometry(tester);
      await tester.tap(find.text(t.sign));
      final sheet = find.byType(HotWalletPassphraseInputSheet);
      await pumpUntilSigningShows(tester, sheet);
      expect(sheet, findsOneWidget);
      unawaited(tester.widget<HotWalletPassphraseInputSheet>(sheet).onAuthenticationStarted());
      await tester.pump();
      expect(find.byType(SendAmountHeader), findsOneWidget);
      expect(_recipientGeometry(tester), start);
      expect(tester.getSize(find.byType(FiatSwapLine)).height, 44);
    } finally {
      await tester.pumpWidget(const SizedBox());
    }
  });

  for (final locale in AppLocale.values) {
    for (final (small, topInset) in [(false, 0.0), (true, 0.0), (true, 24.0)]) {
      final size = small ? const Size(320, 568) : const Size(393, 852);
      const inset = 291.0;
      testWidgets(
        '${locale.name} $size top $topInset send-max, converted amounts, offline text and KRW chip fit',
        (tester) async {
          final app = SendFiatFixture(locale: locale, preselected: false);
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = size
            ..viewPadding = FakeViewPadding(top: topInset)
            ..padding = FakeViewPadding(top: topInset);
          tester.platformDispatcher.textScaleFactorTestValue = small ? 2 : 1;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await loadReceiveAmountFonts(tester);
          final line = find.byType(FiatSwapLine);
          final target = find.byType(FiatSwapButton);
          final swap = find.descendant(of: target, matching: find.byType(ShrinkAnimationButton));
          final max = find.text(t.send_screen.input_maximum_amount);
          final maxButton = find.ancestor(of: max, matching: find.byType(ShrinkAnimationButton)).first;
          final toolbar = find.byKey(const ValueKey('send-keyboard-toolbar'));
          Rect bounds(Finder finder) {
            final box = tester.renderObject<RenderBox>(finder);
            return MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
          }

          void fits(Finder text, Rect available) {
            final actual = bounds(text);
            expect(available.inflate(0.1).contains(actual.topLeft), isTrue, reason: '$actual in $available');
            expect(available.inflate(0.1).contains(actual.bottomRight), isTrue, reason: '$actual in $available');
            final paragraph = tester.renderObject<RenderParagraph>(text);
            expect(paragraph.didExceedMaxLines, isFalse);
          }

          Rect visibleMaxButton() {
            final button = bounds(maxButton);
            final area = Rect.fromLTRB(0, bounds(find.byType(AppBar)).bottom, size.width, bounds(toolbar).top);
            expect(button.intersect(area), button, reason: 'The whole send-max button must be visible in $area');
            return button;
          }

          try {
            await app.open(tester, theme: receiveAmountFontTheme(CoconutThemeVariant.dark));
            expect(line, findsOneWidget);
            final amount = find.byWidgetPredicate(
              (w) => w is EditableText && w.showCursor == false && w.keyboardType.index == TextInputType.number.index,
            );
            await tester.showKeyboard(amount);
            await tester.pump(); // Focus arrives before the platform reports the keyboard inset.
            expect(tester.view.viewInsets.bottom, 0);
            tester.view.viewInsets = const FakeViewPadding(bottom: inset);
            await tester.pump();
            await tester.pump();
            visibleMaxButton();
            await tester.enterText(amount, '2000000000');
            await pumpSendTransition(tester);
            const quote = FiatInputQuote(FiatCode.KRW, 145000000);
            const sats = 2000000000;
            expect(bounds(line).height, 44);
            fits(find.text('≈ ${quote.formatFiat(sats)}'), bounds(line));
            expect(swap.hitTestable(), findsOneWidget);
            if (!small) {
              expect(Scrollable.of(tester.element(line), axis: Axis.vertical).position.maxScrollExtent, 0);
            }
            await tester.tap(swap);
            await pumpSendTransition(tester);
            final card = bounds(find.byType(PageView));
            final bigAmountBounds = Rect.fromLTRB(card.left + 16, card.top, card.right - 16, bounds(line).top + 8);
            final fiatAmount = find.byWidgetPredicate((w) => w is Text && w.data == quote.fiatInputText(sats));
            final code = find.descendant(of: target, matching: find.text('KRW'));
            fits(fiatAmount, bigAmountBounds);
            fits(code, bigAmountBounds);
            expect(find.text(FiatCode.KRW.symbol), findsNothing);
            expect(bounds(swap).height, 32);
            expect(bounds(target).height, greaterThanOrEqualTo(44));
            expect(bounds(target).top, greaterThanOrEqualTo(bounds(find.byType(AppBar)).bottom));
            expect(bounds(target).right, lessThanOrEqualTo(bigAmountBounds.right));
            expect(bounds(swap).left - bounds(fiatAmount).right, closeTo(8, 0.01));
            expect(bounds(line).top - bounds(target).top, 26);
            final converted = find.text('≈ ${BitcoinUnit.sats.displayBitcoinAmount(sats, withUnit: true)}');
            // At 2× the line's leading extends above the glyphs. Check the scaled em against the button.
            final fontSize = tester.widget<Text>(converted).style!.fontSize!;
            final em = MediaQuery.textScalerOf(tester.element(converted)).scale(fontSize);
            expect(bounds(converted).center.dy - em / 2, greaterThanOrEqualTo(bounds(swap).bottom));
            final chip = find.descendant(of: toolbar, matching: find.text(BitcoinUnit.sats.symbol));
            final row = find.ancestor(of: chip, matching: find.byType(Row)).first;
            final check = find.descendant(of: row, matching: find.byType(SvgPicture));
            final toolbarBounds = bounds(toolbar);
            final viewport = Rect.fromLTWH(0, 0, size.width, size.height - inset);
            expect(toolbarBounds.bottom, closeTo(viewport.bottom, 0.01));
            final visibleToolbar = viewport.intersect(toolbarBounds);
            fits(chip, visibleToolbar);
            expect(visibleToolbar.contains(bounds(check).topLeft), isTrue);
            expect(visibleToolbar.contains(bounds(check).bottomRight), isTrue);
            expect(chip.hitTestable(), findsOneWidget);
            fits(converted, bounds(line));
            visibleMaxButton();
            app.connectivity.setOnline(false);
            await pumpSendTransition(tester);
            final warning = find.text(t.utility.p2p_calculator.offline_price_unavailable);
            fits(warning, bounds(line).intersect(viewport));
            fits(chip, visibleToolbar);
            expect(chip.hitTestable(), findsOneWidget);
            expect(tester.widget<Text>(warning).style!.color, tester.element(line).coconutColors.danger);
            expect(tester.takeException(), isNull);
            final buttonBounds = visibleMaxButton();
            await tester.tapAt(buttonBounds.bottomCenter - const Offset(0, 2));
            await tester.pump();
            expect(
              app.vm(tester).isMaxMode,
              isTrue,
              reason: 'The bottom-edge tap on $buttonBounds must toggle send max',
            );
          } finally {
            await tester.pumpWidget(const SizedBox());
            tester.view.resetViewInsets();
          }
        },
        skip: (locale == AppLocale.ja && !hasCjkTestFont) || (locale == AppLocale.th && !hasThaiTestFont),
      );
    }

    testWidgets(
      '${locale.name} 320 × 568 at 2× fits a long ₿ amount with its button before it, and KRW after it',
      (tester) async {
        final app = SendFiatFixture(locale: locale, unit: BitcoinUnit.bip177, preselected: false);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 568);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await loadReceiveAmountFonts(tester);
        Rect bounds(Finder finder) {
          final box = tester.renderObject<RenderBox>(finder);
          return MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
        }

        void fits(Finder text, Rect available) {
          final actual = bounds(text);
          expect(available.inflate(0.1).contains(actual.topLeft), isTrue, reason: '$actual in $available');
          expect(available.inflate(0.1).contains(actual.bottomRight), isTrue, reason: '$actual in $available');
          expect(tester.renderObject<RenderParagraph>(text).didExceedMaxLines, isFalse);
        }

        try {
          await app.open(tester, theme: receiveAmountFontTheme(CoconutThemeVariant.dark));
          final amount = find.byWidgetPredicate(
            (w) => w is EditableText && w.showCursor == false && w.keyboardType.index == TextInputType.number.index,
          );
          await tester.showKeyboard(amount);
          tester.view.viewInsets = const FakeViewPadding(bottom: 291);
          await tester.pump();
          const sats = 2000000000;
          await tester.enterText(amount, '$sats');
          await pumpSendTransition(tester);
          final line = find.byType(FiatSwapLine);
          final card = bounds(find.byType(PageView));
          final room = Rect.fromLTRB(card.left + 16, card.top, card.right - 16, bounds(line).top + 8);
          final swap = find.descendant(of: find.byType(FiatSwapButton), matching: find.byType(ShrinkAnimationButton));
          for (final (label, text) in [
            ('₿', BitcoinUnit.bip177.displayBitcoinAmount(sats)),
            ('KRW', const FiatInputQuote(FiatCode.KRW, 145000000).fiatInputText(sats)),
          ]) {
            if (label == 'KRW') {
              await tester.tap(swap);
              await pumpSendTransition(tester);
            }
            final number = find.byWidgetPredicate((w) => w is Text && w.data == text);
            final code = find.descendant(of: find.byType(FiatSwapButton), matching: find.text(label));
            fits(number, room);
            fits(code, room);
            expect(swap.hitTestable(), findsOneWidget);
            if (label == '₿') {
              expect(bounds(swap).right, lessThan(bounds(number).left));
            } else {
              expect(bounds(swap).left - bounds(number).right, closeTo(8, 0.01));
            }
          }
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          tester.view.resetViewInsets();
        }
      },
      skip: (locale == AppLocale.ja && !hasCjkTestFont) || (locale == AppLocale.th && !hasThaiTestFont),
    );
  }
}
