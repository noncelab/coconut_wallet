import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/services/security/yubikey_recovery_code.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

typedef YubikeyEnrollmentRequirements = ({bool subscriptionIsActive, bool hasPin, bool allHotWalletsBackedUp});

/// Inputs for a single key-or-code → biometric/PIN attempt; no authorization is cached.
class YubikeyLockConfirmation {
  const YubikeyLockConfirmation.key({
    required YubikeyIosAlerts this.ios,
    required this.authenticateLocal,
    required this.isCurrent,
    this.onStarted,
  }) : code = null;
  const YubikeyLockConfirmation.recovery({
    required String this.code,
    required this.authenticateLocal,
    required this.isCurrent,
  }) : ios = null,
       onStarted = null;

  final YubikeyIosAlerts? ios;
  final String? code;

  /// The native request ID of the key step, so a caller cancels only its own request.
  final void Function(String requestId)? onStarted;
  final Future<bool> Function() authenticateLocal;
  final bool Function() isCurrent;
}

class YubikeyLockService {
  /// The app, first-install cleanup and wallet reset share this queue and native session.
  static final instance = YubikeyLockService._(YubikeyLockRepository(), YubikeyPlatform(), DateTime.now);

  YubikeyLockService._(this._repository, this.platform, this._now);

  @visibleForTesting
  YubikeyLockService.forTesting({
    required YubikeyLockRepository repository,
    required YubikeyPlatform platform,
    DateTime Function()? now,
  }) : this._(repository, platform, now ?? DateTime.now);

  final YubikeyLockRepository _repository;
  final YubikeyPlatform platform;
  final DateTime Function() _now;
  final _attempts = <_LockAttempt>{};
  _LockAttempt? _localAuthOwner;
  final _signCounts = <String, int>{};
  Future<void> _tail = Future.value();
  _CleanupStage? _cleanupStage;

