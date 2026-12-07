import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const yubikeyRenderJapaneseFont = String.fromEnvironment('YUBIKEY_PR4_JAPANESE_FONT');
const yubikeyDeltaRenderDir = String.fromEnvironment('YUBIKEY_PR4J_RENDER_DIR');
bool _fontsLoaded = false;

Future<void> loadYubikeyRenderFonts() async {
  if (_fontsLoaded) return;
  for (final (family, assets) in [
    ('Pretendard', ['assets/fonts/Pretendard-Regular.ttf', 'assets/fonts/Pretendard-Bold.ttf']),
    (
      'SpaceGrotesk',
      [
        'assets/fonts/SpaceGrotesk-Regular.ttf',
        'assets/fonts/SpaceGrotesk-Medium.ttf',
        'assets/fonts/SpaceGrotesk-Bold.ttf',
      ],
    ),
    ('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']),
    ('packages/cupertino_icons/CupertinoIcons', ['packages/cupertino_icons/assets/CupertinoIcons.ttf']),
  ]) {
    final loader = FontLoader(family);
    for (final asset in assets) {
      loader.addFont(rootBundle.load(asset));
    }
    await loader.load();
  }
  if (yubikeyRenderJapaneseFont.isNotEmpty) {
    await (FontLoader('YubikeyRenderJapanese')
      ..addFont(File(yubikeyRenderJapaneseFont).readAsBytes().then(ByteData.sublistView))).load();
  }
  _fontsLoaded = true;
}

Future<void> saveYubikeyRender(
  WidgetTester tester,
  GlobalKey key,
  String name, {
  required String destination,
  double pixelRatio = 2,
}) async {
  expect(tester.takeException(), isNull);
  if (destination.isEmpty) return;
  await tester.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$destination/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
      expect(await file.length(), greaterThan(0));
    } finally {
      image.dispose();
    }
  });
}
