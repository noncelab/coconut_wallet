import 'dart:async';

import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_wallet_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../ccos/features/ark/ark_test_fakes.dart';

/// 생체 인증 창이 뜨기까지 시간이 걸리는 기기처럼, 인증 결과를 테스트가 정할 때까지 붙잡아 둔다
class _SlowBiometrics extends Fake implements AuthProvider {
  final pending = <Completer<bool>>[];

  @override
  bool get isAuthEnabled => true;

  @override
  Future<bool> isBiometricsAuthValid() {
    final completer = Completer<bool>();
    pending.add(completer);
    return completer.future;
  }
}

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  testWidgets('설정의 니모닉 백업을 연타해도 백업 화면은 한 번만 열린다', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final wallet = await fakeArkWalletProvider();
    await wallet.createNew();
    final auth = _SlowBiometrics();
    var backupScreens = 0;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ArkWalletProvider>.value(value: wallet),
          InheritedProvider<AuthProvider>.value(value: auth),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(),
          home: const ArkWalletSettingsScreen(),
          onGenerateRoute: (settings) {
            if (settings.name != AppRouteNames.hotWalletMnemonicBackup) return null;
            backupScreens++;
            return MaterialPageRoute<bool>(settings: settings, builder: (_) => const SizedBox());
          },
        ),
      ),
    );

    final row = find.text(t.wallet_info_screen.mnemonic_backup);
    await tester.tap(row);
    await tester.tap(row, warnIfMissed: false);
    await tester.tap(row, warnIfMissed: false);
    await tester.pump();
    for (final completer in auth.pending) {
      completer.complete(true);
    }
    await tester.pumpAndSettle();

    expect(backupScreens, 1);
  });
}
