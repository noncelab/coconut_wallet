import 'dart:async';

import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/constants/app_language.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/feature/feature_navigation_target.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/block_explorer_provider.dart';
import 'package:coconut_wallet/providers/preferences/electrum_server_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/repository/realm/wallet_preferences_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/screens/settings/app_settings/app_settings_screen.dart';
import 'package:coconut_wallet/screens/settings/language_bottom_sheet.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/widgets/common/buttons/single_button.dart';
import 'package:coconut_wallet/widgets/common/bottom_sheet/selectable_settings_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fixtures/cjk_test_font.dart';
import '../../fixtures/thai_test_font.dart';

class _WalletPreferences extends Fake implements WalletPreferencesRepository {
  @override
  bool hasWalletPreferences() => false;
  @override
  List<int> getWalletOrder() => [];
  @override
  List<int> getFavoriteWalletIds() => [];
  @override
  List<int> getExcludedWalletIds() => [];
}

class _Auth extends ChangeNotifier implements AuthProvider {
  @override
  bool get isSetPin => false;
  @override
  bool get canCheckBiometrics => false;
  @override
  bool get isSetBiometrics => false;
  @override
  Future<bool> isDevicePasscodeSet() async => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late SharedPrefsRepository prefs;

  /// 저장된 언어가 [language]인 실제 PreferenceProvider. 통화와 숫자 형식은 저장값을 둬서 언어만 본다.
  Future<PreferenceProvider> createProvider(String language) async {
    SharedPreferences.setMockInitialValues({
      SharedPrefKeys.kLanguage: language,
      SharedPrefKeys.kSelectedFiat: FiatCode.KRW.code,
      SharedPrefKeys.kHasCheckedRegionDefaultFiat: true,
      SharedPrefKeys.kNumberFormatPreset: NumberFormatPreset.dotDecimal.name,
    });
    // ignore: deprecated_member_use_from_same_package
    prefs = SharedPrefsRepository()..setSharedPreferencesForTest(await SharedPreferences.getInstance());
    final electrum = ElectrumServerProvider();
    final explorer = BlockExplorerProvider();
    final provider = PreferenceProvider(
      _WalletPreferences(),
      electrum,
      explorer,
      systemLocale: const Locale('ko', 'KR'),
      timeZoneName: 'KST',
    );
    addTearDown(() {
      provider.dispose();
      electrum.dispose();
      explorer.dispose();
      NumberFormatConfig.instance.applyPreset(NumberFormatPreset.dotDecimal);
      LocaleSettings.setLocaleSync(AppLocale.ko);
    });
    return provider;
  }

