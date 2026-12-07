import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:coconut_wallet/app/bootstrap/platform_channels.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/yubikey/yubikey_fakes.dart';

class _RecordingRandom implements Random {
  final bytes = <int>[];
  final source = Random(20261118);
  @override
  int nextInt(int max) {
    expect(max, 256);
    final n = source.nextInt(max);
    bytes.add(n);
    return n;
  }

  @override
  bool nextBool() => throw UnimplementedError();
  @override
  double nextDouble() => throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeYubikeyNative device;
  late YubikeyPlatform platform;
  setUp(() {
    device = FakeYubikeyNative()..install();
    platform = YubikeyPlatform();
  });
  const registration = YubikeyRegisterRequest(ios: testAlerts);
  Matcher fails(YubikeyError error, {String? id}) => throwsA(
    isA<YubikeyPlatformException>()
        .having((e) => e.error, 'error', error)
        .having((e) => e.requestId, 'requestId', id ?? isA<String>()),
  );
  YubikeyPublicKey key() => YubikeyPublicKey(device.id, device.cose);

  test('v2 uses exact wire fields, original COSE and a fresh WebAuthn challenge for each stage and retry', () async {
    final random = _RecordingRandom();
    platform = YubikeyPlatform.withRandom(random);
    expect(methodChannelYubikey, 'onl.coconut.wallet/yubikey');
    expect(eventChannelYubikey, 'onl.coconut.wallet/yubikey/events');
    final replies = <Set<String>>[];
    device.response = (_, result) {
      replies.add(result.keys.toSet());
      return result;
    };
    final registration = YubikeyRegisterRequest(
      ios: testAlerts,
      excludeCredentialIds: [
        Uint8List.fromList([251, 255]),
      ],
      rpName: 'Wallet',
      userName: 'User',
    );
    device.signCount = 0x80000000;
    final credential = await platform.register(registration);
    final create = device.calls.last.arguments as Map;
    expect(create.keys.toSet(), {
      'requestId',
      'rpName',
      'userId',
      'userName',
      'clientDataHash',
      'confirmClientDataHash',
      'excludeCredentialIds',
      'timeoutMs',
      'ios',
    });
    expect(create['rpName'], 'Wallet');
    expect(create['userName'], 'User');
    expect(base64Decode(create['userId']), hasLength(16));
    expect(create['excludeCredentialIds'], ['+/8=']);
    expect(create['timeoutMs'], 60000);
    expect(create['ios'], {
      'alertWaiting': 'waiting',
      'alertReading': 'reading',
      'alertDone': 'done',
      'alertFailed': 'failed',
    });
    expect(replies.single, {'requestId', 'credentialId', 'publicKeyCose', 'signCount', 'transport'});
    expect(credential.requestId, create['requestId']);
    expect(credential.credentialId, device.id);
    expect(credential.publicKeyCose, testCose);
    expect(credential.publicKeyCose, hasLength(77));
    expect(credential.signCount, 2147483648);
    expect(credential.transport, YubikeyTransport.nfc);

    final request = YubikeyAuthenticateRequest(allow: [key()], ios: testAlerts, timeoutMs: 1250);
    device.signCount = 0xffffffff;
    final assertion = await platform.authenticate(request);
    final get = device.calls.last.arguments as Map;
    expect(get.keys.toSet(), {'requestId', 'allow', 'clientDataHash', 'timeoutMs', 'ios'});
    expect(get['allow'], [
      {'credentialId': base64Encode(device.id), 'publicKeyCose': base64Encode(testCose)},
    ]);
    expect(get['timeoutMs'], 1250);
    expect(get['ios'], create['ios']);
    expect(replies.last, {'requestId', 'credentialId', 'signCount', 'transport'});
    expect(assertion.requestId, get['requestId']);
    expect(assertion.signCount, 4294967295);
    device.error = PlatformException(code: 'TAG_LOST');
    await expectLater(platform.authenticate(request), fails(YubikeyError.tagLost));
    final failed = device.calls.last.arguments as Map;
    device.error = null;
    await platform.authenticate(request);
    final retried = device.calls.last.arguments as Map;
    expect({
      for (final args in [create, get, failed, retried]) args['requestId'],
    }, hasLength(4));
    expect(device.calls.map((c) => c.method), ['register', 'authenticate', 'authenticate', 'authenticate']);
    final challenges = <String>{};
    void verifyHash(String type, String hash) {
      expect(base64Decode(hash), hasLength(32));
      for (var i = 0; i + 32 <= random.bytes.length; i++) {
        final challenge = base64UrlEncode(random.bytes.sublist(i, i + 32)).replaceAll('=', '');
        final json = jsonEncode({
          'type': type,
          'challenge': challenge,
          'origin': 'https://coconut.onl',
          'crossOrigin': false,
        });
        if (base64Encode(sha256.convert(utf8.encode(json)).bytes) == hash) {
          expect(challenges.add(challenge), isTrue);
          return;
        }
      }
      fail('Expected SHA-256 of WebAuthn client data with a fresh 32-byte challenge');
    }

    verifyHash('webauthn.create', create['clientDataHash']);
    verifyHash('webauthn.get', create['confirmClientDataHash']);
    for (final args in [get, failed, retried]) {
      verifyHash('webauthn.get', args['clientDataHash']);
    }
  });

