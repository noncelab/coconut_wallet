import 'dart:async';

import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_wallet_home_screen.dart';
import 'dart:typed_data';

import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';

import 'package:coconut_wallet/screens/ccos/ark/ark_consent_sheet.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_info/hot_wallet_mnemonic_backup_screen.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../ccos/ccos_store_test_fakes.dart';
import '../../../ccos/features/ark/ark_test_fakes.dart';

class _Auth extends Fake implements AuthProvider {
  @override
  bool get isAuthEnabled => false;
}

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  final backupScreens = <HotWalletMnemonicBackupRouteArgs>[];

  Future<void> pump(WidgetTester tester, Widget home, {ArkWalletProvider? wallet}) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PreferenceProvider>.value(value: FakeStorePreferences()),
          if (wallet != null) ChangeNotifierProvider<ArkWalletProvider>.value(value: wallet),
          InheritedProvider<AuthProvider>.value(value: _Auth()),
          ...fakeArkPriceProviders(),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          home: home,
          onGenerateRoute: (settings) {
            if (settings.name != AppRouteNames.hotWalletMnemonicBackup) return null;
            backupScreens.add(settings.arguments! as HotWalletMnemonicBackupRouteArgs);
            return MaterialPageRoute<bool>(
              settings: settings,
              builder:
                  (context) => TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('skip')),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('without a wallet the start view offers two ways', (tester) async {
    final wallet = await fakeArkWalletProvider();
    await pump(tester, const ArkWalletHomeScreen(), wallet: wallet);

    expect(find.text(t.ark_wallet.create_new), findsOneWidget);
    expect(find.text(t.ark_wallet.restore), findsOneWidget);
  });

  testWidgets('creating asks with a short sheet first, then shows real progress and opens the wallet', (tester) async {
    final backend = FakeArkBackend()..createGate = Completer<void>();
    final wallet = await fakeArkWalletProvider(backend: backend);
    await pump(tester, const ArkWalletHomeScreen(), wallet: wallet);

    await tester.tap(find.text(t.ark_wallet.create_new));
    await tester.pumpAndSettle();
    expect(find.text(t.ark_wallet.consent_title), findsOneWidget);
    expect(find.text(TextUtils.preventLineBreakInsideWords(t.ark_wallet.consent_same_words_new)), findsOneWidget);
    expect(find.text(TextUtils.preventLineBreakInsideWords(t.ark_wallet.consent_restore_history)), findsNothing);
    expect(wallet.hasWallet, isFalse);

    await tester.tap(find.text(t.ark_wallet.consent_confirm));
    await tester.pump();
    await tester.pump();
    expect(find.text(t.ark_wallet.step_creating), findsOneWidget);

    backend.createGate!.complete();
    await tester.pumpAndSettle();
    expect(wallet.hasWallet, isTrue);
    expect(backupScreens.single.allowSkip, isTrue);

    await tester.tap(find.text('skip'));
    await tester.pumpAndSettle();
    expect(wallet.needsBackup, isTrue);
    expect(find.text(t.ark_wallet.create_new), findsNothing);
  });

  testWidgets('the restore sheet adds that past activity and memos do not come back', (tester) async {
    await pump(
      tester,
      Builder(
        builder:
            (context) =>
                TextButton(onPressed: () => showArkConsentSheet(context, restoring: true), child: const Text('open')),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text(TextUtils.preventLineBreakInsideWords(t.ark_wallet.consent_same_words)), findsOneWidget);
    expect(find.text(TextUtils.preventLineBreakInsideWords(t.ark_wallet.consent_restore_history)), findsOneWidget);
  });

  testWidgets('right after creating, the mnemonic screen can be skipped for later', (tester) async {
    Object? result = 'none';
    await pump(
      tester,
      Builder(
        builder:
            (context) => TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push(
                  MaterialPageRoute<bool>(
                    builder:
                        (_) => HotWalletMnemonicBackupScreen(
                          mnemonic: Uint8List.fromList(('abandon ' * 11 + 'about').codeUnits),
                          passphrase: Uint8List(0),
                          notice: t.ark_wallet.backup_one_wallet,
                          allowSkip: true,
                        ),
                  ),
                );
              },
              child: const Text('open'),
            ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ShrinkAnimationButton).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mnemonic-backup-skip')));
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });
}
