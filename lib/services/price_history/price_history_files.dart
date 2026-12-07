import 'dart:convert';
import 'dart:io';

import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:path_provider/path_provider.dart';

class PriceHistoryFiles {
  PriceHistoryFiles({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;
  static final _pending = <String, Future<void>>{};

  Future<T> _withFile<T>(HistorySeries series, Future<T> Function(File) operation) async {
    final root = await _directory();
    final file = File('${root.path}/price_history/v1/${series.source.name}/${series.fiat.code}.json');
    final key = '${root.path}/price_history/v1/${series.fiat.code}';
    final result = (_pending[key] ?? Future<void>.value()).then((_) => operation(file));
    final tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _pending[key] = tail;
    try {
      return await result;
    } finally {
      if (identical(_pending[key], tail)) _pending.remove(key);
    }
  }

  Future<DailySeries?> read(HistorySeries series) => _withFile(series, (file) async {
    if (!await file.exists()) return null;
    try {
      final json = jsonDecode(utf8.decode(await file.readAsBytes()));
      if (json is! Map || json['v'] != 1 || json['source'] != series.source.name || json['fiat'] != series.fiat.code) {
        throw const FormatException('Unknown price history file');
      }
      final rawRanges = json['ranges'], rows = json['values'];
      if (rawRanges is! List || rawRanges.isEmpty || rows is! Map || rows.isEmpty) {
        throw const FormatException('Invalid coverage');
      }
      final ranges = <DayRange>[];
      for (final pair in rawRanges) {
        if (pair is! List || pair.length != 2 || pair[0] is! int || pair[1] is! int) {
          throw const FormatException('Invalid range');
        }
        final first = pair[0] as int, last = pair[1] as int;
        if (first < series.firstDay || first > last || (ranges.isNotEmpty && first <= ranges.last.last)) {
          throw const FormatException('Invalid range bounds');
        }
        ranges.add((first: first, last: last));
      }
      final values = <int, double>{};
      for (final entry in rows.entries) {
        final day = int.tryParse(entry.key as String);
        var price = entry.value;
        if (series.source == HistorySource.fx) {
          if (price is! Map || price['referenceDay'] != day) throw const FormatException('Invalid FX reference day');
          price = price['rate'];
        }
        if (day == null ||
            !ranges.any((r) => r.first <= day && day <= r.last) ||
            price is! num ||
            !price.isFinite ||
            price <= 0) {
          throw const FormatException('Invalid price');
        }
        values[day] = price.toDouble();
      }
      return DailySeries.fromRanges(ranges, values);
    } on FormatException {
      await file.delete();
      return null;
    }
  });

  Future<void> write(HistorySeries series, DailySeries data, bool Function() isCurrent) => _withFile(series, (
    file,
  ) async {
    if (data.values.isEmpty || !isCurrent()) return;
    final json = {
      'v': 1,
      'source': series.source.name,
      'fiat': series.fiat.code,
      'ranges': [
        for (final range in data.ranges) [range.first, range.last],
      ],
      'values': {
        for (final row in data.values.entries)
          '${row.key}': series.source == HistorySource.fx ? {'referenceDay': row.key, 'rate': row.value} : row.value,
      },
    };
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    try {
      await temp.writeAsString(jsonEncode(json), flush: true);
      // No await between the final entitlement/currency check and atomic replacement.
      if (isCurrent()) temp.renameSync(file.path);
    } finally {
      if (temp.existsSync()) temp.deleteSync();
    }
  });
}
