import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/transaction_value.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/price_history_fixture.dart';

void main() {
  final day = DateTime.utc(2026, 11, 23);
  TransactionRecord record(int amount, TransactionType type, {bool verified = true}) => TransactionRecord(
    'fixture',
    day,
    1234,
    type,
    null,
    amount,
    150,
    [],
    [],
    120,
    day,
    hasVerifiedBlockTime: verified,
  );
  test('received, sent including fee, self fee and zero all use the displayed BTC quantity', () {
    final rates = FixedPriceHistory(const HistoricalClose(CloseStatus.available, price: 123400000));
    TransactionValue quote(int sats, TransactionType type) =>
        TransactionValue.forRecord(record(sats, type), FiatCode.KRW, rates, currentPrice: 149314000, amountKnown: true);
    final receive = quote(1000000, TransactionType.received), send = quote(-321875, TransactionType.sent);
    expect((receive.atTime, receive.current, receive.changeLabel), ('₩ 1,234,000', '₩ 1,493,140', '+21%'));
    expect((send.atTime, send.current, send.changeLabel), ('₩ 397,193', '₩ 480,604', '+21%'));
    final self = quote(-150, TransactionType.self);
    expect((self.atTime, self.current), ('₩ 185', '₩ 223'));
    final zero = quote(0, TransactionType.self);
    expect((zero.current, zero.changeLabel), ('₩ 0', null));
  });

  test('0, 2 and 3-digit currencies use the existing whole-unit detail format on both rows', () {
    final rates = FixedPriceHistory(const HistoricalClose(CloseStatus.available, price: 1234.99));
    for (final fiat in [FiatCode.KRW, FiatCode.USD, FiatCode.KWD]) {
      final quote = TransactionValue.forRecord(
        record(-10000000, TransactionType.sent),
        fiat,
        rates,
        currentPrice: 1456,
        amountKnown: true,
      );
      expect((quote.atTime, quote.current), ('${fiat.symbol} 123', '${fiat.symbol} 145'));
    }
  });

  test('an exact whole-unit card value is not one unit short', () {
    final value = TransactionValue.forRecord(
      record(-70000000, TransactionType.sent),
      FiatCode.KRW,
      FixedPriceHistory(const HistoricalClose(CloseStatus.available, price: 5477000)),
      currentPrice: 5477000,
      amountKnown: true,
    );
    expect((value.atTime, value.current), ('₩ 3,833,900', '₩ 3,833,900'));
  });

  test('unit-price changes round halves away from zero, group thousands and omit signed zero', () {
    final rates = FixedPriceHistory(const HistoricalClose(CloseStatus.available, price: 10000));
    for (final (current, expected) in [
      (10049, '0%'),
      (9951, '0%'),
      (10050, '+1%'),
      (9950, '-1%'),
      (10000, '0%'),
      (110000, '+1,000%'),
      (133400, '+1,234%'),
    ]) {
      final value = TransactionValue.forRecord(
        record(1, TransactionType.received),
        FiatCode.USD,
        rates,
        currentPrice: current,
        amountKnown: true,
      );
      expect(value.changeLabel, expected);
    }
  });

  test('unverified block times never select a day, missing inputs and missing current prices omit changes', () {
    final rates = FixedPriceHistory(const HistoricalClose(CloseStatus.available, price: 200, fxReferenceDay: 20000));
    final unknown = TransactionValue.forRecord(
      record(100000000, TransactionType.received, verified: false),
      FiatCode.GBP,
      rates,
      currentPrice: 250,
      amountKnown: true,
    );
    expect(unknown.change, isNull);
    expect(rates.reads, isEmpty);
    final offline = TransactionValue.forRecord(
      record(100000000, TransactionType.received),
      FiatCode.GBP,
      rates,
      currentPrice: null,
      amountKnown: true,
    );
    expect((offline.atTime, offline.current, offline.change), ('£ 200', '–', null));
    expect(offline.basis, contains('Frankfurter'));
    expect(offline.basis, contains(isoDay(20000)));
    final unknownInputs = TransactionValue.forRecord(
      record(100000000, TransactionType.received),
      FiatCode.GBP,
      rates,
      currentPrice: 240,
      amountKnown: false,
    );
    expect((unknownInputs.current, unknownInputs.change), ('–', null));
  });
}
