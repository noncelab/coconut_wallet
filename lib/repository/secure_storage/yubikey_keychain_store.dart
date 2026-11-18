import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The iOS plugin may delete an item after an unsuccessful update. Add the next
/// complete revision to a vacant item and confirm it before deleting its predecessor.
class YubikeyKeychainStore {
  const YubikeyKeychainStore(this._storage);
  final FlutterSecureStorage _storage;
  static const options = IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device);
  static const _first = SecureStorageKeys.yubikeyLock;
  static const _second = '${_first}_alternate';

  Future<String?> _read(String key) async {
    final value = await _storage.read(key: key, iOptions: options);
    // The plugin's second (synchronizable) lookup can mask an inaccessible item.
    if (value == null && await _storage.containsKey(key: key, iOptions: options)) {
      throw StateError('Device-only keychain item is unreadable');
    }
    return value;
  }

  Future<void> _delete(String key) async {
    try {
      await _storage.delete(key: key, iOptions: options);
    } catch (_) {
      // A lost acknowledgement can still be confirmed by an independent lookup.
    }
    if (await _storage.containsKey(key: key, iOptions: options)) {
      throw StateError('Device-only keychain deletion is unconfirmed');
    }
  }

  Future<({String key, String? value})> _current() async {
    final first = await _read(_first);
    final second = await _read(_second);
    if (second == null) return (key: _first, value: first);
    if (first == null) return (key: _second, value: second);

    // Both may exist after interruption between adding and retiring an item.
    final difference = YubikeyLockState.decode(first).revision - YubikeyLockState.decode(second).revision;
    if (difference.abs() != 1) throw StateError('Inconsistent keychain revisions');
    await _delete(difference > 0 ? _second : _first);
    return difference > 0 ? (key: _first, value: first) : (key: _second, value: second);
  }

  Future<String?> read() async => (await _current()).value;

  Future<void> write(String value) async {
    final current = await _current();
    if (current.value == value) return;
    final revision = YubikeyLockState.decode(value).revision;
    if (current.value != null && revision != YubikeyLockState.decode(current.value!).revision + 1) {
      throw StateError('Unexpected keychain revision');
    }
    final nextKey = current.value == null || current.key == _second ? _first : _second;
    await _storage.write(key: nextKey, value: value, iOptions: options);
    if (await _read(nextKey) != value) throw StateError('Device-only keychain write is unconfirmed');
    if (current.value != null) await _delete(current.key);
  }

  Future<void> delete() async {
    await _delete(_first);
    await _delete(_second);
  }
}
