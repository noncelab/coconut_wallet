import 'package:coconut_design_system/coconut_design_system.dart' show CoconutTypography;
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/widgets/features/safety/care_plus_badge.dart';
import 'package:coconut_wallet/widgets/features/safety/care_plus_coconut.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:provider/provider.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:coconut_wallet/widgets/features/safety/wallet_health_cards.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visibility_detector/visibility_detector.dart';

/// POLISH §2.3 공용 Premium 부품: 홀로그램 마크·링, premiumSurfaceGradient 바탕
Widget _app(CoconutThemeVariant variant, Widget child) =>
    MaterialApp(theme: buildCoconutThemeData(variant: variant), home: Scaffold(body: Center(child: child)));

double _contrast(Color a, Color b) {
  final x = a.computeLuminance() + .05;
  final y = b.computeLuminance() + .05;
  return x > y ? x / y : y / x;
}

BoxDecoration _box(WidgetTester tester, Finder finder) =>
    tester.widget<DecoratedBox>(finder).decoration as BoxDecoration;

void main() {
  setUpAll(() => VisibilityDetectorController.instance.updateInterval = Duration.zero);
  tearDownAll(() => VisibilityDetectorController.instance.updateInterval = const Duration(milliseconds: 500));

  for (final critical in [false, true]) {
    testWidgets('free wallet health card critical=$critical shows a moving sheen and remains tappable', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _app(
          CoconutThemeVariant.light,
          SizedBox(width: 320, child: WalletHealthPremiumCard(critical: critical, onTap: () => taps++)),
        ),
      );
      await tester.pump();
      final effect = find.descendant(of: find.byType(VisibilityDetector), matching: find.byType(DecoratedBox));
      expect(effect, findsOneWidget);
      final start = (_box(tester, effect).gradient! as LinearGradient).begin;
      await tester.pump(const Duration(milliseconds: 800));
      expect((_box(tester, effect).gradient! as LinearGradient).begin, isNot(start));
      await tester.tap(find.byType(ShrinkAnimationButton));
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(tester.binding.transientCallbackCount, 0);
    });
  }

  for (final critical in [true, false]) {
    testWidgets('wallet health card critical=$critical remains static for reduced motion', (tester) async {
      await tester.pumpWidget(
        _app(
          CoconutThemeVariant.light,
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: SizedBox(width: 320, child: WalletHealthPremiumCard(critical: critical, onTap: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(VisibilityDetector), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
    });
  }

  testWidgets('Premium sheen waits for visibility, permits taps, pauses offscreen and finishes once', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var taps = 0;
    await tester.pumpWidget(
      _app(
        CoconutThemeVariant.light,
        SingleChildScrollView(
          controller: scroll,
          child: Column(
            children: [
              const SizedBox(height: 1000),
              PremiumSurface(
                radius: 20,
                ringWidth: 1,
                animate: true,
                onPressed: () => taps++,
                child: const SizedBox(width: 300, height: 100, child: Center(child: Text('Premium'))),
              ),
              const SizedBox(height: 700),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    scroll.jumpTo(900);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await tester.tap(find.text('Premium'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(taps, 1);

    scroll.jumpTo(0);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.transientCallbackCount, 0);
    scroll.jumpTo(900);
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
    scroll.jumpTo(0);
    await tester.pump();
    scroll.jumpTo(900);
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
  });

  test('safetyKoText keeps Korean words whole and leaves other locales alone', () {
    addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
    LocaleSettings.setLocaleSync(AppLocale.ko);
    expect(safetyKoText('다시 계산해 둬요'), '다\u2060시 계\u2060산\u2060해 둬\u2060요');
    // 두 번 감싸도 한 번과 같다(스스로 감싸는 공용 행·배너에 감싼 글을 넘겨도 이음 문자가 겹치지 않는다)
    expect(safetyKoText(safetyKoText('다시 계산해 둬요')), safetyKoText('다시 계산해 둬요'));
    LocaleSettings.setLocaleSync(AppLocale.en);
    expect(safetyKoText('Check again'), 'Check again');
  });

  for (final variant in CoconutThemeVariant.values) {
    final colors = resolveCoconutThemeExtension(variant: variant).colors;

    group(variant.name, () {
      testWidgets('sheen keeps text readable over every premium background stop', (tester) async {
        await tester.pumpWidget(
          _app(
            variant,
            const PremiumSurface(
              radius: 20,
              ringWidth: 1,
              animate: true,
              child: SizedBox(width: 300, height: 100, child: Text('Premium')),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 800));
        final sheen = tester.widget<DecoratedBox>(
          find.descendant(of: find.byType(VisibilityDetector), matching: find.byType(DecoratedBox)),
        );
        final gradient = (sheen.decoration as BoxDecoration).gradient! as LinearGradient;
        for (final background in (colors.premiumSurfaceGradient as LinearGradient).colors) {
          for (final highlight in gradient.colors) {
            final blended = Color.alphaBlend(highlight, background);
            for (final text in [
              colors.primaryText,
              colors.secondaryTextStrong,
              colors.premiumText,
              colors.warningText,
            ]) {
              expect(
                _contrast(text, blended),
                greaterThanOrEqualTo(4.5),
                reason: '${variant.name}: $text on $background with $highlight',
              );
            }
          }
        }
        await tester.pumpAndSettle();
      });

      testWidgets('구독 마크는 망과 관계없이 원본 코코넛에 홀로그램을 입힌다', (tester) async {
        await tester.pumpWidget(_app(variant, const PremiumMark()));
        expect(tester.widget<ShaderMask>(find.byType(ShaderMask)).blendMode, BlendMode.srcIn);
        final svg = tester.widget<SvgPicture>(find.byType(SvgPicture));
        expect((svg.bytesLoader as SvgAssetLoader).assetName, AppIconPath.coconutMainnet);
        expect(svg.excludeFromSemantics, isTrue);
        expect(tester.getSize(find.byType(CarePlusCoconut)), const Size.square(20));
      });

      testWidgets('PremiumSurface draws the logo-gradient ring around the premium fill', (tester) async {
        await tester.pumpWidget(_app(variant, const PremiumSurface(radius: 24, ringWidth: 1, child: Text('x'))));
        final ring = tester.widget<Container>(
          find.descendant(of: find.byType(PremiumSurface), matching: find.byType(Container)).first,
        );
        final ringBox = ring.decoration! as BoxDecoration;
        expect(ringBox.gradient, colors.mainnetLogoGradient);
        expect(ringBox.borderRadius, BorderRadius.circular(24));
        expect(ring.padding, const EdgeInsets.all(1));
        final fill = _box(
          tester,
          find.descendant(of: find.byType(PremiumSurface), matching: find.byType(DecoratedBox)).last,
        );
        expect(fill.gradient, colors.premiumSurfaceGradient);
        expect(fill.borderRadius, BorderRadius.circular(23));
      });

      testWidgets('a pressable PremiumSurface is one button with the ring width it was given', (tester) async {
        final handle = tester.ensureSemantics();
        var taps = 0;
        await tester.pumpWidget(
          _app(
            variant,
            PremiumSurface(
              radius: 20,
              ringWidth: 1,
              onPressed: () => taps++,
              child: const Column(mainAxisSize: MainAxisSize.min, children: [Text('Title'), Text('Body')]),
            ),
          ),
        );
        final button = tester.widget<ShrinkAnimationButton>(find.byType(ShrinkAnimationButton));
        // ShrinkAnimationButton defaults to a 2.0 border: the ring must be what we asked for
        expect(button.borderWidth, 1);
        expect(button.borderGradient, colors.mainnetLogoGradient);
        expect(button.borderRadius, 20);
        final node = tester.getSemantics(find.text('Title'));
        expect(node.getSemanticsData().flagsCollection.isButton, isTrue);
        expect(node.label, contains('Body'));

        await tester.tap(find.text('Body'));
        await tester.pumpAndSettle();
        expect(taps, 1);
        handle.dispose();
      });

      for (final active in [false, true]) {
        for (final scale in [1.0, 2.0]) {
          testWidgets('배지 활성 $active 글자 $scale 테두리, 글줄과 아이콘의 세로 중심', (tester) async {
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
            await tester.pumpWidget(
              Provider<EntitlementService>.value(
                value: FakeEntitlementService(),
                child: _app(
                  variant,
                  active
                      ? const CarePlusBadge(active: true)
                      : PremiumChip.builder((badge) => badge ?? const SizedBox.shrink()),
                ),
              ),
            );
            final badge = find.byType(CarePlusBadge);
            final icon = find.descendant(of: badge, matching: find.byType(CarePlusCoconut));
            final label = find.descendant(of: badge, matching: find.byType(CarePlusLabel));
            expect(tester.getSize(badge).height, scale == 1 ? 26 : 45);
            expect(tester.getSize(icon).width, scale == 1 ? 20 : 28);
            expect(tester.getCenter(icon).dy, tester.getCenter(label).dy);
            expect(tester.widget<CarePlusCoconut>(icon).glow, active);
            final text = tester.widget<Text>(find.descendant(of: label, matching: find.byType(Text)));
            expect(text.style!.fontSize, CoconutTypography.body2_14_Bold.fontSize);
            expect(text.style!.fontWeight, CoconutTypography.body2_14_Bold.fontWeight);
            expect(text.style!.color, colors.primaryText);
            expect(
              find.bySemanticsLabel(active ? t.premium.subscription.active_title : t.premium.name),
              findsOneWidget,
            );
            expect(tester.widget<CarePlusBadge>(badge).sheen, isNull);
          });
        }
      }

      testWidgets('비상 이동 머리말은 72px 정지 코코넛이다', (tester) async {
        await tester.pumpWidget(_app(variant, const PremiumHero()));
        expect(tester.getSize(find.byType(PremiumHero)), const Size.square(72));
        expect(tester.widget<CarePlusCoconut>(find.byType(CarePlusCoconut)).phase.value, 0);
      });

      testWidgets('PremiumActionCard: no ring, primaryText title, readable body and a visible button', (tester) async {
        var taps = 0;
        await tester.pumpWidget(
          Provider<EntitlementService>.value(
            value: FakeEntitlementService(),
            child: _app(
              variant,
              PremiumActionCard(title: 'Title', body: 'Body', button: 'Go', onPressed: () => taps++),
            ),
          ),
        );
        final gradient = colors.premiumSurfaceGradient as LinearGradient;
        final card = tester.widget<Container>(
          find.descendant(of: find.byType(PremiumActionCard), matching: find.byType(Container)).first,
        );
        final box = card.decoration! as BoxDecoration;
        expect(box.gradient, gradient);
        expect(box.border, isNull);
        expect(
          find.descendant(of: find.byType(PremiumActionCard), matching: find.byType(PremiumSurface)),
          findsNothing,
        );
        expect(tester.widget<PremiumMark>(find.byType(PremiumMark)).size, 20);
        expect(tester.widget<Text>(find.text('Title')).style!.color, colors.primaryText);
        expect(tester.widget<Text>(find.text('Body')).style!.color, colors.secondaryTextStrong);
        expect(tester.widget<Text>(find.text('Go')).style!.color, colors.premiumText);
        final button = tester.widget<ShrinkAnimationButton>(find.byType(ShrinkAnimationButton));
        expect(button.defaultColor, colors.background);
        // The button must stand off the gradient (homeSurface vanished at 1.00–1.07)
        for (final stop in gradient.colors) {
          expect(_contrast(colors.background, stop), greaterThan(1.1), reason: '$stop');
        }
        for (final stop in gradient.colors) {
          expect(_contrast(colors.premiumText, Color.alphaBlend(colors.background, stop)), greaterThanOrEqualTo(4.5));
        }

        await tester.tap(find.text('Go'));
        await tester.pumpAndSettle();
        expect(taps, 1);
      });
    });
  }
}