  /// 설정 화면이 여는 것과 같은 경로(`AppSettingsScreen.open`)로 언어 시트를 연다.
  Future<void> openSheet(
    WidgetTester tester,
    PreferenceProvider provider, {
    Size size = const Size(390, 844),
    double scale = 1,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<PreferenceProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: withThaiFontFallback(buildCoconutThemeData(), before: const [cjkTestFontFamily]),
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
          home: Scaffold(
            body: Builder(
              builder:
                  (context) => TextButton(
                    onPressed: () => unawaited(AppSettingsScreen.open(context, AppSettingsTarget.language)),
                    child: const Text('open'),
                  ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(LanguageBottomSheet), findsOneWidget);
  }

  List<SelectableSettingsRow> rows(WidgetTester tester) =>
      tester.widgetList<SelectableSettingsRow>(find.byType(SelectableSettingsRow, skipOffstage: false)).toList();

  testWidgets('언어 시트: 일곱 언어가 자기 말 이름으로 나오고 태국어·인도네시아어가 맨 끝이다', (tester) async {
    final provider = await createProvider('ko');
    // 일곱 줄이 스크롤 없이 다 들어오는 긴 화면에서 연다
    await openSheet(tester, provider, size: const Size(390, 1600));

    expect(rows(tester).map((row) => row.title).toList(), [
      '한국어',
      'English',
      '日本語',
      'Español',
      'Deutsch',
      'ไทย',
      'Bahasa Indonesia',
    ]);
    expect(rows(tester).where((row) => row.isSelected).map((row) => row.title), ['한국어']);
  });

  for (final (code, locale, name) in [('th', AppLocale.th, 'ไทย'), ('id', AppLocale.id, 'Bahasa Indonesia')]) {
    testWidgets('$name를 누르면 앱 언어와 번역이 그 언어로 바뀌고 저장된다', (tester) async {
      final provider = await createProvider('ko');
      await openSheet(tester, provider, size: const Size(390, 1600));

      await tester.tap(find.text(name));
      await tester.pumpAndSettle();

      expect(provider.language, code);
      expect(LocaleSettings.currentLocale, locale);
      expect(prefs.getString(SharedPrefKeys.kLanguage), code);
      expect(rows(tester).where((row) => row.isSelected).map((row) => row.title), [name]);
      // 통화와 숫자 형식은 언어를 따라 바뀌지 않는다
      expect(provider.selectedFiat, FiatCode.KRW);
      expect(provider.numberFormatPreset, NumberFormatPreset.dotDecimal);
      expect(tester.takeException(), isNull);
    });
  }

  // 시트 높이는 화면의 0.6이라 작은 화면에서 글자를 키우면 일곱 줄이 다 들어오지 않는다. 마지막 줄까지 내려가 눌려야 한다
  for (final scale in [1.0, 2.0]) {
    testWidgets('320×568, 글자 ${scale}x: 마지막 줄 Bahasa Indonesia까지 스크롤해서 고를 수 있다', (tester) async {
      final provider = await createProvider('ko');
      await openSheet(tester, provider, size: const Size(320, 568), scale: scale);

      final last = find.text('Bahasa Indonesia');
      await tester.scrollUntilVisible(
        last,
        60,
        scrollable: find.descendant(of: find.byType(LanguageBottomSheet), matching: find.byType(Scrollable)),
      );
      await tester.pumpAndSettle();
      final row = tester.getRect(find.ancestor(of: last, matching: find.byType(SelectableSettingsRow)));
      expect(row.top, greaterThanOrEqualTo(568 * 0.4 - 0.5), reason: '시트 안');
      expect(row.bottom, lessThanOrEqualTo(568 + 0.5), reason: '화면 안');

      await tester.tap(last);
      await tester.pumpAndSettle();

      expect(provider.language, 'id');
      expect(tester.takeException(), isNull);
    });
  }

  for (final (code, locale, name) in [('th', AppLocale.th, 'ไทย'), ('id', AppLocale.id, 'Bahasa Indonesia')]) {
    testWidgets('설정 화면의 언어 줄은 지금 언어의 이름을 보여 준다: $code면 $name', (tester) async {
      final provider = await createProvider(code);
      tester.view
        ..physicalSize = const Size(390, 3000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<PreferenceProvider>.value(value: provider),
            ChangeNotifierProvider<AuthProvider>.value(value: _Auth()),
            Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
          ],
          child: MaterialApp(theme: buildCoconutThemeData(), home: const AppSettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(LocaleSettings.currentLocale, locale);
      expect(find.text(t.settings_screen.language), findsOneWidget);
      expect(find.text(name), findsOneWidget);
    });
  }

  // 설정 화면 언어 줄: 제목과 값이 한 줄에 다 들어가면 값은 오른쪽(지금 모양), 안 들어가면 값만 아래 줄로 내린다.
  // 어느 쪽이든 제목은 줄여 그리지 않는다. 실제 앱 글꼴로 재야 폭이 맞는다. 지금은 Bahasa Indonesia만 2.0배에서 아래로 간다
  group('settings language row with the app fonts', () {
    setUpAll(() async {
      for (final family in ['Pretendard', 'SpaceGrotesk']) {
        await (FontLoader(family)
              ..addFont(rootBundle.load('assets/fonts/$family-Regular.ttf'))
              ..addFont(rootBundle.load('assets/fonts/$family-Bold.ttf')))
            .load();
      }
      await loadThaiTestFont();
      await loadCjkTestFont();
    });

    Rect painted(WidgetTester tester, Finder finder) {
      final box = tester.renderObject<RenderBox>(finder);
      return MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
    }

    // 언어 시트 제목은 한 줄이고 넘치면 말줄임이 된다. 모든 언어의 제목이 작은 화면·큰 글자에서도 잘리지 않는지 본다
    for (final locale in AppLocale.values) {
      for (final (size, scale) in [(const Size(320, 568), 2.0), (const Size(390, 844), 1.0)]) {
        testWidgets(
          '${locale.languageCode} ${size.width.toInt()}-$scale: language sheet title is not cut',
          (tester) async {
            final provider = await createProvider(locale.languageCode);
            await openSheet(tester, provider, size: size, scale: scale);
            final title = tester.renderObject<RenderParagraph>(
              find.descendant(of: find.byType(LanguageBottomSheet), matching: find.text(t.language_bottom_sheet.title)),
            );
            expect(title.didExceedMaxLines, isFalse, reason: t.language_bottom_sheet.title);
            if (locale == AppLocale.th) expectThaiGlyphs(tester, find.text(t.language_bottom_sheet.title));
            if (locale == AppLocale.ja) {
              final style = (title.text as TextSpan).style!;
              expect(await glyphsDiffer(tester, style, '言', '語'), isTrue, reason: 'kanji are drawn with the CJK font');
            }
            expect(tester.takeException(), isNull);
          },
          skip: (locale == AppLocale.th && !hasThaiTestFont) || (locale == AppLocale.ja && !hasCjkTestFont),
        );
      }
    }

    for (final language in AppLanguage.values) {
      for (final (size, scale) in [
        (const Size(320, 568), 1.0),
        (const Size(320, 568), 2.0),
        (const Size(390, 844), 1.0),
        (const Size(390, 844), 2.0),
      ]) {
        final expectBelow = language == AppLanguage.id && scale == 2.0;
        testWidgets('${language.code} ${size.width.toInt()}x${size.height.toInt()} @${scale}x: title keeps its size, '
            'value ${expectBelow ? 'below' : 'beside'} it', (tester) async {
          final provider = await createProvider(language.code);
          tester.view
            ..physicalSize = size
            ..devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider<PreferenceProvider>.value(value: provider),
                ChangeNotifierProvider<AuthProvider>.value(value: _Auth()),
                Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
              ],
              child: MaterialApp(
                theme: withThaiFontFallback(buildCoconutThemeData(), before: const [cjkTestFontFamily]),
                builder:
                    (context, child) => MediaQuery(
                      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                      child: child!,
                    ),
                home: const AppSettingsScreen(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final title = find.text(t.settings_screen.language);
          await tester.ensureVisible(title);
          await tester.pumpAndSettle();

          final row = find.ancestor(of: title, matching: find.byType(SingleButton));
          final value = find.descendant(of: row, matching: find.text(tester.widget<SingleButton>(row).subtitle!));
          final titleRect = painted(tester, title);
          final valueRect = painted(tester, value);
          expect(titleRect.width, closeTo(tester.getSize(title).width, 0.01), reason: 'title is not shrunk');
          expect(valueRect.width, closeTo(tester.getSize(value).width, 0.01), reason: 'value is not shrunk');
          expect(valueRect.top >= titleRect.bottom - 0.5, expectBelow);
          for (final rowTitle in [t.bitcoin, t.settings_screen.fiat, t.theme, t.settings_screen.number_format]) {
            final title = find.text(rowTitle);
            await tester.ensureVisible(title);
            await tester.pumpAndSettle();
            final row = find.ancestor(of: title, matching: find.byType(SingleButton));
            final value = find.descendant(of: row, matching: find.text(tester.widget<SingleButton>(row).subtitle!));
            final titleRect = painted(tester, title);
            final valueRect = painted(tester, value);
            expect(titleRect.width, closeTo(tester.getSize(title).width, 0.01), reason: rowTitle);
            expect(valueRect.width, closeTo(tester.getSize(value).width, 0.01), reason: rowTitle);
            final below = valueRect.top >= titleRect.bottom - 0.1;
            expect(below || valueRect.left - titleRect.right >= 7.99, isTrue, reason: rowTitle);
          }
          // 대체 글꼴이 닿아야 실제 폭으로 잰 것이다. 닿지 않으면 한자는 모두 같은 빈 칸, 태국 성조 부호는 한 칸으로 그려진다
          final titleStyle = (tester.renderObject<RenderParagraph>(title).text as TextSpan).style!;
          if (language == AppLanguage.ja) {
            expect(
              await glyphsDiffer(tester, titleStyle, '言', '語'),
              isTrue,
              reason: 'kanji are drawn with the CJK font',
            );
          }
          if (language == AppLanguage.th) expectThaiFont(titleStyle);
          expect(tester.takeException(), isNull);
          // ja·th는 그 글꼴(Hiragino Sans·Thonburi)이 이 컴퓨터에 없을 때만 건너뛴다
        }, skip: (language == AppLanguage.ja && !hasCjkTestFont) || (language == AppLanguage.th && !hasThaiTestFont));
      }
    }
  });
}
