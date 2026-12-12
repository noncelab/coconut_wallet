import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../screens/safety/safety_test_harness.dart';

Widget _app(CoconutThemeVariant variant, Widget child) => MaterialApp(
  theme: buildCoconutThemeData(variant: variant),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

double _contrast(Color a, Color b) {
  final x = a.computeLuminance() + .05;
  final y = b.computeLuminance() + .05;
  return x > y ? x / y : y / x;
}

Color _textColor(WidgetTester tester, String text) => tester.widget<Text>(findText(text)).style!.color!;

BoxDecoration _decoration(WidgetTester tester, Type widget) =>
    tester
            .widget<Container>(find.descendant(of: find.byType(widget), matching: find.byType(Container)).first)
            .decoration!
        as BoxDecoration;

void main() {
  for (final variant in CoconutThemeVariant.values) {
    final colors = resolveCoconutThemeExtension(variant: variant).colors;
    final health = resolveCoconutThemeExtension(variant: variant).walletHealth;

    group(variant.name, () {
      testWidgets('SafetyListCard draws homeSurface r20 with a divider between rows', (tester) async {
        await tester.pumpWidget(_app(variant, const SafetyListCard(rows: [Text('a'), Text('b'), Text('c')])));
        expect(find.byType(Divider), findsNWidgets(2));
        final box = _decoration(tester, SafetyListCard);
        expect(box.color, colors.homeSurface);
        expect(box.borderRadius, BorderRadius.circular(20));
      });

      testWidgets('SafetyChoiceRow wraps a long title instead of shrinking it and fires onTap', (tester) async {
        var taps = 0;
        const title = 'Create a new wallet on your signing device with a fresh mnemonic';
        await tester.pumpWidget(
          _app(
            variant,
            SizedBox(width: 320, child: SafetyChoiceRow(title: title, subtitle: 'sub', onTap: () => taps++)),
          ),
        );
        expect(find.ancestor(of: findText(title), matching: find.byType(FittedBox)), findsNothing);
        expect(tester.getSize(findText(title)).height, greaterThan(20)); // 두 줄
        expect(_textColor(tester, title), colors.primaryText);
        expect(_textColor(tester, 'sub'), colors.secondaryText);
        await tester.tap(findText(title));
        await tester.pumpAndSettle();
        expect(taps, 1);
      });

      testWidgets('SafetyActionPill uses the wallet health warning pill colors', (tester) async {
        await tester.pumpWidget(_app(variant, const SafetyActionPill(text: 'Review')));
        expect(_decoration(tester, SafetyActionPill).color, health.warningPillBackground);
        expect(_textColor(tester, 'Review'), health.warningText);
        expect(
          _contrast(_textColor(tester, 'Review'), Color.alphaBlend(health.warningPillBackground, colors.homeSurface)),
          greaterThanOrEqualTo(4.5),
        );
      });

      testWidgets('SafetyIconCircle is a circle of the given size', (tester) async {
        await tester.pumpWidget(
          _app(
            variant,
            Center(child: SafetyIconCircle(size: 36, background: colors.dangerSurface, icon: const SizedBox())),
          ),
        );
        expect(tester.getSize(find.byType(SafetyIconCircle)), const Size(36, 36));
      });

      testWidgets('SafetyNumberedRow is bold only when it has a description', (tester) async {
        await tester.pumpWidget(
          _app(
            variant,
            const Column(
              children: [
                SafetyNumberedRow(number: 1, title: 'Plain'),
                SafetyNumberedRow(number: 2, title: 'Titled', description: 'More'),
              ],
            ),
          ),
        );
        expect(findText('1'), findsOneWidget);
        expect(findText('2'), findsOneWidget);
        expect(tester.widget<Text>(findText('Plain')).style!.fontWeight, isNot(FontWeight.w700));
        expect(tester.widget<Text>(findText('Titled')).style!.fontWeight, FontWeight.w700);
        expect(_textColor(tester, 'More'), colors.secondaryText);
        expect(_textColor(tester, '1'), colors.background);
      });

      testWidgets('SafetyStatusBanner shows its link only with a handler', (tester) async {
        var links = 0;
        await tester.pumpWidget(
          _app(
            variant,
            Column(
              children: [
                SafetyStatusBanner(
                  background: colors.dangerSurface,
                  iconPath: 'assets/svg/common/state/triangle-warning.svg',
                  iconColor: colors.danger,
                  title: 'Title',
                  body: 'Body',
                  linkText: 'Review',
                  onLink: () => links++,
                ),
                SafetyStatusBanner(
                  background: colors.successSurface,
                  iconPath: 'assets/svg/brand/motifs/shield-check.svg',
                  iconColor: colors.success,
                  title: 'Done',
                  body: 'Body 2',
                ),
              ],
            ),
          ),
        );
        expect(find.byType(CoconutUnderlinedButton), findsOneWidget);
        // D11: 밑줄 링크는 누르는 높이 44 이상(R7)
        expect(tester.getSize(find.byType(CoconutUnderlinedButton)).height, greaterThanOrEqualTo(44));
        expect(_textColor(tester, 'Body'), colors.primaryText);
        expect(_contrast(colors.primaryText, colors.dangerSurface), greaterThanOrEqualTo(4.5));
        await tester.tap(findText('Review'));
        expect(links, 1);
      });

      testWidgets('SafetySectionTitle is a header', (tester) async {
        final handle = tester.ensureSemantics();
        await tester.pumpWidget(_app(variant, const SafetySectionTitle('Section')));
        expect(tester.getSemantics(findText('Section')), matchesSemantics(label: 'Section', isHeader: true));
        expect(_textColor(tester, 'Section'), colors.primaryText);
        handle.dispose();
      });
    });
  }

  testWidgets('a title-only SafetyStatusBanner has no body line or gap', (tester) async {
    const variant = CoconutThemeVariant.dark;
    final colors = resolveCoconutThemeExtension(variant: variant).colors;
    await tester.pumpWidget(
      _app(
        variant,
        SafetyStatusBanner(
          background: colors.warningSurface,
          iconPath: 'assets/svg/common/state/triangle-warning.svg',
          iconColor: colors.warningText,
          title: 'Title',
          body: '',
        ),
      ),
    );
    final banner = find.byType(SafetyStatusBanner);
    final titleRow = find.descendant(of: banner, matching: find.byType(Row));
    expect(find.descendant(of: banner, matching: find.text('')), findsNothing);
    expect(tester.getSize(banner).height, tester.getSize(titleRow).height + 2 * 16);
  });

  // D16: 배너 아이콘은 글자 배율이 커져도 제목 첫 줄 가운데에 있다(R3)
  testWidgets('the banner icon stays centred on the first title line at 2.0x', (tester) async {
    final colors = resolveCoconutThemeExtension(variant: CoconutThemeVariant.light).colors;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
        child: _app(
          CoconutThemeVariant.light,
          SafetyStatusBanner(
            background: colors.dangerSurface,
            iconPath: 'assets/svg/common/state/triangle-warning.svg',
            iconColor: colors.danger,
            title: 'Title',
            body: 'Body',
          ),
        ),
      ),
    );
    final icon = tester.getRect(find.byType(SvgPicture).first);
    final title = tester.getRect(findText('Title'));
    expect((icon.center.dy - title.center.dy).abs(), lessThan(1.5));
  });
}
