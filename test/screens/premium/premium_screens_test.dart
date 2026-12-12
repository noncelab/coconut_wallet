import 'package:coconut_wallet/widgets/features/safety/care_plus_badge.dart';
import 'package:coconut_wallet/widgets/features/safety/care_plus_coconut.dart';
import 'package:coconut_wallet/widgets/features/safety/care_plus_mark.dart';
import 'dart:async';
import 'dart:convert' show latin1;
import 'dart:math' show min;

import 'package:coconut_design_system/coconut_design_system.dart' show CoconutSwitch;
import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/screens/premium/premium_intro.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/screens/premium/premium_subscriber_intro_screen.dart';
import 'package:coconut_wallet/screens/premium/premium_subscription_screen.dart';
import 'package:coconut_wallet/screens/settings/app_settings/app_settings_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart' show InlineActionButton;
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/single_button.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:flutter/cupertino.dart' show CupertinoApp;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader, PlatformException, rootBundle;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../analytics/screen_view_recorder.dart';
import '../../fixtures/cjk_test_font.dart';
import '../../fixtures/m14_entitlement.dart';
import '../../fixtures/thai_test_font.dart';
import '../../services/passphrase_hint/fake_passphrase_hint_api.dart';
import '../safety/safety_test_harness.dart' show useLocale, usePhoneSize;
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';
import 'package:visibility_detector/visibility_detector.dart';