  test('iPhone capabilities do not use a request ID; Android can continue over USB when NFC is off', () async {
    device.ios = true;
    for (final nfc in [false, true]) {
      device.nfc = nfc;
      expect(await platform.capabilities(), (nfc: nfc, nfcEnabled: nfc, usb: false));
      expect(device.calls.last.arguments, isNull);
    }
    device.ios = false;
    device.nfcEnabled = false;
    expect(await platform.capabilities(), (nfc: true, nfcEnabled: false, usb: true));
    expect((await platform.register(registration)).transport, YubikeyTransport.usb);
    device.usb = false;
    await expectLater(platform.register(registration), fails(YubikeyError.nfcUnavailable));
  });

  test('all 14 native errors and five unsupported reasons are mapped without a second getInfo decision', () async {
    expect(YubikeyError.values, hasLength(14));
    const wireErrors = {
      'CANCELLED': YubikeyError.cancelled,
      'TIMEOUT': YubikeyError.timeout,
      'TAG_LOST': YubikeyError.tagLost,
      'UNSUPPORTED_KEY': YubikeyError.unsupportedKey,
      'ALREADY_REGISTERED': YubikeyError.alreadyRegistered,
      'NO_MATCHING_CREDENTIAL': YubikeyError.noMatchingCredential,
      'UP_MISSING': YubikeyError.upMissing,
      'INVALID_RESPONSE': YubikeyError.invalidResponse,
      'INVALID_ARGUMENT': YubikeyError.invalidArgument,
      'LIST_LIMIT': YubikeyError.listLimit,
      'BUSY': YubikeyError.busy,
      'NFC_UNAVAILABLE': YubikeyError.nfcUnavailable,
      'USB_PERMISSION_DENIED': YubikeyError.usbPermissionDenied,
      'INTERNAL': YubikeyError.internal,
    };
    for (final pair in wireErrors.entries) {
      final error = pair.value;
      device.error = PlatformException(
        code: pair.key,
        message: 'raw',
        details: {'reason': 'uvRequired', 'ctap': 255, 'raw': 'discard'},
      );
      final pending = platform.register(registration);
      final id = platform.activeRequestId!;
      await expectLater(
        pending,
        throwsA(
          isA<YubikeyPlatformException>()
              .having((e) => e.error, 'error', error)
              .having((e) => e.requestId, 'id', id)
              .having(
                (e) => e.reason,
                'reason',
                error == YubikeyError.unsupportedKey ? YubikeyUnsupportedReason.uvRequired : null,
              )
              .having((e) => e.ctap, 'ctap', error == YubikeyError.internal ? 255 : null),
        ),
      );
      expect(platform.activeRequestId, isNull);
    }
    const wireReasons = {
      'noFido2': YubikeyUnsupportedReason.noFido2,
      'alwaysUv': YubikeyUnsupportedReason.alwaysUv,
      'uvRequired': YubikeyUnsupportedReason.uvRequired,
      'unsupportedAlgorithm': YubikeyUnsupportedReason.unsupportedAlgorithm,
      'confirmFailed': YubikeyUnsupportedReason.confirmFailed,
    };
    for (final pair in wireReasons.entries) {
      final reason = pair.value;
      device.error = PlatformException(code: 'UNSUPPORTED_KEY', details: {'reason': pair.key});
      await expectLater(
        platform.register(registration),
        throwsA(
          isA<YubikeyPlatformException>()
              .having((e) => e.error, 'error', YubikeyError.unsupportedKey)
              .having((e) => e.reason, 'reason', reason),
        ),
      );
    }
    device.error = PlatformException(code: 'UNSUPPORTED_KEY', details: {'reason': 'unknown'});
    await expectLater(platform.register(registration), fails(YubikeyError.invalidResponse));
    device.error = PlatformException(code: 'UNRECOGNIZED', details: {'ctap': 256});
    await expectLater(
      platform.register(registration),
      throwsA(
        isA<YubikeyPlatformException>()
            .having((e) => e.error, 'error', YubikeyError.internal)
            .having((e) => e.ctap, 'ctap', isNull),
      ),
    );
  });

