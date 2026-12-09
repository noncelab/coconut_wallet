import 'dart:async';

import 'package:coconut_wallet/model/safety/safety_incident.dart';
import 'package:coconut_wallet/screens/safety/rescue/rescue_ready_screen.dart';
import 'package:coconut_wallet/screens/safety/security_guide_screen.dart';
import 'package:coconut_wallet/screens/safety/wallet_health_screen.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:coconut_wallet/widgets/features/safety/transaction_safety_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:coconut_wallet/localization/strings.g.dart';
import 'safety_test_harness.dart' as h;
import 'wallet_health_fixtures.dart' as wh;

Future<void> _checkBadge(WidgetTester tester, FakeEntitlementService service, Finder surface) async {
  final chip = find.descendant(of: surface, matching: find.byType(PremiumChip));
  for (final status in [
    PremiumStatus.verifying,
    PremiumStatus.active,
    PremiumStatus.none,
    PremiumStatus.expired,
    PremiumStatus.pending,
  ]) {
    service.emit(PremiumState(status));
    await tester.pumpAndSettle();
    expect(surface, findsOneWidget);
    final hidden = status == PremiumStatus.active || status == PremiumStatus.verifying;
    expect(chip, hidden ? findsNothing : findsOneWidget, reason: status.name);
  }
  await service.setDebugOverride(true);
  await tester.pumpAndSettle();
  expect(chip, findsNothing);
}

void main() {
  testWidgets('지갑 상태의 비상 이동 준비는 권한이 바뀌면 기능 배지를 갱신한다', (tester) async {
    final service = FakeEntitlementService(initial: const PremiumState(PremiumStatus.verifying));
    await wh.pumpWalletHealthApp(
      tester,
      const WalletHealthScreen(startCheck: false),
      report: wh.scoredReport(),
      rescue: wh.FakeRescueReady(),
      wallets: [],
      extra: [Provider<EntitlementService>.value(value: service)],
    );
    await _checkBadge(tester, service, find.byKey(const Key('wallet-health-rescue-ready')));
  });

  testWidgets('비상 이동 설정 머리말은 구독 전에만 배지를 표시한다', (tester) async {
    final service = FakeEntitlementService(initial: const PremiumState(PremiumStatus.verifying));
    await tester.pumpWidget(h.safetyTestApp(const RescueReadyScreen(), safety: h.fixedSafety(), entitlement: service));
    await _checkBadge(tester, service, find.byType(RescueReadyScreen));
  });

  testWidgets('사고 대응 가이드 2단계의 기능 배지는 수동 대응 행의 동작과 독립적이다', (tester) async {
    final service = FakeEntitlementService(initial: const PremiumState(PremiumStatus.verifying));
    final safety = h.fixedSafety(incidents: [h.testIncident(state: IncidentState.responding, guideStep: 2)]);
    await tester.pumpWidget(h.safetyTestApp(h.origin(), safety: safety, entitlement: service));
    unawaited(SecurityGuide.resume(h.originContext(tester), h.kIncidentId));
    await tester.pumpAndSettle();
    await _checkBadge(tester, service, find.byKey(const Key('safety-guide-step2-premium')));
  });

  testWidgets('사고 안내 시트의 저장된 비상 목적지는 만료 뒤에도 배지와 함께 표시된다', (tester) async {
    final service = FakeEntitlementService(initial: const PremiumState(PremiumStatus.verifying));
    await tester.pumpWidget(
      h.safetyTestApp(
        h.origin(child: const TransactionSafetyBanner(walletId: h.kWalletId, txHash: h.kTxid)),
        safety: h.fixedSafety(incidents: [h.testIncident()]),
        entitlement: service,
        rescue: h.FakeRescue(),
      ),
    );
    await tester.tap(h.findText(t.safety_guide.tx_banner.review));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('incident-recognize-no')));
    await tester.pumpAndSettle();
    final row =
        find
            .ancestor(
              of: h.findText(t.premium.rescue.destination_line(destination: 'bc1qvault')),
              matching: find.byType(Row),
            )
            .first;
    await _checkBadge(tester, service, row);
  });
}
