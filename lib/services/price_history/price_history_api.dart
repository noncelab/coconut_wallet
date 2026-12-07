import 'dart:io';
import 'dart:math' as math;

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PriceHistoryApi {
  PriceHistoryApi({
    Dio? dio,
    DateTime Function()? now,
    Future<void> Function(Duration)? wait,
    Future<SharedPreferences?> Function()? retryStorage,
  }) : _dio =
           dio ??
           Dio(BaseOptions(connectTimeout: const Duration(seconds: 5), receiveTimeout: const Duration(seconds: 30))),
       _now = now ?? DateTime.now,
       _wait = wait ?? Future<void>.delayed,
       _retryStorage = retryStorage ?? SharedPreferences.getInstance;

  final Dio _dio;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _wait;
  final Future<SharedPreferences?> Function() _retryStorage;
  final _nextRequest = <String, DateTime>{};
  static const _maxRetryAfter = Duration(days: 1);
  final _retryAfter = <String, int>{};

  /// [from, until) is either the public market history or its unfinished suffix/prefix.
  /// Only the app scheduler supplies these bounds.
  Stream<DailySeries> pages(HistorySeries series, int from, int until, int today, CancelToken cancel) async* {
    if (from >= until) return;
    final fiat = series.fiat.code;
    switch (series.source) {
      case HistorySource.upbit:
        for (var end = until; end > from;) {
          final start = math.max(from, end - 200);
          final uri = Uri.https('api.upbit.com', '/v1/candles/days', {
            'market': 'KRW-BTC',
            'count': '${end - start}',
            'to': '${isoDay(end)}T00:00:00Z',
          });
          yield await _page(series, uri, start, end, today, cancel, spacing: const Duration(milliseconds: 115));
          end = start;
        }
      case HistorySource.binance:
        for (var start = from; start < until;) {
          final end = math.min(start + 1000, until);
          final uri = Uri.https('data-api.binance.vision', '/api/v3/klines', {
            'symbol': series.fiat == FiatCode.USD ? 'BTCUSDT' : 'BTCEUR',
            'interval': '1d',
            'startTime': '${start * dayMillis}',
            'endTime': '${end * dayMillis - 1}',
            'limit': '1000',
          });
          yield await _page(series, uri, start, end, today, cancel);
          start = end;
        }
      case HistorySource.bitflyer:
        // A dated archive ends inclusively on Jan 1 and starts on Jan 2 of the year before.
        // The home chart uses today’s midnight for the current, unfinished archive.
        for (var end = until; end > from;) {
          final last = dayStart(end - 1);
          final jan1 = utcDay(DateTime.utc(last.year));
          final archiveEnd = end - 1 == jan1 ? jan1 : utcDay(DateTime.utc(last.year + 1));
          final start = math.max(from, utcDay(DateTime.utc(dayStart(archiveEnd).year - 1)) + 1);
          final uri = Uri.https('lightchart.bitflyer.com', '/api/ohlc', {
            'symbol': 'BTC_JPY',
            'period': 'd',
            'before': '${math.min(archiveEnd, today) * dayMillis}',
            'type': 'full',
            'grouping': '1',
          });
          yield await _page(series, uri, start, end, today, cancel, spacing: const Duration(seconds: 1));
          end = start;
        }
      case HistorySource.fx:
        final uri = Uri.https('api.frankfurter.dev', '/v2/rates', {
          'base': 'USD',
          'quotes': fiat,
          'from': isoDay(from),
          'to': isoDay(until - 1),
        });
        yield await _page(series, uri, from, until, today, cancel);
    }
  }

  Future<DailySeries> _page(
    HistorySeries series,
    Uri uri,
    int first,
    int end,
    int today,
    CancelToken cancel, {
    Duration spacing = Duration.zero,
  }) async {
    final cooldownKey = 'price_history_retry_after_${uri.host}';
    final prefs = await _retryStorage();
    final hold = _retryAfter[uri.host] ?? prefs?.getInt(cooldownKey);
    final now = _now().millisecondsSinceEpoch;
    if (hold != null && hold > now) {
      if (hold <= now + _maxRetryAfter.inMilliseconds) throw const HttpException('Price source rate limit');
      _retryAfter.remove(uri.host);
      await prefs?.remove(cooldownKey);
    }
    final wait = _nextRequest[uri.host]?.difference(_now());
    if (wait != null && wait > Duration.zero) await _wait(wait);
    if (cancel.isCancelled) throw cancel.cancelError!;
    try {
      final response = await _dio.getUri<Object?>(uri, cancelToken: cancel);
      final data = response.data;
      if (data is! List) throw const FormatException('Invalid price history response');
      final values = parseDailyPrices(series, data, first: first, end: end, today: today);
      if (values.isEmpty && data.isNotEmpty) {
        // A BTC page can contain older candles or today's open candle only.
        // Malformed rows cannot establish that a closing price is still awaiting publication.
        if (series.source == HistorySource.fx ||
            parseDailyPrices(series, data, first: series.firstDay, end: today + 1, today: today + 1).isEmpty) {
          throw const FormatException('Invalid observations');
        }
      }
      return DailySeries(first, end - 1, values);
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == 418 || status == 429) {
        final raw = error.response?.headers.value('retry-after')?.trim();
        final until = _retryAt(raw, _now()).millisecondsSinceEpoch;
        _retryAfter[uri.host] = until;
        await prefs?.setInt(cooldownKey, until);
      }
      rethrow;
    } finally {
      if (spacing > Duration.zero) _nextRequest[uri.host] = _now().add(spacing);
    }
  }

  DateTime _retryAt(String? raw, DateTime now) {
    final limit = now.add(_maxRetryAfter);
    final seconds = BigInt.tryParse(raw ?? '', radix: 10);
    if (seconds != null && !seconds.isNegative) {
      return seconds >= BigInt.from(_maxRetryAfter.inSeconds) ? limit : now.add(Duration(seconds: seconds.toInt()));
    }
    if (raw != null) {
      try {
        final date = HttpDate.parse(raw);
        return date.isAfter(limit) ? limit : date;
      } on HttpException {
        // Fall back when the server does not supply a valid retry date.
      }
    }
    return now.add(const Duration(minutes: 1));
  }
}

