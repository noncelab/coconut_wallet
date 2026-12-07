import 'dart:async';

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/price_history/price_history_schedule.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/price_history_fixture.dart';

Future<void> flushHttp(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 1));
  }
}

void main() {
  testWidgets('only startup/foreground, UTC midnight and a changed preference can start HTTP', (tester) async {
    final fx = HistoryFixture(clock: DateTime.utc(2026, 12, 6, 23, 59, 59));
    final preferences = HistoryPreferences();
    final schedule = PriceHistorySchedule(preferences, mainnet: true, store: fx.store, now: () => fx.now);
    schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await flushHttp(tester);
    expect(fx.requests.length, 4);
    final start = List.of(fx.requests);
    fx.now = DateTime.utc(2026, 12, 7);
    await tester.pump(const Duration(seconds: 1));
    expect(fx.requests.length, start.length + 1);
    expect(fx.requests.last.queryParameters['startTime'], '${(utcDay(fx.now) - 1) * dayMillis}');
    schedule.didChangeAppLifecycleState(AppLifecycleState.paused);
    fx.now = fx.now.add(const Duration(days: 1));
    await tester.pump(const Duration(days: 1));
    expect(fx.requests.length, start.length + 1);
    schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await flushHttp(tester);
    expect(fx.requests.length, start.length + 2);
    preferences.choose(FiatCode.GBP);
    await flushHttp(tester);
    expect(fx.requests.last.queryParameters['quotes'], 'GBP');
    final count = fx.requests.length;
    preferences.choose(FiatCode.GBP);
    schedule.quotes.closeOn(FiatCode.GBP, usdHistory.firstDay - 100);
    await flushHttp(tester);
    expect(fx.requests.length, count);
    schedule.dispose();
  });

  testWidgets('startup keeps stored closes and only fetches the missing days', (tester) async {
    final fx = HistoryFixture();
    final lastStoredDay = utcDay(fx.now) - 2;
    fx.memory.files[usdHistory] = DailySeries(usdHistory.firstDay, lastStoredDay, {lastStoredDay: 123});
    final schedule = PriceHistorySchedule(HistoryPreferences(), mainnet: true, store: fx.store, now: () => fx.now);
    schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await flushHttp(tester);
    expect(schedule.quotes.closeOn(FiatCode.USD, lastStoredDay).price, 123);
    expect(fx.requests.single.queryParameters['startTime'], '${(lastStoredDay + 1) * dayMillis}');
    expect(fx.memory.files[usdHistory]!.values[lastStoredDay], 123);
    schedule.dispose();
  });

  testWidgets('backgrounding interrupts a scheduled fetch and the next foreground resumes it once', (tester) async {
    final fx = HistoryFixture();
    final firstPage = Completer<dynamic>();
    fx.reply = (_) => firstPage.future;
    final schedule = PriceHistorySchedule(HistoryPreferences(), mainnet: true, store: fx.store, now: () => fx.now);
    schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await flushHttp(tester);
    final interrupted = fx.requests.single;
    schedule.didChangeAppLifecycleState(AppLifecycleState.paused);
    firstPage.complete(fx.dataFor(interrupted));
    await flushHttp(tester);
    expect(fx.requests, [interrupted]);
    expect(schedule.quotes.closeOn(FiatCode.USD, usdHistory.firstDay).status, CloseStatus.unavailable);

    fx.reply = fx.dataFor;
    schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await flushHttp(tester);
    expect(fx.requests.where((uri) => uri == interrupted), hasLength(2));
    expect(schedule.quotes.closeOn(FiatCode.USD, utcDay(fx.now) - 1).price, 100);
    schedule.dispose();
  });

  testWidgets('a non-mainnet schedule never fetches at startup, foreground, currency or day changes', (tester) async {
    final fx = HistoryFixture();
    final preferences = HistoryPreferences();
    final schedule = PriceHistorySchedule(preferences, mainnet: false, store: fx.store, now: () => fx.now);
    schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
    preferences.choose(FiatCode.JPY);
    schedule.didChangeAppLifecycleState(AppLifecycleState.paused);
    fx.now = fx.now.add(const Duration(days: 1));
    schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump(const Duration(days: 3));
    expect(fx.requests, isEmpty);
    schedule.dispose();
  });
}
