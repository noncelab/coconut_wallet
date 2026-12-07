import 'dart:async';

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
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
    final entitlement = FakeEntitlementService(initial: const PremiumState(PremiumStatus.verifying));
    final schedule = PriceHistorySchedule(preferences, entitlement, mainnet: true, store: fx.store, now: () => fx.now);
    schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await flushHttp(tester);
    expect(fx.requests, isEmpty);
    entitlement.emit(const PremiumState(PremiumStatus.active));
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

  testWidgets('purchase reads the cache immediately and waits for an eligible scheduled event to download', (
    tester,
  ) async {
    final fx = HistoryFixture();
    final preferences = HistoryPreferences();
    final entitlement = FakeEntitlementService();
    final schedule = PriceHistorySchedule(preferences, entitlement, mainnet: true, store: fx.store, now: () => fx.now);
    schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await flushHttp(tester);
    expect(fx.requests, isEmpty);
    entitlement.emit(const PremiumState(PremiumStatus.active));
    await flushHttp(tester);
    expect(fx.requests, isEmpty);
    schedule.didChangeAppLifecycleState(AppLifecycleState.paused);
    schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await flushHttp(tester);
    expect(fx.requests, isNotEmpty);
    final count = fx.requests.length;
    entitlement.emit(const PremiumState(PremiumStatus.expired));
    preferences.choose(FiatCode.GBP);
    schedule.didChangeAppLifecycleState(AppLifecycleState.paused);
    schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await flushHttp(tester);
    expect(fx.requests.length, count);
    expect(schedule.quotes.closeOn(FiatCode.USD, usdHistory.firstDay).status, CloseStatus.unavailable);
    schedule.dispose();
  });

  testWidgets('active to verifying interrupts a scheduled fetch and active resumes it once', (tester) async {
    final fx = HistoryFixture();
    final firstPage = Completer<dynamic>();
    fx.reply = (_) => firstPage.future;
    final entitlement = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
    final schedule = PriceHistorySchedule(
      HistoryPreferences(),
      entitlement,
      mainnet: true,
      store: fx.store,
      now: () => fx.now,
    );
    schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await flushHttp(tester);
    final interrupted = fx.requests.single;
    entitlement.emit(const PremiumState(PremiumStatus.verifying));
    firstPage.complete(fx.dataFor(interrupted));
    await flushHttp(tester);
    expect(fx.requests, [interrupted]);
    expect(schedule.quotes.closeOn(FiatCode.USD, usdHistory.firstDay).status, CloseStatus.unavailable);

    fx.reply = fx.dataFor;
    entitlement.emit(const PremiumState(PremiumStatus.active));
    await flushHttp(tester);
    expect(fx.requests.where((uri) => uri == interrupted), hasLength(2));
    expect(schedule.quotes.closeOn(FiatCode.USD, utcDay(fx.now) - 1).price, 100);
    schedule.dispose();
  });

  testWidgets('a non-mainnet schedule never fetches even with active QA entitlement', (tester) async {
    final fx = HistoryFixture();
    final preferences = HistoryPreferences();
    final entitlement = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
    final schedule = PriceHistorySchedule(preferences, entitlement, mainnet: false, store: fx.store, now: () => fx.now);
    schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
    preferences.choose(FiatCode.JPY);
    await tester.pump(const Duration(days: 3));
    expect(fx.requests, isEmpty);
    schedule.dispose();
  });
}
