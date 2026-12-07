import 'dart:async';

import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_pin_authentication.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_route_attempt.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_subscription.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

enum _PauseStop { renewed, unconfirmed }

enum _StoreAnswer { returned, failed, interrupted }

/// One pause attempt, whether the user verifies with a key or a recovery code.
class YubikeyExpiryPause {
  YubikeyExpiryPause(this._subscription, this._attempt, {this.onChecking}) {
    _subscription.addListener(_checkRenewal);
  }

  static const _storeCheckLimit = Duration(seconds: 10);
  final YubikeySubscription _subscription;
  final YubikeyRouteAttempt _attempt;
  final ValueChanged<bool>? onChecking;
  final _stopped = Completer<void>();
  _PauseStop? _reason;
  bool _saving = false;
  Future<bool>? _biometrics;
  Future<void>? _afterBiometricResult;

  String? get stopMessage => switch (_reason) {
    _PauseStop.renewed => t.yubikey_lock.expiry.pause_renewed,
    _PauseStop.unconfirmed => t.yubikey_lock.expiry.pause_unconfirmed,
    null => null,
  };

  Future<T?> untilStopped<T>(Future<T> action) async {
    final result = await Future.any<T?>([action, _stopped.future.then((_) => null)]);
    await _afterBiometricResult;
    return result;
  }

  Future<bool> authenticateLocal(BuildContext context, YubikeyLocalStep step) async {
    final auth = context.read<AuthProvider>();
    if (await auth.readYubikeyPin() != YubikeyPinAccess.ready || !context.mounted || !step.isCurrent()) return false;
    final result = _biometrics = auth.isBiometricsAuthValid();
    try {
      final passed = await result;
      if (!context.mounted || !step.isCurrent()) return false;
      if (passed) return true;
    } finally {
      _biometrics = null;
    }
    if (!context.mounted) return false;
    return confirmYubikeyPausePin(context, step, _attempt);
  }

  Future<void> _waitForBiometricResult(Future<bool> biometrics) async {
    await biometrics.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.inactive) return;

    // The OS can return the biometric result just before restoring focus to the app.
    final focusReturned = Completer<void>();
    final lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (!focusReturned.isCompleted && state != AppLifecycleState.inactive) focusReturned.complete();
      },
    );
    try {
      await focusReturned.future;
    } finally {
      lifecycle.dispose();
    }
  }

  void _checkRenewal() {
    if (!_saving && _subscription.confirmsRenewal) _stop(_PauseStop.renewed);
  }

  void _stop(_PauseStop reason) {
    if (_stopped.isCompleted || !_attempt.isCurrent()) return;
    _reason = reason;
    final biometrics = _biometrics;
    if (biometrics != null) _afterBiometricResult = _waitForBiometricResult(biometrics);
    _attempt.cancel();
    _stopped.complete();
  }

  bool _requireConfirmedExpiry() {
    if (_subscription.confirmsExpiry) return true;
    _stop(_subscription.confirmsRenewal ? _PauseStop.renewed : _PauseStop.unconfirmed);
    return false;
  }

  Future<bool> _checkStore() async {
    final existing = _subscription.followPending();
    if (existing == null && _subscription.check == YubikeyOwnershipCheck.confirmed) {
      return _requireConfirmedExpiry();
    }

    final deadline = Completer<_StoreAnswer>();
    final timer = Timer(_storeCheckLimit, () => deadline.complete(_StoreAnswer.interrupted));
    final interrupted = Future.any([deadline.future, _attempt.cancelled.then((_) => _StoreAnswer.interrupted)]);
    onChecking?.call(true);
    try {
      var pending = existing ?? _subscription.refresh();
      while (true) {
        final answer = await Future.any([
          pending.then((_) => _StoreAnswer.returned, onError: (Object _, StackTrace _) => _StoreAnswer.failed),
          interrupted,
        ]);
        if (!_attempt.isCurrent()) return false;
        if (deadline.isCompleted || answer == _StoreAnswer.interrupted) {
          _stop(_PauseStop.unconfirmed);
          return false;
        }
        final latest = _subscription.followPending();
        if (latest == null || identical(latest, pending)) {
          if (answer == _StoreAnswer.returned) return _requireConfirmedExpiry();
          _stop(_PauseStop.unconfirmed);
          return false;
        }
        pending = latest;
      }
    } finally {
      timer.cancel();
      onChecking?.call(false);
    }
  }

  Future<bool> confirm(YubikeyLockService lock, YubikeyLockConfirmation confirmation) => lock.pauseForExpiry(
    confirmation,
    isStillExpired: _requireConfirmedExpiry,
    expiryCheck: (mayAuthenticate: () => !_stopped.isCompleted, confirm: _checkStore),
    onSaving: () => _saving = true,
  );

  void dispose() => _subscription.removeListener(_checkRenewal);
}