  test('successes and errors must echo the request ID before their data or reason can be used', () async {
    for (final echo in [null, '', 1, 'older']) {
      for (final failure in [false, true]) {
        device.response = (_, result) {
          final payload = {...result}..remove('requestId');
          if (echo != null) payload['requestId'] = echo;
          if (failure) throw PlatformException(code: 'TIMEOUT', details: payload);
          return payload;
        };
        final pending = platform.register(registration);
        final current = platform.activeRequestId!;
        await expectLater(pending, fails(YubikeyError.invalidResponse, id: current));
        expect(platform.activeRequestId, isNull);
      }
    }
  });

  test('registration enforces canonical base64, ID and COSE lengths, uint32 counters and transport', () async {
    for (final field in [
      {'credentialId': '_w=='},
      {'credentialId': ''},
      {'credentialId': base64Encode(Uint8List(1024))},
      {'publicKeyCose': base64Encode(Uint8List(76))},
      {'publicKeyCose': base64Encode(Uint8List(78))},
      {'signCount': -1},
      {'signCount': 0x100000000},
      {'signCount': 1.5},
      {'signCount': '4294967295'},
      {'transport': 'ble'},
    ]) {
      device.response = (_, result) => {...result, ...field};
      await expectLater(platform.register(registration), fails(YubikeyError.invalidResponse));
    }
    for (final length in [1, 1023]) {
      device.response = (_, result) => {...result, 'credentialId': base64Encode(Uint8List(length))};
      expect((await platform.register(registration)).credentialId, hasLength(length));
    }
    final auth = YubikeyAuthenticateRequest(ios: testAlerts, allow: [key()]);
    device.response = (_, result) => {...result, 'credentialId': 'AA=='};
    await expectLater(platform.authenticate(auth), fails(YubikeyError.invalidResponse));
    device.response = (_, result) => {...result, 'signCount': -1};
    await expectLater(platform.authenticate(auth), fails(YubikeyError.invalidResponse));
  });

  test(
    'Dart sends the full allow/exclude list once; native exclusion, no-match and list limits stay distinct',
    () async {
      final other = YubikeyPublicKey(Uint8List.fromList([1]), testCose);
      final yetAnother = YubikeyPublicKey(Uint8List.fromList([2]), testCose);
      for (final allow in [
        <YubikeyPublicKey>[],
        [key(), key()],
      ]) {
        await expectLater(
          platform.authenticate(YubikeyAuthenticateRequest(ios: testAlerts, allow: allow)),
          fails(YubikeyError.invalidArgument),
        );
      }
      for (final exclude in [
        [Uint8List(0)],
        [Uint8List(1024)],
        [device.id, device.id],
      ]) {
        await expectLater(
          platform.register(YubikeyRegisterRequest(ios: testAlerts, excludeCredentialIds: exclude)),
          fails(YubikeyError.invalidArgument),
        );
      }
      await expectLater(
        platform.register(const YubikeyRegisterRequest(ios: testAlerts, timeoutMs: 0)),
        fails(YubikeyError.invalidArgument),
      );
      expect(device.calls, isEmpty);
      final allow = YubikeyAuthenticateRequest(ios: testAlerts, allow: [other, yetAnother, key()]);
      expect((await platform.authenticate(allow)).credentialId, device.id);
      expect(device.calls.single.arguments['allow'], hasLength(3));
      final excluded = YubikeyRegisterRequest(ios: testAlerts, excludeCredentialIds: [other.credentialId, device.id]);
      await expectLater(platform.register(excluded), fails(YubikeyError.alreadyRegistered));
      expect(device.calls.last.arguments['excludeCredentialIds'], [
        base64Encode(other.credentialId),
        base64Encode(device.id),
      ]);
      await expectLater(
        platform.authenticate(YubikeyAuthenticateRequest(ios: testAlerts, allow: [other])),
        fails(YubikeyError.noMatchingCredential),
      );
      device.error = PlatformException(code: 'LIST_LIMIT');
      await expectLater(platform.authenticate(allow), fails(YubikeyError.listLimit));
      expect(device.calls, hasLength(4));
    },
  );

