import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:coconut_wallet/app/bootstrap/platform_channels.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

typedef YubikeyCapabilities = ({bool nfc, bool nfcEnabled, bool usb});
typedef YubikeyIosAlerts = ({String alertWaiting, String alertReading, String alertDone, String alertFailed});
typedef YubikeyEvent = ({String requestId, YubikeyPhase phase, YubikeyTransport? transport});
typedef YubikeyAssertion = ({String requestId, Uint8List credentialId, int signCount, YubikeyTransport transport});
typedef YubikeyRegistration =
    ({String requestId, Uint8List credentialId, Uint8List publicKeyCose, int signCount, YubikeyTransport transport});

enum YubikeyPhase { waiting, connected, reading, touchRequired }

enum YubikeyUnsupportedReason { noFido2, alwaysUv, uvRequired, unsupportedAlgorithm, confirmFailed }

enum YubikeyError {
  cancelled('CANCELLED'),
  timeout('TIMEOUT'),
  tagLost('TAG_LOST'),
  unsupportedKey('UNSUPPORTED_KEY'),
  alreadyRegistered('ALREADY_REGISTERED'),
  noMatchingCredential('NO_MATCHING_CREDENTIAL'),
  upMissing('UP_MISSING'),
  invalidResponse('INVALID_RESPONSE'),
  invalidArgument('INVALID_ARGUMENT'),
  listLimit('LIST_LIMIT'),
  busy('BUSY'),
  nfcUnavailable('NFC_UNAVAILABLE'),
  usbPermissionDenied('USB_PERMISSION_DENIED'),
  internal('INTERNAL');

  const YubikeyError(this.code);
  final String code;
}

class YubikeyPlatformException implements Exception {
  const YubikeyPlatformException(this.error, {this.requestId, this.reason, this.ctap});
  final YubikeyError error;
  final String? requestId;
  final YubikeyUnsupportedReason? reason;
  final int? ctap;

  factory YubikeyPlatformException.fromPlatform(PlatformException error, {String? requestId}) {
    final details = error.details;
    if (requestId != null && (details is! Map || details['requestId'] != requestId)) {
      return YubikeyPlatformException(YubikeyError.invalidResponse, requestId: requestId);
    }
    final code = YubikeyError.values.where((v) => v.code == error.code).firstOrNull ?? YubikeyError.internal;
    if (code == YubikeyError.unsupportedKey) {
      final reason =
          details is Map ? YubikeyUnsupportedReason.values.where((v) => v.name == details['reason']).firstOrNull : null;
      if (reason == null) return YubikeyPlatformException(YubikeyError.invalidResponse, requestId: requestId);
      return YubikeyPlatformException(code, requestId: requestId, reason: reason);
    }
    final ctap = code == YubikeyError.internal && details is Map ? details['ctap'] : null;
    return YubikeyPlatformException(
      code,
      requestId: requestId,
      ctap: ctap is int && ctap >= 0 && ctap <= 255 ? ctap : null,
    );
  }
}

class YubikeyRegisterRequest {
  const YubikeyRegisterRequest({
    required this.ios,
    this.rpName = 'Coconut Wallet',
    this.userName = 'Coconut Wallet',
    this.excludeCredentialIds = const [],
    this.timeoutMs = 60000,
    this.onStarted,
  });
  final YubikeyIosAlerts ios;
  final String rpName;
  final String userName;
  final List<Uint8List> excludeCredentialIds;
  final int timeoutMs;
  final void Function(String requestId)? onStarted;
}

class YubikeyAuthenticateRequest {
  const YubikeyAuthenticateRequest({required this.allow, required this.ios, this.timeoutMs = 60000, this.onStarted});
  final List<YubikeyPublicKey> allow;
  final YubikeyIosAlerts ios;
  final int timeoutMs;
  final void Function(String requestId)? onStarted;
}

