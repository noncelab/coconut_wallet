import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_backup_nudge.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_move_parts.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../fixtures/wallet_layout.dart';

void main() {
  setUpAll(loadWalletLayoutFonts);
  tearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  for (final (locale, scale, stacked) in [
    (AppLocale.de, 1.0, true),
    (AppLocale.id, 1.0, true),
    (AppLocale.en, 1.0, false),
    (AppLocale.en, 1.3, true),
  ]) {
    testWidgets('exit fee action leaves room for its instructions (${locale.name}, $scale)', (tester) async {
      LocaleSettings.setLocaleSync(locale);
      setWalletLayoutViewport(tester, scale: scale);
      final x = t.ark_wallet;
      final line = x.exit_fee_short_line(wallet: 'Coconut', amount: '1,500 sats');
      int taps = 0;
      await tester.pumpWidget(
        walletLayoutApp(
          locale,
          ArkNudgeCard(
            title: x.exit_fee_short_title,
            line: line,
            buttonText: x.exit_fee_short_button,
            onPressed: () => taps++,
          ),
        ),
      );
      final text = tester.getRect(find.text(arkWrapWords(line)));
      final button = tester.getRect(find.byType(CoconutButton));
      if (locale == AppLocale.de) {
        final title = tester.renderObject<RenderParagraph>(find.text(x.exit_fee_short_title));
        final words = title.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: x.exit_fee_short_title.length),
        );
        expect(words, isNotEmpty);
        expect(
          words.every((box) => box.top < words.first.bottom && box.bottom > words.first.top),
          isTrue,
          reason: 'The full German title fits on one line across the card.',
        );
      }
      if (stacked) {
        expect(button.top, greaterThan(text.bottom));
      } else {
        expect(button.left, greaterThan(text.right));
      }
      await tester.tap(find.byType(CoconutButton));
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('two title lines and three body lines still fit beside the button', (tester) async {
    LocaleSettings.setLocaleSync(AppLocale.en);
    setWalletLayoutViewport(tester);
    for (final (title, body, below) in [
      ('One\nTwo', 'One\nTwo\nThree', false),
      ('One\nTwo\nThree', 'Short', true),
      ('Short', 'One\nTwo\nThree\nFour', true),
    ]) {
      await tester.pumpWidget(
        walletLayoutApp(AppLocale.en, ArkNudgeCard(title: title, line: body, buttonText: 'Retry', onPressed: () {})),
      );
      final button = tester.getRect(find.byType(CoconutButton));
      expect(button.top >= tester.getBottomLeft(find.text(body)).dy, below);
    }
  });
}
