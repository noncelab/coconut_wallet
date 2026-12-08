import 'dart:async';

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/price_history/price_history_store.dart';
import 'package:flutter/widgets.dart';

class PriceHistorySchedule with WidgetsBindingObserver {
  PriceHistorySchedule(this._preferences, {required bool mainnet, PriceHistoryStore? store, DateTime Function()? now})
    : _mainnet = mainnet,
      _store = store ?? PriceHistoryStore(now: now),
      _now = now ?? DateTime.now {
    final binding = WidgetsBinding.instance;
    _foreground = binding.lifecycleState == null || binding.lifecycleState == AppLifecycleState.resumed;
    _fiat = _preferences.selectedFiat;
    _preferences.addListener(_onPreference);
    binding.addObserver(this);
    _scheduled();
  }

  final PreferenceProvider _preferences;
  final PriceHistoryStore _store;
  final bool _mainnet;
  final DateTime Function() _now;
  late FiatCode _fiat;
  late bool _foreground;
  Timer? _midnight;

  PriceHistoryQuotes get quotes => _store.quotes;

  void _scheduled() {
    if (!_mainnet) return;
    _store.select(_fiat);
    if (!_foreground) return;
    unawaited(_store.synchronize(() => _foreground));
    _midnight?.cancel();
    final now = _now().toUtc();
    _midnight = Timer(DateTime.utc(now.year, now.month, now.day + 1).difference(now), _scheduled);
  }

  void _onPreference() {
    final fiat = _preferences.selectedFiat;
    if (_fiat == fiat) return;
    _fiat = fiat;
    _scheduled();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (foreground) {
      _scheduled();
    } else {
      _midnight?.cancel();
      _store.cancelSync();
    }
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _preferences.removeListener(_onPreference);
    _midnight?.cancel();
    _store.dispose();
  }
}
