import 'package:coconut_wallet/app/bootstrap/migrated_install_cleanup.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSharedPrefs extends Fake implements SharedPrefsRepository {
  _FakeSharedPrefs({required this.hasLaunchedBefore});

  final bool hasLaunchedBefore;
  final List<String> deletedKeys = [];

  @override
  bool getBool(String key) => key == SharedPrefKeys.kHasLaunchedBefore && hasLaunchedBefore;

  @override
  Future<void> deleteMultipleKeys(List<String> keys) async => deletedKeys.addAll(keys);
}

class _FakeSecureStorage extends Fake implements SecureStorageRepository {
  final List<String> calls = [];
  Object? deleteAllError;

  @override
  Future<void> waitForProtectedData() async => calls.add('wait');

  @override
  Future<void> deleteAll() async {
    calls.add('deleteAll');
    if (deleteAllError != null) throw deleteAllError!;
  }
}

void main() {
  late _FakeSecureStorage secureStorage;
  late int photoDeleteCount;
  late List<String> goalReminderCalls;

  setUp(() {
    secureStorage = _FakeSecureStorage();
    photoDeleteCount = 0;
    goalReminderCalls = [];
  });

  MigratedInstallCleanup build({required bool hasLaunchedBefore, required bool realmExists, _FakeSharedPrefs? prefs}) {
    return MigratedInstallCleanup(
      sharedPrefs: prefs ?? _FakeSharedPrefs(hasLaunchedBefore: hasLaunchedBefore),
      secureStorage: secureStorage,
      realmFileExists: () async => realmExists,
      deleteWalletBackgroundPhotos: () async => photoDeleteCount++,
      beginGoalReminderReset: () async => goalReminderCalls.add('begin'),
      resetGoalReminders: () async => goalReminderCalls.add('reset'),
    );
  }

  test('첫 실행 기록은 있는데 Realm 파일이 없으면 잠금 해제를 기다린 뒤 앱 초기화와 같은 범위를 지운다', () async {
    final prefs = _FakeSharedPrefs(hasLaunchedBefore: true);

    final cleaned = await build(hasLaunchedBefore: true, realmExists: false, prefs: prefs).runIfNeeded();

    expect(cleaned, isTrue);
    expect(secureStorage.calls, ['wait', 'deleteAll']);
    expect(photoDeleteCount, 1);
    expect(prefs.deletedKeys, SharedPrefKeys.keysToReset);
    // 옮겨 온 모으기 알림 예약도 지운다(키를 지우기 전에 표시, 지운 뒤에 예약 취소)
    expect(goalReminderCalls, ['begin', 'reset']);
    expect(prefs.deletedKeys, isNot(contains(SharedPrefKeys.kHasLaunchedBefore)));
  });

  test('같은 기기에서 쓰던 설치(Realm 파일 있음)는 아무것도 지우지 않는다', () async {
    final prefs = _FakeSharedPrefs(hasLaunchedBefore: true);

    final cleaned = await build(hasLaunchedBefore: true, realmExists: true, prefs: prefs).runIfNeeded();

    expect(cleaned, isFalse);
    expect(secureStorage.calls, isEmpty);
    expect(photoDeleteCount, 0);
    expect(prefs.deletedKeys, isEmpty);
  });

  test('처음 설치한 앱은 아무것도 지우지 않는다', () async {
    final prefs = _FakeSharedPrefs(hasLaunchedBefore: false);

    final cleaned = await build(hasLaunchedBefore: false, realmExists: false, prefs: prefs).runIfNeeded();

    expect(cleaned, isFalse);
    expect(secureStorage.calls, isEmpty);
    expect(prefs.deletedKeys, isEmpty);
  });

  test('Keychain 정리가 실패해도 PIN 설정 여부를 지워 잠금 화면에 막히지 않게 한다', () async {
    final prefs = _FakeSharedPrefs(hasLaunchedBefore: true);
    secureStorage.deleteAllError = StateError('keychain unavailable');

    final cleaned = await build(hasLaunchedBefore: true, realmExists: false, prefs: prefs).runIfNeeded();

    expect(cleaned, isTrue);
    expect(prefs.deletedKeys, contains(SharedPrefKeys.kIsSetPin));
  });
}
