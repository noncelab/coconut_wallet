import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/price_history/price_history_files.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/price_history_fixture.dart';

void main() {
  late Directory temp;
  late PriceHistoryFiles files;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('tx-value-test');
    files = PriceHistoryFiles(directory: () async => temp);
  });
  tearDown(() async => temp.delete(recursive: true));

  test('JSON round-trip and increment after reopening, with version and corruption recovery', () async {
    final now = dayStart(usdHistory.firstDay + 4);
    final fx = HistoryFixture(clock: now, files: files);
    await fx.sync(FiatCode.USD);
    final file = File('${temp.path}/price_history/v1/binance/USD.json');
    final json = jsonDecode(await file.readAsString());
    expect(json['values']['${usdHistory.firstDay}'], 100);
    expect(await File('${file.path}.tmp').exists(), isFalse);
    final next = HistoryFixture(clock: now.add(const Duration(days: 1)), files: files);
    await next.sync(FiatCode.USD);
    expect(next.requests.single.queryParameters['startTime'], '${utcDay(now) * dayMillis}');
    expect(next.store.quotes.closeOn(FiatCode.USD, usdHistory.firstDay).price, 100);
    await next.sync(FiatCode.USD);
    expect(next.requests.length, 1);
    for (final damaged in [
      '{broken',
      jsonEncode({...json, 'v': 99}),
      jsonEncode({
        ...json,
        'values': {'bad': -1},
      }),
    ]) {
      await file.writeAsString(damaged);
      expect(await files.read(usdHistory), isNull);
      expect(await file.exists(), isFalse);
      final fresh = HistoryFixture(clock: now, files: files);
      await fresh.sync(FiatCode.USD);
      expect(fresh.requests.single.queryParameters['startTime'], '${usdHistory.firstDay * dayMillis}');
    }
  });

  test('invalid UTF-8 is a corrupted cache, while revoked temporary writes leave valid bytes alone', () async {
    final first = usdHistory.firstDay;
    await files.write(usdHistory, DailySeries(first, first, {first: 123}), () => true);
    final file = File('${temp.path}/price_history/v1/binance/USD.json');
    final original = await file.readAsBytes();
    var checks = 0;
    await files.write(usdHistory, DailySeries(first, first, {first: 321}), () => ++checks == 1);
    expect(checks, 2);
    expect(await file.readAsBytes(), original);
    expect(await File('${file.path}.tmp').exists(), isFalse);
    await file.writeAsBytes([0xfe, 0xff]);
    expect(await files.read(usdHistory), isNull);
    expect(await file.exists(), isFalse);
  });

  test('same series commits serialize and a revoked write never replaces its file', () async {
    final first = usdHistory.firstDay;
    await Future.wait([
      files.write(usdHistory, DailySeries(first, first, {first: 100}), () => true),
      files.write(usdHistory, DailySeries(first, first, {first: 200}), () => true),
      files.write(usdHistory, DailySeries(first, first, {first: 300}), () => false),
    ]);
    expect((await files.read(usdHistory))!.values[first], 200);
  });

  test('5xx, timeout and empty pages preserve the good file until the next event', () async {
    final fx = HistoryFixture(clock: dayStart(usdHistory.firstDay + 5), files: files);
    await fx.sync(FiatCode.USD);
    final file = File('${temp.path}/price_history/v1/binance/USD.json');
    final before = await file.readAsBytes();
    fx.now = fx.now.add(const Duration(days: 1));
    for (final fail in <dynamic Function(Uri)>[
      (_) => throw statusError(503),
      (_) => throw DioException(requestOptions: RequestOptions(), type: DioExceptionType.receiveTimeout),
      (_) => [],
      (_) => {'bad': 'payload'},
    ]) {
      final calls = fx.requests.length;
      fx.reply = fail;
      await fx.sync(FiatCode.USD);
      expect(fx.requests.length, calls + 1);
      expect(await file.readAsBytes(), before);
      expect(fx.store.quotes.closeOn(FiatCode.USD, usdHistory.firstDay).price, 100);
    }
    fx.reply = fx.dataFor;
    await fx.sync(FiatCode.USD);
    expect(fx.store.quotes.closeOn(FiatCode.USD, utcDay(fx.now) - 1).price, 100);
  });

  test('partial forward download resumes at its first unfinished day', () async {
    final first = usdHistory.firstDay;
    final fx = HistoryFixture(clock: dayStart(first + 1005), files: files);
    fx.reply = (u) => fx.requests.length == 2 ? throw statusError(503) : fx.dataFor(u);
    await fx.sync(FiatCode.USD);
    expect(fx.store.quotes.closeOn(FiatCode.USD, first + 10).price, 100);
    expect(fx.store.quotes.closeOn(FiatCode.USD, first + 1003).status, CloseStatus.unavailable);
    final next = HistoryFixture(clock: fx.now, files: files);
    await next.sync(FiatCode.USD);
    expect(next.requests.single.queryParameters['startTime'], '${(first + 1000) * dayMillis}');
  });

  test('noncontiguous backward pages survive restart without declaring the hole missing', () async {
    final series = seriesFor(FiatCode.KRW).first, first = seriesFor(FiatCode.KRW).first.firstDay;
    final fx = HistoryFixture(clock: dayStart(first + 2), files: files);
    await fx.sync(FiatCode.KRW);
    fx.now = dayStart(first + 405);
    fx.requests.clear();
    fx.reply = (u) => fx.requests.length == 2 ? throw statusError(500) : fx.dataFor(u);
    await fx.sync(FiatCode.KRW);
    expect((await files.read(series))!.ranges, [
      (first: first, last: first + 1),
      (first: first + 205, last: first + 404),
    ]);
    expect(fx.store.quotes.closeOn(FiatCode.KRW, first + 5).status, CloseStatus.unavailable);
    final next = HistoryFixture(clock: fx.now, files: files);
    await next.sync(FiatCode.KRW);
    expect(next.requests.map((u) => u.queryParameters['to']), [
      '${isoDay(first + 205)}T00:00:00Z',
      '${isoDay(first + 5)}T00:00:00Z',
    ]);
    expect((await files.read(series))!.ranges, [(first: first, last: first + 404)]);
  });

  test('only FX carries the most recent fixing through day seven and saves its source date', () async {
    final first = usdHistory.firstDay;
    final fx = HistoryFixture(clock: dayStart(first + 13), files: files);
    fx.reply =
        (u) =>
            u.host.contains('frankfurter')
                ? [
                  {'base': 'USD', 'quote': 'BMD', 'date': isoDay(first + 1), 'rate': 1.5},
                ]
                : fx.dataFor(u).where((row) => (row as List)[0] != (first + 3) * dayMillis).toList();
    await fx.sync(FiatCode.BMD);
    final seven = fx.store.quotes.closeOn(FiatCode.BMD, first + 8);
    expect((seven.price, seven.fxReferenceDay), (150, first + 1));
    expect(fx.store.quotes.closeOn(FiatCode.BMD, first + 9).status, CloseStatus.noRecord);
    expect(fx.store.quotes.closeOn(FiatCode.BMD, first + 3).status, CloseStatus.noRecord);
    expect(fx.store.quotes.closeOn(FiatCode.BMD, first).status, CloseStatus.noRecord);
    final json = jsonDecode(await File('${temp.path}/price_history/v1/fx/BMD.json').readAsString());
    expect(json['values']['${first + 1}'], {'rate': 1.5, 'referenceDay': first + 1});
  });

  test('weekend-only incremental FX range uses the stored fixing without rewriting an empty result', () async {
    final first = usdHistory.firstDay;
    final fx = HistoryFixture(clock: dayStart(first + 2), files: files);
    await fx.sync(FiatCode.CLP);
    final file = File('${temp.path}/price_history/v1/fx/CLP.json');
    final before = await file.readAsString();
    fx.now = dayStart(first + 5);
    fx.reply = (u) => u.host.contains('frankfurter') ? [] : fx.dataFor(u);
    await fx.sync(FiatCode.CLP);
    expect(fx.store.quotes.closeOn(FiatCode.CLP, first + 4).fxReferenceDay, first + 1);
    expect(await file.readAsString(), before);
  });

  test('EUR chooses the market by the public listing day and other fiats only use USD × FX', () async {
    final first = eurHistory.firstDay;
    final fx = HistoryFixture(clock: dayStart(first + 4));
    await fx.sync(FiatCode.EUR);
    expect(fx.store.quotes.closeOn(FiatCode.EUR, first - 1).price, 125);
    expect(fx.store.quotes.closeOn(FiatCode.EUR, first).price, 90);
    expect(fx.store.quotes.closeOn(FiatCode.EUR, usdHistory.firstDay - 1).status, CloseStatus.noRecord);
    for (final currency in FiatCode.values.where((c) => !c.hasExchangeSource)) {
      expect(seriesFor(currency), [usdHistory, (source: HistorySource.fx, fiat: currency)]);
    }
  });

  test('all 44 selected currencies resolve through their own market or USD plus a matching FX quote', () async {
    final fx = HistoryFixture(clock: DateTime.utc(2020, 1, 7)), day = utcDay(DateTime.utc(2020, 1, 6));
    for (final fiat in FiatCode.values) {
      await fx.sync(fiat);
      final quote = fx.store.quotes.closeOn(fiat, day);
      expect(quote.status, CloseStatus.available, reason: fiat.code);
      expect(quote.price, switch (fiat) {
        FiatCode.KRW => 123400000,
        FiatCode.JPY => 1234567,
        FiatCode.USD => 100,
        FiatCode.EUR => 90,
        _ => 125,
      }, reason: fiat.code);
      if (!fiat.hasExchangeSource) expect(quote.fxReferenceDay, day);
    }
    expect(fx.requests.any((u) => u.host.contains('coingecko')), isFalse);
  });

  test('today and a not-yet-published last candle wait locally until publication', () async {
    final first = usdHistory.firstDay;
    final fx = HistoryFixture(clock: dayStart(first + 4));
    fx.reply = (u) => fx.dataFor(u).take(3).toList();
    await fx.sync(FiatCode.USD);
    expect(fx.store.quotes.closeOn(FiatCode.USD, first + 3).status, CloseStatus.awaitingClose);
    expect(fx.store.quotes.closeOn(FiatCode.USD, first + 4).status, CloseStatus.awaitingClose);
    fx.reply = fx.dataFor;
    await fx.sync(FiatCode.USD);
    expect(fx.store.quotes.closeOn(FiatCode.USD, first + 3).price, 100);
  });

  test('concurrent syncs coalesce and changing currency or backgrounding discards a late response', () async {
    for (final changeCurrency in [true, false]) {
      final fx = HistoryFixture(clock: dayStart(usdHistory.firstDay + 2));
      final started = Completer<void>(), late = Completer<List<Object>>();
      fx.reply = (u) {
        started.complete();
        return late.future;
      };
      final one = fx.sync(FiatCode.USD), two = fx.sync(FiatCode.USD);
      expect(identical(one, two), isTrue);
      await started.future;
      if (changeCurrency) {
        fx.store.select(FiatCode.KRW);
      } else {
        fx.store.cancelSync();
      }
      late.complete([HistoryFixture.candle(usdHistory.firstDay)]);
      await Future.wait([one, two]);
      expect(fx.requests.length, 1);
      expect(fx.memory.files, isEmpty);
      expect(fx.store.quotes.closeOn(FiatCode.USD, usdHistory.firstDay).status, CloseStatus.unavailable);
    }
  });
}
