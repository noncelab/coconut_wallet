import 'dart:async';
import 'dart:convert';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_api.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_crypto.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:flutter/foundation.dart';

/// 휴대폰에 두는 사본. 기본 지갑 키(B)와 중간 키(R)는 두지 않는다(DEV-SPEC §2).
class HintCache {
  const HintCache({required this.keys, required this.box, required this.etag, required this.record});

  final PassphraseHintKeys keys;
  final Uint8List box;
  final String etag;
  final PassphraseHintRecord record;

  String toStorage() => jsonEncode({
    'lockerId': base64Encode(keys.lockerId),
    'boxKey': base64Encode(keys.boxKey),
    'checkKey': base64Encode(keys.checkKey),
    'editKey': base64Encode(keys.editKey),
    'box': base64Encode(box),
    'etag': etag,
  });
}

/// 기본 지갑 키로 서버를 찾아본 결과(규칙 1)
sealed class HintLookup {
  const HintLookup();
}

/// 404. "힌트가 없어요"라고 말해도 되는 유일한 경우
class HintAbsent extends HintLookup {
  const HintAbsent();
}

class HintFound extends HintLookup {
  const HintFound(this.record, this.box, this.etag);
  final PassphraseHintRecord record;
  final Uint8List box;
  final String etag;
}

/// 새 버전 앱이 저장한 상자. 앱을 업데이트해야 연다
class HintNeedsUpdate extends HintLookup {
  const HintNeedsUpdate();
}

/// 연결 실패, 그 밖의 응답, 열리지 않는 상자. 힌트가 없다는 뜻이 아니다
class HintUnavailable extends HintLookup {
  const HintUnavailable();
}

/// 저장 전 확인(규칙 5)
sealed class HintSetup {
  const HintSetup();
}

class HintSetupNew extends HintSetup {
  const HintSetupNew();
}

/// 이 지갑의 힌트가 이미 있다. 사본에 넣었다
class HintSetupMine extends HintSetup {
  const HintSetupMine(this.cache);
  final HintCache cache;
}

/// 같은 니모닉의 다른 패스프레이즈 지갑 힌트가 있다. 니모닉 하나에 힌트 하나
class HintSetupOtherOwner extends HintSetup {
  const HintSetupOtherOwner(this.record);
  final PassphraseHintRecord record;
}

class HintSetupNeedsUpdate extends HintSetup {
  const HintSetupNeedsUpdate();
}

class HintSetupUnavailable extends HintSetup {
  const HintSetupUnavailable();
}

/// 새로 저장한 결과(규칙 2)
sealed class HintSaveResult {
  const HintSaveResult();
}

class HintSaved extends HintSaveResult {
  const HintSaved(this.cache);
  final HintCache cache;
}

/// 다른 휴대폰에서 먼저 이 지갑의 힌트를 저장했다. 서버 사본으로 맞췄다
class HintSavedElsewhere extends HintSaveResult {
  const HintSavedElsewhere(this.cache);
  final HintCache cache;
}

class HintSaveOtherOwner extends HintSaveResult {
  const HintSaveOtherOwner(this.record);
  final PassphraseHintRecord record;
}

class HintSaveNeedsUpdate extends HintSaveResult {
  const HintSaveNeedsUpdate();
}

/// 저장했는지 모른다. 사본에는 아무것도 넣지 않았다
class HintSaveFailed extends HintSaveResult {
  const HintSaveFailed();
}

/// 고친 결과(규칙 3)
sealed class HintUpdateResult {
  const HintUpdateResult();
}

class HintUpdated extends HintUpdateResult {
  const HintUpdated(this.cache);
  final HintCache cache;
}

/// 다른 휴대폰에서 먼저 고쳤다. 서버 사본으로 맞췄다
class HintUpdateConflict extends HintUpdateResult {
  const HintUpdateConflict(this.cache);
  final HintCache cache;
}

/// 서버에 힌트가 없다(다른 휴대폰에서 지웠을 수 있다). 사본은 그대로 둔다
class HintUpdateGone extends HintUpdateResult {
  const HintUpdateGone();
}

class HintUpdateForbidden extends HintUpdateResult {
  const HintUpdateForbidden();
}

/// 고쳐졌는지 모른다. 사본은 그대로 둔다
class HintUpdateUnconfirmed extends HintUpdateResult {
  const HintUpdateUnconfirmed();
}

