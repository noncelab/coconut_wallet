import 'dart:async';
import 'dart:convert';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/premium/iap_entitlement_service.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';

enum _Order { visible, covered, beforeDeadline, afterDeadline, reopened }

class _Store extends Fake implements InAppPurchase {
  final updates = StreamController<List<PurchaseDetails>>.broadcast();
  final checkouts = <PurchaseParam>[];
  var monthlyPrice = '₩4,900';
  var lookups = 0;
  var failNextLookup = false;
  Completer<List<PurchaseDetails>>? nextReply;
  List<PurchaseDetails> owned = [];

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => updates.stream;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<void> restorePurchases({String? applicationUserName}) async {
    lookups++;
    if (failNextLookup) {
      failNextLookup = false;
      throw StateError('The local receipt was temporarily unavailable');
    }
    final reply = nextReply;
    nextReply = null;
    updates.add(reply == null ? owned : await reply.future);
  }

  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) async {
    checkouts.add(purchaseParam);
    return true;
  }

  @override
  Future<void> completePurchase(PurchaseDetails purchase) async {}

  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> identifiers) async => ProductDetailsResponse(
    productDetails:
        identifiers.contains('coconut_premium')
            ? GooglePlayProductDetails.fromProductDetails(
              ProductDetailsWrapper(
                description: '',
                name: 'Coconut Premium',
                productId: 'coconut_premium',
                productType: ProductType.subs,
                title: 'Coconut Premium',
                subscriptionOfferDetails: [
                  _plan('yearly', '₩39,000', 39000000000, 'P1Y'),
                  _plan('yearly', '₩39,000', 39000000000, 'P1Y', trial: true),
                  _plan('monthly', monthlyPrice, 4900000000, 'P1M'),
                ],
              ),
            )
            : [
              for (final config in kAppStorePremiumProducts)
                ProductDetails(
                  id: config.storeId,
                  title: 'Coconut Premium',
                  description: '',
                  price: monthlyPrice,
                  rawPrice: 4900,
                  currencyCode: 'KRW',
                ),
            ],
    notFoundIDs: [],
  );
}

SubscriptionOfferDetailsWrapper _plan(String id, String price, int micros, String period, {bool trial = false}) =>
    SubscriptionOfferDetailsWrapper(
      basePlanId: id,
      offerId: trial ? 'free-trial' : null,
      offerTags: const [],
      offerIdToken: id,
      pricingPhases: [
        if (trial)
          const PricingPhaseWrapper(
            billingCycleCount: 1,
            billingPeriod: 'P1W',
            formattedPrice: '₩0',
            priceAmountMicros: 0,
            priceCurrencyCode: 'KRW',
            recurrenceMode: RecurrenceMode.finiteRecurring,
          ),
        PricingPhaseWrapper(
          billingCycleCount: 0,
          billingPeriod: period,
          formattedPrice: price,
          priceAmountMicros: micros,
          priceCurrencyCode: 'KRW',
          recurrenceMode: RecurrenceMode.infiniteRecurring,
        ),
      ],
    );

PurchaseDetails _play(PurchaseStatus status) =>
    GooglePlayPurchaseDetails.fromPurchase(
      PurchaseWrapper(
        orderId: 'test-order',
        packageName: 'onl.coconut.wallet',
        purchaseTime: 0,
        purchaseToken: 'test-monthly-token',
        signature: '',
        products: const ['coconut_premium'],
        isAutoRenewing: true,
        originalJson: '{}',
        isAcknowledged: true,
        purchaseState: status == PurchaseStatus.pending ? PurchaseStateWrapper.pending : PurchaseStateWrapper.purchased,
      ),
    ).single..status = status;

PurchaseDetails _ios(PurchaseStatus status) => PurchaseDetails(
  purchaseID: 'test-transaction',
  productID: 'coconut_premium_monthly',
  verificationData: PurchaseVerificationData(
    localVerificationData: jsonEncode({
      'expiresDate': DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch,
    }),
    serverVerificationData: 'test-receipt',
    source: 'app_store',
  ),
  transactionDate: '0',
  status: status,
);

