import 'dart:async';
import 'dart:io';

import 'package:coconut_wallet/app.dart' show AppEntryFlow;
import 'package:coconut_wallet/constants/realm_constants.dart';
import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/view_model/onboarding/start_view_model.dart';
import 'package:coconut_wallet/providers/visibility_provider.dart';
import 'package:coconut_wallet/providers/wallet_appearance_provider.dart';
import 'package:coconut_wallet/repository/realm/migration/migration.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/realm_manager.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/wallet_appearance_repository.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/app_version_service.dart';
import 'package:coconut_wallet/services/goal_reminder/goal_reminder.dart';
import 'package:coconut_wallet/services/model/response/app_version_response.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/services/wallet/wallet_background_photo_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:realm/realm.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../fixtures/yubikey/yubikey_fakes.dart';

enum _CommitFault { rollback, lostReply }

class _FaultingRealm extends Realm {
  _FaultingRealm(super.config);
  _CommitFault? nextWrite;

  @override
  T write<T>(T Function() operation) {
    final fault = nextWrite;
    nextWrite = null;
    final result = super.write(() {
      final value = operation();
      if (fault == _CommitFault.rollback) throw StateError('commit refused');
      return value;
    });
    if (fault == _CommitFault.lostReply) throw StateError('commit reply lost');
    return result;
  }
}

class _ReminderScheduler extends Fake implements GoalReminderScheduler {
  @override
  Future<void> cancel() async {}
}

class _UnreadablePhotoDirectory extends Fake implements Directory {
  _UnreadablePhotoDirectory(this.path);

  @override
  final String path;
  @override
  Future<bool> exists() async => true;
  @override
  Stream<FileSystemEntity> list({bool recursive = false, bool followLinks = true}) =>
      Stream.error(PathAccessException(path, const OSError('Permission denied', 13)));
}

class _PreferencesBackend extends InMemorySharedPreferencesStore {
  _PreferencesBackend() : super.empty();
  String? reject;
  bool denyReads = false;
  bool loseInstallReply = false;
  bool loseNextRead = false;
  @override
  Future<Map<String, Object>> getAll() async {
    if (loseNextRead) {
      loseNextRead = false;
      throw StateError('snapshot unavailable');
    }
    if (denyReads) throw StateError('preferences unavailable');
    return super.getAll();
  }

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == 'flutter.$reject') return false;
    final result = await super.setValue(type, key, value);
    if (loseInstallReply && key == 'flutter.${SharedPrefKeys.kHasLaunchedBefore}') {
      loseInstallReply = false;
      loseNextRead = true;
      throw StateError('lost acknowledgement');
    }
    return result;
  }
}

class _NoUpdate extends Fake implements AppVersion {
  @override
  Future<dynamic> getLatestAppVersion() async => AppVersionResponse(latestVersion: '1.0.0');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final prefs = SharedPrefsRepository();
  const secureStorage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  const key = SecureStorageKeys.yubikeyLock;
  late List<String> calls;
  late Map<String, String> items;
  Completer<void>? gate;
  bool rejectDelete = false;
  bool rejectBulk = false;
  bool loseBulkReply = false;
  Completer<void>? writeReply;
  Completer<void>? didWrite;
  Future<void> Function()? onBulk;
  Future<void> Function()? beforePinReply;
  late Directory documents;
  late RealmManager db;
  Configuration config({bool readOnly = false}) => Configuration.local(
    realmAllSchemas,
    path: '${documents.path}/wallet.realm',
    schemaVersion: kRealmVersion,
    isReadOnly: readOnly,
    migrationCallback: readOnly ? null : defaultMigration,
  );
  void reopenRealm({bool readOnly = false}) {
    db.dispose();
    db = RealmManager.withRealm(Realm(config(readOnly: readOnly)));
  }

  bool walletRowExists() => db.realm.find<RealmIntegerId>('wallet') != null;
  RealmWalletReset? journal() => db.realm.find<RealmWalletReset>(0);

  const secret = 'hot_wallet_secret_fixture';
  void addMetadata() =>
      db.realm.add(RealmHotWalletMetadata(1, secret, '12345678', 'path', 0, true, false, DateTime.utc(2026), 'active'));
  void addWallet() => db.realm.add(RealmWalletBase(1, 0, 0, 'descriptor', 'wallet', 'singleSignature'));
  void addDraft() => db.realm.add(RealmTransactionDraft(1, 1, DateTime.utc(2026), 1, false));
  Iterable<String> deletions() => calls.where((call) => call.startsWith('delete'));

