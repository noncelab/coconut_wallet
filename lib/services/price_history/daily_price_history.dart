import 'dart:math' as math;

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:flutter/foundation.dart';

const dayMillis = Duration.millisecondsPerDay;
int utcDay(DateTime time) => time.toUtc().millisecondsSinceEpoch ~/ dayMillis;
DateTime dayStart(int day) => DateTime.fromMillisecondsSinceEpoch(day * dayMillis, isUtc: true);
String isoDay(int day) => dayStart(day).toIso8601String().substring(0, 10);

enum HistorySource { upbit, binance, bitflyer, fx }

typedef HistorySeries = ({HistorySource source, FiatCode fiat});

const usdHistory = (source: HistorySource.binance, fiat: FiatCode.USD);
const eurHistory = (source: HistorySource.binance, fiat: FiatCode.EUR);

extension HistorySeriesDates on HistorySeries {
  int get firstDay => switch (source) {
    HistorySource.upbit => utcDay(DateTime.utc(2017, 9, 25)),
    HistorySource.bitflyer => utcDay(DateTime.utc(2015, 6, 24)),
    HistorySource.binance when fiat == FiatCode.EUR => utcDay(DateTime.utc(2020, 1, 3)),
    _ => utcDay(DateTime.utc(2017, 8, 17)),
  };
}

List<HistorySeries> seriesFor(FiatCode fiat) => switch (fiat) {
  FiatCode.KRW => [(source: HistorySource.upbit, fiat: fiat)],
  FiatCode.JPY => [(source: HistorySource.bitflyer, fiat: fiat)],
  FiatCode.USD => [usdHistory],
  FiatCode.EUR => [eurHistory, usdHistory, (source: HistorySource.fx, fiat: fiat)],
  _ => [usdHistory, (source: HistorySource.fx, fiat: fiat)],
};

typedef DayRange = ({int first, int last});

/// A download can have a gap between an old cache and the recent pages saved before an interruption.
class DailySeries {
  DailySeries(int first, int last, this.values) : ranges = [(first: first, last: last)];
  DailySeries.fromRanges(this.ranges, this.values);
  final List<DayRange> ranges;
  final Map<int, double> values;
  int get first => ranges.first.first;
  int get last => ranges.last.last;
  bool covers(int day) => ranges.any((range) => range.first <= day && day <= range.last);

  Iterable<DayRange> missing(int from, int until) sync* {
    var cursor = from;
    for (final range in ranges) {
      if (cursor >= until) return;
      if (cursor < range.first) yield (first: cursor, last: math.min(until, range.first) - 1);
      cursor = math.max(cursor, range.last + 1);
    }
    if (cursor < until) yield (first: cursor, last: until - 1);
  }

  DailySeries merge(DailySeries next) {
    final sorted = [...ranges, ...next.ranges]..sort((a, b) => a.first.compareTo(b.first));
    final merged = <DayRange>[];
    for (final range in sorted) {
      if (merged.isEmpty || merged.last.last + 1 < range.first) {
        merged.add(range);
      } else {
        final last = merged.removeLast();
        merged.add((first: last.first, last: math.max(last.last, range.last)));
      }
    }
    return DailySeries.fromRanges(merged, {...values, ...next.values});
  }
}

enum CloseStatus { available, noRecord, unavailable, awaitingClose }

class HistoricalClose {
  final CloseStatus status;
  final double? price;
  final int? fxReferenceDay;
  const HistoricalClose(this.status, {this.price, this.fxReferenceDay});
}

/// The detail screen can only read the selected currency's already loaded history.
abstract class PriceHistoryQuotes extends ChangeNotifier {
  int get today;
  HistoricalClose closeOn(FiatCode fiat, int day);
}

bool usesFx(FiatCode fiat, int day) => !fiat.hasExchangeSource || (fiat == FiatCode.EUR && day < eurHistory.firstDay);