Map<int, double> parseDailyPrices(
  HistorySeries series,
  List<dynamic> rows, {
  required int first,
  required int end,
  required int today,
}) {
  final values = <int, double>{};
  for (final row in rows) {
    int? day;
    Object? rawPrice;
    switch (series.source) {
      case HistorySource.upbit:
        if (row is! Map || row['market'] != 'KRW-BTC') continue;
        final stamp = row['candle_date_time_utc'];
        if (stamp is! String || !stamp.endsWith('T00:00:00')) continue;
        day = _parseDate(stamp.substring(0, stamp.length - 9));
        rawPrice = row['trade_price'];
      case HistorySource.binance:
      case HistorySource.bitflyer:
        if (row is! List || row.length < 5) continue;
        final start = row[0];
        if (start is! int || start % dayMillis != 0) continue;
        if (series.source == HistorySource.binance) {
          // On 2018-02-08 Binance closed early. It is still the exchange's daily candle.
          final closed = row.length > 6 ? row[6] : null;
          if (closed is! int || closed < start || closed >= start + dayMillis) continue;
        }
        day = start ~/ dayMillis;
        rawPrice = row[4];
      case HistorySource.fx:
        if (row is! Map || row['base'] != 'USD' || row['quote'] != series.fiat.code) continue;
        day = _parseDate(row['date']);
        rawPrice = row['rate'];
    }
    if (day == null || day < first || day >= end || day >= today) continue;
    final price =
        rawPrice is num
            ? rawPrice.toDouble()
            : (series.source == HistorySource.binance && rawPrice is String ? double.tryParse(rawPrice) : null);
    if (price != null && price.isFinite && price > 0) values.putIfAbsent(day, () => price);
  }
  return values;
}

int? _parseDate(Object? value) {
  if (value is! String || value.length != 10) return null;
  final date = DateTime.tryParse('${value}T00:00:00Z');
  if (date == null || date.toIso8601String().substring(0, 10) != value) return null;
  return utcDay(date);
}
