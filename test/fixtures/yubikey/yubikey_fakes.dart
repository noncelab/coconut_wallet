import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:coconut_wallet/app/bootstrap/platform_channels.dart';
import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const testAlerts = (alertWaiting: 'waiting', alertReading: 'reading', alertDone: 'done', alertFailed: 'failed');

class FakeLockStorage extends Fake implements SecureStorageRepository {
  String? value;
  int reads = 0;
  int writes = 0;
  bool failReads = false;
  bool rejectWrite = false;
  bool loseWriteReply = false;
  bool rejectDelete = false;
  bool loseDeleteReply = false;
  Completer<void>? bulkDeleteGate;
  Completer<void>? readGate;
  void Function()? onWrite;
  void Function()? onRead;
  Completer<void>? writeStarted;
  Completer<void>? writeGate;
  final calls = <String>[];

  void _checkLockKey(String key) {
    if (key != SecureStorageKeys.yubikeyLock) throw ArgumentError('Unexpected secure-storage key');
  }

  @override
  Future<void> deleteAll() async {
    calls.add('deleteAll');
    await bulkDeleteGate?.future;
    // The iOS bulk erase does not match the device-bound keychain item.
  }

  @override
  Future<String?> read({required String key}) async {
    _checkLockKey(key);
    onRead?.call();
    reads++;
    calls.add('read');
    if (readGate != null) await readGate!.future;
    if (failReads) throw StateError('read unavailable');
    return value;
  }

  @override
  Future<void> write({required String key, required String value}) async {
    _checkLockKey(key);
    if (writeStarted != null && !writeStarted!.isCompleted) writeStarted!.complete();
    if (writeGate != null) await writeGate!.future;
    writes++;
    calls.add('write');
    if (rejectWrite) throw StateError('not written');
    this.value = value;
    onWrite?.call();
    if (loseWriteReply) throw StateError('reply lost');
  }

  @override
  Future<void> delete({required String key}) async {
    _checkLockKey(key);
    calls.add('delete');
    if (rejectDelete) throw StateError('not deleted');
    value = null;
    if (loseDeleteReply) throw StateError('reply lost');
  }
}

// Standard ES256 COSE_Key containing the P-256 generator's public coordinates.
final testCose =
    base64Decode(
      'pQECAyYgASFYIGsX0fLhLEJH+Lzm5WOkQPJ3A32BLeszoPShOUXYmMKWIlggT+NC4v4af5uO5+tKfA+eFivOM1drMV7Oy7ZAaDe/UfU=',
    ).asUnmodifiableView();

/// A successful register stands for both native verifications on one connection.
class FakeYubikeyNative {
  final calls = <MethodCall>[];
  final id = Uint8List.fromList([251, 255, 1, 2]);
  final cose = testCose;
  int signCount = 0;
  void Function(MethodCall)? onCall;
  Object? Function(MethodCall, Map<String, Object?>)? response;
  PlatformException? error;
  PlatformException? cancelError;
  Completer<void>? readerReady;
  Completer<void>? hold;
  Completer<void>? cancelReply;
  bool deliverLateReply = false;
  bool ios = false;
  bool nfc = true;
  bool nfcEnabled = true;
  bool usb = true;
  int _elapsedMs = 0;
  _FakeOperation? _active;
  MockStreamHandlerEventSink? _events;