  test(
    'BUSY is only for outstanding requests; a result can return before removal and the next request waits for readiness',
    () async {
      final firstGate = device.hold = Completer<void>();
      final first = platform.register(registration);
      final id = platform.activeRequestId!;
      await expectLater(
        platform.register(registration),
        throwsA(
          isA<YubikeyPlatformException>()
              .having((e) => e.error, 'error', YubikeyError.busy)
              .having((e) => e.requestId, 'rejected id', isNot(id)),
        ),
      );
      await platform.cancel('other');
      expect(await platform.capabilities(), (nfc: true, nfcEnabled: true, usb: true));
      expect(platform.activeRequestId, id);
      firstGate.complete();
      expect((await first).requestId, id);
      device.hold = null;
      final ready = device.readerReady = Completer<void>();
      final events = <YubikeyEvent>[];
      final sub = platform.events.listen(events.add);
      await pumpEventQueue();
      final next = platform.register(registration);
      final nextId = platform.activeRequestId!;
      await pumpEventQueue();
      expect(events, isEmpty);
      expect(device.calls.where((c) => c.method == 'register'), hasLength(2));
      ready.complete();
      expect((await next).requestId, nextId);
      await sub.cancel();
    },
  );

  test(
    'cancel acknowledgement releases the slot and older late success or error cannot finish the new request',
    () async {
      for (final staleError in [false, true]) {
        device.deliverLateReply = true;
        final oldGate = device.hold = Completer<void>();
        final old = platform.register(registration);
        final id = platform.activeRequestId!;
        final rejected = expectLater(old, fails(staleError ? YubikeyError.timeout : YubikeyError.cancelled, id: id));
        await pumpEventQueue();
        await Future.wait([platform.cancel(id), platform.cancel(id)]);
        final newGate = device.hold = Completer<void>();
        final next = platform.register(registration);
        final nextId = platform.activeRequestId!;
        device.response = (call, result) {
          if (staleError && call.arguments['requestId'] == id) {
            throw PlatformException(code: 'TIMEOUT', details: {'requestId': id});
          }
          return result;
        };
        oldGate.complete();
        await rejected;
        expect(platform.activeRequestId, nextId);
        newGate.complete();
        expect((await next).requestId, nextId);
        expect(device.calls.where((c) => c.method == 'cancel' && c.arguments['requestId'] == id), hasLength(1));
      }
    },
  );

  test('a terminal result also releases the slot if the cancel acknowledgement is still in transit', () async {
    device.hold = Completer<void>();
    final ack = device.cancelReply = Completer<void>();
    final first = platform.register(registration);
    final id = platform.activeRequestId!;
    final rejected = expectLater(first, fails(YubikeyError.cancelled, id: id));
    await pumpEventQueue();
    final cancel = platform.cancel(id);
    await rejected;
    final gate = device.hold = Completer<void>();
    final next = platform.register(registration);
    final nextId = platform.activeRequestId!;
    ack.complete();
    await cancel;
    expect(platform.activeRequestId, nextId);
    gate.complete();
    expect((await next).requestId, nextId);
  });

  test('a cancel acknowledgement received first preserves the native TIMEOUT in transit for the old request', () async {
    final deliverReply = Completer<void>();
    device.response = (call, result) {
      final timeout = PlatformException(code: 'TIMEOUT', details: {'requestId': call.arguments['requestId']});
      return deliverReply.future.then<Map>((_) => throw timeout);
    };
    final pending = platform.register(registration);
    final id = platform.activeRequestId!;
    final expired = expectLater(pending, fails(YubikeyError.timeout, id: id));
    await pumpEventQueue();
    await platform.cancel(id);
    device.response = null;
    final gate = device.hold = Completer<void>();
    final next = platform.register(registration);
    final nextId = platform.activeRequestId!;
    deliverReply.complete();
    await expired;
    expect(platform.activeRequestId, nextId);
    gate.complete();
    expect((await next).requestId, nextId);
  });

