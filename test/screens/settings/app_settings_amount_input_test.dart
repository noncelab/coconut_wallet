import 'package:coconut_design_system/coconut_design_system.dart' show CoconutSwitch;
import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/block_explorer_provider.dart';
import 'package:coconut_wallet/providers/preferences/electrum_server_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/repository/realm/wallet_preferences_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/screens/settings/app_settings/app_settings_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/widgets/common/buttons/single_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _EmptyWalletPreferences implements WalletPreferencesRepository {
  @override
  bool hasWalletPreferences() => false;
  @override
  List<int> getWalletOrder() => [];
  @override
  List<int> getFavoriteWalletIds() => [];
  @override
  List<int> getExcludedWalletIds() => [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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
  Future<PreferenceProvider> preferences(Map<String, Object> stored) async {
    SharedPreferences.setMockInitialValues({
      SharedPrefKeys.kLanguage: 'ko',
      SharedPrefKeys.kNumberFormatPreset: 'dotDecimal',
      SharedPrefKeys.kSelectedFiat: 'KRW',
      ...stored,
    });
    await SharedPrefsRepository().init();
    final electrum = ElectrumServerProvider();
    final explorer = BlockExplorerProvider();
    final provider = PreferenceProvider(_EmptyWalletPreferences(), electrum, explorer);
    addTearDown(() {
      provider.dispose();
      electrum.dispose();
      explorer.dispose();
      NumberFormatConfig.instance.applyPreset(NumberFormatPreset.dotDecimal);
      LocaleSettings.setLocaleSync(AppLocale.ko);
    });
    return provider;
  }

  Future<void> open(WidgetTester tester, PreferenceProvider provider) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PreferenceProvider>.value(value: provider),
          ChangeNotifierProvider<AuthProvider>.value(value: _Auth()),
          Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          home: const AppSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(t.settings_screen.fiat_amount_input));
    await tester.pumpAndSettle();
  }

  Finder row() =>
      find.ancestor(of: find.text(t.settings_screen.fiat_amount_input), matching: find.byType(SingleButton));
  Finder toggle() => find.descendant(of: row(), matching: find.byType(CoconutSwitch));
  bool isOn(WidgetTester tester) => tester.widget<CoconutSwitch>(toggle()).isOn;

  testWidgets('the switch starts off, and turning it on and off again is saved', (tester) async {
    final provider = await preferences({});
    await open(tester, provider);
    expect(find.descendant(of: row(), matching: find.text(t.settings_screen.fiat_amount_input_description)), findsOne);
    expect(isOn(tester), isFalse);

    await tester.tap(toggle());
    await tester.pumpAndSettle();
    expect(provider.fiatAmountInput, isTrue);
    expect(SharedPrefsRepository().getBool(SharedPrefKeys.kFiatAmountInput), isTrue);
    expect(isOn(tester), isTrue);

    await tester.tap(toggle());
    await tester.pumpAndSettle();
    expect(provider.fiatAmountInput, isFalse);
    expect(SharedPrefsRepository().getBool(SharedPrefKeys.kFiatAmountInput), isFalse);
    expect(isOn(tester), isFalse);
  });

  testWidgets('a saved choice opens with the switch on', (tester) async {
    final provider = await preferences({SharedPrefKeys.kFiatAmountInput: true});
    await open(tester, provider);
    expect(isOn(tester), isTrue);
  });
}
