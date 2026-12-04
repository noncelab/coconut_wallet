import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/repository/secure_storage/hot_wallet_secret_repository.dart';
import 'package:coconut_wallet/widgets/common/dialogs/hot_wallet_secret_unavailable_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _FakePreferenceProvider extends Fake implements PreferenceProvider {
  @override
  String get language => 'ko';
}

class _FakeAuthProvider extends Fake implements AuthProvider {
  _FakeAuthProvider({required this.devicePasscodeSet});

  final bool devicePasscodeSet;

  @override
  Future<bool> isDevicePasscodeSet() async => devicePasscodeSet;
}

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  Future<BuildContext> pumpHost(WidgetTester tester, {bool devicePasscodeSet = true}) async {
    late BuildContext hostContext;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          InheritedProvider<PreferenceProvider>.value(value: _FakePreferenceProvider()),
          InheritedProvider<AuthProvider>.value(value: _FakeAuthProvider(devicePasscodeSet: devicePasscodeSet)),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(),
          routes: {
            AppRouteNames.hotWalletRestore: (context) {
              final args = ModalRoute.of(context)!.settings.arguments! as HotWalletRestoreRouteArgs;
              return Scaffold(body: Text('restore screen ${args.hotWalletIdToReplaceSecret}'));
            },
          },
          home: Builder(
            builder: (context) {
              hostContext = context;
              return const Scaffold();
            },
          ),
        ),
      ),
    );
    return hostContext;
  }

  testWidgets('니모닉을 풀 재료가 없다는 오류가 아니면 팝업 없이 false', (tester) async {
    final context = await pumpHost(tester);

    expect(await showHotWalletSecretUnavailableDialogIfNeeded(context, StateError('other'), 7), isFalse);
    await tester.pump();
    expect(
      find.textContaining(t.wallet_home_screen.hot_wallet_restore.secret_unavailable_restore, findRichText: true),
      findsNothing,
    );
  });

  testWidgets('복원하기를 누르면 복원 화면이 닫히길 기다리지 않고 true', (tester) async {
    final context = await pumpHost(tester);
    var completed = false;

    showHotWalletSecretUnavailableDialogIfNeeded(
      context,
      HotWalletSecretUnavailableError(HotWalletSecretUnavailableReason.deviceKeyMissing),
      7,
    ).then((shown) => completed = shown);
    await tester.pumpAndSettle();
    expect(
      find.textContaining(t.wallet_home_screen.hot_wallet_restore.secret_unavailable_restore, findRichText: true),
      findsOneWidget,
    );

    await tester.tap(
      find.textContaining(t.wallet_home_screen.hot_wallet_restore.secret_unavailable_restore, findRichText: true),
    );
    await tester.pumpAndSettle();

    expect(find.text('restore screen 7'), findsOneWidget);
    expect(completed, isTrue);
  });

  testWidgets('기기 비밀번호가 없으면 설정 안내를 띄우고 복원 화면을 열지 않음', (tester) async {
    final context = await pumpHost(tester, devicePasscodeSet: false);
    var completed = false;

    showHotWalletSecretUnavailableDialogIfNeeded(
      context,
      HotWalletSecretUnavailableError(HotWalletSecretUnavailableReason.deviceKeyMissing),
      7,
    ).then((shown) => completed = shown);
    await tester.pumpAndSettle();
    await tester.tap(
      find.textContaining(t.wallet_home_screen.hot_wallet_restore.secret_unavailable_restore, findRichText: true),
    );
    await tester.pumpAndSettle();

    expect(completed, isTrue);
    expect(find.textContaining(t.go_to_settings, findRichText: true), findsOneWidget);
    expect(find.text('restore screen 7'), findsNothing);
  });

  testWidgets('닫기를 누르면 복원 화면을 열지 않고 true', (tester) async {
    final context = await pumpHost(tester);
    var completed = false;

    showHotWalletSecretUnavailableDialogIfNeeded(
      context,
      HotWalletSecretUnavailableError(HotWalletSecretUnavailableReason.secretMissing),
      7,
    ).then((shown) => completed = shown);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining(t.close, findRichText: true));
    await tester.pumpAndSettle();

    expect(find.text('restore screen 7'), findsNothing);
    expect(completed, isTrue);
  });
}
