import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/screens/common/pin_check_screen.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../fixtures/cjk_test_font.dart';
import '../../fixtures/thai_test_font.dart';
import '../../fixtures/yubikey/yubikey_render.dart';

class _Auth extends ChangeNotifier implements AuthProvider {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  int get pinLength => 4;

  @override
  List<String> getShuffledNumberPad({bool isSettings = false}) => [
    '1',
    '2',
    '3',
    '4',
    '5',
    '6',
    '7',
    '8',
    '9',
    '',
    '0',
    '<',
  ];
}

class _Preferences extends ChangeNotifier implements PreferenceProvider {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  String get language => LocaleSettings.currentLocale.languageCode;
}

void main() {
  const renderDir = String.fromEnvironment('W1_PIN_RESET_RENDER_DIR');
  const terms = {
    AppLocale.ko: ['이 휴대폰의 핫월렛 키', '유비키 등록', '니모닉을 백업', '사용했다면 원래 패스프레이즈', '백업했는지 확인'],
    AppLocale.en: [
      'hot wallet keys on this phone',
      'YubiKey registration',
      'backed up your mnemonic',
      'if you used one, your original passphrase',
    ],
    AppLocale.ja: ['この端末のホットウォレットの鍵', 'YubiKeyの登録', 'ニーモニック', '使用していた場合は元のパスフレーズ', 'バックアップしたことを確認'],
    AppLocale.de: [
      'Hot-Wallet-Schlüssel auf diesem Gerät',
      'YubiKey-Registrierung',
      'Mnemonik',
      'falls verwendet',
      'ursprüngliche Passphrase gesichert',
    ],
    AppLocale.es: [
      'claves de las billeteras calientes de este teléfono',
      'registro de YubiKey',
      'copia de tu mnemónico',
      'si la usaste, de tu frase de contraseña original',
    ],
    AppLocale.th: [
      'คีย์ของกระเป๋าร้อนในโทรศัพท์เครื่องนี้',
      'การลงทะเบียน YubiKey',
      'สำรองวลีกู้คืน',
      'หากใช้พาสเฟรส',
      'สำรองพาสเฟรสเดิม',
    ],
    AppLocale.id: [
      'kunci hot wallet di ponsel ini',
      'pendaftaran YubiKey',
      'seed phrase',
      'passphrase asli, jika digunakan',
      'sudah dicadangkan',
    ],
  };

  for (final (viewport, scale) in [(const Size(390, 844), 1.0), (const Size(320, 640), 2.0)]) {
    for (final entry in terms.entries) {
      testWidgets('W1 reset warning covers both backups in ${entry.key.name} at ${viewport.width} × $scale', (
        tester,
      ) async {
        final original = LocaleSettings.currentLocale;
        LocaleSettings.setLocaleSync(entry.key);
        addTearDown(() => LocaleSettings.setLocaleSync(original));
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = viewport;
        addTearDown(tester.view.reset);
        if (renderDir.isNotEmpty) {
          await tester.runAsync(() async {
            await loadYubikeyRenderFonts();
            if (entry.key == AppLocale.ja) await loadCjkTestFont();
            if (entry.key == AppLocale.th) await loadThaiTestFont();
          });
        }
        final theme = buildCoconutThemeData(variant: CoconutThemeVariant.dark);
        final fontFallback = [
          if (entry.key == AppLocale.ja && hasCjkTestFont) cjkTestFontFamily,
          if (entry.key == AppLocale.th && hasThaiTestFont) thaiTestFontFamily,
        ];

        final boundary = GlobalKey();
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>(create: (_) => _Auth()),
              ChangeNotifierProvider<PreferenceProvider>(create: (_) => _Preferences()),
            ],
            child: RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: theme.copyWith(textTheme: theme.textTheme.apply(fontFamilyFallback: fontFallback)),
                builder:
                    (context, child) => MediaQuery(
                      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                      child: child!,
                    ),
                home: const PinCheckScreen(appEntrance: true, allowBiometrics: false),
              ),
            ),
          ),
        );
        await tester.tap(find.text(t.forgot_password));
        await tester.pumpAndSettle();
        final popup = find.byType(CoconutPopup);
        expect(popup, findsOneWidget);
        final renderName = 'forgot-pin-${entry.key.name}-${viewport.width.toInt()}-${scale.toInt()}x';
        await saveYubikeyRender(tester, boundary, renderName, destination: renderDir);
        final scroll = tester.state<ScrollableState>(find.descendant(of: popup, matching: find.byType(Scrollable)));
        if (scroll.position.maxScrollExtent > 0) {
          scroll.position.jumpTo(scroll.position.maxScrollExtent);
          await tester.pumpAndSettle();
          if (renderDir.isNotEmpty) {
            await saveYubikeyRender(tester, boundary, '$renderName-scrolled', destination: renderDir);
          }
        }
        final text = tester.widget<CoconutPopup>(popup).description;
        for (final term in entry.value) {
          expect(text, contains(term));
        }
        expect(find.text(t.alert.forgot_password.btn_reset).hitTestable(), findsOneWidget);
        await tester.tap(find.text(t.cancel).hitTestable());
        await tester.pumpAndSettle();
        expect(find.byType(PinCheckScreen), findsOneWidget);
      });
    }
  }
}
