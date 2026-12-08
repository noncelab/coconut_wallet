import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:decimal/decimal.dart';

/// In-memory market data. This object has no transport, filesystem, or reference to the scheduler.
class CachedPriceHistory extends PriceHistoryQuotes {
  CachedPriceHistory(this._now);
  final DateTime Function() _now;
  final _data = <HistorySeries, DailySeries>{};
  final _awaiting = <HistorySeries, int>{};
  final _fxChecked = <HistorySeries, int>{};
  FiatCode? _selected;
  FiatCode? get selected => _selected;
  @override
  int get today => utcDay(_now());

  DailySeries? series(HistorySeries key) => _data[key];

  void select(FiatCode? fiat) {
    _selected = fiat;
    _data.clear();
    _awaiting.clear();
    _fxChecked.clear();
    notifyListeners();
  }

  void replace(HistorySeries series, DailySeries data) {
    _data[series] = data;
    notifyListeners();
  }

  void noteUnpublished(HistorySeries series, int day) {
    if (series.source == HistorySource.fx) {
      _fxChecked[series] = day;
    } else {
      _awaiting[series] = day;
    }
    notifyListeners();
  }

  void dayChanged() => notifyListeners();

  @override
  HistoricalClose closeOn(FiatCode fiat, int day) {
    if (day >= today) return const HistoricalClose(CloseStatus.awaitingClose);
    final converted = usesFx(fiat, day);
    final btc = converted ? usdHistory : seriesFor(fiat).first;
    if (day < btc.firstDay) return const HistoricalClose(CloseStatus.noRecord);
    if (fiat != _selected) return const HistoricalClose(CloseStatus.unavailable);
    final candles = _data[btc];
    final close = candles?.values[day];
    if (close == null) {
      if (_awaiting[btc] == day && day == today - 1) return const HistoricalClose(CloseStatus.awaitingClose);
      return HistoricalClose(candles?.covers(day) == true ? CloseStatus.noRecord : CloseStatus.unavailable);
    }
    if (!converted) return HistoricalClose(CloseStatus.available, price: close);
    final fx = (source: HistorySource.fx, fiat: fiat);
    final rates = _data[fx];
    if (rates == null || (!rates.covers(day) && !(day > rates.last && day <= (_fxChecked[fx] ?? 0)))) {
      return const HistoricalClose(CloseStatus.unavailable);
    }
    for (var basis = day; basis >= day - 7; basis--) {
      final rate = rates.values[basis];
      if (rate != null) {
        final price = (Decimal.parse(close.toString()) * Decimal.parse(rate.toString())).toDouble();
        if (!price.isFinite || price <= 0) return const HistoricalClose(CloseStatus.unavailable);
        return HistoricalClose(CloseStatus.available, price: price, fxReferenceDay: basis);
      }
    }
    return const HistoricalClose(CloseStatus.noRecord);
  }
}
