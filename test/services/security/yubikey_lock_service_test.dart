import 'dart:async';
import 'dart:convert';

import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/services/security/yubikey_recovery_code.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/yubikey/yubikey_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeLockStorage storage;
  late FakeYubikeyNative device;
  late YubikeyLockService lock;
  late DateTime now;
  late Duration elapsed;
  late String code;
  var localCalls = 0;
  bool current() => true;
  Future<bool> local() async {
    localCalls++;
    return true;
  }

  YubikeyLockService restart() => YubikeyLockService.forTesting(
    repository: YubikeyLockRepository(storage: storage),
    platform: YubikeyPlatform(),
    now: () => now,
    monotonicNow: () => elapsed,
  );
  const ready = (subscriptionIsActive: true, hasPin: true, allHotWalletsBackedUp: true);
  Future<bool> enable({
    YubikeyEnrollmentRequirements Function()? requirements,
    Future<bool> Function()? auth,
    Future<String?> Function(YubikeyRecoveryCode)? reenter,
  }) => lock.enable(
    registration: const YubikeyRegisterRequest(ios: testAlerts),
    requirements: requirements ?? () => ready,
    isCurrent: current,
    authenticateLocal: auth ?? local,
    reenterCode: reenter ?? (draft) async => code = draft.display,
  );
  YubikeyLockConfirmation byCode([String? text, Future<bool> Function()? auth]) =>
      YubikeyLockConfirmation.recovery(code: text ?? code, authenticateLocal: auth ?? local, isCurrent: current);
  YubikeyLockConfirmation byKey([Future<bool> Function()? auth]) =>
      YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: auth ?? local, isCurrent: current);
  String wrongCode() => '${code[0] == 'A' ? 'B' : 'A'}${code.substring(1)}';
  Future<bool> pause(YubikeyLockConfirmation confirmation) =>
      lock.pauseForExpiry(confirmation, isStillExpired: current);
  Future<bool> resume({bool active = true, bool pin = true}) =>
      lock.resume(byKey(), mayResume: () => active, confirmPinStored: () async => pin);
  Future<bool> removePin(Future<void> Function() remove, {Future<bool> Function()? auth}) =>
      lock.removePin(authenticateLocal: auth ?? local, deletePin: (_) => remove(), isCurrent: current);
  Future<bool> checkKey() => lock.authenticateKey(ios: testAlerts, isCurrent: current);
  Matcher recoveryError(YubikeyRecoveryFailure reason, [Duration? wait]) => throwsA(
    isA<YubikeyRecoveryException>()
        .having((e) => e.reason, 'reason', reason)
        .having((e) => e.retryAfter, 'wait', wait ?? anything),
  );
  final storageError = throwsA(isA<YubikeyStorageException>());
  setUp(() {
    storage = FakeLockStorage();
    device = FakeYubikeyNative()..install();
    now = DateTime.utc(2026, 11, 18, 12);
    elapsed = Duration.zero;
    lock = restart();
    localCalls = 0;
  });

  test('fresh or incomplete registration cannot activate; only the confirmed code and key become one record', () async {
    expect(storage.reads, 0);
    const missing = [
      (subscriptionIsActive: false, hasPin: true, allHotWalletsBackedUp: true),
      (subscriptionIsActive: true, hasPin: false, allHotWalletsBackedUp: true),
      (subscriptionIsActive: true, hasPin: true, allHotWalletsBackedUp: false),
    ];
    for (final blocked in missing) {
      expect(await enable(requirements: () => blocked), isFalse);
    }
    expect(device.calls, isEmpty);
    device.error = PlatformException(code: 'INVALID_RESPONSE'); // confirmation signature failed
    await expectLater(enable(), throwsA(isA<YubikeyPlatformException>()));
    expect(localCalls, 0);
    device.error = null;
    expect(await enable(auth: () async => false), isFalse);
    expect(await enable(reenter: (_) async => null), isFalse);
    expect(
      await enable(
        reenter: (d) async {
          code = d.display;
          return wrongCode();
        },
      ),
      isFalse,
    );
    for (final blocked in missing) {
      var latest = ready;
      expect(
        await enable(
          requirements: () => latest,
          reenter: (d) async {
            latest = blocked;
            return d.display;
          },
        ),
        isFalse,
      );
    }
    expect(storage.value, isNull);
    expect(storage.writes, 0);
    expect(await enable(), isTrue);
    expect((await restart().read()).isEnabled, isTrue);
    expect(storage.writes, 1);
    expect(storage.value, isNot(contains(code)));
    expect(storage.value, isNot(contains(code.replaceAll('-', ''))));
    expect(await enable(), isFalse);
    expect(storage.writes, 1);
  });

  test('a cancelled enrollment invalidates its draft, and a late re-entry cannot restart or overwrite setup', () async {
    final reply = Completer<String?>();
    late YubikeyRecoveryCode held;
    final pending = enable(
      reenter: (draft) {
        held = draft;
        code = draft.display;
        return reply.future;
      },
    );
    await pumpEventQueue();
    await lock.cancelPending();
    expect(() => held.display, throwsStateError);
    final previous = code;
    expect(await enable(), isTrue);
    reply.complete(previous);
    expect(await pending, isFalse);
    expect(storage.writes, 1);
  });

  test(
    'rerolling any number of drafts costs no attempts and a competing enrollment cannot overwrite the winner',
    () async {
      final entered = Completer<String?>();
      late String heldCode;
      final first = enable(
        reenter: (draft) {
          heldCode = draft.display;
          return entered.future;
        },
      );
      await pumpEventQueue();
      expect(
        await enable(
          reenter: (draft) async {
            final old = draft.display;
            for (var i = 0; i < 12; i++) {
              draft.reroll();
            }
            expect(draft.confirm(old), isNull);
            expect(storage.writes, 0);
            return code = draft.display;
          },
        ),
        isTrue,
      );
      entered.complete(heldCode);
      expect(await first, isFalse);
      expect(storage.writes, 1);
      expect((await lock.read()).recovery!.failures, 0);
      expect(await pause(byCode()), isTrue);
    },
  );

  test(
    'a rejected enable leaves the old state; lost replies on enable, pause, resume and disable are reconciled',
    () async {
      storage.rejectWrite = true;
      await expectLater(enable(), storageError);
      expect((await restart().read()).isEnabled, isFalse);
      storage.rejectWrite = false;
      storage.loseWriteReply = true;
      expect(await enable(), isTrue);
      expect(await pause(byCode()), isTrue);
      expect((await restart().read()).pausedForExpiry, isTrue);
      expect(await resume(), isTrue);
      expect((await restart().read()).isEnabled, isTrue);
      expect(await lock.disable(byCode()), isTrue);
      expect((await restart().read()).enabledIntent, isFalse);
    },
  );

  test('expiry observation, stale notice, native refusal and late PIN success do not pause the lock', () async {
    await enable();
    final initial = (await lock.read()).toJson();
    expect(await resume(active: false), isFalse);
    expect(await lock.pauseForExpiry(byKey(), isStillExpired: () => false), isFalse);
    expect(device.calls.where((c) => c.method == 'authenticate'), isEmpty);
    device.error = PlatformException(code: 'UP_MISSING');
    final before = localCalls;
    await expectLater(pause(byKey()), throwsA(isA<YubikeyPlatformException>()));
    expect(localCalls, before);
    device.error = null;
    expect(await pause(byKey(() async => false)), isFalse);
    final bio = Completer<bool>();
    final pending = pause(byCode(code, () => bio.future));
    await pumpEventQueue();
    await lock.cancelPending();
    bio.complete(true);
    expect(await pending, isFalse);
    var expired = true;
    expect(
      await lock.pauseForExpiry(
        byKey(() async {
          expired = false;
          return true;
        }),
        isStillExpired: () => expired,
      ),
      isFalse,
    );
    // Reserving and refunding the correct recovery guess advances two revisions.
    expect((await restart().read()).toJson(), {...initial, 'revision': (initial['revision'] as int) + 2});
  });

  for (final useCode in [true, false]) {
    test(
      'M1 preserves enrollment across expiry and renewal with ${useCode ? 'recovery code' : 'physical key'} plus local authentication',
      () async {
        await enable();
        final initial = await lock.read();
        final credentials = initial.credentials.map((key) => key.toJson()).toList();
        final confirmation = useCode ? byCode() : byKey();
        storage.rejectWrite = true;
        await expectLater(pause(confirmation), storageError);
        expect((await restart().read()).isEnabled, isTrue);
        storage.rejectWrite = false;
        expect(await pause(confirmation), isTrue);
        lock = restart();
        final paused = await lock.read();
        expect(paused.isEnabled, isFalse);
        expect(paused.enabledIntent, isTrue);
        expect(paused.pausedForExpiry, isTrue);
        expect(paused.credentials.map((key) => key.toJson()).toList(), credentials);
        expect(paused.recovery!.hash, initial.recovery!.hash);
        expect(await pause(confirmation), isFalse);
        expect(await resume(active: false), isFalse);
        expect(await resume(pin: false), isFalse);
        storage.rejectWrite = true;
        await expectLater(resume(), storageError);
        expect((await restart().read()).pausedForExpiry, isTrue);
        storage.rejectWrite = false;
        final nativeCalls = device.calls.length;
        expect(await resume(), isTrue);
        expect(device.calls.skip(nativeCalls).map((call) => call.method), ['authenticate']);
        expect((await lock.read()).isEnabled, isTrue);
      },
    );
  }

  test(
    'M2 disable removes all keys, hash, salt and intent; a new registration invalidates the old recovery code',
    () async {
      await enable();
      final old = code;
      final original = await lock.read();
      storage.rejectWrite = true;
      await expectLater(lock.disable(byCode()), storageError);
      expect((await restart().read()).toJson(), original.toJson());
      storage.rejectWrite = false;
      expect(await lock.disable(byKey()), isTrue);
      final off = await lock.read();
      expect(off.revision, greaterThan(original.revision));
      expect(off.credentials, isEmpty);
      expect(off.recovery, isNull);
      expect(off.enabledIntent, isFalse);
      expect(storage.value, isNot(contains(base64UrlEncode(original.recovery!.salt))));
      expect(await resume(), isFalse);
      expect(await lock.disable(byCode(old)), isFalse);
      await enable();
      await expectLater(pause(byCode(old)), recoveryError(YubikeyRecoveryFailure.incorrect));
      expect((await lock.read()).isEnabled, isTrue);
    },
  );

  test('M3 active lock refuses PIN removal; partial deletion preserves the PIN or leaves only the old PIN', () async {
    await enable();
    var pinDeletes = 0;
    Future<void> delete() async {
      pinDeletes++;
    }

    final before = localCalls;
    expect(await removePin(delete), isFalse);
    expect(localCalls, before);
    await pause(byCode());
    expect(await removePin(delete, auth: () async => false), isFalse);
    storage.rejectWrite = true;
    await expectLater(removePin(delete), storageError);
    expect(pinDeletes, 0);
    expect((await restart().read()).pausedForExpiry, isTrue);
    storage.rejectWrite = false;
    await expectLater(
      removePin(() async {
        throw StateError('PIN write failed');
      }),
      throwsStateError,
    );
    lock = restart();
    expect((await lock.read()).enabledIntent, isFalse);
    expect(await resume(), isFalse);
    expect(await removePin(delete), isTrue);
    expect(pinDeletes, 1);
  });

  test('renewal racing PIN removal respects whichever change committed first', () async {
    await enable();
    await pause(byCode());
    var removed = false;
    final writing = storage.writeStarted = Completer<void>();
    final save = storage.writeGate = Completer<void>();
    final resuming = resume();
    await writing.future;
    final pending = removePin(() async {
      removed = true;
    });
    save.complete();
    expect(await resuming, isTrue);
    expect(await pending, isFalse);
    expect(removed, isFalse);
    storage.writeGate = storage.writeStarted = null;
    await pause(byCode());
    final deletion = Completer<void>();
    final first = removePin(() => deletion.future);
    await pumpEventQueue();
    final renewal = resume();
    deletion.complete();
    expect(await first, isTrue);
    expect(await renewal, isFalse);
    expect((await lock.read()).enabledIntent, isFalse);
  });

  test(
    'malformed input costs no attempt; five concurrent guesses share the loss/expiry counter and survive restart',
    () async {
      await enable();
      await expectLater(lock.disable(byCode('---')), recoveryError(YubikeyRecoveryFailure.invalidFormat));
      final before = localCalls;
      final checks = [
        for (var i = 0; i < 5; i++)
          expectLater(
            i.isEven ? lock.disable(byCode(wrongCode())) : pause(byCode(wrongCode())),
            recoveryError(YubikeyRecoveryFailure.incorrect),
          ),
      ];
      await Future.wait(checks);
      expect(localCalls, before);
      lock = restart();
      expect((await lock.read()).recovery!.failures, 5);
      await expectLater(pause(byCode()), recoveryError(YubikeyRecoveryFailure.throttled, const Duration(seconds: 30)));
      expect(await checkKey(), isTrue);
      expect((await lock.read()).recovery!.failures, 5);
      elapsed += const Duration(seconds: 30);
      expect(await pause(byCode(code, () async => false)), isFalse);
      expect((await lock.read()).recovery!.failures, 5);
      expect(await pause(byKey()), isTrue);
      expect((await lock.read()).recovery!.failures, 5);
      await resume();
      expect(await pause(byCode()), isTrue);
      final reset = (await restart().read()).recovery!;
      expect([reset.failures, reset.lastFailureAt, reset.blockedUntil], [0, null, null]);
    },
  );

  test('wrong codes double the wait to one hour and a rollback before restart re-anchors the saved wait', () async {
    await enable();
    for (final seconds in [0, 0, 0, 0, 30, 60, 120, 240, 480, 960, 1920, 3600, 3600]) {
      final wait = Duration(seconds: seconds);
      await expectLater(lock.disable(byCode(wrongCode())), recoveryError(YubikeyRecoveryFailure.incorrect, wait));
      now = now.add(wait);
      elapsed += wait;
    }
    now = now.subtract(const Duration(days: 2));
    final rollback = now;
    lock = restart();
    await expectLater(
      lock.disable(byCode()),
      recoveryError(YubikeyRecoveryFailure.throttled, const Duration(hours: 1)),
    );
    lock = restart();
    now = now.add(const Duration(minutes: 59));
    await expectLater(pause(byCode()), recoveryError(YubikeyRecoveryFailure.throttled, const Duration(minutes: 1)));
    expect((await lock.read()).recovery!.lastFailureAt, rollback);
    now = now.add(const Duration(minutes: 1));
    elapsed += const Duration(minutes: 1);
    expect(await lock.disable(byCode()), isTrue);
  });

  test(
    'sign counter admits zero and positive jumps, rejects equality/decrease even after checkpoint write failure',
    () async {
      await enable();
      expect(await checkKey(), isTrue);
      device.signCount = 4;
      expect(await checkKey(), isTrue);
      device.signCount = 8;
      storage.rejectWrite = true;
      expect(await checkKey(), isTrue);
      expect((await lock.read()).credentials.single.signCount, 4);
      storage.rejectWrite = false;
      for (final n in [8, 7, 0]) {
        device.signCount = n;
        await expectLater(
          checkKey(),
          throwsA(isA<YubikeyPlatformException>().having((e) => e.error, 'error', YubikeyError.invalidResponse)),
        );
      }
      device.signCount = 12;
      expect(await checkKey(), isTrue);
      expect((await restart().read()).credentials.single.signCount, 12);
    },
  );

  test('late counter checkpoint cannot resurrect a disabled key', () async {
    await enable();
    final gate = device.hold = Completer<void>();
    device.signCount = 9;
    final check = checkKey();
    await pumpEventQueue();
    expect(await lock.disable(byCode()), isTrue);
    final disabled = storage.value;
    gate.complete();
    expect(await check, isFalse);
    expect(storage.value, disabled);
  });

  test(
    'reset invalidates a native reply, and first-install reads wait for explicit deletion and the installation marker',
    () async {
      device.deliverLateReply = true;
      final lateReply = device.hold = Completer<void>();
      final pending = expectLater(
        enable(),
        throwsA(isA<YubikeyPlatformException>().having((e) => e.error, 'error', YubikeyError.cancelled)),
      );
      await pumpEventQueue();
      final bulk = storage.bulkDeleteGate = Completer<void>();
      final mark = Completer<void>();
      final reset = lock.clearForWalletReset(afterClear: () => mark.future);
      var readDone = false;
      final read = lock.read().then((state) {
        readDone = true;
        return state;
      });
      await pumpEventQueue();
      expect(device.calls.last.method, 'cancel');
      expect(storage.calls, ['read', 'deleteAll']);
      bulk.complete();
      await pumpEventQueue();
      expect(storage.calls, ['read', 'deleteAll', 'delete']);
      expect(readDone, isFalse);
      mark.complete();
      await reset;
      expect((await read).enabledIntent, isFalse);
      lateReply.complete();
      await pending;
      expect(storage.writes, 0);
    },
  );

  test('failed reset blocks queued reads until cleanup can finish, then accepts a fresh enrollment', () async {
    await enable();
    storage.rejectDelete = true;
    var marked = false;
    final reset = lock.clearForWalletReset(
      afterClear: () async {
        marked = true;
      },
    );
    final waiting = expectLater(lock.read(), storageError);
    await expectLater(reset, storageError);
    await waiting;
    expect(marked, isFalse);
    storage.rejectDelete = false;
    await lock.clearForWalletReset(
      afterClear: () async {
        marked = true;
      },
    );
    expect(marked, isTrue);
    expect((await lock.read()).revision, 0);
    expect(await enable(), isTrue);
  });

  test('wallet erasure outlives a hardware cancellation error and discards its late success', () async {
    await enable();
    final reply = device.hold = Completer<void>();
    device.deliverLateReply = true;
    device.cancelError = PlatformException(code: 'INTERNAL');
    final check = expectLater(
      checkKey(),
      throwsA(isA<YubikeyPlatformException>().having((e) => e.error, 'error', YubikeyError.cancelled)),
    );
    await pumpEventQueue();
    await lock.clearForWalletReset();
    reply.complete();
    await check;
    expect((await lock.read()).revision, 0);
    expect(storage.value, isNull);
  });
  test('a reset during the enrollment write retires its caller before the acknowledgement', () async {
    final entered = storage.writeStarted = Completer<void>();
    final permit = storage.writeGate = Completer<void>();
    final pending = enable();
    await entered.future;
    final reset = lock.clearForWalletReset();
    permit.complete();
    final result = await pending;
    await reset;
    expect(result, isFalse);
    expect((await restart().read()).enabledIntent, isFalse);
  });

  for (final enroll in [true, false]) {
    test('background cancellation reports the saved ${enroll ? "enrollment" : "disable"}', () async {
      if (!enroll) await enable();
      final started = storage.writeStarted = Completer<void>();
      final permit = storage.writeGate = Completer<void>();
      final result = enroll ? enable() : lock.disable(byKey());
      await started.future;
      await lock.cancelPending();
      permit.complete();
      final saved = await result;
      expect((await restart().read()).enabledIntent, enroll);
      expect(saved, isTrue);
    });
  }

  test('a background cancellation during a sign-counter checkpoint cannot authorize an action', () async {
    await enable();
    device.signCount = 1;
    final started = storage.writeStarted = Completer<void>();
    final permit = storage.writeGate = Completer<void>();
    final check = checkKey();
    await started.future;
    await lock.cancelPending();
    permit.complete();
    expect(await check, isFalse);
    expect((await restart().read()).credentials.single.signCount, 1);
  });

  test('a new delay has its advertised monotonic duration even when the wall clock changes', () async {
    await enable();
    for (var i = 0; i < 4; i++) {
      await expectLater(lock.disable(byCode(wrongCode())), recoveryError(YubikeyRecoveryFailure.incorrect));
    }
    now = now.subtract(const Duration(seconds: 3));
    const advertised = Duration(seconds: 30);
    await expectLater(lock.disable(byCode(wrongCode())), recoveryError(YubikeyRecoveryFailure.incorrect, advertised));
    await expectLater(lock.disable(byCode()), recoveryError(YubikeyRecoveryFailure.throttled, advertised));
    now = now.add(advertised);
    elapsed += advertised;
    expect(await lock.disable(byCode()), isTrue);
  });

  test('wallet cleanup proceeds once the old native request ends with its cancel reply in transit', () async {
    device.hold = Completer<void>();
    final ack = device.cancelReply = Completer<void>();
    final first = expectLater(enable(), throwsA(isA<YubikeyPlatformException>()));
    await pumpEventQueue();
    final reset = lock.clearForWalletReset();
    await first;
    await pumpEventQueue();
    final started = storage.calls.contains('deleteAll');
    ack.complete();
    await reset;
    expect(started, isTrue);
  });

  test('wallet erasure finishes even while both hardware replies are unavailable', () async {
    device.deliverLateReply = true;
    final result = device.hold = Completer<void>();
    final ack = device.cancelReply = Completer<void>();
    final original = expectLater(enable(), throwsA(isA<YubikeyPlatformException>()));
    await pumpEventQueue();
    var erased = false;
    final reset = lock.clearForWalletReset().then((_) => erased = true);
    await pumpEventQueue();
    final beforeEitherReply = erased;
    ack.complete();
    result.complete();
    await reset;
    await original;
    expect(beforeEitherReply, isTrue);
    expect((await restart().read()).enabledIntent, isFalse);
  });

  test('overlapping loss and expiry management actions invoke at most one local prompt', () async {
    await enable();
    final answer = Completer<bool>();
    var prompts = 0;
    Future<bool> prompt() {
      prompts++;
      return answer.future;
    }

    final first = pause(byCode(code, prompt));
    await pumpEventQueue();
    final second = lock.disable(byCode(code, prompt));
    await pumpEventQueue();
    answer.complete(false);
    expect(await Future.wait([first, second]), [false, false]);
    expect(prompts, 1);
    expect(await lock.disable(byCode()), isTrue);
  });

  test('a one-second clock correction after one typo permits the correct recovery code', () async {
    await enable();
    await expectLater(
      lock.disable(byCode(wrongCode())),
      recoveryError(YubikeyRecoveryFailure.incorrect, Duration.zero),
    );
    now = now.subtract(const Duration(seconds: 1));
    lock = restart();
    expect(await lock.disable(byCode()), isTrue);
  });

  test('a recovery guess cannot reach local authentication before its attempt is durable', () async {
    await enable();
    for (var i = 0; i < 4; i++) {
      await expectLater(lock.disable(byCode(wrongCode())), recoveryError(YubikeyRecoveryFailure.incorrect));
    }
    final before = localCalls;
    storage.rejectWrite = true;
    await expectLater(lock.disable(byCode()), storageError);
    expect(localCalls, before);
    lock = restart();
    await expectLater(lock.disable(byCode(wrongCode())), storageError);
    expect((await lock.read()).recovery!.failures, 4);
    storage.rejectWrite = false;
    await expectLater(
      lock.disable(byCode(wrongCode())),
      recoveryError(YubikeyRecoveryFailure.incorrect, const Duration(seconds: 30)),
    );
    await expectLater(
      restart().disable(byCode()),
      recoveryError(YubikeyRecoveryFailure.throttled, const Duration(seconds: 30)),
    );
  });

  test('a process loss before refund leaves the reserved fifth attempt enforced on reopening', () async {
    await enable();
    for (var i = 0; i < 4; i++) {
      await expectLater(lock.disable(byCode(wrongCode())), recoveryError(YubikeyRecoveryFailure.incorrect));
    }
    final prompts = localCalls;
    storage.onWrite = () => storage.rejectWrite = true;
    await expectLater(lock.disable(byCode()), storageError);
    expect(localCalls, prompts);
    lock = restart();
    expect((await lock.read()).recovery!.failures, 5);
    await expectLater(
      lock.disable(byCode()),
      recoveryError(YubikeyRecoveryFailure.throttled, const Duration(seconds: 30)),
    );
  });

  test('five seconds of skew on restart preserves the wait and larger rollback re-anchors it', () async {
    await enable();
    for (var i = 0; i < 5; i++) {
      await expectLater(lock.disable(byCode(wrongCode())), recoveryError(YubikeyRecoveryFailure.incorrect));
    }
    now = now.subtract(const Duration(seconds: 5));
    lock = restart();
    await expectLater(
      lock.disable(byCode()),
      recoveryError(YubikeyRecoveryFailure.throttled, const Duration(seconds: 35)),
    );
    now = now.subtract(const Duration(seconds: 1));
    lock = restart();
    await expectLater(
      lock.disable(byCode()),
      recoveryError(YubikeyRecoveryFailure.throttled, const Duration(hours: 1)),
    );
    expect((await restart().read()).recovery!.blockedUntil, now.add(const Duration(hours: 1)));
  });

  test('S1 requirements lost while the final save waits block enrollment', () async {
    var reqs = ready;
    var armed = false;
    storage.onRead = () {
      if (armed) reqs = (subscriptionIsActive: true, hasPin: false, allHotWalletsBackedUp: true);
    };
    expect(
      await enable(
        requirements: () => reqs,
        reenter: (d) async {
          armed = true;
          return d.display;
        },
      ),
      isFalse,
    );
    expect(storage.writes, 0);
  });

  test('S2 an enrollment older than a completed enable and disable cannot write', () async {
    final entered = Completer<String?>();
    late String held;
    final first = enable(
      reenter: (d) {
        held = d.display;
        return entered.future;
      },
    );
    await pumpEventQueue();
    expect(await enable(), isTrue);
    expect(await lock.disable(byCode()), isTrue);
    entered.complete(held);
    expect(await first, isFalse);
    expect((await lock.read()).enabledIntent, isFalse);
  });

  test('S3 renewal observed while the pause save waits keeps the lock', () async {
    await enable();
    var expired = true;
    var armed = false;
    storage.onRead = () {
      if (armed) expired = false;
    };
    final result = await lock.pauseForExpiry(
      byKey(() async {
        armed = true;
        return true;
      }),
      isStillExpired: () => expired,
    );
    expect(result, isFalse);
    expect((await lock.read()).pausedForExpiry, isFalse);
  });

  test('PR6-2 the final queue read requires confirmed expiry even if a new lookup is only pending', () async {
    await enable();
    final before = storage.value;
    var checked = false;
    var checking = false;
    storage.onRead = () {
      if (checked) checking = true;
    };
    final result = await lock.pauseForExpiry(
      byKey(),
      isStillExpired: () => !checking,
      expiryCheck: (
        mayAuthenticate: () => true,
        confirm: () async {
          checked = true;
          return true;
        },
      ),
    );
    expect(checking, isTrue);
    expect(result, isFalse);
    expect(storage.value, before);
    expect(lock.snapshot.value.state?.isEnabled, isTrue);
  });

  test('resume requires a registered key, local authentication and a fresh PIN in order', () async {
    await enable();
    await pause(byCode());
    final paused = (await lock.read()).recovery!;
    final writes = storage.writes;
    final calls = <String>[];
    device.onCall = (call) => calls.add(call.method);
    final confirmation = byKey(() async {
      calls.add('local');
      return true;
    });
    Future<bool> checkPin() async {
      calls.add('pin');
      return true;
    }

    expect(await lock.resume(byCode(wrongCode()), mayResume: current, confirmPinStored: checkPin), isFalse);
    expect(calls, isEmpty);
    expect(storage.writes, writes);
    expect((await lock.read()).recovery!.failures, paused.failures);
    expect(await lock.resume(confirmation, mayResume: current, confirmPinStored: checkPin), isTrue);
    expect(calls, ['authenticate', 'local', 'pin']);
    expect((await lock.read()).isEnabled, isTrue);
  });

  for (final loseSubscription in [false, true]) {
    test('resume rechecks ${loseSubscription ? 'subscription' : 'departure'} after the last PIN read', () async {
      await enable();
      await pause(byCode());
      final reading = Completer<void>();
      final pin = Completer<bool>();
      var eligible = true;
      var present = true;
      final pending = lock.resume(
        YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: local, isCurrent: () => present),
        mayResume: () => eligible,
        confirmPinStored: () {
          reading.complete();
          return pin.future;
        },
      );
      await reading.future;
      if (loseSubscription) {
        eligible = false;
      } else {
        present = false;
      }
      pin.complete(true);
      expect(await pending, isFalse);
      expect((await lock.read()).pausedForExpiry, isTrue);
    });
  }

  test('a reset releases the stalled resume PIN read and its late reply cannot restore enrollment', () async {
    await enable();
    await pause(byCode());
    final reading = Completer<void>();
    final pin = Completer<bool>();
    final pending = lock.resume(
      byKey(),
      mayResume: current,
      confirmPinStored: () {
        reading.complete();
        return pin.future;
      },
    );
    await reading.future;
    final writes = storage.writes;
    await lock.clearForWalletReset().timeout(const Duration(seconds: 1));
    expect(await pending, isFalse);
    expect((await lock.read()).enabledIntent, isFalse);
    pin.complete(true);
    await pumpEventQueue();
    expect(storage.writes, writes);
    expect(storage.value, isNull);
  });

  test('reset waits for a paused PIN deletion already sent to storage', () async {
    await enable();
    await pause(byCode());
    final deleting = Completer<void>();
    final deleted = Completer<void>();
    final removal = removePin(() async {
      deleting.complete();
      expect(lock.snapshot.value.state!.enabledIntent, isFalse);
      await deleted.future;
    });
    await deleting.future;
    var cleared = false;
    final reset = lock.clearForWalletReset().then((_) => cleared = true);
    await pumpEventQueue();
    expect(cleared, isFalse);
    expect(storage.calls, isNot(contains('deleteAll')));
    deleted.complete();
    expect(await removal, isFalse); // Reset supersedes the completed removal.
    await reset;
    expect(cleared, isTrue);
    expect(storage.value, isNull);
  });

  test('S5 a confirmed record that vanishes while running is a protection error, not a fresh install', () async {
    await enable();
    storage.value = null;
    await expectLater(lock.read(), throwsA(isA<YubikeyStorageException>()));
  });

  test('S4 a stale recovery pause cannot apply after a newer disable during its final read', () async {
    await enable();
    final result = await pause(
      byCode(code, () async {
        storage.onRead = () {
          storage.onRead = null;
          final revision = (jsonDecode(storage.value!) as Map)['revision'] as int;
          storage.value = jsonEncode({
            'schemaVersion': 1,
            'revision': revision + 1,
            'enabledIntent': false,
            'pausedForExpiry': false,
            'credentials': [],
            'recovery': null,
          });
        };
        return true;
      }),
    );
    expect(result, isFalse);
    expect((await lock.read()).enabledIntent, isFalse);
  });
}
