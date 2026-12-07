import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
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
  late FakeYubikeyNative native;
  late DateTime wall;
  late Duration elapsed;
  late YubikeyLockService lock;
  late String originalCode;

  YubikeyLockService restart() => YubikeyLockService.forTesting(
    repository: YubikeyLockRepository(storage: storage),
    platform: YubikeyPlatform.withRandom(Random(2)),
    now: () => wall,
    monotonicNow: () => elapsed,
  );

  YubikeyLockConfirmation key({Future<bool> Function()? authenticate, bool Function()? current}) =>
      YubikeyLockConfirmation.key(
        ios: testAlerts,
        authenticateLocal: authenticate ?? () async => true,
        isCurrent: current ?? () => true,
      );

  YubikeyLockConfirmation code(String value, {bool pin = true}) =>
      YubikeyLockConfirmation.recovery(code: value, authenticateLocal: () async => pin, isCurrent: () => true);

  YubikeyRegistration registered(int id) => (
    requestId: 'new-key',
    credentialId: Uint8List.fromList([id]),
    publicKeyCose: testCose,
    signCount: 0,
    transport: YubikeyTransport.usb,
  );

  String idOf(int id) => base64UrlEncode([id]);

  Future<bool> add(
    int id, {
    YubikeyLockConfirmation? confirmation,
    bool Function()? mayEnroll,
    Future<bool> Function()? confirmPinStored,
    Future<YubikeyRegistration> Function(List<Uint8List>)? register,
  }) => lock.addKey(
    confirmation ?? key(),
    mayEnroll: mayEnroll ?? () => true,
    confirmPinStored: confirmPinStored ?? () async => true,
    register: register ?? (_) async => registered(id),
  );

  Future<bool> remove(String id, [YubikeyLockConfirmation? confirmation]) =>
      lock.removeKey(confirmation ?? key(), credentialId: id);

  Future<bool> replace(
    Future<String?> Function(YubikeyRecoveryCode) reenter, [
    YubikeyLockConfirmation? confirmation,
  ]) => lock.replaceRecoveryCode(confirmation ?? key(), reenterCode: reenter);

  Future<({int failures, Duration wait})> status() => lock.recoveryStatus();

  setUp(() async {
    storage = FakeLockStorage();
    native = FakeYubikeyNative()..install();
    wall = DateTime.utc(2026, 12, 3);
    elapsed = Duration.zero;
    lock = restart();
    expect(
      await lock.enable(
        registration: const YubikeyRegisterRequest(ios: testAlerts),
        requirements: () => (subscriptionIsActive: true, hasPin: true, allHotWalletsBackedUp: true),
        isCurrent: () => true,
        authenticateLocal: () async => true,
        reenterCode: (draft) async => originalCode = draft.display,
      ),
      isTrue,
    );
  });

  test('adds at most five keys, sends all exclusions and assigns a vacant display number', () async {
    final first = await lock.read();
    expect(
      await add(
        1,
        register: (excluded) async {
          expect(excluded, [native.id]);
          return registered(1);
        },
      ),
      isTrue,
    );
    for (final i in [2, 3, 4]) {
      expect(await add(i), isTrue);
    }
    final calls = native.calls.length;
    expect(await add(5), isFalse);
    expect(native.calls, hasLength(calls));
    expect(await remove(idOf(2)), isTrue);
    expect(await add(5), isTrue);
    final keys = (await lock.read()).credentials;
    expect(keys.singleWhere((key) => key.key.id == idOf(5)).displayNumber, 3);
    expect((await lock.read()).recovery!.hash, first.recovery!.hash);
  });

  test('code confirmations for each key-only operation leave reads, writes, attempts and keys alone', () async {
    expect(await add(1), isTrue);
    final before = (storage.reads, storage.writes, storage.value, native.calls.length);
    expect(await add(2, confirmation: code(originalCode)), isFalse);
    expect(await remove(idOf(1), code(originalCode)), isFalse);
    expect(await replace((draft) async => draft.display, code(originalCode)), isFalse);
    expect((storage.reads, storage.writes, storage.value, native.calls.length), before);
    expect(await lock.disable(code(originalCode, pin: false)), isFalse);
    expect((await lock.read()).isEnabled, isTrue);
    expect(await lock.disable(code(originalCode)), isTrue);
  });

  test('target key and retained key can each authorize deletion of only the selected ID', () async {
    final original = (await lock.read()).credentials.single.key.id;
    expect(await remove(original), isFalse);
    expect(await add(1), isTrue);
    expect(await add(2), isTrue);
    expect(await remove(idOf(1)), isTrue); // Remain signed in with the original key.
    expect(await remove(original), isTrue); // Authorize removal with the target itself.
    expect((await lock.read()).credentials.map((key) => key.key.id), [idOf(2)]);
    expect(await lock.disable(key(), onlyIfSoleKey: original), isFalse);
    expect((await lock.read()).isEnabled, isTrue);
  });

  test('last-key confirmation rechecks that the displayed key is still the only key', () async {
    final original = (await lock.read()).credentials.single.key.id;
    expect(await add(1), isTrue);
    final before = storage.writes;
    expect(await lock.disable(key(), onlyIfSoleKey: original), isFalse);
    expect(storage.writes, before);
    expect((await lock.read()).credentials, hasLength(2));
  });

  test('failed deletion preserves the target key and its in-memory sign counter', () async {
    final original = (await lock.read()).credentials.single.key.id;
    expect(await add(1), isTrue);
    native.signCount = 3;
    storage.rejectWrite = true;
    await expectLater(remove(original), throwsA(isA<YubikeyStorageException>()));
    storage.rejectWrite = false;
    expect((await lock.read()).credentials.first.key.id, original);
    await expectLater(
      lock.authenticateKey(ios: testAlerts, isCurrent: () => true),
      throwsA(isA<YubikeyPlatformException>().having((e) => e.error, 'error', YubikeyError.invalidResponse)),
    );
  });

  test('addition stops on local refusal, duplicate, late entitlement loss and route departure', () async {
    final original = storage.value;
    expect(
      await add(
        1,
        confirmation: key(authenticate: () async => false),
        register: (_) async => throw StateError('register before local success'),
      ),
      isFalse,
    );
    await expectLater(
      add(
        1,
        register:
            (_) async => (
              requestId: 'duplicate',
              credentialId: native.id,
              publicKeyCose: native.cose,
              signCount: 0,
              transport: YubikeyTransport.nfc,
            ),
      ),
      throwsA(isA<YubikeyPlatformException>().having((e) => e.error, 'error', YubikeyError.alreadyRegistered)),
    );
    var allowed = true;
    expect(
      await add(
        1,
        mayEnroll: () => allowed,
        register: (_) async {
          allowed = false;
          return registered(1);
        },
      ),
      isFalse,
    );
    var current = true;
    expect(
      await add(
        1,
        confirmation: key(current: () => current),
        register: (_) async {
          current = false;
          return registered(1);
        },
      ),
      isFalse,
    );
    expect(storage.value, original);
    expect(await add(1), isTrue);
  });

  test('key checkpoint revision is accepted but another change during registration wins', () async {
    native.signCount = 3;
    expect(await add(1), isTrue);
    expect((await lock.read()).credentials.first.signCount, 3);
    native.signCount++;
    expect(
      await add(
        2,
        register: (_) async {
          native.signCount++;
          expect(await remove(idOf(1)), isTrue);
          return registered(2);
        },
      ),
      isFalse,
    );
    expect((await lock.read()).credentials, hasLength(1));
  });

  test('replacement cancels or refuses incomplete input without changing the previous code', () async {
    final before = storage.value;
    expect(await replace((_) async => null), isFalse);
    expect(await replace((_) async => 'short'), isFalse);
    expect(storage.value, before);
    expect(await lock.disable(code(originalCode)), isTrue);
  });

  test('replacement keeps the old code if storage still has the old record', () async {
    storage.rejectWrite = true;
    await expectLater(replace((draft) async => draft.display), throwsA(isA<YubikeyStorageException>()));
    storage.rejectWrite = false;
    expect(await lock.disable(code(originalCode)), isTrue);
  });

  test('lost acknowledgement is reconciled against the full expected record', () async {
    var confirmationReads = 0;
    storage.loseWriteReply = true;
    String? replacement;
    expect(
      await replace((draft) async {
        replacement = draft.display;
        storage.onWrite =
            () =>
                storage.onRead = () {
                  storage.failReads = confirmationReads++ == 0;
                };
        return replacement;
      }),
      isTrue,
    );
    expect(confirmationReads, 2);
    storage.onWrite = null;
    storage.onRead = null;
    storage.loseWriteReply = false;
    final snapshot = lock.snapshot.value;
    expect(snapshot.unreadable, isFalse);
    expect(snapshot.state!.recovery!.failures, 0);
    expect(await lock.disable(code(replacement!)), isTrue);
  });

  test('an unconfirmed write keeps the last state and publishes unreadable until retried', () async {
    final before = (await lock.read()).recovery!.hash;
    storage.loseWriteReply = true;
    storage.onWrite = () => storage.failReads = true;
    await expectLater(replace((draft) async => draft.display), throwsA(isA<YubikeyStorageException>()));
    final listenable = lock.snapshot;
    expect(listenable.value.unreadable, isTrue);
    expect(listenable.value.state!.recovery!.hash, before);
    storage.failReads = false;
    expect((await lock.read()).recovery!.hash, isNot(before));
    expect(listenable.value.unreadable, isFalse);
    await lock.clearForWalletReset();
    expect(listenable.value.state!.isEnabled, isFalse);
  });

  test('incorrect attempts, retry display and submission share a monotonic deadline', () async {
    final incorrect = '${originalCode[0] == 'A' ? 'B' : 'A'}${originalCode.substring(1)}';
    for (var i = 1; i <= 5; i++) {
      final attempt =
          i.isOdd ? lock.disable(code(incorrect)) : lock.pauseForExpiry(code(incorrect), isStillExpired: () => true);
      await expectLater(
        attempt,
        throwsA(isA<YubikeyRecoveryException>().having((e) => e.reason, 'reason', YubikeyRecoveryFailure.incorrect)),
      );
      expect(await status(), (failures: i, wait: Duration(seconds: i == 5 ? 30 : 0)));
    }
    final retryAt = wall.add(const Duration(seconds: 30));
    for (final delta in [const Duration(days: 1), const Duration(days: -2)]) {
      wall = retryAt.add(delta);
      elapsed += const Duration(seconds: 3);
      final remaining = const Duration(seconds: 30) - elapsed;
      expect(await status(), (failures: 5, wait: remaining));
      await expectLater(
        lock.disable(code(originalCode)),
        throwsA(isA<YubikeyRecoveryException>().having((e) => e.retryAfter, 'wait', remaining)),
      );
    }
    elapsed = const Duration(seconds: 30);
    expect(await lock.disable(code(originalCode, pin: false)), isFalse);
    expect(await status(), (failures: 5, wait: Duration.zero));
    expect(await lock.pauseForExpiry(key(), isStillExpired: () => true), isTrue);
    expect(await status(), (failures: 5, wait: Duration.zero));
    lock = restart();
    expect((await status()).wait, const Duration(hours: 1));
    elapsed += const Duration(hours: 1);
    expect(await status(), (failures: 5, wait: Duration.zero));
  });

  test('failure to refund a correct code leaves the reserved wait, until enrollment is cleared', () async {
    final wrong = '${originalCode[0] == 'A' ? 'B' : 'A'}${originalCode.substring(1)}';
    for (var i = 0; i < 4; i++) {
      await expectLater(lock.disable(code(wrong)), throwsA(isA<YubikeyRecoveryException>()));
    }
    storage.onWrite = () => storage.rejectWrite = true;
    await expectLater(lock.disable(code(originalCode)), throwsA(isA<YubikeyStorageException>()));
    storage.onWrite = null;
    storage.rejectWrite = false;
    expect(await status(), (failures: 5, wait: const Duration(seconds: 30)));
    await lock.clearForWalletReset();
    expect(await status(), (failures: 0, wait: Duration.zero));
    expect(
      await lock.enable(
        registration: const YubikeyRegisterRequest(ios: testAlerts),
        requirements: () => (subscriptionIsActive: true, hasPin: true, allHotWalletsBackedUp: true),
        isCurrent: () => true,
        authenticateLocal: () async => true,
        reenterCode: (draft) async => originalCode = draft.display,
      ),
      isTrue,
    );
    expect(await lock.disable(code(originalCode)), isTrue);
  });

  test('a different record with the expected revision is unreadable, not a confirmed write', () async {
    final before = lock.snapshot.value.state!;
    storage.loseWriteReply = true;
    storage.onWrite = () {
      storage.value = jsonEncode(YubikeyLockState.disabled(revision: before.revision + 1).toJson());
    };
    await expectLater(replace((draft) async => draft.display), throwsA(isA<YubikeyStorageException>()));
    expect(lock.snapshot.value.unreadable, isTrue);
    expect(lock.snapshot.value.state!.recovery!.hash, before.recovery!.hash);
  });

  test('addition waits for fresh PIN storage before allowing another queued mutation', () async {
    final check = Completer<bool>();
    final checking = Completer<void>();
    final before = storage.value;
    final adding = add(
      1,
      confirmPinStored: () {
        checking.complete();
        return check.future;
      },
    );
    await checking.future;
    var readReturned = false;
    final queued = lock.read().then((state) {
      readReturned = true;
      return state;
    });
    await pumpEventQueue();
    expect(readReturned, isFalse);
    check.complete(false);
    expect(await adding, isFalse);
    expect((await queued).credentials, hasLength(1));
    expect(storage.value, before);
  });

  test('only a wallet reset frees the queue while key addition waits for its PIN read', () async {
    final checking = Completer<void>();
    final check = Completer<bool>();
    final adding = add(
      1,
      confirmPinStored: () {
        checking.complete();
        return check.future;
      },
    );
    await checking.future;
    final writes = storage.writes;
    await lock.cancelPending();
    var readReturned = false;
    final queued = lock.read().then((state) {
      readReturned = true;
      return state;
    });
    await pumpEventQueue();
    expect(readReturned, isFalse);

    await lock.clearForWalletReset().timeout(const Duration(seconds: 1));
    expect(await adding, isFalse);
    expect((await queued).credentials, hasLength(1));
    expect((await lock.read()).enabledIntent, isFalse);
    check.complete(true);
    await pumpEventQueue();
    expect(storage.writes, writes);
    expect(storage.value, isNull);
  });

  test('initial enrollment and PIN removal can each win the lock queue without the loser overwriting it', () async {
    await lock.disable(key());
    var actualPin = true;
    var deletionCount = 0;
    Future<void> deletePin() async {
      deletionCount++;
      actualPin = false;
    }

    Future<bool> enroll(Future<String?> Function(YubikeyRecoveryCode) reenter) => lock.enable(
      registration: const YubikeyRegisterRequest(ios: testAlerts),
      requirements: () => (subscriptionIsActive: true, hasPin: true, allHotWalletsBackedUp: true),
      isCurrent: () => true,
      authenticateLocal: () async => true,
      confirmPinStored: () async => actualPin,
      reenterCode: reenter,
    );

    final draft = Completer<String>();
    final entered = Completer<String?>();
    final enrolling = enroll((value) {
      draft.complete(value.display);
      return entered.future;
    });
    final text = await draft.future;
    expect(
      await lock.removePin(authenticateLocal: () async => true, deletePin: (_) => deletePin(), isCurrent: () => true),
      isTrue,
    );
    entered.complete(text);
    expect(await enrolling, isFalse);
    expect((await lock.read()).isEnabled, isFalse);

    actualPin = true;
    final nextDraft = Completer<String>();
    final secondEntry = Completer<String?>();
    final secondEnrollment = enroll((value) {
      nextDraft.complete(value.display);
      return secondEntry.future;
    });
    final secondText = await nextDraft.future;
    final authStarted = Completer<void>();
    final pinResult = Completer<bool>();
    final removing = lock.removePin(
      authenticateLocal: () {
        authStarted.complete();
        return pinResult.future;
      },
      deletePin: (_) => deletePin(),
      isCurrent: () => true,
    );
    await authStarted.future;
    secondEntry.complete(secondText);
    expect(await secondEnrollment, isTrue);
    pinResult.complete(true);
    expect(await removing, isFalse);
    expect(deletionCount, 1);
    expect((await lock.read()).isEnabled, isTrue);
  });
}
