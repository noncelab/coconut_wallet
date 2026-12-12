import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

void main() {
  test('저장일은 UTC 날짜가 바뀌어도 호출자의 달력 날짜를 따른다', () {
    tz.initializeTimeZones();
    final morning = tz.TZDateTime(tz.getLocation('Asia/Seoul'), 2025, 12, 12, 8, 59);
    final evening = tz.TZDateTime(tz.getLocation('America/Los_Angeles'), 2025, 12, 12, 23, 59);
    expect(PassphraseHintRecord.today(morning), 20434);
    expect(PassphraseHintRecord.today(evening), 20434);
    expect(PassphraseHintRecord.today(morning.toUtc()), 20433);
  });

  final fixture =
      jsonDecode(File('test/fixtures/passphrase_hint/vectors.json').readAsStringSync()) as Map<String, dynamic>;
  final mnemonic = fixture['mnemonic'] as String;
  final passphrase = fixture['passphrase'] as String;

  Uint8List account(String pass, {String words = ''}) {
    final seed = Seed.fromMnemonic(
      Uint8List.fromList(utf8.encode(words.isEmpty ? mnemonic : words)),
      passphrase: Uint8List.fromList(utf8.encode(pass)),
    );
    try {
      return PassphraseHintCrypto.accountKey(SingleSignatureVault.fromSeed(seed).keyStore.extendedPublicKey);
    } finally {
      seed.wipe();
    }
  }

  PassphraseHintRecord recordOf(Map<String, dynamic> v) =>
      PassphraseHintRecord.fromJson(jsonDecode(v['record_json'] as String));

  for (final (name, network) in [('mainnet', NetworkType.mainnet), ('regtest', NetworkType.regtest)]) {
    group(name, () {
      final v = fixture[name] as Map<String, dynamic>;
      setUp(() => NetworkType.setNetworkType(network));

      test('coconut_lib로 만든 기본 지갑 키와 지키는 지갑 키가 고정 값과 같다', () {
        expect(Codec.encodeHex(account('')), '${v['base_pub']}${v['base_chain']}');
        expect(Codec.encodeHex(account(passphrase)), '${v['prot_pub']}${v['prot_chain']}');
      });

      test('보관함 번호, 용도별 키, 답 확인값, 수정 토큰이 고정 값과 같다', () {
        final keys = PassphraseHintCrypto.deriveKeys(account(''), network);
        final proof = PassphraseHintCrypto.proof(keys, account(passphrase));
        expect(keys.lockerIdHex, v['lockerId']);
        expect(Codec.encodeHex(keys.boxKey), v['boxKey']);
        expect(Codec.encodeHex(keys.checkKey), v['checkKey']);
        expect(Codec.encodeHex(keys.editKey), v['editKey']);
        expect(proof.checkHex, v['c']);
        expect(proof.tokenHex, v['token']);
        expect(PassphraseHintCrypto.tokenHashHex(proof.token), v['tokenHash']);
      });

      test('같은 nonce로 봉인한 상자와 ETag가 고정 값과 같고, 다시 열면 같은 기록이다', () async {
        final keys = PassphraseHintCrypto.deriveKeys(account(''), network);
        final record = recordOf(v);
        expect(utf8.decode(utf8.encode(jsonEncode(record.toJson()))), v['record_json']);
        final box = await PassphraseHintCrypto.seal(keys, record, nonce: Codec.decodeHex(v['nonce'] as String));
        expect(box.length, PassphraseHintCrypto.boxLength);
        expect(Codec.encodeHex(box), v['box']);
        expect(PassphraseHintCrypto.etag(box), v['etag']);
        final opened = await PassphraseHintCrypto.open(keys, box);
        expect(opened.hint, record.hint);
        expect(opened.path, record.path);
        expect(opened.checkHex, v['c']);
      });
    });
  }

  group('상자 열기', () {
    setUp(() => NetworkType.setNetworkType(NetworkType.mainnet));
    final record = PassphraseHintRecord(
      hint: '처음 혼자 바다 보러 간 날 속으로 고른 단어 넷',
      path: const [0x80000054, 0x80000000, 0x80000000],
      checkHex: 'ab' * 32,
      day: 20434,
      revision: 1,
    );

    test('다른 기본 지갑의 키로는 열리지 않는다', () async {
      final keys = PassphraseHintCrypto.deriveKeys(account(''), NetworkType.mainnet);
      final other = PassphraseHintCrypto.deriveKeys(
        account('', words: 'legal winner thank year wave sausage worth useful legal winner thank yellow'),
        NetworkType.mainnet,
      );
      final box = await PassphraseHintCrypto.seal(keys, record);
      await expectLater(PassphraseHintCrypto.open(other, box), throwsA(isA<SecretBoxAuthenticationError>()));
    });

    test('같은 기본 지갑이라도 네트워크가 다르면 다른 보관함이다', () {
      final base = account('');
      expect(
        PassphraseHintCrypto.deriveKeys(base, NetworkType.mainnet).lockerIdHex,
        isNot(PassphraseHintCrypto.deriveKeys(base, NetworkType.regtest).lockerIdHex),
      );
    });

    test('새 버전 상자는 업데이트 예외, 망가진 상자는 다른 예외', () async {
      final keys = PassphraseHintCrypto.deriveKeys(account(''), NetworkType.mainnet);
      final box = await PassphraseHintCrypto.seal(keys, record);
      final newer = Uint8List.fromList(box)..[0] = 2;
      await expectLater(PassphraseHintCrypto.open(keys, newer), throwsA(isA<PassphraseHintNewerBoxException>()));
      final damaged = Uint8List.fromList(box)..[40] ^= 1;
      await expectLater(PassphraseHintCrypto.open(keys, damaged), throwsA(isA<SecretBoxAuthenticationError>()));
      await expectLater(PassphraseHintCrypto.open(keys, box.sublist(0, 100)), throwsA(isA<FormatException>()));
    });

    test('기록은 510바이트까지 넣고 넘으면 봉인하지 않는다', () async {
      final keys = PassphraseHintCrypto.deriveKeys(account(''), NetworkType.mainnet);
      final empty = PassphraseHintRecord(
        hint: '',
        path: record.path,
        checkHex: record.checkHex,
        day: record.day,
        revision: record.revision,
      );
      final room = PassphraseHintCrypto.recordRoom - PassphraseHintCrypto.recordBytes(empty);
      PassphraseHintRecord withHint(String q) => PassphraseHintRecord(
        hint: q,
        path: record.path,
        checkHex: record.checkHex,
        day: record.day,
        revision: record.revision,
      );
      final fits = await PassphraseHintCrypto.seal(keys, withHint('a' * room));
      expect((await PassphraseHintCrypto.open(keys, fits)).hint.length, room);
      await expectLater(
        PassphraseHintCrypto.seal(keys, withHint('a' * (room + 1))),
        throwsA(isA<PassphraseHintTooLongException>()),
      );
    });

    test('경로는 강화 인덱스 세 개, 답 확인값은 소문자 hex 64자리, 판은 1부터여야 열고 봉인한다', () async {
      final keys = PassphraseHintCrypto.deriveKeys(account(''), NetworkType.mainnet);
      final good = record.toJson();
      for (final bad in <Map<String, Object>>[
        {...good, 'p': record.path.sublist(0, 2)},
        {
          ...good,
          'p': [84, 0x80000001, 0x80000000],
        },
        {
          ...good,
          'p': [0x80000054, 0x80000001, '0'],
        },
        {...good, 'c': record.checkHex.toUpperCase()},
        {...good, 'c': record.checkHex.substring(2)},
        {...good, 'r': 0},
      ]) {
        expect(() => PassphraseHintRecord.fromJson(bad), throwsFormatException, reason: '$bad');
      }
      final invalid = PassphraseHintRecord(
        hint: record.hint,
        path: record.path,
        checkHex: record.checkHex,
        day: record.day,
        revision: 0,
      );
      await expectLater(PassphraseHintCrypto.seal(keys, invalid), throwsArgumentError);
    });
  });
}
