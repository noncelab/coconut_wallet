import 'dart:async';

import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/premium/iap_entitlement_service.dart';
import 'package:flutter/foundation.dart';

bool yubikeySubscriptionOk(EntitlementService? premium) =>
    NetworkType.currentNetworkType == NetworkType.regtest || premium?.state.value.isActive == true;

enum YubikeyOwnershipCheck { checking, confirmed, unavailable }

/// Keeps YubiKey notices on the last settled lookup without changing the store's public state.
class YubikeySubscription extends ChangeNotifier {
  YubikeySubscription(this.entitlement) : _display = entitlement.state.value {
    final source = entitlement;
    if (source is StoreOwnershipObservationSource) {
      final observation = _observation = (source as StoreOwnershipObservationSource).observeStoreOwnership();
      _display = observation.storeState();
      _lastConfirmedExpiry = observation.lastConfirmedStatus == PremiumStatus.expired;
      _starts = observation.starts.listen((lookup) {
        _follow(observation.pending() ?? lookup);
      });
      followPending();
    } else {
      _lastCheck = YubikeyOwnershipCheck.confirmed;
    }
    _scheduleExpiry();
    _rememberConfirmedExpiry();
    entitlement.state.addListener(_stateChanged);
  }

  final EntitlementService entitlement;
  StoreOwnershipObservation? _observation;
  StreamSubscription<Future<void>>? _starts;
  PremiumState _display;
  Future<void>? _following;
  Timer? _expiryTimer;
  YubikeyOwnershipCheck _lastCheck = YubikeyOwnershipCheck.unavailable;
  bool _lastConfirmedExpiry = false;
  bool _disposed = false;

  Future<void>? get pending => _observation?.pending() ?? _following;
  YubikeyOwnershipCheck get check => pending == null ? _lastCheck : YubikeyOwnershipCheck.checking;

  // Overrides publish active independently of a pending or failed store lookup.
  bool get _forcedActive => entitlement.debugOverride && entitlement.state.value.isActive;

  bool get showsSubscription =>
      NetworkType.currentNetworkType == NetworkType.regtest || _forcedActive || _display.isActive;
  bool get showsExpiry => lastConfirmedExpiry;
  bool get confirmsExpiry =>
      check == YubikeyOwnershipCheck.confirmed &&
      NetworkType.currentNetworkType == NetworkType.mainnet &&
      entitlement.state.value.status == PremiumStatus.expired;
  bool get confirmsRenewal =>
      _forcedActive || (check == YubikeyOwnershipCheck.confirmed && yubikeySubscriptionOk(entitlement));

  /// The score keeps the last confirmed store result while ownership is being checked or is unavailable.
  bool get lastConfirmedExpiry =>
      NetworkType.currentNetworkType == NetworkType.mainnet && !_forcedActive && _lastConfirmedExpiry;

  void _rememberConfirmedExpiry() {
    if (check != YubikeyOwnershipCheck.confirmed) return;
    final store = _observation?.storeState() ?? entitlement.state.value;
    if (store.status == PremiumStatus.expired) {
      _lastConfirmedExpiry = true;
    } else if (store.isActive) {
      _lastConfirmedExpiry = false;
    }
  }

  void _stateChanged() {
    if (_observation == null) _display = entitlement.state.value;
    _scheduleExpiry();
    _rememberConfirmedExpiry();
    notifyListeners();
  }

  void _scheduleExpiry() {
    _expiryTimer?.cancel();
    _expiryTimer = null;
    final expiresAt = _display.expiresAt;
    if (_display.status != PremiumStatus.active ||
        expiresAt == null ||
        NetworkType.currentNetworkType == NetworkType.regtest) {
      return;
    }
    final remaining = expiresAt.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      // This receipt no longer supports showing the renewal entry, even during another lookup.
      _display = const PremiumState(PremiumStatus.verifying);
      return;
    }
    _expiryTimer = Timer(remaining, () {
      _scheduleExpiry();
      notifyListeners();
    });
  }

  Future<void>? followPending() {
    final lookup = pending;
    return lookup == null ? null : _follow(lookup);
  }

  Future<void> refresh() => _follow(Future<void>.sync(_observation?.refresh ?? entitlement.restore));

  Future<void> _follow(Future<void> lookup) {
    if (_disposed || identical(_following, lookup)) return lookup;
    _following = lookup;
    unawaited(
      lookup.then<void>(
        (_) => _settle(lookup, confirmed: true),
        onError: (Object _, StackTrace _) => _settle(lookup, confirmed: false),
      ),
    );
    notifyListeners();
    return lookup;
  }

  void _settle(Future<void> lookup, {required bool confirmed}) {
    if (_disposed || !identical(_following, lookup)) return;
    final latest = _observation?.pending();
    if (latest != null && !identical(latest, lookup)) {
      _follow(latest);
      return;
    }
    _following = null;
    _lastCheck = confirmed ? YubikeyOwnershipCheck.confirmed : YubikeyOwnershipCheck.unavailable;
    if (confirmed) {
      _display = _observation?.storeState() ?? entitlement.state.value;
    } else if (_display.status != PremiumStatus.expired) {
      _display = const PremiumState(PremiumStatus.verifying);
    }
    _scheduleExpiry();
    _rememberConfirmedExpiry();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _expiryTimer?.cancel();
    entitlement.state.removeListener(_stateChanged);
    unawaited(_starts?.cancel());
    super.dispose();
  }
}
