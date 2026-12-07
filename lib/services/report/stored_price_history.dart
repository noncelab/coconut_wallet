import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/services/price_history/cached_price_history.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/price_history/price_history_files.dart';

/// 이 기기에 이미 저장된 과거 시세 파일을 읽어 메모리에 올린다. 받지도 쓰지도 않는다.
/// 메인넷에서 정기 동기화로 저장한 종가는 무료 CSV에도 쓰인다.
/// 종가를 고르는 규칙은 거래 상세와 같은 [CachedPriceHistory]가 맡는다.
Future<PriceHistoryQuotes> readStoredPriceHistory(
  FiatCode fiat, {
  PriceHistoryFiles? files,
  DateTime Function() now = DateTime.now,
}) async {
  final reader = files ?? PriceHistoryFiles();
  final cache = CachedPriceHistory(now)..select(fiat);
  for (final series in seriesFor(fiat)) {
    final data = await reader.read(series);
    if (data != null) cache.replace(series, data);
  }
  return cache;
}
