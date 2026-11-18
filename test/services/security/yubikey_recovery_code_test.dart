import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/services/security/yubikey_recovery_code.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('issues 16 fresh bytes with eight uppercase four-digit groups; reroll invalidates the previous draft', () {
    final draft = YubikeyRecoveryCode();
    final first = draft.display;
    expect(first, matches(RegExp(r'^(?:[0-9A-F]{4}-){7}[0-9A-F]{4}$')));
    final record = draft.confirm(first)!;
    expect(record.salt, hasLength(16));
    expect(record.hash.bytes, hasLength(32));
    expect(draft.confirm(first)!.salt, isNot(orderedEquals(record.salt)));
    draft.reroll();
    expect(draft.display, isNot(first));
    expect(draft.confirm(first), isNull);
    expect(draft.confirm(draft.display), isNotNull);
    draft.dispose();
    expect(() => draft.display, throwsStateError);
    expect(draft.reroll, throwsStateError);
    expect(() => draft.confirm(first), throwsStateError);
  });

  final salt = Uint8List.fromList(List.generate(16, (i) => 15 - i));
  final bytes = Uint8List.fromList([
    0,
    0x11,
    0x1a,
    0xbc,
    0xde,
    0xff,
    0x01,
    0x23,
    0x45,
    0x67,
    0x89,
    0xab,
    0xcd,
    0xef,
    0x01,
    0x01,
  ]);
  final hash = sha256.convert([...utf8.encode('onl.coconut.wallet/yubikey/recovery/v1\u0000'), ...salt, ...bytes]);
  final record = YubikeyRecoveryRecord(salt: salt, hash: hash);
  const code = '00111ABCDEFF0123456789ABCDEF0101';

  test('domain, salt and 16 raw bytes match the independent SHA-256 vector after normalization', () {
    expect(YubikeyRecoveryCode.matches(record, 'oOIl-labc deff\nOl23 4567\t89ab cdef oIoL'), isTrue);
    expect(YubikeyRecoveryCode.matches(record, code), isTrue);
    expect(YubikeyRecoveryCode.matches(record, 'F${code.substring(1)}'), isFalse);
    expect(YubikeyRecoveryCode.matches(record, '${code.substring(0, 31)}F'), isFalse);
    final differentDomain = YubikeyRecoveryRecord(salt: salt, hash: sha256.convert([...salt, ...bytes]));
    expect(YubikeyRecoveryCode.matches(differentDomain, code), isFalse);
  });

  test('malformed lengths, punctuation, Unicode lookalikes and non-hex letters are not guesses', () {
    for (final input in [
      '',
      code.substring(1),
      '${code}0',
      '${code.substring(1)}G',
      '${code.substring(1)}１',
      '${code.substring(1)}ß',
      '${code.substring(1)}_',
      '----',
      '0x$code',
    ]) {
      expect(
        () => YubikeyRecoveryCode.matches(record, input),
        throwsA(
          isA<YubikeyRecoveryException>().having((e) => e.reason, 'reason', YubikeyRecoveryFailure.invalidFormat),
        ),
      );
    }
  });
}
