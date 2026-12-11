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
  for (final (name, destination) in [('내 지갑', '내 지갑으로'), ('금고', '금고로'), ('서울', '서울로'), ('지갑 3', '지갑 3으로')]) {
    testWidgets('the return goes to the fee payer with the Korean particle for $name', (tester) async {
      await show(tester, session(ArkExitPhase.done, returned: 2690), payer: name);
      expect(find.descendant(of: fifth, matching: find.text('남은 수수료 돌려받기')), findsOneWidget);
      expect(find.descendant(of: fifth, matching: find.text('$destination 2,690 sats')), findsOneWidget);
      expect(find.descendant(of: fifth, matching: find.byKey(const Key('ark-exit-step-glow'))), findsOneWidget);
      expect(find.byKey(const Key('ark-exit-dismiss')), findsNothing);
    });
  }

  testWidgets('a failed exit keeps the failure notice while a return with no amount waits', (tester) async {
    final provider = await show(tester, session(ArkExitPhase.failed));
    expect(find.byKey(const Key('ark-exit-failed')), findsOneWidget);
    expect(find.descendant(of: fifth, matching: find.byType(Text)), findsOneWidget);
    expect(find.descendant(of: fifth, matching: find.byKey(const Key('ark-exit-step-glow'))), findsOneWidget);
    expect(find.byKey(const Key('ark-exit-dismiss')), findsNothing);
    await provider.beginExit(provider.exit!.copyWith(feeReturned: true));
    await tester.pumpAndSettle();
    expect(fifth, findsNothing);
    expect(find.byKey(const Key('ark-exit-failed')), findsOneWidget);
    expect(find.byKey(const Key('ark-exit-dismiss')), findsOneWidget);
  });

  testWidgets('the fifth step appears below the four steps and fades into the confirmed receipt', (tester) async {
    final provider = await show(tester, session(ArkExitPhase.claiming));
    List<double> positions() => [for (var i = 0; i < 4; i++) tester.getTopLeft(find.byKey(Key('ark-exit-step-$i'))).dy];
    final initial = positions();
    expect(fifth, findsNothing);
    await provider.beginExit(session(ArkExitPhase.done, returned: 2690));
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(positions(), initial);
    }
    expect(fifth, findsOneWidget);
    await provider.beginExit(provider.exit!.copyWith(feeReturned: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(fifth, findsOneWidget);
    expect(find.byKey(const Key('ark-exit-done-box')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(fifth, findsNothing);
    expect(find.byKey(const Key('ark-exit-dismiss')), findsOneWidget);
  });
}
