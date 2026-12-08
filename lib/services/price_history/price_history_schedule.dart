import 'dart:async';

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/price_history/price_history_store.dart';
import 'package:flutter/widgets.dart';

class PriceHistorySchedule with WidgetsBindingObserver {
  PriceHistorySchedule(
    this._preferences,
    this._entitlement, {
    required bool mainnet,
    PriceHistoryStore? store,
    DateTime Function()? now,
  }) : _mainnet = mainnet,
       _store = store ?? PriceHistoryStore(now: now),
       _now = now ?? DateTime.now {
    final binding = WidgetsBinding.instance;
    _foreground = binding.lifecycleState == null || binding.lifecycleState == AppLifecycleState.resumed;
    _fiat = _preferences.selectedFiat;
    _wasActive = _active;
    _preferences.addListener(_onPreference);
    _entitlement.state.addListener(_onEntitlement);
    binding.addObserver(this);
    _scheduled();
  }

  final PreferenceProvider _preferences;
  final EntitlementService _entitlement;
  final PriceHistoryStore _store;
  final bool _mainnet;
  final DateTime Function() _now;
  late FiatCode _fiat;
  late bool _foreground;
  late bool _wasActive;
  bool _waitingForVerification = false;
  Timer? _midnight;

  bool get _active => _entitlement.showsPremium && _entitlement.state.value.isActive;
  bool get _allowed => _active && _mainnet && _foreground;

  PriceHistoryQuotes get quotes => _store.quotes;

  void _scheduled() {
    _waitingForVerification = _foreground && _mainnet && _entitlement.state.value.status == PremiumStatus.verifying;
    _store.select(_active ? _fiat : null);
    if (_allowed) unawaited(_store.synchronize(() => _allowed));
    _armMidnight();
  }

  void _armMidnight() {
    _midnight?.cancel();
    if (!_foreground || !_mainnet || !_active) return;
    final now = _now().toUtc();
    _midnight = Timer(DateTime.utc(now.year, now.month, now.day + 1).difference(now), _scheduled);
  }

  void _onEntitlement() {
    if (_wasActive && _foreground && _mainnet && _entitlement.state.value.status == PremiumStatus.verifying) {
      _waitingForVerification = true;
    }
    _wasActive = _active;
    _store.select(_active ? _fiat : null);
    if (_waitingForVerification && _entitlement.state.value.status != PremiumStatus.verifying) {
      _scheduled();
    } else {
      _armMidnight();
    }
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
      _waitingForVerification = false;
      _store.cancelSync();
    }
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _preferences.removeListener(_onPreference);
    _entitlement.state.removeListener(_onEntitlement);
    _midnight?.cancel();
    _store.dispose();
  }
}
