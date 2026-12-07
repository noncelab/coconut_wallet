import 'dart:convert';

import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/utils/logger.dart';

class YubikeyStorageException implements Exception {
  const YubikeyStorageException();
}

class YubikeyLockRepository {
  YubikeyLockRepository({SecureStorageRepository? storage}) : _storage = storage ?? SecureStorageRepository();

  final SecureStorageRepository _storage;
  static const _key = SecureStorageKeys.yubikeyLock;
  String? _lastConfirmed;
  String? _unconfirmedWrite;

  Future<YubikeyLockState> read() async {
    try {
      final value = await _storage.read(key: _key);
      if ((value == null && _lastConfirmed != null) ||
          (_unconfirmedWrite != null && value != _unconfirmedWrite && value != _lastConfirmed)) {
        throw const YubikeyStorageException();
      }
      final state = value == null ? const YubikeyLockState.disabled() : YubikeyLockState.decode(value);
      _lastConfirmed = value;
      _unconfirmedWrite = null;
      return state;
    } catch (_) {
      throw const YubikeyStorageException();
    }
  }

  /// Called with the next revision while the service holds its mutation queue.
  Future<void> save(YubikeyLockState next) async {
    if (next.revision < 1) throw const YubikeyStorageException();
    final value = jsonEncode(next.toJson());
    try {
      await _storage.write(key: _key, value: value);
    } catch (_) {
      // A platform reply may be lost after the complete record has reached storage.
      _unconfirmedWrite = value;
      await _confirmStored(value);
    }
    _lastConfirmed = value;
    _unconfirmedWrite = null;
  }

  /// Only for a whole-wallet reset. iOS bulk deletion filters by accessibility,
  /// so the lock record must also be deleted with its own options.
  Future<void> clearWithWallet() async {
    await _storage.deleteAll();
    await _deleteLockRecord();
  }

  /// A carried-over install may still clear its old preferences after a bulk
  /// deletion error, provided the device-only lock is confirmed absent.
  Future<void> clearForMigratedInstall() async {
    try {
      await _storage.deleteAll();
    } catch (error) {
      Logger.error('Failed to clear carried-over keychain items: ${error.runtimeType}');
    }
    await _deleteLockRecord(verify: true);
  }

  Future<void> _deleteLockRecord({bool verify = false}) async {
    try {
      await _storage.delete(key: _key);
    } catch (_) {
      verify = true;
    }
    if (verify) await _confirmStored(null);
    _lastConfirmed = null;
    _unconfirmedWrite = null;
  }

  Future<void> _confirmStored(String? expected) async {
    try {
      if (await _storage.read(key: _key) == expected) return;
    } catch (_) {
      // Unavailable storage and an unconfirmed write both block the operation.
    }
    throw const YubikeyStorageException();
  }
}
