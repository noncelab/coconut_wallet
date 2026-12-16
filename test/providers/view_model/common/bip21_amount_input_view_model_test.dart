import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/providers/view_model/common/bip21_amount_input_view_model.dart';
import 'package:coconut_wallet/utils/fiat_input_quote.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../fixtures/fiat_quote_providers.dart';

void main() {
  late QuotePrices prices;
  setUp(() => prices = QuotePrices());
  tearDown(() => NumberFormatConfig.instance.applyPreset(NumberFormatPreset.dotDecimal));

  Bip21AmountInputViewModel open({
    int? initial,
    String? fiatText,
    BitcoinUnit unit = BitcoinUnit.btc,
    QuoteConnectivity? connectivity,
  }) {
    final vm = Bip21AmountInputViewModel(
      unit: unit,
      initialSats: initial,
      initialFiatText: fiatText,
      fiat: FiatCode.KRW,
      prices: prices,
      connectivity: connectivity ?? QuoteConnectivity(),
    );
    addTearDown(vm.dispose);
    return vm;
  }

  void type(Bip21AmountInputViewModel vm, String text) {
    vm.amountController.text = text;
    vm.onTextChanged(text);
  }

  for (final initial in [null, 100000]) {
    test('invalid BTC replacement cannot confirm or delete an amount (initial $initial)', () {
      final vm = open(initial: initial);
      type(vm, '0.001');
      expect(vm.sats, 100000);
      for (final text in ['NaN', 'invalid']) {
        type(vm, text);
        expect(vm.sats, isNull);
        expect(vm.canComplete, isFalse);
      }
    });
  }

  test('reopening a fiat amount starts in fiat with its text and the sats fixed when it was typed', () {
    prices.price = 150000000;
    final vm = open(initial: 103448, fiatText: '150,000');
    expect(vm.isFiatMode, isTrue);
    expect(vm.amountController.text, '150,000');
    expect(vm.sats, 103448);
    expect(vm.lineText, '≈ 0.0010 3448 BTC');
    expect(vm.canComplete, isFalse);
    vm.swap();
    expect(vm.amountController.text, '0.00103448');
  });

  test('without a price a fiat amount reopens in bitcoin units', () {
    prices.price = null;
    final vm = open(initial: 103448, fiatText: '150,000');
    expect(vm.isFiatMode, isFalse);
    expect(vm.amountController.text, '0.00103448');
  });

  test('bitcoin edits can complete without a price', () {
    prices.price = null;
    final vm = open();
    expect(vm.lineText, isNull);
    type(vm, '0.001');
    expect(vm.sats, 100000);
    expect(vm.canComplete, isTrue);
  });

  test('swapping away from unparseable BTC cannot confirm deletion of the original amount', () {
    final vm = open(initial: 100000);
    type(vm, 'invalid');
    vm.swap();
    expect(vm.amountController.text, isEmpty);
    expect(vm.canComplete, isFalse);
    type(vm, '150,000');
    expect(vm.canComplete, isTrue);
  });

  test('going offline blocks fiat completion and bitcoin keeps the fixed sats', () {
    final connectivity = QuoteConnectivity();
    final vm = open(connectivity: connectivity)..swap();
    type(vm, '150,000');
    expect(vm.canComplete, isTrue);
    var notifications = 0;
    vm.addListener(() => notifications++);
    // A submit-time read must observe the live connection without publishing a new quote during build.
    connectivity.isInternetOn = false;
    expect(vm.canComplete, isFalse);
    expect(vm.quote, isNotNull);
    expect(vm.lineText, '≈ 0.0010 3448 BTC');
    expect(notifications, 0);
    connectivity.setOnline(false);
    expect(vm.canComplete, isFalse);
    vm.swap();
    expect(vm.sats, 103448);
    expect(vm.canComplete, isTrue);
  });

  test('ten round trips from 100,000 sats: fiat text "145,000" each time, sats unchanged, 완료 off', () {
    final vm = open(initial: 100000);
    expect(vm.lineText, '≈ ₩ 145,000');
    for (var i = 0; i < 10; ++i) {
      vm.swap();
      expect(vm.amountController.text, '145,000');
      expect(vm.amountController.selection.extentOffset, 7);
      expect(vm.canComplete, isFalse);
      vm.swap();
      expect(vm.amountController.text, '0.001');
      expect(vm.sats, 100000);
      expect(vm.canComplete, isFalse);
    }
  });

  test('price tick keeps sats', () {
    final vm = open()..swap();
    type(vm, '150,000');
    prices.publish(150000000);
    expect(vm.sats, 103448);
    expect(vm.lineText, '≈ 0.0010 3448 BTC');
    expect(vm.amountController.text, '150,000');
    expect(vm.canComplete, isTrue);
  });

  test('stale in fiat mode: 완료 off; swap back → "0.00103448", 완료 on → 103,448', () {
    final vm = open()..swap();
    type(vm, '150,000');
    prices.publish(145000000, isStale: true);
    expect(vm.lineText, isNull);
    expect(vm.canComplete, isFalse);
    vm.swap();
    expect(vm.amountController.text, '0.00103448');
    expect(vm.sats, 103448);
    expect(vm.canComplete, isTrue);
    vm.swap();
    expect(vm.isFiatMode, isFalse);
  });

  test('deferred conversion: fiat edited while stale → 완료 off; fresh price → converts once → 완료 on', () {
    final vm = open(initial: 100000)..swap();
    prices.publish(145000000, isStale: true);
    type(vm, '150,000');
    expect(vm.sats, isNull);
    expect(vm.canComplete, isFalse);
    prices.publish(150000000);
    expect(vm.sats, 100000);
    expect(vm.canComplete, isFalse); // Exactly the initial amount at this price.
    prices.publish(145000000);
    expect(vm.sats, 100000);
    prices.publish(null);
    type(vm, '300,000');
    prices.publish(150000000);
    expect(vm.sats, 200000);
    expect(vm.canComplete, isTrue);
    prices.publish(300000000);
    expect(vm.sats, 200000);
  });

  test('stale edit then swap back: empty field, 완료 off even with an initial amount, on after typing', () {
    final vm = open(initial: 100000)..swap();
    prices.publish(null);
    type(vm, '10');
    vm.swap();
    expect(vm.amountController.text, isEmpty);
    expect(vm.sats, isNull);
    prices.publish(145000000);
    expect(vm.canComplete, isFalse);
    type(vm, '0.002');
    expect(vm.sats, 200000);
    expect(vm.canComplete, isTrue);
  });

  test('swapping again after discarding unpriced fiat cannot remove the original amount', () {
    final vm = open(initial: 100000)..swap();
    prices.publish(null);
    type(vm, '10');
    vm.swap();
    prices.publish(145000000);
    vm.swap();
    expect(vm.isFiatMode, isTrue);
    expect(vm.amountController.text, isEmpty);
    expect(vm.canComplete, isFalse);
    type(vm, '150,000');
    expect(vm.canComplete, isTrue);
  });

  test('clearing stale fiat then swapping to bitcoin also waits for another edit', () {
    final vm = open(initial: 100000)..swap();
    prices.publish(null);
    type(vm, '');
    vm.swap();
    expect(vm.amountController.text, isEmpty);
    expect(vm.canComplete, isFalse);
  });

  test('₩1 at ₩300,000,000 → ≈ 0 BTC and 완료 off', () {
    prices.price = 300000000;
    final vm = open()..swap();
    type(vm, '1');
    expect(vm.lineText, '≈ 0 BTC');
    expect(vm.canComplete, isFalse);
    vm.swap();
    expect(vm.amountController.text, '0');
    expect(vm.canComplete, isFalse);
    type(vm, '0.001');
    expect(vm.canComplete, isTrue);
  });

  test('over-cap keystroke is ignored; over-cap deferred conversion clears the field', () {
    final vm = open(initial: 100000)..swap();
    type(vm, '150,000');
    final formatter = FiatSupplyCapFormatter(vm.refreshQuote);
    const over = TextEditingValue(text: '9,000,000,000,000,000');
    final edit = formatter.formatEditUpdate(vm.amountController.value, over);
    expect(edit.text, '150,000');
    prices.publish(null);
    type(vm, over.text);
    prices.publish(145000000);
    expect(vm.amountController.text, isEmpty);
    expect(vm.sats, isNull);
    expect(vm.canComplete, isFalse);
    type(vm, '150,000');
    expect(vm.sats, 103448);
    expect(vm.canComplete, isTrue);
  });

  test('clear in fiat mode: empty, 완료 on with an initial amount → amountInSats null', () {
    final vm = open(initial: 100000)..swap();
    type(vm, '');
    expect(vm.canComplete, isTrue);
    expect(vm.sats, isNull);
    expect(vm.didEdit, isTrue);
  });

  test('an explicit stale clear can remove the original amount after price recovery', () {
    final vm = open(initial: 100000)..swap();
    prices.publish(null);
    type(vm, '');
    expect(vm.canComplete, isFalse);
    prices.publish(145000000);
    expect(vm.canComplete, isTrue);
    expect(vm.sats, isNull);
  });

  test('sats and BIP-177 units round-trip', () {
    for (final unit in [BitcoinUnit.sats, BitcoinUnit.bip177]) {
      final vm = open(initial: 100000, unit: unit)..swap();
      expect(vm.lineText, unit == BitcoinUnit.sats ? '≈ 100,000 sats' : '≈ ₿ 100,000');
      type(vm, '150,000');
      vm.swap();
      expect(vm.amountController.text, '103,448');
      expect(vm.sats, 103448);
    }
  });

  test('de swap text "145.000"', () {
    NumberFormatConfig.instance.applyPreset(NumberFormatPreset.commaDecimal);
    final vm = open(initial: 100000)..swap();
    expect(vm.amountController.text, '145.000');
    type(vm, '150.000');
    vm.swap();
    expect(vm.amountController.text, '0,00103448');
  });
}
