import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/constants/consensus_constants.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/utils/fiat_input_quote.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/fiat_quote_providers.dart';

void main() {
  const krw = FiatInputQuote(FiatCode.KRW, 145000000);
  const usd = FiatInputQuote(FiatCode.USD, 100000);

  tearDown(() => NumberFormatConfig.instance.applyPreset(NumberFormatPreset.dotDecimal));

  test('KRW 150,000 at ₩145,000,000 → 103,448 sats', () {
    expect(krw.satsFromFiatText('150,000'), 103448);
  });
  test('rounds half up: ₩1 → 1 sat, ₩3 → 2 sats at ₩200,000,000', () {
    const quote = FiatInputQuote(FiatCode.KRW, 200000000);
    expect(quote.satsFromFiatText('1'), 1);
    expect(quote.satsFromFiatText('3'), 2);
  });
  test('positive fiat below half a sat → 0: ₩1 at ₩300,000,000', () {
    expect(const FiatInputQuote(FiatCode.KRW, 300000000).satsFromFiatText('1'), 0);
  });
  test(r'USD "50.25" at $100,000 → 50,250 sats', () {
    expect(usd.satsFromFiatText('50.25'), 50250);
    expect(usd.satsFromFiatText('.5'), 500);
  });
  test('BHD "1.234" at 40,000 → 3,085 sats', () {
    expect(const FiatInputQuote(FiatCode.BHD, 40000).satsFromFiatText('1.234'), 3085);
  });
  test(r'de separators: USD "1.234,56" → 1,234,560 sats at $100,000', () {
    NumberFormatConfig.instance.applyPreset(NumberFormatPreset.fromLocale('de'));
    expect(usd.satsFromFiatText('1.234,56'), 1234560);
    expect(usd.fiatInputText(1234560), '1.234,56');
  });
  test('cap: ₩3,150,000,000,000,000 at ₩150,000,000 → kMaxSupplySats; one more won → null; "" → null', () {
    const quote = FiatInputQuote(FiatCode.KRW, 150000000);
    expect(quote.satsFromFiatText('3,150,000,000,000,000'), kMaxSupplySats);
    expect(quote.satsFromFiatText('3,150,000,000,000,001'), isNull);
    expect(quote.satsFromFiatText('999999999999999999999999999999'), isNull);
    expect(quote.satsFromFiatText(''), isNull);
  });
  test(
    'minor units round half up: 1 sat at ₩150,000,000 → ₩2; 103,448 sats at ₩145,000,000 → formatFiat "₩ 150,000"',
    () {
      expect(const FiatInputQuote(FiatCode.KRW, 150000000).fiatInputText(1), '2');
      expect(krw.formatFiat(103448), '₩ 150,000');
    },
  );
  test(r'USD keeps cents: 50,250 sats → formatFiat "$ 50.25", fiatInputText "50.25"', () {
    expect(usd.formatFiat(50250), r'$ 50.25');
    expect(usd.fiatInputText(50250), '50.25');
  });
  test('21M BTC at Rp1,600,000,000 and ₫3,000,000,000 converts without overflow', () {
    const idr = FiatInputQuote(FiatCode.IDR, 1600000000);
    const vnd = FiatInputQuote(FiatCode.VND, 3000000000);
    expect(idr.fiatInputText(kMaxSupplySats), '33,600,000,000,000,000.00');
    expect(idr.satsFromFiatText('33,600,000,000,000,000.00'), kMaxSupplySats);
    expect(vnd.fiatInputText(kMaxSupplySats), '63,000,000,000,000,000');
    expect(vnd.satsFromFiatText('63,000,000,000,000,000'), kMaxSupplySats);
  });
  test('near the supply cap IDR text stays exact even when the minor-unit count outgrows an int', () {
    const quote = FiatInputQuote(FiatCode.IDR, 5055000000);
    const sats = kMaxSupplySats - 1;
    NumberFormatConfig.instance.applyPreset(NumberFormatPreset.commaDecimal);
    expect(quote.fiatInputText(sats), '106.154.999.999.999.949,45');
    expect(quote.satsFromFiatText('106.154.999.999.999.949,45'), sats);
  });
  test('current: online fresh → quote; offline / stale / null / 0 price → null', () {
    final prices = QuotePrices();
    FiatInputQuote? current({bool online = true}) =>
        FiatInputQuote.current(fiat: FiatCode.KRW, prices: prices, isOnline: online);
    expect(current(), krw);
    expect(current(online: false), isNull);
    prices.stale = true;
    expect(current(), isNull);
    prices.publish(null);
    expect(current(), isNull);
    prices.publish(0);
    expect(current(), isNull);
  });
  test('cap formatter keeps the old value over the cap, accepts any text without a quote', () {
    FiatInputQuote? quote = krw;
    final formatter = FiatSupplyCapFormatter(() => quote);
    const old = TextEditingValue(text: '12');
    const over = TextEditingValue(text: '9000000000000000');
    expect(formatter.formatEditUpdate(old, over), old);
    expect(formatter.formatEditUpdate(old, TextEditingValue.empty), TextEditingValue.empty);
    quote = null;
    expect(formatter.formatEditUpdate(old, over), over);
  });
  testWidgets(
    'notifier goes null within 1 s after the price turns stale with no notification; follows price changes; offline → null at once',
    (tester) async {
      final prices = QuotePrices();
      final connectivity = QuoteConnectivity();
      final notifier = FiatInputQuoteNotifier(fiat: FiatCode.KRW, prices: prices, connectivity: connectivity);
      expect(notifier.value, krw);
      prices.stale = true;
      await tester.pump(const Duration(seconds: 1));
      expect(notifier.value, isNull);
      prices.publish(150000000);
      expect(notifier.value, const FiatInputQuote(FiatCode.KRW, 150000000));
      connectivity.setOnline(false);
      expect(notifier.value, isNull);
      notifier.dispose();
    },
  );
}