  void install() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel(methodChannelYubikey), _handle);
    messenger.setMockStreamHandler(
      const EventChannel(eventChannelYubikey),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          _events = sink;
        },
      ),
    );
  }

  void emit(String requestId, String phase, {String? transport}) =>
      _events?.success({'requestId': requestId, 'phase': phase, if (transport != null) 'transport': transport});

  void enterBackground() => _active?.stop('CANCELLED');

  void elapse(Duration duration) {
    _elapsedMs += duration.inMilliseconds;
    final op = _active;
    if (op != null && _elapsedMs >= op.deadlineMs) op.stop('TIMEOUT');
  }

  Future<Object?> _handle(MethodCall call) async {
    calls.add(call);
    onCall?.call(call);
    final canUseNfc = nfc && (ios || nfcEnabled);
    final canUseUsb = !ios && usb;
    if (call.method == 'capabilities') {
      final caps = {'nfc': nfc, 'nfcEnabled': canUseNfc, 'usb': canUseUsb};
      return response == null ? caps : response!(call, caps);
    }
    final args = call.arguments as Map;
    final requestId = args['requestId'] as String;
    if (call.method == 'cancel') {
      if (cancelError != null) throw _forRequest(cancelError!, requestId);
      final target = _active;
      if (target?.id == requestId) target!.stop('CANCELLED');
      await cancelReply?.future;
      if (_active?.id == requestId) _active = null;
      return {};
    }
    if (_active != null) throw _forRequest(PlatformException(code: 'BUSY'), requestId);
    if (args.containsKey('rpId') && args['rpId'] != 'coconut.onl') {
      throw _forRequest(PlatformException(code: 'INVALID_ARGUMENT'), requestId);
    }
    final op =
        _active = _FakeOperation(
          requestId,
          _elapsedMs + (args['timeoutMs'] as int),
          deliverLateReply: deliverLateReply,
        );
    try {
      if (!canUseNfc && !canUseUsb) throw _forRequest(PlatformException(code: 'NFC_UNAVAILABLE'), requestId);
      await op.waitFor(readerReady);
      if (ios) op.deadlineMs = min(op.deadlineMs, _elapsedMs + const Duration(seconds: 60).inMilliseconds);
      emit(requestId, 'waiting');
      await op.waitFor(hold);
      if (error != null) throw _forRequest(error!, requestId);
      final encodedId = base64Encode(id);
      final encodedKey = base64Encode(cose);
      final result = <String, Object?>{'requestId': requestId, 'credentialId': encodedId, 'signCount': signCount};
      switch (call.method) {
        case 'register':
          if ((args['excludeCredentialIds'] as List).contains(encodedId)) {
            throw _forRequest(PlatformException(code: 'ALREADY_REGISTERED'), requestId);
          }
          result['publicKeyCose'] = encodedKey;
          result['transport'] = canUseNfc ? 'nfc' : 'usb';
        case 'authenticate':
          final allow = args['allow'] as List;
          if (!allow.any((key) => key['credentialId'] == encodedId && key['publicKeyCose'] == encodedKey)) {
            throw _forRequest(PlatformException(code: 'NO_MATCHING_CREDENTIAL'), requestId);
          }
          result['transport'] = canUseUsb ? 'usb' : 'nfc';
        default:
          throw MissingPluginException();
      }
      return response == null ? result : response!(call, result);
    } finally {
      if (identical(_active, op)) _active = null;
    }
  }

  static PlatformException _forRequest(PlatformException error, String id) => PlatformException(
    code: error.code,
    details: {if (error.details is Map) ...error.details as Map, 'requestId': id},
  );
}

class _FakeOperation {
  _FakeOperation(this.id, this.deadlineMs, {required this.deliverLateReply});
  final String id;
  int deadlineMs;
  final bool deliverLateReply;
  final _stopped = Completer<void>();
  String? _reason;

  void stop(String reason) {
    if (_reason != null) return;
    _reason = reason;
    _stopped.complete();
  }

  Future<void> waitFor(Completer<void>? gate) async {
    if (gate != null) await Future.any([gate.future, if (!deliverLateReply) _stopped.future]);
    if (!deliverLateReply && _reason != null) throw PlatformException(code: _reason!, details: {'requestId': id});
  }
}

/// A lock service over [storage]. With [enabled] it is already enrolled with the installed
/// [FakeYubikeyNative] key, and `code` is its recovery code.
Future<({YubikeyLockService service, String code})> testLock(
  FakeLockStorage storage, {
  bool enabled = true,
  DateTime Function()? now,
  Duration Function()? monotonicNow,
}) async {
  final service = YubikeyLockService.forTesting(
    repository: YubikeyLockRepository(storage: storage),
    platform: YubikeyPlatform.withRandom(Random(4)),
    now: now,
    monotonicNow: monotonicNow,
  );
  var code = '';
  if (enabled) {
    final enrolled = await service.enable(
      registration: const YubikeyRegisterRequest(ios: testAlerts),
      requirements: () => (subscriptionIsActive: true, hasPin: true, allHotWalletsBackedUp: true),
      isCurrent: () => true,
      authenticateLocal: () async => true,
      reenterCode: (draft) async => code = draft.display,
    );
    expect(enrolled, isTrue);
  }
  return (service: service, code: code);
}

class _NoLockRecord extends Fake implements SecureStorageRepository {
  @override
  Future<String?> read({required String key}) async => null;
}

/// Gives [YubikeyGate] a fresh lock that was never enabled, for this test only. Call it inside the test body:
/// the service keeps a future queue, and a queue created outside a widget test's fake clock (the process-wide
/// service after its first test, or one made in setUp) never advances inside it.
void useGateWithLockOff() {
  final original = YubikeyGate.service;
  YubikeyGate.service = YubikeyLockService.forTesting(
    repository: YubikeyLockRepository(storage: _NoLockRecord()),
    platform: YubikeyPlatform.withRandom(Random(4)),
  );
  addTearDown(() => YubikeyGate.service = original);
}