class _Preferences extends ChangeNotifier implements PreferenceProvider {
  @override
  BitcoinUnit get currentUnit => BitcoinUnit.btc;
  @override
  TransactionFeeLevel get defaultFeeLevel => TransactionFeeLevel.halfhour;
  @override
  FiatCode get selectedFiat => FiatCode.USD;
  @override
  String get language => 'ko';
  @override
  NumberFormatPreset get numberFormatPreset => NumberFormatPreset.dotDecimal;
  @override
  bool get isManualUtxoSelectionMode => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Auth extends ChangeNotifier implements AuthProvider {
  @override
  bool get isSetPin => false;
  @override
  bool get canCheckBiometrics => false;
  @override
  bool get isSetBiometrics => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PremiumProduct _product(PremiumPeriod period, String price, {int? trialDays, double? rawPrice, String? currencyCode}) =>
    PremiumProduct(
      config: kAppStorePremiumProducts.firstWhere((c) => c.period == period),
      price: price,
      freeTrialDays: trialDays,
      rawPrice: rawPrice,
      currencyCode: currencyCode,
    );

final _products = [_product(PremiumPeriod.yearly, '₩39,000'), _product(PremiumPeriod.monthly, 'US\$ 4,99')];

/// 상품 불러오기·복원이 [gate]가 열릴 때까지 기다리는 스토어
class _SlowPremium extends FakeEntitlementService {
  _SlowPremium({super.products, super.initial});

  final gate = Completer<void>();
  int productLoads = 0;

  @override
  Future<List<PremiumProduct>> loadProducts() async {
    productLoads++;
    await gate.future;
    return super.loadProducts();
  }

  @override
  Future<void> restore() async {
    await gate.future;
    return super.restore();
  }
}

/// 복원이 App Store 맞추기 실패로 끝나는 서비스(실제 서비스는 sync 실패 + 사용 중 구독 없음이면 그 오류를 던진다, M09)
class _RestoreFails extends FakeEntitlementService {
  _RestoreFails({super.products, super.initial});

  @override
  Future<void> restore() async {
    restoreCount++;
    throw PlatformException(code: 'storekit2_failed_to_sync_to_app_store');
  }
}

/// 스토어 구독 관리를 열지 못하는 서비스
class _ManageFails extends FakeEntitlementService {
  _ManageFails() : super(initial: const PremiumState(PremiumStatus.active));

  @override
  Future<void> openManageSubscriptions() async => throw StateError('subscription management did not open');
}

/// 구매가 뜻밖에 예외로 끝나는 서비스
class _ThrowingPremium extends FakeEntitlementService {
  _ThrowingPremium({super.products});

  int purchases = 0;

  @override
  Future<PurchaseOutcome> purchase(PremiumProduct product) async {
    purchases++;
    throw StateError('store');
  }
}

void main() {
  setUpAll(() => VisibilityDetectorController.instance.updateInterval = Duration.zero);
  tearDownAll(() => VisibilityDetectorController.instance.updateInterval = const Duration(milliseconds: 500));
  // 힌트 서버 주소가 있는 앱(서비스 있음)이 기본이다. false면 주소가 없는 앱
  var hintService = true;
  setUp(() {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    NetworkType.setNetworkType(NetworkType.regtest);
    hintService = true;
  });

  Widget withServices(EntitlementService? premium, Widget child, {ScreenViewRecorder? recorder}) => MultiProvider(
    providers: [
      if (recorder != null)
        Provider<AnalyticsService>.value(value: recorder)
      else
        Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
      ChangeNotifierProvider<PreferenceProvider>.value(value: _Preferences()),
      ChangeNotifierProvider<AuthProvider>.value(value: _Auth()),
      if (premium != null) Provider<EntitlementService>.value(value: premium),
      Provider<PassphraseHintService?>.value(
        value:
            hintService
                ? PassphraseHintService(
                  api: FakePassphraseHintApi(),
                  storage: SecureStorageRepository.withStorage(MemorySecureStorage()),
                )
                : null,
      ),
    ],
    child: child,
  );

  Widget app(
    EntitlementService? premium,
    Widget home, {
    bool reduceMotion = false,
    double textScale = 1,
    ThemeData? theme,
    ScreenViewRecorder? recorder,
  }) => withServices(
    premium,
    recorder: recorder,
    MaterialApp(
      theme: theme ?? buildCoconutThemeData(variant: CoconutThemeVariant.light),
      navigatorObservers: [if (recorder != null) recorder.observer],
      builder:
          (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: reduceMotion, textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
      home: home,
    ),
  );

  /// 런처 버튼으로 [open]을 불러 돌려준 값을 받는다
  Future<ValueNotifier<bool?>> pumpPaywall(
    WidgetTester tester,
    FakeEntitlementService premium, {
    bool reduceMotion = false,
    double textScale = 1,
    PaywallSource source = PaywallSource.subscription,
    ScreenViewRecorder? recorder,
    bool settle = true,
  }) async {
    final result = ValueNotifier<bool?>(null);
    await tester.pumpWidget(
      app(
        premium,
        reduceMotion: reduceMotion,
        textScale: textScale,
        recorder: recorder,
        Builder(
          builder:
              (context) => Scaffold(
                body: TextButton(
                  onPressed: () async => result.value = await PremiumPaywallScreen.open(context, source: source),
                  child: const Text('open'),
                ),
              ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    if (premium is _SlowPremium || !settle) {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600)); // 화면 전환
    } else {
      await tester.pumpAndSettle();
    }
    return result;
  }

  /// 토스트는 3초 뒤 사라진다
  Future<void> waitToast(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  }

  final colors = resolveCoconutThemeExtension(variant: CoconutThemeVariant.light).colors;

  /// 고른 플랜 카드만 로고 그라데이션 링, 안 고른 카드는 같은 두께의 투명 링
  Gradient? planRing(WidgetTester tester, PremiumPeriod period) =>
      tester.widget<ShrinkAnimationButton>(find.byKey(Key('premium-plan-${period.name}'))).borderGradient;

  /// 줄바꿈을 막는 보이지 않는 문자(단어 이음·줄바꿈 없는 공백)를 걷어 낸 글
  String plain(String text) => text.replaceAll('\u2060', '').replaceAll('\u00A0', ' ');

  /// 버튼 위 플랜 줄 + 갱신 줄(Text.rich 하나)
  String planText(WidgetTester tester) =>
      plain(tester.widget<Text>(find.byKey(const Key('premium-paywall-selected-plan'))).textSpan!.toPlainText());

  bool isAsset(Widget w, String asset) =>
      w is SvgPicture && w.bytesLoader is SvgAssetLoader && (w.bytesLoader as SvgAssetLoader).assetName == asset;

  ColorFilter tint(Color color) => ColorFilter.mode(color, BlendMode.srcIn);

  /// R1(safetyKoText)로 한국어 글자 사이에 이음 문자가 들어가도 원문으로 찾는다
  Finder findText(String value) =>
      find.byWidgetPredicate((w) => w is Text && plain(w.data ?? w.textSpan?.toPlainText() ?? '') == value);

  /// [findText]의 포함 버전(여러 문장을 한 Text로 잇는 스토어 고지)
  Finder findTextContaining(String value) =>
      find.byWidgetPredicate((w) => w is Text && plain(w.data ?? w.textSpan?.toPlainText() ?? '').contains(value));

  group('페이월', () {
    testWidgets('구매 복원 오버레이가 후광을 멈추고 닫히면 이어간다', (tester) async {
      usePhoneSize(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached));
      final premium = _SlowPremium(products: _products);
      await pumpPaywall(tester, premium);
      await tester.pump();
      for (var frame = 0; frame < 16; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final phase = tester.widget<CarePlusHeroMark>(find.byType(CarePlusHeroMark)).phase;
      expect(phase.value, greaterThan(0));
      await tester.tap(find.byKey(const Key('premium-paywall-restore')));
      await tester.pump();
      await tester.pump();
      expect(find.byType(FullscreenLoadingIndicator), findsOneWidget);
      final covered = phase.value;
      await tester.pump(const Duration(seconds: 2));
      expect(phase.value, covered);
      premium.gate.complete();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 550));
      expect(find.byType(FullscreenLoadingIndicator), findsNothing);
      expect(phase.value, greaterThan(covered));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
    });

    for (final (locale, pending, verifying) in [
      (AppLocale.ko, '승인을 기다리는 결제가 있어요', '구독을 확인하지 못했어요.\n다시 시도해 주세요'),
      (AppLocale.en, 'A payment is awaiting approval', "Couldn't verify your subscription.\nTry again."),
      (AppLocale.ja, '承認待ちの支払いがあります', 'サブスクリプションを確認できません。\n再試行してください。'),
      (
        AppLocale.es,
        'Hay un pago pendiente de aprobación',
        'No pudimos verificar tu suscripción.\nVuelve a intentarlo.',
      ),
      (AppLocale.de, 'Eine Zahlung wartet auf Freigabe', 'Dein Abo ließ sich nicht bestätigen.\nVersuche es erneut.'),
    ]) {
      for (final (status, message) in [(PremiumStatus.pending, pending), (PremiumStatus.verifying, verifying)]) {
        testWidgets('restore feedback in ${locale.name} for ${status.name}', (tester) async {
          LocaleSettings.setLocaleSync(locale);
          final premium = FakeEntitlementService(products: _products, initial: PremiumState(status));
          final result = await pumpPaywall(tester, premium);

          await tester.tap(find.byKey(const Key('premium-paywall-restore')));
          await tester.pump();
          expect(premium.restoreCount, 1);
          expect(findText(message), findsOneWidget);
          expect(findText(t.premium.toast.nothing_to_restore), findsNothing);
          expect(result.value, isNull, reason: 'no active subscription has been restored yet');
          await waitToast(tester);
        });
      }
    }

    testWidgets('스토어 가격 그대로·연간 기본 선택·자동 갱신 고지·약관·개인정보·복원', variant: TargetPlatformVariant.only(TargetPlatform.iOS), (
      tester,
    ) async {
      final premium = FakeEntitlementService(products: _products);
      await pumpPaywall(tester, premium);

      expect(findText('₩39,000'), findsOneWidget);
      expect(findText('US\$ 4,99'), findsOneWidget);
      expect(findText(t.premium.paywall.period_year), findsOneWidget);
      expect(findText(t.premium.paywall.compare_note), findsOneWidget);
      expect(planRing(tester, PremiumPeriod.yearly), colors.mainnetLogoGradient);
      expect((planRing(tester, PremiumPeriod.monthly)! as LinearGradient).colors, everyElement(Colors.transparent));
      expect(findText('${t.premium.store_notice.apple} ${t.premium.paywall.platform_note}'), findsOneWidget);
      // X9: 고지도 R1(safetyKoText)이라 큰 글자에서 단어 중간에서 끊기지 않는다
      expect(tester.widget<Text>(find.byKey(const Key('premium-paywall-notice'))).data, contains('\u2060'));
      expect(findText(t.app_info_screen.terms_of_service), findsOneWidget);
      expect(findText(t.app_info_screen.privacy_policy), findsOneWidget);
      expect(findText(t.premium.paywall.subscribe), findsOneWidget);
      expect(findText(t.premium.paywall.trial(n: 7)), findsNothing);
      // 스토어가 체험을 주지 않으면 체험 문구는 어디에도 없다(고지 포함)
      expect(findTextContaining(t.premium.store_notice.apple_trial), findsNothing);
      expect(find.textContaining(t.premium.paywall.start_trial), findsNothing);

      await tester.tap(find.byKey(const Key('premium-paywall-restore')));
      await tester.pump();
      expect(premium.restoreCount, 1);
      expect(findText(t.premium.toast.nothing_to_restore), findsOneWidget);
      await waitToast(tester);
    });

    // M09: App Store 맞추기 실패(취소 포함)로 끝난 복원은 '복원할 구매 없음'이 아니라 실패 안내
    testWidgets('M09: 맞추기에 실패한 복원은 복원 실패 토스트', (tester) async {
      final premium = _RestoreFails(products: _products);
      await pumpPaywall(tester, premium);

      await tester.tap(find.byKey(const Key('premium-paywall-restore')));
      await tester.pump();
      expect(premium.restoreCount, 1);
      expect(findText(t.premium.toast.restore_failed), findsOneWidget);
      expect(findText(t.premium.toast.nothing_to_restore), findsNothing);
      await waitToast(tester);
    });

    testWidgets('정책: 320dp에서 구독 버튼이 켜져 있으면 고른 플랜의 가격·기간과 약관·개인정보 링크가 버튼 바로 위 화면 안에 있다', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpPaywall(tester, FakeEntitlementService(products: _products));

      final buttonFinder = find.byKey(const Key('premium-paywall-subscribe'));
      expect(tester.widget<InlineActionButton>(buttonFinder).isActive, isTrue);
      final button = tester.getRect(buttonFinder);
      const screen = Rect.fromLTWH(0, 0, 320, 640);
      void expectAboveButton(Finder finder) {
        final rect = tester.getRect(finder);
        expect(screen.contains(rect.topLeft) && screen.contains(rect.bottomRight.translate(-0.5, -0.5)), isTrue);
        expect(rect.bottom, lessThanOrEqualTo(button.top));
      }

      String plan(String period, String price) =>
          '${t.premium.name} $period $price\n${t.premium.paywall.renew_line(store: 'Google Play')}';
      final planLine = find.byKey(const Key('premium-paywall-selected-plan'));
      expect(planText(tester), plan(t.premium.paywall.period_year, '₩39,000'));
      expectAboveButton(planLine);
      expectAboveButton(findText(t.app_info_screen.terms_of_service));
      expectAboveButton(findText(t.app_info_screen.privacy_policy));
      expectAboveButton(findText(t.premium.paywall.restore));
      expect(button.bottom, lessThanOrEqualTo(640));
      // 구매 복원은 법적 링크 사이가 아니라 버튼 바로 위 따로 한 줄(UI_SPEC §10.3)
      expect(
        tester.getRect(find.byKey(const Key('premium-paywall-restore'))).top,
        greaterThanOrEqualTo(tester.getRect(find.byKey(const Key('premium-paywall-terms'))).bottom),
      );

      // 플랜을 바꾸면 버튼 위 줄도 그 플랜의 가격·기간으로 바뀐다
      await tester.ensureVisible(find.byKey(const Key('premium-plan-monthly')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('premium-plan-monthly')));
      await tester.pumpAndSettle();
      expect(planText(tester), plan(t.premium.paywall.period_month, 'US\$ 4,99'));
      expectAboveButton(planLine);
    });

    testWidgets('POLISH G15: 비교표 아래 도움 링크가 도움 받기 시트를 연다', (tester) async {
      await pumpPaywall(tester, FakeEntitlementService(products: _products));
      await tester.ensureVisible(find.byKey(const Key('premium-paywall-help')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('premium-paywall-help')));
      await tester.pumpAndSettle();

      // 가치 행은 정적이고 비교표 아래 링크가 도움 받기 시트를 연다(링크 글과 시트 버튼 글이 같아 채널 키로 본다)
      expect(find.byKey(const Key('help-channel-discord')), findsOneWidget);
    });

    testWidgets('Android는 Google Play 고지', variant: TargetPlatformVariant.only(TargetPlatform.android), (tester) async {
      await pumpPaywall(tester, FakeEntitlementService(products: _products));

      expect(findText('${t.premium.store_notice.google} ${t.premium.paywall.platform_note}'), findsOneWidget);
    });

    testWidgets('무료 체험은 스토어 상품에 있을 때만', (tester) async {
      await pumpPaywall(
        tester,
        FakeEntitlementService(products: [_product(PremiumPeriod.yearly, '₩39,000', trialDays: 7), _products.last]),
      );
      expect(findText(t.premium.paywall.trial(n: 7)), findsOneWidget);
      // 체험은 Premium 상품의 속성: premiumText(초록 아님)
      expect(tester.widget<Text>(findText(t.premium.paywall.trial(n: 7))).style!.color, colors.premiumText);
      expect(findText(t.premium.paywall.start_trial), findsOneWidget);
      expect(findTextContaining(t.premium.store_notice.google_trial), findsOneWidget);
      expect(
        planText(tester).split('\n').first,
        '${t.premium.name} ${t.premium.paywall.period_year} ₩39,000, ${t.premium.paywall.trial(n: 7)}',
      );

      await tester.ensureVisible(find.byKey(const Key('premium-plan-monthly')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('premium-plan-monthly')));
      await tester.pumpAndSettle();
      expect(planRing(tester, PremiumPeriod.monthly), colors.mainnetLogoGradient);
      expect(findText(t.premium.paywall.subscribe), findsOneWidget);
      expect(findTextContaining(t.premium.store_notice.google_trial), findsNothing);
    });

    testWidgets('구독 → 결과 화면 → 확인 → open이 true', (tester) async {
      final premium = FakeEntitlementService(products: _products);
      final result = await pumpPaywall(tester, premium);

      await tester.tap(findText(t.premium.paywall.subscribe));
      await tester.pumpAndSettle();
      expect(findText(t.premium.purchased.title), findsOneWidget);
      expect(premium.state.value.period, PremiumPeriod.yearly);
      // POLISH G10: 제목 위 Premium 표시(환영 화면은 칩보다 큰 글자)
      expect(
        tester.getRect(find.byKey(const Key('premium-result-mark'))).bottom,
        lessThanOrEqualTo(tester.getRect(findText(t.premium.purchased.title)).top),
      );
      // §4 D9: 본문 아래 비상 이동 목적지 안내 한 줄
      expect(
        tester.getRect(findText(t.premium.purchased.rescue_hint)).top,
        greaterThanOrEqualTo(tester.getRect(findText(t.premium.purchased.body)).bottom),
      );

      await tester.tap(findText(t.confirm));
      await tester.pumpAndSettle();
      expect(result.value, isTrue);
      expect(find.byKey(const Key('premium-paywall')), findsNothing);
    });

    testWidgets('취소면 아무 안내 없이 그대로, 실패면 경고 토스트', (tester) async {
      final premium = FakeEntitlementService(products: _products, purchaseOutcome: PurchaseOutcome.cancelled);
      await pumpPaywall(tester, premium);

      await tester.tap(findText(t.premium.paywall.subscribe));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('premium-paywall')), findsOneWidget);
      expect(findText(t.premium.toast.failed), findsNothing);

      premium.purchaseOutcome = PurchaseOutcome.failed;
      await tester.tap(findText(t.premium.paywall.subscribe));
      await tester.pump();
      expect(findText(t.premium.toast.failed), findsOneWidget);
      expect(premium.state.value.isActive, isFalse);
      await waitToast(tester);
    });

    testWidgets('m7: 승인 대기면 결과 화면(정보 아이콘)으로 알리고, 확인하면 open은 false', (tester) async {
      final premium = FakeEntitlementService(products: _products, purchaseOutcome: PurchaseOutcome.pending);
      final result = await pumpPaywall(tester, premium);

      await tester.tap(findText(t.premium.paywall.subscribe));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('premium-result-pending')), findsOneWidget);
      expect(find.byKey(const Key('premium-result-mark')), findsNothing); // 승인 전에는 Premium이 아니다
      expect(find.byKey(const Key('premium-result-rescue-hint')), findsNothing);
      expect(findText(t.premium.purchased.pending_title), findsOneWidget);
      expect(findText(t.premium.purchased.pending_body), findsOneWidget);
      expect(result.value, isNull); // 확인 전에는 닫히지 않는다

      await tester.tap(findText(t.confirm));
      await tester.pumpAndSettle();
      expect(result.value, isFalse);
      expect(find.byKey(const Key('premium-paywall')), findsNothing);
    });

