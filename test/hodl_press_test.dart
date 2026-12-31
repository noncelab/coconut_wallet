import 'package:coconut_wallet/screens/home/hodl_press.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget sample(Widget child) => MaterialApp(home: Center(child: child));
  const label = SizedBox(width: 88, height: 68, child: Center(child: Text('달력')));
  const key = ValueKey('shortcut');
  Finder feedback() => find.descendant(of: find.byKey(key), matching: find.byType(AnimatedOpacity));

  testWidgets('empty space in the cell activates the same control and fades the whole button', (tester) async {
    int taps = 0;
    await tester.pumpWidget(sample(HodlPress(key: key, onTap: () => taps++, child: label)));
    final down = await tester.startGesture(tester.getTopLeft(find.byKey(key)) + const Offset(2, 2));
    await tester.pump();
    final animation = tester.widget<AnimatedOpacity>(feedback());
    expect(animation.opacity, .73);
    expect(animation.duration, const Duration(milliseconds: 180));
    await down.up();
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(tester.widget<AnimatedOpacity>(feedback()).opacity, 1);
  });

  testWidgets('cancel and scrolling clear the press without activating', (tester) async {
    int taps = 0;
    await tester.pumpWidget(
      sample(
        ListView(children: [HodlPress(key: key, onTap: () => taps++, child: label), const SizedBox(height: 1200)]),
      ),
    );
    final press = await tester.startGesture(tester.getCenter(find.byKey(key)));
    await tester.pump();
    expect(tester.widget<AnimatedOpacity>(feedback()).opacity, .73);
    await press.cancel();
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(feedback()).opacity, 1);
    final drag = await tester.startGesture(tester.getCenter(find.byKey(key)));
    await drag.moveBy(const Offset(0, -24));
    await tester.pump();
    expect(tester.widget<AnimatedOpacity>(feedback()).opacity, 1);
    await drag.up();
    await tester.pumpAndSettle();
    expect(taps, 0);
  });

  testWidgets('only the innermost control fades and activates', (tester) async {
    int outer = 0, inner = 0;
    await tester.pumpWidget(
      sample(
        HodlPress(
          key: key,
          onTap: () => outer++,
          child: Padding(padding: const EdgeInsets.all(16), child: HodlPress(onTap: () => inner++, child: label)),
        ),
      ),
    );
    final press = await tester.startGesture(tester.getCenter(find.text('달력')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widgetList<AnimatedOpacity>(feedback()).map((a) => a.opacity), [1, .73]);
    await press.up();
    await tester.pumpAndSettle();
    expect([outer, inner], [0, 1]);
    await tester.tapAt(tester.getTopLeft(find.byKey(key)) + const Offset(2, 3));
    await tester.pumpAndSettle();
    expect([outer, inner], [1, 1]);
  });

  testWidgets('keyboard, semantics and hover activate the same control', (tester) async {
    int taps = 0;
    await tester.pumpWidget(sample(HodlPress(key: key, onTap: () => taps++, child: label)));
    final semantics = tester.getSemantics(find.text('달력'));
    expect(
      semantics,
      matchesSemantics(
        label: '달력',
        textDirection: TextDirection.ltr,
        isButton: true,
        hasTapAction: true,
        isFocusable: true,
        hasFocusAction: true,
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(taps, 2);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('달력')));
    await tester.pumpAndSettle();
    expect(find.byType(ColorFiltered), findsOneWidget);
    await mouse.removePointer();
  });

  testWidgets('no callback keeps the child passive', (tester) async {
    await tester.pumpWidget(sample(const HodlPress(key: key, onTap: null, child: label)));
    expect(feedback(), findsNothing);
    expect(find.text('달력'), findsOneWidget);
  });
}
