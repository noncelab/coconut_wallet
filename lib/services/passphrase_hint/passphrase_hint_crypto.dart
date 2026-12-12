import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';

/// 보관함 번호와 용도별 키. 기본 지갑 키(B)에서만 나온다.
class PassphraseHintKeys {
  const PassphraseHintKeys({
    required this.lockerId,
    required this.boxKey,
    required this.checkKey,
    required this.editKey,
  });

  final Uint8List lockerId;
  final Uint8List boxKey;
  final Uint8List checkKey;
  final Uint8List editKey;

  String get lockerIdHex => Codec.encodeHex(lockerId);
}

/// 지키는 지갑(P)으로 만든 답 확인값과 수정 토큰
class PassphraseHintProof {
  const PassphraseHintProof({required this.check, required this.token});

  final Uint8List check;
  final Uint8List token;

  String get checkHex => Codec.encodeHex(check);
  String get tokenHex => Codec.encodeHex(token);
}

/// 상자 안의 기록. JSON 키 순서(q p c d r)까지 데모와 같아야 고정 값이 맞는다.
class PassphraseHintRecord {
  const PassphraseHintRecord({
    required this.hint,
    required this.path,
    required this.checkHex,
    required this.day,
    required this.revision,
  });

  final String hint;

  /// 지키는 지갑의 실제 경로(강화 인덱스)
  final List<int> path;
  final String checkHex;

  /// 1970-01-01부터 센 날짜
  final int day;
  final int revision;

  Map<String, Object> toJson() => {'q': hint, 'p': path, 'c': checkHex, 'd': day, 'r': revision};

  /// 경로는 강화 인덱스 세 개, 답 확인값은 소문자 hex 64자리, 판 번호는 1부터
  bool get isValid =>
      path.length == 3 &&
      path.every((i) => i >= 0x80000000 && i <= 0xffffffff) &&
      RegExp(r'^[0-9a-f]{64}$').hasMatch(checkHex) &&
      revision >= 1;

  static PassphraseHintRecord fromJson(Object? json) {
    if (json is! Map<String, dynamic>) throw const FormatException('record');
    final q = json['q'], p = json['p'], c = json['c'], d = json['d'], r = json['r'];
    if (q is! String || p is! List || p.any((i) => i is! int) || c is! String || d is! int || r is! int) {
      throw const FormatException('record fields');
    }
    final record = PassphraseHintRecord(hint: q, path: List<int>.from(p), checkHex: c, day: d, revision: r);
    if (!record.isValid) throw const FormatException('record values');
    return record;
  }

  // 저장한 곳의 달력 날짜를 보존해 다른 시간대에서도 같은 날짜로 표시한다.
  static int today([DateTime? now]) {
    final n = now ?? DateTime.now();
    return DateTime.utc(n.year, n.month, n.day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
  }
}

/// 상자 첫 바이트가 이 앱이 아는 버전보다 크다. 앱 업데이트가 필요하다.
class PassphraseHintNewerBoxException implements Exception {
  const PassphraseHintNewerBoxException(this.version);
  final int version;
}

/// 힌트가 상자 한 칸(510바이트)을 넘는다
class PassphraseHintTooLongException implements Exception {
  const PassphraseHintTooLongException(this.bytes);
  final int bytes;
}

/// 패스프레이즈 힌트 보관의 암호 계산(DEV-SPEC §1). demo.html Core와 바이트 단위로 같다.
///
/// - B: 같은 시드를 패스프레이즈 없이 연 m/84'/coin'/0' 계정의 공개키(33)‖체인코드(32)
/// - P: 지키려는 패스프레이즈 지갑 계정의 같은 형식 키
class PassphraseHintCrypto {
  PassphraseHintCrypto._();

  static const int version = 1;
  static const int accountKeyLength = 65;
  static const int _padLength = 512;
  static const int _nonceLength = 12;
  static const int _macLength = 16;
  static const int recordRoom = _padLength - 2;
  static const int boxLength = 1 + _nonceLength + _padLength + _macLength;

  static final AesGcm _aes = AesGcm.with256bits();
  static final Random _random = Random.secure();

