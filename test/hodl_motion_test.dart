import 'package:coconut_wallet/constants/lottie_path.dart';
import 'package:coconut_wallet/screens/home/hodl_motion.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';

void main() {
  group('HodlLayoutCheck', () {
    const lime = Color(0xffdbff56);
    Widget check(bool selected, {bool reduced = false}) => MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: HodlLayoutCheck(selected: selected, color: lime)),
      ),
    );

    double frame(WidgetTester tester) =>
        tester.widget<LottieBuilder>(find.byType(LottieBuilder)).controller!.value * 60;

    testWidgets('reserves the slot and draws the check only after a new selection', (tester) async {
      await tester.runAsync(() => AssetLottie(StateLottiePath.checkComplete).load());
      await tester.pumpWidget(check(true));
      await tester.pump();
      expect(frame(tester), closeTo(38, 0.01));
      final drawing = tester.renderObject(find.byType(RawLottie));
      expect(
        drawing,
        paints
          ..path(color: const Color(0x00ffffff))
          ..path(color: lime),
      );
      expect(tester.getSize(find.byType(HodlLayoutCheck)), const Size.square(18));
      await tester.pumpWidget(check(false));
      expect(find.byType(LottieBuilder), findsNothing);
      expect(tester.getSize(find.byType(HodlLayoutCheck)), const Size.square(18));
      await tester.pumpWidget(check(true));
      expect(frame(tester), closeTo(26, 0.01));
      await tester.pump(const Duration(milliseconds: 130));
      expect(frame(tester), closeTo(32, 0.01));
      await tester.pumpWidget(check(true));
      expect(frame(tester), closeTo(32, 0.01));
      await tester.pump(const Duration(milliseconds: 130));
      expect(frame(tester), closeTo(38, 0.01));
      await tester.pumpWidget(check(true));
      expect(frame(tester), closeTo(38, 0.01));
    });

    testWidgets('reduced motion immediately completes a new or ongoing check', (tester) async {
      await tester.pumpWidget(check(false, reduced: true));
      await tester.pumpWidget(check(true, reduced: true));
      expect(frame(tester), closeTo(38, 0.01));
      await tester.pumpWidget(check(false));
      await tester.pumpWidget(check(true));
      await tester.pump(const Duration(milliseconds: 80));
      expect(frame(tester), inExclusiveRange(26, 38));
      await tester.pumpWidget(check(true, reduced: true));
      expect(frame(tester), closeTo(38, 0.01));
    });
  });

  testWidgets('tap greets, returns to idle, and cancels on disposal', (tester) async {
    await tester.pumpWidget(
      const Directionality(textDirection: TextDirection.ltr, child: Center(child: HodlCoconut(interactive: true))),
    );
    final actor = find.bySemanticsLabel('코코넛과 인사하기');
    expect(actor, findsOneWidget);
    await tester.tap(actor);
    await tester.pump(const Duration(milliseconds: 650));
    double y() => tester.widget<Transform>(find.byType(Transform).last).transform.storage[13];
    expect(y(), lessThanOrEqualTo(-9 * 56));
    await tester.pump(const Duration(milliseconds: 1500));
    expect(y(), greaterThan(-9 * 56));
    await tester.pumpWidget(const SizedBox());
  });

  Widget sample({bool reduced = false}) => MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: HodlEntrance(index: 1, child: HodlCount(value: 6400000, builder: (n) => Text('$n'))),
    ),
  );

  testWidgets('balance rises in discrete steps and settles exactly', (tester) async {
    await tester.pumpWidget(sample());
    expect(find.text('0'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 460));
    expect(find.text('4800000'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('4800000'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('6400000'), findsOneWidget);
  });

  testWidgets('reduced motion shows the final balance immediately', (tester) async {
    await tester.pumpWidget(sample(reduced: true));
    expect(find.text('6400000'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
