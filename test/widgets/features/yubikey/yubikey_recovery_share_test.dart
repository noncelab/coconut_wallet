import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/routes/route_observer.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_enable_screen.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_recovery_code_screen.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/widgets/common/buttons/bottom_action_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../fixtures/yubikey/yubikey_fakes.dart';

void main() {
  for (final leavesTask in [false, true]) {
    testWidgets(
      leavesTask ? 'leaving the wallet task during share discards the draft' : 'owned share round-trip keeps the draft',
      (tester) async {
        LocaleSettings.setLocaleSync(AppLocale.ko);
        final root = (await tester.runAsync(() => Directory.systemTemp.createTemp()))!;
        addTearDown(() => root.delete(recursive: true));
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
        final opened = Completer<void>.sync();
        final shareReply = Completer<String>.sync();
        messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/share'), (call) async {
          final source = File((call.arguments as Map)['paths'].single as String);
          final pluginCache = await Directory('${root.path}/share_plus').create();
          await source.copy('${pluginCache.path}/${source.uri.pathSegments.last}');
          opened.complete();
          return shareReply.future;
        });
        final leftNativeTask = Completer<bool>.sync();
        messenger.setMockMethodCallHandler(
          const MethodChannel('onl.coconut.wallet/yubikey/recovery-share'),
          (call) async => switch (call.method) {
            'begin' => true,
            'didLeave' => leftNativeTask.future,
            'end' => true,
            _ => throw MissingPluginException(),
          },
        );
        final storage = FakeLockStorage();
        FakeYubikeyNative().install();
        final service = YubikeyLockService.forTesting(
          repository: YubikeyLockRepository(storage: storage),
          platform: YubikeyPlatform.withRandom(Random(4)),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
            navigatorObservers: [routeObserver],
            home: YubikeyEnableScreen(
              service: service,
              requirements: () => (subscriptionIsActive: true, hasPin: true, allHotWalletsBackedUp: true),
              authenticateLocal: (_) async => true,
            ),
          ),
        );
        await _tap(tester, t.yubikey_lock.enrollment_flow.ready_connect);
        await tester.pumpAndSettle();
        final draft = tester.widget<YubikeyRecoveryCodeScreen>(find.byType(YubikeyRecoveryCodeScreen)).draft;
        final original = draft.display;

        final download =
            find
                .ancestor(of: find.text(t.yubikey_lock.recovery.download), matching: find.byType(BottomActionButton))
                .first;
        final onPressed = tester.widget<BottomActionButton>(download).onTap;
        Future<void>? downloadComplete;
        await tester.runAsync(() async {
          downloadComplete = Function.apply(onPressed, []) as Future<void>?;
        });
        await tester.pump();
        await tester.runAsync(() => opened.future.timeout(const Duration(seconds: 10)));

        expect(find.text(t.yubikey_lock.recovery.write_down), findsNothing);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        if (leavesTask) {
          leftNativeTask.complete(true);
          await tester.runAsync(() async {
            await downloadComplete?.timeout(const Duration(seconds: 10));
            final files = await root.list(recursive: true).where((entry) => entry is File).toList();
            expect(files, isEmpty);
            expect(shareReply.isCompleted, isFalse, reason: 'Cancel cleans both PDFs before the plugin responds.');
          });
        } else {
          shareReply.complete('');
          await tester.runAsync(() async {
            await Future<void>.delayed(Duration.zero);
          });
          expect(find.text(t.yubikey_lock.recovery.write_down), findsNothing);
        }
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        if (leavesTask) shareReply.complete('');
        if (!leavesTask) leftNativeTask.complete(false);
        await tester.runAsync(() async {
          await downloadComplete?.timeout(const Duration(seconds: 10));
        });
        await tester.pumpAndSettle();
        if (leavesTask) {
          expect(() => draft.display, throwsStateError);
          expect(find.text(t.yubikey_lock.setup_cancelled), findsOneWidget);
          expect(storage.writes, 0);
        } else {
          expect(draft.display == original, isTrue);
          expect(find.text(t.yubikey_lock.recovery.write_down), findsOneWidget);
          expect(storage.writes, 0);
          await _tap(tester, t.yubikey_lock.recovery.written_down);
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(EditableText), original);
          await _tap(tester, t.confirm);
          await tester.pumpAndSettle();
          expect(find.text(t.yubikey_lock.enabled), findsOneWidget);
          expect(storage.writes, 1);
        }
      },
    );
  }
}

Future<void> _tap(WidgetTester tester, String label) async {
  final button = find.text(label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pump();
}
