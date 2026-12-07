part of 'yubikey_visual_test.dart';

const _pr4cOutput = String.fromEnvironment('YUBIKEY_PR4C_RENDER_DIR');

Future<void> _savePr4c(WidgetTester tester, GlobalKey boundary, String name) =>
    _save(tester, boundary, name, destination: _pr4cOutput);

void _pr4cVisuals() {
  group('PR4c selected visuals', () {
    for (final theme in _themes) {
      testWidgets('selected enabled E in ${theme.name} morphs once and shows a still with reduced motion', (
        tester,
      ) async {
        final name = 'enabled-e-${theme.name}';
        var confirmed = false;
        final boundary = await _mount(tester, YubikeyEnabledScreen(onConfirm: () => confirmed = true), variant: theme);
        if (_pr4cOutput.isNotEmpty) {
          await tester.pump();
          for (var frame = 0; frame < 42; frame++) {
            await tester.pump(const Duration(milliseconds: 60));
            await _savePr4c(tester, boundary, '.frames/$name/${frame.toString().padLeft(3, '0')}');
          }
        }
        await tester.pumpAndSettle();
        expect(find.text(t.yubikey_lock.enabled), findsOneWidget);
        expect(find.byType(Lottie), findsNothing);
        await _savePr4c(tester, boundary, name);
        await _tap(tester, t.confirm);
        expect(confirmed, isTrue);

        final still = await _mount(
          tester,
          YubikeyEnabledScreen(onConfirm: () {}),
          variant: theme,
          disabledAnimations: true,
        );
        await tester.pump();
        expect(
          tester
              .widgetList<TweenAnimationBuilder<double>>(find.byType(TweenAnimationBuilder<double>))
              .map((widget) => widget.duration),
          everyElement(Duration.zero),
        );
        expect(tester.binding.hasScheduledFrame, isFalse);
        await _savePr4c(tester, still, '$name-still');
      });

      testWidgets('selected recovery A shows matching side-by-side buttons in ${theme.name}', (tester) async {
        final boundary = await _mount(
          tester,
          YubikeyRecoveryCodeScreen(draft: _RenderDraft(), onConfirmed: (_) {}),
          variant: theme,
        );
        await tester.pumpAndSettle();
        final copy = t.yubikey_lock.recovery;
        final download = find.text(copy.download);
        final reroll = find.text(copy.new_code);
        expect(tester.getCenter(download).dy, closeTo(tester.getCenter(reroll).dy, .01));
        final buttons = tester.widgetList<BottomActionButton>(find.byType(BottomActionButton));
        expect(buttons.map((button) => button.iconPath), [
          CommonActionIconPath.download,
          CommonActionIconPath.arrowReload,
        ]);
        await _savePr4c(tester, boundary, 'recovery-a-${theme.name}');
      });
    }
  });
}
