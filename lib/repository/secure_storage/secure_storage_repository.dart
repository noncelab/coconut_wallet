import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_keychain_store.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SecureStorageRepository {
  SecureStorageRepository._internal(this._storage);

  static final SecureStorageRepository _instance = SecureStorageRepository._internal(const FlutterSecureStorage());
  final FlutterSecureStorage _storage;
  late final _keychain = YubikeyKeychainStore(_storage);
  bool _usesLockKeychain(String key) =>
      key == SecureStorageKeys.yubikeyLock && defaultTargetPlatform == TargetPlatform.iOS;

  IOSOptions? _iosOptions(String key) => key == SecureStorageKeys.yubikeyLock ? YubikeyKeychainStore.options : null;

  @visibleForTesting
  SecureStorageRepository.withStorage(FlutterSecureStorage storage) : this._internal(storage);

  factory SecureStorageRepository() {
    return _instance;
  }

  Future<void> write({required String key, required String value}) async {
    if (_usesLockKeychain(key)) return _keychain.write(value);
    await _storage.write(key: key, value: value, iOptions: _iosOptions(key));
  }

  Future<String?> read({required String key}) async {
    if (_usesLockKeychain(key)) return _keychain.read();
    return await _storage.read(key: key, iOptions: _iosOptions(key));
  }

  Future<void> delete({required String key}) async {
    if (_usesLockKeychain(key)) return _keychain.delete();
    await _storage.delete(key: key, iOptions: _iosOptions(key));
  }

  Future<List<String>> getAllKeys() async {
    final Map<String, String> allValues = await _storage.readAll();
    return allValues.keys.toList();
  }

  Future<void> deleteAll() async {
    await _storage.deleteAll();
  }
}
