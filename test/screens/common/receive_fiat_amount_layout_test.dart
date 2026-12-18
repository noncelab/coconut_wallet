import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_swap_line.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/features/qr/input_and_share_overlay.dart';
import 'package:coconut_wallet/widgets/features/qr/qrcode_info.dart';
import 'package:coconut_wallet/widgets/features/qr/receive_amount_info.dart';
import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/cjk_test_font.dart';
import '../../fixtures/fiat_quote_providers.dart';
import '../../fixtures/receive_amount_app.dart';
import '../../fixtures/receive_amount_fonts.dart';
import '../../fixtures/thai_test_font.dart';

void main() {
  const sats = 2000000000;
  const price = 1600000000;
  const address = 'bcrt1qh22yl57ys0vaaln9nfp4zczj2fshjnl6gnsh66';
  const large = Size(393, 852);
  const small = Size(320, 568);
  for (final (locale, size, variant) in [
    for (final locale in AppLocale.values)
      for (final size in [large, small]) (locale, size, CoconutThemeVariant.dark),
    (AppLocale.ko, small, CoconutThemeVariant.coconutTheme),
  ]) {
    final name = '${locale.name} ${size.width}×${size.height} ${variant.name}: sheet states and scrollable QR amount';
    final missingFont = (locale == AppLocale.ja && !hasCjkTestFont) || (locale == AppLocale.th && !hasThaiTestFont);
    testWidgets(name, (tester) async {
      final scale = size == small ? 2.0 : 1.0;
      final inset = size == small ? 260.0 : 291.0;
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      LocaleSettings.setLocaleSync(locale);
      NumberFormatConfig.instance.applyPreset(NumberFormatPreset.fromLocale(locale.languageCode));
      addTearDown(() {
        LocaleSettings.setLocaleSync(AppLocale.ko);
        NumberFormatConfig.instance.applyPreset(NumberFormatPreset.dotDecimal);
      });
      NetworkType.setNetworkType(NetworkType.regtest);
      await loadReceiveAmountFonts(tester);
      final prices = QuotePrices(fiat: FiatCode.IDR, price: price);
      final theme = receiveAmountFontTheme(variant);
      Widget app(Widget home) => receiveAmountApp(
        home: home,
        prices: prices,
        fiat: FiatCode.IDR,
        unit: BitcoinUnit.sats,
        locale: locale,
        theme: theme,
      );

      final line = find.byType(FiatSwapLine);
      final field = find.byType(CoconutTextField);
      final target = find.byType(FiatSwapButton);
      final swap = find.descendant(of: target, matching: find.byType(ShrinkAnimationButton));
      final clear = find.descendant(of: field, matching: find.byType(CupertinoButton));
      final done = find.descendant(of: find.byType(FixedBottomButton), matching: find.byType(ShrinkAnimationButton));
      void checkLine({required bool fiat, required bool fresh}) {
        final widget = tester.widget<FiatSwapLine>(line);
        expect(widget.fiatMode, fiat);
        expect(widget.text != null, fresh);
        expect(tester.widget<ShrinkAnimationButton>(swap).isActive, fiat || fresh);
        expect(tester.getBottomLeft(line).dy, lessThanOrEqualTo(tester.getTopLeft(done).dy));
        expect(tester.getBottomLeft(done).dy, lessThanOrEqualTo(size.height - inset));
        expect(swap.hitTestable(), findsOneWidget);
        final input = tester.getRect(field);
        final hit = tester.getRect(target);
        final converted = tester.getRect(line);
        expect(converted.top, input.bottom);
        expect(converted.height, 36);
        expect(hit.intersect(input), hit);
        expect(hit.height, greaterThanOrEqualTo(44));
        expect(tester.getSize(swap).height, 32);
        expect(tester.getRect(clear).right, lessThanOrEqualTo(hit.left));
        expect(clear.hitTestable(), findsOneWidget);
        expect(tester.widget<CoconutTextField>(field).prefix, isNull);
        final code = fiat ? FiatCode.IDR.code : BitcoinUnit.sats.symbol;
        expect(find.descendant(of: target, matching: find.text(code)), findsOneWidget);
        final label = find.text(widget.text ?? t.utility.p2p_calculator.offline_price_unavailable);
        expect(tester.getTopLeft(label).dx, closeTo(input.left + 16, 0.1));
        expect(tester.getTopLeft(label).dy, greaterThanOrEqualTo(input.bottom - 0.1));
        expect(tester.getBottomRight(label).dy, lessThanOrEqualTo(converted.bottom - 8 + 0.1));
        expect(tester.getBottomRight(label).dx, lessThanOrEqualTo(input.right + 0.1));
        expect(tester.takeException(), isNull);
      }

      try {
        await tester.pumpWidget(app(amountSheetLauncher(initialSats: sats)));
        await openAmountSheet(tester);
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pumpAndSettle();
        checkLine(fiat: false, fresh: true);
        prices.publish(price, isStale: true);
        await tester.pumpAndSettle();
        checkLine(fiat: false, fresh: false);
        prices.publish(price);
        await tester.pumpAndSettle();
        await tester.tap(swap);
        await tester.pumpAndSettle();
        checkLine(fiat: true, fresh: true);
        expect(find.text('≈ ${BitcoinUnit.sats.displayBitcoinAmount(sats, withUnit: true)}'), findsOneWidget);
        prices.publish(price, isStale: true);
        await tester.pumpAndSettle();
        checkLine(fiat: true, fresh: false);
        final previous = tester.widget<EditableText>(find.byType(EditableText)).controller.text;
        await tester.tap(swap);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.getTopRight(find.text(previous)).dx, lessThanOrEqualTo(tester.getTopLeft(clear).dx));
        await tester.pumpAndSettle();
        checkLine(fiat: false, fresh: false);
      } finally {
        await tester.pumpWidget(const SizedBox());
        tester.view.resetViewInsets();
      }

      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        app(
          Scaffold(
            body: InputAndShareOverlay(
              scrollController: scroll,
              onEnterAmountTap: () {},
              onShareTap: () {},
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 20),
                child: QrCodeInfo(
                  qrData: 'bitcoin:$address?amount=20',
                  isAddress: true,
                  amountInfo: ReceiveAmountInfo(amountSats: sats),
                ),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      final block = find.byType(ReceiveAmountInfo);
      final enterAmount = find.byType(CoconutUnderlinedButton);
      await Scrollable.ensureVisible(tester.element(block), alignment: 0.1);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(block).dy, greaterThanOrEqualTo(0));
      expect(tester.getBottomLeft(block).dy, lessThanOrEqualTo(tester.getTopLeft(enterAmount).dy));
      await tester.dragFrom(const Offset(80, 150), const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(scroll.offset, closeTo(scroll.position.maxScrollExtent, 0.1));
      expect(tester.getBottomLeft(block).dy, lessThanOrEqualTo(tester.getTopLeft(enterAmount).dy));
      expect(tester.takeException(), isNull);
    }, skip: missingFont);
  }
}
