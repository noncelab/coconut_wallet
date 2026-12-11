import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_exit_screen.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_move_parts.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../ccos/features/ark/ark_test_fakes.dart';
import '../../../fixtures/wallet_layout.dart';

void main() {
  setUpAll(loadWalletLayoutFonts);
  tearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  for (final (locale, narrow) in [(AppLocale.de, true), (AppLocale.ko, true), (AppLocale.ko, false)]) {
    testWidgets(
      'the exit receipt address stays accessible above the confirm button (${locale.name}, ${narrow ? 320 : 360})',
      (tester) async {
        LocaleSettings.setLocaleSync(locale);
        setWalletLayoutViewport(
          tester,
          size: narrow ? const Size(320, 568) : const Size(360, 800),
          scale: narrow ? 1.3 : 1,
        );
        const address = 'bcrt1qh22yl57ys0vaaln9nfp4zczj2fshjnl6gnsh66';
        const path = "m/84'/1'/0'/0/0";
        final wallets =
            FakeArkWallets()
              ..wallets.add(FakeArkWalletItem(1, locale == AppLocale.de ? 'Meine Wallet' : '내 지갑'))
              ..addressOwners[address] = 1;
        final provider = await fakeArkWalletProvider();
        await provider.beginExit(
          ArkExitSession(
            vtxoIds: const ['a'],
            amountSats: 30000,
            fundingSats: 3000,
            feeRateSatPerVb: 2,
            firstExpiryHeight: 5000,
            destination: address,
            destinationPath: path,
            feeWalletId: 1,
            startedAt: DateTime(2026, 12, 11, 10),
            finishedAt: DateTime(2026, 12, 11, 10, 30),
            phase: ArkExitPhase.done,
            receivedSats: 29700,
            returnedSats: 2690,
            feeReturned: true,
          ),
        );
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<ArkWalletProvider>.value(value: provider),
              ...fakeArkPriceProviders(wallets: wallets),
            ],
            child: MaterialApp(theme: buildCoconutThemeData(), home: const ArkExitScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final button = find.ancestor(of: find.text(t.confirm), matching: find.byType(ShrinkAnimationButton));
        final initialButton = tester.getRect(button);
        final position = Scrollable.of(tester.element(find.text(address))).position;
        if (narrow) {
          final viewport = find.descendant(of: find.byType(ListView), matching: find.byType(Viewport));
          final clip = tester.getRect(viewport);
          expect(clip.bottom, lessThanOrEqualTo(initialButton.top));
          if (locale == AppLocale.ko) {
            expect(tester.getRect(find.text(path)).bottom, lessThanOrEqualTo(clip.bottom));
          }
          expect(position.maxScrollExtent, greaterThan(0));
          await tester.drag(find.byType(ListView), const Offset(0, -1000));
          await tester.pumpAndSettle();
        } else {
          expect(position.maxScrollExtent, 0);
        }
        expect(position.pixels, closeTo(position.maxScrollExtent, .01));
        expect(tester.getRect(button), initialButton);
        for (final text in [address, path]) {
          final line = find.text(text);
          expect(tester.getRect(line).bottom, lessThanOrEqualTo(initialButton.top));
          expect(line.hitTestable(), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('the no-fee-wallet warning clears the review details above the system navigation bar', (tester) async {
    LocaleSettings.setLocaleSync(AppLocale.id);
    setWalletLayoutViewport(tester, scale: 1.3);
    tester.view.padding = const FakeViewPadding(bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(bottom: 24);
    final wallet = await fakeArkWalletProvider(
      backend:
          FakeArkBackend()
            ..quote = const ArkExitQuote(
              vtxoIds: ['a'],
              amountSats: 123456,
              feeSats: 2200,
              txCount: 2,
              feeRateSatPerVb: 2,
              firstExpiryHeight: 1024,
            ),
    );
    await wallet.createNew();
    await wallet.syncNow();
    await tester.pumpWidget(
      MultiProvider(
        providers: [ChangeNotifierProvider<ArkWalletProvider>.value(value: wallet), ...fakeArkPriceProviders()],
        child: MaterialApp(theme: buildCoconutThemeData(), home: const ArkExitScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ark-exit-next')));
    await tester.pumpAndSettle();
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable)).position;
    scroll.jumpTo(scroll.maxScrollExtent);
    await tester.pumpAndSettle();
    final detail = find.descendant(of: find.byType(ArkMoveRoute), matching: find.byType(RichText)).last;
    final warning = tester.widget<FixedBottomButton>(find.byType(FixedBottomButton)).subWidget!;
    expect(tester.getRect(detail).bottom, lessThanOrEqualTo(tester.getRect(find.byWidget(warning)).top));
    expect(tester.takeException(), isNull);
  });
}