    for (final source in PaywallSource.values) {
      final report = source == PaywallSource.report;
      testWidgets('${source.name}: 결과 화면의 PDF 안내는 리포트에서 결제했을 때만 맨 앞에 있다', (tester) async {
        await pumpPaywall(tester, FakeEntitlementService(products: _products), source: source);
        await tester.tap(findText(t.premium.paywall.subscribe));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('premium-result-purchased')), findsOneWidget);

        final hint = find.byKey(const Key('premium-result-report-hint'));
        expect(hint, report ? findsOneWidget : findsNothing);
        if (!report) return;
        expect(findText(t.premium.purchased.report_hint), findsOneWidget);
        // 본문 > PDF 안내 > 비상 이동 안내 순서
        expect(
          tester.getRect(hint).top,
          greaterThanOrEqualTo(tester.getRect(findText(t.premium.purchased.body)).bottom),
        );
        expect(
          tester.getRect(hint).bottom,
          lessThanOrEqualTo(tester.getRect(find.byKey(const Key('premium-result-rescue-hint'))).top),
        );
      });
    }

    // 환영 화면: 들어온 경로의 기능이 먼저, 그 밖에는 사고 대응, 비상 이동, PDF 리포트만(리포트는 두 줄, 그 밖에는 세 줄)
    for (final (source, expected, button) in [
      (PaywallSource.report, [PremiumFeature.pdf, PremiumFeature.csv], t.premium.purchased.report_button),
      (PaywallSource.subscription, [PremiumFeature.respond, PremiumFeature.rescue, PremiumFeature.pdf], t.confirm),
      (PaywallSource.yubikey, [PremiumFeature.yubikey, PremiumFeature.respond, PremiumFeature.rescue], t.confirm),
      (PaywallSource.rescue, [PremiumFeature.rescue, PremiumFeature.respond, PremiumFeature.pdf], t.confirm),
    ]) {
      testWidgets('${source.name}: 환영 화면은 값을 내는 이유가 되는 기능만 차례로 보이고, 버튼 이름이 경로에 맞다', (tester) async {
        await pumpPaywall(tester, FakeEntitlementService(products: _products), source: source);
        await tester.tap(findText(t.premium.paywall.subscribe));
        await tester.pumpAndSettle();

        final card = find.byKey(const Key('premium-result-features'));
        Finder inCard(String text) => find.descendant(of: card, matching: findText(text));
        expect(findText(t.premium.purchased.title), findsOneWidget);
        expect(findText(t.premium.purchased.body), findsOneWidget);
        expect(inCard(t.premium.purchased.now_title), findsOneWidget);
        for (final feature in PremiumFeature.values) {
          expect(inCard(feature.title), expected.contains(feature) ? findsOneWidget : findsNothing);
        }
        for (final feature in expected) {
          expect(inCard(feature.body), findsOneWidget);
        }
        var top = tester.getRect(inCard(t.premium.purchased.now_title)).bottom;
        for (final feature in expected) {
          final rect = tester.getRect(inCard(feature.title));
          expect(rect.top, greaterThanOrEqualTo(top));
          top = rect.bottom;
        }
        expect(
          find.descendant(of: find.byKey(const Key('safety-result-button')), matching: findText(button)),
          findsOneWidget,
        );
      });
    }

    for (final source in [PaywallSource.report, PaywallSource.subscription]) {
      testWidgets('${source.name}: 환영 화면의 꾸밈 아이콘은 화면 읽기에서 그림으로 읽히지 않고, 제목, 기능, 안내, 버튼 순서로 읽는다', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpPaywall(tester, FakeEntitlementService(products: _products), source: source);
        await tester.tap(findText(t.premium.paywall.subscribe));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('premium-result-purchased')), findsOneWidget);

        final labels = <String>[];
        var images = 0;
        void visit(SemanticsNode node) {
          final data = node.getSemanticsData();
          if (data.flagsCollection.isImage) images++;
          if (data.label.isNotEmpty) labels.add(plain(data.label));
          node.debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder).forEach(visit);
        }

        visit(tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
        expect(images, 0, reason: labels.join(' | '));

        final report = source == PaywallSource.report;
        final features =
            report
                ? [PremiumFeature.pdf, PremiumFeature.csv]
                : [PremiumFeature.respond, PremiumFeature.rescue, PremiumFeature.pdf];
        final expected = [
          t.premium.purchased.title,
          t.premium.purchased.now_title,
          for (final feature in features) '${feature.title}\n${feature.body}',
          if (report) t.premium.purchased.report_hint,
          t.premium.purchased.rescue_hint,
          report ? t.premium.purchased.report_button : t.confirm,
        ];
        var from = 0;
        for (final label in expected) {
          final index = labels.indexOf(label, from);
          expect(index, greaterThanOrEqualTo(0), reason: '"$label" 순서: ${labels.join(' | ')}');
          from = index + 1;
        }
        handle.dispose();
      });
    }

    for (final reduce in [false, true]) {
      testWidgets('환영 화면은 움직임 줄이기 $reduce 설정에 맞춰 한 번 등장한다', (tester) async {
        await pumpPaywall(tester, FakeEntitlementService(products: _products), reduceMotion: reduce);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached));
        final page = find.byKey(const Key('premium-result-purchased'));
        final mark = find.descendant(of: page, matching: find.byType(CarePlusHeroMark));
        double progress() => tester.widget<CarePlusHeroMark>(mark).motion.value;
        await tester.tap(findText(t.premium.paywall.subscribe));
        for (var i = 0; i < 20 && page.evaluate().isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pump(const Duration(milliseconds: 100));
        expect(progress(), reduce ? 1 : 0);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 800));
        expect(progress(), 1);
        await tester.pump(const Duration(seconds: 2));
        expect(progress(), 1);
        if (reduce) expect(tester.binding.hasScheduledFrame, isFalse);
      });
    }

    testWidgets('리포트에서 승인 대기면 PDF 안내가 없고, 그사이 승인되면 성공 화면에 나온다', (tester) async {
      final premium = FakeEntitlementService(products: _products, purchaseOutcome: PurchaseOutcome.pending);
      final result = await pumpPaywall(tester, premium, source: PaywallSource.report);
      final hint = find.byKey(const Key('premium-result-report-hint'));

      await tester.tap(findText(t.premium.paywall.subscribe));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('premium-result-pending')), findsOneWidget);
      expect(hint, findsNothing);

      premium.emit(const PremiumState(PremiumStatus.active));
      await tester.tap(findText(t.confirm));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('premium-result-purchased')), findsOneWidget);
      expect(hint, findsOneWidget);

      // 리포트에서 왔으면 버튼 이름이 다음 할 일이다(동작은 확인과 같다)
      await tester.tap(findText(t.premium.purchased.report_button));
      await tester.pumpAndSettle();
      expect(result.value, isTrue);
    });

    testWidgets('G-M4: 구매가 예외로 끝나도 로딩을 걷고 실패 안내, 다시 누를 수 있다', (tester) async {
      final premium = _ThrowingPremium(products: _products);
      await pumpPaywall(tester, premium);

      await tester.tap(findText(t.premium.paywall.subscribe));
      await tester.pump();
      expect(findText(t.premium.toast.failed), findsOneWidget);
      expect(find.byType(FullscreenLoadingIndicator), findsNothing);
      await waitToast(tester);

      await tester.tap(findText(t.premium.paywall.subscribe));
      await tester.pump();
      expect(premium.purchases, 2);
      await waitToast(tester);
    });

    testWidgets('m5: 동작 줄이기면 상품 불러오는 동안 스켈레톤이 움직이지 않는다', (tester) async {
      final premium = _SlowPremium(products: _products);
      await pumpPaywall(tester, premium, reduceMotion: true);

      expect(tester.widget<Shimmer>(find.byType(Shimmer)).enabled, isFalse);
      premium.gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(Shimmer), findsNothing);
    });

    testWidgets('스토어에 연결할 수 없으면 안내와 다시 시도, 구독 버튼은 동작하지 않음', (tester) async {
      final premium = FakeEntitlementService(isAvailable: false, products: _products);
      await pumpPaywall(tester, premium);

      expect(find.byKey(const Key('premium-paywall-unavailable')), findsOneWidget);
      expect(findText(t.premium.paywall.store_unavailable), findsOneWidget);
      expect(findText(t.retry), findsOneWidget);
      await tester.tap(findText(t.premium.paywall.subscribe));
      await tester.pumpAndSettle();
      expect(premium.state.value.status, PremiumStatus.none);
      expect(findText(t.premium.purchased.title), findsNothing);
    });

    testWidgets('POLISH G3·G5·G6·G7·G8: 히어로, 비교표 머리, 판매표 체크 색, 가치 행 아이콘, 플랜 고름 표시', (tester) async {
      await pumpPaywall(tester, FakeEntitlementService(products: _products));

      expect(find.byType(CarePlusHeroMark), findsOneWidget);
      // G15: 가치 행 셋은 모두 정적(화살표·누름 없음)
      expect(find.byIcon(Icons.keyboard_arrow_right_rounded), findsNothing);
      // 두 열 제목은 같은 12px 굵은 글씨이고 Care+ 앞에는 16px 코코넛을 둔다.
      final premiumHeader = find.ancestor(of: findText(t.premium.badge), matching: find.byType(FittedBox));
      expect(premiumHeader, findsOneWidget);
      expect(
        tester.widget<PremiumMark>(find.descendant(of: premiumHeader, matching: find.byType(PremiumMark))).size,
        16,
      );
      final free = findText(t.premium.paywall.free);
      final paid = findText(t.premium.badge);
      final freeStyle = tester.widget<Text>(free).style!;
      final paidStyle = tester.widget<Text>(paid).style!;
      expect([paidStyle.fontSize, paidStyle.fontWeight], [freeStyle.fontSize, freeStyle.fontWeight]);
      expect(freeStyle.fontSize, 12);
      final freeColumn = find.ancestor(of: free, matching: find.byType(Center)).first;
      final paidColumn = find.ancestor(of: paid, matching: find.byType(Center)).first;
      expect(tester.getSize(paidColumn).width, tester.getSize(freeColumn).width);
      expect(find.ancestor(of: paid, matching: find.byType(CarePlusBadge)), findsNothing);
      // 판매표에는 초록이 없다: 무료 열 iconPrimary, Premium 열 premiumText, "–"는 iconSecondary
      final checks = tester.widgetList<SvgPicture>(
        find.byWidgetPredicate((w) => isAsset(w, CommonActionIconPath.check)),
      );
      expect(checks.map((c) => c.colorFilter).toSet(), {tint(colors.iconPrimary), tint(colors.premiumText)});
      expect(tester.widgetList<Text>(findText('–')).map((d) => d.style!.color).toSet(), {colors.iconSecondary});
      // 기능 아이콘은 모두 premiumText로 칠한 단색 그림(위 아이콘 줄 + 카드 제목 옆)
      for (final feature in PremiumFeature.values) {
        final icons = tester.widgetList<SvgPicture>(find.byWidgetPredicate((w) => isAsset(w, feature.iconPath)));
        expect(icons, hasLength(2), reason: feature.name);
        expect(icons.map((icon) => icon.colorFilter).toSet(), {tint(colors.premiumText)});
      }
      // 고름 표시는 UtxoSelectionCard와 같은 circleCheck(고름 borderStrong, 안 고름 iconSecondary)
      ColorFilter? marker(PremiumPeriod period) =>
          tester
              .widget<SvgPicture>(
                find.descendant(
                  of: find.byKey(Key('premium-plan-${period.name}')),
                  matching: find.byWidgetPredicate((w) => isAsset(w, CommonFormIconPath.circleCheck)),
                ),
              )
              .colorFilter;
      expect(marker(PremiumPeriod.yearly), tint(colors.borderStrong));
      expect(marker(PremiumPeriod.monthly), tint(colors.iconSecondary));
      expect(tester.widget<ShrinkAnimationButton>(find.byKey(const Key('premium-plan-yearly'))).borderWidth, 1.5);
      expect(tester.widget<ShrinkAnimationButton>(find.byKey(const Key('premium-plan-monthly'))).borderWidth, 1.5);
    });

    testWidgets('POLISH G4: 점 없는 법적 링크, 복원은 버튼 바로 위, 본문 끝 페이드, 기간·가격은 줄 사이로 갈리지 않는다', (tester) async {
      await pumpPaywall(tester, FakeEntitlementService(products: _products));

      expect(findText(' · '), findsNothing);
      final legal = find.ancestor(of: find.byKey(const Key('premium-paywall-terms')), matching: find.byType(Wrap));
      expect(find.descendant(of: legal, matching: find.byKey(const Key('premium-paywall-privacy'))), findsOneWidget);
      expect(find.descendant(of: legal, matching: find.byKey(const Key('premium-paywall-restore'))), findsNothing);
      final restore = tester.getRect(find.byKey(const Key('premium-paywall-restore')));
      final button = tester.getRect(find.byKey(const Key('premium-paywall-subscribe')));
      expect(restore.bottom, lessThanOrEqualTo(button.top));
      expect(restore.top, greaterThanOrEqualTo(tester.getRect(legal).bottom));
      // 작은 링크도 누름 높이 24 이상(WCAG 2.5.8), 법적 링크 사이 12
      for (final key in [
        'premium-paywall-terms',
        'premium-paywall-privacy',
        'premium-paywall-restore',
        'premium-paywall-help',
      ]) {
        expect(tester.getSize(find.byKey(Key(key))).height, greaterThanOrEqualTo(24), reason: key);
      }
      expect(tester.widget<Wrap>(legal).spacing, 12);
      // 본문 아래 24 페이드(누름은 통과)
      final fade = find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).gradient ==
                LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [colors.background.withValues(alpha: 0), colors.background],
                ),
      );
      expect(fade, findsOneWidget);
      expect(tester.getSize(fade).height, 24);
      expect(find.ancestor(of: fade, matching: find.byType(IgnorePointer)), findsWidgets);
      // "1년"·가격 안에서는 줄이 바뀌지 않는다(글자 사이 이음 문자, 가격의 공백은 줄바꿈 없는 공백)
      final raw =
          tester
              .widget<Text>(find.byKey(const Key('premium-paywall-selected-plan')))
              .textSpan!
              .toPlainText()
              .split('\n')
              .first;
      final year = t.premium.paywall.period_year;
      expect(raw, contains(year.runes.map(String.fromCharCode).join('\u2060').replaceAll(' ', '\u00A0')));
      expect(planText(tester), isNot(contains('·')));
    });

    testWidgets('POLISH G4: 아래 고정 묶음은 글자를 1.3배에서 멈추고 본문은 그대로 커진다', (tester) async {
      await pumpPaywall(tester, FakeEntitlementService(products: _products), textScale: 2);
      double scaleOf(Finder richText) => tester.widget<RichText>(richText).textScaler.scale(10);
      final plan = find.descendant(
        of: find.byKey(const Key('premium-paywall-selected-plan')),
        matching: find.byType(RichText),
      );
      expect(scaleOf(plan), moreOrLessEquals(13));
      final headline = find.byWidgetPredicate(
        (w) => w is RichText && plain(w.text.toPlainText()) == t.premium.intro.headline,
      );
      expect(scaleOf(headline), moreOrLessEquals(20));
    });

    group('소개', () {
      ScrollPosition position(WidgetTester tester) =>
          tester
              .state<ScrollableState>(
                find.descendant(of: find.byKey(const Key('premium-paywall')), matching: find.byType(Scrollable)).first,
              )
              .position;
      Iterable<double> opacities(WidgetTester tester, Finder of) =>
          tester.widgetList<Opacity>(find.descendant(of: of, matching: find.byType(Opacity))).map((o) => o.opacity);

      for (final (source, featured) in [
        (PaywallSource.whCard, [PremiumFeature.respond]),
        (PaywallSource.whCritical, [PremiumFeature.respond]),
        (PaywallSource.guideStep2, [PremiumFeature.respond]),
        (PaywallSource.assist, [PremiumFeature.respond]),
        (PaywallSource.rescue, [PremiumFeature.rescue]),
        (PaywallSource.subscription, <PremiumFeature>[]),
        (PaywallSource.report, [PremiumFeature.pdf, PremiumFeature.csv]),
        (PaywallSource.yubikey, [PremiumFeature.yubikey]),
        (PaywallSource.passphraseHint, [PremiumFeature.passphraseHint]),
      ]) {
        testWidgets('${source.name}로 들어오면 그 기능이 맨 위 강조 카드로 오고 나머지가 순서대로 이어진다', (tester) async {
          await pumpPaywall(tester, FakeEntitlementService(products: _products), source: source);

          final cards = tester.widgetList<PremiumFeatureCard>(find.byType(PremiumFeatureCard)).toList();
          // 기능은 하나도 빠지거나 겹치지 않는다
          expect(
            [for (final card in cards) ...card.features],
            [...featured, ...PremiumFeature.values.where((feature) => !featured.contains(feature))],
          );
          expect(cards.where((card) => card.featured).map((card) => card.features), [
            if (featured.isNotEmpty) featured,
          ]);
          expect(cards.first.featured, featured.isNotEmpty);
          expect(findText(t.premium.intro.featured_label), featured.isEmpty ? findsNothing : findsOneWidget);
          expect(findText(t.premium.intro.more_title), featured.isEmpty ? findsNothing : findsOneWidget);
          if (source == PaywallSource.report) expect(findText(t.premium.intro.report_title), findsOneWidget);
        });
      }

      testWidgets('동작 줄이기면 화면이 뜨자마자 완성된 모습이고 움직이는 것이 없다', (tester) async {
        await pumpPaywall(tester, FakeEntitlementService(products: _products), reduceMotion: true, settle: false);

        // 소개 카드와 비교표(PremiumReveal 아래)가 모두 다 나타난 상태
        expect(opacities(tester, find.byType(PremiumReveal)), isNotEmpty);
        expect(opacities(tester, find.byType(PremiumReveal)), everyElement(1.0));
        // 화면 전환(스프링)이 끝나면 돌아가는 것이 하나도 없다
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(tester.binding.transientCallbackCount, 0);
      });

      testWidgets('카드는 숨은 채 시작해 화면에 들어올 때 한 번 나타나고, 영웅 반짝임은 화면 밖에서 멈춘다', (tester) async {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached));
        usePhoneSize(tester);
        final result = ValueNotifier<bool?>(null);
        await tester.pumpWidget(
          app(
            FakeEntitlementService(products: _products),
            Builder(
              builder:
                  (context) => Scaffold(
                    body: TextButton(
                      onPressed:
                          () async =>
                              result.value = await PremiumPaywallScreen.open(context, source: PaywallSource.assist),
                      child: const Text('open'),
                    ),
                  ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pump();
        await tester.pump();
        // 첫 프레임에 보였다가 사라지는 것이 없다
        expect(opacities(tester, find.byType(PremiumIntro)), everyElement(0.0));

        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final first = find.byKey(const Key('premium-intro-featured'));
        final last = find.byKey(const Key('premium-intro-csv'));
        expect(opacities(tester, first), everyElement(1.0));
        expect(opacities(tester, last), everyElement(0.0));
        expect(tester.binding.transientCallbackCount, greaterThan(0)); // 영웅 반짝임

        await Scrollable.ensureVisible(tester.element(last), alignment: .3);
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(opacities(tester, last), everyElement(1.0));
        expect(tester.binding.transientCallbackCount, 0);

        // 다시 보이면 6초짜리 후광만 이어진다.
        position(tester).jumpTo(0);
        await tester.pump();
        expect(tester.binding.transientCallbackCount, greaterThan(0));
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        expect(tester.binding.transientCallbackCount, 0);
      });

      /// [of] 아래 첫 PremiumRise가 따르는 등장 진행값(0~1)
      double progress(WidgetTester tester, Finder of) =>
          tester.widget<PremiumRise>(find.descendant(of: of, matching: find.byType(PremiumRise)).first).progress.value;
      Widget launcher(PaywallSource source) => Builder(
        builder:
            (context) => Scaffold(
              body: TextButton(
                onPressed: () => PremiumPaywallScreen.open(context, source: source),
                child: const Text('open'),
              ),
            ),
      );

      testWidgets('리뷰 1-1: 빠르게 지나가 화면을 벗어난 카드는 멈췄다가 다시 보일 때 이어서 나타난다', (tester) async {
        usePhoneSize(tester);
        await tester.pumpWidget(app(FakeEntitlementService(products: _products), launcher(PaywallSource.assist)));
        await tester.tap(find.text('open'));
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final help = find.byKey(const Key('premium-intro-help'));
        final summary = find.byKey(const Key('premium-intro-summary'));
        double revealOffset(Finder card) {
          final box = tester.renderObject<RenderBox>(card);
          return RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset;
        }

        final scroll = position(tester);
        expect(progress(tester, help), 0);
        // 도움 채널 카드가 화면에 들어와 나타나기 시작한다
        scroll.jumpTo(revealOffset(help) - scroll.viewportDimension + 200);
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final started = progress(tester, help);
        expect(started, allOf(greaterThan(0), lessThan(1)));

        // 플랜까지 한 번에 내려간다: 지나간 카드는 화면 밖에서 완성되지 않는다
        scroll.jumpTo(scroll.maxScrollExtent);
        await tester.pump(const Duration(milliseconds: 16));
        final paused = progress(tester, help);
        for (var i = 0; i < 92; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(progress(tester, help), paused);
        expect(paused, lessThan(1));
        // 한 번도 화면에 머문 적 없이 지나친 카드는 시작도 하지 않았다
        expect(progress(tester, summary), 0);

        // 돌아오면 멈춘 곳에서 이어 끝까지 나타난다
        scroll.jumpTo(revealOffset(help) - 100);
        await tester.pump(const Duration(milliseconds: 16));
        expect(progress(tester, help), allOf(greaterThanOrEqualTo(paused), lessThan(1)));
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(progress(tester, help), 1);
        expect(progress(tester, summary), 1);
      });

      for (final (name, wait) in [('머리말이 나타나는 중', 650), ('등장을 기다리는 중', 50)]) {
        testWidgets('리뷰 1-2: $name에 동작 줄이기를 켜면 그 프레임에 완성된 모습이 되고 더 움직이지 않는다', (tester) async {
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached));
          usePhoneSize(tester);
          final premium = FakeEntitlementService(products: _products);
          final home = launcher(PaywallSource.assist);
          await tester.pumpWidget(app(premium, home));
          await tester.tap(find.text('open'));
          await tester.pump();
          for (var elapsed = 0; elapsed < wait; elapsed += 10) {
            await tester.pump(const Duration(milliseconds: 10));
          }
          final hero = find.byType(PremiumIntroHero);
          final before = progress(tester, hero);
          expect(before, wait > 250 ? allOf(greaterThan(0), lessThan(1)) : 0);

          await tester.pumpWidget(app(premium, home, reduceMotion: true));

          expect(progress(tester, hero), 1);
          expect(opacities(tester, find.byType(PremiumReveal)), everyElement(1.0));
          for (var i = 0; i < 20; i++) {
            await tester.pump(const Duration(milliseconds: 100));
            expect(progress(tester, hero), 1);
          }
          // 영웅 반짝임과 예약된 등장까지 모두 멈췄다(화면 전환이 끝난 뒤 돌아가는 것이 없다)
          expect(tester.binding.transientCallbackCount, 0);
        });
      }

      testWidgets('유비키 화면에서 온 구독 화면은 플랜 보기에서 유비키 경로를 넘긴다', (tester) async {
        await tester.pumpWidget(
          app(
            FakeEntitlementService(products: _products),
            Builder(
              builder:
                  (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => PremiumSubscriptionScreen.open(context, paywallSource: PaywallSource.yubikey),
                      child: const Text('open'),
                    ),
                  ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('premium-subscription-see-plans')));
        await tester.pumpAndSettle();

        expect(tester.widget<PremiumPaywallScreen>(find.byType(PremiumPaywallScreen)).source, PaywallSource.yubikey);
        expect(tester.widget<PremiumFeatureCard>(find.byKey(const Key('premium-intro-featured'))).features, [
          PremiumFeature.yubikey,
        ]);
      });

      testWidgets('힌트 서비스가 없으면 맨 위 아이콘 줄은 전과 같다: 390에서 폭 316, 사이 60/7', (tester) async {
        hintService = false;
        usePhoneSize(tester);
        await pumpPaywall(tester, FakeEntitlementService(products: _products));
        final icons =
            find
                .descendant(
                  of: find.byType(PremiumIntroHero),
                  matching: find.byWidgetPredicate(
                    (widget) => widget is SvgPicture && widget.bytesLoader is SvgAssetLoader && widget.width == 18,
                  ),
                )
                .evaluate()
                .map((element) => tester.getRect(find.byElementPredicate((e) => e == element)))
                .toList();
        expect(icons, hasLength(8));
        // 아이콘 18은 원 32의 가운데에 있다
        expect(icons.last.right - icons.first.left + 14, closeTo(316, .01));
        for (var i = 1; i < icons.length; i++) {
          expect(icons[i].left - icons[i - 1].left - 32, closeTo(60 / 7, .01));
        }
      });

      // 서버 주소가 없으면 앱의 힌트 진입점이 모두 숨는다. 그때는 페이월과 구독자 소개도 힌트를 내세우지 않는다
      for (final (subscriber, available) in [(false, true), (false, false), (true, true), (true, false)]) {
        testWidgets(
          '패스프레이즈 힌트는 서비스가 ${available ? '있을' : '없을'} 때 ${subscriber ? '구독자 소개' : '페이월'}에 ${available ? '한 번씩 나온다' : '나오지 않는다'}',
          (tester) async {
            hintService = available;
            usePhoneSize(tester);
            if (subscriber) {
              await tester.pumpWidget(
                app(
                  FakeEntitlementService(products: _products, initial: const PremiumState(PremiumStatus.active)),
                  Builder(
                    builder:
                        (context) => Scaffold(
                          body: TextButton(
                            onPressed:
                                () => PremiumSubscriberIntroScreen.open(context, source: PaywallSource.subscription),
                            child: const Text('open'),
                          ),
                        ),
                  ),
                ),
              );
              await tester.tap(findText('open'));
              await tester.pumpAndSettle();
              expect(find.byKey(const Key('premium-subscriber-intro')), findsOneWidget);
            } else {
              await pumpPaywall(tester, FakeEntitlementService(products: _products));
            }
            final shown = available ? findsOneWidget : findsNothing;
            final features = [
              for (final feature in PremiumFeature.values)
                if (available || feature != PremiumFeature.passphraseHint) feature,
            ];
            // 카드
            expect(find.byKey(const Key('premium-intro-passphraseHint')), shown);
            expect(
              tester.widgetList<PremiumFeatureCard>(find.byType(PremiumFeatureCard)).expand((card) => card.features),
              features,
            );
            // 맨 위 아이콘 줄: 보이는 기능 수만큼만
            Finder icon(PremiumFeature feature) => find.descendant(
              of: find.byType(PremiumIntroHero),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is SvgPicture &&
                    widget.bytesLoader is SvgAssetLoader &&
                    (widget.bytesLoader as SvgAssetLoader).assetName == feature.iconPath,
              ),
            );
            for (final feature in PremiumFeature.values) {
              expect(icon(feature), features.contains(feature) ? findsOneWidget : findsNothing, reason: feature.name);
            }
            // 제목: 카드에 한 번, 페이월이면 비교표에 한 번 더
            expect(
              findText(t.premium.intro.hint_title),
              findsNWidgets(
                !available
                    ? 0
                    : subscriber
                    ? 1
                    : 2,
              ),
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    });
  });

  group('구독 관리', () {
    Future<void> pumpManage(
      WidgetTester tester,
      FakeEntitlementService premium, {
      bool reduceMotion = false,
      ScreenViewRecorder? recorder,
    }) async {
      await tester.pumpWidget(
        app(
          premium,
          reduceMotion: reduceMotion,
          recorder: recorder,
          Builder(
            builder:
                (context) => Scaffold(
                  body: TextButton(onPressed: () => PremiumSubscriptionScreen.open(context), child: const Text('open')),
                ),
          ),
        ),
      );
      await tester.tap(findText('open'));
      await tester.pumpAndSettle();
    }

    Future<GlobalKey> openSubscriptionForFrames(
      WidgetTester tester,
      CoconutThemeVariant theme, {
      required bool subscribed,
    }) async {
      final renderKey = GlobalKey();
      await tester.runAsync(() async {
        await (FontLoader('Pretendard')..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.ttf'))).load();
      });
      final premium = FakeEntitlementService(
        initial: PremiumState(subscribed ? PremiumStatus.active : PremiumStatus.none),
        products: _products,
      );
      addTearDown(premium.dispose);
      await tester.pumpWidget(
        withServices(
          premium,
          CupertinoApp(
            localizationsDelegates: const [DefaultMaterialLocalizations.delegate],
            builder:
                (_, child) => Theme(
                  data: buildCoconutThemeData(variant: theme),
                  child: RepaintBoundary(key: renderKey, child: child!),
                ),
            home: const AppSettingsScreen(),
          ),
        ),
      );
      final settingsRow = find.byKey(const Key('app-settings-premium'));
      await tester.ensureVisible(settingsRow);
      await tester.tap(settingsRow);
      await tester.pumpAndSettle();
      return renderKey;
    }

    void testIntroTransition(
      String name,
      Future<void> Function(WidgetTester tester, bool subscribed, Finder entry, Finder screen) check, {
      required TargetPlatformVariant variant,
    }) {
      for (final subscribed in [false, true]) {
        final entry = find.byKey(Key(subscribed ? 'premium-status-active' : 'premium-subscription-see-plans'));
        final screen = find.byType(subscribed ? PremiumSubscriberIntroScreen : PremiumPaywallScreen);
        testWidgets(
          "${subscribed ? '구독 중 배지' : '알아보기'} $name",
          (tester) => check(tester, subscribed, entry, screen),
          variant: variant,
        );
      }
    }

    for (final (from, to) in [(390, 390), (680, 360), (360, 680)]) {
      testIntroTransition(
        'Premium 소개를 열고 닫는 매 프레임에 제목 하나가 중앙에 있다 ($from → $to)',
        (tester, subscribed, entry, screen) async {
          NetworkType.setNetworkType(NetworkType.mainnet);
          final dpr = from == to ? 3.0 : 2.5;
          tester.view.devicePixelRatio = dpr;
          void resize(int width) => tester.view.physicalSize = Size(width * dpr, (from == to ? 844 : 840) * dpr);
          resize(to);
          addTearDown(tester.view.reset);
          final renderKey = await openSubscriptionForFrames(tester, CoconutThemeVariant.light, subscribed: subscribed);
          final layer = tester.renderObject<RenderRepaintBoundary>(find.byKey(renderKey)).debugLayer! as OffsetLayer;
          // RGBA 한 바이트를 Latin-1 한 문자로 보관하면 전체 화면에서 글자 무늬를 그대로 검색할 수 있다.
          Future<String> captureRgba() async =>
              (await tester.runAsync(() async {
                final image = await layer.toImage(Offset.zero & (tester.view.physicalSize / dpr), pixelRatio: dpr);
                try {
                  return latin1.decode((await image.toByteData())!.buffer.asUint8List());
                } finally {
                  image.dispose();
                }
              }))!;

          Future<({Map<int, String> rowsAtOffset, String glyphScanline})> restingTitle(int width) async {
            resize(width);
            await tester.pumpAndSettle();
            final title = tester.getRect(find.text(t.premium.name));
            expect(title.center.dx, closeTo(width / 2, 0.01));
            final rect = title.inflate(4);
            final rgba = await captureRgba();
            final stride = tester.view.physicalSize.width.round() * 4;
            final left = (rect.left * dpr).floor() * 4;
            final right = (rect.right * dpr).ceil() * 4;
            final rowsAtOffset = {
              for (var y = (rect.top * dpr).floor(); y < (rect.bottom * dpr).ceil(); y++)
                y * stride + left: rgba.substring(y * stride + left, y * stride + right),
            };
            // 제목 가운데를 가로지르는 한 줄에서 흰 여백을 버리면 다른 위치의 복제도 검출한다.
            final middle = rowsAtOffset.values.elementAt(rowsAtOffset.length ~/ 2);
            final firstInk = middle.codeUnits.indexWhere((channel) => channel < 128);
            expect(firstInk, isNonNegative);
            final glyphScanline = middle.substring(firstInk ~/ 4 * 4);
            expect(glyphScanline.allMatches(rgba), hasLength(1));
            return (rowsAtOffset: rowsAtOffset, glyphScanline: glyphScanline);
          }

          final end = await restingTitle(to);
          final start = from == to ? end : await restingTitle(from);
          final close = find.descendant(of: screen, matching: find.byTooltip('Close'));
          final footer = find.byKey(const Key('premium-paywall-bottom'));
          final failures = <String>[];
          Future<void> checkTransition(String direction, {double? footerAtRest}) async {
            await tester.pump();
            for (var ms = 0; ms <= 520; ms += 4) {
              if (ms == 64 && from != to) resize(to);
              if (ms > 0) await tester.pump(const Duration(milliseconds: 4));
              if (footerAtRest != null && ms == 32) expect(tester.getTopLeft(footer).dy, footerAtRest);
              if (footerAtRest != null && ms == 200) expect(tester.getTopLeft(footer).dy, greaterThan(footerAtRest));
              final reference = ms < 64 ? start : end;
              final rgba = await captureRgba();
              final centered = reference.rowsAtOffset.entries.every((row) => rgba.startsWith(row.value, row.key));
              final copies = reference.glyphScanline.allMatches(rgba).length;
              if (!centered || copies != 1) failures.add('$direction ${ms}ms centered=$centered copies=$copies');
              await saveM14Render(
                tester,
                renderKey,
                NetworkType.mainnet,
                '${subscribed ? 'subscriber' : 'premium'}-$direction-$from-$to-$ms',
              );
            }
          }

          await tester.tap(entry);
          await checkTransition('push');
          final toolbarHeight = tester.widget<AppBar>(find.byType(AppBar)).toolbarHeight;
          resize(from);
          await tester.pumpAndSettle();
          final footerAtRest = subscribed ? null : tester.getTopLeft(footer).dy;
          await tester.tap(close.hitTestable());
          await checkTransition('pop', footerAtRest: footerAtRest);
          expect(screen, findsNothing);
          expect(failures, isEmpty);
          expect(toolbarHeight, kToolbarHeight);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }

    for (final theme in [CoconutThemeVariant.light, CoconutThemeVariant.dark]) {
      for (final (inset, from, to) in [
        (0, 390, 390),
        (24, 390, 390),
        if (theme == CoconutThemeVariant.light) ...[(0, 680, 360), (0, 360, 680)],
      ]) {
        final fold = from == to ? '' : ', $from → $to';
        testIntroTransition(
          'Premium 소개 아이콘이 제자리에서 겹치지 않고 바뀐다 (${theme.name}, 여백 ${inset}dp$fold)',
          (tester, subscribed, entry, screen) async {
            NetworkType.setNetworkType(NetworkType.mainnet);
            const dpr = 3.0;
            tester.view.devicePixelRatio = dpr;
            void resize(int width) => tester.view.physicalSize = Size(width * dpr, 844 * dpr);
            resize(from);
            tester.view.padding = tester.view.viewPadding = FakeViewPadding(top: inset * dpr);
            addTearDown(tester.view.reset);
            final renderKey = await openSubscriptionForFrames(tester, theme, subscribed: subscribed);
            final layer = tester.renderObject<RenderRepaintBoundary>(find.byKey(renderKey)).debugLayer! as OffsetLayer;
            final backCenter = tester.getCenter(find.byTooltip('Back').hitTestable());
            expect(backCenter.dy, inset + kToolbarHeight / 2);
            final close = find.descendant(of: screen, matching: find.byTooltip('Close'));

            // 고정된 버튼과 본문을 지나는 버튼을 함께 볼 수 있게 왼쪽 세로 띠만 읽는다.
            final strip = Rect.fromLTRB(backCenter.dx - 12, 0, backCenter.dx + 16, 844);
            final stride = (strip.width * dpr).round();
            Future<({int back, int cross})> strokeContrast(Offset? closeCenter) async {
              final pixels =
                  (await tester.runAsync(() async {
                    final image = await layer.toImage(strip, pixelRatio: dpr);
                    try {
                      return (await image.toByteData())!;
                    } finally {
                      image.dispose();
                    }
                  }))!;
              int contrast(double dx, double y) {
                if (y < strip.top || y >= strip.bottom) return 0;
                final row = (y * dpr).floor() * stride;
                int red(double x) => pixels.getUint8(4 * (row + ((x - strip.left) * dpr).floor()));
                final difference = red(backCenter.dx + 14) - red(backCenter.dx + dx);
                return theme == CoconutThemeVariant.light ? difference : -difference;
              }

              // 화살표의 오른쪽 가로획과 ✕의 네 대각선은 서로 구별된다. 가장 옅은 점까지 확인한다.
              final back = [
                for (final x in [2.0, 4.0, 6.0]) contrast(x, backCenter.dy),
              ].reduce(min);
              final cross =
                  closeCenter == null
                      ? 0
                      : [
                        for (final x in [-4.0, 4.0])
                          for (final y in [-4.0, 4.0]) contrast(x, closeCenter.dy + y),
                      ].reduce(min);
              return (back: back, cross: cross);
            }

            // 4ms 간격에 실제 60Hz 시각을 합쳐 383⅓~466⅔ms의 여섯 프레임도 그대로 검사한다.
            final times =
                {
                    for (var ms = 0; ms <= 520; ms += 4) ms * 1000,
                    for (var frame = 0; frame <= 31; frame++) (frame * Duration.microsecondsPerSecond / 60).round(),
                  }.toList()
                  ..sort();
            final overlaps = <String>[], outsideBar = <String>[], offCenter = <String>[], wrongGlyph = <String>[];
            Future<void> checkIcons(String direction) async {
              await tester.pump();
              var previous = 0;
              final fadedBack = <int>{}, fadedClose = <int>{};
              for (final us in times) {
                // 아이콘이 교대하는 프레임에 폴드를 펴거나 접는다.
                if (from != to && us == (direction == 'push' ? 436000 : 64000)) resize(to);
                if (us > previous) await tester.pump(Duration(microseconds: us - previous));
                previous = us;
                final center = close.evaluate().isEmpty ? null : tester.getCenter(close.first);
                final ink = await strokeContrast(center);
                final frame = '$direction $us µs';
                // 한 채널의 2단계 반올림까지 허용한다. 아주 옅은 획도 겹침에 포함한다.
                if (center != null && ink.cross > 2) {
                  if (ink.back > 2) overlaps.add(frame);
                  if (center.dy + 8 > inset + kToolbarHeight) outsideBar.add(frame);
                  if ((center - backCenter).distance > 0.5) offCenter.add(frame);
                }
                if (ink.back > 8 && ink.back < 200) fadedBack.add(ink.back);
                if (ink.cross > 8 && ink.cross < 200) fadedClose.add(ink.cross);
                final open = direction == 'push' ? us : 500000 - us;
                if (open <= 240000 && (ink.back < 200 || ink.cross > 2)) wrongGlyph.add(frame);
                if (open >= 450000 && (ink.back > 2 || ink.cross < 24)) wrongGlyph.add(frame);
                await saveM14Render(
                  tester,
                  renderKey,
                  NetworkType.mainnet,
                  '${subscribed ? 'subscriber-icons' : 'icons'}-${theme.name}-$inset${from == to ? '' : '-$from-$to'}-$direction-$us',
                );
              }
              if (fadedBack.length < 3 || fadedClose.length < 3) wrongGlyph.add('$direction 페이드 단계 부족');
            }

            await tester.tap(entry);
            await checkIcons('push');
            if (from != to) {
              resize(from);
              await tester.pumpAndSettle();
            }
            await tester.tap(close.hitTestable());
            await checkIcons('pop');
            expect(
              {'겹침': overlaps, '본문 위 ✕': outsideBar, '제자리 밖 ✕': offCenter, '아이콘 전환': wrongGlyph},
              {'겹침': isEmpty, '본문 위 ✕': isEmpty, '제자리 밖 ✕': isEmpty, '아이콘 전환': isEmpty},
            );
          },
          variant: TargetPlatformVariant.only(TargetPlatform.android),
        );
      }
    }

    testWidgets('리포트에서 직접 연 Premium 소개는 60dp 앱 바를 쓴다', (tester) async {
      final premium = FakeEntitlementService(products: _products);
      addTearDown(premium.dispose);
      await pumpPaywall(tester, premium, source: PaywallSource.report);
      expect(tester.widget<AppBar>(find.byType(AppBar)).toolbarHeight, 60);
    });

    testWidgets('restore feedback in subscription management reflects a pending payment', (tester) async {
      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.pending));
      await pumpManage(tester, premium);
      await tester.tap(find.byKey(const Key('premium-subscription-restore')));
      await tester.pump();
      expect(findText('승인을 기다리는 결제가 있어요'), findsOneWidget);
      expect(findText(t.premium.toast.nothing_to_restore), findsNothing);
      await waitToast(tester);
    });

    testWidgets('m4: 복원을 기다리는 동안 화면이 닫혀도 다른 화면의 로딩·토스트를 건드리지 않는다', (tester) async {
      final premium = _SlowPremium(initial: const PremiumState(PremiumStatus.active));
      await pumpManage(tester, premium);

      await tester.tap(find.byKey(const Key('premium-subscription-restore')));
      await tester.pump();
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('premium-subscription')), findsNothing);

      premium.gate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
      expect(findText(t.premium.toast.restored), findsNothing);
      expect(findText('open'), findsOneWidget);
    });

    testWidgets('M09: 만료된 구독에서 맞추기에 실패한 복원은 복원 실패 토스트', (tester) async {
      final premium = _RestoreFails(initial: PremiumState(PremiumStatus.expired, expiresAt: DateTime(2026, 1, 1)));
      await pumpManage(tester, premium);

      await tester.tap(find.byKey(const Key('premium-subscription-restore')));
      await tester.pump();
      expect(premium.restoreCount, 1);
      expect(findText(t.premium.toast.restore_failed), findsOneWidget);
      expect(findText(t.premium.toast.nothing_to_restore), findsNothing);
      await waitToast(tester);
    });

    testWidgets('m6: 스토어 구독 관리를 열지 못하면 경고 토스트', (tester) async {
      await pumpManage(tester, _ManageFails());

      await tester.tap(find.byKey(const Key('premium-subscription-manage')));
      await tester.pump();
      expect(findText(t.premium.toast.manage_failed), findsOneWidget);
      await waitToast(tester);
    });

    testWidgets('m5: 동작 줄이기면 확인 중 스켈레톤이 움직이지 않는다', (tester) async {
      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.verifying));
      await pumpManage(tester, premium, reduceMotion: true);

      expect(tester.widget<Shimmer>(find.byType(Shimmer)).enabled, isFalse);
    });

    testWidgets('상태별 카드: 사용 중·만료(날짜)·없음 → 페이월', (tester) async {
      final premium = FakeEntitlementService(
        products: _products,
        initial: const PremiumState(PremiumStatus.active, period: PremiumPeriod.yearly),
      );
      await pumpManage(tester, premium);
      expect(findText(t.premium.subscription.active_title), findsOneWidget);
      expect(findText(t.premium.subscription.yearly_plan), findsOneWidget);
      expect(find.byKey(const Key('premium-subscription-see-plans')), findsNothing);
      final active = find.byKey(const Key('premium-status-active'));
      final badge = tester.widget<CarePlusBadge>(find.descendant(of: active, matching: find.byType(CarePlusBadge)));
      expect(badge.active, isTrue);
      final coconut = tester.widget<CarePlusCoconut>(
        find.descendant(of: active, matching: find.byType(CarePlusCoconut)),
      );
      expect((coconut.size, coconut.glow), (20.0, true));
      expect(tester.widget<Text>(findText(t.premium.subscription.active_title)).style!.color, colors.primaryText);
      expect(
        tester.widget<Text>(findText(t.premium.subscription.yearly_plan)).style!.color,
        colors.secondaryTextStrong,
      );

      premium.emit(PremiumState(PremiumStatus.expired, expiresAt: DateTime(2026, 9, 1)));
      await tester.pump();
      expect(findText(t.premium.subscription.expired_on(date: '2026.09.01')), findsOneWidget);
      expect(findText(t.premium.subscription.resubscribe), findsOneWidget);
      expect(findText(t.premium.subscription.expired_note), findsOneWidget);

      premium.emit(const PremiumState(PremiumStatus.none));
      await tester.pump();
      expect(findText(t.premium.subscription.none_title), findsOneWidget);
      // 없음·만료는 surface r24와 정지 코코넛
      final none = tester.widget<Container>(find.byKey(const Key('premium-status-none')));
      expect((none.decoration! as BoxDecoration).borderRadius, BorderRadius.circular(24));
      expect((none.decoration! as BoxDecoration).color, colors.surface);
      expect(tester.widget<CarePlusCoconut>(find.byType(CarePlusCoconut)).glow, isFalse);
      await tester.tap(findText(t.premium.card.explore));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('premium-paywall')), findsOneWidget);
    });

    testWidgets('상태 배지는 640ms 동안 한 번만 빛나고, 갱신과 소개 왕복 뒤에도 조용하다', (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached));
      final service = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
      await tester.pumpWidget(app(service, const PremiumSubscriptionScreen()));
      await tester.pump();
      Animation<double> light() => tester.widget<CarePlusBadge>(find.byType(CarePlusBadge)).sheen!;
      await tester.pump(const Duration(milliseconds: 320));
      expect(light().value, closeTo(.5, .001));
      service.emit(const PremiumState(PremiumStatus.active, period: PremiumPeriod.yearly));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      expect(light().value, 1);
      await tester.tap(find.byType(CarePlusBadge));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('premium-subscriber-intro')), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(light().value, 1);
      service.emit(const PremiumState(PremiumStatus.none));
      await tester.pump();
      service.emit(const PremiumState(PremiumStatus.active));
      await tester.pump();
      expect(light().value, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app(service, const PremiumSubscriptionScreen(), reduceMotion: true));
      expect(tester.widget<CarePlusBadge>(find.byType(CarePlusBadge)).sheen, isNull);
      await tester.pump(const Duration(seconds: 2));
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('사용 중 카드는 스토어를 조회하지 않고 기능 소개를 열고 닫으면 구독 관리로 돌아온다', (tester) async {
      final premium = _SlowPremium(initial: const PremiumState(PremiumStatus.active), products: _products);
      await pumpManage(tester, premium, reduceMotion: true);
      await tester.tap(findText(t.premium.subscription.active_title));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('premium-subscriber-intro')), findsOneWidget);
      expect(findText(t.premium.subscription.active_title), findsOneWidget);
      expect(
        tester.widgetList<PremiumFeatureCard>(find.byType(PremiumFeatureCard)).expand((c) => c.features),
        PremiumFeature.values,
      );
      expect(findText(t.premium.paywall.compare_title), findsNothing);
      expect(findText(t.premium.paywall.plans_title), findsNothing);
      for (final part in ['bottom', 'subscribe', 'restore', 'terms', 'privacy', 'notice']) {
        expect(find.byKey(Key('premium-paywall-$part')), findsNothing);
      }
      expect(find.byKey(const Key('premium-result-purchased')), findsNothing);
      expect(premium.productLoads, 0);
      premium.emit(const PremiumState(PremiumStatus.expired));
      await tester.pump();
      expect(findText(t.premium.subscription.active_title), findsNothing);
      expect(find.byType(PremiumPaywallScreen), findsNothing);
      await tester.tap(
        find.descendant(of: find.byKey(const Key('premium-subscriber-intro')), matching: find.byTooltip('Close')).first,
      );
      await tester.pumpAndSettle();
      expect(findText(t.premium.subscription.expired_title), findsOneWidget);
    });

    testWidgets('구매 복원과 스토어 구독 관리', (tester) async {
      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
      await pumpManage(tester, premium);

      await tester.tap(find.byKey(const Key('premium-subscription-restore')));
      await tester.pump();
      expect(premium.restoreCount, 1);
      expect(findText(t.premium.toast.restored), findsOneWidget);
      await waitToast(tester);

      await tester.tap(find.byKey(const Key('premium-subscription-manage')));
      await tester.pumpAndSettle();
      expect(premium.manageCount, 1);
    });
  });

  group('앱 설정', () {
    for (final network in [NetworkType.regtest, NetworkType.mainnet]) {
      for (final locale in AppLocale.values) {
        testWidgets('M14 settings for $network in ${locale.name}', (tester) async {
          final (:service, :storeCalls) = await m14Entitlement(tester, network);
          useLocale(locale);
          usePhoneSize(tester);
          final renderKey = GlobalKey();
          if (locale == AppLocale.ko) await tester.runAsync(loadM14Fonts);
          await tester.pumpWidget(
            RepaintBoundary(key: renderKey, child: app(service, const AppSettingsScreen(), reduceMotion: true)),
          );
          await tester.pumpAndSettle();
          if (locale == AppLocale.ko) {
            await tester.ensureVisible(find.text(t.settings_screen.number_format).first);
            await tester.pumpAndSettle();
            await saveM14Render(tester, renderKey, network, 'settings');
          }
          final training = m14Training(network);
          expect(find.byKey(const Key('app-settings-premium')), training ? findsNothing : findsOneWidget);
          expect(find.byKey(const Key('app-settings-premium-debug')), training ? findsNothing : findsOneWidget);
          if (training) {
            expectNoPremiumCopy();
            expect(storeCalls, isEmpty);
          }
        });
      }
    }

    for (final network in [NetworkType.regtest, NetworkType.mainnet]) {
      testWidgets('M14 direct subscription and paywall entry for $network', (tester) async {
        final (:service, :storeCalls) = await m14Entitlement(tester, network);
        late BuildContext host;
        await tester.pumpWidget(
          app(
            service,
            Builder(
              builder: (context) {
                host = context;
                return const Scaffold();
              },
            ),
            reduceMotion: true,
          ),
        );
        final training = m14Training(network);
        final subscription = PremiumSubscriptionScreen.open(host);
        await tester.pumpAndSettle();
        expect(find.byType(PremiumSubscriptionScreen), training ? findsNothing : findsOneWidget);
        if (!training) Navigator.of(host).pop();
        await tester.pumpAndSettle();
        await subscription;

        final paywall = PremiumPaywallScreen.open(host, source: PaywallSource.guideStep2);
        await tester.pumpAndSettle();
        expect(find.byType(PremiumPaywallScreen), training ? findsNothing : findsOneWidget);
        if (!training) Navigator.of(host).pop();
        await tester.pumpAndSettle();
        expect(await paywall, isFalse);
        if (training) {
          await PremiumSubscriberIntroScreen.open(host, source: PaywallSource.subscription);
          await tester.pumpAndSettle();
          expect(find.byType(PremiumSubscriberIntroScreen), findsNothing);
          expect(await restorePremiumPurchases(host, service), isFalse);
          expect(storeCalls, isEmpty);
        }
      });
    }

    test('설정 상태는 활성화 안내와 승인 대기·확인 중을 구분한다', () {
      expect(premiumStatusLabel(const PremiumState(PremiumStatus.none)), '활성화하기');
      expect(premiumStatusLabel(const PremiumState(PremiumStatus.expired)), '활성화하기');
      expect(premiumStatusLabel(const PremiumState(PremiumStatus.active)), '활성화됨');
      expect(premiumStatusLabel(const PremiumState(PremiumStatus.pending)), '승인 대기');
      expect(premiumStatusLabel(const PremiumState(PremiumStatus.verifying)), '확인 중');
    });

    testWidgets('Premium 줄과 강제 켜기는 EntitlementService가 있을 때만', (tester) async {
      await tester.pumpWidget(app(null, const AppSettingsScreen()));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app-settings-premium')), findsNothing);
      expect(find.byKey(const Key('app-settings-premium-debug')), findsNothing);

      final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
      await tester.pumpWidget(app(premium, const AppSettingsScreen()));
      await tester.pumpAndSettle();
      final row = find.byKey(const Key('app-settings-premium'));
      expect(find.descendant(of: row, matching: findText('Coconut Care+')), findsOneWidget);
      expect(find.descendant(of: row, matching: find.byType(PremiumMark)), findsOneWidget);
      expect(find.descendant(of: row, matching: findText(t.premium.subscription.active)), findsOneWidget);
      // 사용 중이면 premiumText, 그 밖에는 다른 행과 같은 상태 색상.
      SingleButton rowButton() =>
          tester.widget<SingleButton>(find.descendant(of: row, matching: find.byType(SingleButton)));
      expect(
        tester.widget<Text>(find.descendant(of: row, matching: findText(t.premium.subscription.active))).style!.color,
        colors.premiumText,
      );
      expect(rowButton().isVerticalSubtitle, isFalse);
      final statusText = find.descendant(of: row, matching: findText(t.premium.subscription.active));
      final mark = find.descendant(of: row, matching: find.byType(PremiumMark));
      final arrow = find.descendant(of: row, matching: find.byIcon(Icons.keyboard_arrow_right_rounded));
      await tester.ensureVisible(row);
      expect(tester.getSize(mark), const Size(20, 20));
      final activeHeight = tester.getSize(row).height;
      final semantics = tester.ensureSemantics();
      expect(
        find.descendant(of: row, matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.onTap != null)),
        findsOneWidget,
      );
      semantics.dispose();
      for (final target in [
        mark,
        find.descendant(of: row, matching: findText(t.premium.settings_name)),
        statusText,
        arrow,
      ]) {
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(find.byType(PremiumSubscriptionScreen), findsOneWidget);
        expect(find.byType(PremiumSubscriberIntroScreen), findsNothing);
        Navigator.of(tester.element(find.byType(PremiumSubscriptionScreen))).pop();
        await tester.pumpAndSettle();
      }
      premium.emit(const PremiumState(PremiumStatus.none));
      await tester.pump();
      final status = find.descendant(of: row, matching: findText(t.premium.subscription.not_subscribed));
      expect(tester.getSize(mark), const Size(20, 20));
      expect(tester.getSize(row).height, activeHeight);
      expect(tester.widget<Text>(status).style!.color, colors.tertiaryText);
      final chevron = find.descendant(of: row, matching: find.byIcon(Icons.keyboard_arrow_right_rounded));
      expect(tester.getCenter(status).dy, closeTo(tester.getCenter(chevron).dy, 1));
      expect(tester.getTopLeft(chevron).dx - tester.getTopRight(status).dx, lessThanOrEqualTo(8));

      // 테스트는 디버그 빌드라 강제 켜기가 보인다(메인넷 릴리즈 조건은 서비스 테스트에서 고정)
      final toggle = find.descendant(
        of: find.byKey(const Key('app-settings-premium-debug')),
        matching: find.byType(CoconutSwitch),
      );
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(premium.debugOverride, isTrue);

      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('premium-subscription')), findsOneWidget);
    });
  });

  group('실제 글꼴로 본 앱 설정의 구독 행', () {
    setUpAll(() async {
      for (final family in ['Pretendard', 'SpaceGrotesk']) {
        await (FontLoader(family)
              ..addFont(rootBundle.load('assets/fonts/$family-Regular.ttf'))
              ..addFont(rootBundle.load('assets/fonts/$family-Bold.ttf')))
            .load();
      }
      await loadCjkTestFont();
      await loadThaiTestFont();
    });

    for (final locale in AppLocale.values) {
      testWidgets('${locale.name}: 상품명의 각 단어를 온전히 표시하고 폭에 따라 상태를 배치한다', (tester) async {
        useLocale(locale);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final premium = FakeEntitlementService();
        addTearDown(premium.dispose);
        final theme = withThaiFontFallback(
          buildCoconutThemeData(variant: CoconutThemeVariant.light),
          before: [cjkTestFontFamily],
        );
        final row = find.byKey(const Key('app-settings-premium'));
        final title = find.descendant(of: row, matching: findText(t.premium.settings_name));
        final arrow = find.descendant(of: row, matching: find.byIcon(Icons.keyboard_arrow_right_rounded));
        for (final size in [const Size(393, 852), const Size(320, 568)]) {
          tester.view.physicalSize = size;
          for (final scale in [1.0, 1.15, 1.25, 1.3, 2.0]) {
            await tester.pumpWidget(app(premium, const AppSettingsScreen(), textScale: scale, theme: theme));
            await tester.ensureVisible(row);
            for (final status in PremiumStatus.values) {
              premium.emit(PremiumState(status));
              await tester.pumpAndSettle();
              final reason = '${locale.name} $size ×$scale ${status.name}';
              final label = find.descendant(of: row, matching: findText(premiumStatusLabel(premium.state.value)));
              final name = tester.renderObject<RenderParagraph>(title);
              final state = tester.renderObject<RenderParagraph>(label);
              final titleRect = tester.getRect(title);
              final statusRect = tester.getRect(label);
              expect(name.getTransformTo(null).storage[0], closeTo(1, .001), reason: reason);
              expect(name.didExceedMaxLines, isFalse, reason: reason);
              for (final word in RegExp(r'\S+').allMatches(name.text.toPlainText())) {
                final boxes = name.getBoxesForSelection(TextSelection(baseOffset: word.start, extentOffset: word.end));
                expect(boxes.map((box) => box.top).toSet(), hasLength(1), reason: reason);
              }
              final available = tester.getTopLeft(arrow).dx - titleRect.left;
              final needed =
                  name.getMaxIntrinsicWidth(double.infinity) + 8 + state.getMaxIntrinsicWidth(double.infinity);
              expect(statusRect.top >= titleRect.bottom - .01, needed > available + .01, reason: reason);
              expect(tester.takeException(), isNull, reason: reason);
            }
          }
        }
      });
    }
  });

  // 실제 글꼴로 재야 한다(테스트 기본 글꼴은 글자마다 1em이라 라틴 문자가 실제보다 훨씬 넓다). 다른 테스트에 영향이 없게 맨 끝에서 불러온다
  group('정책: 버튼 위 갱신 줄(320dp, 실제 글꼴)', () {
    setUpAll(() async {
      final font =
          FontLoader('Pretendard')
            ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.ttf'))
            ..addFont(rootBundle.load('assets/fonts/Pretendard-Bold.ttf'));
      await font.load();
    });

    for (final (locale, expected) in [
      (AppLocale.ko, '월간보다 33% 저렴'),
      (AppLocale.en, '33% less than monthly'),
      (AppLocale.ja, '月額プランより33%お得'),
      (AppLocale.es, '33\u00a0% menos que el plan mensual'),
      (AppLocale.de, '33\u00a0% günstiger als monatlich'),
    ]) {
      testWidgets('${locale.name}: 할인은 연간 카드에서만, 320dp·글자 2배에서도 줄바꿈하여 표시', (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        LocaleSettings.setLocaleSync(locale);
        await pumpPaywall(
          tester,
          FakeEntitlementService(
            products: [
              _product(PremiumPeriod.yearly, 'annual-store-price', rawPrice: 24, currencyCode: 'USD', trialDays: 7),
              _product(PremiumPeriod.monthly, 'monthly-store-price', rawPrice: 3, currencyCode: 'USD'),
            ],
          ),
          textScale: 2,
        );
        final label = find.byKey(const Key('premium-plan-yearly-discount'));
        await tester.ensureVisible(label);
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(label).data, expected);
        expect(find.descendant(of: find.byKey(const Key('premium-plan-yearly')), matching: label), findsOneWidget);
        expect(
          find.descendant(of: find.byKey(const Key('premium-plan-monthly')), matching: find.text(expected)),
          findsNothing,
        );
        expect(
          find.descendant(of: find.byKey(const Key('premium-paywall-bottom')), matching: find.text(expected)),
          findsNothing,
        );
        final card = tester.getRect(find.byKey(const Key('premium-plan-yearly')));
        final text = tester.getRect(label);
        expect(card.contains(text.topLeft) && card.contains(text.bottomRight), isTrue);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('비교할 숫자 가격이 없으면 할인 문구 없이 기존 가격과 구매 선택을 유지', (tester) async {
      await pumpPaywall(tester, FakeEntitlementService(products: _products));
      expect(find.byKey(const Key('premium-plan-yearly-discount')), findsNothing);
      expect(find.text(_products.first.price), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('premium-plan-monthly')));
      await tester.tap(find.byKey(const Key('premium-plan-monthly')));
      await tester.pumpAndSettle();
      expect(planRing(tester, PremiumPeriod.monthly), colors.mainnetLogoGradient);
      expect(tester.takeException(), isNull);
    });

    for (final locale in AppLocale.values) {
      for (final (size, scale) in [(const Size(393, 852), 1.0), (const Size(320, 568), 2.0)]) {
        testWidgets('${locale.name} ${size.width.toInt()}x$scale: 환영 화면(구독 경로)은 넘치지 않고, 끝까지 내리면 안내가 버튼 위에 보인다', (
          tester,
        ) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          LocaleSettings.setLocaleSync(locale);
          final result = await pumpPaywall(tester, FakeEntitlementService(products: _products), textScale: scale);
          await tester.tap(findText(t.premium.paywall.subscribe));
          await tester.pumpAndSettle();
          final page = find.byKey(const Key('premium-result-purchased'));
          final button = find.byKey(const Key('safety-result-button'));
          expect(page, findsOneWidget);
          expect(tester.takeException(), isNull);

          final scroll =
              tester
                  .state<ScrollableState>(find.descendant(of: page, matching: find.byType(Scrollable)).first)
                  .position;
          // 한국어와 영어는 기본 글자 크기에서 스크롤 없이 다 보인다(다른 언어는 이 시험에 글꼴이 없어 폭이 다르다)
          if (scale == 1 && (locale == AppLocale.ko || locale == AppLocale.en)) expect(scroll.maxScrollExtent, 0);
          scroll.jumpTo(scroll.maxScrollExtent);
          await tester.pump();
          for (final finder in [
            find.byKey(const Key('premium-result-features')),
            find.byKey(const Key('premium-result-rescue-hint')),
          ]) {
            final rect = tester.getRect(finder);
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(size.width));
          }
          expect(
            tester.getRect(find.byKey(const Key('premium-result-rescue-hint'))).bottom,
            lessThanOrEqualTo(tester.getRect(button).top),
          );
          expect(tester.takeException(), isNull);

          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(result.value, isTrue);
        });
      }
    }

    /// 그려진 RichText와 같은 글·글꼴·배율·너비로 줄 수를 센다
    int lineCount(WidgetTester tester, Finder finder) {
      final rich = tester.widget<RichText>(find.descendant(of: finder, matching: find.byType(RichText)));
      final painter = TextPainter(
        text: rich.text,
        textAlign: rich.textAlign,
        textDirection: TextDirection.ltr,
        textScaler: rich.textScaler,
      )..layout(maxWidth: tester.getSize(finder).width);
      return painter.computeLineMetrics().length;
    }

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      for (final locale in AppLocale.values) {
        testWidgets(
          '${locale.name}: 플랜·갱신 줄은 1배 두 줄, 1.3배 네 줄 이내로 버튼 위에 보이고, 2배도 1.3배와 같은 높이(상한)',
          variant: TargetPlatformVariant.only(platform),
          (tester) async {
            tester.view.physicalSize = const Size(320, 640);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            LocaleSettings.setLocaleSync(locale);
            final store = platform == TargetPlatform.android ? 'Google Play' : 'App Store';
            final blockHeights = <double, double>{};

            for (final (scale, maxLines) in [(1.0, 2), (1.3, 4), (2.0, 4)]) {
              await pumpPaywall(tester, FakeEntitlementService(products: _products), textScale: scale);
              final line = find.byKey(const Key('premium-paywall-selected-plan'));
              expect(planText(tester).split('\n').last, t.premium.paywall.renew_line(store: store));
              expect(lineCount(tester, line), lessThanOrEqualTo(maxLines), reason: '$scale');
              final rect = tester.getRect(line);
              expect(rect.top, greaterThanOrEqualTo(0));
              expect(
                rect.bottom,
                lessThanOrEqualTo(tester.getRect(find.byKey(const Key('premium-paywall-subscribe'))).top),
              );
              blockHeights[scale] = tester.getSize(find.byKey(const Key('premium-paywall-bottom'))).height;
              expect(tester.takeException(), isNull);
              await tester.pumpWidget(const SizedBox()); // 다음 배율은 새 화면 스택에서
            }
            // 2.0배·320dp에서도 고정 묶음은 1.3배 그대로라 본문 창이 남는다(전에는 화면의 54%)
            expect(blockHeights[2.0], moreOrLessEquals(blockHeights[1.3]!));
            // 가장 긴 de·es에서 46%(상한 전 54%)
            expect(blockHeights[2.0]! / 640, lessThan(0.5), reason: '${blockHeights[2.0]}');
          },
        );
      }
    }
  });

  // T5-05: 페이월은 연 곳(source)과 상품 상태(stage)로 남는다. 가격·결제 정보는 보내지 않는다
  group('analytics: paywall', () {
    List<(String, Map<String, Object>)> paywallViews(ScreenViewRecorder recorder) => [
      for (final view in recorder.views)
        if (view.$1 == '/premium/paywall') view,
    ];

    testWidgets('analytics: products load → loading, then ready, with the source', (tester) async {
      final recorder = ScreenViewRecorder();
      await pumpPaywall(
        tester,
        FakeEntitlementService(products: _products),
        source: PaywallSource.whCard,
        recorder: recorder,
      );
      expect(paywallViews(recorder).map((view) => view.$2), [
        {'source': 'whCard', 'stage': 'loading'},
        {'source': 'whCard', 'stage': 'ready'},
      ]);
    });

    testWidgets('analytics: no store → loading, then unavailable', (tester) async {
      final recorder = ScreenViewRecorder();
      await pumpPaywall(
        tester,
        FakeEntitlementService(isAvailable: false, products: _products),
        source: PaywallSource.guideStep2,
        recorder: recorder,
      );
      expect(paywallViews(recorder).map((view) => view.$2), [
        {'source': 'guideStep2', 'stage': 'loading'},
        {'source': 'guideStep2', 'stage': 'unavailable'},
      ]);
    });

    testWidgets('analytics: the subscription screen opens the paywall with source subscription', (tester) async {
      final recorder = ScreenViewRecorder();
      await tester.pumpWidget(
        app(
          FakeEntitlementService(products: _products, initial: const PremiumState(PremiumStatus.none)),
          Builder(
            builder:
                (context) => Scaffold(
                  body: TextButton(onPressed: () => PremiumSubscriptionScreen.open(context), child: const Text('open')),
                ),
          ),
          recorder: recorder,
        ),
      );
      await tester.tap(findText('open'));
      await tester.pumpAndSettle();
      await tester.tap(findText(t.premium.card.explore));
      await tester.pumpAndSettle();
      expect(paywallViews(recorder).map((view) => view.$2['source']).toSet(), {'subscription'});
    });
  });
}
