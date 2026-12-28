import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_wallet/ccos/features/ark/ark_balance.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_wallet_home_screen.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../ccos/ccos_store_test_fakes.dart';
import '../../../ccos/features/ark/ark_test_fakes.dart';

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  Future<(FakeArkBackend, ArkWalletProvider)> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final backend =
        FakeArkBackend()
          ..currentBalance = const ArkBalance(
            spendable: 60000,
            pendingInRound: 0,
            pendingBoard: 0,
            pendingExit: 0,
            pendingLightningSend: 0,
            claimableLightningReceive: 0,
          )
          ..sendError = 'vtxo ab:0 is not spendable (state: spent)';
    final wallet = await fakeArkWalletProvider(backend: backend);
    await wallet.restore(Uint8List.fromList(utf8.encode('${'abandon ' * 11}about')));
    await wallet.send(ArkPaymentRail.ark, 'tark1x', 1000);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PreferenceProvider>.value(value: FakeStorePreferences()),
          ChangeNotifierProvider<ArkWalletProvider>.value(value: wallet),
          ...fakeArkPriceProviders(),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          home: const ArkWalletHomeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (backend, wallet);
  }

  final card = find.byKey(const Key('ark-balance-outdated'));
  Finder inCard(String text) => find.descendant(of: card, matching: find.text(text));
  Finder inPopup(String text) => find.descendant(of: find.byType(CoconutPopup), matching: find.text(text));

  testWidgets('the card stays after closing the popup and goes away after the update', (tester) async {
    final (backend, _) = await pump(tester);
    expect(card, findsOneWidget);

    await tester.tap(inCard(t.ark_wallet.outdated_update));
    await tester.pumpAndSettle();
    expect(find.byType(CoconutPopup), findsOneWidget);
    await tester.tap(inPopup(t.close));
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(backend.rebuilds, 0);

    await tester.tap(inCard(t.ark_wallet.outdated_update));
    await tester.pumpAndSettle();
    await tester.tap(inPopup(t.ark_wallet.outdated_update));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(backend.rebuilds, 1);
    expect(card, findsNothing);
    expect(find.byType(FullscreenLoadingIndicator), findsNothing);
    expect(find.text(t.ark_wallet.outdated_done), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('a failed update says so and leaves the card', (tester) async {
    final (backend, _) = await pump(tester);
    backend.rebuildError = StateError('down');
    await tester.tap(inCard(t.ark_wallet.outdated_update));
    await tester.pumpAndSettle();
    await tester.tap(inPopup(t.ark_wallet.outdated_update));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(t.ark_wallet.outdated_failed), findsOneWidget);
    expect(card, findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });
}
