import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/premium/premium_intro.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/screens/premium/premium_subscriber_intro_screen.dart';
import 'package:coconut_wallet/screens/premium/premium_subscription_screen.dart';
import 'package:coconut_wallet/screens/premium/premium_welcome.dart';
import 'package:coconut_wallet/widgets/features/safety/care_plus_badge.dart';
import 'package:coconut_wallet/widgets/features/safety/care_plus_mark.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../../services/passphrase_hint/fake_passphrase_hint_api.dart';
import '../../fixtures/cjk_test_font.dart';
import '../../fixtures/thai_test_font.dart';
import '../safety/safety_test_harness.dart' show useLocale;

Future<void> _loadFonts() async {
  for (final (family, weights) in [
    ('Pretendard', ['Regular', 'Bold']),
    ('SpaceGrotesk', ['Light', 'Regular', 'Medium', 'Bold']),
  ]) {
    final loader = FontLoader(family);
    for (final weight in weights) {
      loader.addFont(rootBundle.load('assets/fonts/$family-$weight.ttf'));
    }
    await loader.load();
  }
}

PremiumProduct _product(PremiumPeriod period, String price) =>
    PremiumProduct(config: kAppStorePremiumProducts.firstWhere((c) => c.period == period), price: price);

void main() {
  setUpAll(() async {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    await _loadFonts();
    await loadCjkTestFont();
    await loadThaiTestFont();
  });
  tearDownAll(() => VisibilityDetectorController.instance.updateInterval = const Duration(milliseconds: 500));
  setUp(() => NetworkType.setNetworkType(NetworkType.regtest));

  for (final inactive in [false, true]) {
    testWidgets(inactive ? '비활성 상태에서 소개를 열어도 본문이 보인다' : '소개 전환 직후 150dp를 스크롤해도 남은 본문이 보인다', (tester) async {
      useLocale(AppLocale.ko);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 852);
      addTearDown(tester.view.reset);
      tester.binding.handleAppLifecycleStateChanged(inactive ? AppLifecycleState.inactive : AppLifecycleState.resumed);
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached));
      await tester.pumpWidget(
        Provider<EntitlementService>.value(
          value: FakeEntitlementService(initial: const PremiumState(PremiumStatus.active)),
          child: MaterialApp(
            theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
            home: Builder(
              builder:
                  (context) => TextButton(
                    onPressed: () => PremiumSubscriberIntroScreen.open(context, source: PaywallSource.subscription),
                    child: const Text('open'),
                  ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final hero = find.byType(PremiumIntroHero);
      final mark = tester.widget<CarePlusHeroMark>(find.byType(CarePlusHeroMark));
      final content = find.descendant(of: hero, matching: find.byType(PremiumRise));
      if (!inactive) {
        Scrollable.of(tester.element(hero)).position.jumpTo(150);
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
      }
      final rect = tester.getRect(content);
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(852));
      expect(tester.widget<Opacity>(find.descendant(of: content, matching: find.byType(Opacity))).opacity, 1);
      expect(mark.motion.value, 1);
      expect(mark.phase.value, 0);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final locale in AppLocale.values) {
    for (final (width, height, scale) in [(393.0, 852.0, 1.0), (320.0, 568.0, 2.0)]) {
      testWidgets('환영·구독 상태 ${locale.name} ${width.round()}×${height.round()} 글자 $scale', (tester) async {
        useLocale(locale);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, height);
        addTearDown(tester.view.reset);
        final theme = buildCoconutThemeData(variant: CoconutThemeVariant.light);
        for (final welcome in [true, false]) {
          await tester.pumpWidget(
            Provider<EntitlementService>.value(
              value: FakeEntitlementService(
                initial: const PremiumState(PremiumStatus.active, period: PremiumPeriod.yearly),
              ),
              child: MaterialApp(
                theme: theme.copyWith(
                  textTheme: theme.textTheme.apply(fontFamilyFallback: const [cjkTestFontFamily, thaiTestFontFamily]),
                ),
                builder:
                    (context, child) => MediaQuery(
                      data: MediaQuery.of(
                        context,
                      ).copyWith(disableAnimations: true, textScaler: TextScaler.linear(scale)),
                      child: child!,
                    ),
                home:
                    welcome
                        ? Scaffold(
                          body: PremiumWelcomePage(
                            featured: const [PremiumFeature.pdf],
                            fromReport: true,
                            onButton: () {},
                          ),
                        )
                        : const PremiumSubscriptionScreen(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final mark = welcome ? find.byType(CarePlusHeroMark) : find.byType(CarePlusBadge);
          if (!welcome) expect(tester.getSize(mark).height, scale == 1 ? 26 : 45);
          expect(tester.getRect(mark).left, greaterThanOrEqualTo(0));
          expect(tester.getRect(mark).right, lessThanOrEqualTo(width));
          for (final node in tester.renderObjectList<RenderParagraph>(
            find.descendant(of: mark, matching: find.byType(RichText)),
          )) {
            expect(node.didExceedMaxLines, isFalse, reason: node.text.toPlainText());
          }
          expect(tester.takeException(), isNull);
        }
      });
      for (final subscribed in [false, true]) {
        testWidgets(
          '${subscribed ? '구독' : '무료'} ${locale.name} ${width.round()}×${height.round()} 글자 $scale: 넘침 없이 끝까지 스크롤되고 하단 묶음이 본문을 가리지 않는다',
          (tester) async {
            final theme = buildCoconutThemeData(variant: CoconutThemeVariant.dark);
            useLocale(locale);
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = Size(width, height);
            addTearDown(tester.view.reset);

            await tester.pumpWidget(
              MultiProvider(
                providers: [
                  Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
                  // 힌트 서비스가 있는 앱: 아이콘과 카드가 가장 많은 경우를 본다
                  Provider<PassphraseHintService?>.value(
                    value: PassphraseHintService(
                      api: FakePassphraseHintApi(),
                      storage: SecureStorageRepository.withStorage(MemorySecureStorage()),
                    ),
                  ),
                  Provider<EntitlementService>.value(
                    value: FakeEntitlementService(
                      initial: PremiumState(subscribed ? PremiumStatus.active : PremiumStatus.none),
                      products: [
                        _product(PremiumPeriod.yearly, 'US\$ 49,99'),
                        _product(PremiumPeriod.monthly, 'US\$ 4,99'),
                      ],
                    ),
                  ),
                ],
                child: MaterialApp(
                  theme: theme.copyWith(
                    textTheme: theme.textTheme.apply(fontFamilyFallback: const [cjkTestFontFamily, thaiTestFontFamily]),
                  ),
                  builder:
                      (context, child) => MediaQuery(
                        // 동작 줄이기: 모든 카드가 완성된 모습으로 배치된다(배치는 모션과 무관)
                        data: MediaQuery.of(
                          context,
                        ).copyWith(disableAnimations: true, textScaler: TextScaler.linear(scale)),
                        child: child!,
                      ),
                  // report 경로: 그림 두 칸이 나란한 강조 카드(가장 좁은 그림 칸)까지 함께 본다
                  home: Builder(
                    builder:
                        (context) => Scaffold(
                          body: TextButton(
                            onPressed:
                                () =>
                                    subscribed
                                        ? PremiumSubscriberIntroScreen.open(context, source: PaywallSource.report)
                                        : PremiumPaywallScreen.open(context, source: PaywallSource.report),
                            child: const Text('open'),
                          ),
                        ),
                  ),
                ),
              ),
            );
            await tester.tap(find.text('open'));
            await tester.pumpAndSettle();
            expect(tester.widget<AppBar>(find.byType(AppBar)).toolbarHeight, 60);
            final headline = find.descendant(
              of: find.byType(PremiumIntroHero),
              matching: find.byWidgetPredicate(
                (w) => w is Text && w.data?.replaceAll('\u2060', '') == t.premium.intro.headline,
              ),
            );
            final style = (tester.renderObject<RenderParagraph>(headline).text as TextSpan).style!;
            if (locale == AppLocale.ja && hasCjkTestFont) expect(await glyphsDiffer(tester, style, '言', '語'), isTrue);
            if (locale == AppLocale.th && hasThaiTestFont) expectThaiFont(style);

            final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
            expect(position.maxScrollExtent, greaterThan(0));
            final bar = find.byKey(const Key('premium-paywall-bottom'));
            if (subscribed) {
              expect(bar, findsNothing);
            } else {
              // 하단 고정 묶음(플랜 줄·약관·복원·구독 버튼)은 화면 안에 다 들어오고, 본문이 보일 자리를 남긴다
              expect(tester.getRect(bar).bottom, lessThanOrEqualTo(height));
              expect(
                tester.getRect(find.byKey(const Key('premium-paywall-subscribe'))).bottom,
                lessThanOrEqualTo(height),
              );
            }
            expect(position.viewportDimension, greaterThan(160));

            // 위에서 아래까지 넘기며 그린다(넘침은 그릴 때 오류로 드러나 시험이 실패한다)
            for (var offset = 0.0; offset < position.maxScrollExtent; offset += position.viewportDimension * .8) {
              position.jumpTo(offset);
              await tester.pump();
            }
            position.jumpTo(position.maxScrollExtent);
            await tester.pump();

            // 카드는 화면 폭 안에 있고, 본문 끝(스토어 고지)이 하단 묶음 위로 다 올라온다
            for (final card in tester.widgetList<PremiumFeatureCard>(find.byType(PremiumFeatureCard))) {
              final rect = tester.getRect(find.byWidget(card));
              expect(rect.left, greaterThanOrEqualTo(0));
              expect(rect.right, lessThanOrEqualTo(width));
            }
            if (subscribed) {
              expect(tester.getRect(find.byType(PremiumFeatureCard).last).bottom, lessThanOrEqualTo(height));
            } else {
              expect(
                tester.getRect(find.byKey(const Key('premium-paywall-notice'))).bottom,
                lessThanOrEqualTo(tester.getRect(bar).top),
              );
            }
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
}
