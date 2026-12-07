import 'dart:async';

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/price_history/price_history_api.dart';
import 'package:coconut_wallet/services/price_history/price_history_files.dart';
import 'package:coconut_wallet/services/price_history/price_history_store.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class HistoryPreferences extends Fake with ChangeNotifier implements PreferenceProvider {
  HistoryPreferences([this.selectedFiat = FiatCode.USD]);
  @override
  FiatCode selectedFiat;
  void choose(FiatCode fiat) {
    selectedFiat = fiat;
    notifyListeners();
  }
}

class MemoryHistoryFiles implements PriceHistoryFiles {
  final files = <HistorySeries, DailySeries>{};
  @override
  Future<DailySeries?> read(HistorySeries series) async => files[series];
  @override
  Future<void> write(HistorySeries series, DailySeries data, bool Function() isCurrent) async {
    if (isCurrent()) files[series] = data;
  }
}

class HistoryFixture {
  HistoryFixture({DateTime? clock, PriceHistoryFiles? files, SharedPreferences? retryStorage})
    : now = clock ?? DateTime.utc(2026, 12, 7) {
    final dio =
        Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) async {
                requests.add(options.uri);
                try {
                  final data = await reply(options.uri);
                  handler.resolve(Response<dynamic>(requestOptions: options, data: data));
                } on DioException catch (e) {
                  handler.reject(e);
                }
              },
            ),
          );
    api = PriceHistoryApi(
      dio: dio,
      retryStorage: () async => retryStorage,
      now: () => now,
      wait: (d) async {
        waits.add(d);
      },
    );
    store = PriceHistoryStore(api: api, files: files ?? memory, now: () => now);
  }

  DateTime now;
  final memory = MemoryHistoryFiles();
  late final PriceHistoryApi api;
  late final PriceHistoryStore store;
  final requests = <Uri>[];
  final waits = <Duration>[];
  late FutureOr<dynamic> Function(Uri) reply = dataFor;

  static List<Object> candle(int day, [num price = 100]) => [
    day * dayMillis,
    1,
    1,
    1,
    price.toString(),
    1,
    (day + 1) * dayMillis - 1,
  ];

  List<Object> dataFor(Uri uri) {
    final q = uri.queryParameters;
    if (q.containsKey('startTime')) {
      final from = int.parse(q['startTime']!) ~/ dayMillis;
      final last = int.parse(q['endTime']!) ~/ dayMillis;
      return [for (var d = from; d <= last; d++) candle(d, q['symbol'] == 'BTCEUR' ? 90 : 100)];
    }
    if (q['market'] == 'KRW-BTC') {
      final end = utcDay(DateTime.parse(q['to']!));
      return [
        for (var d = end - 1; d >= end - int.parse(q['count']!); d--)
          {'market': 'KRW-BTC', 'candle_date_time_utc': '${isoDay(d)}T00:00:00', 'trade_price': 123400000},
      ];
    }
    if (q['symbol'] == 'BTC_JPY') {
      final last = int.parse(q['before']!) ~/ dayMillis;
      final year = dayStart(last).year;
      final jan1 = utcDay(DateTime.utc(year));
      final first = (last == jan1 ? utcDay(DateTime.utc(year - 1)) : jan1) + 1;
      return [
        for (var d = last; d >= first; d--) [d * dayMillis, 1, 2, 3, 1234567],
      ];
    }
    final first = utcDay(DateTime.parse("${q['from']}T00:00:00Z"));
    final last = utcDay(DateTime.parse("${q['to']}T00:00:00Z"));
    return [
      for (var d = first; d <= last; d++) {'date': isoDay(d), 'base': 'USD', 'quote': q['quotes'], 'rate': 1.25},
    ];
  }

  Future<void> sync(FiatCode fiat) {
    store.select(fiat);
    return store.synchronize(() => true);
  }
}

DioException statusError(int code, {String? retryAfter}) {
  final options = RequestOptions();
  return DioException.badResponse(
    statusCode: code,
    requestOptions: options,
    response: Response<Object>(
      requestOptions: options,
      statusCode: code,
      headers: Headers.fromMap({
        if (retryAfter != null) 'retry-after': [retryAfter],
      }),
    ),
  );
}

class FixedPriceHistory extends PriceHistoryQuotes {
  FixedPriceHistory(this.quote, {int? today}) : today = today ?? utcDay(DateTime.utc(2026, 12, 7));
  HistoricalClose quote;
  @override
  final int today;
  final reads = <(FiatCode, int)>[];
  @override
  HistoricalClose closeOn(FiatCode fiat, int day) {
    reads.add((fiat, day));
    return day >= today ? const HistoricalClose(CloseStatus.awaitingClose) : quote;
  }

  void publish(HistoricalClose next) {
    quote = next;
    notifyListeners();
  }
}
