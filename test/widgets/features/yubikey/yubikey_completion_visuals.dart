part of 'yubikey_visual_test.dart';

void _completionVisuals() {
  testWidgets('confirmation keeps its button and clears the recovery input after the fade', (tester) async {
    FakeYubikeyNative().install();
    final storage = FakeLockStorage()..writeGate = Completer<void>();
    final setup = YubikeyEnableScreen(
      service: YubikeyLockService.forTesting(
        repository: YubikeyLockRepository(storage: storage),
        platform: YubikeyPlatform.withRandom(Random(4)),
      ),
      requirements: () => (subscriptionIsActive: true, hasPin: true, allHotWalletsBackedUp: true),
      authenticateLocal: (_) async => true,
    );
    final root = await _mount(
      tester,
      Builder(
        builder:
            (context) => Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => setup)),
                child: const Text('Wallet settings'),
              ),
            ),
      ),
    );
    await _tap(tester, 'Wallet settings');
    await tester.pumpAndSettle();
    final copy = t.yubikey_lock;
    await _tap(tester, copy.enrollment_flow.ready_connect);
    await tester.pumpAndSettle();
    final code = tester.widget<YubikeyRecoveryCodeScreen>(find.byType(YubikeyRecoveryCodeScreen)).draft.display;
    final written = find.text(copy.recovery.written_down);
    final footer = find.byType(InlineActionButton);
    final before = tester.getRect(footer);
    final appBar = find.byType(AppBar);
    final appBarElement = tester.element(appBar);
    final title = find.descendant(of: appBar, matching: find.text(copy.title));
    final back = find.byTooltip(MaterialLocalizations.of(appBarElement).backButtonTooltip).hitTestable();
    final titleBounds = tester.getRect(title);
    final backBounds = tester.getRect(back);
    final revealTitle = find.text(copy.recovery.write_down);
    final formTitle = find.text(copy.recovery.confirm_code);
    final groups = code.split('-');
    Future<void> captureReentry(int frame) => _save(
      tester,
      root,
      '.frames/recovery-to-reentry/${frame.toString().padLeft(3, '0')}',
      destination: yubikeyDeltaRenderDir,
    );
    await captureReentry(0);
    await tester.tap(written);
    await tester.pump();
    for (var frame = 1; frame <= 16; frame++) {
      await tester.pump(_sheetFrame);
      if (frame == 1) {
        expect(_paintedOpacity(revealTitle), greaterThan(0));
        expect(_paintedOpacity(formTitle), 0);
      }
      expect(_paintedOpacity(title), 1, reason: 'app bar title in frame $frame');
      expect(_paintedOpacity(back), 1, reason: 'back button in frame $frame');
      expect(tester.element(appBar), same(appBarElement));
      expect(tester.getRect(title), titleBounds);
      expect(tester.getRect(back), backBounds);
      expect(_paintedOpacity(revealTitle) * _paintedOpacity(formTitle), 0);
      if (_paintedOpacity(revealTitle) > 0) {
        for (final (index, group) in groups.indexed) {
          final digits = find.descendant(
            of: find.byKey(ValueKey('yubikey-recovery-group-$index')),
            matching: find.byType(Text),
          );
          expect(tester.widgetList<Text>(digits).skip(1).map((text) => text.data).join(), group);
        }
      }
      expect(tester.getRect(footer), before);
      await captureReentry(frame);
    }
    expect(tester.widget<InlineActionButton>(footer).isActive, isTrue);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), code);
    await tester.pump();
    final input = find.byType(EditableText);
    final controller = tester.widget<CoconutTextField>(find.byType(CoconutTextField)).controller;
    final confirm = find.text(t.confirm);
    final buttonCenter = tester.getCenter(confirm);

    var frame = 0;
    Future<void> capture() => _save(
      tester,
      root,
      '.frames/recovery-to-enabled/${(frame++).toString().padLeft(3, '0')}',
      destination: yubikeyDeltaRenderDir,
    );
    await capture();
    await tester.tap(confirm);
    await tester.pump();
    expect(formTitle, findsOneWidget);
    for (var step = 0; step < 20; step++) {
      expect(tester.getCenter(confirm), buttonCenter);
      final opacity = _paintedOpacity(input);
      expect(controller.text, opacity > 0 ? code : isEmpty, reason: 'confirmation frame ${step + 1}, opacity $opacity');
      if (opacity > 0) expect(tester.widget<EditableText>(input).controller.text, code);
      await capture();
      await tester.pump(_sheetFrame);
    }
    final progress = find.text(copy.setup_in_progress);
    expect(progress, findsOneWidget);
    expect(controller.text, isEmpty);
    expect(tester.getCenter(progress).dx, 195);
    final titleTop = tester.getTopLeft(progress).dy;
    expect(storage.writes, 0);

    storage.writeGate!.complete();
    await tester.pump();
    for (var step = 0; step <= 62; step++) {
      await tester.pump(_sheetFrame);
      expect(find.byType(EditableText), findsNothing);
      expect(tester.getCenter(confirm), buttonCenter);
      expect(_paintedOpacity(progress) * _paintedOpacity(find.text(copy.enabled)), 0);
      await capture();
    }
    await tester.pumpAndSettle();
    expect(find.text(copy.setup_in_progress), findsNothing);
    expect(find.text(copy.enabled).hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(find.text(copy.enabled)).dy, titleTop);
    expect(storage.writes, 1);
    await _tap(tester, t.confirm);
    await tester.pumpAndSettle();
    expect(find.text('Wallet settings').hitTestable(), findsOneWidget);
    expect(find.byType(YubikeyEnableScreen, skipOffstage: false), findsNothing);
  });
}
