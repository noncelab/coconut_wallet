import 'package:coconut_wallet/ccos/features/ark/ark_expiry_reminder.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_open_reminder_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../ccos/features/ark/ark_test_fakes.dart';

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  Future<void> open(WidgetTester tester, FakeArkReminder reminder) async {
    final wallet = await fakeArkWalletProvider(reminder: reminder);
    await wallet.createNew();
    await wallet.syncNow();
    await tester.pumpWidget(
      ChangeNotifierProvider<ArkWalletProvider>.value(
        value: wallet,
        child: MaterialApp(
          theme: buildCoconutThemeData(),
          home: Builder(
            builder:
                (context) => TextButton(onPressed: () => showArkOpenReminderSheet(context), child: const Text('open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('explains why, and continue opens the system prompt', (tester) async {
    final reminder = FakeArkReminder()..access_ = ArkNotificationAccess.askable;
    await open(tester, reminder);
    expect(find.text(t.ark_wallet.open_reminder_title), findsOneWidget);

    await tester.tap(find.byKey(const Key('ark-open-reminder-continue')));
    await tester.pumpAndSettle();

    expect(reminder.asked, 1);
    expect(find.text(t.ark_wallet.open_reminder_title), findsNothing);
  });

  testWidgets('later closes without asking', (tester) async {
    final reminder = FakeArkReminder()..access_ = ArkNotificationAccess.askable;
    await open(tester, reminder);

    await tester.tap(find.byKey(const Key('ark-open-reminder-later')));
    await tester.pumpAndSettle();

    expect(reminder.asked, 0);
    expect(find.text(t.ark_wallet.open_reminder_title), findsNothing);
  });
}
