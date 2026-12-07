import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/safety/wallet_health_screen.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:coconut_wallet/widgets/features/safety/transaction_safety_banner.dart';
import 'package:coconut_wallet/widgets/features/safety/wallet_health_cards.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../../fixtures/m14_entitlement.dart';
import '../../services/safety/safety_fakes.dart' show safetyWallet;
import 'safety_test_harness.dart';
import 'wallet_health_fixtures.dart' as wh;

void main() {
  setUpAll(() async {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    await loadM14Fonts();
  });
  tearDownAll(() => VisibilityDetectorController.instance.updateInterval = const Duration(milliseconds: 500));

  for (final network in [NetworkType.regtest, NetworkType.mainnet]) {
    for (final issues in [false, true]) {
      testWidgets('M14 review keeps the rescue section separate for $network with review items: $issues', (
        tester,
      ) async {
        final (:service, :storeCalls) = await m14Entitlement(tester, network);
        useLocale(AppLocale.ko);
        usePhoneSize(tester);
        final renderKey = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: renderKey,
            child: safetyTestApp(
              const WalletHealthScreen(),
              entitlement: service,
              safety: fixedSafety(report: wh.scoredReport(issues: issues)),
              wallets: FakeWallets([safetyWallet(id: kWalletId)]),
              rescue: wh.FakeRescueReady(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final rescue = find.byKey(const Key('wallet-health-rescue-ready'));
        await tester.scrollUntilVisible(rescue, 140, scrollable: find.byType(Scrollable).first);
        await Scrollable.ensureVisible(tester.element(rescue), alignment: .8);
        await tester.pumpAndSettle();
        await saveM14Render(
          tester,
          renderKey,
          network,
          issues ? 'wallet-health-review-gap' : 'wallet-health-score-gap',
        );

        final previous =
            issues
                ? find.ancestor(of: find.byType(SafetyReviewRow).first, matching: find.byType(SafetyListCard))
                : find.byType(WalletHealthCategoryGrid);
        final rescueCard = find.ancestor(of: rescue, matching: find.byType(SafetyListCard));
        final gap = tester.getTopLeft(rescueCard).dy - tester.getBottomLeft(previous).dy;
        if (m14Training(network)) {
          expect(gap, closeTo(32, .01));
          expectNoPremiumCopy();
          expect(storeCalls, isEmpty);
        } else {
          expect(gap, greaterThan(32));
          expect(findText(t.premium.name), findsOneWidget);
        }
      });
    }

    for (final locale in AppLocale.values) {
      for (final critical in [false, true]) {
        testWidgets('M14 Wallet Health $network ${locale.name}, critical $critical', (tester) async {
          final (:service, :storeCalls) = await m14Entitlement(tester, network);
          useLocale(locale);
          usePhoneSize(tester);
          final renderKey = GlobalKey();
          final report = critical ? wh.criticalReport() : wh.scoredReport(issues: false);
          await tester.pumpWidget(
            RepaintBoundary(
              key: renderKey,
              child: safetyTestApp(
                const WalletHealthScreen(),
                entitlement: service,
                safety: fixedSafety(report: report, incidents: report.criticalIncidents),
                wallets: FakeWallets([safetyWallet(id: kWalletId)]),
                rescue: wh.FakeRescueReady(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final anchor = find.byKey(Key(critical ? 'wallet-health-critical-review' : 'wallet-health-rescue-ready'));
          await tester.scrollUntilVisible(anchor, 160, scrollable: find.byType(Scrollable).first);
          await tester.pumpAndSettle();
          if (locale == AppLocale.ko) {
            await saveM14Render(tester, renderKey, network, critical ? 'wallet-health-critical' : 'wallet-health');
          }
          final training = m14Training(network);
          expect(find.byType(WalletHealthPremiumCard), training ? findsNothing : findsOneWidget);
          if (training) {
            if (critical) {
              expect(find.byKey(const Key('wallet-health-assist-card')), findsOneWidget);
            } else {
              expect(find.byKey(const Key('wallet-health-rescue-ready')), findsOneWidget);
            }
            expectNoPremiumCopy();
            expect(storeCalls, isEmpty);
          }
        });
      }
    }

    for (final locale in AppLocale.values) {
      testWidgets('M14 incident sheet with a rescue destination in $network ${locale.name}', (tester) async {
        final (:service, :storeCalls) = await m14Entitlement(tester, network);
        useLocale(locale);
        usePhoneSize(tester);
        final renderKey = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: renderKey,
            child: safetyTestApp(
              origin(child: const TransactionSafetyBanner(walletId: kWalletId, txHash: kTxid)),
              entitlement: service,
              safety: fixedSafety(incidents: [testIncident()]),
              rescue: FakeRescue(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(findText(t.safety_guide.tx_banner.review));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('incident-recognize-no')));
        await tester.pumpAndSettle();
        if (locale == AppLocale.ko) await saveM14Render(tester, renderKey, network, 'incident');
        expect(findText(t.premium.rescue.move_now), findsOneWidget);
        final training = m14Training(network);
        expect(findText(t.premium.badge), training ? findsNothing : findsOneWidget);
        if (training) {
          expectNoPremiumCopy();
          expect(storeCalls, isEmpty);
        }
      });
    }
  }
}
