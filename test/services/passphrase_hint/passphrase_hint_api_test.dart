// 서버가 돌려준 상태 코드와 본문을 앱이 어떤 뜻으로 읽는지 고정한다(DEV-SPEC §3).
// "없다"는 {"absent":true}가 붙은 404뿐이고, 나머지 뜻밖의 응답은 모두 "모른다"다.
@TestOn('vm')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const absent = '{"absent":true}';
  late HttpServer server;
  late DioPassphraseHintApi api;
  late HttpHeaders seen;

  /// 302가 보내는 곳에 닿은 요청 수. 따라가지 않으므로 늘 0이어야 한다
  var redirected = 0;

  /// 다음 요청에 돌려줄 답
  var reply = (status: 200, body: '');

  setUpAll(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      await request.drain<void>();
      if (request.uri.path.endsWith('/elsewhere')) {
        // 따라갔다면 "없다"를 받게 해서, 따라간 것이 결과에 드러나게 한다
        redirected++;
        request.response.statusCode = 404;
        request.response.write(absent);
        await request.response.close();
        return;
      }
      seen = request.headers;
      request.response.statusCode = reply.status;
      if (reply.status == 302) request.response.headers.set('Location', '/v1/lockers/elsewhere');
      request.response.write(reply.body);
      await request.response.close();
    });
    api = DioPassphraseHintApi('http://127.0.0.1:${server.port}');
  });

  tearDownAll(() => server.close(force: true));

  final id = 'a' * 64;
  final box = Uint8List.fromList(List.filled(541, 1));
  final token = Uint8List.fromList(List.filled(32, 2));
  final etag = 'b' * 64;

  Future<HintServerOutcome> answer(Future<HintServerResult> Function() call, int status, [String body = '']) async {
    reply = (status: status, body: body);
    return (await call()).outcome;
  }

  test('읽기: 표시가 붙은 404만 없음, 나머지 뜻밖의 답은 모름', () async {
    Future<HintServerOutcome> read(int status, [String body = '']) => answer(() => api.read(id), status, body);
    expect(await read(404, absent), HintServerOutcome.absent);
    expect(await read(404), HintServerOutcome.uncertain);
    expect(await read(404, '<html>Not Found</html>'), HintServerOutcome.uncertain);
    expect(await read(404, '{"absent":false}'), HintServerOutcome.uncertain);
    expect(await read(302, absent), HintServerOutcome.uncertain);
    expect(await read(403), HintServerOutcome.uncertain);
    expect(await read(500), HintServerOutcome.uncertain);
    expect(await read(200, '{"box":'), HintServerOutcome.uncertain);
    expect(await read(200, '{"box":"AQ=="}'), HintServerOutcome.uncertain);
    expect(await read(200, '{"box":"AQ==","etag":"$etag"}'), HintServerOutcome.ok);
  });

  test('만들기: 201은 저장, 409는 이미 있음, If-None-Match는 *', () async {
    Future<HintServerOutcome> create(int status, [String body = '']) =>
        answer(() => api.create(id, box, token), status, body);
    expect(await create(201, '{"etag":"$etag"}'), HintServerOutcome.ok);
    expect(seen.value('If-None-Match'), '*');
    expect(seen.value('Authorization'), 'Bearer ${'02' * 32}');
    expect(await create(409), HintServerOutcome.exists);
    expect(await create(409, 'Conflict'), HintServerOutcome.exists);
    expect(await create(201, 'Created'), HintServerOutcome.ok);
    expect(await create(404, absent), HintServerOutcome.uncertain);
    expect(await create(500), HintServerOutcome.uncertain);
  });

  test('고치기: If-Match는 따옴표로 감싼 ETag, 표시 없는 404는 모름', () async {
    Future<HintServerOutcome> update(int status, [String body = '']) =>
        answer(() => api.update(id, box, token, etag), status, body);
    expect(await update(200, '{"etag":"$etag"}'), HintServerOutcome.ok);
    expect(seen.value('If-Match'), '"$etag"');
    expect(await update(412), HintServerOutcome.stale);
    expect(await update(412, '<html>Precondition Failed</html>'), HintServerOutcome.stale);
    expect(await update(403), HintServerOutcome.forbidden);
    expect(await update(403, 'Forbidden'), HintServerOutcome.forbidden);
    expect(await update(404, absent), HintServerOutcome.absent);
    expect(await update(404), HintServerOutcome.uncertain);
    expect(await update(500), HintServerOutcome.uncertain);
  });

  test('지우기: 204는 지움, 표시가 붙은 404만 이미 없음', () async {
    Future<HintServerOutcome> delete(int status, [String body = '']) =>
        answer(() => api.delete(id, token), status, body);
    expect(await delete(204), HintServerOutcome.ok);
    expect(await delete(404, absent), HintServerOutcome.absent);
    expect(await delete(404), HintServerOutcome.uncertain);
    expect(await delete(403), HintServerOutcome.forbidden);
    expect(await delete(403, 'Forbidden'), HintServerOutcome.forbidden);
    expect(await delete(302), HintServerOutcome.uncertain);
    expect(redirected, 0);
  });
}
