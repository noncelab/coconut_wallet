import 'dart:async';
import 'dart:typed_data';

import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_api.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// HTTP 계약(DEV-SPEC §3)을 메모리에서 그대로 따르는 서버. 실패를 끼워 넣을 수 있다.
class FakePassphraseHintApi implements PassphraseHintApi {
  final lockers = <String, ({Uint8List box, String tokenHash, String etag})>{};
  final calls = <String>[];

  /// 다음 쓰기 요청 하나는 서버에 반영되지만 답이 사라진다
  bool loseNextReply = false;

  /// 다음 쓰기 요청 하나는 서버에 닿지 않는다
  bool dropNextWrite = false;

  /// 읽기가 모두 실패한다
  bool readFails = false;

  /// 다음 읽기 하나는 그때의 서버 상태를 읽고, 이 완료자가 끝날 때까지 답을 미룬다
  Completer<void>? holdNextRead;

  void put(String lockerId, Uint8List box, Uint8List token) =>
      lockers[lockerId] = (
        box: box,
        tokenHash: PassphraseHintCrypto.tokenHashHex(token),
        etag: PassphraseHintCrypto.etag(box),
      );

  @override
  Future<HintServerResult> read(String lockerId) async {
    calls.add('GET');
    if (readFails) return const HintServerResult.uncertain();
    final locker = lockers[lockerId];
    final hold = holdNextRead;
    holdNextRead = null;
    if (hold != null) await hold.future;
    if (locker == null) return const HintServerResult(HintServerOutcome.absent);
    return HintServerResult(HintServerOutcome.ok, box: locker.box, etag: locker.etag);
  }

  @override
  Future<HintServerResult> create(String lockerId, Uint8List box, Uint8List token) => _write('PUT create', () {
    if (lockers.containsKey(lockerId)) return const HintServerResult(HintServerOutcome.exists);
    put(lockerId, box, token);
    return HintServerResult(HintServerOutcome.ok, etag: lockers[lockerId]!.etag);
  });

  @override
  Future<HintServerResult> update(String lockerId, Uint8List box, Uint8List token, String ifMatch) =>
      _write('PUT update', () {
        final denied = _check(lockerId, token, ifMatch: ifMatch);
        if (denied != null) return denied;
        put(lockerId, box, token);
        return HintServerResult(HintServerOutcome.ok, etag: lockers[lockerId]!.etag);
      });

  @override
  Future<HintServerResult> delete(String lockerId, Uint8List token) => _write('DELETE', () {
    final denied = _check(lockerId, token);
    if (denied != null) return denied;
    lockers.remove(lockerId);
    return const HintServerResult(HintServerOutcome.ok);
  });

  HintServerResult? _check(String lockerId, Uint8List token, {String? ifMatch}) {
    final locker = lockers[lockerId];
    if (locker == null) return const HintServerResult(HintServerOutcome.absent);
    if (locker.tokenHash != PassphraseHintCrypto.tokenHashHex(token)) {
      return const HintServerResult(HintServerOutcome.forbidden);
    }
    if (ifMatch != null && locker.etag != ifMatch) return const HintServerResult(HintServerOutcome.stale);
    return null;
  }

  Future<HintServerResult> _write(String call, HintServerResult Function() apply) async {
    calls.add(call);
    if (dropNextWrite) {
      dropNextWrite = false;
      return const HintServerResult.uncertain();
    }
    final result = apply();
    if (loseNextReply) {
      loseNextReply = false;
      return const HintServerResult.uncertain();
    }
    return result;
  }
}

/// 휴대폰 보안 저장소 대신 쓰는 메모리 저장소
class MemorySecureStorage extends Fake implements FlutterSecureStorage {
  final values = <String, String>{};

  /// 지우기가 모두 실패한다(키체인 오류)
  bool failDeletes = false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final key = invocation.namedArguments[#key] as String?;
    switch (invocation.memberName) {
      case #read:
        return Future<String?>.value(values[key]);
      case #write:
        values[key!] = invocation.namedArguments[#value] as String;
        return Future<void>.value();
      case #delete:
        if (failDeletes) return Future<void>.error(Exception('keychain'));
        values.remove(key);
        return Future<void>.value();
      default:
        return super.noSuchMethod(invocation);
    }
  }
}
