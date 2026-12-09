import 'dart:async';

import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/security/yubikey_expiry_notice.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_subscription.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../fixtures/yubikey/yubikey_fakes.dart';

class _NoticeKeychain extends TestFlutterSecureStoragePlatform {
  _NoticeKeychain() : super({});
  bool failReads = false;
  bool failWrites = false;
  final readKeys = <String>[];
  final nextReads = <String, Completer<String?>>{};
  int get reads => readKeys.length;

  @override
  Future<String?> read({required String key, required Map<String, String> options}) async {
    readKeys.add(key);
    if (failReads) throw PlatformException(code: 'KEYCHAIN_UNAVAILABLE');
    return nextReads.remove(key)?.future ?? super.read(key: key, options: options);
  }

  @override
  Future<void> write({required String key, required String value, required Map<String, String> options}) async {
    if (failWrites) throw PlatformException(code: 'KEYCHAIN_UNAVAILABLE');
    await super.write(key: key, value: value, options: options);
  }
}

class _Disk extends InMemorySharedPreferencesStore {
  _Disk() : super.withData({});

  Completer<void>? delay;
  Completer<void>? started;
  Completer<void>? stored;
  Completer<void>? acknowledge;
  bool reject = false;
  int writes = 0;
  Completer<void>? delayRemove;
  bool rejectClear = false;
  bool rejectRemove = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    writes++;
    started?.complete();
    await delay?.future;
    if (reject || (rejectClear && value == false)) return false;
    final saved = await super.setValue(valueType, key, value);
    if (value == true && stored != null) {
      stored!.complete();
      await acknowledge?.future;
    }
    return saved;
  }

  @override
  Future<bool> remove(String key) async {
    await delayRemove?.future;
    if (rejectRemove) throw StateError('Preference store is unavailable');
    return super.remove(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const expired = YubikeyExpiryBanner.expired;
  const renewal = YubikeyExpiryBanner.renewal;
  const expiredKey = SharedPrefKeys.kYubikeyExpirySeen;
  const renewalKey = SharedPrefKeys.kYubikeyRenewalSeen;
  late _Disk disk;
  late _NoticeKeychain keychain;
  late FakeLockStorage storage;
  late FakeEntitlementService premium;
  late YubikeySubscription subscription;
  late SharedPrefsRepository prefs;
  late YubikeyLockService lock;
  late YubikeyLockState enrolled;
  late ValueNotifier<YubikeyLockSnapshot> snapshot;

  setUp(() async {
    final network = NetworkType.currentNetworkType;
    NetworkType.setNetworkType(NetworkType.mainnet);
    addTearDown(() => NetworkType.setNetworkType(network));
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStoragePlatform.instance = keychain = _NoticeKeychain();
    disk = _Disk();
    SharedPreferencesStorePlatform.instance = disk;
    prefs = SharedPrefsRepository();
    await prefs.init();
    FakeYubikeyNative().install();
    storage = FakeLockStorage();
    final fixture = await testLock(storage);
    lock = fixture.service;
    enrolled = await lock.read();
    snapshot = ValueNotifier(lock.snapshot.value);
    premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.verifying));
    addTearDown(snapshot.dispose);
    addTearDown(premium.dispose);
    subscription = YubikeySubscription(premium);
    addTearDown(subscription.dispose);
  });

  void emit(PremiumStatus status) => premium.emit(PremiumState(status));

  YubikeyExpiryNotice observe({ValueListenable<YubikeyLockSnapshot>? records}) {
    final notice = YubikeyExpiryNotice(snapshot: records ?? snapshot, subscription: subscription);
    addTearDown(notice.dispose);
    return notice;
  }

  void update(YubikeyLockState? state, {bool unreadable = false}) =>
      snapshot.value = (state: state, unreadable: unreadable);

  test('entitlements never read or mutate the record and only confirmed eligible states have notices', () async {
    final notice = observe();
    final reads = storage.reads;
    final writes = storage.writes;
    for (final state in [null, const YubikeyLockState.disabled(), enrolled, enrolled.updated(pausedForExpiry: true)]) {
      update(state);
      for (final status in PremiumStatus.values) {
        emit(PremiumStatus.active);
        emit(status);
        final expected = switch (status) {
          PremiumStatus.expired when state?.isEnabled == true => expired,
          PremiumStatus.active when state?.pausedForExpiry == true => renewal,
          _ => null,
        };
        expect(notice.banner, expected);
        expect(notice.showDot, expected != null);
      }
    }
    update(enrolled);
    emit(PremiumStatus.expired);
    for (final status in [PremiumStatus.verifying, PremiumStatus.pending]) {
      emit(status);
      expect(notice.banner, expired);
      expect(notice.showDot, isTrue);
      expect(subscription.confirmsExpiry, isFalse);
    }
    emit(PremiumStatus.active);
    expect(notice.banner, isNull);
    update(enrolled, unreadable: true);
    expect(notice.banner, isNull);
    expect(notice.showDot, isFalse);
    expect(storage.reads, reads);
    expect(storage.writes, writes);
    expect(disk.writes, 0);
  });

  test('강제 켜기는 만료 안내를 해제하고 멈춘 잠금의 재개를 알리며 regtest에서는 안내를 숨긴다', () async {
    final notice = observe();
    emit(PremiumStatus.expired);
    expect(notice.banner, expired);
    await premium.setDebugOverride(true);
    expect(notice.banner, isNull);
    update(enrolled.updated(pausedForExpiry: true));
    expect(notice.banner, renewal);
    expect(notice.showDot, isTrue);
    await premium.setDebugOverride(false);
    expect(notice.banner, isNull);
    NetworkType.setNetworkType(NetworkType.regtest);
    final regtest = observe();
    emit(PremiumStatus.expired);
    update(enrolled);
    expect(regtest.banner, isNull);
    expect(regtest.showDot, isFalse);
    update(enrolled.updated(pausedForExpiry: true));
    expect(regtest.banner, isNull);
    expect(regtest.showDot, isFalse);
  });

  test('the banner stays after the confirmed write and the dot survives a rejected write', () async {
    emit(PremiumStatus.expired);
    final notice = observe();
    disk.reject = true;
    await notice.markVisible(expired, () => true);
    expect(notice.showDot, isTrue);
    disk.reject = false;
    await notice.markVisible(expired, () => false);
    expect(disk.writes, 1);
    await notice.markVisible(expired, () => true);
    expect(notice.showDot, isFalse);
    expect(notice.banner, expired);
    expect(observe().showDot, isFalse);
  });

  test('unknown status and an unobserved renewal cycle preserve seen until a real renewal', () async {
    await prefs.setBoolAndConfirm(expiredKey, true);
    final notice = observe();
    for (final status in [PremiumStatus.none, PremiumStatus.verifying, PremiumStatus.expired]) {
      emit(status);
      expect(notice.showDot, isFalse);
    }
    expect(notice.banner, expired);
    emit(PremiumStatus.active);
    await pumpEventQueue();
    expect(prefs.getBool(expiredKey), isFalse);
    emit(PremiumStatus.expired);
    expect(notice.showDot, isTrue);
  });

  for (final restartInExpiry in [false, true]) {
    test('a paused wallet gets a new renewal dot after observed expiry | restart $restartInExpiry', () async {
      await prefs.setBoolAndConfirm(expiredKey, true);
      await prefs.setBoolAndConfirm(renewalKey, true);
      if (restartInExpiry) update(enrolled.updated(pausedForExpiry: true));
      final notice = observe();
      if (!restartInExpiry) {
        emit(PremiumStatus.expired);
        expect(notice.showDot, isFalse);
        update(enrolled.updated(pausedForExpiry: true));
        emit(PremiumStatus.active);
        await pumpEventQueue();
        expect(notice.showDot, isTrue);
        await notice.markVisible(renewal, () => true);
        expect(notice.showDot, isFalse);
        expect(notice.banner, renewal);
      }
      emit(PremiumStatus.expired);
      await pumpEventQueue();
      expect(notice.banner, isNull);
      expect(prefs.getBool(renewalKey), isFalse);
      emit(PremiumStatus.active);
      expect(notice.showDot, isTrue);
      expect(notice.banner, renewal);
    });
  }

  test(
    'a reset clears both keys after an in-flight seen write and rejects queued visibility from that wallet',
    () async {
      expect(SharedPrefKeys.keysToReset, containsAll([expiredKey, renewalKey]));
      await prefs.setBoolAndConfirm(renewalKey, true);
      emit(PremiumStatus.expired);
      final notice = observe(records: lock.snapshot);
      disk.started = Completer<void>();
      disk.delay = Completer<void>();
      final seen = notice.markVisible(expired, () => true);
      await disk.started!.future;
      expect(notice.showDot, isTrue);
      final queued = notice.markVisible(expired, () => true);
      await prefs.deleteSharedPrefsWithKey(expiredKey);
      await lock.clearForWalletReset();
      expect(notice.banner, isNull);
      disk.delay!.complete();
      await seen;
      await queued;
      await pumpEventQueue();
      await prefs.sharedPrefs.reload();
      expect(prefs.isContainsKey(expiredKey), isFalse);
      expect(prefs.isContainsKey(renewalKey), isFalse);
      expect(disk.writes, 2);
    },
  );

  test('late confirmation of an older cycle never hides the new expiry dot', () async {
    emit(PremiumStatus.expired);
    final notice = observe();
    disk.started = Completer<void>();
    disk.delay = Completer<void>();
    disk.delayRemove = Completer<void>();
    final seen = notice.markVisible(expired, () => true);
    await disk.started!.future;
    emit(PremiumStatus.active);
    emit(PremiumStatus.expired);
    expect(notice.showDot, isTrue);
    disk.delay!.complete();
    await seen;
    expect(notice.showDot, isTrue);
    disk.delayRemove!.complete();
    await pumpEventQueue();
    expect(notice.showDot, isTrue);
    expect(prefs.getBool(expiredKey), isFalse);
  });

  for (final rejectBoth in [false, true]) {
    test('PR6-2 a failed renewal marker deletion converges before relaunch | both $rejectBoth', () async {
      await prefs.persistBool(renewalKey, true);
      update(enrolled.updated(pausedForExpiry: true));
      emit(PremiumStatus.active);
      final notice = observe();
      expect(notice.showDot, isFalse);
      disk.rejectRemove = true;
      disk.rejectClear = rejectBoth;
      emit(PremiumStatus.expired);
      await pumpEventQueue();
      if (rejectBoth) {
        await prefs.sharedPrefs.reload();
        expect(prefs.getBool(renewalKey), isTrue);
        disk.rejectClear = false;
      }
      emit(PremiumStatus.active);
      expect(notice.showDot, isTrue);
      await pumpEventQueue();
      await prefs.sharedPrefs.reload();
      expect(prefs.getBool(renewalKey), isFalse);
      expect(observe().showDot, isTrue);
    });
  }

  test('PR6-2 r2 the renewal dot survives restart when the old seen record could not be invalidated', () async {
    await prefs.persistBool(renewalKey, true);
    update(enrolled.updated(pausedForExpiry: true));
    emit(PremiumStatus.active);
    final beforeRestart = YubikeyExpiryNotice(snapshot: snapshot, subscription: subscription);
    try {
      expect(beforeRestart.showDot, isFalse);
      disk.rejectRemove = disk.reject = true;
      emit(PremiumStatus.expired);
      await pumpEventQueue();
      await prefs.sharedPrefs.reload();
      expect(prefs.getBool(renewalKey), isTrue);
    } finally {
      beforeRestart.dispose();
    }

    emit(PremiumStatus.verifying);
    final afterRestart = observe();
    expect(afterRestart.showDot, isFalse);
    emit(PremiumStatus.active);
    await pumpEventQueue();
    expect(afterRestart.showDot, isTrue);
    expect(afterRestart.banner, renewal);
    disk.rejectRemove = disk.reject = false;
    await afterRestart.markVisible(renewal, () => true);
    expect(afterRestart.showDot, isFalse);
    final nextRestart = observe();
    await pumpEventQueue();
    expect(nextRestart.showDot, isFalse);
  });

  test('PR6-2 r2 expiry invalidation survives a lost acknowledgement ahead of it', () async {
    update(enrolled.updated(pausedForExpiry: true));
    emit(PremiumStatus.active);
    final beforeRestart = YubikeyExpiryNotice(snapshot: snapshot, subscription: subscription);
    disk.stored = Completer<void>();
    disk.acknowledge = Completer<void>();
    final seen = beforeRestart.markVisible(renewal, () => true);
    try {
      await disk.stored!.future;
      emit(PremiumStatus.expired);
      await pumpEventQueue();
      await prefs.sharedPrefs.reload();
      expect(prefs.getBool(renewalKey), isTrue);
    } finally {
      beforeRestart.dispose();
    }

    try {
      emit(PremiumStatus.verifying);
      final afterRestart = observe();
      emit(PremiumStatus.active);
      await pumpEventQueue();
      expect(afterRestart.showDot, isTrue);
    } finally {
      disk.acknowledge!.complete();
      await seen;
      await pumpEventQueue();
    }
  });

  test('PR6-2 r2 seeing renewal retries its pending invalidation when storage recovers', () async {
    await prefs.persistBool(renewalKey, true);
    update(enrolled.updated(pausedForExpiry: true));
    emit(PremiumStatus.active);
    final notice = observe();
    disk.rejectRemove = disk.reject = true;
    emit(PremiumStatus.expired);
    await pumpEventQueue();
    emit(PremiumStatus.active);
    await pumpEventQueue();
    expect(notice.showDot, isTrue);
    disk.rejectRemove = disk.reject = false;
    await notice.markVisible(renewal, () => true);
    expect(notice.showDot, isFalse);
    expect(prefs.getBool(renewalKey), isTrue);
  });

  for (final kind in [expired, renewal]) {
    for (final trigger in ['launch', 'resume', 'visibility']) {
      test('PR6-2 r3 a failed ${kind.name} record read is reconciled on $trigger', () async {
        await prefs.persistBool(kind.seenKey, true);
        final checkpoint =
            kind == renewal ? SecureStorageKeys.yubikeyRenewalInvalidated : SecureStorageKeys.yubikeyExpiryInvalidated;
        keychain.data[checkpoint] = 'unseen';
        keychain.failReads = true;
        if (kind == renewal) update(enrolled.updated(pausedForExpiry: true));
        emit(kind == renewal ? PremiumStatus.active : PremiumStatus.expired);
        final notice = observe();
        await pumpEventQueue();
        expect(keychain.reads, greaterThan(0));

        keychain.failReads = false;
        switch (trigger) {
          case 'launch':
            // A persisted indistinguishable old "seen" value must be checked during launch.
            await Future<void>.delayed(const Duration(milliseconds: 500));
          case 'resume':
            TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
            TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          case 'visibility':
            await notice.markVisible(kind, () => true);
        }
        await pumpEventQueue();
        expect(notice.showDot, trigger != 'visibility');
        expect(prefs.getBool(kind.seenKey), trigger == 'visibility');
        expect(keychain.data[checkpoint], isNull);
        if (trigger != 'visibility') await notice.markVisible(kind, () => true);
        final relaunched = observe();
        await pumpEventQueue();
        expect(relaunched.showDot, isFalse);
      });
    }
  }

  for (final forRenewal in [false, true]) {
    test('PR6-2 r3 a resume retries a failed invalidation | renewal $forRenewal', () async {
      final kind = forRenewal ? renewal : expired;
      await prefs.persistBool(kind.seenKey, true);
      if (forRenewal) update(enrolled.updated(pausedForExpiry: true));
      emit(forRenewal ? PremiumStatus.active : PremiumStatus.expired);
      final notice = observe();
      await pumpEventQueue();
      expect(notice.showDot, isFalse);
      disk.rejectRemove = disk.reject = keychain.failWrites = true;
      emit(forRenewal ? PremiumStatus.expired : PremiumStatus.active);
      await pumpEventQueue();
      disk.rejectRemove = disk.reject = keychain.failWrites = false;
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await pumpEventQueue();
      expect(prefs.getBool(kind.seenKey), isFalse);
    });
  }

  for (final kind in [expired, renewal]) {
    test('PR6-2 r5 a hung record read cannot block acknowledging ${kind.name}', () async {
      final other = kind == expired ? renewal : expired;
      final hung = keychain.nextReads[other.invalidationKey] = Completer<String?>();
      if (kind == renewal) update(enrolled.updated(pausedForExpiry: true));
      emit(kind == renewal ? PremiumStatus.active : PremiumStatus.expired);
      final notice = observe();
      try {
        await pumpEventQueue();
        expect(keychain.readKeys, contains(other.invalidationKey));
        expect(notice.showDot, isTrue);
        final seen = notice.markVisible(kind, () => true);
        await pumpEventQueue();
        expect(notice.showDot, isFalse);
        expect(prefs.getBool(kind.seenKey), isTrue);
        await seen;
      } finally {
        hung.complete(null);
        await pumpEventQueue();
      }
    });

    test('PR6-2 r5 resume replaces a hung ${kind.name} read and drops both stale replies', () async {
      final checkpoint = kind.invalidationKey;
      await prefs.persistBool(kind.seenKey, true);
      keychain.data[checkpoint] = 'unseen';
      final first = keychain.nextReads[checkpoint] = Completer<String?>();
      if (kind == renewal) update(enrolled.updated(pausedForExpiry: true));
      emit(kind == renewal ? PremiumStatus.active : PremiumStatus.expired);
      final notice = observe();
      final binding = TestWidgetsFlutterBinding.instance;
      void resume() {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }

      try {
        await pumpEventQueue();
        expect(notice.showDot, isFalse);
        final second = keychain.nextReads[checkpoint] = Completer<String?>();
        try {
          resume();
          await pumpEventQueue();
          expect(keychain.readKeys.where((key) => key == checkpoint), hasLength(2));
          expect(notice.showDot, isFalse);

          resume();
          await pumpEventQueue();
          expect(keychain.readKeys.where((key) => key == checkpoint), hasLength(3));
          expect(notice.showDot, isTrue);
          expect(keychain.data[checkpoint], isNull);
          await notice.markVisible(kind, () => true);
        } finally {
          second.complete('unseen');
          first.complete('unseen');
          await pumpEventQueue();
        }
        expect(notice.showDot, isFalse);
        expect(prefs.getBool(kind.seenKey), isTrue);
        expect(keychain.data[checkpoint], isNull);
      } finally {
        if (!first.isCompleted) first.complete('unseen');
        await pumpEventQueue();
      }
    });
  }

  test('PR6-2 a malformed notice preference is treated as unseen', () async {
    await prefs.sharedPrefs.setString(expiredKey, 'invalid old value');
    emit(PremiumStatus.expired);
    expect(observe().showDot, isTrue);
  });
}
