import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/activity_widget_views.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../fixtures/wallet_layout.dart';

void main() {
  test('recent transactions show three rows unless told otherwise', () {
    expect(RecentTransactionsView.defaultRows, 3);
  });

  test('monochrome icons fade the translucent circle fill toward the card but keep solid lines', () {
    expect(monochromeIconAlpha(1), 1);
    expect(monochromeIconAlpha(0.2), lessThan(0.2));
    expect(monochromeIconAlpha(0.2), greaterThan(0));
    expect(monochromeIconAlpha(0.1), lessThan(0.1));
    expect(monochromeIconAlpha(0), 0);
  });

  group('real-font transaction rows at 320px', () {
    setUpAll(loadWalletLayoutFonts);
    tearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
    for (final locale in [AppLocale.de, AppLocale.en, AppLocale.id]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('status and amount remain visible (${locale.name}, $scale)', (tester) async {
          LocaleSettings.setLocaleSync(locale);
          setWalletLayoutViewport(tester, scale: scale);
          final x = t.ark_wallet;
          final statuses = [
            x.activity_fill_pending,
            x.activity_export_pending,
            locale == AppLocale.de ? x.activity_renew_failed : x.activity_renew_pending,
          ];
          final now = DateTime(2026, 12, 11, 14, 30);
          final transactions = [
            for (var i = 0; i < statuses.length; i++)
              HomeRecentTransaction(
                walletId: i,
                walletName: i == 1 ? 'Everyday savings' : '',
                amount: i == 1 ? -123456 : 123456,
                time: now,
                type: i == 1 ? TransactionType.sent : TransactionType.received,
              ),
          ];
          for (final (all, showWallet, amount) in [
            (true, true, '123,456 sats'),
            (false, true, '123,456 sats'),
            (false, false, '0.00123456 BTC'),
          ]) {
            await tester.pumpWidget(
              walletLayoutApp(
                locale,
                SizedBox(
                  height: 216,
                  child: RecentTransactionsView(
                    transactions: transactions,
                    amountText: (_) => amount,
                    now: now,
                    statusTextOf: (tx) => statuses[tx.walletId],
                    showAllTransactions: all,
                    showWalletName: showWallet,
                  ),
                ),
              ),
            );
            expect(tester.takeException(), isNull);
            for (final (i, status) in statuses.indexed) {
              final label = find.text(status);
              final row = find.byKey(ValueKey('recent-transactions-row-$i'));
              final value = find.descendant(of: row, matching: find.text('${i == 1 ? '-' : '+'} $amount'));
              final paragraph = tester.renderObject<RenderParagraph>(label);
              expect(paragraph.didExceedMaxLines, isFalse, reason: status);
              final bounds = tester.getRect(label);
              final cap = (tester.getTopRight(row).dx - 16 - bounds.left) * .6;
              expect(
                bounds.width,
                closeTo(paragraph.getMaxIntrinsicWidth(double.infinity).clamp(0.0, cap), .01),
                reason: status,
              );
              expect(tester.getTopLeft(value).dx, greaterThanOrEqualTo(tester.getTopRight(label).dx));
              expect(tester.getTopRight(value).dx, closeTo(tester.getTopRight(row).dx - 16, .01));
            }
          }
        });
      }
    }
  });
}
