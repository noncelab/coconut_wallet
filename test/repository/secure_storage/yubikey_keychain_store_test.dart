import 'dart:convert';

import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/services/security/yubikey_recovery_code.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/yubikey/yubikey_fakes.dart';

/// Models the fixed plugin's unsuccessful update/remove/add sequence and its nullable read.
class _Keychain extends Fake implements FlutterSecureStorage {
  final items = <String, String>{};
  bool writeUnavailable = false;
  bool loseWriteReply = false;
  bool deletionUnavailable = false;
  bool hideValues = false;
  bool presenceUnavailable = false;

  @override
  dynamic noSuchMethod(Invocation call) {
    final args = call.namedArguments;
    final key = args[#key] as String?;
    if (key != null) {
      final options = args[#iOptions] as IOSOptions;
      expect(options.params['accessibility'], 'unlocked_this_device');
      expect(options.params['synchronizable'], 'false');
    }
    switch (call.memberName) {
      case #read:
        return Future<String?>.value(hideValues ? null : items[key]);
      case #containsKey:
        if (presenceUnavailable) throw StateError('presence unavailable');
        return Future<bool>.value(items.containsKey(key));
      case #write:
        if (writeUnavailable) {
          items.remove(key);
          throw StateError('keychain update/add unavailable');
        }
        items[key!] = args[#value] as String;
        if (loseWriteReply) throw StateError('write acknowledgement lost');
      case #delete:
        if (deletionUnavailable) throw StateError('keychain deletion unavailable');
        items.remove(key);
      case #deleteAll:
        break; // The default accessibility class does not erase device-only items.
      default:
        return super.noSuchMethod(call);
    }
    return Future<void>.value();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Keychain keychain;
  late YubikeyLockState active;
  YubikeyLockRepository open() => YubikeyLockRepository(storage: SecureStorageRepository.withStorage(keychain));
  final protectionError = throwsA(isA<YubikeyStorageException>());
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    keychain = _Keychain();
    final code = YubikeyRecoveryCode();
    active = YubikeyLockState.enrolled(
      revision: 1,
      credentials: [
        YubikeyCredential(
          key: YubikeyPublicKey(Uint8List.fromList([1]), testCose),
          displayNumber: 1,
          createdAt: DateTime.utc(2026),
          transport: YubikeyTransport.nfc,
          signCount: 0,
        ),
      ],
      recovery: code.confirm(code.display)!,
    );
    code.dispose();
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('an iOS write failure preserves the last complete enrollment after reopening the store', () async {
    final repo = open();
    await repo.save(active);
    keychain.writeUnavailable = true;
    await expectLater(repo.save(active.updated(pausedForExpiry: true)), protectionError);
    expect((await open().read()).toJson(), active.toJson());
  });

  test('a nullable iOS read must prove absence, including after a failed explicit erase', () async {
    await open().save(active);
    keychain.hideValues = true;
    await expectLater(open().read(), protectionError);
    keychain.deletionUnavailable = true;
    await expectLater(open().clearWithWallet(), protectionError);
    expect(keychain.items, isNotEmpty);
  });

  test('an inconclusive iOS presence check never opens a fresh wallet', () async {
    keychain.presenceUnavailable = true;
    await expectLater(open().read(), protectionError);
    keychain.presenceUnavailable = false;
    expect((await open().read()).enabledIntent, isFalse);
  });

  test('a committed disable removes older credential material before reopening as disabled', () async {
    await open().save(active);
    keychain.deletionUnavailable = true;
    await expectLater(open().save(const YubikeyLockState.disabled(revision: 2)), protectionError);
    await expectLater(open().read(), protectionError);
    keychain.deletionUnavailable = false;
    expect((await open().read()).revision, 2);
    expect(keychain.items.values, hasLength(1));
    expect(YubikeyLockState.decode(keychain.items.values.single).credentials, isEmpty);
    await open().clearWithWallet();
    expect(keychain.items, isEmpty);
  });

  test('iOS reconciles a lost write acknowledgement through both slot rotations', () async {
    await open().save(active);
    final original = keychain.items.keys.single;
    keychain.loseWriteReply = true;
    final paused = active.updated(pausedForExpiry: true);
    await open().save(paused);
    expect((await open().read()).toJson(), paused.toJson());
    expect(keychain.items.keys.single, isNot(original));
    final resumed = paused.updated(pausedForExpiry: false);
    await open().save(resumed);
    expect((await open().read()).toJson(), resumed.toJson());
    expect(keychain.items.keys.single, original);
  });

  test('iOS keeps both items protected if an interrupted pair is corrupt or has conflicting revisions', () async {
    await open().save(active);
    final first = keychain.items.keys.single;
    await open().save(active.updated(pausedForExpiry: true));
    final current = Map.of(keychain.items);
    for (final damaged in [
      '{',
      current.values.single,
      jsonEncode(const YubikeyLockState.disabled(revision: 8).toJson()),
    ]) {
      keychain.items[first] = damaged;
      await expectLater(open().read(), protectionError);
      expect(keychain.items, {...current, first: damaged});
    }
  });

  test('an existing device-only record is accepted in its original key', () async {
    await open().save(active);
    expect(keychain.items.containsKey(SecureStorageKeys.yubikeyLock), isTrue);
    expect((await open().read()).toJson(), active.toJson());
  });
}
