import 'dart:math' as math;

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/price_history/price_history_api.dart';
import 'package:coconut_wallet/services/price_history/price_history_files.dart';
import 'package:coconut_wallet/services/price_history/cached_price_history.dart';
import 'package:dio/dio.dart';

class PriceHistoryStore {
  PriceHistoryStore({PriceHistoryApi? api, PriceHistoryFiles? files, DateTime Function()? now})
    : _api = api ?? PriceHistoryApi(now: now),
      _files = files ?? PriceHistoryFiles(),
      _cache = CachedPriceHistory(now ?? DateTime.now);

  final PriceHistoryApi _api;
  final PriceHistoryFiles _files;
  final CachedPriceHistory _cache;
  PriceHistoryQuotes get quotes => _cache;
  final _readFailed = <HistorySeries>{};
  CancelToken? _selection;
  CancelToken? _request;
  Future<void>? _loading;
  Future<void>? _inFlight;
  int? _requestDay;

  /// Entitlement changes can warm the local view, but cannot start HTTP.
  void select(FiatCode? fiat) {
    if (_cache.selected == fiat) return;
    _selection?.cancel();
    _request?.cancel();
    _inFlight = null;
    _cache.select(fiat);
    _readFailed.clear();
    final token = _selection = CancelToken();
    _loading = fiat == null ? null : _load(seriesFor(fiat), token);
  }

  Future<void> _load(Iterable<HistorySeries> seriesList, CancelToken token) async {
    for (final series in seriesList) {
      if (token.isCancelled) return;
      try {
        final data = await _files.read(series);
        if (token.isCancelled) return;
        _readFailed.remove(series);
        if (data != null) _cache.replace(series, data);
      } on Exception {
        if (!token.isCancelled) _readFailed.add(series);
      }
    }
  }

  void cancelSync() {
    _request?.cancel();
    _inFlight = null;
  }

  /// Called exclusively for a scheduled start/foreground, UTC rollover, or currency change.
  Future<void> synchronize(bool Function() isAllowed) {
    final fiat = _cache.selected, day = _cache.today;
    if (fiat == null || !isAllowed()) return Future.value();
    if (_inFlight != null && _requestDay == day) return _inFlight!;
    _request?.cancel();
    final token = _request = CancelToken();
    if (_requestDay != day) _cache.dayChanged();
    _requestDay = day;
    return _inFlight = _synchronize(fiat, day, token, isAllowed).whenComplete(() {
      if (identical(_request, token)) _inFlight = null;
    });
  }

  Future<void> _synchronize(FiatCode fiat, int today, CancelToken token, bool Function() isAllowed) async {
    bool current() => !token.isCancelled && isAllowed();
    final retryReads = _readFailed.toList();
    await _loading;
    if (!current()) return;
    if (retryReads.isNotEmpty) await _load(retryReads, token);
    for (final series in seriesFor(fiat)) {
      if (!current()) return;
      if (_readFailed.contains(series)) continue;
      try {
        final cached = _cache.series(series);
        final gaps =
            cached?.missing(series.firstDay, today).toList().reversed ?? [(first: series.firstDay, last: today - 1)];
        for (final gap in gaps) {
          if (!current()) return;
          await _extend(series, gap.first, gap.last + 1, today, token, current);
        }
      } on Exception {
        // Keep successful pages. Only the next scheduled event may retry.
      }
    }
  }

  Future<void> _extend(
    HistorySeries series,
    int from,
    int end,
    int today,
    CancelToken token,
    bool Function() current,
  ) async {
    await for (final page in _api.pages(series, from, end, today, token)) {
      if (!current()) return;
      final previous = _cache.series(series);
      final isFx = series.source == HistorySource.fx;
      if (page.values.isEmpty) {
        if (previous != null && page.first == previous.last + 1) {
          if (isFx || page.last == today - 1) _cache.noteUnpublished(series, page.last);
        }
        return;
      }
      var last = page.last;
      if (!isFx && last == today - 1 && !page.values.containsKey(last)) {
        _cache.noteUnpublished(series, last);
        last = page.values.keys.reduce(math.max);
      }
      final accepted = DailySeries(page.first, last, page.values);
      final merged = previous?.merge(accepted) ?? accepted;
      await _files.write(series, merged, current);
      if (!current()) return;
      _cache.replace(series, merged);
    }
  }

  void dispose() {
    _selection?.cancel();
    _request?.cancel();
    _cache.dispose();
  }
}
