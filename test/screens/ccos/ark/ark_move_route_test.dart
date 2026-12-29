import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_move_parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../fixtures/wallet_layout.dart';

/// 숫자 글꼴로 나눠 그린 줄을 보이는 글자 그대로 찾음
Finder _line(String text) => find.byWidgetPredicate(
  (widget) =>
      widget is RichText && widget.text.toPlainText().replaceAll('\u2060', '').replaceAll('\u00A0', ' ') == text,
);

void main() {
  group('total including fees', () {
    setUpAll(loadWalletLayoutFonts);
    tearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
    for (final locale in [AppLocale.de, AppLocale.id]) {
      testWidgets('fill and export keep the total together below a long label (${locale.name})', (tester) async {
        LocaleSettings.setLocaleSync(locale);
        setWalletLayoutViewport(tester);
        final x = t.ark_wallet;
        for (final fill in [true, false]) {
          await tester.pumpWidget(
            walletLayoutApp(
              locale,
              ArkMoveRoute(
                fromName: fill ? 'Coconut' : x.wallet_name,
                fromBalance: '1,234,567 sats',
                amount: const Text('123,456 sats'),
                fees: ['${x.fee_network} 300 sats'],
                total: '123,756 sats',
                toName: fill ? x.wallet_name : 'Coconut',
              ),
            ),
          );
          expect(tester.takeException(), isNull);
          final label = tester.getRect(find.text(x.move_total));
          final amount = find.text('123,756 sats');
          expect(tester.getTopLeft(amount).dy, greaterThanOrEqualTo(label.bottom));
          expect(tester.getTopLeft(amount).dx, closeTo(label.left, .01));
          final p = tester.renderObject<RenderParagraph>(amount);
          expect(p.size.width, greaterThanOrEqualTo(p.getMaxIntrinsicWidth(double.infinity) - .01));
        }
      });
    }
  });

  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  Future<void> pump(WidgetTester tester, ArkMoveRoute route) => tester.pumpWidget(
    MaterialApp(
      theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
      home: Scaffold(body: SingleChildScrollView(child: route)),
    ),
  );

  testWidgets('reads from the sending wallet down to the receiving one, fees on the arrow between', (tester) async {
    await pump(
      tester,
      const ArkMoveRoute(
        fromName: '내 지갑',
        fromBalance: '240,198 sats',
        amount: Text('amount box'),
        fees: ['네트워크 수수료 530 sats'],
        toName: '아크 지갑',
        toBalance: '310 sats',
        arrival: '49,470 sats',
        arrivalDetail: '3블록(약 30분) 뒤 아크 잔액에 들어와요',
        total: '50,000 sats',
      ),
    );

    final from = tester.getTopLeft(find.text(arkWrapWords('내 지갑')));
    final amount = tester.getTopLeft(find.text('amount box'));
    final fee = tester.getTopLeft(_line('네트워크 수수료 530 sats'));
    final to = tester.getTopLeft(find.text(arkWrapWords('아크 지갑')));
    final arrival = tester.getTopLeft(find.text('+ 49,470 sats'));
    expect([
      from.dy,
      amount.dy,
      fee.dy,
      to.dy,
      arrival.dy,
    ], orderedEquals([from.dy, amount.dy, fee.dy, to.dy, arrival.dy]..sort()));
    expect(find.text(t.ark_wallet.fill_from), findsOneWidget);
    expect(find.text(t.ark_wallet.export_to), findsOneWidget);
    expect(find.text(t.ark_wallet.wallet_balance(amount: '240,198 sats')), findsOneWidget);
    expect(find.text(t.ark_wallet.wallet_balance(amount: '310 sats')), findsOneWidget);
    expect(_line('3블록(약 30분) 뒤 아크 잔액에 들어와요'), findsOneWidget);
    expect(find.text(t.ark_wallet.move_total), findsOneWidget);
    final total = tester.getTopLeft(find.text('50,000 sats')).dy;
    expect(total, greaterThan(fee.dy));
    expect(total, lessThan(to.dy));
  });

  testWidgets('without an amount yet the receiving card shows no arrival', (tester) async {
    await pump(
      tester,
      const ArkMoveRoute(
        fromName: '아크 지갑',
        fromBalance: '310 sats',
        amount: Text('amount box'),
        fees: [],
        toName: '내 지갑',
        toBalance: '240,198 sats',
      ),
    );

    expect(find.textContaining('+ '), findsNothing);
  });

  testWidgets('a wallet that can be changed shows an arrow and opens the picker on tap', (tester) async {
    var tapped = 0;
    await pump(
      tester,
      ArkMoveRoute(
        fromName: '내 지갑',
        fromBalance: '240,198 sats',
        onFromTap: () => tapped++,
        amount: const Text('amount box'),
        fees: const [],
        toName: '아크 지갑',
        toBalance: '310 sats',
      ),
    );

    expect(find.byKey(const Key('ark-move-from-change')), findsOneWidget);
    expect(find.byKey(const Key('ark-move-to-change')), findsNothing);
    await tester.tap(find.text(arkWrapWords('내 지갑')));
    expect(tapped, 1);
  });

  testWidgets('fee lines draw numbers and units in the number font and the words in the text font', (tester) async {
    await pump(
      tester,
      const ArkMoveRoute(
        fromName: '내 지갑',
        fromBalance: '240,198 sats',
        amount: Text('amount box'),
        fees: ['네트워크 수수료 530 sats · 2.0 sat/vB'],
        toName: '아크 지갑',
      ),
    );

    final line = tester.widget<RichText>(find.textContaining('530\u00A0sats', findRichText: true));
    final spans = <TextSpan>[];
    line.text.visitChildren((span) {
      if (span is TextSpan && span.text != null) spans.add(span);
      return true;
    });
    String? familyOf(String text) =>
        (spans.firstWhere((span) => span.text == text).style ?? (line.text as TextSpan).style)?.fontFamily;

    expect(familyOf('530\u00A0sats'), CoconutTypography.kNumberFontFamily);
    expect(familyOf('2.0\u00A0sat/vB'), CoconutTypography.kNumberFontFamily);
    expect(familyOf(arkWrapWords('네트워크 수수료 ')), isNot(CoconutTypography.kNumberFontFamily));
  });
}