  test(
    'only the active request can emit the four progress phases; the method alone completes authentication',
    () async {
      final seen = <YubikeyEvent>[];
      final sub = platform.events.listen(seen.add);
      await pumpEventQueue();
      device.ios = true;
      final ready = device.readerReady = Completer<void>();
      final hold = device.hold = Completer<void>();
      final pending = platform.register(registration);
      final id = platform.activeRequestId!;
      final done = Completer<void>();
      pending.then((_) => done.complete());
      await pumpEventQueue();
      expect(seen, isEmpty);
      ready.complete();
      await pumpEventQueue();
      device.emit('other', 'reading');
      device.emit(id, 'connected', transport: 'nfc');
      device.emit(id, 'reading', transport: 'nfc');
      device.emit(id, 'processing');
      device.emit(id, 'finished');
      device.emit(id, 'connected', transport: 'ble');
      await pumpEventQueue();
      expect(seen.map((e) => e.phase), [YubikeyPhase.waiting, YubikeyPhase.connected, YubikeyPhase.reading]);
      expect(seen.every((e) => e.requestId == id), isTrue);
      expect(seen[1].transport, YubikeyTransport.nfc);
      expect(done.isCompleted, isFalse);
      hold.complete();
      await done.future;
      device.emit(id, 'waiting');
      await pumpEventQueue();
      expect(seen, hasLength(3));
      device.ios = false;
      device.nfc = false;
      final touch = device.hold = Completer<void>();
      final auth = platform.authenticate(YubikeyAuthenticateRequest(ios: testAlerts, allow: [key()]));
      final usbId = platform.activeRequestId!;
      await pumpEventQueue();
      device.emit(usbId, 'connected', transport: 'usb');
      await pumpEventQueue();
      expect(seen.last.phase, YubikeyPhase.connected);
      device.emit(usbId, 'touchRequired', transport: 'usb');
      await pumpEventQueue();
      expect(seen.last, (requestId: usbId, phase: YubikeyPhase.touchRequired, transport: YubikeyTransport.usb));
      touch.complete();
      await auth;
      await sub.cancel();
    },
  );

  test('the first native stop reason wins over later background, deadline and SDK replies', () async {
    for (final backgroundFirst in [true, false]) {
      device.ios = true;
      device.hold = Completer<void>();
      device.error = PlatformException(code: 'INTERNAL', details: {'ctap': 0x2d});
      final pending = platform.register(const YubikeyRegisterRequest(ios: testAlerts, timeoutMs: 90000));
      final id = platform.activeRequestId!;
      final outcome = expectLater(
        pending,
        fails(backgroundFirst ? YubikeyError.cancelled : YubikeyError.timeout, id: id),
      );
      await pumpEventQueue();
      expect(platform.activeRequestId, id);
      if (backgroundFirst) {
        device.enterBackground();
        device.elapse(const Duration(seconds: 60));
      } else {
        device.elapse(const Duration(seconds: 60));
        device.enterBackground();
      }
      await outcome;
      expect(platform.activeRequestId, isNull);
    }
    expect(device.calls.where((c) => c.method == 'register'), hasLength(2));
  });

  test('a shorter request deadline or the 60-second Apple session limit yields the same correlated TIMEOUT', () async {
    device.ios = true;
    for (final requested in [90000, 1200]) {
      final ready = device.readerReady = Completer<void>();
      device.hold = Completer<void>();
      final pending = platform.register(YubikeyRegisterRequest(ios: testAlerts, timeoutMs: requested));
      final id = platform.activeRequestId!;
      final timedOut = expectLater(pending, fails(YubikeyError.timeout, id: id));
      await pumpEventQueue();
      device.elapse(const Duration(milliseconds: 100));
      ready.complete();
      await pumpEventQueue();
      device.elapse(Duration(milliseconds: min(requested - 100, 60000) - 1));
      await pumpEventQueue();
      expect(platform.activeRequestId, id);
      device.elapse(const Duration(milliseconds: 1));
      await timedOut;
    }
  });
  test('a rejected cancel can be sent again and its late success stays cancelled', () async {
    device.deliverLateReply = true;
    final release = device.hold = Completer<void>();
    device.cancelError = PlatformException(code: 'INTERNAL');
    final first = platform.register(registration);
    final id = platform.activeRequestId!;
    final stopped = expectLater(first, fails(YubikeyError.cancelled, id: id));
    await pumpEventQueue();
    await expectLater(platform.cancel(id), fails(YubikeyError.internal, id: id));
    device.cancelError = null;
    final retry = platform.cancel(id);
    release.complete();
    await stopped;
    await retry;
    expect(device.calls.where((c) => c.method == 'cancel'), hasLength(2));
  });
}
