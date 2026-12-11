import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_wallet_settings_screen.dart';
import 'package:coconut_wallet/widgets/common/info/info_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../ccos/features/ark/ark_test_fakes.dart';
import '../../../fixtures/wallet_layout.dart';

void main() {
  setUpAll(loadWalletLayoutFonts);
  tearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  for (final locale in [AppLocale.es, AppLocale.ko, AppLocale.en]) {
    for (final needsBackup in [false, true]) {
      final narrow = locale == AppLocale.es;
      testWidgets(
        '${locale.name} settings backup row at ${narrow ? "320 × 1.3" : "360 × 1.0"} (needs backup: $needsBackup)',
        (tester) async {
          LocaleSettings.setLocaleSync(locale);
          setWalletLayoutViewport(
            tester,
            size: narrow ? const Size(320, 568) : const Size(360, 800),
            scale: narrow ? 1.3 : 1,
          );
          final wallet = await fakeArkWalletProvider();
          await wallet.createNew();
          if (!needsBackup) await wallet.markBackupVerified();
          await tester.pumpWidget(
            ChangeNotifierProvider<ArkWalletProvider>.value(
              value: wallet,
              child: MaterialApp(theme: buildCoconutThemeData(), home: const ArkWalletSettingsScreen()),
            ),
          );
          expect(tester.takeException(), isNull);

          final title = find.text(t.wallet_info_screen.mnemonic_backup);
          final row = find.ancestor(of: title, matching: find.byType(InfoMenuRow));
          final arrow = find.descendant(of: row, matching: find.byType(InfoRowArrow));
          final warning = find.text(t.wallet_info_screen.backup_required);
          final rowBounds = tester.getRect(row);
          final arrowBounds = tester.getRect(arrow);
          final titleBounds = tester.getRect(title);
          expect(arrowBounds.right, closeTo(rowBounds.right - 9, .01));
          expect(titleBounds.left, closeTo(rowBounds.left + 13, .01));
          expect(titleBounds.right, lessThanOrEqualTo(arrowBounds.left - 8 + .01));
          expect(tester.renderObject<RenderParagraph>(title).didExceedMaxLines, isFalse);
          expect(warning, needsBackup ? findsOneWidget : findsNothing);
          if (needsBackup) {
            final warningBounds = tester.getRect(warning);
            expect(warningBounds.isEmpty, isFalse);
            expect(rowBounds.contains(warningBounds.center), isTrue);
            expect(warningBounds.overlaps(titleBounds), isFalse);
            expect(warningBounds.right, closeTo(arrowBounds.left - 8, .01));
            expect(tester.renderObject<RenderParagraph>(warning).didExceedMaxLines, isFalse);
            if (narrow) {
              expect(warningBounds.top, greaterThanOrEqualTo(titleBounds.bottom));
              expect(warningBounds.height, titleBounds.height);
              expect(warningBounds.bottom, lessThanOrEqualTo(rowBounds.bottom));
            }
          }
          if (!narrow) {
            expect(rowBounds, const Rect.fromLTRB(8, 122, 352, 176));
            expect(titleBounds.topLeft, const Offset(21, 139));
            expect(titleBounds.height, 20);
            expect(arrowBounds.center.dy, 149);
            if (needsBackup) {
              expect(tester.getRect(warning).top, 139);
              expect(tester.getRect(warning).height, 20);
            }
          }
        },
      );
    }
  }
}
