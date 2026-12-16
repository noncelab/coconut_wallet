import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/screens/common/bip21_amount_bottom_sheet.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'fiat_quote_providers.dart';

class AmountPreferences extends Fake with ChangeNotifier implements PreferenceProvider {
  AmountPreferences(this.selectedFiat, this.currentUnit, {this.fiatAmountInput = true});

  @override
  final FiatCode selectedFiat;
  @override
  final BitcoinUnit currentUnit;
  @override
  final bool fiatAmountInput;
}

Widget receiveAmountApp({
  required Widget home,
  required PriceProvider prices,
  FiatCode fiat = FiatCode.KRW,
  BitcoinUnit unit = BitcoinUnit.btc,
  bool fiatInput = true,
  QuoteConnectivity? connectivity,
  AnalyticsService? analytics,
  AppLocale locale = AppLocale.ko,
  ThemeData? theme,
  TransitionBuilder? builder,
}) => MultiProvider(
  providers: [
    ChangeNotifierProvider<PreferenceProvider>(
      create: (_) => AmountPreferences(fiat, unit, fiatAmountInput: fiatInput),
    ),
    ChangeNotifierProvider<PriceProvider>.value(value: prices),
    ChangeNotifierProvider<ConnectivityProvider>.value(value: connectivity ?? QuoteConnectivity()),
    Provider<AnalyticsService>.value(value: analytics ?? AnalyticsService(null, true)),
  ],
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme ?? buildCoconutThemeData(),
    locale: locale.flutterLocale,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: AppLocaleUtils.supportedLocales,
    builder: builder,
    home: home,
  ),
);

Widget amountSheetLauncher({
  int? initialSats,
  Bip21FiatInput? initialFiatInput,
  ValueChanged<Bip21AmountBottomSheetResult>? onResult,
}) {
  var amount = initialSats;
  var fiatInput = initialFiatInput;
  return Scaffold(
    body: Center(
      child: Builder(
        builder:
            (context) => TextButton(
              onPressed: () async {
                final result = await Bip21AmountBottomSheet.show(
                  context: context,
                  currentUnit: context.read<PreferenceProvider>().currentUnit,
                  initialAmountSats: amount,
                  initialFiatInput: fiatInput,
                  screenName: 'receive',
                );
                if (result == null) return;
                amount = result.amountInSats;
                fiatInput = result.fiatInput;
                onResult?.call(result);
              },
              child: const Text('Open'),
            ),
      ),
    ),
  );
}

Future<void> openAmountSheet(WidgetTester tester) async {
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}
