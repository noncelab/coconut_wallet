import 'dart:async';

import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_subscription.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

enum YubikeyExpiryBanner {
  expired(SharedPrefKeys.kYubikeyExpirySeen, SecureStorageKeys.yubikeyExpiryInvalidated),
  renewal(SharedPrefKeys.kYubikeyRenewalSeen, SecureStorageKeys.yubikeyRenewalInvalidated);

  const YubikeyExpiryBanner(this.seenKey, this.invalidationKey);

  final String seenKey;
  final String invalidationKey;
}

const _firstRetryDelay = Duration(milliseconds: 250);
const _maxRetryDelay = Duration(seconds: 8);

class _NoticeRecord {
  _NoticeRecord(this.seen);

  bool seen;
  bool loaded = false;
  bool clearing = false;
  bool acknowledging = false;
  Future<bool>? invalidationWrite;
  ({int generation, bool Function() isVisible})? visibility;
  Future<void> tail = Future.value();
  Future<void>? queued;
  Completer<void>? readStop;
  Timer? retry;
  Duration retryDelay = _firstRetryDelay;

  void stopReading() {
    final stop = readStop;
    if (stop != null && !stop.isCompleted) stop.complete();
  }

  void cancelRetry() {
    retry?.cancel();
    retry = null;
    retryDelay = _firstRetryDelay;
  }
}

/// Notices observe confirmed lock snapshots and reconcile the acknowledgement records in storage order.
class YubikeyExpiryNotice extends ChangeNotifier with WidgetsBindingObserver {
  YubikeyExpiryNotice({
    required ValueListenable<YubikeyLockSnapshot> snapshot,
    required YubikeySubscription subscription,
  }) : _snapshot = snapshot,
       _subscription = subscription {
    if (!_mainnet) return;
    for (final kind in YubikeyExpiryBanner.values) {
      _records[kind] = _NoticeRecord(_prefs.sharedPrefs.get(kind.seenKey) == true);
    }
    WidgetsBinding.instance.addObserver(this);
    _listenables.addListener(_observe);
    _observe();
  }

  final ValueListenable<YubikeyLockSnapshot> _snapshot;
  final YubikeySubscription _subscription;
  final _prefs = SharedPrefsRepository();
  final _secureStorage = SecureStorageRepository();
  final _mainnet = NetworkType.currentNetworkType == NetworkType.mainnet;
  late final _listenables = Listenable.merge([_snapshot, _subscription]);
  final _records = <YubikeyExpiryBanner, _NoticeRecord>{};
  YubikeyExpiryBanner? _banner;
  YubikeyExpiryBanner? _publishedBanner;
  bool _publishedDot = false;
  bool? _wasPaused;
  bool _disposed = false;
  int _generation = 0;

  YubikeyExpiryBanner? get banner => _banner;
  bool get showDot => _banner != null && !_records[_banner]!.seen;

  bool get _enrolled => !_snapshot.value.unreadable && _snapshot.value.state?.enabledIntent == true;

  void _observe() {
    final snapshot = _snapshot.value;
    final state = snapshot.unreadable ? null : snapshot.state;
    final previous = _banner;
    _banner = switch (state) {
      _ when state?.isEnabled == true && _subscription.showsExpiry => YubikeyExpiryBanner.expired,
      _ when state?.pausedForExpiry == true && _subscription.showsSubscription => YubikeyExpiryBanner.renewal,
      _ => null,
    };
    if (previous != _banner) {
      _generation++;
      _records[previous]?.visibility = null;
    }

    if (state != null) {
      if (!state.enabledIntent) {
        for (final kind in YubikeyExpiryBanner.values) {
          _invalidate(kind);
        }
      } else {
        if (_subscription.confirmsRenewal) {
          _invalidate(YubikeyExpiryBanner.expired);
        }
        if (state.pausedForExpiry && (_subscription.confirmsExpiry || _wasPaused == false)) {
          _invalidate(YubikeyExpiryBanner.renewal);
        }
      }
      _wasPaused = state.pausedForExpiry;
    }
    _publish();
    for (final entry in _records.entries) {
      if (!_enrolled) entry.value.stopReading();
      unawaited(_reconcile(entry.key, entry.value));
    }
  }

  void _publish() {
    if (_disposed || (_publishedBanner == _banner && _publishedDot == showDot)) return;
    _publishedBanner = _banner;
    _publishedDot = showDot;
    notifyListeners();
  }