/// 새 버전 앱이 저장한 상자를 만났다. 앱을 업데이트해야 고칠 수 있다
class HintUpdateNeedsUpdate extends HintUpdateResult {
  const HintUpdateNeedsUpdate();
}

/// 지운 결과(규칙 4)
enum HintDeleteResult {
  deleted,
  alreadyGone,

  /// 403이거나, 결과를 모르거나, 휴대폰 사본을 읽지 못했다. 사본은 그대로 둔다
  kept,
}

/// 패스프레이즈 힌트 보관의 서버·사본 규칙(DEV-SPEC §4). 화면은 결과의 종류만 보고 문구를 고른다.
///
/// 서버 상태는 서버가 직접 답한 것만 말한다. 저장·고치기는 언제나 다시 읽어 확인하고,
/// "없다"는 보관함이 없다는 서버 표시가 붙은 404일 때뿐이다.
class PassphraseHintService {
  PassphraseHintService({
    required PassphraseHintApi api,
    required SecureStorageRepository storage,
    DateTime Function()? now,
  }) : _api = api,
       _storage = storage,
       _now = now ?? DateTime.now;

  final PassphraseHintApi _api;
  final SecureStorageRepository _storage;
  final DateTime Function() _now;
  final Map<int, Future<void>> _queues = {};

  /// 기본 지갑 키(B)로 보관함 열쇠를 만든다
  PassphraseHintKeys keysFor(Uint8List base) => PassphraseHintCrypto.deriveKeys(base, NetworkType.currentNetworkType);

  /// 떠올린 답(또는 스캔한 지갑)이 힌트를 저장한 지갑과 같은지
  static bool matches(PassphraseHintRecord record, PassphraseHintKeys keys, Uint8List candidate) =>
      PassphraseHintCrypto.proof(keys, candidate).checkHex == record.checkHex;

  /// 지키는 지갑의 계정 경로(m/purpose'/coin'/account'). 강화 인덱스 세 개가 아니면 저장할 때 거절된다
  static List<int> pathOf(String derivationPath) {
    final parts = derivationPath.split('/');
    if (parts.first != 'm') throw ArgumentError.value(derivationPath, 'derivationPath');
    return [
      for (final part in parts.skip(1))
        part.endsWith("'") || part.endsWith('h')
            ? int.parse(part.substring(0, part.length - 1)) + 0x80000000
            : int.parse(part),
    ];
  }

  static String pathText(List<int> path) =>
      "m/${path.map((i) => i >= 0x80000000 ? "${i - 0x80000000}'" : '$i').join('/')}";

  /// 찾아보기. Care+ 없이도 된다
  Future<HintLookup> lookup(PassphraseHintKeys keys) async => _open(keys, await _api.read(keys.lockerIdHex));

  /// 저장 전 확인(규칙 5). 관리 화면을 열 때 사본의 열쇠와 지갑 키로 서버와 맞추는 데도 쓴다.
  /// 이 지갑의 힌트면 사본에 넣고, 다른 지갑이 보관함을 쓰고 있으면 이 지갑의 낡은 사본을 지운다.
  Future<HintSetup> prepare({
    required int walletId,
    required PassphraseHintKeys keys,
    required Uint8List protectedKey,
  }) => _serial(walletId, () async {
    final proof = _proofFor(keys, protectedKey);
    switch (await lookup(keys)) {
      case HintAbsent():
        return const HintSetupNew();
      case HintNeedsUpdate():
        return const HintSetupNeedsUpdate();
      case HintUnavailable():
        return const HintSetupUnavailable();
      case HintFound(:final record, :final box, :final etag):
        if (record.checkHex != proof.checkHex) {
          await _forget(walletId);
          return HintSetupOtherOwner(record);
        }
        return HintSetupMine(await _remember(walletId, HintCache(keys: keys, box: box, etag: etag, record: record)));
    }
  });

