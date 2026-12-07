import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/services/security/yubikey_recovery_code.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier, visibleForTesting;

typedef YubikeyLockSnapshot = ({YubikeyLockState? state, bool unreadable});
typedef _LockUpdate = YubikeyLockState Function(YubikeyLockState);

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

  static const maximumKeys = 5;

  YubikeyLockService._(this._repository, this.platform, this._now, [Duration Function()? monotonicNow])
    : _monotonicNow = monotonicNow ?? _stopwatchClock();

  static Duration Function() _stopwatchClock() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  @visibleForTesting
  YubikeyLockService.forTesting({
    required YubikeyLockRepository repository,
    required YubikeyPlatform platform,
    DateTime Function()? now,
    Duration Function()? monotonicNow,
  }) : this._(repository, platform, now ?? DateTime.now, monotonicNow);

  final YubikeyLockRepository _repository;
  final YubikeyPlatform platform;
  final DateTime Function() _now;
  final Duration Function() _monotonicNow;
  final _snapshot = ValueNotifier<YubikeyLockSnapshot>((state: null, unreadable: false));
  ValueListenable<YubikeyLockSnapshot> get snapshot => _snapshot;
  _RecoveryDeadline? _recoveryDeadline;
  _RecoveryDeadline? _pendingDeadline;
  final _attempts = <_LockAttempt>{};
  _LockAttempt? _localAuthOwner;
  final _legacyPinRemovals = <Object>{};
  final _signCounts = <String, int>{};
  Future<void> _tail = Future.value();
  _CleanupStage? _cleanupStage;

  Future<T> _serialized<T>(Future<T> Function() operation, {bool walletReset = false}) {
    final result = _tail.then((_) {
      if (_cleanupStage != null && !walletReset) {
        _markUnreadable();
        throw const YubikeyStorageException();
      }
      return operation();
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<YubikeyLockState> read() => _serialized(_readLatest);

  /// Reserve the absence of an enrollment while the ordinary PIN flow runs outside the record queue.
  Future<({YubikeyLockState state, void Function()? release})> beginPinRemoval() => _serialized(() async {
    final state = await _readLatest();
    if (state.enabledIntent) return (state: state, release: null);
    final removal = Object();
    _legacyPinRemovals.add(removal);
    return (state: state, release: () => _legacyPinRemovals.remove(removal));
  });

  static bool _sameRecord(YubikeyLockState? a, YubikeyLockState b) =>
      a?.revision == b.revision && jsonEncode(a?.toJson()) == jsonEncode(b.toJson());

  void _publish(YubikeyLockState state) {
    final recovery = state.recovery;
    if (_pendingDeadline?.matches(recovery) == true) {
      _recoveryDeadline = _pendingDeadline;
    } else if (_recoveryDeadline?.matches(recovery) != true) {
      _recoveryDeadline = null;
    }
    _pendingDeadline = null;
    final keys = state.credentials.map((credential) => credential.key.id).toSet();
    _signCounts.removeWhere((id, _) => !keys.contains(id));
    final previous = _snapshot.value;
    if (previous.unreadable || !_sameRecord(previous.state, state)) {
      _snapshot.value = (state: state, unreadable: false);
    }
  }

  void _markUnreadable() => _snapshot.value = (state: _snapshot.value.state, unreadable: true);

  Future<YubikeyLockState> _readLatest() async {
    try {
      final state = await _repository.read();
      _publish(state);
      return state;
    } on YubikeyStorageException {
      _markUnreadable();
      rethrow;
    }
  }

  Future<void> _saveConfirmed(YubikeyLockState state, {_RecoveryDeadline? deadline}) async {
    _pendingDeadline = deadline;
    try {
      await _repository.save(state);
    } on YubikeyStorageException {
      if (!_sameRecord(await _readLatest(), state)) rethrow;
      // The read already published the exact stored record and its deadline.
      return;
    }
    _publish(state);
  }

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
      if (identical(_localAuthOwner, attempt)) _localAuthOwner = null;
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
    Future<bool> Function()? confirmPinStored,
  }) => _attempt((attempt) async {
    bool current() {
      if (attempt.cancelled || !isCurrent() || _legacyPinRemovals.isNotEmpty) return false;
      final state = requirements();
      return state.subscriptionIsActive && state.hasPin && state.allHotWalletsBackedUp;
    }

    final start = await read();
    if (!current() || start.enabledIntent) return false;
    if (confirmPinStored != null && (!await confirmPinStored() || !current())) return false;
    final registered = await platform.register(registration);
    if (!current() || !await _prompt(attempt, authenticateLocal) || !current()) return false;
    final draft = attempt.draft = YubikeyRecoveryCode();
    final input = await reenterCode(draft);
    if (!current() || input == null) return false;
    final recovery = draft.confirm(input);
    draft.dispose();
    if (recovery == null) return false;
    return _serialized(() async {
      final latest = await _readLatest();
      if (!current() || latest.enabledIntent || latest.revision != start.revision) return false;
      if (confirmPinStored != null && (!await confirmPinStored() || !current())) return false;
      final credential = YubikeyCredential(
        key: YubikeyPublicKey(registered.credentialId, registered.publicKeyCose),
        displayNumber: latest.nextDisplayNumber,
        createdAt: _now(),
        transport: registered.transport,
        signCount: registered.signCount,
      );
      await _saveConfirmed(
        YubikeyLockState.enrolled(revision: latest.revision + 1, credentials: [credential], recovery: recovery),
      );
      attempt.committed = true;
      return true;
    });
  });

  Future<bool> pauseForExpiry(
    YubikeyLockConfirmation confirmation, {
    required bool Function() isStillExpired,
    ({bool Function() mayAuthenticate, Future<bool> Function() confirm})? expiryCheck,
    void Function()? onSaving,
  }) => _confirmChange(
    confirmation,
    allowed: (state) => state.isEnabled && (expiryCheck?.mayAuthenticate() ?? isStillExpired()),
    canSave: expiryCheck == null ? null : isStillExpired,
    prepare: (_, _) async {
      // NFC/biometrics can resume the app and start a store lookup. Wait outside the record queue.
      if (expiryCheck != null && !await expiryCheck.confirm()) return null;
      return (YubikeyLockState latest) {
        final paused = latest.updated(
          pausedForExpiry: true,
          recovery: confirmation.code == null ? latest.recovery : latest.recovery!.withAttempts(),
        );
        onSaving?.call();
        return paused;
      };
    },
  );

  /// A lost-key recovery and a user disable both erase the enrollment.
  Future<bool> disable(YubikeyLockConfirmation confirmation, {String? onlyIfSoleKey}) => _confirmChange(
    confirmation,
    keyOnly: onlyIfSoleKey != null,
    allowed:
        (state) =>
            state.enabledIntent &&
            (onlyIfSoleKey == null ||
                (state.credentials.length == 1 && state.credentials.single.key.id == onlyIfSoleKey)),
    prepare: (_, _) => (YubikeyLockState latest) => YubikeyLockState.disabled(revision: latest.revision + 1),
  );

  Future<bool> addKey(
    YubikeyLockConfirmation confirmation, {
    required bool Function() mayEnroll,
    required Future<bool> Function() confirmPinStored,
    required Future<YubikeyRegistration> Function(List<Uint8List> exclude) register,
    void Function(int displayNumber)? onSaved,
  }) => _confirmChange(
    confirmation,
    keyOnly: true,
    confirmPinStored: confirmPinStored,
    allowed: (state) => state.isEnabled && state.credentials.length < maximumKeys && mayEnroll(),
    onSaved: (state) => onSaved?.call(state.credentials.last.displayNumber),
    prepare: (_, state) async {
      final registered = await register(state.credentials.map((credential) => credential.key.credentialId).toList());
      final key = YubikeyPublicKey(registered.credentialId, registered.publicKeyCose);
      if (state.credentials.any((credential) => credential.key.id == key.id)) {
        throw YubikeyPlatformException(YubikeyError.alreadyRegistered, requestId: registered.requestId);
      }
      return (YubikeyLockState latest) => latest.updated(
        credentials: [
          ...latest.credentials,
          YubikeyCredential(
            key: key,
            displayNumber: latest.nextDisplayNumber,
            createdAt: _now(),
            transport: registered.transport,
            signCount: registered.signCount,
          ),
        ],
      );
    },
  );

  Future<bool> removeKey(YubikeyLockConfirmation confirmation, {required String credentialId}) => _confirmChange(
    confirmation,
    keyOnly: true,
    allowed:
        (state) =>
            state.isEnabled &&
            state.credentials.length > 1 &&
            state.credentials.any((credential) => credential.key.id == credentialId),
    prepare:
        (_, _) =>
            (YubikeyLockState latest) => latest.updated(
              credentials: latest.credentials.where((credential) => credential.key.id != credentialId).toList(),
            ),
  );

  Future<bool> replaceRecoveryCode(
    YubikeyLockConfirmation confirmation, {
    required Future<String?> Function(YubikeyRecoveryCode) reenterCode,
  }) => _confirmChange(
    confirmation,
    keyOnly: true,
    allowed: (state) => state.isEnabled,
    prepare: (attempt, _) async {
      final draft = attempt.draft = YubikeyRecoveryCode();
      final input = await reenterCode(draft);
      if (attempt.cancelled || !confirmation.isCurrent() || input == null) return null;
      try {
        final recovery = draft.confirm(input);
        return recovery == null ? null : (YubikeyLockState latest) => latest.updated(recovery: recovery);
      } on YubikeyRecoveryException {
        return null;
      } finally {
        draft.dispose();
      }
    },
  );

  Future<bool> _confirmChange(
    YubikeyLockConfirmation confirmation, {
    required bool Function(YubikeyLockState) allowed,
    required FutureOr<_LockUpdate?> Function(_LockAttempt, YubikeyLockState) prepare,
    bool keyOnly = false,
    Future<bool> Function()? confirmPinStored,
    bool Function()? canSave,
    void Function(YubikeyLockState)? onSaved,
  }) async {
    final code = confirmation.code;
    if (keyOnly && code != null) return false;
    return _attempt((attempt) async {
      bool current() => !attempt.cancelled && confirmation.isCurrent();
      final start = await _serialized(() async {
        final state = await _readLatest();
        if (!current() || !allowed(state) || _localAuthOwner != null) return null;
        if (code == null) return state;
        final verified = await _verifyRecovery(state, code);
        if (!current() || _localAuthOwner != null) return null;
        _localAuthOwner = attempt;
        return verified;
      });
      if (start == null || !current() || !allowed(start)) return false;
      final verified =
          code == null
              ? await _verifyKey(
                start,
                confirmation.ios!,
                current,
                onStarted: confirmation.onStarted,
                requireSameRevision: keyOnly,
              )
              : start;
      if (verified == null ||
          !current() ||
          !allowed(verified) ||
          !await _prompt(attempt, confirmation.authenticateLocal) ||
          !current() ||
          !allowed(verified)) {
        return false;
      }
      final update = await prepare(attempt, verified);
      if (update == null || !current()) return false;
      return _serialized(() async {
        final latest = await _readLatest();
        if (!current() || latest.revision != verified.revision || !allowed(latest)) return false;
        if (confirmPinStored != null) {
          // Reset may release a pending read. Ordinary cancellation, writes and deletes still own the queue.
          final hasPin = await Future.any([attempt.reset, confirmPinStored()]);
          if (!hasPin || !current() || !allowed(latest)) return false;
        }
        if (canSave?.call() == false) return false;
        final next = update(latest);
        await _saveConfirmed(next);
        attempt.committed = true;
        onSaved?.call(next);
        return true;
      });
    });
  }

  Future<({int failures, Duration wait})> recoveryStatus() => _serialized(() async {
    final state = await _settleRecoveryTiming(await _readLatest());
    return (failures: state.recovery?.failures ?? 0, wait: recoveryWaitRemaining);
  });

  /// The confirmed recovery record sets one deadline for both display and verification.
  Duration get recoveryWaitRemaining {
    final deadline = _recoveryDeadline;
    if (deadline == null) return Duration.zero;
    final wait = deadline.at - _monotonicNow();
    return wait > Duration.zero ? wait : Duration.zero;
  }

  /// Anchor a stored wall-clock deadline once for the currently confirmed recovery record.
  Future<YubikeyLockState> _settleRecoveryTiming(YubikeyLockState state) async {
    final recovery = state.recovery;
    if (recovery == null || _recoveryDeadline?.matches(recovery) == true) return state;
    final wallClock = _now().toUtc();
    final last = recovery.lastFailureAt;
    if (last != null && last.difference(wallClock) > const Duration(seconds: 5)) {
      const wait = YubikeyRecoveryRecord.maximumWait;
      final record = recovery.withAttempts(
        failures: recovery.failures,
        lastFailureAt: wallClock,
        blockedUntil: wallClock.add(wait),
      );
      final next = state.updated(recovery: record);
      await _saveConfirmed(next, deadline: _RecoveryDeadline(record, _monotonicNow() + wait));
      return next;
    }
    final remaining = recovery.blockedUntil?.difference(wallClock) ?? Duration.zero;
    final wait = min(YubikeyRecoveryRecord.maximumWait.inMicroseconds, max(0, remaining.inMicroseconds));
    _recoveryDeadline = _RecoveryDeadline(recovery, _monotonicNow() + Duration(microseconds: wait));
    return state;
  }

  /// Always called in the record queue, including the durable write before comparing an attempt.
  Future<YubikeyLockState> _verifyRecovery(YubikeyLockState state, String code) async {
    state = await _settleRecoveryTiming(state);
    final wait = recoveryWaitRemaining;
    if (wait > Duration.zero) {
      throw YubikeyRecoveryException(YubikeyRecoveryFailure.throttled, retryAfter: wait);
    }
    final recovery = state.recovery!;
    final previousDeadline = _recoveryDeadline;
    final failures = recovery.failures + 1;
    final delay = YubikeyRecoveryRecord.delayFor(failures);
    final now = _now().toUtc();
    final record = recovery.withAttempts(
      failures: failures,
      lastFailureAt: now,
      blockedUntil: delay == Duration.zero ? null : now.add(delay),
    );
    final reserved = state.updated(recovery: record);
    if (await YubikeyRecoveryCode.matchesAfterRecording(recovery, code, () {
      return _saveConfirmed(reserved, deadline: _RecoveryDeadline(record, _monotonicNow() + delay));
    })) {
      // Only the completed local authentication and transition can clear earlier failures.
      final verified = reserved.updated(recovery: recovery);
      await _saveConfirmed(verified, deadline: previousDeadline);
      return verified;
    }
    throw YubikeyRecoveryException(YubikeyRecoveryFailure.incorrect, retryAfter: recoveryWaitRemaining);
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
    bool requireSameRevision = false,
  }) async {
    final assertion = await platform.authenticate(
      YubikeyAuthenticateRequest(ios: ios, allow: start.credentials.map((c) => c.key).toList(), onStarted: onStarted),
    );
    final id = base64UrlEncode(assertion.credentialId);
    return _serialized(() async {
      final latest = await _readLatest();
      if (!current() ||
          (requireSameRevision && latest.revision != start.revision) ||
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
        await _saveConfirmed(checkpoint);
        return checkpoint;
      } on YubikeyStorageException {
        // A verified signature remains valid; subsequent assertions use the in-memory high-water mark.
        return latest;
      }
    });
  }

  Future<bool> resume(
    YubikeyLockConfirmation confirmation, {
    required bool Function() mayResume,
    required Future<bool> Function() confirmPinStored,
  }) => _confirmChange(
    confirmation,
    keyOnly: true,
    allowed: (state) => state.pausedForExpiry && mayResume(),
    prepare: (_, _) => (YubikeyLockState latest) => latest.updated(pausedForExpiry: false),
    confirmPinStored: confirmPinStored,
  );

  /// While paused, erase before removing the PIN. A PIN deletion failure cannot resurrect the old lock.
  Future<bool> removePin({
    required Future<bool> Function() authenticateLocal,
    required Future<void> Function(bool Function()) deletePin,
    required bool Function() isCurrent,
  }) => _attempt((attempt) async {
    bool current() => !attempt.cancelled && isCurrent();
    final start = await read();
    if (start.isEnabled || !current() || !await _prompt(attempt, authenticateLocal) || !current()) return false;
    return _serialized(() async {
      final latest = await _readLatest();
      if (!current() || latest.isEnabled || latest.revision != start.revision) return false;
      if (latest.enabledIntent) await _eraseEnrollment(latest);
      if (!current()) return false;
      await deletePin(current);
      attempt.committed = true;
      return true;
    });
  });

  Future<void> _eraseEnrollment(YubikeyLockState latest) async {
    await _saveConfirmed(YubikeyLockState.disabled(revision: latest.revision + 1));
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

  Future<void> clearForWalletReset({Future<void> Function()? afterClear, bool firstLaunch = false}) =>
      _clearWallet(_repository.clearWithWallet, afterClear: afterClear, firstLaunch: firstLaunch);

  Future<void> clearForMigratedInstall() => _clearWallet(_repository.clearForMigratedInstall);

  Future<void> _clearWallet(
    Future<void> Function() clearStorage, {
    Future<void> Function()? afterClear,
    bool firstLaunch = false,
  }) {
    final id = _discardAttempts(walletReset: true);
    // All local attempts are retired. Even if both native replies are lost, wallet erasure can finish.
    if (id != null) unawaited(platform.cancel(id).onError<YubikeyPlatformException>((_, _) {}));
    return _serialized(() async {
      _cleanupStage = firstLaunch ? _CleanupStage.installErase : _CleanupStage.pinReset;
      try {
        await clearStorage();
        _signCounts.clear();
        _recoveryDeadline = _pendingDeadline = null;
        if (firstLaunch) _cleanupStage = _CleanupStage.installMarker;
        await afterClear?.call();
        _cleanupStage = null;
        _publish(const YubikeyLockState.disabled());
      } catch (_) {
        _markUnreadable();
        rethrow;
      }
    }, walletReset: true);
  }

  String? _discardAttempts({bool walletReset = false}) {
    for (final attempt in _attempts) {
      if (walletReset) attempt.invalidateByReset();
      attempt.cancel();
    }
    _localAuthOwner = null;
    return platform.activeRequestId;
  }
}

class _RecoveryDeadline {
  const _RecoveryDeadline(this.record, this.at);
  final YubikeyRecoveryRecord record;
  final Duration at;

  bool matches(YubikeyRecoveryRecord? other) =>
      record.hash == other?.hash &&
      record.failures == other?.failures &&
      record.lastFailureAt == other?.lastFailureAt &&
      record.blockedUntil == other?.blockedUntil;
}

enum _CleanupStage { installErase, installMarker, pinReset }

class _LockAttempt {
  bool cancelled = false;
  bool committed = false;
  final _reset = Completer<bool>();
  bool get invalidatedByReset => _reset.isCompleted;
  Future<bool> get reset => _reset.future;
  YubikeyRecoveryCode? draft;

  void invalidateByReset() {
    if (!invalidatedByReset) _reset.complete(false);
  }

  void cancel() {
    cancelled = true;
    draft?.dispose();
  }
}
