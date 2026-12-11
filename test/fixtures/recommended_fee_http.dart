import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void useTestRecommendedFees() {
  final previous = HttpOverrides.current;
  HttpOverrides.global = _FeeHttpOverrides();
  addTearDown(() => HttpOverrides.global = previous);
}

/// 수수료 추천(FeeService → Dio → dart:io HttpClient)에 정해진 값을 돌려준다. 실제 네트워크는 쓰지 않는다
class _FeeHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _FeeHttpClient();
}

class _FeeHeaders implements HttpHeaders {
  final Map<String, List<String>> _map = {
    'content-type': ['application/json; charset=utf-8'],
  };
  @override
  void forEach(void Function(String name, List<String> values) action) => _map.forEach(action);
  @override
  String? value(String name) => _map[name.toLowerCase()]?.first;
  @override
  List<String>? operator [](String name) => _map[name.toLowerCase()];
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) => _map[name.toLowerCase()] = ['$value'];
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) =>
      (_map[name.toLowerCase()] ??= []).add('$value');
  @override
  void removeAll(String name) => _map.remove(name.toLowerCase());
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FeeHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;
  @override
  Duration? connectionTimeout;
  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  int? maxConnectionsPerHost;
  @override
  String? userAgent;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _FeeRequest(method, url);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FeeRequest implements HttpClientRequest {
  _FeeRequest(this.method, this.uri);
  @override
  final String method;
  @override
  final Uri uri;
  @override
  final HttpHeaders headers = _FeeHeaders();
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  bool persistentConnection = true;
  @override
  int contentLength = -1;
  @override
  bool bufferOutput = true;
  @override
  Future<HttpClientResponse> close() async => _FeeResponse();
  @override
  Future<HttpClientResponse> get done async => _FeeResponse();
  @override
  void add(List<int> data) {}
  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();
  @override
  Future<void> flush() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FeeResponse extends Stream<List<int>> implements HttpClientResponse {
  final List<int> _body = utf8.encode('{"fastestFee":20,"halfHourFee":15,"hourFee":10,"economyFee":5,"minimumFee":1}');
  @override
  int get statusCode => 200;
  @override
  String get reasonPhrase => 'OK';
  @override
  int get contentLength => _body.length;
  @override
  HttpHeaders get headers => _FeeHeaders()..set('content-length', _body.length);
  @override
  bool get isRedirect => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  bool get persistentConnection => false;
  @override
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.fromIterable([
    _body,
  ]).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
