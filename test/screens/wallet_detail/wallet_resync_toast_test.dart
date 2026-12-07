import 'dart:async';

import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/error/app_error.dart';
import 'package:coconut_wallet/model/node/wallet_fetch_progress.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_completion.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_resync/wallet_resync_screen.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Nodes extends Fake with ChangeNotifier implements NodeProvider {
  final recheck = Completer<Result<bool>>();
  int checks = 0;

  @override
  Future<Result<bool>> verifyCurrentConnectionHealth() =>
      ++checks == 1 ? Future.value(Result.success(true)) : recheck.future;

  @override
  Stream<WalletFetchProgress> getWalletFetchProgressStream(int walletId) => const Stream.empty();

  @override
  DateTime? getLastResyncTimestamp(int walletId) => null;
}

class _Connectivity extends ChangeNotifier implements ConnectivityProvider {
  @override
  bool get isInternetOn => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final completionShowing in [false, true]) {
    testWidgets('Round 6: resync back warning shows immediately | YubiKey completion $completionShowing', (
      tester,
    ) async {
      final nodes = _Nodes();
      final connectivity = _Connectivity();
      addTearDown(nodes.dispose);
      addTearDown(connectivity.dispose);
      const completion = 'YubiKey settings saved';
      const home = 'App settings';
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<NodeProvider>.value(value: nodes),
            ChangeNotifierProvider<ConnectivityProvider>.value(value: connectivity),
          ],
          child: MaterialApp(theme: buildCoconutThemeData(), home: const Scaffold(body: Center(child: Text(home)))),
        ),
      );

      final origin = tester.element(find.text(home));
      if (completionShowing) {
        showYubikeyCompletionToast(origin, completion);
        await tester.pumpAndSettle();
        expect(find.text(completion), findsOneWidget);
      }
      unawaited(Navigator.of(origin).push(MaterialPageRoute<void>(builder: (_) => const WalletResyncScreen(id: 1))));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.wallet_resync_screen.confirm.cta));
      await tester.pump();
      expect(nodes.checks, 2);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 50));
      final screen = find.byType(WalletResyncScreen);
      expect(screen, findsOneWidget);
      final warning = find.text(t.wallet_resync_screen.exit_blocked_toast);
      final immediate = warning.evaluate().toList();
      var copies = 0;
      if (!completionShowing) {
        CoconutToast.showBottomToast(context: tester.element(screen), text: t.copied);
        await tester.pump();
        copies = find.text(t.copied).evaluate().length;
      }

      nodes.recheck.complete(Result.failure(ErrorCodes.networkError));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(screen, findsNothing);
      expect(find.text(home), findsOneWidget);
      final notices = {...immediate, ...warning.evaluate()};
      for (var tick = 0; tick < 70; tick++) {
        await tester.pump(const Duration(milliseconds: 100));
        notices.addAll(warning.evaluate());
      }
      expect(immediate, hasLength(1), reason: 'show the warning before leaving the resync screen');
      expect(notices, hasLength(1), reason: 'the warning must not be replayed on app settings');
      if (!completionShowing) expect(copies, 1);
      expect(warning, findsNothing);
    });
  }
}
