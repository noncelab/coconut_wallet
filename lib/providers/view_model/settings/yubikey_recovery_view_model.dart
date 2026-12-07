import 'dart:async';

import 'package:coconut_wallet/model/security/yubikey_gate_result.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/view_model/settings/yubikey_read_state.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_recovery_code.dart';
import 'package:flutter/foundation.dart';

enum YubikeyRecoveryAction { lostKey, pause }

class YubikeyRecoveryViewModel extends ChangeNotifier with YubikeyReadState {
  YubikeyRecoveryViewModel(this.lock, this.auth, {this.action = YubikeyRecoveryAction.lostKey});

  final YubikeyLockService lock;
  final AuthProvider auth;
  final YubikeyRecoveryAction action;
  YubikeyPinAccess? pin;
  int _failures = 0;
  YubikeyRecoveryFailure? error;
  bool hasRecoveryTarget = false;
  bool _paused = false;
  bool unreadable = false;
  bool submitting = false;
  bool _disposed = false;
  bool _completed = false;
  bool _inForeground = true;
  Timer? _tick;

  ({int failures, Duration wait}) get status => (failures: _failures, wait: lock.recoveryWaitRemaining);
  bool get canEnterCode => hasRecoveryTarget && pin == YubikeyPinAccess.ready && !unreadable;
  bool get canSubmit => canEnterCode && !submitting && !reading && status.wait == Duration.zero;
  bool get completed => _completed;
  bool get canRecommendReinstall => action == YubikeyRecoveryAction.lostKey && hasRecoveryTarget && !_paused;

  Future<void> refresh() async {
    if (_disposed || !_inForeground || _completed || submitting) return;
    await readLatest(YubikeyReadSource.recovery, (isCurrent) async {
      final currentPin = await auth.readYubikeyPin();
      if (!isCurrent()) return;
      var failures = _failures;
      var readFailed = false;
      try {
        if (currentPin == YubikeyPinAccess.ready) {
          failures = (await lock.recoveryStatus()).failures;
        } else {
          await lock.read();
        }
      } on YubikeyStorageException {
        readFailed = true;
      }
      if (!isCurrent()) return;
      final snapshot = lock.snapshot.value;
      pin = currentPin;
      _failures = failures;
      unreadable = readFailed || snapshot.unreadable;
      final state = snapshot.state;
      _paused = !unreadable && state?.pausedForExpiry == true;
      hasRecoveryTarget =
          !unreadable &&
          (action == YubikeyRecoveryAction.lostKey ? state?.enabledIntent == true : state?.isEnabled == true);
      _scheduleCountdown();
    });
  }

  void foregroundChanged(bool value) {
    _inForeground = value;
    if (value) {
      _scheduleCountdown();
      unawaited(refresh());
    } else {
      invalidateReads();
      _tick?.cancel();
    }
  }

  void _scheduleCountdown() {
    _tick?.cancel();
    final wait = status.wait;
    if (!_inForeground || !canEnterCode || wait == Duration.zero) return;
    final remainder = wait.inMicroseconds % Duration.microsecondsPerSecond;
    _tick = Timer(Duration(microseconds: remainder == 0 ? Duration.microsecondsPerSecond : remainder), () {
      _scheduleCountdown();
      notifyListeners();
    });
  }

  Future<YubikeyGateResult?> submit(String code, Future<YubikeyGateResult> Function() confirm) async {
    if (!_inForeground || !canSubmit || code.isEmpty) return null;
    submitting = true;
    error = null;
    try {
      final currentPin = await readLatest(YubikeyReadSource.recovery, (_) => auth.readYubikeyPin());
      if (_disposed || !_inForeground || currentPin != YubikeyPinAccess.ready) return null;
      final result = await confirm();
      _completed = result.isPassed;
      if (_completed && !_disposed) notifyListeners();
      return result;
    } on YubikeyRecoveryException catch (failure) {
      error = failure.reason;
      return null;
    } finally {
      if (!_disposed && !_completed) {
        submitting = false;
        await refresh();
      }
    }
  }

  void clearError() {
    if (error == null) return;
    error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _tick?.cancel();
    super.dispose();
  }
}