/// The native register result includes the original COSE key and the counter of its
/// confirmation assertion on the same connection. Each user retry is a new invocation.
class YubikeyPlatform {
  factory YubikeyPlatform() => _instance;
  static final _instance = YubikeyPlatform._(Random.secure());
  YubikeyPlatform._(this._random);

  @visibleForTesting
  YubikeyPlatform.withRandom(this._random);

  static const _method = MethodChannel(methodChannelYubikey);
  static const _events = EventChannel(eventChannelYubikey);
  final Random _random;
  _YubikeyCall? _active;
  String? get activeRequestId => _active?.id;

  late final Stream<YubikeyEvent> events = _events.receiveBroadcastStream().expand<YubikeyEvent>((raw) sync* {
    final call = _active;
    if (call == null || call.cancelRequested || raw is! Map || raw['requestId'] != call.id) return;
    final phase = YubikeyPhase.values.where((value) => value.name == raw['phase']).firstOrNull;
    final transport = YubikeyTransport.values.where((value) => value.name == raw['transport']).firstOrNull;
    if (phase == null || (raw['transport'] != null && transport == null)) return;
    yield (requestId: call.id, phase: phase, transport: transport);
  });

  Future<YubikeyCapabilities> capabilities() async {
    final result = await _invoke('capabilities');
    if (result case {'nfc': bool nfc, 'nfcEnabled': bool enabled, 'usb': bool usb}) {
      return (nfc: nfc, nfcEnabled: enabled, usb: usb);
    }
    throw const YubikeyPlatformException(YubikeyError.invalidResponse);
  }

  Future<YubikeyRegistration> register(YubikeyRegisterRequest request) async {
    final id = _requestId();
    final excluded = request.excludeCredentialIds.map(base64Encode).toList();
    if (request.excludeCredentialIds.any((v) => !YubikeyPublicKey.validIdLength(v.length)) ||
        excluded.toSet().length != excluded.length) {
      throw YubikeyPlatformException(YubikeyError.invalidArgument, requestId: id);
    }
    final result = await _run(id, 'register', 'webauthn.create', request.ios, request.timeoutMs, {
      'rpName': request.rpName,
      'userName': request.userName,
      'userId': base64Encode(_bytes(16)),
      'confirmClientDataHash': _clientDataHash('webauthn.get'),
      'excludeCredentialIds': excluded,
    }, onStarted: request.onStarted);
    final credentialId = _bytesFromWire(result['credentialId'], id);
    final cose = _bytesFromWire(result['publicKeyCose'], id);
    if (!YubikeyPublicKey.validIdLength(credentialId.length) ||
        cose.length != YubikeyPublicKey.coseLength ||
        excluded.contains(result['credentialId'])) {
      throw YubikeyPlatformException(YubikeyError.invalidResponse, requestId: id);
    }
    return (
      requestId: id,
      credentialId: credentialId,
      publicKeyCose: cose,
      signCount: _signCount(result, id),
      transport: _transport(result, id),
    );
  }

  Future<YubikeyAssertion> authenticate(YubikeyAuthenticateRequest request) async {
    final id = _requestId();
    final allow = [
      for (final key in request.allow)
        {'credentialId': base64Encode(key.credentialId), 'publicKeyCose': base64Encode(key.publicKeyCose)},
    ];
    final ids = allow.map((key) => key['credentialId']).toSet();
    if (ids.isEmpty || ids.length != allow.length) {
      throw YubikeyPlatformException(YubikeyError.invalidArgument, requestId: id);
    }
    final result = await _run(id, 'authenticate', 'webauthn.get', request.ios, request.timeoutMs, {
      'allow': allow,
    }, onStarted: request.onStarted);
    if (!ids.contains(result['credentialId'])) {
      throw YubikeyPlatformException(YubikeyError.invalidResponse, requestId: id);
    }
    return (
      requestId: id,
      credentialId: _bytesFromWire(result['credentialId'], id),
      signCount: _signCount(result, id),
      transport: _transport(result, id),
    );
  }

