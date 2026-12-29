import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_send_attempt.dart';
import 'package:coconut_wallet/widgets/features/payjoin/payjoin_status_mark.dart';
import 'package:coconut_wallet/widgets/features/send/payjoin_send_progress_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  Future<int Function()> pump(WidgetTester tester, PayjoinSendStage stage) async {
    var closes = 0;
    await tester.binding.setSurfaceSize(const Size(393, 852));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
        home: Scaffold(
          body: PayjoinSendProgressView(
            stage: ValueNotifier(stage),
            deadline: ValueNotifier(null),
            signsAgain: true,
            onSendWithoutPayjoin: () {},
            onRetry: () {},
            onClose: () => closes++,
          ),
        ),
      ),
    );
    await tester.pump();
    return () => closes;
  }

  final closable = [
    PayjoinSendStage.contactingReceiver,
    PayjoinSendStage.waitingForReceiver,
    PayjoinSendStage.receiverSilent,
    PayjoinSendStage.serverUnreachable,
    PayjoinSendStage.cannotJoin,
  ];

  for (final stage in closable) {
    testWidgets('${stage.name}: the close button and system back both ask to close', (tester) async {
      final closes = await pump(tester, stage);

      await tester.tap(find.byType(IconButton));
      await tester.pump();
      expect(closes(), 1);

      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(closes(), 2);
    });
  }

  testWidgets('receiverAddedInput: no close button, back does nothing', (tester) async {
    final closes = await pump(tester, PayjoinSendStage.receiverAddedInput);

    expect(find.byType(IconButton), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(closes(), 0);
  });

  bool waitingRowFailed(WidgetTester tester) =>
      tester.widgetList<PayjoinStatusMark>(find.byType(PayjoinStatusMark)).any((m) => m.isFailed);

  testWidgets('a silent receiver shows the failed mark instead of a spinner', (tester) async {
    await pump(tester, PayjoinSendStage.receiverSilent);
    expect(waitingRowFailed(tester), isTrue);
  });

  testWidgets('a refusing receiver shows the failed mark', (tester) async {
    await pump(tester, PayjoinSendStage.cannotJoin);
    expect(waitingRowFailed(tester), isTrue);
  });

  testWidgets('while still waiting, no failed mark', (tester) async {
    await pump(tester, PayjoinSendStage.waitingForReceiver);
    expect(waitingRowFailed(tester), isFalse);
  });
}
