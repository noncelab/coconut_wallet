import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_exit_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../ccos/features/ark/ark_test_fakes.dart';
import '../../../fixtures/wallet_layout.dart';

void main() {
  setUpAll(loadWalletLayoutFonts);
  tearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  for (final locale in [AppLocale.de, AppLocale.id, AppLocale.ko, AppLocale.en]) {
    final narrow = locale == AppLocale.de || locale == AppLocale.id;
    testWidgets('exit step titles and help icons fit at ${narrow ? "320 × 1.3" : "360 × 1.0"} (${locale.name})', (
      tester,
    ) async {
      LocaleSettings.setLocaleSync(locale);
      setWalletLayoutViewport(
        tester,
        size: narrow ? const Size(320, 568) : const Size(360, 800),
        scale: narrow ? 1.3 : 1,
      );
      final wallet = await fakeArkWalletProvider();
      await wallet.createNew();
      await wallet.beginExit(
        ArkExitSession(
          vtxoIds: const ['a'],
          amountSats: 123456,
          destination: 'bcrt1qmine',
          fundingSats: 3000,
          feeRateSatPerVb: 2,
          firstExpiryHeight: 1024,
          startedAt: DateTime(2026, 12, 10),
          phase: ArkExitPhase.exiting,
          txDone: 2,
          txTotal: 4,
        ),
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [ChangeNotifierProvider<ArkWalletProvider>.value(value: wallet), ...fakeArkPriceProviders()],
          child: MaterialApp(theme: buildCoconutThemeData(), home: const ArkExitScreen()),
        ),
      );
      expect(tester.takeException(), isNull);
      final x = t.ark_wallet;
      final titles = [x.exit_step_fund, x.exit_step_send, x.exit_step_wait, x.exit_step_claim];
      Finder step(int index) => find.byKey(ValueKey('ark-exit-step-$index'));
      for (final (i, title) in titles.indexed) {
        final label = find.descendant(of: step(i), matching: find.text(title));
        final text = tester.renderObject<RenderParagraph>(label);
        final bounds = tester.getRect(label);
        final row = tester.getRect(step(i));
        expect(bounds.left, closeTo(row.left + 32, .01)); // 20px status indicator + 12px gap
        expect(bounds.right, lessThanOrEqualTo(row.right + .01));
        expect(text.didExceedMaxLines, isFalse);
        final first = text.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 1)).first;
        final last =
            text.getBoxesForSelection(TextSelection(baseOffset: title.length - 1, extentOffset: title.length)).last;
        if (narrow && i == 3) {
          expect(last.top, greaterThanOrEqualTo(first.bottom));
          expect(last.bottom, lessThanOrEqualTo(bounds.height));
        } else if (!narrow) {
          expect(last.top, closeTo(first.top, .01));
          expect(bounds.top, closeTo(row.top, .01));
          expect(bounds.width, closeTo(text.getMaxIntrinsicWidth(double.infinity), .01));
        }
        if (i == 1 || i == 2) {
          final tip = tester.getRect(find.byKey(Key(i == 1 ? 'ark-exit-send-tooltip' : 'ark-exit-wait-tooltip')));
          expect(tip.left, closeTo(bounds.right, .01));
          expect(tip.right, lessThanOrEqualTo(row.right + .01));
        }
      }
      // The wait step has no detail in the sending phase.
      expect(tester.getTopLeft(step(3)).dy - tester.getBottomLeft(find.text(x.exit_step_wait)).dy, closeTo(20, .01));
    });
  }
}
