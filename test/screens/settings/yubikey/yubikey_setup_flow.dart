part of 'yubikey_management_flow_test.dart';

void _setupFlowTests() {
  group('Guided enrollment', () {
    Future<_Harness> open(WidgetTester tester, {bool ready = true, bool biometric = false}) async {
      final h = _Harness(tester);
      await h.setUp(enabled: false, pinSet: ready, pinPresent: ready, useBiometric: biometric);
      h.wallets.walletItemListNotifier.value = [
        _ChecklistWallet(3, '생활비', backedUp: ready),
        _ChecklistWallet(4, '보기 전용'),
      ];
      await h.show(routes: buildAppRoutes());
      await h.manage();
      return h;
    }

    Future<void> startConnection(_Harness h) async {
      await h.tapText(t.yubikey_lock.enrollment_flow.start);
      await h.settle(7);
      final screen = find.byType(YubikeyEnableScreen);
      await h.tester.tap(find.descendant(of: screen, matching: find.byType(CoconutButton)).hitTestable());
      await h.settle(20);
    }

    Finder appBarBack(WidgetTester tester) {
      final screen = find.byType(YubikeyEnableScreen);
      final tooltip = MaterialLocalizations.of(tester.element(screen)).backButtonTooltip;
      return find.descendant(of: screen, matching: find.byTooltip(tooltip)).hitTestable();
    }

    test('uses the existing wallet backup terminology for each locale', () {
      for (final (locale, term) in [
        (AppLocale.en, 'mnemonic'),
        (AppLocale.de, 'mnemonik'),
        (AppLocale.es, 'mnemónic'),
        (AppLocale.th, 'วลีกู้คืน'),
        (AppLocale.id, 'seed phrase'),
      ]) {
        final flow = locale.translations.yubikey_lock.enrollment_flow;
        expect(flow.backup.toLowerCase(), contains(term), reason: locale.name);
        expect(flow.backup_action.toLowerCase(), contains(term), reason: locale.name);
      }
      final flow = AppLocale.id.translations.yubikey_lock.enrollment_flow;
      for (final text in [flow.pin, flow.pin_action, flow.auth_status]) {
        expect(text, contains('PIN aplikasi'));
      }
    });

    for (final cancelled in [true, false]) {
      testWidgets(
        'a double tap on return after ${cancelled ? 'cancellation' : 'timeout'} stays in preparation',
        (tester) async {
          await tester.runAsync(loadYubikeyRenderFonts);
          final h = _Harness(tester);
          await h.setUp(enabled: false, viewport: const Size(393, 852));
          await h.show();
          await h.manage();
          if (cancelled) {
            h.native.hold = Completer<void>();
          } else {
            h.native.error = PlatformException(code: 'TIMEOUT');
          }
          await startConnection(h);
          if (cancelled) {
            if (debugDefaultTargetPlatformOverride == TargetPlatform.iOS) {
              h.native.error = PlatformException(code: 'CANCELLED');
              h.native.hold!.complete();
            } else {
              await h.tapText(t.cancel);
            }
            await h.settle();
          }
          expect(find.byType(TextButton).hitTestable(), findsNothing);
          final point = tester.getCenter(appBarBack(tester));
          await tester.tapAt(point);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 80));
          await tester.tapAt(point);
          await h.settle();
          expect(find.byType(YubikeyEnableScreen), findsNothing);
          expect(find.text(t.yubikey_lock.before_enabling.title), findsOneWidget);
          expect(h.native.calls.where((call) => call.method == 'register'), hasLength(1));
          expect(h.storage.writes, 0);
          await h.tapText(t.yubikey_lock.enrollment_flow.start);
          await h.settle();
          expect(find.byType(YubikeyEnableScreen), findsOneWidget);
        },
        variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
      );
    }

    for (final pinReady in [false, true]) {
      testWidgets('expired subscriptions keep both entry points for ${pinReady ? 'backup' : 'PIN setup'}', (
        tester,
      ) async {
        final h = _Harness(tester);
        await h.setUp(enabled: false, pinSet: pinReady, pinPresent: pinReady, network: NetworkType.mainnet);
        h.wallets.walletItemListNotifier.value = [_ChecklistWallet(1, '생활비', backedUp: false)];
        final entitlement = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
        addTearDown(entitlement.dispose);
        await h.show(premium: entitlement, routes: buildAppRoutes());
        await h.manage();
        entitlement.emit(const PremiumState(PremiumStatus.expired));
        await h.settle();
        final flow = t.yubikey_lock.enrollment_flow;
        final row = find.byWidgetPredicate((w) => w is SingleButton && w.title == (pinReady ? flow.backup : flow.pin));
        final button = find.widgetWithText(CoconutButton, pinReady ? flow.backup_action : flow.pin_action);
        final destination = find.byType(pinReady ? HotWalletMnemonicBackupGuideScreen : PinSettingScreen);
        for (final entry in [row, button]) {
          expect(tester.widget<SingleButton>(row).onPressed, isNotNull);
          expect(tester.widget<CoconutButton>(button).isActive, isTrue);
          await tester.tap(entry);
          await h.settle();
          expect(destination, findsOneWidget);
          await tester.binding.handlePopRoute();
          await h.settle();
        }
        expect(h.native.calls.where((c) => c.method == 'register'), isEmpty);
        expect(h.storage.writes, 0);
      });
    }

    testWidgets('expiry disables only registration and renewal restores it', (tester) async {
      final h = _Harness(tester);
      await h.setUp(enabled: false, network: NetworkType.mainnet);
      final entitlement = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
      addTearDown(entitlement.dispose);
      await h.show(premium: entitlement);
      await h.manage();
      final flow = t.yubikey_lock.enrollment_flow;
      final row = find.byWidgetPredicate((w) => w is SingleButton && w.title == flow.register);
      final button = find.widgetWithText(CoconutButton, flow.start);
      final oldTap = tester.widget<SingleButton>(row).onPressed!;
      entitlement.emit(const PremiumState(PremiumStatus.expired));
      await h.settle();
      expect(tester.widget<SingleButton>(row).onPressed, isNull);
      expect(tester.widget<CoconutButton>(button).isActive, isFalse);
      oldTap();
      await tester.tap(button);
      await h.settle();
      expect(find.byType(YubikeyEnableScreen), findsNothing);
      expect(h.storage.writes, 0);
      entitlement.emit(const PremiumState(PremiumStatus.active));
      await h.settle();
      await tester.tap(row);
      await h.settle();
      expect(find.byType(YubikeyEnableScreen), findsOneWidget);
    });

    for (final hasPin in [false, true]) {
      testWidgets('expiry during the PIN read ${hasPin ? 'blocks registration' : 'allows PIN setup'}', (tester) async {
        final h = _Harness(tester);
        await h.setUp(enabled: false, pinSet: hasPin, pinPresent: hasPin, network: NetworkType.mainnet);
        final entitlement = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
        addTearDown(entitlement.dispose);
        await h.show(premium: entitlement);
        await h.manage();
        final read = Completer<void>();
        var started = false;
        h.beforePinRead = () {
          started = true;
          return read.future;
        };
        final flow = t.yubikey_lock.enrollment_flow;
        await h.tapText(hasPin ? flow.start : flow.pin_action);
        try {
          expect(started, isTrue);
          entitlement.emit(const PremiumState(PremiumStatus.expired));
        } finally {
          read.complete();
          await h.settle();
        }
        expect(find.byType(PinSettingScreen), hasPin ? findsNothing : findsOneWidget);
        expect(find.byType(YubikeyEnableScreen), findsNothing);
        expect(h.storage.writes, 0);
      });
    }

    for (final step in ['pin', 'backup', 'registration']) {
      testWidgets('the $step row keeps its appearance until the return transition completes', (tester) async {
        final h = _Harness(tester);
        await h.setUp(enabled: false, pinSet: step != 'pin', pinPresent: step != 'pin');
        h.wallets.walletItemListNotifier.value = [_ChecklistWallet(3, '생활비', backedUp: step == 'registration')];
        await h.show(routes: buildAppRoutes());
        await h.manage();
        final flow = t.yubikey_lock.enrollment_flow;
        final (label, action) = switch (step) {
          'pin' => (flow.pin, flow.pin_action),
          'backup' => (flow.backup, flow.backup_action),
          _ => (flow.register, flow.start),
        };
        final row = find.byWidgetPredicate((w) => w is SingleButton && w.title == label, skipOffstage: false);
        final button = find.byWidgetPredicate((w) => w is CoconutButton && w.text == action, skipOffstage: false);
        final original = tester.widget<SingleButton>(row);
        void expectPending() {
          final pending = tester.widget<SingleButton>(row);
          expect(pending.onPressed, isNull);
          expect(pending.titleStyle, original.titleStyle);
          expect(pending.subtitleStyle, original.subtitleStyle);
          expect(pending.rightElement, isNull);
          expect(tester.widget<CoconutButton>(button).isActive, isTrue);
        }

        await tester.tap(button);
        await h.settle();
        expectPending();
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expectPending();
        await h.settle();
        expect(tester.widget<SingleButton>(row).onPressed, isNotNull);
        expect(h.storage.writes, 0);
      });
    }

    testWidgets('only the current settings row has an arrow and a tap action', (tester) async {
      final h = await open(tester, ready: false);
      expect(find.text(t.yubikey_lock.manage.off), findsNothing);
      expect(find.text('켜기 전에 할 일'), findsOneWidget);
      expect(find.byIcon(Icons.keyboard_arrow_right_rounded), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_unchecked), findsNWidgets(3));
      expect(find.text('보기 전용'), findsNothing);
      await h.tapText('생활비');
      await h.settle();
      expect(find.byType(HotWalletMnemonicBackupGuideScreen), findsNothing);
      await h.tapText('앱 비밀번호');
      await h.settle();
      expect(find.byType(PinSettingScreen), findsOneWidget);
    });

    testWidgets('the primary action opens PIN setup, then the first wallet still needing backup', (tester) async {
      final h = await open(tester, ready: false);
      final primary = find.text('앱 비밀번호 설정하기').hitTestable();
      expect(primary, findsOneWidget);
      expect(find.byType(CoconutSwitch), findsNothing);
      final center = tester.getCenter(primary);
      for (var i = 0; i < 5; i++) {
        await tester.tapAt(center);
      }
      await h.settle(12);
      expect(find.byType(PinSettingScreen, skipOffstage: false), findsOneWidget);
      for (final digit in '${_Harness.pin}${_Harness.pin}'.split('')) {
        await h.tapText(digit);
      }
      await h.settle(44);
      await h.tapText('니모닉 백업하기');
      await h.settle();
      expect(
        tester.widget<HotWalletMnemonicBackupGuideScreen>(find.byType(HotWalletMnemonicBackupGuideScreen)).walletId,
        3,
      );
      expect(h.storage.writes, 0);
    });

    testWidgets('offers the first unfinished local wallet until each backup is confirmed', (tester) async {
      final h = await open(tester);
      final first = _ChecklistWallet(7, '공동 경비', backedUp: false);
      final second = _ChecklistWallet(9, '여행', backedUp: false);
      final watch = _ChecklistWallet(8, '보기 전용');
      final flow = t.yubikey_lock.enrollment_flow;
      h.wallets.walletItemListNotifier.value = [first, watch, second];
      await h.settle();
      final later = find.ancestor(of: find.text(second.name), matching: find.byType(SingleButton));
      expect(tester.widget<SingleButton>(later).onPressed, isNull);
      await h.tapText(flow.backup_action);
      await h.settle();
      expect(
        tester.widget<HotWalletMnemonicBackupGuideScreen>(find.byType(HotWalletMnemonicBackupGuideScreen)).walletId,
        first.id,
      );
      h.navigator.currentState!.pop();
      await h.settle();
      expect(find.text(flow.backup_action), findsOneWidget);
      h.wallets.walletItemListNotifier.value = [_ChecklistWallet(first.id, first.name, backedUp: true), watch, second];
      await h.settle();
      await h.tapText(second.name);
      await h.settle();
      expect(
        tester.widget<HotWalletMnemonicBackupGuideScreen>(find.byType(HotWalletMnemonicBackupGuideScreen)).walletId,
        second.id,
      );
      expect(h.storage.writes, 0);
    });

    testWidgets('one start button opens a single enrollment route without starting hardware', (tester) async {
      final h = await open(tester);
      expect(find.textContaining('복구 코드를 적을 곳'), findsOneWidget);
      expect(find.text('켜기 전에 할 일'), findsOneWidget);
      final center = tester.getCenter(find.text('유비키 등록하기').hitTestable());
      for (var i = 0; i < 5; i++) {
        await tester.tapAt(center);
      }
      await h.settle(7);
      expect(find.byType(YubikeyEnableScreen, skipOffstage: false), findsOneWidget);
      expect(find.textContaining('1/4'), findsOneWidget);
      expect(h.native.calls.where((c) => c.method == 'register'), isEmpty);
    });

    testWidgets(
      'the enrollment app bar stays visible when the PIN sheet opens and closes',
      (tester) async {
        final h = await open(tester);
        final copy = t.yubikey_lock;
        final flow = copy.enrollment_flow;
        await h.tapText(flow.start);
        await h.settle();
        final title = find.descendant(of: find.byType(YubikeySetupPage), matching: find.text(copy.title));
        final originalTitle = tester.element(title);
        final originalBounds = tester.getRect(title);
        await h.tapText(flow.ready_connect);
        await h.settle();
        final sheet = find.byType(PinCheckScreen);
        expect(sheet, findsOneWidget);
        expect(_painted(title), isTrue);
        expect(tester.element(title), same(originalTitle));
        expect(tester.getRect(title), originalBounds);
        expect(originalBounds.bottom, lessThanOrEqualTo(tester.getTopLeft(sheet).dy));
        expect(find.text(t.pin_check_screen.text), findsOneWidget);
        expect(find.textContaining('2/4'), findsNothing);
        expect(find.textContaining(flow.auth_status), findsNothing);
        expect(find.text(copy.setup_in_progress), findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 80));
        expect(tester.element(title), same(originalTitle));
        await h.settle();
        await h.tapText(flow.reconnect);
        await h.settle();
        await h.enterPin();
        expect(find.byType(YubikeyRecoveryReveal), findsOneWidget);
        await tester.binding.handlePopRoute();
        await h.settle(10);
      },
      variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
    );

    testWidgets('the recovery draft identifies step three', (tester) async {
      final h = await open(tester, biometric: true);
      await startConnection(h);
      expect(find.byType(YubikeyRecoveryReveal), findsOneWidget);
      expect(find.textContaining('3/4'), findsOneWidget);
      final copy = t.yubikey_lock.recovery;
      final title = tester.widget<Text>(find.text(copy.write_down)).style!;
      final hint = tester.widget<Text>(find.text(copy.purpose)).style!;
      expect(title.fontSize!, greaterThanOrEqualTo(hint.fontSize!));
      await tester.binding.handlePopRoute();
      await h.settle(10);
    });

    testWidgets('step four checks the full code before saving and returns to management', (tester) async {
      final h = await open(tester, biometric: true);
      await startConnection(h);
      final code = tester.widget<YubikeyRecoveryReveal>(find.byType(YubikeyRecoveryReveal)).groups.join('-');
      await h.tapText(t.yubikey_lock.recovery.written_down);
      await h.settle(6);
      expect(find.textContaining('4/4'), findsOneWidget);
      final copy = t.yubikey_lock.recovery;
      final title = tester.widget<Text>(find.text(copy.confirm_code)).style!;
      final hint = tester.widget<Text>(find.text(copy.input_hint)).style!;
      expect(title.fontSize!, greaterThanOrEqualTo(hint.fontSize!));
      final input = find.byType(EditableText);
      await tester.enterText(input, code.replaceFirst(code[0], code[0] == 'A' ? 'B' : 'A'));
      await h.tapText(t.confirm);
      expect(find.text(t.yubikey_lock.recovery.incorrect), findsOneWidget);
      expect(h.storage.writes, 0);
      await tester.enterText(input, code);
      await h.tapText(t.confirm);
      await h.settle(25);
      expect(h.storage.writes, 1);
      await h.tapText(t.confirm);
      await h.settle(8);
      expect(find.text(t.yubikey_lock.manage.registered_keys), findsOneWidget);
    });

    for (final cancel in [true, false]) {
      testWidgets('offers reconnect and a return to preparation after ${cancel ? 'cancellation' : 'timeout'}', (
        tester,
      ) async {
        final h = await open(tester);
        if (cancel) {
          h.native.hold = Completer<void>();
        } else {
          h.native.error = PlatformException(code: 'TIMEOUT');
        }
        await startConnection(h);
        if (cancel) {
          await h.tapText(t.cancel);
          await h.settle(10);
        }
        expect(find.text(cancel ? t.yubikey_lock.setup_cancelled : t.yubikey_lock.errors.timeout), findsOneWidget);
        expect(find.text('유비키 다시 연결하기').hitTestable(), findsOneWidget);
        expect(find.byType(TextButton).hitTestable(), findsNothing);
        await tester.tap(appBarBack(tester));
        await h.settle(8);
        expect(find.text('유비키 등록하기').hitTestable(), findsOneWidget);
        expect(h.storage.writes, 0);
      });
    }
  });
}
