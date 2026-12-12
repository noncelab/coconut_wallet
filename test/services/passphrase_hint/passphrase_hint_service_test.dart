import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_crypto.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_passphrase_hint_api.dart';

const _mnemonic = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
const _walletId = 7;
const _hint = '처음 혼자 바다 보러 간 날 속으로 고른 단어 넷';
const _path = [0x80000054, 0x80000001, 0x80000000];

Uint8List _account(String passphrase) {
  final seed = Seed.fromMnemonic(
    Uint8List.fromList(utf8.encode(_mnemonic)),
    passphrase: Uint8List.fromList(utf8.encode(passphrase)),
  );
  try {
    return PassphraseHintCrypto.accountKey(SingleSignatureVault.fromSeed(seed).keyStore.extendedPublicKey);
  } finally {
    seed.wipe();
  }
}

void main() {
  NetworkType.setNetworkType(NetworkType.regtest);
  final base = _account('');
  final mine = _account('ppoppi2015');
  final other = _account('another passphrase');

  late FakePassphraseHintApi server;
  late MemorySecureStorage storage;
  late PassphraseHintService service;
  late PassphraseHintKeys keys;

  setUp(() {
    NetworkType.setNetworkType(NetworkType.regtest);
    server = FakePassphraseHintApi();
    storage = MemorySecureStorage();
    service = PassphraseHintService(
      api: server,
      storage: SecureStorageRepository.withStorage(storage),
      now: () => DateTime.utc(2025, 12, 12),
    );
    keys = service.keysFor(base);
  });

  Future<HintSaveResult> create(Uint8List protectedKey, {String hint = _hint}) =>
      service.create(walletId: _walletId, keys: keys, protectedKey: protectedKey, hint: hint, path: _path);

  Future<HintSetup> prepare(Uint8List protectedKey) =>
      service.prepare(walletId: _walletId, keys: keys, protectedKey: protectedKey);

  Future<HintCache?> copy() => service.load(_walletId, protectedKey: mine);

  /// 편집기는 사본의 판을 보여 준다. [expectedEtag]를 주지 않으면 지금 사본의 판으로 고친다
  Future<HintUpdateResult> update(String hint, {String? expectedEtag}) async => service.update(
    walletId: _walletId,
    protectedKey: mine,
    hint: hint,
    expectedEtag: expectedEtag ?? (await copy())!.etag,
  );

  /// 다른 휴대폰이 같은 보관함에 직접 쓴 것처럼 서버 상태를 바꾼다
  Future<void> writeFromAnotherPhone(Uint8List protectedKey, String hint, {int revision = 1}) async {
    final proof = PassphraseHintCrypto.proof(keys, protectedKey);
    final record = PassphraseHintRecord(
      hint: hint,
      path: _path,
      checkHex: proof.checkHex,
      day: 20434,
      revision: revision,
    );
    server.put(keys.lockerIdHex, await PassphraseHintCrypto.seal(keys, record), proof.token);
  }

  /// 서버의 상자를 바꾼다. ETag는 바뀐 상자로 다시 계산한다
  void replaceBox(void Function(Uint8List box) change) {
    final locker = server.lockers[keys.lockerIdHex]!;
    final box = Uint8List.fromList(locker.box);
    change(box);
    server.lockers[keys.lockerIdHex] = (box: box, tokenHash: locker.tokenHash, etag: PassphraseHintCrypto.etag(box));
  }

  group('찾기(규칙 1): 서버가 없다고 표시한 404만 "없다"', () {
    test('보관함이 없으면 없음', () async {
      expect(await service.lookup(keys), isA<HintAbsent>());
    });

    test('서버에 닿지 않으면 없음이 아니라 확인 불가', () async {
      server.readFails = true;
      expect(await service.lookup(keys), isA<HintUnavailable>());
    });

    test('새 버전 앱이 저장한 상자는 업데이트 안내', () async {
      await writeFromAnotherPhone(mine, _hint);
      replaceBox((box) => box[0] = 2);
      expect(await service.lookup(keys), isA<HintNeedsUpdate>());
    });

    test('열리지 않는 상자는 확인 불가', () async {
      await writeFromAnotherPhone(mine, _hint);
      replaceBox((box) => box[60] ^= 1);
      expect(await service.lookup(keys), isA<HintUnavailable>());
    });

    test('ETag가 상자와 맞지 않는 답은 믿지 않는다', () async {
      await writeFromAnotherPhone(mine, _hint);
      final locker = server.lockers[keys.lockerIdHex]!;
      server.lockers[keys.lockerIdHex] = (box: locker.box, tokenHash: locker.tokenHash, etag: 'a' * 64);
      expect(await service.lookup(keys), isA<HintUnavailable>());
    });

    test('떠올린 답이 맞는지는 저장한 지갑 키로만 맞는다', () async {
      await writeFromAnotherPhone(mine, _hint);
      final found = await service.lookup(keys) as HintFound;
      expect(found.record.hint, _hint);
      expect(PassphraseHintService.matches(found.record, keys, mine), isTrue);
      expect(PassphraseHintService.matches(found.record, keys, other), isFalse);
    });
  });

  group('저장(규칙 2, 5)', () {
    test('저장하면 휴대폰 사본에는 보관함 번호, 용도별 키, 상자, ETag만 둔다', () async {
      final saved = await create(mine);
      expect(saved, isA<HintSaved>());
      expect(server.lockers[keys.lockerIdHex]!.box, (saved as HintSaved).cache.box);
      final stored = jsonDecode(storage.values['${SecureStorageKeys.passphraseHintPrefix}$_walletId']!) as Map;
      expect(stored.keys, unorderedEquals(['lockerId', 'boxKey', 'checkKey', 'editKey', 'box', 'etag']));
      final cache = await copy();
      expect(cache!.record.hint, _hint);
      expect(cache.record.revision, 1);
      expect(cache.record.day, PassphraseHintRecord.today(DateTime.utc(2025, 12, 12)));
    });

    test('답을 잃어도 다시 읽어서 저장된 것을 확인한다', () async {
      server.loseNextReply = true;
      expect(await create(mine), isA<HintSaved>());
      expect(await copy(), isNotNull);
    });

    test('서버에 닿았어도 다시 읽지 못하면 저장했다고 하지 않고 사본도 두지 않는다', () async {
      server.readFails = true;
      expect(await create(mine), isA<HintSaveFailed>());
      expect(server.lockers, isNotEmpty);
      expect(storage.values, isEmpty);
    });

    test('답을 잃은 저장을 다시 누르면 먼저 닿은 같은 힌트를 내 저장으로 본다', () async {
      server.loseNextReply = true;
      server.readFails = true;
      expect(await create(mine), isA<HintSaveFailed>());
      server.readFails = false;
      expect(await create(mine), isA<HintSaved>());
      expect((await copy())!.record.hint, _hint);
    });

    test('같은 지갑의 다른 휴대폰이 먼저 저장했으면(409) 그 힌트로 맞춘다', () async {
      await writeFromAnotherPhone(mine, '다른 휴대폰에서 먼저 쓴 힌트');
      final saved = await create(mine);
      expect(saved, isA<HintSavedElsewhere>());
      expect((saved as HintSavedElsewhere).cache.record.hint, '다른 휴대폰에서 먼저 쓴 힌트');
      expect((await copy())!.record.hint, '다른 휴대폰에서 먼저 쓴 힌트');
    });

    test('같은 니모닉의 다른 패스프레이즈 지갑 힌트가 있으면 덮어쓰지 않는다', () async {
      await writeFromAnotherPhone(other, '다른 지갑의 힌트');
      final before = server.lockers[keys.lockerIdHex]!.box;
      expect(await prepare(mine), isA<HintSetupOtherOwner>());
      expect(await create(mine), isA<HintSaveOtherOwner>());
      expect(server.lockers[keys.lockerIdHex]!.box, before);
      expect(storage.values, isEmpty);
    });

    group('다시 저장할 때', () {
      late String before;

      setUp(() async {
        expect(await create(mine), isA<HintSaved>());
        server.lockers.clear();
        expect(await prepare(mine), isA<HintSetupNew>());
        before = (await copy())!.etag;
        server.calls.clear();
      });

      Future<void> expectKept(Matcher result) async {
        expect(await create(mine), result);
        expect(server.calls, ['PUT create', 'GET']);
        expect((await copy())?.etag, before);
      }

      test('재조회가 실패하면 기존 사본을 유지한다', () async {
        server.readFails = true;
        await expectKept(isA<HintSaveFailed>());
      });

      test('쓰기 요청이 닿지 않아 재조회한 보관함이 비어 있으면 기존 사본을 유지한다', () async {
        server.dropNextWrite = true;
        await expectKept(isA<HintSaveFailed>());
      });

      test('새 버전 상자이면 기존 사본을 유지한다', () async {
        await writeFromAnotherPhone(mine, _hint);
        replaceBox((box) => box[0] = PassphraseHintCrypto.version + 1);
        await expectKept(isA<HintSaveNeedsUpdate>());
      });

      test('상자를 열 수 없으면 기존 사본을 유지한다', () async {
        await writeFromAnotherPhone(mine, _hint);
        replaceBox((box) => box[60] ^= 1);
        await expectKept(isA<HintSaveFailed>());
      });

      test('같은 지갑의 다른 힌트면 서버 사본으로 교체한다', () async {
        await writeFromAnotherPhone(mine, '다른 휴대폰에서 먼저 쓴 힌트');
        final remote = server.lockers[keys.lockerIdHex]!.etag;
        expect(remote, isNot(before));
        expect(await create(mine), isA<HintSavedElsewhere>());
        expect((await copy())?.etag, remote);
      });

      test('다른 지갑이 먼저 보관함을 쓰면 낡은 사본을 지운다', () async {
        await writeFromAnotherPhone(other, '다른 지갑의 힌트');
        expect(await create(mine), isA<HintSaveOtherOwner>());
        expect(await copy(), isNull);
        expect(storage.values, isEmpty);
        expect((await service.lookup(keys) as HintFound).record.hint, '다른 지갑의 힌트');
      });
    });

    test('다시 읽은 상자가 새 버전이면 업데이트 안내', () async {
      await writeFromAnotherPhone(mine, _hint);
      replaceBox((box) => box[0] = 2);
      expect(await create(mine), isA<HintSaveNeedsUpdate>());
      expect(storage.values, isEmpty);
    });

    test('저장 전 확인에서 이 지갑의 힌트가 이미 있으면 사본으로 가져온다', () async {
      await writeFromAnotherPhone(mine, _hint);
      expect(await prepare(mine), isA<HintSetupMine>());
      expect(await copy(), isNotNull);
    });

    test('저장 전 확인에서 서버에 닿지 않으면 새로 만들자고 하지 않는다', () async {
      server.readFails = true;
      expect(await prepare(mine), isA<HintSetupUnavailable>());
    });

    test('패스프레이즈 없는 지갑(기본 지갑 키 그대로)은 지킬 수 없다', () async {
      await expectLater(prepare(base), throwsArgumentError);
      await expectLater(create(base), throwsArgumentError);
      expect(server.calls, isEmpty);
    });
  });

  group('관리 화면을 열 때 서버와 맞추기', () {
    test('다른 휴대폰이 고쳤으면 사본을 그 내용으로 바꾼다', () async {
      await create(mine);
      await writeFromAnotherPhone(mine, '다른 휴대폰에서 고친 힌트', revision: 2);
      final setup = await prepare(mine);
      expect((setup as HintSetupMine).cache.record.hint, '다른 휴대폰에서 고친 힌트');
      expect((await copy())!.record.hint, '다른 휴대폰에서 고친 힌트');
    });

    test('다른 지갑이 보관함을 쓰고 있으면 이 지갑의 낡은 사본을 지운다', () async {
      await create(mine);
      server.lockers.clear();
      await writeFromAnotherPhone(other, '다른 지갑의 힌트');
      expect(await prepare(mine), isA<HintSetupOtherOwner>());
      expect(storage.values, isEmpty);
    });

    test('서버에 없거나 새 버전 상자면 사본을 그대로 둔다', () async {
      await create(mine);
      final locker = server.lockers.remove(keys.lockerIdHex)!;
      expect(await prepare(mine), isA<HintSetupNew>());
      expect(await copy(), isNotNull);
      server.lockers[keys.lockerIdHex] = locker;
      replaceBox((box) => box[0] = 2);
      expect(await prepare(mine), isA<HintSetupNeedsUpdate>());
      expect(await copy(), isNotNull);
    });

    test('서버에 닿지 않으면 사본을 그대로 둔다', () async {
      await create(mine);
      server.readFails = true;
      expect(await prepare(mine), isA<HintSetupUnavailable>());
      expect(await copy(), isNotNull);
    });
  });

  group('고치기(규칙 3)', () {
    test('고치면 서버와 사본이 같이 바뀌고 판이 하나 오른다', () async {
      await create(mine);
      expect(await update('고친 힌트'), isA<HintUpdated>());
      final cache = await copy();
      expect(cache!.record.hint, '고친 힌트');
      expect(cache.record.revision, 2);
      expect(server.lockers[keys.lockerIdHex]!.box, cache.box);
    });

    test('다른 휴대폰이 먼저 고쳤으면(412) 덮어쓰지 않고 그 내용으로 맞춘다', () async {
      await create(mine);
      await writeFromAnotherPhone(mine, '다른 휴대폰에서 고친 힌트', revision: 2);
      final updated = await update('이 휴대폰에서 고친 힌트');
      expect(updated, isA<HintUpdateConflict>());
      expect((updated as HintUpdateConflict).cache.record.hint, '다른 휴대폰에서 고친 힌트');
      expect((await service.lookup(keys) as HintFound).record.hint, '다른 휴대폰에서 고친 힌트');
    });

    test('편집기가 보여 준 판이 아니면 서버에 보내지 않고 충돌로 알려 준다', () async {
      final shown = (await create(mine) as HintSaved).cache.etag;
      await writeFromAnotherPhone(mine, '다른 휴대폰에서 고친 힌트', revision: 2);
      await prepare(mine);
      server.calls.clear();
      final updated = await update('이 휴대폰에서 고친 힌트', expectedEtag: shown);
      expect((updated as HintUpdateConflict).cache.record.hint, '다른 휴대폰에서 고친 힌트');
      expect(server.calls, isEmpty);
    });

    test('답을 잃어도 다시 읽어서 고쳐진 것을 확인한다', () async {
      await create(mine);
      server.loseNextReply = true;
      expect(await update('고친 힌트'), isA<HintUpdated>());
    });

    test('서버에 닿지 않았으면 고쳤다고 하지 않고 사본도 그대로', () async {
      await create(mine);
      server.dropNextWrite = true;
      expect(await update('고친 힌트'), isA<HintUpdateUnconfirmed>());
      expect((await copy())!.record.hint, _hint);
    });

    test('서버에 닿았어도 다시 읽지 못하면 고쳤다고 하지 않고 사본도 그대로', () async {
      await create(mine);
      server.readFails = true;
      expect(await update('고친 힌트'), isA<HintUpdateUnconfirmed>());
      expect((await copy())!.record.hint, _hint);
    });

    test('결과를 모르는 사이 다른 휴대폰이 고쳤으면 그 내용으로 맞추고 충돌로 알려 준다', () async {
      await create(mine);
      await writeFromAnotherPhone(mine, '다른 휴대폰에서 고친 힌트', revision: 2);
      server.dropNextWrite = true;
      final updated = await update('이 휴대폰에서 고친 힌트');
      expect((updated as HintUpdateConflict).cache.record.hint, '다른 휴대폰에서 고친 힌트');
    });

    test('결과를 모르는 사이 다른 휴대폰에서 지웠으면 없다고 알려 준다', () async {
      await create(mine);
      server.dropNextWrite = true;
      server.lockers.clear();
      expect(await update('고친 힌트'), isA<HintUpdateGone>());
    });

    test('같은 니모닉의 다른 지갑이 보관함을 새로 만들었으면(403) 고칠 수 없고 사본도 그대로', () async {
      await create(mine);
      server.lockers.clear();
      await writeFromAnotherPhone(other, '다른 지갑의 힌트');
      expect(await update('고친 힌트'), isA<HintUpdateForbidden>());
      expect((await copy())!.record.hint, _hint);
    });

    test('결과를 모르는 사이 다른 지갑이 보관함을 가져갔으면 고칠 수 없고 사본도 그대로', () async {
      await create(mine);
      server.lockers.clear();
      await writeFromAnotherPhone(other, '다른 지갑의 힌트');
      server.dropNextWrite = true;
      expect(await update('고친 힌트'), isA<HintUpdateForbidden>());
      expect((await copy())!.record.hint, _hint);
    });

    test('답을 잃은 고치기를 다시 누르면 먼저 닿은 같은 글을 고쳐진 것으로 본다', () async {
      await create(mine);
      server.loseNextReply = true;
      server.readFails = true;
      expect(await update('고친 힌트'), isA<HintUpdateUnconfirmed>());
      server.readFails = false;
      expect(await update('고친 힌트'), isA<HintUpdated>());
      expect((await copy())!.record.hint, '고친 힌트');
    });

    test('다른 휴대폰에서 지웠으면(404) 없다고 알려 준다', () async {
      await create(mine);
      server.lockers.clear();
      expect(await update('고친 힌트'), isA<HintUpdateGone>());
    });

    test('새 버전 앱이 상자를 바꿨으면 업데이트 안내', () async {
      await create(mine);
      replaceBox((box) => box[0] = 2);
      expect(await update('고친 힌트'), isA<HintUpdateNeedsUpdate>());
    });

    test('휴대폰 사본이 없으면 고쳤다고도 없다고도 하지 않는다', () async {
      expect(await update('고친 힌트', expectedEtag: 'a' * 64), isA<HintUpdateUnconfirmed>());
      expect(server.calls, isEmpty);
    });
  });

  group('지우기(규칙 4)', () {
    test('지우면(204) 사본도 지운다', () async {
      await create(mine);
      expect(await service.delete(walletId: _walletId, protectedKey: mine), HintDeleteResult.deleted);
      expect(server.lockers, isEmpty);
      expect(storage.values, isEmpty);
    });

    test('서버에 이미 없으면(404) 사본도 지운다', () async {
      await create(mine);
      server.lockers.clear();
      expect(await service.delete(walletId: _walletId, protectedKey: mine), HintDeleteResult.alreadyGone);
      expect(storage.values, isEmpty);
    });

    test('결과를 모르면 사본을 남겨 다시 지울 수 있게 한다', () async {
      await create(mine);
      server.dropNextWrite = true;
      expect(await service.delete(walletId: _walletId, protectedKey: mine), HintDeleteResult.kept);
      expect(server.lockers, isNotEmpty);
      expect(await copy(), isNotNull);
    });

    test('같은 니모닉의 다른 지갑이 보관함을 새로 만들었으면(403) 지우지 않고 사본도 그대로', () async {
      await create(mine);
      server.lockers.clear();
      await writeFromAnotherPhone(other, '다른 지갑의 힌트');
      expect(await service.delete(walletId: _walletId, protectedKey: mine), HintDeleteResult.kept);
      expect((await service.lookup(keys) as HintFound).record.hint, '다른 지갑의 힌트');
      expect(await copy(), isNotNull);
    });

    test('휴대폰 사본이 깨져 읽을 수 없으면 서버에 보내지 않고 지웠다고도 고쳤다고도 하지 않는다', () async {
      storage.values['${SecureStorageKeys.passphraseHintPrefix}$_walletId'] = '{';
      expect(await service.delete(walletId: _walletId, protectedKey: mine), HintDeleteResult.kept);
      expect(await update('고친 힌트', expectedEtag: 'a' * 64), isA<HintUpdateUnconfirmed>());
      expect(server.calls, isEmpty);
    });

    test('휴대폰 사본이 없으면 지웠다고 하지 않는다', () async {
      expect(await service.delete(walletId: _walletId, protectedKey: mine), HintDeleteResult.kept);
      expect(server.calls, isEmpty);
    });

    test('사본 지우기가 실패해도 서버가 지웠으면 지웠다고 알려 준다', () async {
      await create(mine);
      storage.failDeletes = true;
      expect(await service.delete(walletId: _walletId, protectedKey: mine), HintDeleteResult.deleted);
      expect(server.lockers, isEmpty);
    });
  });

  test('같은 지갑의 일은 차례로 한다: 먼저 시작한 확인이 늦게 끝나도 더 새 사본을 덮지 않는다', () async {
    await create(mine);
    final shown = (await copy())!.etag;
    final hold = server.holdNextRead = Completer<void>();
    final checking = prepare(mine);
    final updating = update('고친 힌트', expectedEtag: shown);
    // 차례가 없으면 이 사이에 고치기가 먼저 끝나고, 늦게 끝난 확인이 옛 판을 사본에 쓴다
    await Future<void>.delayed(const Duration(milliseconds: 100));
    hold.complete();
    expect(await checking, isA<HintSetupMine>());
    expect(await updating, isA<HintUpdated>());
    expect((await copy())!.record.hint, '고친 힌트');
  });

  test('지갑을 지운 뒤 늦게 끝난 확인이 사본을 되살리지 않는다. 서버의 힌트는 남는다', () async {
    await create(mine);
    final hold = server.holdNextRead = Completer<void>();
    final checking = prepare(mine);
    // 지갑 삭제는 보안 저장소의 사본을 서비스 밖에서 바로 지운다
    await Future<void>.delayed(const Duration(milliseconds: 50));
    storage.values.clear();
    final forgetting = service.forgetLocal(_walletId);
    hold.complete();
    expect(await checking, isA<HintSetupMine>());
    await forgetting;
    expect(storage.values, isEmpty);
    expect(server.lockers, isNotEmpty);
  });

  test('지갑 번호가 다시 쓰여 다른 지갑의 사본이 남아 있으면 보이지 않는다. 지우지는 않는다', () async {
    await create(mine);
    expect(await service.load(_walletId, protectedKey: other), isNull);
    expect(storage.values, isNotEmpty);
  });

  test('경로 표기', () {
    expect(PassphraseHintService.pathOf("m/84'/1'/0'"), _path);
    expect(PassphraseHintService.pathText(_path), "m/84'/1'/0'");
  });
}
