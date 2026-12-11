import 'package:coconut_wallet/ccos/features/ark/ark_vtxo.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_expiry_text.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_vtxo_list_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../fixtures/thai_test_font.dart';
import '../../../fixtures/wallet_layout.dart';

void main() {
  setUpAll(loadWalletLayoutFonts);
  tearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
  const vtxo = ArkVtxo(id: '012345-current', amountSats: 123456, expiryHeight: 1024, kind: 'Pubkey', isLocked: false);

  for (final locale in [AppLocale.de, AppLocale.en, AppLocale.ko]) {
    for (final scale in locale == AppLocale.de ? [1.0, 1.3] : [1.0]) {
      testWidgets('VTXO row and amount move smoothly in both directions (${locale.name}, $scale)', (tester) async {
        LocaleSettings.setLocaleSync(locale);
        final narrow = locale == AppLocale.de;
        setWalletLayoutViewport(tester, size: narrow ? const Size(320, 568) : const Size(360, 800), scale: scale);
        final line = t.ark_wallet.expires(time: arkExpiryText(24));
        final amountText = narrow ? '123,456 sats' : '1 sat';
        final selection = ValueNotifier<bool>(false);
        addTearDown(selection.dispose);
        await tester.pumpWidget(
          walletLayoutApp(
            locale,
            ValueListenableBuilder<bool>(
              valueListenable: selection,
              builder:
                  (_, selecting, _) => ArkVtxoCard(
                    rows: [
                      for (final key in ['first', 'next'])
                        ArkVtxoRow(
                          key: ValueKey(key),
                          vtxo: vtxo,
                          amount: amountText,
                          line: line,
                          urgent: true,
                          selected: selecting ? false : null,
                          onTap: () {},
                        ),
                    ],
                  ),
            ),
          ),
        );
        final first = find.byType(ArkVtxoRow).first;
        final next = find.byType(ArkVtxoRow).last;
        final amount = find.descendant(of: first, matching: find.text(amountText));
        final labels = find.descendant(of: first, matching: find.byType(Text));
        for (final selecting in [true, false]) {
          var nextY = tester.getTopLeft(next).dy;
          var amountY = tester.getTopLeft(amount).dy;
          final startY = nextY;
          final startAmountY = amountY;
          final direction = selecting ? 1 : -1;
          selection.value = selecting;
          await tester.pump();
          for (var elapsed = 0; elapsed < 250;) {
            final step = (250 - elapsed).clamp(0, 16);
            elapsed += step;
            await tester.pump(Duration(milliseconds: step));
            expect(tester.takeException(), isNull);
            final row = tester.getRect(first);
            final boxes = [for (var i = 0; i < labels.evaluate().length; i++) tester.getRect(labels.at(i))];
            for (final box in boxes) {
              expect(row.inflate(.01).contains(box.topLeft) && row.inflate(.01).contains(box.bottomRight), isTrue);
            }
            for (final (i, box) in boxes.indexed) {
              for (final other in boxes.skip(i + 1)) {
                expect(box.overlaps(other), isFalse);
              }
            }
            final newNextY = tester.getTopLeft(next).dy;
            final newAmountY = tester.getTopLeft(amount).dy;
            expect((newNextY - nextY) * direction, inInclusiveRange(-.01, 6), reason: 'next row at ${elapsed}ms');
            expect((newAmountY - amountY) * direction, inInclusiveRange(-.01, 3), reason: 'amount at ${elapsed}ms');
            if (!narrow) {
              expect(newNextY, closeTo(startY, .01));
              expect(newAmountY, closeTo(startAmountY, .01));
            }
            nextY = newNextY;
            amountY = newAmountY;
          }
          if (narrow) expect(selecting ? nextY > startY : nextY < startY, isTrue);
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(next).dy, closeTo(nextY, .01));
          expect(tester.getTopLeft(amount).dy, closeTo(amountY, .01));
        }
      });
    }
  }

  for (final locale in [AppLocale.de, AppLocale.en, AppLocale.th, AppLocale.id]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets(
        'VTXO selection and exit reasons stay inside their row (${locale.name}, $scale)',
        (tester) async {
          LocaleSettings.setLocaleSync(locale);
          setWalletLayoutViewport(tester, scale: scale);
          final x = t.ark_wallet;
          final line = x.expires(time: arkExpiryText(24));
          final card = find.byType(ArkVtxoCard);
          final amount = find.text('123,456 sats');
          int taps = 0;
          Future<void> pumpRow({bool? selected, String? note}) async {
            await tester.pumpWidget(
              walletLayoutApp(
                locale,
                ArkVtxoCard(
                  rows: [
                    ArkVtxoRow(
                      vtxo: vtxo,
                      amount: '123,456 sats',
                      line: line,
                      urgent: true,
                      selected: selected,
                      note: note,
                      onTap: () => taps++,
                    ),
                  ],
                ),
              ),
            );
            expect(tester.takeException(), isNull);
          }

          await pumpRow();
          final listLeft = tester.getTopLeft(find.text(line)).dx;
          await pumpRow(selected: true);
          await tester.pump(const Duration(milliseconds: 125));
          expect(tester.takeException(), isNull);
          final halfway = tester.getTopLeft(find.text(line)).dx;
          await tester.pump(const Duration(milliseconds: 125));
          expect(tester.takeException(), isNull);
          expect(halfway, greaterThan(listLeft));
          expect(halfway, lessThan(tester.getTopLeft(find.text(line)).dx));
          for (final note in [
            x.exit_excluded_locked,
            x.exit_excluded_expired,
            x.exit_excluded_uneconomic,
            x.exit_excluded_too_small,
          ]) {
            await pumpRow(note: note);
            await tester.pumpAndSettle();
            final reason = tester.getRect(find.text(note));
            expect(reason.top, greaterThanOrEqualTo(tester.getBottomRight(amount).dy));
            expect(reason.left, closeTo(tester.getTopLeft(find.text(line)).dx, .01));
            expect(reason.right, greaterThanOrEqualTo(tester.getBottomRight(amount).dx - .01));
            expect(reason.bottom, lessThan(tester.getBottomRight(card).dy));
            await tester.tap(find.text(note));
            await tester.pumpAndSettle();
          }
          expect(taps, 4);
        },
        skip: locale == AppLocale.th && !hasThaiTestFont,
      );
    }
  }
}
