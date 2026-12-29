import 'dart:ui' show SemanticsAction;

import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_swap_line.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  Future<void> pumpLine(WidgetTester tester, {bool fiat = false, String? text, VoidCallback? onSwap}) {
    final line = FiatSwapLine(fiatMode: fiat, text: text);
    return tester.pumpWidget(
      MaterialApp(
        theme: buildCoconutThemeData(),
        home: Scaffold(
          body: Column(
            children: [
              FiatSwapButton(
                label: fiat ? 'KRW' : 'BTC',
                fiatMode: fiat,
                enabled: line.canSwap,
                onSwap: onSwap ?? () {},
                height: 44,
                spacing: 8,
              ),
              line,
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('only the unit button and its larger touch area swap', (tester) async {
    var swaps = 0;
    await pumpLine(tester, text: '≈ ₩ 145,000', onSwap: () => swaps++);
    expect(tester.getSize(find.byType(FiatSwapLine)).height, 44);
    final button = find.byType(ShrinkAnimationButton);
    final target = tester.getRect(find.byType(FiatSwapButton));
    expect(target.height, 44);
    expect(tester.getSize(button).height, 32);
    expect(tester.widget<ShrinkAnimationButton>(button).borderRadius, 12);
    final label = tester.getRect(find.text('BTC'));
    expect(label.left - tester.getRect(button).left, 12);
    expect(tester.getRect(button).right - label.right, 12);
    await tester.tap(find.text('≈ ₩ 145,000'));
    expect(swaps, 0);
    await tester.tapAt(target.topLeft + const Offset(1, 1));
    await tester.tap(button);
    await tester.tapAt(target.bottomRight - const Offset(1, 1));
    expect(swaps, 3);
  });

  testWidgets('a slot fades its button out while the room closes, ignores taps on the way, then drops it', (
    tester,
  ) async {
    var swaps = 0;
    Future<void> pumpSlot(bool visible) => tester.pumpWidget(
      MaterialApp(
        theme: buildCoconutThemeData(),
        home: Scaffold(
          body: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FiatSwapSlot(
                  visible: visible,
                  alignment: Alignment.centerRight,
                  child: FiatSwapButton(
                    label: '₿',
                    fiatMode: false,
                    enabled: true,
                    onSwap: () => swaps++,
                    height: 44,
                    spacing: 8,
                    leading: true,
                  ),
                ),
                const Text('100,000'),
              ],
            ),
          ),
        ),
      ),
    );
    final slot = find.byType(FiatSwapSlot);
    final button = find.byType(FiatSwapButton);
    double opacity() => tester.widget<Opacity>(find.ancestor(of: button, matching: find.byType(Opacity)).first).opacity;

    await pumpSlot(true);
    expect(find.semantics.byLabel(t.swap_input_unit), findsOne);
    final room = tester.getSize(slot).width;
    final rect = tester.getRect(button);
    expect(rect.right, tester.getRect(find.text('100,000')).left);

    await pumpSlot(false);
    // Still whole on the first frame, so the button never cuts out.
    expect(tester.getSize(slot).width, room);
    expect(opacity(), 1);
    expect(find.semantics.byLabel(t.swap_input_unit), findsNothing);
    await tester.tapAt(rect.center);
    expect(swaps, 0);

    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.getSize(slot).width, inExclusiveRange(0, room));
    expect(opacity(), inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    expect(tester.getSize(slot).width, 0);

    await pumpSlot(true);
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.getSize(slot).width, inExclusiveRange(0, room));
    await tester.pumpAndSettle();
    expect(tester.getSize(slot).width, room);
    await tester.tap(button);
    expect(swaps, 1);
  });

  testWidgets('bitcoin mode without a price: gray message, dimmed disabled button, taps do nothing', (tester) async {
    var swaps = 0;
    await pumpLine(tester, onSwap: () => swaps++);
    final message = find.text(t.utility.p2p_calculator.offline_price_unavailable);
    expect(tester.widget<Text>(message).style!.color, tester.element(message).coconutColors.secondaryText);
    final button = find.byType(ShrinkAnimationButton);
    expect(tester.widget<ShrinkAnimationButton>(button).isActive, isFalse);
    expect(
      find.ancestor(of: button, matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0.4)),
      findsOneWidget,
    );
    await tester.tap(message);
    await tester.tap(button);
    expect(swaps, 0);
  });

  testWidgets('fiat mode without a price: danger message, the button still calls onSwap', (tester) async {
    var swaps = 0;
    await pumpLine(tester, fiat: true, onSwap: () => swaps++);
    final message = find.text(t.utility.p2p_calculator.offline_price_unavailable);
    expect(tester.widget<Text>(message).style!.color, tester.element(message).coconutColors.danger);
    await tester.tap(find.byType(ShrinkAnimationButton));
    expect(swaps, 1);
  });

  testWidgets('one accessible button announces the active unit', (tester) async {
    await pumpLine(tester, text: '≈ ₩ 145,000');
    final node = tester.getSemantics(find.bySemanticsLabel(t.swap_input_unit));
    final data = node.getSemanticsData();
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.flagsCollection.isEnabled.toBoolOrNull(), isTrue);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    expect(data.value, 'BTC');
    expect(node.childrenCount, 0);
  });

  testWidgets(
    'mode change crossfades: at 150 ms both lines are present, the fiat one between 0 and 6 px below its rest position; after 300 ms only the new one',
    (tester) async {
      await pumpLine(tester, text: '≈ ₩ 145,000');
      await pumpLine(tester, fiat: true, text: '≈ 0.001 BTC');
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('≈ ₩ 145,000'), findsOneWidget);
      final fiatText = find.text('≈ 0.001 BTC');
      final during = tester.getCenter(fiatText).dy;
      final fade = tester.widget<FadeTransition>(
        find.ancestor(of: fiatText, matching: find.byType(FadeTransition)).first,
      );
      expect(fade.opacity.value, greaterThan(0));
      expect(fade.opacity.value, lessThan(1));
      await tester.pump(const Duration(milliseconds: 150));
      // The controller dismisses the outgoing child on the first tick past its duration.
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('≈ ₩ 145,000'), findsNothing);
      final offset = during - tester.getCenter(fiatText).dy;
      expect(offset, greaterThan(0));
      expect(offset, lessThan(6));
    },
  );

  testWidgets('a long line at 320 px wide and 2.0× text scales down without overflow', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    const longText = '≈ Rp 33,600,000,000,000,000.00';
    await pumpLine(tester, text: longText);
    expect(find.text(longText), findsOneWidget);
    expect(tester.getTopRight(find.text(longText)).dx, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
  });
}