final _paywall = find.byKey(const Key('premium-paywall'));
final _subscribe = find.byKey(const Key('premium-paywall-subscribe'));
final _restore = find.byKey(const Key('premium-paywall-restore'));
final _monthly = find.byKey(const Key('premium-plan-monthly'));
final _yearly = find.byKey(const Key('premium-plan-yearly'));
final _purchased = find.byKey(const Key('premium-result-purchased'));
final _pending = find.byKey(const Key('premium-result-pending'));
final _loader = find.byType(FullscreenLoadingIndicator);

class _Flow {
  _Flow(this.tester, {bool failStartup = false, List<PurchaseDetails> owned = const []}) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    store.failNextLookup = failStartup;
    store.owned = owned;
    premium = InAppPurchaseEntitlementService(
      iap: store,
      restoreSettle: Duration.zero,
      appStoreSync: () {
        syncs++;
        return sync.future;
      },
    );
  }

  final WidgetTester tester;
  final store = _Store();
  final sync = Completer<void>();
  final navigator = GlobalKey<NavigatorState>();
  final results = <bool>[];
  late final InAppPurchaseEntitlementService premium;
  var syncs = 0;

  Future<void> mount() async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<EntitlementService>.value(value: premium),
          Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
        ],
        child: MaterialApp(
          navigatorKey: navigator,
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.light),
          home: Builder(
            builder:
                (context) => Scaffold(
                  body: TextButton(
                    onPressed: () async => results.add(await PremiumPaywallScreen.open(context, source: PaywallSource.guideStep2)),
                    child: const Text('open'),
                  ),
                ),
          ),
        ),
      ),
    );
    await drain();
    await open();
  }

  Future<void> drain([Duration elapsed = Duration.zero]) async {
    await tester.pump(elapsed);
    for (var i = 0; i < 5; i++) {
      await tester.pump(Duration.zero);
    }
  }

  Future<void> animate() async {
    await drain();
    await drain(const Duration(milliseconds: 450));
  }

  Future<void> open() async {
    await tester.tap(find.text('open'));
    await animate();
  }

  Future<void> close() async {
    navigator.currentState!.pop();
    await animate();
    expect(results, [false]);
  }

  Future<void> reopen() async {
    await close();
    await open();
  }

  Future<void> cover() async {
    for (final name in ['Home insight', 'Goal amount']) {
      unawaited(
        navigator.currentState!.push<void>(
          MaterialPageRoute(builder: (_) => Scaffold(body: Text(name))),
        ),
      );
      await animate();
    }
  }

  Future<void> uncover() async {
    expect(find.text('Goal amount'), findsOneWidget);
    expect(_purchased, findsNothing);
    expect(_pending, findsNothing);
    navigator.currentState!.pop();
    await animate();
    expect(find.text('Home insight'), findsOneWidget);
    expect(_purchased, findsNothing);
    expect(_pending, findsNothing);
    navigator.currentState!.pop();
    await animate();
  }

  Future<void> tapPlan(Finder card) async {
    await tester.ensureVisible(card);
    await animate();
    await tester.tap(card);
    await animate();
  }

  Future<void> checkout({bool annual = false}) async {
    if (!annual) await tapPlan(_monthly);
    await tester.tap(_subscribe);
    await drain();
    expect(store.checkouts, hasLength(1));
  }

  String get summary =>
      tester.widget<Text>(find.byKey(const Key('premium-paywall-selected-plan'))).textSpan!.toPlainText().replaceAll(
        '\u2060',
        '',
      );

  InlineActionButton get cta => tester.widget<InlineActionButton>(_subscribe);

  void expectSubmitted({bool canCheck = false, bool annual = false}) {
    expect(summary, contains(annual ? '₩39,000' : '₩4,900'));
    expect(tester.widget<ShrinkAnimationButton>(annual ? _monthly : _yearly).isActive, isFalse);
    if (canCheck) {
      expect(cta.text, t.premium.paywall.check_purchase);
    } else {
      expect(_loader, findsOneWidget);
    }
  }

  void play(PurchaseStatus status) {
    store.owned = switch (status) {
      PurchaseStatus.purchased => [_play(PurchaseStatus.restored)],
      PurchaseStatus.pending => [_play(PurchaseStatus.pending)..status = PurchaseStatus.restored],
      _ => [],
    };
    store.updates.add([_play(status)]);
  }

  Future<void> success({bool reopened = false}) async {
    await animate();
    await animate();
    expect(_purchased, findsOneWidget);
    expect(results, reopened ? [false] : isEmpty);
    await tester.tap(find.text(t.confirm));
    await animate();
    await animate();
    expect(results, reopened ? [false, true] : [true]);
    expect(_paywall, findsNothing);
  }

  Future<void> dispose() async {
    await tester.pumpWidget(const SizedBox.shrink());
    premium.dispose();
    if (!sync.isCompleted) sync.complete();
    unawaited(store.updates.close());
    await drain(const Duration(seconds: 4));
  }
}

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  setUpAll(() => VisibilityDetectorController.instance.updateInterval = Duration.zero);
  tearDownAll(() => VisibilityDetectorController.instance.updateInterval = const Duration(milliseconds: 500));
  setUp(() async {
    NetworkType.setNetworkType(NetworkType.mainnet);
    LocaleSettings.setLocaleSync(AppLocale.ko);
    SharedPreferences.setMockInitialValues({});
    await SharedPrefsRepository().init();
  });

  for (final order in _Order.values) {
    testWidgets('W4 purchase start · ${order.name}', variant: android, (tester) async {
      final flow = _Flow(tester);
      try {
        await flow.mount();
        if (order == _Order.covered) {
          await flow.cover();
          final monthly = (await flow.premium.loadProducts()).last;
          unawaited(flow.premium.purchase(monthly));
          await flow.drain();
          expect(flow.store.checkouts, hasLength(1));
          await flow.uncover();
        } else {
          await flow.checkout();
        }
        if (order == _Order.beforeDeadline) await flow.drain(const Duration(seconds: 19));
        if (order == _Order.afterDeadline || order == _Order.reopened) {
          await flow.drain(const Duration(seconds: 20));
        }
        if (order == _Order.reopened) {
          flow.store.monthlyPrice = '₩5,900';
          await flow.reopen();
          expect(find.text('₩4,900'), findsOneWidget);
          expect(find.text('₩5,900'), findsNothing);
        }
        flow.expectSubmitted(canCheck: order == _Order.afterDeadline || order == _Order.reopened);
        if (order == _Order.reopened) {
          await flow.tapPlan(_yearly);
          flow.expectSubmitted(canCheck: true);
          await tester.tap(_subscribe);
          await flow.drain();
          expect(flow.store.checkouts, hasLength(1));
          expect(
            (flow.store.checkouts.single.productDetails as GooglePlayProductDetails).offerToken,
            'monthly',
          );
          flow.play(PurchaseStatus.purchased);
          await flow.success(reopened: true);
        }
      } finally {
        await flow.dispose();
      }
    });

    for (final event in [PurchaseStatus.purchased, PurchaseStatus.pending, PurchaseStatus.canceled]) {
      testWidgets('W4 Play ${event.name} · ${order.name}', variant: android, (tester) async {
        final flow = _Flow(tester);
        try {
          await flow.mount();
          await flow.checkout();
          if (order == _Order.beforeDeadline) await flow.drain(const Duration(seconds: 19));
          if (order == _Order.afterDeadline || order == _Order.covered || order == _Order.reopened) {
            await flow.drain(const Duration(seconds: 20));
          }
          if (order == _Order.covered) await flow.cover();
          if (order == _Order.reopened) await flow.close();
          if (event == PurchaseStatus.pending && order == _Order.afterDeadline) {
            flow.store.owned = [_play(PurchaseStatus.pending)..status = PurchaseStatus.restored];
            await tester.tap(_subscribe);
          } else {
            flow.play(event);
          }
          await flow.animate();
          if (order == _Order.reopened) await flow.open();
          if (order == _Order.covered) await flow.uncover();
          switch (event) {
            case PurchaseStatus.purchased:
              await flow.success(reopened: order == _Order.reopened);
            case PurchaseStatus.pending:
              expect(flow.premium.state.value.status, PremiumStatus.pending);
              if (order == _Order.reopened) {
                flow.expectSubmitted(canCheck: true);
                await tester.tap(_subscribe);
                await flow.drain();
                expect(flow.store.checkouts, hasLength(1));
              } else {
                expect(_pending, findsOneWidget);
              }
            case PurchaseStatus.canceled:
              expect(_loader, findsNothing);
              expect(_purchased, findsNothing);
              expect(_pending, findsNothing);
              expect(flow.cta.isActive, isTrue);
              expect(tester.widget<ShrinkAnimationButton>(_yearly).isActive, isTrue);
              expect(find.text(t.premium.toast.failed), findsNothing);
            case PurchaseStatus.restored:
            case PurchaseStatus.error:
              fail('Unexpected test purchase status');
          }
          expect(flow.store.checkouts, hasLength(1));
        } finally {
          await flow.dispose();
        }
      });
    }

    for (final resume in [false, true]) {
      testWidgets('W4 ${resume ? 'resume lookup' : 'iOS purchase event'} · ${order.name}', variant: ios, (tester) async {
        final flow = _Flow(tester);
        try {
          await flow.mount();
          final owned = [_ios(PurchaseStatus.restored)];
          flow.store.owned = owned;
          final delayed = order == _Order.beforeDeadline || order == _Order.afterDeadline;
          final reply = delayed ? Completer<List<PurchaseDetails>>() : null;
          flow.store.nextReply = reply;
          if (order == _Order.covered) await flow.cover();
          if (order == _Order.reopened) await flow.close();
          if (resume) {
            flow.premium.didChangeAppLifecycleState(AppLifecycleState.resumed);
          } else {
            flow.store.updates.add([_ios(PurchaseStatus.purchased)]);
          }
          await flow.drain();
          if (reply != null) {
            await flow.drain(Duration(seconds: order == _Order.afterDeadline ? 11 : 9));
            expect(flow.premium.state.value.isActive, isFalse);
            expect(_purchased, findsNothing);
            // After timeout the old response is discarded and a fresh lookup supplies the owned receipt.
            reply.complete(order == _Order.afterDeadline ? [] : owned);
          }
          await flow.animate();
          if (order == _Order.reopened) await flow.open();
          if (order == _Order.covered) await flow.uncover();
          await flow.success(reopened: order == _Order.reopened);
          expect(flow.syncs, 0);
          expect(flow.store.checkouts, isEmpty);
          expect(flow.store.lookups, order == _Order.afterDeadline ? 3 : 2);
        } finally {
          await flow.dispose();
        }
      });
    }

    testWidgets('W4 iOS restore sync · ${order.name}', variant: ios, (tester) async {
      final flow = _Flow(tester, failStartup: order == _Order.afterDeadline);
      try {
        await flow.mount();
        final initialLookups = flow.store.lookups;
        await tester.tap(_restore);
        await flow.drain();
        if (order == _Order.covered) await flow.cover();
        if (order == _Order.reopened) await flow.close();
        if (order == _Order.beforeDeadline) await flow.drain(const Duration(seconds: 29));
        if (order == _Order.afterDeadline) {
          await flow.drain(const Duration(seconds: 30));
          expect(_loader, findsNothing);
          expect(find.text(t.premium.toast.restore_failed), findsNothing);
          await flow.drain(const Duration(seconds: 15));
        }
        expect(flow.store.lookups, initialLookups);
        flow.store.owned = [_ios(PurchaseStatus.restored)];
        if (order == _Order.afterDeadline) {
          flow.sync.completeError(PlatformException(code: 'storekit2_failed_to_sync_to_app_store'));
        } else {
          flow.sync.complete();
        }
        await flow.animate();
        expect(flow.store.lookups, initialLookups + 1);
        if (order == _Order.reopened) await flow.open();
        if (order == _Order.covered) await flow.uncover();
        await flow.success(reopened: order == _Order.reopened);
        expect(flow.syncs, 1);
      } finally {
        await flow.dispose();
      }
    });
  }

  testWidgets('W4 late successful App Store sign-in returns success to the guide', variant: ios, (tester) async {
    final flow = _Flow(tester);
    try {
      await flow.mount();
      await tester.tap(_restore);
      await flow.drain(const Duration(seconds: 30));
      expect(_loader, findsNothing);
      expect(find.text(t.premium.toast.restore_failed), findsNothing);
      expect(find.text('App Store에서 구독을 확인하고 있어요.\n확인되면 자동으로 복원돼요.'), findsOneWidget);
      await flow.drain(const Duration(seconds: 15));
      flow.store.owned = [_ios(PurchaseStatus.restored)];
      flow.sync.complete();
      await flow.success();
      expect(flow.store.lookups, 2);
    } finally {
      await flow.dispose();
    }
  });

  testWidgets('W4 the Play checkout window is outside the foreground wait', variant: android, (tester) async {
    final flow = _Flow(tester);
    try {
      await flow.mount();
      await flow.checkout();
      await flow.drain(const Duration(seconds: 4));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await flow.drain(const Duration(seconds: 30));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await flow.drain(const Duration(seconds: 19));
      flow.expectSubmitted();
      await flow.drain(const Duration(seconds: 1));
      expect(_loader, findsNothing);
      flow.expectSubmitted(canCheck: true);
      expect(find.text(t.premium.toast.purchase_verifying), findsOneWidget);
    } finally {
      await flow.dispose();
    }
  });

  testWidgets('W4 the annual price stays locked above Check purchase', variant: android, (tester) async {
    final flow = _Flow(tester);
    try {
      await flow.mount();
      await flow.checkout(annual: true);
      await flow.drain(const Duration(seconds: 20));
      await flow.tapPlan(_monthly);
      flow.expectSubmitted(canCheck: true, annual: true);
      await tester.tap(_subscribe);
      await flow.drain();
      expect(flow.store.checkouts, hasLength(1));
      flow.play(PurchaseStatus.canceled);
      await flow.animate();
      await flow.tapPlan(_monthly);
      expect(flow.summary, contains('₩4,900'));
    } finally {
      await flow.dispose();
    }
  });

  testWidgets('W4 help closes before the purchase result returns success', variant: android, (tester) async {
    final flow = _Flow(tester);
    try {
      await flow.mount();
      await flow.checkout();
      await flow.drain(const Duration(seconds: 20));
      await flow.drain(const Duration(seconds: 4));
      await flow.tapPlan(find.byKey(const Key('premium-paywall-help')));
      final help = find.byKey(const Key('help-channel-discord'), skipOffstage: false);
      expect(help, findsOneWidget);
      flow.play(PurchaseStatus.purchased);
      await flow.success();
      expect(help, findsNothing);
    } finally {
      await flow.dispose();
    }
  });

  testWidgets('W4 approval supersedes an open approval-pending result', variant: android, (tester) async {
    final flow = _Flow(tester);
    try {
      await flow.mount();
      await flow.checkout();
      flow.play(PurchaseStatus.pending);
      await flow.animate();
      expect(_pending, findsOneWidget);
      flow.play(PurchaseStatus.purchased);
      await flow.animate();
      expect(_pending, findsOneWidget);
      await tester.tap(find.text(t.confirm));
      await flow.success();
    } finally {
      await flow.dispose();
    }
  });

  for (final recorded in [true, false]) {
    testWidgets('Final W4: Play pending startup with ${recorded ? 'a recorded' : 'an unknown'} plan', variant: android, (
      tester,
    ) async {
      if (recorded) {
        final first = _Flow(tester);
        try {
          await first.mount();
          await first.checkout();
          first.play(PurchaseStatus.pending);
          await tester.pumpAndSettle();
          expect(_pending, findsOneWidget);
        } finally {
          await first.dispose();
        }
      }

      final restarted = _Flow(tester, owned: [_play(PurchaseStatus.pending)..status = PurchaseStatus.restored]);
      try {
        await restarted.mount();
        expect(restarted.premium.state.value.status, PremiumStatus.pending);
        expect(find.byKey(const Key('premium-paywall-pending')), findsOneWidget);
        expect(find.text(t.premium.subscription.monthly_plan), recorded ? findsOneWidget : findsNothing);
        expect(find.byKey(const Key('premium-paywall-selected-plan')), findsNothing);
        expect(_yearly, findsNothing);
        expect(_monthly, findsNothing);
        expect(find.text(t.premium.paywall.start_trial), findsNothing);
        expect(restarted.cta.text, t.premium.paywall.check_purchase);
        expect(restarted.store.checkouts, isEmpty);
      } finally {
        await restarted.dispose();
      }
    });
  }

  for (final restarted in [false, true]) {
    testWidgets(
      'W4 review 5: Restore purchases reports an ended Play order ${restarted ? 'after restart' : 'in the same session'}',
      variant: android,
      (tester) async {
        final flow = _Flow(
          tester,
          owned:
              restarted
                  ? [
                    _play(PurchaseStatus.pending)
                      ..status = PurchaseStatus.restored,
                  ]
                  : [],
        );
        try {
          await flow.mount();
          if (!restarted) {
            await flow.checkout();
            flow.play(PurchaseStatus.pending);
            await tester.pumpAndSettle();
            expect(_pending, findsOneWidget);
            await tester.tap(find.text(t.confirm));
            await tester.pumpAndSettle();
            await flow.open();
          }
          expect(flow.premium.state.value.status, PremiumStatus.pending);
          expect(flow.cta.text, t.premium.paywall.check_purchase);
          final lookups = flow.store.lookups;

          flow.store.owned = [];
          await tester.tap(_restore);
          await flow.drain();

          expect(flow.premium.state.value.status, PremiumStatus.none);
          expect(flow.store.lookups, lookups + 1);
          expect(flow.store.checkouts, hasLength(restarted ? 0 : 1));
          expect(_yearly, findsOneWidget);
          expect(_monthly, findsOneWidget);
          expect(flow.cta.text, t.premium.paywall.start_trial);
          expect(find.text(t.premium.toast.nothing_to_restore), findsOneWidget);
          expect(find.text(t.premium.toast.purchase_verifying), findsNothing);
        } finally {
          await flow.dispose();
        }
      },
    );
  }

  for (final restoreButton in [false, true]) {
    for (final fails in [false, true]) {
      testWidgets(
        'Final W4: ${restoreButton ? 'Restore purchases' : 'Check purchase'} reports ${fails ? 'failure' : 'pending approval'}',
        variant: android,
        (tester) async {
          final flow = _Flow(tester);
          try {
            await flow.mount();
            await flow.checkout();
            flow.play(PurchaseStatus.pending);
            await tester.pumpAndSettle();
            expect(_pending, findsOneWidget);
            await tester.tap(find.text(t.confirm));
            await tester.pumpAndSettle();
            await flow.open();

            final lookups = flow.store.lookups;
            flow.store.failNextLookup = fails;
            await tester.tap(restoreButton ? _restore : _subscribe);
            await flow.drain();
            final message = fails ? t.premium.toast.restore_failed : t.premium.toast.restore_pending;
            expect(find.text(message), findsOneWidget);
            expect(flow.store.lookups, lookups + 1);
            expect(flow.store.checkouts, hasLength(1));
          } finally {
            await flow.dispose();
          }
        },
      );
    }
  }
}
