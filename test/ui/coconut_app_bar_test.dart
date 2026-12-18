import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/widgets/common/buttons/coconut_icon_button.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('fitted app bar titles', () {
    setUpAll(() async {
      for (final family in ['Pretendard', 'SpaceGrotesk']) {
        await (FontLoader(family)..addFont(rootBundle.load('assets/fonts/$family-Regular.ttf'))).load();
      }
    });
    for (final scale in [1.0, 2.0]) {
      testWidgets('pressable app bar uses the same size floor at ${scale}x', (tester) async {
        const title = '우리가족의장기저축용비트코인보관전용지갑';
        tester.view
          ..physicalSize = const Size(320, 568)
          ..devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        var taps = 0;
        await _openAppBar(
          tester,
          variant: CoconutThemeVariant.dark,
          isBottom: false,
          onBackPressed: () {},
          title: title,
          onTitlePressed: () => taps++,
        );
        final finder = find.text(title);
        final p = tester.renderObject<RenderParagraph>(finder);
        expect(p.didExceedMaxLines, isTrue);
        final transformScale = (p.localToGlobal(const Offset(1, 0)) - p.localToGlobal(Offset.zero)).distance;
        expect(p.textScaler.scale(16) * transformScale, greaterThanOrEqualTo(15.99));
        expect(tester.getSemantics(finder).label, contains(title));
        await tester.tap(finder);
        expect(taps, 1);
      });
    }
    for (final locale in [AppLocale.es, AppLocale.id, AppLocale.en]) {
      for (final (size, scale) in [(const Size(320, 568), 2.0), (const Size(390, 844), 1.0)]) {
        for (final withNext in [false, true]) {
          testWidgets('${locale.name} ${size.width}-$scale next=$withNext: title fits down to its base size', (
            tester,
          ) async {
            final translations = locale.translations;
            final title = locale == AppLocale.en ? translations.send_confirm_screen.title : translations.app_settings;
            tester.view
              ..physicalSize = size
              ..devicePixelRatio = 1;
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.view.reset);
            addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
            await _openAppBar(
              tester,
              title: title,
              variant: CoconutThemeVariant.dark,
              isBottom: false,
              onBackPressed: () {},
              withNext: withNext,
            );
            final paragraph = tester.renderObject<RenderParagraph>(find.text(title));
            final boxes = paragraph.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: title.length));
            final appBar = tester.widget<AppBar>(find.byType(AppBar));
            final titleSlot = tester.getRect(find.byWidget(appBar.title!));
            for (final box in boxes) {
              final painted = MatrixUtils.transformRect(paragraph.getTransformTo(null), box.toRect());
              expect(painted.left, greaterThanOrEqualTo(titleSlot.left - .5));
              expect(painted.right, lessThanOrEqualTo(titleSlot.right + .5));
            }
            final font = (paragraph.text as TextSpan).style!.fontSize!;
            final transformScale =
                (paragraph.localToGlobal(const Offset(1, 0)) - paragraph.localToGlobal(Offset.zero)).distance;
            expect(paragraph.textScaler.scale(font) * transformScale, greaterThanOrEqualTo(font - .01));
            // The next action and its title padding leave less space than the 18dp base title on a 320dp screen.
            final shouldEllipsize = withNext && size.width == 320;
            expect(paragraph.didExceedMaxLines, shouldEllipsize, reason: title);
            expect(tester.getSemantics(find.text(title)).label, contains(title));
            expect(boxes.map((b) => b.top).toSet(), hasLength(1));
            expect(tester.takeException(), isNull);
          });
        }
      }
    }
  });

  for (final variant in [CoconutThemeVariant.dark, CoconutThemeVariant.light]) {
    for (final withNext in [false, true]) {
      testWidgets('${variant.name} ${withNext ? 'buildWithNext' : 'build'} sheet close layout and hit area', (
        tester,
      ) async {
        var presses = 0;
        await _openAppBar(tester, variant: variant, withNext: withNext, isBottom: true, onBackPressed: () => presses++);

        final action = find.byType(CoconutAppBarActionButton).hitTestable().first;
        final icon = find.descendant(of: action, matching: find.byType(SvgPicture));
        final sheetRect = tester.getRect(find.byKey(const ValueKey('sheet')));
        final actionRect = tester.getRect(action);
        final iconRect = tester.getRect(icon);
        expect(actionRect.size, const Size(48, 48));
        expect(iconRect.size, const Size(24, 24));
        expect(actionRect.center - sheetRect.topLeft, const Offset(24, 50));
        expect(iconRect.center, actionRect.center);
        expect(tester.widget<AppBar>(find.byType(AppBar)).toolbarHeight, 60);
        expect(
          tester.widget<SvgPicture>(icon).colorFilter,
          ColorFilter.mode(resolveCoconutThemeExtension(variant: variant).colors.primaryText, BlendMode.srcIn),
        );

        // Exercise the touch target outside the visible 24dp glyph.
        await tester.tapAt(actionRect.topLeft + const Offset(2, 20));
        await tester.pump();
        expect(presses, 1);
        expect(tester.takeException(), isNull);
      });
    }

    for (final isBottom in [false, true]) {
      testWidgets('${variant.name} ${isBottom ? 'sheet' : 'page'} back arrow keeps its original position', (
        tester,
      ) async {
        var presses = 0;
        await _openAppBar(
          tester,
          variant: variant,
          isBottom: isBottom,
          isBackButton: true,
          onBackPressed: () => presses++,
        );
        final action = find.byType(CoconutAppBarActionButton).hitTestable().first;
        final actionRect = tester.getRect(action);
        final toolbarRect = tester.getRect(find.byType(AppBar));
        expect(actionRect.size, const Size(48, 48));
        expect(actionRect.center.dx - toolbarRect.left, 24);
        expect(tester.widget<AppBar>(find.byType(AppBar)).toolbarHeight, isBottom ? 60 : 56);
        await tester.tap(action);
        await tester.pump();
        expect(presses, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
}

Future<void> _openAppBar(
  WidgetTester tester, {
  required CoconutThemeVariant variant,
  required bool isBottom,
  required VoidCallback onBackPressed,
  String title = 'Title',
  bool withNext = false,
  VoidCallback? onTitlePressed,
  bool isBackButton = false,
}) async {
  AppBar appBar(BuildContext context) =>
      withNext
          ? CoconutAppBar.buildWithNext(
            context: context,
            title: title,
            isBottom: isBottom,
            nextButtonTitle: 'Next',
            onNextPressed: () {},
            onBackPressed: onBackPressed,
          )
          : CoconutAppBar.build(
            context: context,
            title: title,
            isBottom: isBottom,
            onTitlePressed: onTitlePressed,
            isBackButton: isBackButton,
            onBackPressed: onBackPressed,
          );

  await tester.pumpWidget(
    MaterialApp(
      theme: buildCoconutThemeData(variant: variant),
      home: Builder(
        builder:
            (context) => Scaffold(
              body: TextButton(
                onPressed: () {
                  if (isBottom) {
                    showModalBottomSheet<void>(
                      context: context,
                      builder:
                          (sheetContext) => SizedBox(
                            key: const ValueKey('sheet'),
                            height: 240,
                            child: Column(
                              children: [
                                const SizedBox(height: 20),
                                appBar(sheetContext),
                                const Expanded(child: SizedBox.shrink()),
                              ],
                            ),
                          ),
                    );
                  } else {
                    Navigator.of(
                      context,
                    ).push<void>(MaterialPageRoute(builder: (pageContext) => Scaffold(appBar: appBar(pageContext))));
                  }
                },
                child: const Text('Open'),
              ),
            ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}
