import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_exit_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../ccos/ccos_store_test_fakes.dart';
import '../../../ccos/features/ark/ark_test_fakes.dart';

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));
  ArkExitSession session(ArkExitPhase phase, {int? returned}) => ArkExitSession(
    vtxoIds: const ['v'],
    amountSats: 30000,
    destination: 'destination',
    feeReturnAddress: 'payer',
    feeWalletId: 1,
    fundingSats: 3000,
    feeRateSatPerVb: 2,
    firstExpiryHeight: 1200,
    startedAt: DateTime(2026),
    finishedAt: DateTime(2026, 1, 2),
    phase: phase,
    receivedSats: 29700,
    returnedSats: returned,
    failure: phase == ArkExitPhase.failed ? ArkExitFailure.spent : null,
  );

  Future<ArkWalletProvider> show(WidgetTester tester, ArkExitSession initial, {String payer = '내 지갑'}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final provider = await fakeArkWalletProvider();
    await provider.beginExit(initial);
    final wallets = FakeArkWallets()..wallets.add(FakeArkWalletItem(1, payer));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PreferenceProvider>.value(value: FakeStorePreferences()),
          ChangeNotifierProvider<ArkWalletProvider>.value(value: provider),
          ...fakeArkPriceProviders(wallets: wallets),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          home: const ArkExitScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    return provider;
  }

  final fifth = find.byKey(const Key('ark-exit-step-4'));
  testWidgets('a failed exit shows what will come back below the failure notice instead of a fifth step', (
    tester,
  ) async {
    final provider = await show(tester, session(ArkExitPhase.failed, returned: 2690).copyWith(feeLeftSats: 2710));
    expect(find.byKey(const Key('ark-exit-failed')), findsOneWidget);
    expect(fifth, findsNothing);
    final box = find.byKey(const Key('ark-exit-failed-return'));
    expect(find.descendant(of: box, matching: find.text(t.ark_wallet.exit_fee_to_return)), findsOneWidget);
    expect(find.descendant(of: box, matching: find.text('2,690 sats')), findsOneWidget);
    expect(find.descendant(of: box, matching: find.text(t.ark_wallet.exit_fee_returning)), findsOneWidget);
    expect(find.byKey(const Key('ark-exit-dismiss')), findsOneWidget);
    await provider.beginExit(provider.exit!.copyWith(feeReturned: true));
    await tester.pumpAndSettle();
    expect(find.descendant(of: box, matching: find.text(t.ark_wallet.exit_fee_returned_amount)), findsOneWidget);
    expect(find.byKey(const Key('ark-exit-dismiss')), findsOneWidget);
  });

  testWidgets('a finished exit shows the leftover held back by high fees inside the receipt', (tester) async {
    await show(tester, session(ArkExitPhase.done).copyWith(feeReturnDelayed: true, feeLeftSats: 2710));
    final group = find.byKey(const Key('ark-exit-fee-return'));
    expect(find.descendant(of: group, matching: find.text('2,710 sats')), findsOneWidget);
    expect(find.descendant(of: group, matching: find.text(t.ark_wallet.exit_fee_return_waiting)), findsOneWidget);
    expect(find.descendant(of: group, matching: find.byKey(const Key('ark-exit-return-delayed'))), findsOneWidget);
    expect(find.descendant(of: group, matching: find.text('payer')), findsOneWidget);
    expect(find.byKey(const Key('ark-exit-fee-return-fee')), findsNothing);
    expect(find.byKey(const Key('ark-exit-dismiss')), findsOneWidget);
  });

  testWidgets('a failed exit with nothing worth returning shows only the failure notice', (tester) async {
    await show(tester, session(ArkExitPhase.failed).copyWith(feeReturned: true));
    expect(find.byKey(const Key('ark-exit-failed')), findsOneWidget);
    expect(find.byKey(const Key('ark-exit-failed-return')), findsNothing);
    expect(find.byKey(const Key('ark-exit-dismiss')), findsOneWidget);
  });

  testWidgets('a finished exit goes straight to the receipt and the leftover row follows the return', (tester) async {
    final provider = await show(tester, session(ArkExitPhase.claiming));
    expect(fifth, findsNothing);
    await provider.beginExit(session(ArkExitPhase.done, returned: 2690).copyWith(feeLeftSats: 2710));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ark-exit-done-box')), findsOneWidget);
    expect(fifth, findsNothing);
    final group = find.byKey(const Key('ark-exit-fee-return'));
    expect(find.descendant(of: group, matching: find.text(t.ark_wallet.exit_fee_returning)), findsOneWidget);
    expect(find.descendant(of: group, matching: find.text('20 sats')), findsOneWidget);
    expect(find.byKey(const Key('ark-exit-dismiss')), findsOneWidget);
    await provider.beginExit(provider.exit!.copyWith(feeReturned: true));
    await tester.pumpAndSettle();
    expect(find.descendant(of: group, matching: find.text(t.ark_wallet.exit_fee_returned)), findsOneWidget);
  });
}
