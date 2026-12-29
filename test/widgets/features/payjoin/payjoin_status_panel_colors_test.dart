import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_extension.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/features/payjoin/payjoin_receive_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<Color> buttonColor(WidgetTester tester, CoconutThemeVariant variant, {required bool framed}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCoconutThemeData(variant: variant),
        home: Scaffold(
          body: PayjoinStatusPanel(
            leading: const SizedBox(),
            title: 'title',
            framed: framed,
            action: PayjoinStatusPanelAction(key: const ValueKey('action'), text: 'Stop', onPressed: () {}),
          ),
        ),
      ),
    );
    // 테마 전환 애니메이션이 끝난 색을 읽는다
    await tester.pumpAndSettle();
    return tester.widget<ShrinkAnimationButton>(find.byKey(const ValueKey('action'))).defaultColor!;
  }

  testWidgets('a secondary action stands out from what it sits on in every theme', (tester) async {
    for (final variant in CoconutThemeVariant.values) {
      final colors = buildCoconutThemeData(variant: variant).extension<CoconutThemeExtension>()!.colors;
      expect(await buttonColor(tester, variant, framed: true), isNot(colors.surface), reason: '$variant framed');
      expect(
        await buttonColor(tester, variant, framed: false),
        isNot(colors.homeSurface),
        reason: '$variant on a home card',
      );
    }
  });
}