  Future<bool> enroll() => YubikeyLockService.instance.enable(
    registration: const YubikeyRegisterRequest(ios: testAlerts),
    requirements: () => (subscriptionIsActive: true, hasPin: true, allHotWalletsBackedUp: true),
    isCurrent: () => true,
    authenticateLocal: () async => true,
    reenterCode: (draft) async => draft.display,
  );

  StartViewModel startup(AuthProvider auth) =>
      StartViewModel(VisibilityProvider(db), auth, AnalyticsService(null, true), appVersionRepository: _NoUpdate());
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await prefs.init();
    calls = [];
    items = {key: 'old or corrupt keychain item', kSecureStoragePinKey: 'old PIN'};
    gate = null;
    rejectDelete = false;
    rejectBulk = false;
    loseBulkReply = false;
    writeReply = null;
    didWrite = null;
    onBulk = null;
    beforePinReply = null;
    documents = Directory.systemTemp.createTempSync('coconut-yubikey-delta');
    addTearDown(() => documents.deleteSync(recursive: true));
    db = RealmManager.withRealm(_FaultingRealm(config()));
    db.realm.write(() => db.realm.add(RealmIntegerId('wallet', 1)));
    addTearDown(() => db.dispose());
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => documents.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/local_auth'),
      (call) async => call.method == 'getAvailableBiometrics' ? <String>[] : false,
    );
    PackageInfo.setMockInitialValues(
      appName: 'test',
      packageName: 'test',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final oldScheduler = GoalReminderScheduler.instance;
    GoalReminderScheduler.instance = _ReminderScheduler();
    addTearDown(() => GoalReminderScheduler.instance = oldScheduler);
    messenger.setMockMethodCallHandler(secureStorage, (call) async {
      final item = call.arguments['key'] as String?;
      calls.add(item == null ? call.method : '${call.method} $item');
      switch (call.method) {
        case 'deleteAll': // Models the iOS accessibility-filtered bulk erase.
          await onBulk?.call();
          if (rejectBulk) throw PlatformException(code: 'LOCKED');
          items.removeWhere((name, _) => name != key);
          if (loseBulkReply) throw PlatformException(code: 'LOST_REPLY');
          return null;
        case 'delete':
          if (rejectDelete) throw PlatformException(code: 'LOCKED');
          await gate?.future;
          items.remove(item);
          return null;
        case 'containsKey':
          return items.containsKey(item);
        case 'write':
          items[item!] = call.arguments['value'] as String;
          didWrite?.complete();
          await writeReply?.future;
          return null;
        case 'read':
          final value = items[item];
          if (item == kSecureStoragePinKey) await beforePinReply?.call();
          return value;
        default:
          throw MissingPluginException();
      }
    });
  });

  test('first launch marker and pending lock read wait for the device-bound keychain item to be erased', () async {
    final provider = VisibilityProvider(db);
    expect(provider.hasLaunchedBefore, isFalse);
    expect(calls, isEmpty);
    gate = Completer<void>();
    final first = provider.setHasLaunchedBefore();
    final read = YubikeyLockService.instance.read();
    await pumpEventQueue();
    expect(calls, ['deleteAll', 'delete $key']);
    expect(prefs.getBool(SharedPrefKeys.kHasLaunchedBefore), isFalse);
    gate!.complete();
    await first;
    expect((await read).enabledIntent, isFalse);
    expect(prefs.getBool(SharedPrefKeys.kHasLaunchedBefore), isTrue);
    expect(calls, ['deleteAll', 'delete $key', 'read $key']);
    final update = VisibilityProvider(db);
    expect(update.hasLaunchedBefore, isTrue);
    expect(calls, hasLength(3));
    provider.dispose();
    update.dispose();
  });

  test('first launch can retry after explicit keychain deletion fails; no install marker is saved early', () async {
    rejectDelete = true;
    final provider = VisibilityProvider(db);
    await expectLater(provider.setHasLaunchedBefore(), throwsA(isA<YubikeyStorageException>()));
    expect(prefs.getBool(SharedPrefKeys.kHasLaunchedBefore), isFalse);
    expect(items.containsKey(key), isTrue);
    rejectDelete = false;
    await provider.setHasLaunchedBefore();
    expect(prefs.getBool(SharedPrefKeys.kHasLaunchedBefore), isTrue);
    expect(items.containsKey(key), isFalse);
    provider.dispose();
  });

  test('forgotten PIN reset deletes the device-bound item even when bulk deletion cannot see it', () async {
    final provider = AuthProvider(realmManager: db);
    await provider.resetPassword();
    expect(items, isEmpty);
    expect(calls.where((call) => call.startsWith('delete')), ['deleteAll', 'delete $key']);
    expect((await YubikeyLockService.instance.read()).enabledIntent, isFalse);
    provider.dispose();
  });

  for (final delete in [false, true]) {
    test('Round 10: a PIN read overtaken by ${delete ? 'deletion' : 'creation'} is unknown', () async {
      final auth = AuthProvider(realmManager: db);
      addTearDown(auth.dispose);
      if (!delete) items.remove(kSecureStoragePinKey);
      final started = Completer<void>();
      final reply = Completer<void>();
      beforePinReply = () {
        started.complete();
        return reply.future;
      };
      final pending = auth.readPinStored();
      await started.future;
      if (delete) {
        await auth.deletePin();
      } else {
        await auth.savePinSet('new PIN hash', 4);
      }
      beforePinReply = null;
      reply.complete();
      expect(await pending, PinStored.unknown);
      expect(await auth.readPinStored(), delete ? PinStored.absent : PinStored.present);
    });
  }

  test('Round 10: a PIN read started during wallet reset is unknown', () async {
    final auth = AuthProvider(realmManager: db);
    addTearDown(auth.dispose);
    final started = Completer<void>();
    final clearStorage = Completer<void>();
    onBulk = () {
      started.complete();
      return clearStorage.future;
    };
    final reset = auth.resetPassword();
    await started.future;
    try {
      expect(await auth.readPinStored(), PinStored.unknown);
    } finally {
      clearStorage.complete();
      await reset;
    }
    expect(await auth.readPinStored(), PinStored.absent);
  });
  test('a failed first-launch marker is reloaded from disk and a rebuilt provider can retry', () async {
    final backend = _PreferencesBackend()..reject = SharedPrefKeys.kHasLaunchedBefore;
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesStorePlatform.instance = backend;
    await prefs.init();
    await expectLater(VisibilityProvider(db).setHasLaunchedBefore(), throwsA(anything));
    expect((await backend.getAll()).containsKey('flutter.${SharedPrefKeys.kHasLaunchedBefore}'), isFalse);
    expect(VisibilityProvider(db).hasLaunchedBefore, isFalse);
    await expectLater(YubikeyLockService.instance.read(), throwsA(isA<YubikeyStorageException>()));
    backend.reject = null;
    final rebuilt = VisibilityProvider(db);
    await rebuilt.setHasLaunchedBefore();
    expect(rebuilt.hasLaunchedBefore, isTrue);
    expect((await YubikeyLockService.instance.read()).enabledIntent, isFalse);
  });

  test('startup cannot trust the first-launch cache after its write and reload both failed', () async {
    final backend = _PreferencesBackend()..reject = SharedPrefKeys.kHasLaunchedBefore;
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesStorePlatform.instance = backend;
    await prefs.init();
    backend.denyReads = true;
    await expectLater(VisibilityProvider(db).setHasLaunchedBefore(), throwsStateError);
    final startup = StartViewModel(
      VisibilityProvider(db),
      AuthProvider(realmManager: db),
      AnalyticsService(null, true),
      appVersionRepository: _NoUpdate(),
    );
    await startup.ensureVersionChecked();
    await expectLater(startup.determineStartScreen(), throwsA(isA<StartupCleanupException>()));
    backend.denyReads = false;
    backend.reject = null;
    expect(await startup.determineStartScreen(), AppEntryFlow.main);
    expect((await backend.getAll())['flutter.${SharedPrefKeys.kHasLaunchedBefore}'], true);
    expect(calls.where((c) => c == 'deleteAll'), hasLength(2));
  });

  test('a reset must persist its intent before the first destructive step', () async {
    reopenRealm(readOnly: true);
    await expectLater(AuthProvider(realmManager: db).resetPassword(), throwsA(isA<RealmException>()));
    expect(calls.where((call) => call.startsWith('delete')), isEmpty);
    expect(items, hasLength(2));
    reopenRealm();
    expect(journal(), isNull);
    expect(walletRowExists(), isTrue);
  });

  test('a PIN reset interrupted after secure bulk deletion resumes at startup before wallet entry', () async {
    await prefs.setBool(SharedPrefKeys.kHasLaunchedBefore, true);
    await prefs.setBool(SharedPrefKeys.kIsSetPin, true);
    await prefs.setInt(SharedPrefKeys.kWalletCount, 1);
    rejectDelete = true;
    await expectLater(AuthProvider(realmManager: db).resetPassword(), throwsA(isA<YubikeyStorageException>()));
    expect(items.containsKey(kSecureStoragePinKey), isFalse);
    expect(items.containsKey(key), isTrue);
    await prefs.sharedPrefs.reload();
    rejectDelete = false;
    reopenRealm();
    expect(journal(), isNotNull);
    final reopened = AuthProvider(realmManager: db);
    final visibility = VisibilityProvider(db);
    final startup = StartViewModel(
      visibility,
      reopened,
      AnalyticsService(null, true),
      appVersionRepository: _NoUpdate(),
    );
    await startup.ensureVersionChecked();
    expect(await startup.determineStartScreen(), AppEntryFlow.main);
    expect(items, isEmpty);
    expect(reopened.isSetPin, isFalse);
    expect(walletRowExists(), isFalse);
    expect(journal(), isNull);
    expect(visibility.walletCount, 0);
    await prefs.sharedPrefs.reload();
    expect(prefs.getBool(SharedPrefKeys.kIsSetPin), isFalse);
    expect(calls.where((c) => c == 'deleteAll'), hasLength(2));
  });
  test('partial secure erasure survives reopening with only the pre-reset preferences on disk', () async {
    final oldPreferences = <String, Object>{
      SharedPrefKeys.kHasLaunchedBefore: true,
      SharedPrefKeys.kIsSetPin: true,
      SharedPrefKeys.kWalletCount: 1,
    };
    SharedPreferences.setMockInitialValues(oldPreferences);
    await prefs.init();
    db.realm.write(() {
      addWallet();
      addMetadata();
      addDraft();
    });
    items[secret] = 'fixture';
    onBulk = () async {
      final reader = Realm(config());
      try {
        expect(reader.all<RealmWalletReset>().length, 1);
        expect(reader.all<RealmWalletBase>(), isEmpty);
        expect(reader.all<RealmHotWalletMetadata>(), isEmpty);
        expect(reader.all<RealmTransactionDraft>(), isEmpty);
        reader.write(() => reader.add(RealmWalletBase(2, 0, 0, 'late', 'wallet', 'singleSignature')));
      } finally {
        reader.close();
      }
      onBulk = null;
    };
    rejectDelete = true;
    await expectLater(AuthProvider(realmManager: db).resetPassword(), throwsA(isA<YubikeyStorageException>()));
    expect(items.containsKey(kSecureStoragePinKey), isFalse);
    expect(walletRowExists(), isFalse);
    reopenRealm();
    expect(journal(), isNotNull);
    // UserDefaults can acknowledge a write while its old snapshot remains on disk.
    SharedPreferences.setMockInitialValues(oldPreferences);
    await prefs.init();
    rejectDelete = false;
    final vm = startup(AuthProvider(realmManager: db));
    await vm.ensureVersionChecked();
    expect(await vm.determineStartScreen(), AppEntryFlow.main);
    expect(items, isEmpty);
    expect(db.realm.all<RealmWalletBase>(), isEmpty);
    expect(journal(), isNull);
    expect(walletRowExists(), isFalse);
  });

  test('S1 rollback then normal PIN removal preserves the hot wallet on reopening', () async {
    await prefs.setBool(SharedPrefKeys.kHasLaunchedBefore, true);
    db.realm.write(() {
      addWallet();
      addMetadata();
    });
    items[secret] = 'fixture';
    (db.realm as _FaultingRealm).nextWrite = _CommitFault.rollback;
    final auth = AuthProvider(realmManager: db);
    await expectLater(auth.resetPassword(), throwsStateError);
    expect(calls, isEmpty);
    await auth.deletePin();
    reopenRealm();
    expect(journal(), isNull);
    final vm = startup(AuthProvider(realmManager: db));
    await vm.ensureVersionChecked();
    // 초기화가 되돌려져 읽을 수 없는 잠금 레코드가 남아 있다. 잠금 상태를 모르면 홈이 아니라 유비키 시작 화면으로 간다.
    expect(await vm.determineStartScreen(), AppEntryFlow.yubikey);
    expect(db.realm.find<RealmWalletBase>(1), isNotNull);
    expect(db.realm.find<RealmHotWalletMetadata>(1)!.secureStorageKey, secret);
    expect(items[secret], 'fixture');
    expect(deletions(), ['delete $kSecureStoragePinKey']);
  });

  test('a draft-only wallet finishes reset after losing the bulk erase reply', () async {
    await prefs.setBool(SharedPrefKeys.kHasLaunchedBefore, true);
    db.realm.write(addDraft);
    items.remove(kSecureStoragePinKey);
    loseBulkReply = true;
    await expectLater(AuthProvider(realmManager: db).resetPassword(), throwsA(isA<PlatformException>()));
    reopenRealm();
    expect(db.realm.all<RealmTransactionDraft>(), isEmpty);
    expect(journal(), isNotNull);
    loseBulkReply = false;
    final vm = startup(AuthProvider(realmManager: db));
    await vm.ensureVersionChecked();
    expect(await vm.determineStartScreen(), AppEntryFlow.main);
    expect(journal(), isNull);
    expect(items, isEmpty);
  });

  test('losing the final Realm commit reply releases the reset and allows startup in the same process', () async {
    await prefs.setBool(SharedPrefKeys.kHasLaunchedBefore, true);
    onBulk = () async => (db.realm as _FaultingRealm).nextWrite = _CommitFault.lostReply;
    final auth = AuthProvider(realmManager: db);
    await auth.resetPassword();
    expect(journal(), isNull);
    expect(items, isEmpty);
    final vm = startup(auth);
    await vm.ensureVersionChecked();
    expect(await vm.determineStartScreen(), AppEntryFlow.main);
    expect((await YubikeyLockService.instance.read()).enabledIntent, isFalse);
    expect(deletions(), ['deleteAll', 'delete $key']);
  });

  test('completed reset followed by restored old preferences needs one existing PIN reset', () async {
    final snapshot = {
      SharedPrefKeys.kHasLaunchedBefore: true,
      SharedPrefKeys.kIsSetPin: true,
      SharedPrefKeys.kWalletCount: 1,
    };
    SharedPreferences.setMockInitialValues(snapshot);
    await prefs.init();
    db.realm.write(addWallet);
    await AuthProvider(realmManager: db).resetPassword();
    reopenRealm();
    SharedPreferences.setMockInitialValues(snapshot);
    await prefs.init();
    final auth = AuthProvider(realmManager: db);
    final vm = startup(auth);
    await vm.ensureVersionChecked();
    expect(await vm.determineStartScreen(), AppEntryFlow.pinCheck);
    expect(db.realm.all<RealmWalletBase>(), isEmpty);
    expect(journal(), isNull);
    expect(await auth.verifyPin('1234'), isFalse);
    await auth.resetPassword();
    expect(await startup(auth).determineStartScreen(), AppEntryFlow.main);
    expect(journal(), isNull);
    expect(db.realm.all<RealmWalletBase>(), isEmpty);
  });

  for (final row in ['wallet', 'metadata', 'draft']) {
    test('missing installation preference preserves a file containing only a $row', () async {
      db.realm.write(switch (row) {
        'wallet' => addWallet,
        'metadata' => addMetadata,
        _ => addDraft,
      });
      items[secret] = 'fixture';
      final before = Map.of(items);
      reopenRealm();
      final vm = startup(AuthProvider(realmManager: db));
      await vm.ensureVersionChecked();
      await vm.determineStartScreen();
      await prefs.sharedPrefs.reload();
      expect(prefs.getBool(SharedPrefKeys.kHasLaunchedBefore), isTrue);
      expect(deletions(), isEmpty);
      expect(items, before);
      expect(journal(), isNull);
    });
  }

  test('restoring a wallet after first-launch erasure was refused repairs only the install flag', () async {
    rejectBulk = true;
    final visibility = VisibilityProvider(db);
    await expectLater(visibility.setHasLaunchedBefore(), throwsA(isA<PlatformException>()));
    db.realm.write(addWallet);
    items.remove(key);
    final preserved = Map.of(items);
    calls.clear();
    await visibility.setHasLaunchedBefore();
    expect(deletions(), isEmpty);
    expect(items, preserved);
    expect(visibility.hasLaunchedBefore, isTrue);
    expect((await YubikeyLockService.instance.read()).enabledIntent, isFalse);
  });

  test('a rejected reset intent preserves the enrolled wallet before any deletion', () async {
    final lock = YubikeyLockService.instance;
    await lock.clearForWalletReset();
    FakeYubikeyNative().install();
    await enroll();
    final previous = (await lock.read()).toJson();
    calls.clear();
    (db.realm as _FaultingRealm).nextWrite = _CommitFault.rollback;
    await expectLater(AuthProvider(realmManager: db).resetPassword(), throwsStateError);
    expect(deletions(), isEmpty);
    expect((await lock.read()).toJson(), previous);
    await lock.clearForWalletReset();
  });

  for (final fault in [_CommitFault.rollback, null, _CommitFault.lostReply]) {
    test('an enrollment awaiting its write reply reports the S1 outcome (${fault?.name ?? "commit"})', () async {
      final lock = YubikeyLockService.instance;
      await lock.clearForWalletReset();
      calls.clear();
      FakeYubikeyNative().install();
      didWrite = Completer<void>();
      writeReply = Completer<void>();
      final enrollment = enroll();
      await didWrite!.future;
      (db.realm as _FaultingRealm).nextWrite = fault;
      final auth = AuthProvider(realmManager: db);
      final reset = auth.resetPassword();
      final rejected = fault == _CommitFault.rollback;
      final finish = rejected ? expectLater(reset, throwsStateError) : reset;
      writeReply!.complete();
      await finish;
      expect(await enrollment, rejected);
      expect((await lock.read()).enabledIntent, rejected);
      expect(deletions(), rejected ? isEmpty : ['deleteAll', 'delete $key']);
      expect(walletRowExists(), rejected);
      expect(journal(), isNull);
      if (rejected) await lock.clearForWalletReset();
    });
  }

  test('a persisted install marker releases lock reads after the write reply and first reload fail', () async {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesStorePlatform.instance = _PreferencesBackend()..loseInstallReply = true;
    await prefs.init();
    final vm = startup(AuthProvider(realmManager: db));
    await vm.ensureVersionChecked();
    await expectLater(vm.determineStartScreen(), throwsA(isA<StartupCleanupException>()));
    expect(await vm.determineStartScreen(), AppEntryFlow.main);
    expect(calls.where((call) => call == 'deleteAll'), hasLength(1));
    expect((await YubikeyLockService.instance.read()).enabledIntent, isFalse);
  });

  test('a photo cleanup error lets reset finish and the next appearance load removes the orphan', () async {
    await prefs.setBool(SharedPrefKeys.kHasLaunchedBefore, true);
    final folder = Directory('${documents.path}/wallet_backgrounds')..createSync();
    final photo = File('${folder.path}/wallet_1_1.jpg')..writeAsBytesSync([1]);
    // Deny access to this directory only, including on hosts that bypass POSIX permissions.
    final parent = Zone.current;
    await IOOverrides.runZoned(
      () => AuthProvider(realmManager: db).resetPassword(),
      createDirectory:
          (path) => path == folder.path ? _UnreadablePhotoDirectory(path) : parent.run(() => Directory(path)),
    );
    expect(photo.existsSync(), isTrue);
    reopenRealm();
    expect(journal(), isNull);
    expect(walletRowExists(), isFalse);
    final vm = startup(AuthProvider(realmManager: db));
    await vm.ensureVersionChecked();
    expect(await vm.determineStartScreen(), AppEntryFlow.main);
    final appearance = WalletAppearanceProvider(
      repository: WalletAppearanceRepository(prefs),
      photoStore: WalletBackgroundPhotoStore(),
    );
    addTearDown(appearance.dispose);
    await appearance.init();
    expect(photo.existsSync(), isFalse);
  });

  test('both v10 schemas reopen the same wallet and preserve its reset journal', () {
    final path = '${documents.path}/version10.realm';
    final previous = Configuration.local(
      realmAllSchemas.where((schema) => schema != RealmWalletReset.schema).toList(),
      path: path,
      schemaVersion: 10,
    );
    final current = Configuration.local(
      realmAllSchemas,
      path: path,
      schemaVersion: kRealmVersion,
      migrationCallback: defaultMigration,
    );
    final old = Realm(previous);
    old.write(() => old.add(RealmIntegerId('existing', 9)));
    old.close();
    final withJournal = Realm(current);
    expect(withJournal.find<RealmIntegerId>('existing')!.value, 9);
    expect(withJournal.all<RealmWalletReset>(), isEmpty);
    withJournal.write(() => withJournal.add(RealmWalletReset(0)));
    withJournal.close();
    final backOnOld = Realm(previous);
    backOnOld.write(() => backOnOld.find<RealmIntegerId>('existing')!.value++);
    backOnOld.close();
    final reopened = Realm(current);
    addTearDown(reopened.close);
    expect(reopened.find<RealmIntegerId>('existing')!.value, 10);
    expect(reopened.find<RealmWalletReset>(0), isNotNull);
  });
}
