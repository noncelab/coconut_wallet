import 'dart:async';

import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_move_confirm_screen.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_move_parts.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_info_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../ccos/ccos_store_test_fakes.dart';
import '../../../ccos/features/ark/ark_test_fakes.dart';

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  const copy = ArkMoveCopy(
    confirm: 'confirm-title',
    running: 'running-title',
    failed: 'failed-title',
    button: 'go',
    doneDescription: 'done-desc',
    pendingDescription: 'pending-desc',
  );

  Future<void> pump(
    WidgetTester tester, {
    required Future<bool> Function() run,
    Future<bool> Function(BuildContext context)? authenticate,
    bool Function()? failedForOutdatedBalance,
  }) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final wallet = await fakeArkWalletProvider();
    await wallet.createNew();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PreferenceProvider>.value(value: FakeStorePreferences()),
          ChangeNotifierProvider<ArkWalletProvider>.value(value: wallet),
          ...fakeArkPriceProviders(),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          initialRoute: AnalyticsScreenNames.ccosArkWalletHome,
          routes: {
            AnalyticsScreenNames.ccosArkWalletHome:
                (context) => Scaffold(
                  body: Builder(
                    builder:
                        (context) => TextButton(
                          onPressed:
                              () => ArkMoveConfirmScreen.open(
                                context,
                                routeName: AnalyticsScreenNames.ccosArkWalletExportConfirm,
                                screen: ArkMoveConfirmScreen(
                                  copy: copy,
                                  icon: FeatureArkIconPath.txExporting,
                                  amountSats: 10000,
                                  rows: const [ArkInfoRow(label: 'route', value: 'onchain')],
                                  arrivalRow: const ArkInfoRow(label: 'arrives', value: 'soon'),
                                  authenticate: authenticate ?? (_) async => true,
                                  run: run,
                                  failedForOutdatedBalance: failedForOutdatedBalance,
                                ),
                              ),
                          child: const Text('open'),
                        ),
                  ),
                ),
          },
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> tapButton(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('ark-move-confirm-button')));
    await tester.pump();
  }

  testWidgets('a move rejected for an outdated balance explains it, other failures do not', (tester) async {
    var outdated = false;
    Future<void> runOnce() async {
      await pump(tester, run: () async => throw StateError('rejected'), failedForOutdatedBalance: () => outdated);
      await tapButton(tester);
      await tester.pump(const Duration(seconds: 1));
    }

    await runOnce();
    expect(find.byType(CoconutPopup), findsNothing);
    await tester.pumpWidget(const SizedBox());
    outdated = true;
    await runOnce();
    expect(find.byType(CoconutPopup), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(CoconutPopup), matching: find.text(t.close)));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(arkWrapWords('failed-title')), findsOneWidget);
  });

  testWidgets('nothing moves until the button on the confirm screen is pressed', (tester) async {
    var runs = 0;
    await pump(
      tester,
      run: () async {
        runs++;
        return true;
      },
    );

    expect(find.text(arkWrapWords('confirm-title')), findsOneWidget);
    expect(find.text('arrives'), findsOneWidget);
    expect(runs, 0);
  });

  testWidgets('running then done stays on the same screen and closes to the wallet home', (tester) async {
    final gate = Completer<bool>();
    await pump(tester, run: () => gate.future);

    await tapButton(tester);
    expect(find.text(arkWrapWords('running-title')), findsOneWidget);

    gate.complete(true);
    await tester.pumpAndSettle();
    expect(find.text(arkWrapWords('running-title')), findsOneWidget);
    expect(find.text('done-desc'), findsOneWidget);
    expect(find.text('arrives'), findsNothing);
    expect(find.text(t.done), findsOneWidget);

    await tester.tap(find.text(t.done));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('a deferred move says it continues and offers close', (tester) async {
    await pump(tester, run: () async => false);

    await tapButton(tester);
    await tester.pumpAndSettle();
    expect(find.text(arkWrapWords('running-title')), findsOneWidget);
    expect(find.text('pending-desc'), findsOneWidget);
    expect(find.text(t.close), findsOneWidget);
  });

  testWidgets('a failure shows the failed state', (tester) async {
    await pump(tester, run: () async => throw StateError('boom'));

    await tapButton(tester);
    await tester.pumpAndSettle();
    expect(find.text(arkWrapWords('failed-title')), findsOneWidget);
    expect(find.byKey(const Key('ark-move-result-failed')), findsOneWidget);
  });

  testWidgets('a cancelled authentication keeps the confirm screen and runs nothing', (tester) async {
    var runs = 0;
    await pump(
      tester,
      authenticate: (_) async => false,
      run: () async {
        runs++;
        return true;
      },
    );

    await tapButton(tester);
    await tester.pumpAndSettle();
    expect(find.text(arkWrapWords('confirm-title')), findsOneWidget);
    expect(runs, 0);
  });
}