  /// 계정 확장 공개키를 공개키‖체인코드 65바이트로
  static Uint8List accountKey(ExtendedPublicKey key) {
    if (key.publicKey.length != 33 || key.chainCode.length != 32) {
      throw ArgumentError('account key must be a compressed public key and a 32-byte chain code');
    }
    return Uint8List(accountKeyLength)
      ..setAll(0, key.publicKey)
      ..setAll(33, key.chainCode);
  }

  static PassphraseHintKeys deriveKeys(Uint8List base, NetworkType network) {
    _checkAccountKey(base);
    final root = _hmac(utf8.encode('coconut/passphrase-hint/v1/$network'), base);
    Uint8List sub(String label) => _hmac(root, [...utf8.encode(label), 1]);
    final keys = PassphraseHintKeys(
      lockerId: sub('locker-id'),
      boxKey: sub('box-key'),
      checkKey: sub('check-key'),
      editKey: sub('edit-key'),
    );
    root.fillRange(0, root.length, 0);
    return keys;
  }

  static PassphraseHintProof proof(PassphraseHintKeys keys, Uint8List protectedKey) {
    _checkAccountKey(protectedKey);
    return PassphraseHintProof(check: _hmac(keys.checkKey, protectedKey), token: _hmac(keys.editKey, protectedKey));
  }

  /// 서버가 저장하는 토큰 해시
  static String tokenHashHex(Uint8List token) => hash.sha256.convert(token).toString();

  /// 서버의 버전 표시(ETag)
  static String etag(Uint8List box) => hash.sha256.convert(box).toString();

  /// 기록을 JSON으로 바꿨을 때의 바이트 수. 편집기의 남은 칸 계산에 쓴다
  static int recordBytes(PassphraseHintRecord record) => utf8.encode(jsonEncode(record.toJson())).length;

  static Future<Uint8List> seal(PassphraseHintKeys keys, PassphraseHintRecord record, {List<int>? nonce}) async {
    if (!record.isValid) throw ArgumentError('record');
    final json = utf8.encode(jsonEncode(record.toJson()));
    if (json.length > recordRoom) throw PassphraseHintTooLongException(json.length);
    final n = nonce ?? List<int>.generate(_nonceLength, (_) => _random.nextInt(256));
    if (n.length != _nonceLength) throw ArgumentError('nonce');
    final plain =
        Uint8List(_padLength)
          ..[0] = json.length >> 8
          ..[1] = json.length & 0xff
          ..setAll(2, json);
    final sealed = await _aes.encrypt(plain, secretKey: SecretKey(keys.boxKey), nonce: n, aad: _aad(keys));
    return Uint8List.fromList([version, ...n, ...sealed.cipherText, ...sealed.mac.bytes]);
  }

  /// 열 수 없으면 throw. 새 버전 상자는 [PassphraseHintNewerBoxException]
  static Future<PassphraseHintRecord> open(PassphraseHintKeys keys, Uint8List box) async {
    if (box.isNotEmpty && box[0] > version) throw PassphraseHintNewerBoxException(box[0]);
    if (box.length != boxLength || box[0] != version) throw const FormatException('box');
    final sealed = SecretBox(
      box.sublist(1 + _nonceLength, box.length - _macLength),
      nonce: box.sublist(1, 1 + _nonceLength),
      mac: Mac(box.sublist(box.length - _macLength)),
    );
    final plain = await _aes.decrypt(sealed, secretKey: SecretKey(keys.boxKey), aad: _aad(keys));
    final length = (plain[0] << 8) | plain[1];
    if (length > recordRoom) throw const FormatException('record length');
    return PassphraseHintRecord.fromJson(jsonDecode(utf8.decode(plain.sublist(2, 2 + length))));
  }

  static List<int> _aad(PassphraseHintKeys keys) => [version, ...keys.lockerId];

  static Uint8List _hmac(List<int> key, List<int> message) =>
      Uint8List.fromList(hash.Hmac(hash.sha256, key).convert(message).bytes);

  static void _checkAccountKey(Uint8List key) {
    if (key.length != accountKeyLength) throw ArgumentError('account key must be $accountKeyLength bytes');
  }
}