  Future<void> cancel(String requestId) async {
    final call = _active;
    if (call == null || call.id != requestId) return;
    call.cancelRequested = true;
    return call.cancelling ??= _cancel(call);
  }

  Future<void> _cancel(_YubikeyCall call) async {
    try {
      await Future.any<void>([
        _invoke('cancel', {'requestId': call.id}).then<void>((_) {}),
        call.terminal.future,
      ]);
      if (identical(_active, call)) _active = null;
    } finally {
      // A failed control message can be retried while late successes stay retired.
      call.cancelling = null;
    }
  }

  String _requestId() {
    final id = base64UrlEncode(_bytes(16));
    if (_active != null) throw YubikeyPlatformException(YubikeyError.busy, requestId: id);
    return id;
  }

  Future<Map> _run(
    String id,
    String method,
    String type,
    YubikeyIosAlerts ios,
    int timeoutMs,
    Map<String, Object> fields, {
    void Function(String requestId)? onStarted,
  }) async {
    if (timeoutMs <= 0) throw YubikeyPlatformException(YubikeyError.invalidArgument, requestId: id);
    final call = _YubikeyCall(id);
    final args = {
      'requestId': id,
      'clientDataHash': _clientDataHash(type),
      'timeoutMs': timeoutMs,
      'ios': {
        'alertWaiting': ios.alertWaiting,
        'alertReading': ios.alertReading,
        'alertDone': ios.alertDone,
        'alertFailed': ios.alertFailed,
      },
      ...fields,
    };
    _active = call;
    try {
      onStarted?.call(id);
      final result = await _invoke(method, args);
      if (result['requestId'] != id) throw YubikeyPlatformException(YubikeyError.invalidResponse, requestId: id);
      if (call.cancelRequested) throw YubikeyPlatformException(YubikeyError.cancelled, requestId: id);
      return result;
    } finally {
      if (identical(_active, call)) _active = null;
      call.terminal.complete();
    }
  }

  Future<Map> _invoke(String method, [Map<String, Object>? args]) async {
    final id = args?['requestId'] as String?;
    try {
      final result = await _method.invokeMethod<Object?>(method, args);
      if (result is! Map) throw YubikeyPlatformException(YubikeyError.invalidResponse, requestId: id);
      return result;
    } on PlatformException catch (error) {
      throw YubikeyPlatformException.fromPlatform(error, requestId: id);
    } on MissingPluginException {
      throw YubikeyPlatformException(YubikeyError.internal, requestId: id);
    }
  }

  Uint8List _bytes(int count) => Uint8List.fromList(List.generate(count, (_) => _random.nextInt(256)));

  String _clientDataHash(String type) {
    final json = jsonEncode({
      'type': type,
      'challenge': base64UrlEncode(_bytes(32)).replaceAll('=', ''),
      'origin': 'https://coconut.onl',
      'crossOrigin': false,
    });
    return base64Encode(sha256.convert(utf8.encode(json)).bytes);
  }

  static Uint8List _bytesFromWire(Object? value, String id) {
    if (value is String && value.isNotEmpty) {
      try {
        final bytes = base64Decode(value);
        if (base64Encode(bytes) == value) return bytes.asUnmodifiableView();
      } on FormatException {
        // Keep the raw channel payload out of exceptions.
      }
    }
    throw YubikeyPlatformException(YubikeyError.invalidResponse, requestId: id);
  }

  static int _signCount(Map result, String id) {
    final count = result['signCount'];
    if (!YubikeyCredential.validSignCount(count)) {
      throw YubikeyPlatformException(YubikeyError.invalidResponse, requestId: id);
    }
    return count as int;
  }

  static YubikeyTransport _transport(Map result, String id) =>
      YubikeyTransport.values.where((t) => t.name == result['transport']).firstOrNull ??
      (throw YubikeyPlatformException(YubikeyError.invalidResponse, requestId: id));
}

class _YubikeyCall {
  _YubikeyCall(this.id);
  final String id;
  final terminal = Completer<void>();
  bool cancelRequested = false;
  Future<void>? cancelling;
}
