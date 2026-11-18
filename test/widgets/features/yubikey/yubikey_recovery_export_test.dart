import 'dart:io';

import 'package:coconut_wallet/screens/settings/yubikey/yubikey_recovery_export.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _code = 'A0B1-2C3D-4E5F-6071-82A3-B4C5-D6E7-F809';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('a new export reaps only its own leftovers from an interrupted run', () async {
    final cache = await Directory.systemTemp.createTemp();
    addTearDown(() => cache.delete(recursive: true));
    final previous = await Directory('${cache.path}/yubikey-export-ABC123').create();
    final pluginCache = await Directory('${cache.path}/share_plus').create();
    final copy = File('${pluginCache.path}/Coconut-YubiKey-ABC123.pdf');
    final unrelated = File('${pluginCache.path}/other.pdf');
    await copy.writeAsString('marker');
    await unrelated.writeAsString('unrelated');
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => cache.path,
    );
    messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/share'), (_) async => '');

    await shareYubikeyRecoveryCode(() => _code, const Rect.fromLTWH(10, 10, 40, 40), () => true);
    expect(await previous.exists(), isFalse);
    expect(await copy.exists(), isFalse);
    expect(await unrelated.exists(), isTrue);
  });

  test('a share failure removes the staging file and FileProvider copy', () async {
    final cache = await Directory.systemTemp.createTemp();
    addTearDown(() => cache.delete(recursive: true));
    final pluginCache = await Directory('${cache.path}/share_plus').create();
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => cache.path,
    );
    messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/share'), (call) async {
      final source = File((call.arguments as Map)['paths'].single as String);
      await source.copy('${pluginCache.path}/${source.uri.pathSegments.last}');
      throw PlatformException(code: 'share failed');
    });

    await expectLater(
      shareYubikeyRecoveryCode(() => _code, const Rect.fromLTWH(10, 10, 40, 40), () => true),
      throwsA(isA<PlatformException>()),
    );
    expect(await pluginCache.list().isEmpty, isTrue);
    expect(await cache.list().map((entry) => entry.path).toList(), [pluginCache.path]);
  });

  test('the OS receives all 32 current hex characters in a printable file; dismiss cleans the staging area', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final messenger = binding.defaultBinaryMessenger;
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
    messenger.setMockMethodCallHandler(pathChannel, (_) async => root.path);
    var opened = 0;
    messenger.setMockMethodCallHandler(shareChannel, (call) async {
      opened++;
      final arguments = call.arguments as Map;
      final files = arguments['paths'] as List;
      final pdf = await File(files.single as String).readAsString();
      expect(pdf, startsWith('%PDF-1.4'));
      expect(pdf, contains('(A0B1  2C3D  4E5F  6071) Tj'));
      expect(pdf, contains('(82A3  B4C5  D6E7  F809) Tj'));
      expect(arguments['mimeTypes'], ['application/pdf']);
      expect(arguments['text'], isNull);
      return '';
    });

    await shareYubikeyRecoveryCode(() => _code, const Rect.fromLTWH(10, 10, 40, 40), () => true);
    expect(opened, 1);
    expect(await root.list().isEmpty, isTrue);

    await shareYubikeyRecoveryCode(
      () => throw StateError('discarded code accessed after cancellation'),
      const Rect.fromLTWH(10, 10, 40, 40),
      () => false,
    );
    expect(opened, 1);
    expect(await root.list().isEmpty, isTrue);
  });
}
