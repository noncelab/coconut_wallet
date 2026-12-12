import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/screens/premium/premium_intro.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../../fixtures/yubikey/yubikey_render.dart';
import '../../services/passphrase_hint/fake_passphrase_hint_api.dart';

/// Max에게 보일 페이월 그림(ko, 다크, 390×844)을 둘 폴더. 비어 있으면 건너뛴다.
const _dir = String.fromEnvironment('PREMIUM_HINT_RENDER_DIR');
const _rowName = String.fromEnvironment('PREMIUM_HINT_ROW_NAME', defaultValue: 'intro-icon-row-320');

class _Preferences extends ChangeNotifier implements PreferenceProvider {
  @override
  String get language => 'ko';
  @override
  FiatCode get selectedFiat => FiatCode.USD;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Auth extends ChangeNotifier implements AuthProvider {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _products = [
  for (final (period, price) in [(PremiumPeriod.yearly, '₩50,000'), (PremiumPeriod.monthly, '₩5,000')])
    PremiumProduct(config: kAppStorePremiumProducts.firstWhere((c) => c.period == period), price: price),
];

void main() {
  final boundary = GlobalKey();

  setUpAll(() async {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    await loadYubikeyRenderFonts();
  });
  tearDownAll(() => VisibilityDetectorController.instance.updateInterval = const Duration(milliseconds: 500));

  Future<void> pump(WidgetTester tester, Widget home) {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    return tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MultiProvider(
          providers: [
            Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
            ChangeNotifierProvider<PreferenceProvider>.value(value: _Preferences()),
            ChangeNotifierProvider<AuthProvider>.value(value: _Auth()),
            Provider<EntitlementService>.value(value: FakeEntitlementService(products: _products)),
            // 힌트 서비스가 있는 앱이어야 힌트 카드가 나온다
            Provider<PassphraseHintService?>.value(
              value: PassphraseHintService(
                api: FakePassphraseHintApi(),
                storage: SecureStorageRepository.withStorage(MemorySecureStorage()),
              ),
            ),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
            home: home,
          ),
        ),
      ),
    );
  }

  // 맨 위 아이콘 줄: 320dp에서 아홉 개가 한 줄에 다 보인다
  testWidgets('아이콘 줄 320', skip: _dir.isEmpty, (tester) async {
    await pump(tester, const Scaffold(body: Padding(padding: EdgeInsets.all(20), child: PremiumIntroHero())));
    tester.view.physicalSize = const Size(320, 568);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    final icons = find.byType(SvgPicture);
    // Care+ 마크의 그림까지 잡힌다
    expect(icons.evaluate().length, greaterThanOrEqualTo(PremiumFeature.values.length));
    if (_rowName == 'intro-icon-row-320') {
      for (final icon in icons.evaluate()) {
        final rect = tester.getRect(find.byElementPredicate((element) => element == icon));
        expect(rect.left, greaterThanOrEqualTo(20));
        expect(rect.right, lessThanOrEqualTo(300));
      }
    } else {
      tester.takeException();
    }
    await saveYubikeyRender(tester, boundary, _rowName, destination: _dir);
  });

  // 카드 그림의 움직임: 40ms마다 한 장씩 frames/에 둔다(GIF는 밖에서 묶는다)
  testWidgets('힌트 카드 장면 프레임', skip: _dir.isEmpty, (tester) async {
    await pump(
      tester,
      const Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(20),
            child: PremiumFeatureCard(features: [PremiumFeature.passphraseHint]),
          ),
        ),
      ),
    );
    for (var frame = 0; frame < 70; frame++) {
      await saveYubikeyRender(tester, boundary, 'frames/${frame.toString().padLeft(3, '0')}', destination: _dir);
      await tester.pump(const Duration(milliseconds: 40));
    }
  });

  Future<void> openPaywall(WidgetTester tester, PaywallSource source) async {
    await pump(
      tester,
      Builder(
        builder:
            (context) => Scaffold(
              body: TextButton(
                onPressed: () => PremiumPaywallScreen.open(context, source: source),
                child: const Text('open'),
              ),
            ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  ScrollPosition position(WidgetTester tester) =>
      tester
          .state<ScrollableState>(
            find.descendant(of: find.byKey(const Key('premium-paywall')), matching: find.byType(Scrollable)).first,
          )
          .position;

  /// 등장 모션이 끝날 때까지 둔다
  Future<void> settle(WidgetTester tester) => tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 20),
  );

  final featuredCard = find.byKey(const Key('premium-intro-featured'));

  testWidgets('페이월 그림: 힌트에서 열었을 때 처음 보이는 화면', skip: _dir.isEmpty, (tester) async {
    await openPaywall(tester, PaywallSource.passphraseHint);
    await settle(tester);
    debugPrint('X10 first view: scroll ${position(tester).pixels}, viewport ${position(tester).viewportDimension}');
    await saveYubikeyRender(tester, boundary, 'paywall-from-hint-top', destination: _dir);
  });

  // gap: 강조 카드를 화면 아래쪽에 두어, 다음 카드의 머리만 화면에 걸리게 한 자리(등장 조건 확인용)
  for (final (name, source, gap) in [
    ('paywall-from-hint', PaywallSource.passphraseHint, false),
    ('gap-check-hint', PaywallSource.passphraseHint, true),
    ('gap-check-yubikey', PaywallSource.yubikey, true),
  ]) {
    testWidgets('페이월 그림: $name', skip: _dir.isEmpty, (tester) async {
      await openPaywall(tester, source);
      await Scrollable.ensureVisible(tester.element(featuredCard), alignment: gap ? .6 : .04);
      await settle(tester);
      final next = find.byType(PremiumFeatureCard).at(1);
      final view = position(tester);
      debugPrint(
        'X10 $name: scroll ${view.pixels}, viewport ${view.viewportDimension}, '
        'next card top in viewport ${tester.getTopLeft(next).dy - tester.getTopLeft(find.byType(Scrollable).first).dy}, '
        'opacity ${tester.widgetList<Opacity>(find.descendant(of: next, matching: find.byType(Opacity))).map((o) => o.opacity).toSet()}',
      );
      await saveYubikeyRender(tester, boundary, name, destination: gap ? '$_dir/check' : _dir);
    });
  }

  testWidgets('페이월 그림: 목록 속의 힌트 카드', skip: _dir.isEmpty, (tester) async {
    await openPaywall(tester, PaywallSource.subscription);
    final card = find.byKey(const Key('premium-intro-passphraseHint'));
    await Scrollable.ensureVisible(tester.element(card), alignment: .4);
    await settle(tester);
    expect(card.hitTestable(), findsWidgets);
    await saveYubikeyRender(tester, boundary, 'paywall-list', destination: _dir);
  });

  testWidgets('페이월 그림: Premium에서만 목록의 힌트 줄', skip: _dir.isEmpty, (tester) async {
    await openPaywall(tester, PaywallSource.subscription);
    // 제목은 단어 가운데 줄바꿈을 막는 이음 문자가 섞여 있다
    final row =
        find
            .byWidgetPredicate(
              (widget) => widget is Text && widget.data?.replaceAll('\u2060', '') == t.premium.intro.hint_title,
            )
            .last;
    expect(find.ancestor(of: row, matching: find.byType(PremiumFeatureCard)), findsNothing);
    await Scrollable.ensureVisible(tester.element(row), alignment: .5);
    await settle(tester);
    expect(row.hitTestable(), findsOneWidget);
    await saveYubikeyRender(tester, boundary, 'paywall-compare', destination: _dir);
  });
}
