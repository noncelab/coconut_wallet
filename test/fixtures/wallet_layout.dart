import 'dart:io';

import 'package:coconut_wallet/app/bootstrap/localization_bootstrap.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'thai_test_font.dart';

Future<void> loadWalletLayoutFonts() async {
  for (final family in ['Pretendard', 'SpaceGrotesk']) {
    final loader = FontLoader(family);
    for (final weight in ['Regular', 'Bold']) {
      loader.addFont(Future.value(ByteData.sublistView(File('assets/fonts/$family-$weight.ttf').readAsBytesSync())));
    }
    await loader.load();
  }
  await loadThaiTestFont();
  setupPluralResolvers();
}

void setWalletLayoutViewport(WidgetTester tester, {double scale = 1, Size size = const Size(320, 568)}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
}

Widget walletLayoutApp(AppLocale locale, Widget child) => MaterialApp(
  locale: locale.flutterLocale,
  supportedLocales: AppLocaleUtils.supportedLocales,
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  theme: withThaiFontFallback(buildCoconutThemeData()),
  home: Scaffold(body: ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [child])),
);