  /// 새로 저장(규칙 2). 서버 답과 상관없이 다시 읽어서 판단한다
  Future<HintSaveResult> create({
    required int walletId,
    required PassphraseHintKeys keys,
    required Uint8List protectedKey,
    required String hint,
    required List<int> path,
  }) => _serial(walletId, () async {
    final proof = _proofFor(keys, protectedKey);
    final record = PassphraseHintRecord(
      hint: hint,
      path: path,
      checkHex: proof.checkHex,
      day: PassphraseHintRecord.today(_now()),
      revision: 1,
    );
    final box = await PassphraseHintCrypto.seal(keys, record);
    await _api.create(keys.lockerIdHex, box, proof.token);
    switch (await lookup(keys)) {
      case HintFound(record: final server, box: final serverBox, :final etag):
        if (server.checkHex != proof.checkHex) {
          await _forget(walletId);
          return HintSaveOtherOwner(server);
        }
        final cache = await _remember(walletId, HintCache(keys: keys, box: serverBox, etag: etag, record: server));
        // 같은 글이면 내 저장이다(이번 상자거나, 답을 잃은 내 앞선 저장)
        return server.hint == hint ? HintSaved(cache) : HintSavedElsewhere(cache);
      case HintNeedsUpdate():
        return const HintSaveNeedsUpdate();
      case HintAbsent() || HintUnavailable():
        return const HintSaveFailed();
    }
  });

  /// 고치기(규칙 3). [expectedEtag]는 편집기가 보여 준 판의 ETag다.
  /// 그 사이 사본이 다른 판으로 바뀌었으면 서버에 보내지 않고 충돌로 돌려준다.
  Future<HintUpdateResult> update({
    required int walletId,
    required Uint8List protectedKey,
    required String hint,
    required String expectedEtag,
  }) => _serial(walletId, () async {
    final cache = await load(walletId, protectedKey: protectedKey);
    if (cache == null) return const HintUpdateUnconfirmed();
    if (cache.etag != expectedEtag) return HintUpdateConflict(cache);
    final proof = PassphraseHintCrypto.proof(cache.keys, protectedKey);
    final record = PassphraseHintRecord(
      hint: hint,
      path: cache.record.path,
      checkHex: cache.record.checkHex,
      day: PassphraseHintRecord.today(_now()),
      revision: cache.record.revision + 1,
    );
    final box = await PassphraseHintCrypto.seal(cache.keys, record);
    final sent = await _api.update(cache.keys.lockerIdHex, box, proof.token, cache.etag);
    if (sent.outcome == HintServerOutcome.absent) return const HintUpdateGone();
    if (sent.outcome == HintServerOutcome.forbidden) return const HintUpdateForbidden();

    switch (await lookup(cache.keys)) {
      case HintFound(record: final server, box: final serverBox, :final etag):
        if (server.checkHex != cache.record.checkHex) return const HintUpdateForbidden();
        // 서버가 그대로면 내 요청은 닿지 않았다. 사본도 그대로 둔다
        if (listEquals(serverBox, cache.box)) return const HintUpdateUnconfirmed();
        final adopted = await _remember(
          walletId,
          HintCache(keys: cache.keys, box: serverBox, etag: etag, record: server),
        );
        // 같은 글이면 고쳐진 것이다(이번 상자거나, 답을 잃은 내 앞선 요청). 다른 글은 다른 휴대폰이 먼저 고친 것이다
        // (내 요청은 If-Match가 옛 판이라 그 위에 늦게 닿을 수 없다)
        return server.hint == hint ? HintUpdated(adopted) : HintUpdateConflict(adopted);
      case HintAbsent():
        return const HintUpdateGone();
      case HintNeedsUpdate():
        return const HintUpdateNeedsUpdate();
      case HintUnavailable():
        return const HintUpdateUnconfirmed();
    }
  });

  /// 지우기(규칙 4). Care+ 없이도 된다. 서버가 지웠거나 없다고 답할 때만 사본을 지운다
  Future<HintDeleteResult> delete({required int walletId, required Uint8List protectedKey}) =>
      _serial(walletId, () async {
        final cache = await load(walletId, protectedKey: protectedKey);
        if (cache == null) return HintDeleteResult.kept;
        final proof = PassphraseHintCrypto.proof(cache.keys, protectedKey);
        switch ((await _api.delete(cache.keys.lockerIdHex, proof.token)).outcome) {
          case HintServerOutcome.ok:
            await _forget(walletId);
            return HintDeleteResult.deleted;
          case HintServerOutcome.absent:
            await _forget(walletId);
            return HintDeleteResult.alreadyGone;
          case HintServerOutcome.forbidden ||
              HintServerOutcome.stale ||
              HintServerOutcome.exists ||
              HintServerOutcome.uncertain:
            return HintDeleteResult.kept;
        }
      });

