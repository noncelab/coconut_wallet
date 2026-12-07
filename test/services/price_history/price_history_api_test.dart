import 'dart:io';

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/price_history/price_history_api.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fixtures/price_history_fixture.dart';

void main() {
  final today = utcDay(DateTime.utc(2024, 3, 5));
  for (final market in [
    usdHistory,
    seriesFor(FiatCode.KRW).first,
    seriesFor(FiatCode.JPY).first,
    (source: HistorySource.fx, fiat: FiatCode.BMD),
  ]) {
    test('${market.source.name} accepts dated, completed, unique observations only', () {
      Object row(int d, Object? value) => switch (market.source) {
        HistorySource.upbit => {
          'market': 'KRW-BTC',
          'candle_date_time_utc': '${isoDay(d)}T00:00:00',
          'trade_price': value,
        },
        HistorySource.binance => [d * dayMillis, 1, 1, 1, value, 2, (d + 1) * dayMillis - 1],
        HistorySource.bitflyer => [d * dayMillis, 1, 1, 1, value],
        HistorySource.fx => {'base': 'USD', 'quote': 'BMD', 'date': isoDay(d), 'rate': value},
      };
      Map<int, double> parse(List<dynamic> list) =>
          parseDailyPrices(market, list, first: today - 5, end: today + 3, today: today);
      expect(parse([]), isEmpty);
      expect(
        parse([
          row(today, 9),
          row(today - 1, 5),
          row(today - 2, {}),
          row(today - 3, 3),
          row(today - 3, 4),
          row(today - 4, double.nan),
          row(today - 5, -1),
          row(today - 6, 1),
          null,
          12,
          {},
          ['bad'],
          [9, 0, 0, 1, 2, 3, 4],
        ]),
        {today - 1: 5, today - 3: 3},
      );
    });
  }

  test('UTC boundary includes the prior closing candle at midnight, including KST dates', () {
    expect(utcDay(DateTime.parse('2024-03-06T08:59:59+09:00')), today);
    expect(utcDay(DateTime.parse('2024-03-06T09:00:00+09:00')), today + 1);
    final rows = [
      HistoryFixture.candle(today),
      [today * dayMillis, 0, 0, 0, '90', 0, (today + 2) * dayMillis - 1],
    ];
    expect(parseDailyPrices(usdHistory, rows, first: today, end: today + 1, today: today), isEmpty);
    expect(parseDailyPrices(usdHistory, rows, first: today, end: today + 1, today: today + 1), {today: 100});
  });

  test('an early halt is the published Binance close once that UTC day has ended', () {
    final day = utcDay(DateTime.utc(2018, 2, 8));
    final row = [
      day * dayMillis,
      0,
      0,
      0,
      '7784.02000000',
      0,
      DateTime.utc(2018, 2, 8, 0, 28, 14, 788).millisecondsSinceEpoch,
    ];
    expect(parseDailyPrices(usdHistory, [row], first: day, end: day + 1, today: day), isEmpty);
    expect(parseDailyPrices(usdHistory, [row], first: day, end: day + 1, today: day + 1), {day: 7784.02});
  });
  test('Binance advances 1,000 days and Upbit pages backward by its exclusive to', () async {
    final fx = HistoryFixture();
    final first = usdHistory.firstDay, end = first + 2001;
    final pages = await fx.api.pages(usdHistory, first, end, end, CancelToken()).toList();
    expect(pages.map((p) => p.values.length), [1000, 1000, 1]);
    expect(fx.requests.map((u) => u.queryParameters['startTime']), [
      for (final d in [first, first + 1000, first + 2000]) '${d * dayMillis}',
    ]);
    expect(
      fx.requests.every((u) => u.queryParameters['limit'] == '1000' && u.queryParameters['interval'] == '1d'),
      isTrue,
    );
    fx.requests.clear();
    final krw = seriesFor(FiatCode.KRW).first;
    final last = krw.firstDay + 403;
    final back = await fx.api.pages(krw, krw.firstDay, last, last, CancelToken()).toList();
    expect(back.map((p) => p.values.length), [200, 200, 3]);
    expect(fx.requests.map((u) => u.queryParameters['count']), ['200', '200', '3']);
    expect(fx.requests.map((u) => u.queryParameters['to']), [
      for (final d in [last, last - 200, last - 400]) '${isoDay(d)}T00:00:00Z',
    ]);
  });

  test('bitFlyer archives include January 1 and leap day once, paced one second apart', () async {
    final fx = HistoryFixture(clock: DateTime.utc(2025, 1, 4));
    final first = utcDay(DateTime.utc(2023, 12, 30)), end = utcDay(fx.now);
    final pages = await fx.api.pages(seriesFor(FiatCode.JPY).first, first, end, end, CancelToken()).toList();
    expect(fx.requests.map((u) => u.queryParameters['before']), [
      '${fx.now.millisecondsSinceEpoch}',
      '${DateTime.utc(2025).millisecondsSinceEpoch}',
      '${DateTime.utc(2024).millisecondsSinceEpoch}',
    ]);
    expect(fx.waits, [const Duration(seconds: 1), const Duration(seconds: 1)]);
    final days = pages.expand((p) => p.values.keys).toList()..sort();
    expect(days, [for (var d = first; d < end; d++) d]);
  });

  test('an IP rate limit survives relaunch of the history client', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final first = HistoryFixture(retryStorage: prefs);
    first.reply = (_) => throw statusError(429, retryAfter: '90');
    await first.sync(FiatCode.USD);
    final relaunched = HistoryFixture(clock: first.now, retryStorage: prefs);
    await relaunched.sync(FiatCode.USD);
    expect(relaunched.requests, isEmpty);
    relaunched.now = relaunched.now.add(const Duration(seconds: 91));
    await relaunched.sync(FiatCode.USD);
    expect(relaunched.requests, isNotEmpty);
  });

  for (final code in [429, 418]) {
    test('HTTP $code respects Retry-After in seconds or HTTP-date even after a fiat switch', () async {
      final fx = HistoryFixture();
      final retry = fx.now.add(const Duration(seconds: 45));
      fx.reply = (_) => throw statusError(code, retryAfter: code == 429 ? '45' : HttpDate.format(retry));
      await fx.sync(FiatCode.USD);
      expect(fx.requests.length, 1);
      fx.reply = fx.dataFor;
      fx.now = retry.subtract(const Duration(seconds: 1));
      await fx.sync(FiatCode.EUR);
      expect(fx.requests.where((u) => u.host.contains('binance')).length, 1);
      fx.now = retry;
      await fx.sync(FiatCode.USD);
      expect(fx.requests.where((u) => u.host.contains('binance')).length, greaterThan(1));
    });
  }

  for (final header in ['31536000', '9999999999999999999999', HttpDate.format(DateTime.utc(2030))]) {
    test('Retry-After $header is capped at 24 hours in memory and on disk', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fx = HistoryFixture(retryStorage: prefs);
      fx.reply = (_) => throw statusError(429, retryAfter: header);
      await fx.sync(FiatCode.USD);
      final deadline = fx.now.add(const Duration(hours: 24));
      expect(prefs.getInt('price_history_retry_after_data-api.binance.vision'), deadline.millisecondsSinceEpoch);
      fx.reply = fx.dataFor;
      fx.now = deadline.subtract(const Duration(milliseconds: 1));
      await fx.sync(FiatCode.USD);
      expect(fx.requests, hasLength(1));
      fx.now = deadline;
      await fx.sync(FiatCode.USD);
      expect(fx.requests.length, greaterThan(1));
    });
  }

  test('a relaunched client ignores and removes an oversized stored cooldown', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const key = 'price_history_retry_after_data-api.binance.vision';
    SharedPreferences.setMockInitialValues({key: 0x7fffffffffffffff});
    final prefs = await SharedPreferences.getInstance();
    final fx = HistoryFixture(retryStorage: prefs);
    await fx.sync(FiatCode.USD);
    expect(fx.requests, isNotEmpty);
    expect(prefs.containsKey(key), isFalse);
  });
}
