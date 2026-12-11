import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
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
  testWidgets('a wrapping action keeps full-size end-aligned lines and supports keyboard activation', (tester) async {
    var taps = 0;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCoconutThemeData(),
        home: Center(
          child: SizedBox(
            width: 76,
            child: CoconutUnderlinedButton(text: 'One two', maxLines: 2, textAlign: TextAlign.end, onTap: () => taps++),
          ),
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(find.text('One two'));
    final boxes = paragraph.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 7));
    expect(boxes.map((box) => box.top).toSet(), hasLength(2));
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(paragraph.textAlign, TextAlign.end);
    expect(paragraph.getTransformTo(null).getMaxScaleOnAxis(), 1);
    final color = tester.element(find.text('One two')).coconutColors.primaryText;
    expect(paragraph.text.style!.color, color);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 20));
      expect(paragraph.text.style!.color, color.withValues(alpha: 0.5));
      expect(paragraph.text.style!.decorationColor, color.withValues(alpha: 0.5));
      await tester.pumpAndSettle();
      expect(paragraph.text.style!.color, color);
      expect(paragraph.text.style!.decorationColor, color);
    }
    expect(taps, 2);
  });
  for (final custom in [false, true]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('opt-in 48dp target accepts both edges at ${scale}x (custom=$custom)', (tester) async {
        var taps = 0;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCoconutThemeData(),
            home: Center(
              child:
                  custom
                      ? CustomUnderlinedButton(text: 'View mempool', onTap: () => taps++, ensureMinTouchHeight: true)
                      : CoconutUnderlinedButton(
                        text: '?',
                        maxLines: null,
                        onTap: () => taps++,
                        ensureMinTouchTarget: true,
                      ),
            ),
          ),
        );
        final button = find.byType(custom ? CustomUnderlinedButton : CoconutUnderlinedButton);
        final bounds = tester.getRect(button);
        expect(bounds.height, greaterThanOrEqualTo(48));
        if (!custom) expect(bounds.width, kMinInteractiveDimension);
        await tester.tapAt(Offset(bounds.center.dx, bounds.top + .5));
        await tester.pump();
        await tester.tapAt(Offset(bounds.center.dx, bounds.bottom - .5));
        await tester.pump();
        expect(taps, 2);
      });
    }
  }
}
