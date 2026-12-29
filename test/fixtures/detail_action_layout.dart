import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/widgets/common/buttons/custom_underlined_button.dart';
import 'package:coconut_wallet/widgets/features/transaction/card/underline_button_item_card.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void expectCompactActionHeight(WidgetTester tester, Finder actionText) {
  final action = find.ancestor(of: actionText, matching: find.byType(CustomUnderlinedButton)).first;
  // Selection and pagination use the label's line height, 8dp above and below, and a 0.5dp underline.
  expect(tester.getSize(action).height, closeTo(tester.getSize(actionText).height + 16.5, .01));
}

void expectDetailActionLayout(WidgetTester tester, Finder actionText) {
  final cardFinder = find.ancestor(of: actionText, matching: find.byType(UnderlineButtonItemCard)).first;
  final card = tester.widget<UnderlineButtonItemCard>(cardFinder);
  final label = find.descendant(of: cardFinder, matching: find.text(card.label));
  final action = find.ancestor(of: actionText, matching: find.byType(CustomUnderlinedButton)).first;
  final p = tester.renderObject<RenderParagraph>(label);
  final button = tester.renderObject<RenderParagraph>(actionText);
  final labelBounds = tester.getRect(label), actionBounds = tester.getRect(actionText);
  final cardWidth = tester.getSize(cardFinder).width - 4;
  double naturalWidth(RenderParagraph paragraph) {
    final painter = TextPainter(
      text: paragraph.text,
      textDirection: paragraph.textDirection,
      textScaler: paragraph.textScaler,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  final fits = naturalWidth(p) + CoconutLayout.spacing_100w.width! + naturalWidth(button) + 16 <= cardWidth + .01;
  final stacked = actionBounds.top >= labelBounds.bottom - .01;
  expect(stacked, !fits, reason: '${card.label} / ${card.underlineButtonLabel}');
  for (final word in RegExp(r'\S+').allMatches(card.label)) {
    final boxes = p.getBoxesForSelection(TextSelection(baseOffset: word.start, extentOffset: word.end));
    expect(boxes, isNotEmpty);
    expect(boxes.every((box) => box.bottom > boxes.first.top && box.top < boxes.first.bottom), isTrue, reason: word[0]);
  }
  final boxes = button.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: card.underlineButtonLabel!.length),
  );
  expect(boxes, isNotEmpty);
  expect(boxes.every((b) => b.bottom > boxes.first.top && b.top < boxes.first.bottom), isTrue);
  expect(button.didExceedMaxLines, isFalse);
  final target = tester.getRect(action);
  expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
  final hitBox = tester.renderObject(find.descendant(of: action, matching: find.byType(GestureDetector)));
  for (final y in [target.top + .5, target.bottom - .5]) {
    expect(tester.hitTestOnBinding(Offset(target.center.dx, y)).path.map((entry) => entry.target), contains(hitBox));
  }
}
