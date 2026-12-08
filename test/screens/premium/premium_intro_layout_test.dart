import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/premium/premium_intro.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../safety/safety_test_harness.dart' show useLocale;

/// 앱의 실제 글꼴(Pretendard·SpaceGrotesk). 이 글꼴에 없는 글자(태국어·일본어)는 시험 글꼴의 네모 칸으로 그려져
/// 실제보다 넓다: 통과하면 실제 기기에서도 들어간다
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
  setUpAll(() => VisibilityDetectorController.instance.updateInterval = Duration.zero);
  tearDownAll(() => VisibilityDetectorController.instance.updateInterval = const Duration(milliseconds: 500));
  setUp(() => NetworkType.setNetworkType(NetworkType.regtest));

  for (final locale in AppLocale.values) {
    for (final (width, height, scale) in [(393.0, 852.0, 1.0), (320.0, 568.0, 2.0)]) {
      testWidgets('${locale.name} ${width.round()}×${height.round()} 글자 $scale: 넘침 없이 끝까지 스크롤되고 하단 묶음이 본문을 가리지 않는다', (
        tester,
      ) async {
        await tester.runAsync(_loadFonts);
        useLocale(locale);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, height);
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
              Provider<EntitlementService>.value(
                value: FakeEntitlementService(
                  products: [
                    _product(PremiumPeriod.yearly, 'US\$ 49,99'),
                    _product(PremiumPeriod.monthly, 'US\$ 4,99'),
                  ],
                ),
              ),
            ],
            child: MaterialApp(
              theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
              builder:
                  (context, child) => MediaQuery(
                    // 동작 줄이기: 모든 카드가 완성된 모습으로 배치된다(배치는 모션과 무관)
                    data: MediaQuery.of(
                      context,
                    ).copyWith(disableAnimations: true, textScaler: TextScaler.linear(scale)),
                    child: child!,
                  ),
              // report 경로: 그림 두 칸이 나란한 강조 카드(가장 좁은 그림 칸)까지 함께 본다
              home: const PremiumPaywallScreen(source: PaywallSource.report),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
        expect(position.maxScrollExtent, greaterThan(0));
        final bar = tester.getRect(find.byKey(const Key('premium-paywall-bottom')));
        // 하단 고정 묶음(플랜 줄·약관·복원·구독 버튼)은 화면 안에 다 들어오고, 본문이 보일 자리를 남긴다
        expect(bar.bottom, lessThanOrEqualTo(height));
        expect(tester.getRect(find.byKey(const Key('premium-paywall-subscribe'))).bottom, lessThanOrEqualTo(height));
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
        expect(tester.getRect(find.byKey(const Key('premium-paywall-notice'))).bottom, lessThanOrEqualTo(bar.top));
      });
    }
  }
}
