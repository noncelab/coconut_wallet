import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:dio/dio.dart';

/// 서버 응답을 앱이 판단에 쓰는 뜻으로 줄인 것(DEV-SPEC §3, §4)
enum HintServerOutcome {
  /// 200·201·204
  ok,

  /// 본문이 {"absent":true}인 404. "없다"고 말해도 되는 유일한 응답이다.
  /// 표시가 없는 404(주소를 잘못 넣었거나 중간 서버가 답함)는 [uncertain]이다
  absent,

  /// 409(만들기인데 이미 있음)
  exists,

  /// 403(토큰이 다름)
  forbidden,

  /// 412(ETag가 낡음)
  stale,

  /// 연결 실패, 시간 초과, 그 밖의 모든 응답. 서버 상태를 모른다
  uncertain,
}

class HintServerResult {
  const HintServerResult(this.outcome, {this.box, this.etag});

  const HintServerResult.uncertain() : this(HintServerOutcome.uncertain);

  final HintServerOutcome outcome;
  final Uint8List? box;
  final String? etag;
}

/// 힌트 보관 서버의 HTTP 계약. 서버를 바꿀 때는 이 계약을 지키는 주소만 바꾼다.
abstract interface class PassphraseHintApi {
  Future<HintServerResult> read(String lockerId);
  Future<HintServerResult> create(String lockerId, Uint8List box, Uint8List token);
  Future<HintServerResult> update(String lockerId, Uint8List box, Uint8List token, String ifMatch);
  Future<HintServerResult> delete(String lockerId, Uint8List token);
}

class DioPassphraseHintApi implements PassphraseHintApi {
  DioPassphraseHintApi(String host)
    : _dio = Dio(
        BaseOptions(
          baseUrl: host,
          connectTimeout: const Duration(seconds: 10),
          sendTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 15),
          responseType: ResponseType.plain,
          // 다른 곳으로 보내는 응답은 따라가지 않고 결과를 모르는 것으로 본다
          followRedirects: false,
          // 모든 상태 코드를 직접 판단한다. 예외는 연결 실패뿐이다.
          validateStatus: (_) => true,
        ),
      );

  final Dio _dio;

  static String _path(String lockerId) => '/v1/lockers/$lockerId';

  static Map<String, String> _auth(Uint8List token) => {'Authorization': 'Bearer ${Codec.encodeHex(token)}'};

  static String _body(Uint8List box) => jsonEncode({'box': base64Encode(box)});

  @override
  Future<HintServerResult> read(String lockerId) => _send(
    () => _dio.get<String>(_path(lockerId)),
    (status, json) => switch (status) {
      200 => _withBox(json),
      404 => _absent(json),
      _ => const HintServerResult.uncertain(),
    },
  );

  @override
  Future<HintServerResult> create(String lockerId, Uint8List box, Uint8List token) => _send(
    () => _dio.put<String>(
      _path(lockerId),
      data: _body(box),
      options: Options(contentType: Headers.jsonContentType, headers: {..._auth(token), 'If-None-Match': '*'}),
    ),
    (status, json) => switch (status) {
      201 => const HintServerResult(HintServerOutcome.ok),
      409 => const HintServerResult(HintServerOutcome.exists),
      _ => const HintServerResult.uncertain(),
    },
  );

  @override
  Future<HintServerResult> update(String lockerId, Uint8List box, Uint8List token, String ifMatch) => _send(
    () => _dio.put<String>(
      _path(lockerId),
      data: _body(box),
      options: Options(contentType: Headers.jsonContentType, headers: {..._auth(token), 'If-Match': '"$ifMatch"'}),
    ),
    (status, json) => switch (status) {
      200 => const HintServerResult(HintServerOutcome.ok),
      404 => _absent(json),
      403 => const HintServerResult(HintServerOutcome.forbidden),
      412 => const HintServerResult(HintServerOutcome.stale),
      _ => const HintServerResult.uncertain(),
    },
  );

  @override
  Future<HintServerResult> delete(String lockerId, Uint8List token) => _send(
    () => _dio.delete<String>(_path(lockerId), options: Options(headers: _auth(token))),
    (status, json) => switch (status) {
      204 => const HintServerResult(HintServerOutcome.ok),
      404 => _absent(json),
      403 => const HintServerResult(HintServerOutcome.forbidden),
      _ => const HintServerResult.uncertain(),
    },
  );

  Future<HintServerResult> _send(
    Future<Response<String>> Function() call,
    HintServerResult Function(int status, Object? json) interpret,
  ) async {
    try {
      final response = await call();
      final text = response.data;
      Object? json;
      if (text != null && text.isNotEmpty) {
        try {
          json = jsonDecode(text);
        } on FormatException {
          // 본문이 JSON이 아니어도 상태 코드로 판단한다(평문 403 등). 본문이 꼭 필요한 200 읽기와 404는 모르는 것이 된다
        }
      }
      return interpret(response.statusCode ?? 0, json);
    } on DioException {
      return const HintServerResult.uncertain();
    }
  }

  static HintServerResult _withBox(Object? json) {
    if (json is! Map || json['box'] is! String || json['etag'] is! String) return const HintServerResult.uncertain();
    try {
      return HintServerResult(
        HintServerOutcome.ok,
        box: base64Decode(json['box'] as String),
        etag: json['etag'] as String,
      );
    } on FormatException {
      return const HintServerResult.uncertain();
    }
  }

  static HintServerResult _absent(Object? json) =>
      json is Map && json['absent'] == true
          ? const HintServerResult(HintServerOutcome.absent)
          : const HintServerResult.uncertain();
}
