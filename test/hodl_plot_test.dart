import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/home/hodl_plot.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() async {
    final previous = LocaleSettings.currentLocale;
    await LocaleSettings.setLocale(AppLocale.ko);
    addTearDown(() async {
      await LocaleSettings.setLocale(previous);
    });
  });
  Widget subject({bool fiat = false, List<int> values = const [1000, 2000, 3000]}) => MaterialApp(
    home: Scaffold(
      body: ListView(
        children: [
          SizedBox(width: 320, child: HodlPlot(start: DateTime(2026, 12, 31), values: values, fiat: fiat)),
          const SizedBox(height: 2000),
        ],
      ),
    ),
  );
  testWidgets('tap, arrow key, and drag inspect the nearest local day', (tester) async {
    await tester.pumpWidget(subject());
    await tester.pumpAndSettle();
    final center = tester.getCenter(find.byType(HodlPlot));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(find.text('1.1 ${t.hodl_board.metrics.close_price} · 2,000 sats'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('12.31 ${t.hodl_board.metrics.close_price} · 1,000 sats'), findsOneWidget);
    await tester.dragFrom(center, Offset(center.dx - 1, 0));
    await tester.pumpAndSettle();
    expect(find.text('1.2 ${t.hodl_board.metrics.live} · 3,000 sats'), findsOneWidget);
    await tester.tapAt(const Offset(10, 190));
    await tester.pumpAndSettle();
    expect(find.textContaining(t.hodl_board.metrics.live), findsNothing);
  });
  testWidgets('vertical drags scroll the containing list, single point supports fiat', (tester) async {
    await tester.pumpWidget(subject(fiat: true, values: [32000]));
    await tester.pumpAndSettle();
    final plot = find.byType(HodlPlot);
    await tester.tap(plot);
    await tester.pumpAndSettle();
    expect(find.text('12.31 ${t.hodl_board.metrics.live} · 32,000${t.hodl_board.metrics.krw_suffix}'), findsOneWidget);
    await tester.drag(plot, const Offset(0, -220));
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels, greaterThan(100));
  });

  testWidgets('German tooltip uses local dates and separators while retaining KRW', (tester) async {
    await LocaleSettings.setLocale(AppLocale.de);
    await tester.pumpWidget(subject(fiat: true, values: [32000]));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(HodlPlot));
    await tester.pumpAndSettle();
    expect(find.text('31.12. Aktuell · 32.000 KRW'), findsOneWidget);
  });
}
