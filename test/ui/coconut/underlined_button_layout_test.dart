import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/custom_underlined_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() async {
    for (final family in ['Pretendard', 'SpaceGrotesk']) {
      await (FontLoader(family)
            ..addFont(rootBundle.load('assets/fonts/$family-Regular.ttf'))
            ..addFont(rootBundle.load('assets/fonts/$family-Bold.ttf')))
          .load();
    }
  });
  for (final custom in [false, true]) {
    testWidgets('constrained underlined action stays visible and tappable (custom=$custom)', (tester) async {
      var taps = 0;
      const label = 'View mempool';
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCoconutThemeData(),
          home: Center(
            child: SizedBox(
              width: 72,
              child:
                  custom
                      ? CustomUnderlinedButton(text: label, onTap: () => taps++)
                      : CoconutUnderlinedButton(text: label, onTap: () => taps++),
            ),
          ),
        ),
      );
      final text = find.text(label);
      final paragraph = tester.renderObject<RenderParagraph>(text);
      final boxes = paragraph.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 12));
      expect(boxes.map((box) => box.top).toSet(), hasLength(1));
      expect(paragraph.didExceedMaxLines, isFalse);
      final painted = MatrixUtils.transformRect(paragraph.getTransformTo(null), Offset.zero & paragraph.size);
      expect(painted.width, lessThanOrEqualTo(72));
      await tester.tap(text);
      expect(taps, 1);
    });
  }
  for (final scale in [1.0, 2.0]) {
    testWidgets('custom underlined action accepts both edges of the opt-in 48dp target at ${scale}x', (tester) async {
      var taps = 0;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCoconutThemeData(),
          home: Center(
            child: CustomUnderlinedButton(text: 'View mempool', onTap: () => taps++, ensureMinTouchHeight: true),
          ),
        ),
      );
      final button = find.byType(CustomUnderlinedButton);
      final bounds = tester.getRect(button);
      expect(bounds.height, greaterThanOrEqualTo(48));
      await tester.tapAt(Offset(bounds.center.dx, bounds.top + .5));
      await tester.pump();
      await tester.tapAt(Offset(bounds.center.dx, bounds.bottom - .5));
      await tester.pump();
      expect(taps, 2);
    });
  }
}
