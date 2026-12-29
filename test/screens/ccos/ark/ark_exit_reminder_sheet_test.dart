import 'package:coconut_wallet/ccos/features/ark/ark_expiry_reminder.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_exit_reminder_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../ccos/features/ark/ark_test_fakes.dart';

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  Future<Future<bool>> open(WidgetTester tester, FakeArkReminder reminder) async {
    final wallet = await fakeArkWalletProvider(reminder: reminder);
    await wallet.createNew();
    await wallet.syncNow();
    late Future<bool> result;
    await tester.pumpWidget(
      ChangeNotifierProvider<ArkWalletProvider>.value(
        value: wallet,
        child: MaterialApp(
          theme: buildCoconutThemeData(),
          home: Builder(
            builder:
                (context) =>
                    TextButton(onPressed: () => result = showArkExitReminderSheet(context), child: const Text('open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('before asking, it explains why and continue opens the system prompt, then the exit goes on', (
    tester,
  ) async {
    final reminder = FakeArkReminder()..access_ = ArkNotificationAccess.askable;
    final result = await open(tester, reminder);

    expect(find.text(t.ark_wallet.exit_reminder_title), findsOneWidget);
    expect(find.byKey(const Key('ark-exit-reminder-skip')), findsNothing);
    await tester.tap(find.byKey(const Key('ark-exit-reminder-confirm')));
    await tester.pumpAndSettle();

    expect(reminder.asked, 1);
    expect(await result, isTrue);
  });

  testWidgets('declining in the system prompt still lets the exit go on', (tester) async {
    final reminder = FakeArkReminder()..access_ = ArkNotificationAccess.askable;
    final result = await open(tester, reminder);

    await tester.tap(find.byKey(const Key('ark-exit-reminder-confirm')));
    await tester.pumpAndSettle();

    expect(reminder.access_, ArkNotificationAccess.blocked);
    expect(await result, isTrue);
  });

  testWidgets('once blocked, settings opens the app settings and waits for another tap', (tester) async {
    final reminder = FakeArkReminder()..access_ = ArkNotificationAccess.blocked;
    final result = await open(tester, reminder);

    expect(find.text(t.ark_wallet.exit_reminder_blocked_title), findsOneWidget);
    expect(find.text(t.ark_wallet.exit_reminder_title), findsNothing);

    await tester.tap(find.byKey(const Key('ark-exit-reminder-confirm')));
    await tester.pumpAndSettle();

    expect(reminder.settingsOpened, 1);
    expect(reminder.asked, 0);
    expect(await result, isFalse);
  });

  testWidgets('once blocked, the exit can still go on without notifications', (tester) async {
    final reminder = FakeArkReminder()..access_ = ArkNotificationAccess.blocked;
    final result = await open(tester, reminder);

    await tester.tap(find.byKey(const Key('ark-exit-reminder-skip')));
    await tester.pumpAndSettle();

    expect(reminder.settingsOpened, 0);
    expect(await result, isTrue);
  });
}
