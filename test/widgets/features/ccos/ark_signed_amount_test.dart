import 'dart:math' as math;

import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_signed_amount.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  Future<void> pump(WidgetTester tester, BitcoinUnit unit, {int sats = -5010}) => tester.pumpWidget(
    MaterialApp(
      theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
      home: Scaffold(body: Center(child: ArkSignedAmount(unit: unit, sats: sats))),
    ),
  );

  testWidgets('the sign comes before ₿, as in the recent transaction rows', (tester) async {
    await pump(tester, BitcoinUnit.bip177);

    expect(tester.getTopLeft(find.text('-')).dx, lessThan(tester.getTopLeft(find.text('₿')).dx));
    expect(find.text('5,010'), findsOneWidget);
  });

  testWidgets('with sats the sign stays on the number and the unit follows', (tester) async {
    await pump(tester, BitcoinUnit.sats);

    expect(find.text('-5,010'), findsOneWidget);
    expect(find.text(BitcoinUnit.sats.symbol), findsOneWidget);
  });

  testWidgets('zero has no sign', (tester) async {
    await pump(tester, BitcoinUnit.bip177, sats: 0);
    expect(find.text('+'), findsNothing);
    expect(find.text('-'), findsNothing);

    await pump(tester, BitcoinUnit.sats, sats: 0);
    expect(find.text('0'), findsOneWidget);
  });

  for (final unit in [BitcoinUnit.sats, BitcoinUnit.bip177]) {
    testWidgets('a failed amount has one strike line across the number and its unit (${unit.name})', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          home: Scaffold(body: Center(child: ArkSignedAmount(unit: unit, sats: -2000, struck: true))),
        ),
      );
      final amount = tester.getRect(find.text('2,000'));
      final symbol = tester.getRect(find.text(unit.symbol));
      final strike = tester.getRect(find.byKey(const Key('ark-amount-strike')));
      expect(strike.left, lessThanOrEqualTo(math.min(amount.left, symbol.left)));
      expect(strike.right, greaterThanOrEqualTo(math.max(amount.right, symbol.right)));
      expect(strike.center.dy, closeTo(amount.center.dy, 2));
      expect(symbol.center.dy, closeTo(amount.center.dy, unit.isPrefixSymbol ? 1 : 8));
    });
  }
}
