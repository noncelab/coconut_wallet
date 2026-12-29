import 'dart:ui' show SemanticsAction;

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/screens/common/bip21_amount_bottom_sheet.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/web_socket_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_wallet/utils/address_util.dart';
import 'package:coconut_wallet/utils/fiat_input_quote.dart';
import 'package:coconut_wallet/utils/integer_amount_edit_guard.dart';
import 'package:coconut_wallet/utils/numeric_input_formatters.dart';
import 'package:coconut_wallet/screens/common/single_text_field_bottom_sheet.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_swap_line.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../fixtures/analytics_sink.dart';
import '../../fixtures/fiat_quote_providers.dart';
import '../../fixtures/receive_amount_app.dart';

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  void sheetTest(String name, WidgetTesterCallback body) => testWidgets(name, (tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox());
    }
  });

  Future<void> open(
    WidgetTester tester, {
    int? initial,
    Bip21FiatInput? initialFiat,
    BitcoinUnit unit = BitcoinUnit.btc,
    FiatCode fiat = FiatCode.KRW,
    bool fiatInput = true,
    AppLocale locale = AppLocale.ko,
    PriceProvider? prices,
    QuoteConnectivity? connectivity,
    AnalyticsService? analytics,
    ValueChanged<Bip21AmountBottomSheetResult>? onResult,
  }) async {
    await tester.pumpWidget(
      receiveAmountApp(
        home: amountSheetLauncher(initialSats: initial, initialFiatInput: initialFiat, onResult: onResult),
        prices: prices ?? QuotePrices(fiat: fiat),
        fiat: fiat,
        locale: locale,
        connectivity: connectivity,
        unit: unit,
        fiatInput: fiatInput,
        analytics: analytics,
      ),
    );
    await openAmountSheet(tester);
  }

  EditableText field(WidgetTester tester) => tester.widget<EditableText>(find.byType(EditableText));
  bool done(WidgetTester tester) => tester.widget<FixedBottomButton>(find.byType(FixedBottomButton)).isActive;

  void useLocale(AppLocale locale) {
    LocaleSettings.setLocaleSync(locale);
    NumberFormatConfig.instance.applyPreset(NumberFormatPreset.fromLocale(locale.languageCode));
    addTearDown(() {
      LocaleSettings.setLocaleSync(AppLocale.ko);
      NumberFormatConfig.instance.applyPreset(NumberFormatPreset.dotDecimal);
    });
  }

  Future<void> selectRange(WidgetTester tester, int start, int end) async {
    final value = field(tester).controller.value;
    tester.testTextInput.updateEditingValue(
      value.copyWith(selection: TextSelection(baseOffset: start, extentOffset: end)),
    );
    await tester.pump();
  }

  Future<void> replaceSelection(WidgetTester tester, String input) async {
    final value = field(tester).controller.value;
    final selection = value.selection;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: value.text.replaceRange(selection.start, selection.end, input),
        selection: TextSelection.collapsed(offset: selection.start + input.length),
      ),
    );
    await tester.pump();
  }

  final button = find.byType(FiatSwapButton);

  Future<void> swap(WidgetTester tester) async {
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  // ₿ puts its button before the amount, and a fiat code after it.
  bool buttonFirst(WidgetTester tester) => tester.getCenter(button).dx < tester.getCenter(find.byType(EditableText)).dx;

  // The field's last control, the clear button or a unit button after it, sits about 16 from the edge as elsewhere.
  double trailingGap(WidgetTester tester) {
    final last =
        buttonFirst(tester)
            ? find.descendant(of: find.byType(CoconutTextField), matching: find.byType(CupertinoButton))
            : find.descendant(of: button, matching: find.byType(ShrinkAnimationButton));
    return tester.getRect(find.byType(CoconutTextField)).right - tester.getRect(last).right;
  }

  AnalyticsService recordingAnalytics(Sink sink) {
    PackageInfo.setMockInitialValues(
      appName: 'QA',
      packageName: 'qa',
      version: '1',
      buildNumber: '1',
      buildSignature: '',
    );
    NetworkType.setNetworkType(NetworkType.regtest);
    return AnalyticsService(sink, false);
  }

  for (final (unit, fiat, decimal) in [
    (BitcoinUnit.btc, FiatCode.KRW, true),
    (BitcoinUnit.sats, FiatCode.KRW, false),
    (BitcoinUnit.sats, FiatCode.USD, true),
    (BitcoinUnit.bip177, FiatCode.KRW, false),
  ]) {
    sheetTest('keyboard stays fixed for ${unit.name} and ${fiat.code}', (tester) async {
      await open(tester, unit: unit, fiat: fiat);
      final expected = TextInputType.numberWithOptions(decimal: decimal);
      expect(field(tester).keyboardType, expected);
      await swap(tester);
      expect(field(tester).keyboardType, expected);
      expect(field(tester).focusNode.hasFocus, isTrue);
      await swap(tester);
      expect(field(tester).keyboardType, expected);
    });
  }

  for (final locale in [AppLocale.ko, AppLocale.de]) {
    sheetTest('KRW ignores both decimal keys on the BTC keyboard in ${locale.name}', (tester) async {
      useLocale(locale);
      await open(tester, locale: locale);
      await swap(tester);
      expect(field(tester).keyboardType.decimal, isTrue);
      for (final amount in ['', '12']) {
        await tester.enterText(find.byType(EditableText), amount);
        for (final key in ['.', ',']) {
          await tester.enterText(find.byType(EditableText), '$amount$key');
          await tester.pump();
          expect(field(tester).controller.text, amount);
        }
      }
    });
  }

  sheetTest('sats ignores the decimal key on the USD keyboard', (tester) async {
    await open(tester, unit: BitcoinUnit.sats, fiat: FiatCode.USD);
    expect(field(tester).keyboardType.decimal, isTrue);
    await replaceSelection(tester, '.');
    expect(field(tester).controller.text, isEmpty);
    await replaceSelection(tester, '1');
    await replaceSelection(tester, '2');
    await replaceSelection(tester, '.');
    expect(field(tester).controller.text, '12');
    await selectRange(tester, 0, 2);
    await replaceSelection(tester, '.');
    expect(field(tester).controller.text, '12');
  });

  sheetTest('with fiat input off the sheet takes bitcoin only, with no unit button or conversion', (tester) async {
    Bip21AmountBottomSheetResult? result;
    await open(tester, fiatInput: false, onResult: (value) => result = value);
    expect(button, findsNothing);
    expect(find.byType(FiatSwapLine), findsNothing);
    expect(find.descendant(of: find.byType(SingleTextFieldBottomSheet), matching: find.text('BTC')), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '0.001');
    await tester.pump();
    await tester.tap(find.text(t.done));
    await tester.pumpAndSettle();
    expect((result?.didEdit, result?.amountInSats), (true, 100000));
  });

  for (final unit in [BitcoinUnit.sats, BitcoinUnit.bip177]) {
    sheetTest('German ${unit.name} keeps the cursor after 1.234 and confirms 12,345 sats', (tester) async {
      useLocale(AppLocale.de);
      Bip21AmountBottomSheetResult? result;
      await open(tester, locale: AppLocale.de, unit: unit, fiat: FiatCode.USD, onResult: (value) => result = value);
      final controller = field(tester).controller;
      for (final digit in ['1', '2', '3', '4']) {
        await replaceSelection(tester, digit);
      }
      expect(controller.text, '1.234');
      expect(controller.selection, const TextSelection.collapsed(offset: 5));
      for (final key in [',', '.']) {
        await replaceSelection(tester, key);
        expect(controller.text, '1.234');
        expect(controller.selection, const TextSelection.collapsed(offset: 5));
      }
      await replaceSelection(tester, '5');
      expect(controller.text, '12.345');
      expect(controller.selection, const TextSelection.collapsed(offset: 6));
      await tester.tap(find.text(t.done));
      await tester.pumpAndSettle();
      expect(result?.amountInSats, 12345);
    });
  }

  sheetTest('a decimal key preserves the selected digit in 123 sats until 5 replaces it', (tester) async {
    Bip21AmountBottomSheetResult? result;
    await open(tester, initial: 123, unit: BitcoinUnit.sats, fiat: FiatCode.USD, onResult: (value) => result = value);
    final controller = field(tester).controller;
    await selectRange(tester, 1, 2);
    await replaceSelection(tester, '.');
    expect(controller.text, '123');
    expect(controller.selection, const TextSelection(baseOffset: 1, extentOffset: 2));
    expect(done(tester), isFalse);
    await replaceSelection(tester, '5');
    expect(controller.text, '153');
    expect(controller.selection, const TextSelection.collapsed(offset: 2));
    await tester.tap(find.text(t.done));
    await tester.pumpAndSettle();
    expect(result?.amountInSats, 153);
  });

  sheetTest('replacing a grouped sats selection with its separator preserves the selection', (tester) async {
    Bip21AmountBottomSheetResult? result;
    await open(tester, initial: 1234, unit: BitcoinUnit.sats, fiat: FiatCode.USD, onResult: (value) => result = value);
    final controller = field(tester).controller;
    await selectRange(tester, 1, 3); // Select ",2" in "1,234".
    await replaceSelection(tester, ',');
    expect(controller.text, '1,234');
    expect(controller.selection, const TextSelection(baseOffset: 1, extentOffset: 3));
    expect(done(tester), isFalse);
    await replaceSelection(tester, '5');
    expect(controller.text, '1,534');
    expect(controller.selection, const TextSelection.collapsed(offset: 3));
    await tester.tap(find.text(t.done));
    await tester.pumpAndSettle();
    expect(result?.amountInSats, 1534);
  });

  sheetTest('grouped sats paste confirms 5,000 and backspace confirms 500', (tester) async {
    Bip21AmountBottomSheetResult? result;
    await open(tester, initial: 123, unit: BitcoinUnit.sats, fiat: FiatCode.USD, onResult: (value) => result = value);
    await selectRange(tester, 0, 3);
    await replaceSelection(tester, '5,000');
    expect(field(tester).controller.text, '5,000');
    expect(field(tester).controller.selection, const TextSelection.collapsed(offset: 5));
    await tester.tap(find.text(t.done));
    await tester.pumpAndSettle();
    expect(result?.amountInSats, 5000);

    await openAmountSheet(tester);
    expect(field(tester).controller.selection, const TextSelection.collapsed(offset: 5));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: '5,00', selection: TextSelection.collapsed(offset: 4)),
    );
    await tester.pump();
    expect(field(tester).controller.text, '500');
    expect(field(tester).controller.selection, const TextSelection.collapsed(offset: 3));
    await tester.tap(find.text(t.done));
    await tester.pumpAndSettle();
    expect(result?.amountInSats, 500);
  });

  sheetTest('the disabled swap button and message preserve focus without logging', (tester) async {
    final sink = Sink();
    await open(tester, prices: QuotePrices()..stale = true, analytics: recordingAnalytics(sink));
    final line = find.byType(FiatSwapLine);
    expect(field(tester).focusNode.hasFocus, isTrue);
    final semantics = tester.getSemantics(find.bySemanticsLabel(t.swap_input_unit)).getSemanticsData();
    expect(semantics.flagsCollection.isEnabled.toBoolOrNull(), isFalse);
    expect(semantics.hasAction(SemanticsAction.tap), isFalse);
    for (final target in [button, find.text(t.utility.p2p_calculator.offline_price_unavailable)]) {
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(field(tester).focusNode.hasFocus, isTrue);
      expect(tester.widget<FiatSwapLine>(line).fiatMode, isFalse);
      expect(sink.calls.where((call) => call.memberName == #logEvent), isEmpty);
    }
  });

  for (final offline in [false, true]) {
    final change = offline ? 'disconnect' : 'expiry';
    sheetTest('Done rejects quote $change before a frame; bitcoin confirms 103,448 sats', (tester) async {
      var now = DateTime.utc(2026);
      final connectivity = QuoteConnectivity()..isInternetOn = false;
      final preferences = AmountPreferences(FiatCode.KRW, BitcoinUnit.btc);
      final prices = PriceProvider(connectivity, preferences, now: () => now);
      addTearDown(prices.dispose);
      // Seed the real cache without starting network sources.
      connectivity.isInternetOn = true;
      prices.updatePriceForFiat(FiatCode.KRW, UpbitResponse(tradePrice: 145000000));
      Bip21AmountBottomSheetResult? result;
      await open(tester, prices: prices, connectivity: connectivity, onResult: (value) => result = value);
      await swap(tester);
      now = now.add(PriceProvider.staleAfter);
      await tester.enterText(find.byType(EditableText), '150000');
      await tester.pump();
      expect(done(tester), isTrue);
      if (offline) {
        connectivity.setOnline(false);
      } else {
        now = now.add(const Duration(microseconds: 1));
      }
      // The painted button is still enabled. No pump or timer tick before the tap.
      await tester.tap(find.text(t.done));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(find.byType(EditableText), findsOneWidget);
      await swap(tester);
      expect(field(tester).controller.text, '0.00103448');
      await tester.tap(find.text(t.done));
      await tester.pumpAndSettle();
      expect(result?.amountInSats, 103448);
      expect(result?.didEdit, isTrue);
    });
  }

  sheetTest('the suffix swaps in place with one focused editor throughout the fade', (tester) async {
    await open(tester, initial: 100000);
    final editor = tester.state<EditableTextState>(find.byType(EditableText));
    final focus = editor.widget.focusNode;
    final controller = editor.widget.controller;
    final clear = find.descendant(of: find.byType(CoconutTextField), matching: find.byType(CupertinoButton));
    expect(tester.getRect(clear).right, lessThanOrEqualTo(tester.getRect(button).left));
    expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
    expect(find.descendant(of: button, matching: find.text('BTC')), findsOneWidget);
    await tester.tap(find.text('≈ ₩ 145,000'));
    await tester.pumpAndSettle();
    expect(controller.text, '0.001');
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(button, findsOneWidget);
    expect(find.bySemanticsLabel(t.swap_input_unit), findsOneWidget);
    expect(find.text('0.001'), findsOneWidget);
    expect(find.text('0.001').hitTestable(), findsNothing);
    expect(find.bySemanticsLabel('0.001'), findsNothing);
    expect(tester.state<EditableTextState>(find.byType(EditableText)), same(editor));
    expect(editor.widget.controller, same(controller));
    expect(editor.widget.focusNode, same(focus));
    expect(focus.hasFocus && tester.testTextInput.isVisible, isTrue);
    expect(controller.text, '145,000');
    expect(controller.selection, const TextSelection.collapsed(offset: 7));
    expect(tester.widget<CoconutTextField>(find.byType(CoconutTextField)).prefix, isNull);
    expect(find.text('₩'), findsNothing);
    final composing = controller.value.copyWith(composing: const TextRange(start: 4, end: 7));
    tester.testTextInput.updateEditingValue(composing);
    await tester.pumpAndSettle();
    expect(controller.value, composing);
    expect(find.descendant(of: button, matching: find.text('KRW')), findsOneWidget);
    expect(tester.state<EditableTextState>(find.byType(EditableText)), same(editor));
    expect(focus.hasFocus && tester.testTextInput.isVisible, isTrue);
  });

  sheetTest('starts in bitcoin; "0.001" shows ≈ ₩ 145,000', (tester) async {
    await open(tester);
    expect(find.text('BTC'), findsOneWidget);
    expect(field(tester).keyboardType, const TextInputType.numberWithOptions(decimal: true));
    expect(field(tester).inputFormatters!.whereType<BtcAmountInputFormatter>(), hasLength(1));
    expect(done(tester), isFalse);
    await tester.enterText(find.byType(EditableText), '0.001');
    await tester.pump();
    expect(find.text('≈ ₩ 145,000'), findsOneWidget);
    expect(done(tester), isTrue);
  });

  sheetTest('swap, type 150,000, 완료 → 103,448 sats; BIP21 amount=0.00103448; reopen keeps ₩ 150,000', (tester) async {
    Bip21AmountBottomSheetResult? result;
    await open(tester, onResult: (value) => result = value);
    await swap(tester);
    expect(field(tester).focusNode.hasFocus, isTrue);
    await tester.enterText(find.byType(EditableText), '150000');
    await tester.pump();
    expect(field(tester).controller.text, '150,000');
    expect(find.text('≈ 0.0010 3448 BTC'), findsOneWidget);
    await tester.tap(find.text(t.done));
    await tester.pumpAndSettle();
    expect(result?.didEdit, isTrue);
    expect(result?.amountInSats, 103448);
    expect(buildBip21Uri('bc1qexample', amount: result!.amountInSats), 'bitcoin:bc1qexample?amount=0.00103448');
    await openAmountSheet(tester);
    expect(find.text('KRW'), findsOneWidget);
    expect(field(tester).controller.text, '150,000');
    expect(find.text('≈ 0.0010 3448 BTC'), findsOneWidget);
    expect(done(tester), isFalse);
  });

  sheetTest('completing in bitcoin after trying fiat reopens in bitcoin units', (tester) async {
    await open(tester);
    await swap(tester);
    await tester.enterText(find.byType(EditableText), '150000');
    await tester.pump();
    await swap(tester);
    await tester.tap(find.text(t.done));
    await tester.pumpAndSettle();
    await openAmountSheet(tester);
    expect(find.text('BTC'), findsOneWidget);
    expect(field(tester).controller.text, '0.00103448');
  });

  sheetTest('a fiat amount reopens in bitcoin units without a price', (tester) async {
    final connectivity = QuoteConnectivity();
    await open(tester, connectivity: connectivity);
    await swap(tester);
    await tester.enterText(find.byType(EditableText), '150000');
    await tester.pump();
    await tester.tap(find.text(t.done));
    await tester.pumpAndSettle();
    connectivity.setOnline(false);
    await openAmountSheet(tester);
    expect(find.text('BTC'), findsOneWidget);
    expect(field(tester).controller.text, '0.00103448');
  });

  sheetTest('a fiat amount typed in another currency reopens in bitcoin units', (tester) async {
    await open(tester, initial: 103448, initialFiat: (fiat: FiatCode.USD, text: '1,000'));
    expect(find.text('BTC'), findsOneWidget);
    expect(field(tester).controller.text, '0.00103448');
  });

  sheetTest('clear in fiat mode: X enables 완료 with an initial amount and pops a null amount', (tester) async {
    Bip21AmountBottomSheetResult? result;
    await open(tester, initial: 100000, onResult: (value) => result = value);
    await swap(tester);
    final clear = find.descendant(of: find.byType(CoconutTextField), matching: find.byType(CupertinoButton));
    await tester.tap(clear);
    await tester.pump();
    expect(field(tester).controller.text, isEmpty);
    expect(field(tester).focusNode.hasFocus, isTrue);
    expect(button, findsOneWidget);
    expect(done(tester), isTrue);
    await tester.tap(find.text(t.done));
    await tester.pumpAndSettle();
    expect(result?.didEdit, isTrue);
    expect(result!.amountInSats, isNull);
  });

  for (final fiat in [FiatCode.KRW, FiatCode.USD]) {
    sheetTest('${fiat.code} button and formatters follow the mode and restore the BIP-177 label', (tester) async {
      final prices = QuotePrices(fiat: fiat, price: 1000);
      await open(tester, initial: 100001, unit: BitcoinUnit.bip177, fiat: fiat, prices: prices);
      expect(find.descendant(of: button, matching: find.text('₿')), findsOneWidget);
      expect(buttonFirst(tester), isTrue);
      expect(trailingGap(tester), closeTo(16, 1));
      expect(
        field(tester).inputFormatters!.whereType<IntegerAmountEditGuard>().single.inner,
        isA<SatoshiAmountInputFormatter>(),
      );
      await swap(tester);
      expect(find.text(fiat.symbol), findsNothing);
      expect(find.descendant(of: button, matching: find.text(fiat.code)), findsOneWidget);
      expect(buttonFirst(tester), isFalse);
      expect(trailingGap(tester), closeTo(16, 1));
      expect(find.text('₿'), findsNothing);
      expect(field(tester).keyboardType.decimal, fiat == FiatCode.USD);
      expect(
        field(tester).inputFormatters!.whereType<FiatAmountInputFormatter>().single.decimalPlaces,
        fiat.decimalDigits,
      );
      expect(field(tester).inputFormatters!.whereType<FiatSupplyCapFormatter>(), hasLength(1));
      expect(done(tester), isFalse);
      await swap(tester);
      expect(find.descendant(of: button, matching: find.text('₿')), findsOneWidget);
      expect(buttonFirst(tester), isTrue);
      expect(trailingGap(tester), closeTo(16, 1));
      expect(field(tester).controller.text, '100,001'); // Rounded fiat text would yield 100,000.
      expect(done(tester), isFalse);
    });
  }

  sheetTest('₿ keeps one unit button that a screen reader stays on while it moves sides', (tester) async {
    await open(tester, initial: 100000, unit: BitcoinUnit.bip177);
    final node = find.semantics.byLabel(t.swap_input_unit);
    final id = node.evaluate().single.id;
    for (final first in [false, true]) {
      await tester.tap(button);
      for (final step in [Duration.zero, const Duration(milliseconds: 150)]) {
        await tester.pump(step);
        expect(node.evaluate().single.id, id);
        // The moving button shows its new label at once. Only the side fading out keeps the old one.
        final oldLabel = find.text(first ? 'KRW' : '₿');
        expect(find.descendant(of: find.byType(FiatSwapButton), matching: oldLabel), findsOneWidget);
      }
      await tester.pumpAndSettle();
      expect(node.evaluate().single.id, id);
      expect(buttonFirst(tester), first);
    }
  });

  sheetTest('₿ keeps keyboard focus on the unit button while it moves sides', (tester) async {
    await open(tester, initial: 100000, unit: BitcoinUnit.bip177);
    final node = Focus.of(tester.element(find.descendant(of: button, matching: find.text('₿'))));
    node.requestFocus();
    await tester.pump();
    for (final first in [false, true]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(node.hasPrimaryFocus, isTrue);
      expect(buttonFirst(tester), first);
    }
  });

  sheetTest('over-cap keystroke is ignored; stale edit then swap back stays blocked until an edit', (tester) async {
    final prices = QuotePrices(price: 150000000);
    await open(tester, initial: 100000, prices: prices);
    await swap(tester);
    await tester.enterText(find.byType(EditableText), '3150000000000001');
    await tester.pump();
    expect(field(tester).controller.text, '150,000');
    prices.publish(null);
    await tester.pump();
    await tester.enterText(find.byType(EditableText), '10');
    await tester.pump();
    expect(done(tester), isFalse);
    await swap(tester);
    expect(field(tester).controller.text, isEmpty);
    expect(done(tester), isFalse);
    await tester.enterText(find.byType(EditableText), '0.002');
    await tester.pump();
    expect(done(tester), isTrue);
  });

  sheetTest('closing with pending fiat releases the quote before the next price arrives', (tester) async {
    final prices = QuotePrices();
    await open(tester, prices: prices);
    await swap(tester);
    prices.publish(null);
    await tester.pump();
    await tester.enterText(find.byType(EditableText), '150000');
    await tester.pump();
    expect(done(tester), isFalse);
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    prices.publish(145000000);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(EditableText), findsNothing);
    expect(tester.takeException(), isNull);
  });

  sheetTest('each swap logs amount_input_unit_swapped once with {source: receive, input_mode: fiat|bitcoin}', (
    tester,
  ) async {
    final sink = Sink();
    final prices = QuotePrices();
    await open(tester, prices: prices, analytics: recordingAnalytics(sink));
    await swap(tester);
    await swap(tester);
    // The price can expire after the last build but before a tap.
    prices.stale = true;
    await swap(tester);
    final events = sink.calls.where((call) => call.memberName == #logEvent);
    expect(events.map((call) => call.namedArguments[#name]), [
      'amount_input_unit_swapped',
      'amount_input_unit_swapped',
    ]);
    expect(events.map((call) => call.namedArguments[#parameters]), [
      {'source': 'receive', 'input_mode': 'fiat'},
      {'source': 'receive', 'input_mode': 'bitcoin'},
    ]);
  });
}
