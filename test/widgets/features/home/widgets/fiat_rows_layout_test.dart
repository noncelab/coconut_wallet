import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/model/home/home_item_definition.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/balance_widget_views.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester, Size size, Widget child) {
  return tester.pumpWidget(
    MaterialApp(
      theme: buildCoconutThemeData(),
      home: Scaffold(body: Center(child: SizedBox.fromSize(size: size, child: child))),
    ),
  );
}

const _fiatRows = [
  HomeFiatRow(fiat: FiatCode.KRW, amountText: '105,111,720', rate: 0.02),
  HomeFiatRow(fiat: FiatCode.USD, amountText: '76,216', rate: -0.01),
  HomeFiatRow(fiat: FiatCode.EUR, amountText: '66,520'),
  HomeFiatRow(fiat: FiatCode.JPY, amountText: '115,014,436'),
];

void main() {
  group('fiat grid tile', () {
    setUpAll(() async {
      for (final family in ['SpaceGrotesk', 'Pretendard']) {
        final loader = FontLoader(family);
        for (final weight in ['Regular', 'Bold']) {
          loader.addFont(rootBundle.load('assets/fonts/$family-$weight.ttf'));
        }
        await loader.load();
      }
    });
    testWidgets('empty wallet fits four currencies with the home tile text scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pump(
        tester,
        const Size.square(138),
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: kHomeTileMaxTextScale,
          child: BitcoinBalanceByFiatView(
            balance: const HomeAmount('0', 'BTC'),
            rows: [
              for (final fiat in [FiatCode.KRW, FiatCode.USD, FiatCode.JPY, FiatCode.EUR])
                HomeFiatRow(fiat: fiat, amountText: '0'),
            ],
          ),
        ),
      );
      expect(find.text('0'), findsNWidgets(4));
      expect(tester.takeException(), isNull);
    });

    for (final (size, scale) in [(const Size(320, 568), 2.0), (const Size(390, 844), 1.0)]) {
      testWidgets('all four fiat rows fit at ${size.width} and $scale scale', (tester) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        // The two-column tile occupies half the grid after subtracting the side margins and middle gap.
        final extent = (size.width - 32 - 12) / 2;
        for (final tile in [
          const BitcoinBalanceByFiatView(balance: HomeAmount('1.0', 'BTC'), rows: _fiatRows),
          const FiatValuesView(rows: _fiatRows),
        ]) {
          await _pump(tester, Size.square(extent), tile);
          final bounds = tester.getRect(find.byType(tile.runtimeType)).deflate(16);
          for (final row in _fiatRows) {
            for (final text in [row.fiat.code, row.amountText]) {
              final box = tester.renderObject<RenderBox>(find.text(text));
              final painted = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
              expect(painted.top, greaterThanOrEqualTo(bounds.top - 0.5), reason: text);
              expect(painted.bottom, lessThanOrEqualTo(bounds.bottom + 0.5), reason: text);
            }
          }
          expect(tester.takeException(), isNull);
        }
      });
    }
  });
}
