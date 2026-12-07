import 'dart:async';

import 'package:coconut_wallet/app/bootstrap/migrated_install_cleanup.dart';
import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSharedPrefs extends Fake implements SharedPrefsRepository {
  _FakeSharedPrefs({required this.hasLaunchedBefore});

  final bool hasLaunchedBefore;
  final List<String> deletedKeys = [];

  @override
  bool getBool(String key) => key == SharedPrefKeys.kHasLaunchedBefore && hasLaunchedBefore;

  @override
  Future<void> deleteMultipleKeys(List<String> keys, {bool confirm = false}) async => deletedKeys.addAll(keys);
}

class _FakeSecureStorage extends Fake implements SecureStorageRepository {
  final List<String> calls = [];
  Object? deleteAllError;
  bool refuseLockDelete = false;
  bool loseLockDeleteReply = false;
  String? legacyLock;
  Completer<void>? waitingForProtectedData;

  @override
  Future<String?> read({required String key}) async {
    expect(key, SecureStorageKeys.yubikeyLock);
    calls.add('readLock');
    return legacyLock;
  }

  @override
  Future<void> delete({required String key}) async {
    expect(key, SecureStorageKeys.yubikeyLock);
    calls.add('deleteLock');
    if (refuseLockDelete) return; // The item is still present despite a successful platform reply.
    legacyLock = null;
    if (loseLockDeleteReply) throw StateError('reply lost');
  }

  @override
  Future<void> waitForProtectedData() async {
    calls.add('wait');
    await waitingForProtectedData?.future;
  }

  @override
  Future<void> deleteAll() async {
    calls.add('deleteAll');
    if (deleteAllError != null) throw deleteAllError!;
  }
}

void main() {
  late _FakeSecureStorage secureStorage;
  late int photoDeleteCount;

  setUp(() {
    secureStorage = _FakeSecureStorage()..legacyLock = 'carried-over device-only record';
    photoDeleteCount = 0;
  });

  MigratedInstallCleanup build({
    required bool hasLaunchedBefore,
    required bool realmExists,
    _FakeSharedPrefs? prefs,
    Future<bool> Function()? realmFileExists,
  }) {
    return MigratedInstallCleanup(
      sharedPrefs: prefs ?? _FakeSharedPrefs(hasLaunchedBefore: hasLaunchedBefore),
      secureStorage: secureStorage,
      lockService: YubikeyLockService.forTesting(
        repository: YubikeyLockRepository(storage: secureStorage),
        platform: YubikeyPlatform(),
      ),
      realmFileExists: realmFileExists ?? () async => realmExists,
      deleteWalletBackgroundPhotos: () async => photoDeleteCount++,
    );
  }

  test('첫 실행 기록은 있는데 Realm 파일이 없으면 잠금 해제를 기다린 뒤 앱 초기화와 같은 범위를 지운다', () async {
    final prefs = _FakeSharedPrefs(hasLaunchedBefore: true);

    final cleaned = await build(hasLaunchedBefore: true, realmExists: false, prefs: prefs).runIfNeeded();

    expect(cleaned, isTrue);
    expect(secureStorage.calls, ['wait', 'deleteAll', 'deleteLock', 'readLock']);
    expect(secureStorage.legacyLock, isNull);
    expect(photoDeleteCount, 1);
    expect(prefs.deletedKeys, SharedPrefKeys.keysToReset);
    expect(prefs.deletedKeys, isNot(contains(SharedPrefKeys.kHasLaunchedBefore)));
  });

  test('같은 기기에서 쓰던 설치(Realm 파일 있음)는 아무것도 지우지 않는다', () async {
    final prefs = _FakeSharedPrefs(hasLaunchedBefore: true);

    final cleaned = await build(hasLaunchedBefore: true, realmExists: true, prefs: prefs).runIfNeeded();

    expect(cleaned, isFalse);
    expect(secureStorage.calls, isEmpty);
    expect(secureStorage.legacyLock, isNotNull);
    expect(photoDeleteCount, 0);
    expect(prefs.deletedKeys, isEmpty);
  });

  test('처음 설치한 앱은 아무것도 지우지 않는다', () async {
    final prefs = _FakeSharedPrefs(hasLaunchedBefore: false);

    final cleaned = await build(hasLaunchedBefore: false, realmExists: false, prefs: prefs).runIfNeeded();

    expect(cleaned, isFalse);
    expect(secureStorage.calls, isEmpty);
    expect(secureStorage.legacyLock, isNotNull);
    expect(prefs.deletedKeys, isEmpty);
  });

  test('Keychain 정리가 실패해도 PIN 설정 여부를 지워 잠금 화면에 막히지 않게 한다', () async {
    final prefs = _FakeSharedPrefs(hasLaunchedBefore: true);
    secureStorage.deleteAllError = StateError('keychain unavailable');

    final cleaned = await build(hasLaunchedBefore: true, realmExists: false, prefs: prefs).runIfNeeded();

    expect(cleaned, isTrue);
    expect(prefs.deletedKeys, contains(SharedPrefKeys.kIsSetPin));
    expect(secureStorage.legacyLock, isNull);
    expect(secureStorage.calls, ['wait', 'deleteAll', 'deleteLock', 'readLock']);
  });

  test('a Realm appearing while protected data is locked prevents any deletion', () async {
    final prefs = _FakeSharedPrefs(hasLaunchedBefore: true);
    var realmExists = false;
    final unlocked = secureStorage.waitingForProtectedData = Completer<void>();
    final cleanup = build(
      hasLaunchedBefore: true,
      realmExists: false,
      prefs: prefs,
      realmFileExists: () async => realmExists,
    );
    final pending = cleanup.runIfNeeded();
    await pumpEventQueue();
    expect(secureStorage.calls, ['wait']);
    realmExists = true;
    unlocked.complete();

    expect(await pending, isFalse);
    expect(secureStorage.calls, ['wait']);
    expect(secureStorage.legacyLock, isNotNull);
    expect(photoDeleteCount, 0);
    expect(prefs.deletedKeys, isEmpty);
  });

  test('an unconfirmed lock deletion leaves the migration retryable before Realm is opened', () async {
    final prefs = _FakeSharedPrefs(hasLaunchedBefore: true);
    final cleanup = build(hasLaunchedBefore: true, realmExists: false, prefs: prefs);
    secureStorage.refuseLockDelete = true;

    await expectLater(cleanup.runIfNeeded(), throwsA(isA<YubikeyStorageException>()));
    expect(secureStorage.legacyLock, isNotNull);
    expect(prefs.deletedKeys, isEmpty);
    expect(photoDeleteCount, 0);

    secureStorage.refuseLockDelete = false;
    expect(await cleanup.runIfNeeded(), isTrue);
    expect(secureStorage.legacyLock, isNull);
    expect(prefs.deletedKeys, contains(SharedPrefKeys.kIsSetPin));
  });

  test('a lost lock delete reply is accepted only after confirming absence', () async {
    secureStorage.loseLockDeleteReply = true;
    final cleanup = build(hasLaunchedBefore: true, realmExists: false);
    expect(await cleanup.runIfNeeded(), isTrue);
    expect(secureStorage.calls, ['wait', 'deleteAll', 'deleteLock', 'readLock']);
    expect(secureStorage.legacyLock, isNull);
  });
}
