import 'dart:io';

import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cjk_test_font.dart';
import 'thai_test_font.dart';

bool _loaded = false;

Future<void> loadReceiveAmountFonts(WidgetTester tester) async {
  if (_loaded) return;
  await tester.runAsync(() async {
    final korean = File('/System/Library/Fonts/AppleSDGothicNeo.ttc');
    final families = {
      for (final family in ['Pretendard', 'SpaceGrotesk'])
        family: [
          for (final weight in ['Regular', 'Bold']) File('assets/fonts/$family-$weight.ttf'),
        ],
      if (korean.existsSync()) 'AppleSDGothicNeo': [korean],
    };
    for (final entry in families.entries) {
      final loader = FontLoader(entry.key);
      for (final font in entry.value) {
        loader.addFont(font.readAsBytes().then(ByteData.sublistView));
      }
      await loader.load();
    }
    await loadCjkTestFont();
    await loadThaiTestFont();
    _loaded = true;
  });
}

ThemeData receiveAmountFontTheme(CoconutThemeVariant variant) {
  final theme = buildCoconutThemeData(variant: variant);
  final textTheme = theme.textTheme.apply(
    fontFamily: 'Pretendard',
    fontFamilyFallback: const ['AppleSDGothicNeo', cjkTestFontFamily, thaiTestFontFamily],
  );
  return theme.copyWith(textTheme: textTheme, primaryTextTheme: textTheme);
}
