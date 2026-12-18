import 'dart:convert';
import 'dart:math';

import 'package:coconut_wallet/model/wallet/hot_wallet_secret.dart';
import 'package:coconut_wallet/repository/secure_storage/hot_wallet_secret_repository.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/services/wallet/hot_wallet_crypto_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemorySecureStorage extends Fake implements SecureStorageRepository {
  final Map<String, String> values = {};
  final Set<String> failingWriteKeys = {};
  int getAllKeysCallCount = 0;

  @override
  Future<void> write({required String key, required String value}) async {
    if (failingWriteKeys.contains(key)) throw StateError('write failed: $key');
    values[key] = value;
  }

  @override
  Future<String?> read({required String key}) async => values[key];

  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }

  @override
  Future<List<String>> getAllKeys() async {
    getAllKeysCallCount++;
    return values.keys.toList();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('onl.coconut.wallet/device-dek');
  const storage = FlutterSecureStorage();
  late HotWalletSecretRepository repository;
  late Map<String, Uint8List> osKeys;
  late List<String> deletedAliases;
  var hardwareAvailable = true;
  var hardwareDeleteFails = false;
  String? wrapFailureCode;
  String? unwrapFailureCode;

  Uint8List copyBytes(Object? value) => Uint8List.fromList((value! as Uint8List).toList());

  Future<HotWalletSecret> readSecret(String storageKey) async {
    final encoded = await storage.read(key: storageKey);
    expect(encoded, isNotNull);
    return HotWalletSecret.decode(encoded!);
  }

  Future<void> createSecret(String storageKey) => repository.create(
    storageKey: storageKey,
    mnemonic: Uint8List.fromList(
      utf8.encode('abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about'),
    ),
    passphrase: Uint8List.fromList(utf8.encode('passphrase')),
  );

  setUp(() {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    osKeys = <String, Uint8List>{};
    deletedAliases = <String>[];
    hardwareAvailable = true;
    hardwareDeleteFails = false;
    wrapFailureCode = null;
    unwrapFailureCode = null;
    repository = HotWalletSecretRepository(
      cryptoService: HotWalletCryptoService(random: Random(42)),
      random: Random(43),
    );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getAliases') return osKeys.keys.toList();
      final arguments = call.arguments! as Map<Object?, Object?>;
      final alias = arguments['alias']! as String;
      switch (call.method) {
        case 'wrap':
          if (!hardwareAvailable) {
            throw PlatformException(code: 'HARDWARE_UNAVAILABLE');
          }
          osKeys[alias] = copyBytes(arguments['plaintext']);
          if (wrapFailureCode != null) {
            throw PlatformException(code: wrapFailureCode!);
          }
          return <String, dynamic>{
            'ciphertext': Uint8List.fromList(utf8.encode(alias)),
            'protection': 'androidStrongBox',
          };
        case 'unwrap':
          if (unwrapFailureCode != null) throw PlatformException(code: unwrapFailureCode!);
          return copyBytes(osKeys[alias]);
        case 'delete':
          if (hardwareDeleteFails) {
            throw PlatformException(code: 'DELETE_FAILED');
          }
          deletedAliases.add(alias);
          osKeys.remove(alias);
          return null;
      }
      throw MissingPluginException();
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('hardware unlock failure preserves the encrypted secret and does not create fallback keys', () async {
    const storageKey = 'hot_wallet_secret_locked_hardware';
    await createSecret(storageKey);
    final before = await storage.read(key: storageKey);
    final secret = await readSecret(storageKey);
    unwrapFailureCode = 'AUTHENTICATION_FAILED';

    await expectLater(repository.unlockAfterAuthentication(storageKey), throwsA(isA<PlatformException>()));
    expect(await storage.read(key: storageKey), before);
    expect(await storage.read(key: '${storageKey}_fallback_kek'), isNull);
    expect(osKeys, contains(secret.deviceWrappedDek.alias));
    expect(deletedAliases, isEmpty);
  });

  test('missing fallback key fails closed and preserves the encrypted secret', () async {
    hardwareAvailable = false;
    const storageKey = 'hot_wallet_secret_missing_fallback';
    await createSecret(storageKey);
    final secret = await readSecret(storageKey);
    final before = await storage.read(key: storageKey);
    await storage.delete(key: secret.deviceWrappedDek.alias!);

    await expectLater(repository.unlockAfterAuthentication(storageKey), throwsStateError);
    expect(await storage.read(key: storageKey), before);
    expect(await storage.read(key: secret.deviceWrappedDek.alias!), isNull);
  });

  test('PIN·생체인증 설정과 무관한 단일 하드웨어 wrapper를 저장한다', () async {
    const storageKey = 'hot_wallet_secret_hardware_wallet';
    await createSecret(storageKey);
    final secret = await readSecret(storageKey);

    expect(secret.deviceWrappedDek.protection, DeviceKeyProtection.androidStrongBox);
    expect(secret.deviceWrappedDek.alias, isNotEmpty);
    expect(secret.encryptedPayload.cipherText, isNotEmpty);

    final plaintext = await repository.unlockAfterAuthentication(storageKey);
    expect(utf8.decode(plaintext.passphrase), 'passphrase');
  });

  test('하드웨어 보안 키가 없으면 SecureStorage Device KEK로 폴백한다', () async {
    hardwareAvailable = false;
    const storageKey = 'hot_wallet_secret_fallback_wallet';
    await createSecret(storageKey);
    final secret = await readSecret(storageKey);

    expect(secret.deviceWrappedDek.protection, DeviceKeyProtection.secureStorage);
    expect(secret.deviceWrappedDek.encryptedDek.nonce, isNotEmpty);
    expect(await storage.read(key: '${storageKey}_fallback_kek'), isNotNull);

    final plaintext = await repository.unlockAfterAuthentication(storageKey);
    expect(utf8.decode(plaintext.mnemonic), startsWith('abandon'));
  });

  test('wrap 실패 시 OS에 생성된 alias를 삭제하고 예외를 전파한다', () async {
    const storageKey = 'hot_wallet_secret_failed_wrap_wallet';
    wrapFailureCode = 'KEYSTORE_FAILED';

    await expectLater(createSecret(storageKey), throwsA(isA<PlatformException>()));

    expect(deletedAliases, hasLength(1));
    expect(osKeys, isEmpty);
    expect(await storage.read(key: storageKey), isNull);
    expect(await storage.read(key: '${storageKey}_fallback_kek'), isNull);
  });

  test('하드웨어 미지원 실패에도 alias 삭제를 시도한 뒤 SecureStorage로 폴백한다', () async {
    hardwareAvailable = false;
    const storageKey = 'hot_wallet_secret_fallback_after_cleanup_wallet';

    await createSecret(storageKey);

    expect(deletedAliases, hasLength(1));
    expect(osKeys, isEmpty);
    final secret = await readSecret(storageKey);
    expect(secret.deviceWrappedDek.protection, DeviceKeyProtection.secureStorage);
  });

  test('하드웨어 지갑 삭제 시 secret과 OS alias를 함께 삭제한다', () async {
    const storageKey = 'hot_wallet_secret_delete_hardware_wallet';
    await createSecret(storageKey);
    final secret = await readSecret(storageKey);
    final alias = secret.deviceWrappedDek.alias!;

    await repository.delete(storageKey);

    expect(await storage.read(key: storageKey), isNull);
    expect(deletedAliases, contains(alias));
  });

  test('OS alias 삭제가 실패하면 secret을 남겨 다음 정리 시 재시도할 수 있게 한다', () async {
    const storageKey = 'hot_wallet_secret_retry_delete_hardware_wallet';
    await createSecret(storageKey);
    final alias = (await readSecret(storageKey)).deviceWrappedDek.alias!;
    hardwareDeleteFails = true;

    await expectLater(repository.delete(storageKey), throwsA(isA<PlatformException>()));

    expect(await storage.read(key: storageKey), isNotNull);
    expect(osKeys, contains(alias));

    hardwareDeleteFails = false;
    await repository.delete(storageKey);

    expect(await storage.read(key: storageKey), isNull);
    expect(osKeys, isNot(contains(alias)));
  });

  test('fallback 지갑 삭제 시 Device KEK도 함께 삭제한다', () async {
    hardwareAvailable = false;
    const storageKey = 'hot_wallet_secret_delete_fallback_wallet';
    await createSecret(storageKey);
    deletedAliases.clear();

    await repository.delete(storageKey);

    expect(await storage.read(key: storageKey), isNull);
    expect(await storage.read(key: '${storageKey}_fallback_kek'), isNull);
    expect(deletedAliases, isEmpty);
  });

  test('지원하지 않는 네이티브 채널에서도 SecureStorage로 폴백한다', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    const storageKey = 'hot_wallet_secret_missing_plugin_wallet';

    await createSecret(storageKey);

    final secret = await readSecret(storageKey);
    expect(secret.deviceWrappedDek.protection, DeviceKeyProtection.secureStorage);
    final plaintext = await repository.unlockAfterAuthentication(storageKey);
    expect(utf8.decode(plaintext.passphrase), 'passphrase');
  });

  test('하드웨어 wrap 성공 후 최종 secret 쓰기가 실패하면 alias를 삭제한다', () async {
    const storageKey = 'hot_wallet_secret_hardware_final_write_failure';
    final memoryStorage = _MemorySecureStorage()..failingWriteKeys.add(storageKey);
    final failingRepository = HotWalletSecretRepository(
      secureStorage: memoryStorage,
      cryptoService: HotWalletCryptoService(random: Random(42)),
      random: Random(43),
    );

    await expectLater(
      failingRepository.create(
        storageKey: storageKey,
        mnemonic: Uint8List.fromList(
          utf8.encode('abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about'),
        ),
        passphrase: Uint8List.fromList(utf8.encode('passphrase')),
      ),
      throwsStateError,
    );

    expect(osKeys, isEmpty);
    expect(deletedAliases, hasLength(1));
    expect(memoryStorage.values.keys, ['hot_wallet_secret_index_v1']);
    expect(jsonDecode(memoryStorage.values['hot_wallet_secret_index_v1']!), isEmpty);
  });

  test('fallback KEK 저장 후 최종 secret 쓰기가 실패하면 fallback KEK를 삭제한다', () async {
    hardwareAvailable = false;
    const storageKey = 'hot_wallet_secret_fallback_final_write_failure';
    final memoryStorage = _MemorySecureStorage()..failingWriteKeys.add(storageKey);
    final failingRepository = HotWalletSecretRepository(
      secureStorage: memoryStorage,
      cryptoService: HotWalletCryptoService(random: Random(42)),
      random: Random(43),
    );

    await expectLater(
      failingRepository.create(
        storageKey: storageKey,
        mnemonic: Uint8List.fromList(
          utf8.encode('abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about'),
        ),
        passphrase: Uint8List.fromList(utf8.encode('passphrase')),
      ),
      throwsStateError,
    );

    expect(memoryStorage.values.keys, ['hot_wallet_secret_index_v1']);
    expect(jsonDecode(memoryStorage.values['hot_wallet_secret_index_v1']!), isEmpty);
    expect(osKeys, isEmpty);
  });

  test('이미 사용 중인 storage key와 fallback key 충돌을 거부한다', () async {
    const storageKey = 'hot_wallet_secret_collision';
    await storage.write(key: storageKey, value: 'occupied');
    await expectLater(createSecret(storageKey), throwsStateError);
    expect(osKeys, isEmpty);

    FlutterSecureStorage.setMockInitialValues(<String, String>{'${storageKey}_fallback_kek': 'occupied'});
    await expectLater(createSecret(storageKey), throwsStateError);
    expect(osKeys, isEmpty);
  });

  test('hot wallet prefix가 아니거나 fallback key 형식인 storage key를 거부한다', () async {
    await expectLater(createSecret('wallet_without_prefix'), throwsArgumentError);
    await expectLater(createSecret('hot_wallet_secret_invalid_fallback_kek'), throwsArgumentError);
    expect(osKeys, isEmpty);
  });

  test('존재하지 않거나 이미 삭제된 secret 삭제는 멱등적으로 성공한다', () async {
    const storageKey = 'hot_wallet_secret_idempotent_delete';
    await repository.delete(storageKey);
    await createSecret(storageKey);
    await repository.delete(storageKey);
    await repository.delete(storageKey);

    expect(await storage.read(key: storageKey), isNull);
    expect(await storage.read(key: '${storageKey}_fallback_kek'), isNull);
    expect(osKeys, isEmpty);
  });

  test('기존 secret key를 최초 한 번만 스캔해 인덱스로 전환한다', () async {
    final memoryStorage = _MemorySecureStorage();
    memoryStorage.values.addAll({
      'hot_wallet_secret_legacy': '{}',
      'hot_wallet_secret_legacy_fallback_kek': 'fallback',
      'unrelated_key': 'value',
    });
    final indexedRepository = HotWalletSecretRepository(
      secureStorage: memoryStorage,
      cryptoService: HotWalletCryptoService(random: Random(42)),
      random: Random(43),
    );

    expect(await indexedRepository.getSecretStorageKeys(), ['hot_wallet_secret_legacy']);
    expect(await indexedRepository.getSecretStorageKeys(), ['hot_wallet_secret_legacy']);
    expect(memoryStorage.getAllKeysCallCount, 1);
    expect(jsonDecode(memoryStorage.values['hot_wallet_secret_index_v1']!), ['hot_wallet_secret_legacy']);
  });

  test('secret 생성과 삭제가 storage key 인덱스에 반영된다', () async {
    const storageKey = 'hot_wallet_secret_indexed_wallet';

    await createSecret(storageKey);
    expect(await repository.getSecretStorageKeys(), contains(storageKey));

    await repository.delete(storageKey);
    expect(await repository.getSecretStorageKeys(), isNot(contains(storageKey)));
  });

  test('Realm이 참조하지 않는 hardware alias를 정리하고 사용 중 alias는 보존한다', () async {
    const storageKey = 'hot_wallet_secret_referenced_wallet';
    await createSecret(storageKey);
    final referencedAlias = (await readSecret(storageKey)).deviceWrappedDek.alias!;
    const orphanAlias = 'hot_wallet_device_key_orphan';
    osKeys[orphanAlias] = Uint8List(32);

    await repository.cleanupOrphanHardwareAliases({storageKey});

    expect(osKeys, contains(referencedAlias));
    expect(osKeys, isNot(contains(orphanAlias)));
    expect(deletedAliases, contains(orphanAlias));
  });

  test('참조 중인 secret을 하나라도 읽지 못하면 hardware alias를 지우지 않는다', () async {
    const readableKey = 'hot_wallet_secret_readable';
    const unreadableKey = 'hot_wallet_secret_unreadable';
    await createSecret(readableKey);
    await createSecret(unreadableKey);
    final unreadableAlias = (await readSecret(unreadableKey)).deviceWrappedDek.alias!;
    await storage.delete(key: unreadableKey);
    const orphanAlias = 'hot_wallet_device_key_orphan';
    osKeys[orphanAlias] = Uint8List(32);

    await repository.cleanupOrphanHardwareAliases({readableKey, unreadableKey});

    expect(osKeys, contains(unreadableAlias));
    expect(osKeys, contains(orphanAlias));
    expect(deletedAliases, isEmpty);
  });

  group('이 기기에 니모닉을 풀 재료가 없으면 사유를 담아 실패한다', () {
    Matcher unavailable(HotWalletSecretUnavailableReason reason) =>
        throwsA(isA<HotWalletSecretUnavailableError>().having((error) => error.reason, 'reason', reason));

    test('secret 레코드 없음', () async {
      await expectLater(
        repository.unlockAfterAuthentication('hot_wallet_secret_missing'),
        unavailable(HotWalletSecretUnavailableReason.secretMissing),
      );
    });

    test('기기 키 없음', () async {
      const storageKey = 'hot_wallet_secret_missing_device_key';
      await createSecret(storageKey);
      unwrapFailureCode = 'KEY_NOT_FOUND';

      await expectLater(
        repository.unlockAfterAuthentication(storageKey),
        unavailable(HotWalletSecretUnavailableReason.deviceKeyMissing),
      );
    });

    test('fallback 키 없음', () async {
      hardwareAvailable = false;
      const storageKey = 'hot_wallet_secret_missing_fallback_key';
      await createSecret(storageKey);
      final secret = await readSecret(storageKey);
      await storage.delete(key: secret.deviceWrappedDek.alias!);

      await expectLater(
        repository.unlockAfterAuthentication(storageKey),
        unavailable(HotWalletSecretUnavailableReason.fallbackKeyMissing),
      );
    });

    test('다른 기기 키 오류는 사유 없이 그대로 전파한다', () async {
      const storageKey = 'hot_wallet_secret_other_unwrap_error';
      await createSecret(storageKey);
      unwrapFailureCode = 'KEYSTORE_FAILED';

      await expectLater(repository.unlockAfterAuthentication(storageKey), throwsA(isA<PlatformException>()));
    });
  });

  group('isUnavailable', () {
    test('니모닉을 풀 수 있으면 false', () async {
      const storageKey = 'hot_wallet_secret_available';
      await createSecret(storageKey);

      expect(await repository.isUnavailable(storageKey), isFalse);
    });

    test('secret 레코드나 기기 키가 없으면 true', () async {
      const storageKey = 'hot_wallet_secret_missing_key_check';
      await createSecret(storageKey);
      unwrapFailureCode = 'KEY_NOT_FOUND';

      expect(await repository.isUnavailable('hot_wallet_secret_absent'), isTrue);
      expect(await repository.isUnavailable(storageKey), isTrue);
    });

    test('다른 기기 키 오류는 그대로 전파한다', () async {
      const storageKey = 'hot_wallet_secret_other_error_check';
      await createSecret(storageKey);
      unwrapFailureCode = 'KEYSTORE_FAILED';

      await expectLater(repository.isUnavailable(storageKey), throwsA(isA<PlatformException>()));
    });
  });

  test('손상된 JSON과 지원하지 않는 version을 거부한다', () async {
    const storageKey = 'hot_wallet_secret_invalid_model';
    await storage.write(key: storageKey, value: '{invalid-json');
    await expectLater(repository.unlockAfterAuthentication(storageKey), throwsA(isA<FormatException>()));

    await storage.write(
      key: storageKey,
      value: jsonEncode({
        'version': HotWalletSecret.currentVersion + 1,
        'encryptedPayload': {'nonce': '', 'cipherText': '', 'mac': ''},
        'deviceWrappedDek': {
          'protection': 'androidStrongBox',
          'alias': 'alias',
          'encryptedDek': {'nonce': '', 'cipherText': '', 'mac': ''},
        },
      }),
    );
    await expectLater(repository.unlockAfterAuthentication(storageKey), throwsFormatException);
  });

  for (final field in ['nonce', 'cipherText', 'mac']) {
    test('손상된 encrypted payload $field Base64를 거부한다', () async {
      final storageKey = 'hot_wallet_secret_invalid_$field';
      await createSecret(storageKey);
      final encoded = await storage.read(key: storageKey);
      final json = jsonDecode(encoded!) as Map<String, dynamic>;
      final payload = json['encryptedPayload'] as Map<String, dynamic>;
      payload[field] = '%%%not-base64%%%';
      await storage.write(key: storageKey, value: jsonEncode(json));

      await expectLater(repository.unlockAfterAuthentication(storageKey), throwsA(isA<FormatException>()));
    });
  }

  test('another namespace keeps its secrets and device keys out of hot wallet cleanup', () async {
    final ark = HotWalletSecretRepository(
      namespace: 'ark_wallet',
      cryptoService: HotWalletCryptoService(random: Random(44)),
      random: Random(45),
    );
    final arkKey = ark.newSecretStorageKey();
    expect(arkKey, startsWith('ark_wallet_secret_'));
    await ark.create(
      storageKey: arkKey,
      mnemonic: Uint8List.fromList(utf8.encode('${'abandon ' * 11}about')),
      passphrase: Uint8List(0),
    );

    expect(await repository.getSecretStorageKeys(), isEmpty);
    await repository.cleanupOrphanHardwareAliases({});

    expect(await ark.getSecretStorageKeys(), [arkKey]);
    expect(utf8.decode((await ark.unlockAfterAuthentication(arkKey)).mnemonic), '${'abandon ' * 11}about');
    expect(
      () => repository.create(storageKey: arkKey, mnemonic: Uint8List(0), passphrase: Uint8List(0)),
      throwsArgumentError,
    );
  });
}
