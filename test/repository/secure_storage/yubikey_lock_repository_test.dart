import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/services/security/yubikey_recovery_code.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/yubikey/yubikey_fakes.dart';

void main() {
  late FakeLockStorage storage;
  late YubikeyLockRepository repo;
  late YubikeyLockState enrolled;
  final storageError = throwsA(isA<YubikeyStorageException>());
  setUp(() {
    storage = FakeLockStorage();
    repo = YubikeyLockRepository(storage: storage);
    final code = YubikeyRecoveryCode();
    enrolled = YubikeyLockState.enrolled(
      revision: 1,
      credentials: [
        for (final n in [1, 3])
          YubikeyCredential(
            key: YubikeyPublicKey(Uint8List.fromList([255, n]), testCose),
            displayNumber: n,
            createdAt: DateTime.utc(2026, 11),
            transport: YubikeyTransport.nfc,
            signCount: n == 1 ? 0 : null,
          ),
      ],
      recovery: code.confirm(code.display)!,
    );
    code.dispose();
  });

  test(
    'only absence is a fresh install; a single versioned write round-trips bytes and both credential counters',
    () async {
      expect(storage.reads, 0);
      expect((await repo.read()).enabledIntent, isFalse);
      await repo.save(enrolled);
      expect(storage.writes, 1);
      final after = await YubikeyLockRepository(storage: storage).read();
      expect(after.toJson(), enrolled.toJson());
      expect(after.nextDisplayNumber, 2);
      expect(after.credentials.map((c) => c.displayNumber), [1, 3]);
      expect(after.credentials.first.key.id, '_wE=');
      expect(after.credentials.first.createdAt.isUtc, isTrue);
      expect(() => after.credentials.first.key.credentialId[0] = 4, throwsUnsupportedError);
    },
  );

  test('the free display number is rendered in the selected wallet language', () {
    const translated = {
      AppLocale.ko: '유비키 2',
      AppLocale.en: 'YubiKey 2',
      AppLocale.de: 'YubiKey 2',
      AppLocale.es: 'YubiKey 2',
      AppLocale.ja: 'YubiKey 2',
    };
    for (final locale in AppLocale.values) {
      final label = locale.buildSync().yubikey_lock.key_name(number: enrolled.nextDisplayNumber);
      expect(label, translated[locale] ?? contains('2'), reason: locale.languageCode);
    }
  });

  test('a rejected write retains the entire old record; a lost success reply confirms the entire new record', () async {
    await repo.save(enrolled);
    final old = storage.value;
    final paused = enrolled.updated(pausedForExpiry: true);
    storage.rejectWrite = true;
    await expectLater(repo.save(paused), storageError);
    expect(storage.value, old);
    storage.rejectWrite = false;
    storage.loseWriteReply = true;
    await repo.save(paused);
    expect((await repo.read()).toJson(), paused.toJson());
    expect(storage.reads, 3);
  });

  test('an unreadable acknowledgement or different payload at the expected revision never confirms a write', () async {
    storage.loseWriteReply = true;
    storage.onWrite = () => storage.value = jsonEncode(YubikeyLockState.disabled(revision: enrolled.revision).toJson());
    await expectLater(repo.save(enrolled), storageError);
    storage.onWrite = null;
    storage.failReads = true;
    await expectLater(repo.save(enrolled), storageError);
    await expectLater(repo.read(), storageError);
  });

  test('invalid JSON, unknown versions, wrong field types and inconsistent enrollment all fail closed', () async {
    final json = enrolled.toJson();
    final recovery = json['recovery'] as Map;
    final keys = json['credentials'] as List;
    final key = keys.first as Map;
    for (final bad in [
      '',
      '{',
      'null',
      '[]',
      '{}',
      jsonEncode({...json, 'schemaVersion': 2}),
      jsonEncode({...json, 'schemaVersion': 1.0}),
      jsonEncode({...json, 'revision': 0}),
      jsonEncode({...json, 'enabledIntent': false}),
      jsonEncode({...json, 'pausedForExpiry': 'false'}),
      jsonEncode({...json, 'credentials': []}),
      jsonEncode({...json, 'recovery': null}),
      jsonEncode({
        ...json,
        'recovery': {...recovery, 'version': 2},
      }),
      jsonEncode({
        ...json,
        'recovery': {...recovery, 'salt': 'AA=='},
      }),
      jsonEncode({
        ...json,
        'recovery': {...recovery, 'hash': 'AA=='},
      }),
      jsonEncode({
        ...json,
        'recovery': {...recovery, 'failures': -1},
      }),
      jsonEncode({
        ...json,
        'recovery': {...recovery, 'failures': 5},
      }),
      jsonEncode({
        ...json,
        'credentials': [key, key],
      }),
      for (final fields in [
        {'credentialId': ''},
        {'credentialId': base64UrlEncode(Uint8List(1024))},
        {'credentialId': '/wE='},
        {'publicKeyCose': '?'},
        {'publicKeyCose': base64UrlEncode(Uint8List(76))},
        {'signCount': -1},
        {'signCount': 0x100000000},
        {'displayNumber': 0},
        {'transport': 'ble'},
        {'createdAt': 'today'},
      ])
        jsonEncode({
          ...json,
          'credentials': [
            {...key, ...fields},
          ],
        }),
      jsonEncode({...const YubikeyLockState.disabled(revision: 2).toJson(), 'pausedForExpiry': true}),
    ]) {
      storage.value = bad;
      await expectLater(repo.read(), storageError);
      expect(storage.value, bad);
    }
  });

  test(
    'a missing or torn formerly enrolled record stays a protection error until a complete known value is recovered',
    () async {
      await repo.save(enrolled);
      final original = storage.value;
      storage.loseWriteReply = true;
      storage.onWrite = () => storage.value = null;
      await expectLater(repo.save(enrolled.updated(pausedForExpiry: true)), storageError);
      await expectLater(repo.read(), storageError);
      storage.value = '{"schemaVersion":1';
      await expectLater(repo.read(), storageError);
      storage.value = original;
      expect((await repo.read()).isEnabled, isTrue);
    },
  );

  test('reset deletes even a corrupt device-only record, and confirms a lost delete reply by rereading', () async {
    storage.value = '{';
    storage.rejectDelete = true;
    await expectLater(repo.clearWithWallet(), storageError);
    storage.rejectDelete = false;
    storage.loseDeleteReply = true;
    await repo.clearWithWallet();
    expect(storage.value, isNull);
    expect(storage.calls, ['deleteAll', 'delete', 'read', 'deleteAll', 'delete', 'read']);
  });

  test(
    'the production adapter supplies the device-only iOS options on lock write/read/delete and the default for PIN',
    () async {
      final plugin = _StorageOptionsSpy();
      final secure = SecureStorageRepository.withStorage(plugin);
      final records = YubikeyLockRepository(storage: secure);
      await records.save(enrolled);
      await records.read();
      await records.clearWithWallet();
      await secure.read(key: kSecureStoragePinKey);
      expect(plugin.calls.map((c) => c.method), [#write, #read, #deleteAll, #delete, #read]);
      for (final call in plugin.calls.where((c) => c.key == SecureStorageKeys.yubikeyLock)) {
        expect(call.ios!.params['accessibility'], 'unlocked_this_device');
        expect(call.ios!.params['synchronizable'], 'false');
      }
      expect(plugin.calls.map((c) => c.key), [
        SecureStorageKeys.yubikeyLock,
        SecureStorageKeys.yubikeyLock,
        null,
        SecureStorageKeys.yubikeyLock,
        kSecureStoragePinKey,
      ]);
      expect(plugin.calls[2].ios, isNull);
      expect(plugin.calls.last.key, kSecureStoragePinKey);
      expect(plugin.calls.last.ios, isNull);
    },
  );
}

class _StorageOptionsSpy extends Fake implements FlutterSecureStorage {
  final calls = <({Symbol method, String? key, IOSOptions? ios})>[];
  String? value;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final args = invocation.namedArguments;
    final key = args[#key] as String?;
    calls.add((method: invocation.memberName, key: key, ios: args[#iOptions] as IOSOptions?));
    switch (invocation.memberName) {
      case #read:
        return Future<String?>.value(value);
      case #write:
        value = args[#value] as String;
      case #deleteAll:
        return Future<void>.value();
      case #delete:
        value = null;
      default:
        return super.noSuchMethod(invocation);
    }
    return Future<void>.value();
  }
}