  /// Keep the visibility request while storage is unavailable and check the route and paint bounds before writing.
  Future<void> markVisible(YubikeyExpiryBanner kind, bool Function() isVisible) {
    if (_disposed || kind != _banner) return Future.value();
    final record = _records[kind]!;
    if (record.loaded && record.seen && !record.clearing) return Future.value();
    record.visibility = (generation: _generation, isVisible: isVisible);
    return _reconcile(kind, record);
  }

  void _invalidate(YubikeyExpiryBanner kind) {
    final record = _records[kind]!;
    if (record.clearing || (!record.seen && !record.acknowledging)) return;
    record.seen = false;
    record.clearing = true;
    // An older acknowledgement may already be on disk even if its reply is still pending.
    if (_enrolled) record.invalidationWrite = _persistInvalidation(kind);
  }

  Future<bool> _persistInvalidation(YubikeyExpiryBanner kind) async {
    try {
      await _secureStorage.write(key: kind.invalidationKey, value: 'unseen');
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _reconcile(YubikeyExpiryBanner kind, _NoticeRecord record) {
    if (record.queued case final queued?) return queued;
    final queued = record.tail.then((_) async {
      record.queued = null;
      final settled = await _reconcileRecord(kind, record);
      _publish();
      if (settled) {
        record.cancelRetry();
      } else if (!_disposed && record.retry == null) {
        final lifecycle = WidgetsBinding.instance.lifecycleState;
        if (lifecycle == null || lifecycle == AppLifecycleState.resumed) {
          record.retry = Timer(record.retryDelay, () {
            record.retry = null;
            if (record.retryDelay < _maxRetryDelay) record.retryDelay *= 2;
            unawaited(_reconcile(kind, record));
          });
        }
      }
    });
    return record.tail = record.queued = queued;
  }

  Future<void> _loadRecord(YubikeyExpiryBanner kind, _NoticeRecord record) async {
    final stop = record.readStop = Completer<void>();
    try {
      final invalidated = await Future.any<bool?>([
        _secureStorage.read(key: kind.invalidationKey).then((value) => value != null),
        stop.future.then((_) => null),
      ]);
      // Resume may supersede the read as its response arrives. Only the current read can change the record.
      if (invalidated == null || stop.isCompleted) return;
      record.loaded = true;
      if (invalidated) {
        record.seen = false;
        record.clearing = true;
        record.invalidationWrite ??= Future.value(true);
      }
    } catch (_) {
      // Keep the cached visibility and do not acknowledge an unreadable record.
    } finally {
      record.readStop = null;
    }
  }

  Future<bool> _reconcileRecord(YubikeyExpiryBanner kind, _NoticeRecord record) async {
    if (_disposed && !record.clearing) return true;
    if (!record.loaded && _enrolled) await _loadRecord(kind, record);

    if (record.clearing) {
      if (_enrolled) record.invalidationWrite ??= _persistInvalidation(kind);
      final invalidation = record.invalidationWrite;
      if (invalidation != null && !await invalidation) record.invalidationWrite = null;
      if (!await _eraseSeen(kind.seenKey)) return false;
      try {
        await _secureStorage.delete(key: kind.invalidationKey);
      } catch (_) {
        return false;
      }
      record.invalidationWrite = null;
      record.loaded = true;
      record.clearing = false;
    }

    if (!record.loaded) return !_enrolled;
    final visibility = record.visibility;
    if (_disposed ||
        record.seen ||
        kind != _banner ||
        visibility == null ||
        visibility.generation != _generation ||
        !visibility.isVisible()) {
      return true;
    }

    record.acknowledging = true;
    try {
      await _prefs.persistBool(kind.seenKey, true);
      if (!record.clearing) record.seen = true;
      return !record.clearing;
    } catch (_) {
      return false;
    } finally {
      record.acknowledging = false;
    }
  }

  Future<bool> _eraseSeen(String key) async {
    try {
      if (await _prefs.sharedPrefs.remove(key)) return true;
    } catch (_) {
      // A failed removal can still be settled by writing the unseen value.
    }
    try {
      await _prefs.persistBool(key, false);
      return true;
    } catch (_) {
      try {
        await _prefs.sharedPrefs.reload();
        return _prefs.sharedPrefs.get(key) != true;
      } catch (_) {
        return false;
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    for (final entry in _records.entries) {
      final record = entry.value;
      if (state == AppLifecycleState.resumed) {
        record.stopReading();
        unawaited(_reconcile(entry.key, record));
      } else {
        record.cancelRetry();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final record in _records.values) {
      record.stopReading();
      record.cancelRetry();
    }
    if (_mainnet) {
      WidgetsBinding.instance.removeObserver(this);
      _listenables.removeListener(_observe);
    }
    super.dispose();
  }
}
