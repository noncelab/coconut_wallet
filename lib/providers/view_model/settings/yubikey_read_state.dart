import 'package:flutter/foundation.dart';

enum YubikeyReadSource { pin, lock, recovery }

/// Controls wait for the latest read from each source, independent of obsolete reads.
mixin YubikeyReadState on ChangeNotifier {
  final _reads = <YubikeyReadSource, Object>{};

  bool get reading => _reads.isNotEmpty;
  VoidCallback? unlessReading(VoidCallback? action) => reading ? null : action;

  Future<T?> readLatest<T>(YubikeyReadSource source, Future<T> Function(bool Function() isCurrent) read) async {
    final generation = Object();
    final alreadyReading = reading;
    _reads[source] = generation;
    if (!alreadyReading) notifyListeners();
    bool isCurrent() => identical(_reads[source], generation);
    try {
      final result = await read(isCurrent);
      return isCurrent() ? result : null;
    } catch (_) {
      if (isCurrent()) rethrow;
      return null;
    } finally {
      if (isCurrent()) {
        _reads.remove(source);
        notifyListeners();
      }
    }
  }

  void invalidateReads() => _reads.clear();

  @override
  void dispose() {
    invalidateReads();
    super.dispose();
  }
}