  Future<T> _serialized<T>(Future<T> Function() operation, {bool walletReset = false}) {
    final result = _tail.then((_) {
      if (_cleanupStage != null && !walletReset) throw const YubikeyStorageException();
      return operation();
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<YubikeyLockState> read() => _serialized(_repository.read);

  Future<bool> _attempt(Future<bool> Function(_LockAttempt attempt) run) async {
    final attempt = _LockAttempt();
    _attempts.add(attempt);
    try {
      final completed = await run(attempt);
      return completed && !attempt.invalidatedByReset && (!attempt.cancelled || attempt.committed);
    } finally {
      if (identical(_localAuthOwner, attempt)) _localAuthOwner = null;
      attempt.cancel();
      _attempts.remove(attempt);
    }
  }

  Future<bool> _prompt(_LockAttempt attempt, Future<bool> Function() authenticateLocal) async {
    if (_localAuthOwner != null && !identical(_localAuthOwner, attempt)) return false;
    _localAuthOwner = attempt;
    try {
      return await authenticateLocal();
    } finally {
      _localAuthOwner = null;
    }
  }

  /// Read the current subscription, PIN and all hot-wallet backups again immediately before saving.
  /// The callback may reroll the draft before returning the user's full re-entry.
  Future<bool> enable({
    required YubikeyRegisterRequest registration,
    required YubikeyEnrollmentRequirements Function() requirements,
    required bool Function() isCurrent,
    required Future<bool> Function() authenticateLocal,
    required Future<String?> Function(YubikeyRecoveryCode draft) reenterCode,
  }) => _attempt((attempt) async {
    bool current() {
      if (attempt.cancelled || !isCurrent()) return false;
      final state = requirements();
      return state.subscriptionIsActive && state.hasPin && state.allHotWalletsBackedUp;
    }

    final start = await read();
    if (!current() || start.enabledIntent) return false;
    final registered = await platform.register(registration);
    if (!current() || !await _prompt(attempt, authenticateLocal) || !current()) return false;
    final draft = attempt.draft = YubikeyRecoveryCode();
    final input = await reenterCode(draft);
    if (!current() || input == null) return false;
    final recovery = draft.confirm(input);
    draft.dispose();
    if (recovery == null) return false;
    return _serialized(() async {
      final latest = await _repository.read();
      if (!current() || latest.enabledIntent || latest.revision != start.revision) return false;
      final credential = YubikeyCredential(
        key: YubikeyPublicKey(registered.credentialId, registered.publicKeyCose),
        displayNumber: latest.nextDisplayNumber,
        createdAt: _now(),
        transport: registered.transport,
        signCount: registered.signCount,
      );
      await _repository.save(
        YubikeyLockState.enrolled(revision: latest.revision + 1, credentials: [credential], recovery: recovery),
      );
      attempt.committed = true;
      return true;
    });
  });

  Future<bool> pauseForExpiry(YubikeyLockConfirmation confirmation, {required bool Function() isStillExpired}) =>
      _confirmChange(confirmation, isStillExpired: isStillExpired);

  /// A lost-key recovery and a user disable both erase the enrollment.
  Future<bool> disable(YubikeyLockConfirmation confirmation) => _confirmChange(confirmation);

  Future<bool> _confirmChange(YubikeyLockConfirmation confirmation, {bool Function()? isStillExpired}) =>
      _attempt((attempt) async {
        bool current() => !attempt.cancelled && confirmation.isCurrent() && (isStillExpired?.call() ?? true);
        final code = confirmation.code;
        final start = await _serialized(() async {
          final state = await _repository.read();
          if (!current() || !state.enabledIntent || (isStillExpired != null && state.pausedForExpiry)) return null;
          if (_localAuthOwner != null) return null;
          if (code != null) {
            final verified = await _verifyRecovery(state, code);
            if (!current() || _localAuthOwner != null) return null;
            _localAuthOwner = attempt;
            return verified;
          }
          return state;
        });
        if (start == null || !current()) return false;
        final started = confirmation.onStarted;
        final verified = code == null ? await _verifyKey(start, confirmation.ios!, current, onStarted: started) : start;
        if (verified == null || !current() || !await _prompt(attempt, confirmation.authenticateLocal) || !current()) {
          return false;
        }
        return _serialized(() async {
          final latest = await _repository.read();
          if (!current() || latest.revision != verified.revision) return false;
          if (isStillExpired == null) {
            await _eraseEnrollment(latest);
          } else {
            await _repository.save(
              latest.updated(
                pausedForExpiry: true,
                recovery: code == null ? latest.recovery : latest.recovery!.withAttempts(),
              ),
            );
          }
          attempt.committed = true;
          return true;
        });
      });

  /// Always called in the record queue, including the write of an incorrect attempt.
  Future<YubikeyLockState> _verifyRecovery(YubikeyLockState state, String code) async {
    final recovery = state.recovery!;
    final wallClock = _now().toUtc();
    final last = recovery.lastFailureAt;
    if (last != null && last.difference(wallClock) > const Duration(seconds: 5)) {
      // Re-anchor at the new clock so the user can retry after an hour, even after restarting.
      const wait = YubikeyRecoveryRecord.maximumWait;
      await _repository.save(
        state.updated(
          recovery: recovery.withAttempts(
            failures: recovery.failures,
            lastFailureAt: wallClock,
            blockedUntil: wallClock.add(wait),
          ),
        ),
      );
      throw const YubikeyRecoveryException(YubikeyRecoveryFailure.throttled, retryAfter: wait);
    }
    // Small clock adjustments cannot move the last failure or shorten an existing wait.
    final now = last != null && wallClock.isBefore(last) ? last : wallClock;
    final until = recovery.blockedUntil;
    if (until != null && wallClock.isBefore(until)) {
      throw YubikeyRecoveryException(YubikeyRecoveryFailure.throttled, retryAfter: until.difference(wallClock));
    }
    final failures = recovery.failures + 1;
    final delay = YubikeyRecoveryRecord.delayFor(failures);
    final deadline = delay == Duration.zero ? null : now.add(delay);
    final reserved = state.updated(
      recovery: recovery.withAttempts(failures: failures, lastFailureAt: now, blockedUntil: deadline),
    );
    if (await YubikeyRecoveryCode.matchesAfterRecording(recovery, code, () => _repository.save(reserved))) {
      // Restore the previous count for a correct code. Only the completed local authentication
      // and state transition can clear earlier failures.
      final verified = reserved.updated(recovery: recovery);
      await _repository.save(verified);
      return verified;
    }
    throw YubikeyRecoveryException(
      YubikeyRecoveryFailure.incorrect,
      retryAfter: deadline?.difference(wallClock) ?? Duration.zero,
    );
  }

  Future<bool> authenticateKey({
    required YubikeyIosAlerts ios,
    required bool Function() isCurrent,
    void Function(String requestId)? onStarted,
  }) => _attempt((attempt) async {
    bool current() => !attempt.cancelled && isCurrent();
    final start = await read();
    if (!start.isEnabled || !current()) return false;
    return await _verifyKey(start, ios, current, onStarted: onStarted) != null && current();
  });

  Future<YubikeyLockState?> _verifyKey(
    YubikeyLockState start,
    YubikeyIosAlerts ios,
    bool Function() current, {
    void Function(String requestId)? onStarted,
  }) async {
    final assertion = await platform.authenticate(
      YubikeyAuthenticateRequest(ios: ios, allow: start.credentials.map((c) => c.key).toList(), onStarted: onStarted),
    );
    final id = base64UrlEncode(assertion.credentialId);
    return _serialized(() async {
      final latest = await _repository.read();
      if (!current() ||
          latest.recovery?.hash != start.recovery!.hash ||
          latest.pausedForExpiry != start.pausedForExpiry) {
        return null;
      }
      final key = latest.credentials.where((c) => c.key.id == id).firstOrNull;
      final original = start.credentials.where((c) => c.key.id == id).firstOrNull;
      if (key == null ||
          original == null ||
          base64UrlEncode(key.key.publicKeyCose) != base64UrlEncode(original.key.publicKeyCose)) {
        return null;
      }
      final previous = max(_signCounts[id] ?? 0, key.signCount ?? 0);
      final next = assertion.signCount;
      if (previous == 0 && next == 0) return latest;
      if (next <= previous) {
        throw YubikeyPlatformException(YubikeyError.invalidResponse, requestId: assertion.requestId);
      }
      _signCounts[id] = next;
      final checkpoint = latest.updated(
        credentials: [for (final c in latest.credentials) c.key.id == id ? c.withSignCount(next) : c],
      );
      try {
        await _repository.save(checkpoint);
        return checkpoint;
      } on YubikeyStorageException {
        // A verified signature remains valid; subsequent assertions use the in-memory high-water mark.
        return latest;
      }
    });
  }

  Future<bool> resumeAfterRenewal({required bool Function() subscriptionIsActive, required bool Function() hasPin}) =>
      _serialized(() async {
        final latest = await _repository.read();
        if (!latest.pausedForExpiry || !subscriptionIsActive() || !hasPin()) return false;
        await _repository.save(latest.updated(pausedForExpiry: false));
        return true;
      });

  /// While paused, erase before removing the PIN. A PIN deletion failure cannot resurrect the old lock.
  Future<bool> removePin({
    required Future<bool> Function() authenticateLocal,
    required Future<void> Function() deletePin,
    required bool Function() isCurrent,
  }) => _attempt((attempt) async {
    bool current() => !attempt.cancelled && isCurrent();
    final start = await read();
    if (start.isEnabled || !current() || !await _prompt(attempt, authenticateLocal) || !current()) return false;
    return _serialized(() async {
      final latest = await _repository.read();
      if (!current() || latest.isEnabled || latest.revision != start.revision) return false;
      if (latest.enabledIntent) await _eraseEnrollment(latest);
      if (!current()) return false;
      await deletePin();
      attempt.committed = true;
      return true;
    });
  });

  Future<void> _eraseEnrollment(YubikeyLockState latest) async {
    await _repository.save(YubikeyLockState.disabled(revision: latest.revision + 1));
    _signCounts.clear();
  }

  /// A real background transition, disposal or reset invalidates pending local and native replies.
  Future<void> cancelPending() async {
    final id = _discardAttempts();
    if (id != null) await platform.cancel(id);
  }

  /// A persisted install flag or an existing wallet can release the first-launch barrier.
  Future<void> confirmFirstLaunchMarker({bool hasWalletData = false}) => _serialized(() async {
    if (_cleanupStage == _CleanupStage.installMarker ||
        (hasWalletData && _cleanupStage == _CleanupStage.installErase)) {
      _cleanupStage = null;
    }
    if (_cleanupStage != null) throw const YubikeyStorageException();
  }, walletReset: true);

  Future<void> clearForWalletReset({Future<void> Function()? afterClear, bool firstLaunch = false}) {
    final id = _discardAttempts(walletReset: true);
    // All local attempts are retired. Even if both native replies are lost, wallet erasure can finish.
    if (id != null) unawaited(platform.cancel(id).onError<YubikeyPlatformException>((_, _) {}));
    return _serialized(() async {
      _cleanupStage = firstLaunch ? _CleanupStage.installErase : _CleanupStage.pinReset;
      await _repository.clearWithWallet();
      _signCounts.clear();
      if (firstLaunch) _cleanupStage = _CleanupStage.installMarker;
      await afterClear?.call();
      _cleanupStage = null;
    }, walletReset: true);
  }

  String? _discardAttempts({bool walletReset = false}) {
    for (final attempt in _attempts) {
      if (walletReset) attempt.invalidatedByReset = true;
      attempt.cancel();
    }
    return platform.activeRequestId;
  }
}

enum _CleanupStage { installErase, installMarker, pinReset }

class _LockAttempt {
  bool cancelled = false;
  bool committed = false;
  bool invalidatedByReset = false;
  YubikeyRecoveryCode? draft;
  void cancel() {
    cancelled = true;
    draft?.dispose();
  }
}
