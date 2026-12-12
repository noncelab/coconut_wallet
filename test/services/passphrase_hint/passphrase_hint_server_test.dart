// 실제 HTTP 서버와 앱 코드를 끝까지 맞춰 본다.
// 기본은 tools/passphrase_hint_server/server.py를 빈 포트에 띄운다(임시 파일 DB).
// 다른 서버를 검사하려면 PASSPHRASE_HINT_TEST_HOST=https://... 로 주소만 넘긴다.
// 주소도 python3도 없으면 건너뛴다.
@TestOn('vm')
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_api.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_crypto.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_passphrase_hint_api.dart';

void main() {
  final given = Platform.environment['PASSPHRASE_HINT_TEST_HOST'] ?? '';
  final skip = given.isEmpty && Process.runSync('which', ['python3']).exitCode != 0 ? 'python3가 없다' : null;
  Process? server;
  Directory? dbDir;
  late String host;

  setUpAll(() async {
    if (skip != null) return;
    if (given.isNotEmpty) {
      host = given;
      return;
    }
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    dbDir = await Directory.systemTemp.createTemp('passphrase_hint_');
    server = await Process.start('python3', [
      'tools/passphrase_hint_server/server.py',
      '--port',
      '$port',
      '--db',
      '${dbDir!.path}/hint.db',
    ]);
    host = 'http://127.0.0.1:$port';
    for (var i = 0; ; i++) {
      try {
        (await Socket.connect(InternetAddress.loopbackIPv4, port)).destroy();
        break;
      } on SocketException {
        if (i == 50) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });

  tearDownAll(() async {
    server?.kill();
    await server?.exitCode;
    await dbDir?.delete(recursive: true);
  });

  setUp(() => NetworkType.setNetworkType(NetworkType.regtest));

  // 서버 흐름에는 진짜 키가 필요 없다. 실행마다 새 보관함을 쓰도록 무작위 65바이트를 쓴다.
  final random = Random.secure();
  Uint8List accountKey() =>
      Uint8List.fromList(List.generate(PassphraseHintCrypto.accountKeyLength, (_) => random.nextInt(256)));
  PassphraseHintService phone() => PassphraseHintService(
    api: DioPassphraseHintApi(host),
    storage: SecureStorageRepository.withStorage(MemorySecureStorage()),
  );
  const path = [0x80000054, 0x80000001, 0x80000000];

  test('두 휴대폰이 같은 보관함을 만들고 고치고 지우는 흐름', skip: skip, () async {
    final base = accountKey(), mine = accountKey();
    final first = phone(), second = phone();
    final keys = first.keysFor(base);
    Future<HintUpdateResult> update(PassphraseHintService on, int walletId, String hint) async => on.update(
      walletId: walletId,
      protectedKey: mine,
      hint: hint,
      expectedEtag: (await on.load(walletId, protectedKey: mine))!.etag,
    );

    expect(await first.lookup(keys), isA<HintAbsent>());

    final saved = await first.create(walletId: 1, keys: keys, protectedKey: mine, hint: '첫 힌트', path: path);
    expect(saved, isA<HintSaved>());
    final found = await second.lookup(keys) as HintFound;
    expect(found.record.hint, '첫 힌트');
    expect(found.etag, PassphraseHintCrypto.etag(found.box));

    final elsewhere = await second.create(walletId: 9, keys: keys, protectedKey: mine, hint: '두 번째 휴대폰 힌트', path: path);
    expect(elsewhere, isA<HintSavedElsewhere>());
    expect((elsewhere as HintSavedElsewhere).cache.record.hint, '첫 힌트');

    expect(await update(first, 1, '첫 휴대폰이 고친 힌트'), isA<HintUpdated>());

    final conflict = await update(second, 9, '두 번째 휴대폰이 고친 힌트');
    expect(conflict, isA<HintUpdateConflict>());
    expect((conflict as HintUpdateConflict).cache.record.hint, '첫 휴대폰이 고친 힌트');

    expect(await update(second, 9, '맞춘 뒤 고친 힌트'), isA<HintUpdated>());
    expect(((await first.lookup(keys)) as HintFound).record.revision, 3);

    expect(await first.delete(walletId: 1, protectedKey: mine), HintDeleteResult.deleted);
    expect(await second.delete(walletId: 9, protectedKey: mine), HintDeleteResult.alreadyGone);
    expect(await first.lookup(keys), isA<HintAbsent>());
  });

  test('같은 니모닉의 다른 지갑은 남의 힌트를 덮어쓰거나 지우지 못한다', skip: skip, () async {
    final base = accountKey(), mine = accountKey(), other = accountKey();
    final owner = phone(), stranger = phone();
    final keys = owner.keysFor(base);
    final otherProof = PassphraseHintCrypto.proof(keys, other);
    expect(
      await owner.create(walletId: 1, keys: keys, protectedKey: mine, hint: '주인 힌트', path: path),
      isA<HintSaved>(),
    );

    expect(await stranger.prepare(walletId: 2, keys: keys, protectedKey: other), isA<HintSetupOtherOwner>());
    expect(
      await stranger.create(walletId: 2, keys: keys, protectedKey: other, hint: '남의 힌트', path: path),
      isA<HintSaveOtherOwner>(),
    );

    final api = DioPassphraseHintApi(host);
    final found = await owner.lookup(keys) as HintFound;
    final forged = await PassphraseHintCrypto.seal(keys, found.record);
    expect(
      (await api.update(keys.lockerIdHex, forged, otherProof.token, found.etag)).outcome,
      HintServerOutcome.forbidden,
    );
    expect((await api.delete(keys.lockerIdHex, otherProof.token)).outcome, HintServerOutcome.forbidden);
    expect(((await owner.lookup(keys)) as HintFound).record.hint, '주인 힌트');

    expect(await owner.delete(walletId: 1, protectedKey: mine), HintDeleteResult.deleted);
  });

  test('서버 주소가 틀리면 없음이 아니라 확인 불가', skip: skip, () async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final closedPort = probe.port;
    await probe.close();
    final offline = PassphraseHintService(
      api: DioPassphraseHintApi('http://127.0.0.1:$closedPort'),
      storage: SecureStorageRepository.withStorage(MemorySecureStorage()),
    );
    expect(await offline.lookup(offline.keysFor(accountKey())), isA<HintUnavailable>());
  });
}