  /// 지갑을 지운 뒤 부른다. 서버의 힌트는 복구에 쓰니 두고 휴대폰 사본만 지운다.
  /// 그때 돌고 있던 확인이 늦게 끝나 사본을 되살리지 않게, 그 일들 뒤에 선다
  Future<void> forgetLocal(int walletId) => _serial(walletId, () => _forget(walletId));

  /// 이 지갑([protectedKey])의 휴대폰 사본. 없거나 읽을 수 없거나 다른 지갑의 것이면 null이고, 아무것도 지우지 않는다.
  /// 반드시 지갑 자신의 계정 키로 부른다. 답 후보나 스캔한 키는 [matches]로 확인한다.
  Future<HintCache?> load(int walletId, {required Uint8List protectedKey}) async {
    try {
      final raw = await _storage.read(key: _storageKey(walletId));
      if (raw == null) return null;
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final keys = PassphraseHintKeys(
        lockerId: base64Decode(json['lockerId'] as String),
        boxKey: base64Decode(json['boxKey'] as String),
        checkKey: base64Decode(json['checkKey'] as String),
        editKey: base64Decode(json['editKey'] as String),
      );
      final box = base64Decode(json['box'] as String);
      final record = await PassphraseHintCrypto.open(keys, box);
      if (!matches(record, keys, protectedKey)) return null;
      return HintCache(keys: keys, box: box, etag: json['etag'] as String, record: record);
    } catch (e) {
      Logger.error('[PassphraseHint] cache unreadable: ${e.runtimeType}');
      return null;
    }
  }

  static String _storageKey(int walletId) => '${SecureStorageKeys.passphraseHintPrefix}$walletId';

  /// B와 P가 같으면(패스프레이즈 없는 지갑을 지키려는 것) 받지 않는다
  static PassphraseHintProof _proofFor(PassphraseHintKeys keys, Uint8List protectedKey) {
    final own = PassphraseHintCrypto.deriveKeys(protectedKey, NetworkType.currentNetworkType);
    if (listEquals(own.lockerId, keys.lockerId)) throw ArgumentError('protected key is the base key');
    return PassphraseHintCrypto.proof(keys, protectedKey);
  }

  Future<HintLookup> _open(PassphraseHintKeys keys, HintServerResult read) async {
    final box = read.box;
    switch (read.outcome) {
      case HintServerOutcome.absent:
        return const HintAbsent();
      // ETag가 상자와 맞지 않는 답은 믿지 않는다(그 ETag로 보지 못한 판을 덮어쓸 수 있다)
      case HintServerOutcome.ok when box != null && read.etag == PassphraseHintCrypto.etag(box):
        try {
          return HintFound(await PassphraseHintCrypto.open(keys, box), box, read.etag!);
        } on PassphraseHintNewerBoxException {
          return const HintNeedsUpdate();
        } catch (_) {
          return const HintUnavailable();
        }
      default:
        return const HintUnavailable();
    }
  }

  /// 서버 결과를 이미 받은 뒤라 사본 쓰기가 실패해도 결과는 그대로 돌려준다. 관리 화면을 열 때 다시 맞춘다.
  Future<HintCache> _remember(int walletId, HintCache cache) async {
    try {
      await _storage.write(key: _storageKey(walletId), value: cache.toStorage());
    } catch (e) {
      Logger.error('[PassphraseHint] write cache failed: ${e.runtimeType}');
    }
    return cache;
  }

  /// 서버가 확인해 준 결과는 사본 지우기가 실패해도 그대로 돌려준다. 남은 사본은 관리 화면이 다시 맞춘다.
  Future<void> _forget(int walletId) async {
    try {
      await _storage.delete(key: _storageKey(walletId));
    } catch (e) {
      Logger.error('[PassphraseHint] delete cache failed: ${e.runtimeType}');
    }
  }

  /// 같은 지갑의 작업은 한 줄로 처리한다. 늦게 끝난 확인이 더 새 사본을 덮지 않게 한다
  Future<T> _serial<T>(int walletId, Future<T> Function() job) {
    final previous = _queues[walletId] ?? Future<void>.value();
    final result = previous.then((_) => job());
    final tail = result.then<void>((_) {}, onError: (_) {});
    _queues[walletId] = tail;
    tail.whenComplete(() {
      if (identical(_queues[walletId], tail)) _queues.remove(walletId);
    });
    return result;
  }
}
