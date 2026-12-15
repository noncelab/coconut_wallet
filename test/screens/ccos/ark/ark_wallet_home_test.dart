import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bark_bitcoin/bark_bitcoin.dart' as bark;
import 'package:coconut_design_system/coconut_design_system.dart' show CoconutButton, CoconutSwitch;
import 'package:coconut_wallet/ccos/features/ark/ark_balance.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_feature.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_feature_copy.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/constants/external_links.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/view_model/ccos/ark/ark_wallet_home_view_model.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_exit_vtxo_sheet.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_expiry_text.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_move_parts.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_wallet_home_screen.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_wallet_settings_screen.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_vtxo_list_screen.dart';
import 'package:coconut_wallet/screens/ccos/store/widgets/ccos_store_creator_story.dart';
import 'package:coconut_wallet/services/security/hot_wallet_authenticator.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutPopup;
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:coconut_wallet/widgets/common/buttons/button_group.dart';
import 'package:coconut_wallet/widgets/common/buttons/copy_text_container.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/info/info_section.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_received_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../ccos/ccos_store_test_fakes.dart';
import '../../../ccos/features/ark/ark_test_fakes.dart';

class _Auth extends Fake implements AuthProvider {
  @override
  bool get isAuthEnabled => false;
}

ArkMovement _movement(int id, {int sats = 1000, String subsystem = 'bark.arkoor'}) => ArkMovement.fromBark(
  bark.Movement(
    id: id,
    status: 'successful',
    subsystemName: subsystem,
    subsystemKind: sats < 0 ? 'send' : 'receive',
    metadataJson: '{}',
    intendedBalanceSats: sats,
    effectiveBalanceSats: sats,
    offchainFeeSats: 0,
    sentToAddresses: const [],
    receivedOnAddresses: const [],
    inputVtxoIds: const [],
    outputVtxoIds: const [],
    exitedVtxoIds: const [],
    createdAt: '2026-11-1${id % 9}T10:00:00Z',
    updatedAt: '2026-11-18T10:00:00Z',
  ),
);

class _Authenticator implements HotWalletAuthenticator {
  _Authenticator(this.result);

  final bool result;

  @override
  Future<bool> authenticate() async => result;
}

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  Future<ArkWalletProvider> walletWith({
    required bool restored,
    int sats = 0,
    int movements = 0,
    void Function(FakeArkBackend backend)? setup,
  }) async {
    final backend =
        FakeArkBackend()
          ..movements = [for (var i = 1; i <= movements; i++) _movement(i)]
          ..currentBalance = ArkBalance(
            spendable: sats,
            pendingInRound: 0,
            pendingBoard: 0,
            pendingExit: 0,
            pendingLightningSend: 0,
            claimableLightningReceive: 0,
          );
    final wallet = await fakeArkWalletProvider(backend: backend);
    restored
        ? await wallet.restore(Uint8List.fromList(utf8.encode('${'abandon ' * 11}about')))
        : await wallet.createNew();
    if (setup != null) {
      setup(backend);
      await wallet.syncNow();
    }
    return wallet;
  }

  Future<void> pump(
    WidgetTester tester,
    ArkWalletProvider wallet, {
    Size size = const Size(430, 932),
    FakeArkWallets? wallets,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PreferenceProvider>.value(value: FakeStorePreferences()),
          ChangeNotifierProvider<ArkWalletProvider>.value(value: wallet),
          InheritedProvider<AuthProvider>.value(value: _Auth()),
          ...fakeArkPriceProviders(wallets: wallets),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          home: const ArkWalletHomeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 누를 수 있는 칸은 코코넛 홈처럼 누르는 동안 줄어들고 눌림 색이 깔림
  bool isActive(WidgetTester tester, String key) => tester.widget(find.byKey(Key(key))) is HomePressableRow;

  testWidgets('add funds, withdraw, receive and send sit in one row of home shortcut tiles', (tester) async {
    await pump(tester, await walletWith(restored: true));

    final tiles = ['ark-wallet-fill', 'ark-wallet-export', 'ark-wallet-receive', 'ark-wallet-send'];
    final positions = [for (final key in tiles) tester.getTopLeft(find.byKey(Key(key)))];
    expect(positions.map((position) => position.dy).toSet(), hasLength(1));
    expect(positions.map((position) => position.dx).toList(), orderedEquals([...positions.map((p) => p.dx)]..sort()));
    expect(tester.getSize(find.byKey(const Key('ark-wallet-send'))).aspectRatio, 1);
    final labels = [t.ark_wallet.fill, t.ark_wallet.export, t.receive, t.send];
    expect(labels.map((label) => tester.getTopLeft(find.text(label)).dy).toSet(), hasLength(1));
    expect(isActive(tester, 'ark-wallet-receive'), isTrue);
    expect(isActive(tester, 'ark-wallet-send'), isFalse);
    expect(isActive(tester, 'ark-wallet-fill'), isFalse, reason: 'no hot wallet to add from');
    expect(isActive(tester, 'ark-wallet-export'), isFalse, reason: 'no balance and no wallet to withdraw to');
  });

  testWidgets('with a balance send is active', (tester) async {
    await pump(tester, await walletWith(restored: true, sats: 1000));

    expect(isActive(tester, 'ark-wallet-send'), isTrue);
  });

  testWidgets('with VTXOs but notifications off, home says renew reminders are off and asks to turn them on', (
    tester,
  ) async {
    final reminder = FakeArkReminder()..allowed = false;
    final backend = FakeArkBackend()..vtxoList = [fakeVtxo('a', expiry: 5000)];
    final wallet = await fakeArkWalletProvider(backend: backend, reminder: reminder);
    await wallet.restore(Uint8List.fromList(utf8.encode('${'abandon ' * 11}about')));
    await wallet.syncNow();
    await pump(tester, wallet);

    expect(find.byKey(const Key('ark-reminder-nudge')), findsOneWidget);
    reminder.grantOnAsk = true;
    await tester.tap(
      find.descendant(of: find.byKey(const Key('ark-reminder-nudge')), matching: find.byType(CoconutButton)),
    );
    await tester.pumpAndSettle();

    expect(reminder.asked, 1);
    expect(find.byKey(const Key('ark-reminder-nudge')), findsNothing);
  });

  testWidgets('with a balance but no Coconut wallet, withdraw opens with an address to type in', (tester) async {
    await pump(tester, await walletWith(restored: true, sats: 20000));

    expect(isActive(tester, 'ark-wallet-export'), isTrue);
    await tester.tap(find.byKey(const Key('ark-wallet-export')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('ark-export-address')), findsOneWidget);
    expect(find.byKey(const Key('ark-export-switch')), findsNothing);
    await tester.enterText(find.byType(EditableText).last, 'not-an-address-at-all-xxxxxxx');
    await tester.pumpAndSettle();
    expect(find.text(t.errors.address_error.invalid), findsOneWidget);
  });

  testWidgets('recent activity fills a tall screen with five rows', (tester) async {
    await pump(tester, await walletWith(restored: true, movements: 6), size: const Size(402, 874));

    expect(find.byKey(const ValueKey('recent-transactions-row-4')), findsOneWidget);
    expect(find.byKey(const ValueKey('recent-transactions-row-5')), findsNothing);
    expect(find.text(t.view_more), findsOneWidget);
  });

  testWidgets('recent activity shows only the transactions there are, without placeholders', (tester) async {
    await pump(tester, await walletWith(restored: true, movements: 2), size: const Size(402, 874));

    expect(find.byKey(const ValueKey('recent-transactions-row-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('recent-transactions-row-2')), findsNothing);
    expect(find.byKey(const Key('recent-transactions-waiting')), findsNothing);
  });

  testWidgets('without transactions it says there are none yet', (tester) async {
    await pump(tester, await walletWith(restored: true));

    expect(find.text(t.ark_wallet.no_activity), findsOneWidget);
  });

  testWidgets('recent activity keeps three rows on a short screen', (tester) async {
    await pump(tester, await walletWith(restored: true, movements: 6), size: const Size(375, 560));

    expect(find.byKey(const ValueKey('recent-transactions-row-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('recent-transactions-row-3')), findsNothing);
  });

  testWidgets('a new wallet shows the backup prompt', (tester) async {
    await pump(tester, await walletWith(restored: false));

    expect(find.text(arkWrapWords(t.ark_wallet.backup_title)), findsOneWidget);
  });

  testWidgets('a restored wallet shows no backup prompt', (tester) async {
    await pump(tester, await walletWith(restored: true));

    expect(find.text(arkWrapWords(t.ark_wallet.backup_title)), findsNothing);
  });

  testWidgets('the balance is in sats whatever the app unit and a tap switches it to ₿', (tester) async {
    final wallet = await walletWith(restored: true, sats: 12345);
    await pump(tester, wallet);
    await tester.pumpAndSettle(const Duration(seconds: 2));

    expect(find.text(BitcoinUnit.sats.symbol), findsOneWidget);
    expect(find.textContaining(BitcoinUnit.sats.displayBitcoinAmount(12345)), findsOneWidget);

    await tester.tap(find.byKey(const Key('ark-wallet-balance')));
    await tester.pumpAndSettle(const Duration(seconds: 2));

    expect(wallet.unit, BitcoinUnit.bip177);
    expect(find.text(BitcoinUnit.sats.symbol), findsNothing);
  });

  testWidgets('the gear opens settings with the mnemonic backup row', (tester) async {
    await pump(tester, await walletWith(restored: false));

    await tester.tap(find.byKey(const Key('ark-wallet-settings')));
    await tester.pumpAndSettle();

    expect(find.byType(ArkWalletSettingsScreen), findsOneWidget);
    expect(find.text(t.wallet_info_screen.mnemonic_backup), findsOneWidget);
    expect(find.text(t.wallet_info_screen.backup_required), findsOneWidget);
  });

  Future<void> requestDeletion(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('ark-wallet-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.wallet_info_screen.delete_wallet));
    await tester.pumpAndSettle();
  }

  testWidgets('deleting an empty wallet asks first, then returns to the start view', (tester) async {
    final wallet = await walletWith(restored: true);
    await pump(tester, wallet);
    await requestDeletion(tester);

    expect(find.text(TextUtils.preventLineBreakInsideWords(t.ark_wallet.delete_description)), findsOneWidget);
    await tester.tap(find.text(t.delete));
    await tester.pumpAndSettle();

    expect(wallet.hasWallet, isFalse);
    expect(find.byType(ArkWalletSettingsScreen), findsNothing);
    expect(find.text(t.ark_wallet.create_new), findsOneWidget);
  });

  Future<CoconutPopup> deletionDialogForExit(
    WidgetTester tester,
    ArkExitPhase phase, {
    bool feeReturned = false,
    int sats = 0,
    bool? unconfirmedFeeTransactions = false,
    bool feeReturnDelayed = false,
  }) async {
    final wallet = await walletWith(
      restored: true,
      sats: sats,
      setup: (backend) {
        backend.steps.hasUnconfirmedTransaction = !feeReturned;
        backend.unconfirmedFeeTransactions = unconfirmedFeeTransactions;
      },
    );
    await wallet.beginExit(
      ArkExitSession(
        vtxoIds: const ['a'],
        amountSats: 30000,
        destination: 'bcrt1qmine',
        fundingSats: 3000,
        feeRateSatPerVb: 2,
        firstExpiryHeight: 5000,
        startedAt: DateTime(2026, 11, 18),
        phase: phase,
        feeReturned: feeReturned,
        feeReturnDelayed: feeReturnDelayed,
      ),
    );
    await pump(tester, wallet);
    await requestDeletion(tester);
    expect(wallet.balance.total, sats);
    if (phase == ArkExitPhase.done && feeReturned) {
      expect(wallet.exit, isNull, reason: 'a received exit files itself once its fee is settled');
    } else {
      expect(wallet.exit!.phase, phase);
      expect(wallet.exit!.isSettled, feeReturned);
    }
    return tester.widget<CoconutPopup>(find.byType(CoconutPopup));
  }

  testWidgets('deletion during an active exit keeps the running-exit notice', (tester) async {
    final dialog = await deletionDialogForExit(tester, ArkExitPhase.funding);
    expect(dialog.title, t.ark_wallet.delete_blocked_title);
    expect(dialog.description, t.ark_wallet.delete_exit_running);
  });

  testWidgets('deletion waits for an unconfirmed return even when the exit records its fees as returned', (
    tester,
  ) async {
    final dialog = await deletionDialogForExit(
      tester,
      ArkExitPhase.done,
      feeReturned: true,
      unconfirmedFeeTransactions: true,
    );
    expect(dialog.title, t.ark_wallet.delete_wait_title);
    expect(dialog.description, t.ark_wallet.delete_fee_returning);
  });

  testWidgets('deleting with a leftover too small to return says how to get it back', (tester) async {
    final wallet = await walletWith(restored: true);
    await wallet.beginExit(
      ArkExitSession(
        vtxoIds: const ['a'],
        amountSats: 30000,
        destination: 'bcrt1qmine',
        fundingSats: 3000,
        feeRateSatPerVb: 2,
        firstExpiryHeight: 5000,
        startedAt: DateTime(2026, 11, 18),
        phase: ArkExitPhase.done,
        feeReturned: true,
        feeLeftSats: 280,
        acknowledged: true,
      ),
    );
    expect(wallet.exit, isNull);
    expect(wallet.exitLeftoverSats, 280);
    await pump(tester, wallet);
    await requestDeletion(tester);
    final dialog = tester.widget<CoconutPopup>(find.byType(CoconutPopup));
    expect(dialog.description, contains(t.ark_wallet.delete_leftover(amount: '280 sats')));
  });

  testWidgets('deleting names what is still in the exit fee wallet, even without a saved leftover', (tester) async {
    final wallet = await walletWith(restored: true, setup: (backend) => backend.feeWalletBalanceSats = 2500);
    await pump(tester, wallet);
    await requestDeletion(tester);
    final dialog = tester.widget<CoconutPopup>(find.byType(CoconutPopup));
    expect(dialog.description, contains(t.ark_wallet.delete_leftover(amount: '2,500 sats')));
  });

  testWidgets('deletion explains a return held back by high network fees', (tester) async {
    final dialog = await deletionDialogForExit(tester, ArkExitPhase.done, feeReturnDelayed: true);
    expect(dialog.title, t.ark_wallet.delete_wait_title);
    expect(dialog.description, t.ark_wallet.delete_fee_return_delayed);
  });

  testWidgets('deletion stays blocked when the fee wallet transaction history cannot be read', (tester) async {
    final dialog = await deletionDialogForExit(
      tester,
      ArkExitPhase.done,
      feeReturned: true,
      unconfirmedFeeTransactions: null,
    );
    expect(dialog.title, t.ark_wallet.delete_not_ready);
    expect(dialog.description, t.ark_wallet.delete_not_ready_body);
  });

  testWidgets('deletion explains a remaining Ark balance before an outstanding fee refund', (tester) async {
    final dialog = await deletionDialogForExit(tester, ArkExitPhase.done, sats: 200);
    expect(dialog.title, t.ark_wallet.delete_blocked_title);
    expect(dialog.description, t.ark_wallet.delete_blocked_body);
  });

  testWidgets('deletion rechecks the local fee wallet before wiping after confirmation', (tester) async {
    late FakeArkBackend backend;
    final wallet = await walletWith(restored: true, setup: (fake) => backend = fake);
    await pump(tester, wallet);
    await requestDeletion(tester);
    expect(tester.widget<CoconutPopup>(find.byType(CoconutPopup)).title, t.alert.wallet_delete.confirm_delete);
    backend.unconfirmedFeeTransactions = true;
    await tester.tap(find.text(t.delete));
    await tester.pumpAndSettle();
    expect(wallet.hasWallet, isTrue);
    expect(tester.widget<CoconutPopup>(find.byType(CoconutPopup)).description, t.ark_wallet.delete_fee_returning);
  });

  for (final phase in [ArkExitPhase.done, ArkExitPhase.failed]) {
    testWidgets('deletion after $phase explains the outstanding exit fee refund', (tester) async {
      final dialog = await deletionDialogForExit(tester, phase);
      expect(dialog.title, '아직 지울 수 없어요');
      expect(dialog.description, '출금 수수료를 돌려받은 뒤에 지울 수 있어요.');
      expect(find.text(TextUtils.preventLineBreakInsideWords(t.ark_wallet.delete_blocked_title)), findsNothing);
    });

    testWidgets('deletion after $phase asks for confirmation once fees are returned', (tester) async {
      final dialog = await deletionDialogForExit(tester, phase, feeReturned: true);
      expect(dialog.title, t.alert.wallet_delete.confirm_delete);
      expect(dialog.description, t.ark_wallet.delete_description);
    });
  }

  testWidgets('settings show notifications and the Ark server under the Ark wallet section, without the chain server', (
    tester,
  ) async {
    final wallet = await fakeArkWalletProvider(backend: FakeArkBackend(), reminder: FakeArkReminder());
    await wallet.restore(Uint8List.fromList(utf8.encode('${'abandon ' * 11}about')));
    await pump(tester, wallet);
    await tester.tap(find.byKey(const Key('ark-wallet-settings')));
    await tester.pumpAndSettle();

    final section = find.ancestor(of: find.byKey(const Key('ark-settings-server')), matching: find.byType(InfoSection));
    expect(find.descendant(of: section, matching: find.text(t.ark_wallet.wallet_name)), findsOneWidget);
    expect(find.descendant(of: section, matching: find.byKey(const Key('ark-settings-reminder'))), findsOneWidget);
    expect(find.byKey(const Key('ark-settings-chain')), findsNothing);
  });

  testWidgets(
    'settings credit Second and show the bark version, and the credit page links the source and the community',
    (tester) async {
      final wallet = await fakeArkWalletProvider(backend: FakeArkBackend(), reminder: FakeArkReminder());
      await wallet.restore(Uint8List.fromList(utf8.encode('${'abandon ' * 11}about')));
      await pump(tester, wallet);
      await tester.tap(find.byKey(const Key('ark-wallet-settings')));
      await tester.pumpAndSettle();

      final credit = find.byKey(const Key('ark-settings-creator'));
      await tester.scrollUntilVisible(credit, 200);
      final section = find.ancestor(of: credit, matching: find.byType(InfoSection));
      expect(find.descendant(of: section, matching: find.text(t.ark_wallet.section_about)), findsOneWidget);
      expect(find.descendant(of: section, matching: find.text(ArkFeature.listing.author)), findsOneWidget);
      expect(find.descendant(of: section, matching: find.text(arkBarkVersion)), findsOneWidget);

      await tester.tap(credit);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text(ArkFeature.listing.author), findsOneWidget);
      expect(find.text(t.ark_wallet.creator_tagline), findsOneWidget);
      expect(t.ark_wallet.creator_tagline, contains('Bark'));
      expect(find.byKey(const Key('ark-creator-source')), findsOneWidget);
      expect(find.byKey(const Key('ark-creator-website')), findsOneWidget);
      expect(find.byKey(const Key('ark-creator-community')), findsOneWidget);
      expect(
        find.ancestor(of: find.byKey(const Key('ark-creator-community')), matching: find.byType(ButtonGroup)),
        findsOneWidget,
      );
      expect(find.text(t.ark_wallet.creator_community), findsOneWidget);
      expect(SECOND_COMMUNITY_URL, 'https://community.second.tech');
      expect(find.text(t.ark_wallet.creator_source), findsOneWidget);
      expect(BARK_SOURCE_URL, 'https://gitlab.com/ark-bitcoin/bark');
      expect(SECOND_WEBSITE_URL, 'https://second.tech');
      for (final paragraph in ArkFeatureCopySource.current.companyParagraphs) {
        expect(find.text(paragraph), findsOneWidget);
      }
      expect(find.byType(CcosStoreCreatorStory), findsNothing);
    },
  );

  test('every language introduces Second and Bark first and the community link last, with names in English', () {
    for (final locale in AppLocale.values) {
      LocaleSettings.setLocaleSync(locale);
      final copy = ArkFeatureCopySource.current;
      final paragraphs = copy.companyParagraphs;
      expect(paragraphs, hasLength(3), reason: locale.languageCode);
      expect(paragraphs.first, allOf(contains('Second'), contains('Bark')), reason: locale.languageCode);
      expect(paragraphs.last, contains('https://community.second.tech'), reason: locale.languageCode);
      expect(copy.title, 'Bark Wallet', reason: locale.languageCode);
      expect(copy.author, 'Second', reason: locale.languageCode);
    }
    LocaleSettings.setLocaleSync(AppLocale.ko);
  });

  test('the bark version shown matches the bundled bark_bitcoin package', () {
    final pubspec = File('third_party/bark_bitcoin/pubspec.yaml').readAsStringSync();
    expect(RegExp(r'version: .*\+bark-(\S+)').firstMatch(pubspec)!.group(1), arkBarkVersion);
  });

  testWidgets('settings show whether renew reminders are on, and a tap turns them on when off', (tester) async {
    final reminder = FakeArkReminder()..allowed = false;
    final wallet = await fakeArkWalletProvider(backend: FakeArkBackend(), reminder: reminder);
    await wallet.restore(Uint8List.fromList(utf8.encode('${'abandon ' * 11}about')));
    await wallet.syncNow();
    await pump(tester, wallet);
    await tester.tap(find.byKey(const Key('ark-wallet-settings')));
    await tester.pumpAndSettle();

    final row = find.byKey(const Key('ark-settings-reminder'));
    expect(find.descendant(of: row, matching: find.text(t.ark_wallet.reminder_off)), findsOneWidget);
    reminder.grantOnAsk = true;
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(reminder.asked, 1);
    expect(find.descendant(of: row, matching: find.text(t.ark_wallet.reminder_on)), findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(reminder.asked, 1);
  });

  testWidgets('a wallet with balance cannot be deleted', (tester) async {
    final wallet = await walletWith(restored: true, sats: 1000);
    await pump(tester, wallet);
    await requestDeletion(tester);

    expect(find.text(TextUtils.preventLineBreakInsideWords(t.ark_wallet.delete_blocked_title)), findsOneWidget);
    expect(find.text(TextUtils.preventLineBreakInsideWords(t.ark_wallet.delete_description)), findsNothing);
    expect(wallet.hasWallet, isTrue);
  });

  testWidgets('a wallet that is not open cannot be deleted', (tester) async {
    final backend = FakeArkBackend();
    final secrets = FakeArkSecrets();
    await (await fakeArkWalletProvider(backend: backend, secrets: secrets)).createNew();
    backend.opened.clear();
    backend.failOpen = true;
    final wallet = await fakeArkWalletProvider(backend: backend, secrets: secrets, keepPrefs: true);
    await wallet.openAfterAppEntrance();
    await pump(tester, wallet);
    await requestDeletion(tester);

    expect(find.text(TextUtils.preventLineBreakInsideWords(t.ark_wallet.delete_not_ready)), findsOneWidget);
    expect(wallet.hasWallet, isTrue);
  });

  testWidgets(
    'a wallet that failed to open says so with a warning above the middle and retries from the bottom button',
    (tester) async {
      final backend = FakeArkBackend();
      final secrets = FakeArkSecrets();
      await (await fakeArkWalletProvider(backend: backend, secrets: secrets)).createNew();
      backend.opened.clear();
      backend.failOpen = true;
      final wallet = await fakeArkWalletProvider(backend: backend, secrets: secrets, keepPrefs: true);
      await wallet.openAfterAppEntrance();
      await pump(tester, wallet);

      expect(find.text(t.ark_wallet.open_failed), findsOneWidget);
      expect(find.text(t.ark_wallet.open_failed_desc), findsOneWidget);
      expect(find.byKey(const Key('ark-open-failed-icon')), findsOneWidget);
      expect(find.descendant(of: find.byType(FixedBottomButton), matching: find.text(t.retry)), findsOneWidget);
      expect(
        tester.getCenter(find.text(t.ark_wallet.open_failed)).dy,
        lessThan(tester.getSize(find.byType(Scaffold).first).height / 2),
      );
      backend.failOpen = false;
      await tester.tap(find.text(t.retry));
      await tester.pumpAndSettle();
      expect(wallet.state, ArkWalletState.open);
      expect(find.text(t.ark_wallet.open_failed), findsNothing);
    },
  );

  testWidgets('without a wallet there is no gear', (tester) async {
    await pump(tester, await fakeArkWalletProvider());

    expect(find.byKey(const Key('ark-wallet-settings')), findsNothing);
  });

  test('backup reads the words only after authentication and records a finished backup', () async {
    final wallet = await walletWith(restored: false);

    expect(await ArkWalletHomeViewModel(wallet, _Authenticator(false)).unlockForBackup(), isNull);
    final words = await ArkWalletHomeViewModel(wallet, _Authenticator(true)).unlockForBackup();
    expect(utf8.decode(words!), '${'zoo ' * 11}wrong');

    final viewModel = ArkWalletHomeViewModel(wallet, _Authenticator(true));
    await viewModel.finishBackup(confirmed: false);
    expect(wallet.needsBackup, isTrue);
    await viewModel.finishBackup(confirmed: true);
    expect(wallet.needsBackup, isFalse);
  });

  testWidgets('the outage card uses the first exit candidate and offers to reconnect when it expires', (tester) async {
    late FakeArkBackend fake;
    final wallet = await walletWith(
      restored: true,
      setup: (backend) {
        fake = backend;
        backend.vtxoList = [
          fakeVtxo('expired', expiry: 999),
          fakeVtxo('locked', expiry: 1003, locked: true),
          fakeVtxo('eligible', expiry: 1012),
        ];
      },
    );
    await pump(tester, wallet);
    final card = find.byKey(const Key('ark-server-down'));
    expect(card, findsNothing);

    fake
      ..serverTimesOut = true
      ..serverReachable = false;
    await wallet.syncNow();
    await tester.pumpAndSettle();
    final exitLine = t.ark_wallet.server_down_exit_line(time: t.ark_wallet.expiry_hours(n: 2));
    expect(find.descendant(of: card, matching: find.text(arkWrapWords(exitLine))), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text(t.ark_wallet.server_down_exit_button)), findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.textContaining(arkWrapWords(t.ark_wallet.expiry_expired))),
      findsNothing,
    );

    fake.tip = 1012;
    await wallet.syncNow();
    await tester.pumpAndSettle();
    expect(find.descendant(of: card, matching: find.text(t.ark_wallet.server_down_retry)), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text(arkWrapWords(t.ark_wallet.server_down_line))), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text(t.ark_wallet.server_down_exit_button)), findsNothing);
  });

  group('renew', () {
    void dueSoon(FakeArkBackend backend) {
      backend
        ..vtxoList = [fakeVtxo('due', sats: 2000, expiry: 1060), fakeVtxo('fine', expiry: 5000)]
        ..expiring = ['due']
        ..tip = 1000
        ..lifetime = 4320
        ..renewFee = 30;
    }

    testWidgets('VTXOs due within a day take the nudge before the backup prompt', (tester) async {
      await pump(tester, await walletWith(restored: false, setup: dueSoon));

      expect(find.byKey(const Key('ark-renew-nudge')), findsOneWidget);
      expect(find.text(arkWrapWords(t.ark_wallet.backup_title)), findsNothing);
      expect(find.text(arkWrapWords(t.ark_wallet.renew_line(time: t.ark_wallet.expiry_hours(n: 10)))), findsOneWidget);
    });

    testWidgets('renewing shows the fee and only renews after confirming', (tester) async {
      late FakeArkBackend fake;
      await pump(tester, await walletWith(restored: true, setup: (backend) => dueSoon(fake = backend)));

      await tester.tap(
        find.descendant(of: find.byKey(const Key('ark-renew-nudge')), matching: find.byType(CoconutButton)),
      );
      await tester.pumpAndSettle();
      expect(fake.renewed, isEmpty);
      expect(find.text(t.ark_wallet.renew_sheet_title), findsOneWidget);

      await tester.tap(find.byKey(const Key('ark-renew-confirm')));
      await tester.pumpAndSettle();

      expect(fake.renewed.single, ['due']);
      expect(find.byKey(const Key('ark-renew-nudge')), findsNothing);
    });

    testWidgets('settings show VTXOs needing renewal and no switch to turn auto renew off', (tester) async {
      await pump(tester, await walletWith(restored: true, setup: dueSoon));
      await tester.tap(find.byKey(const Key('ark-wallet-settings')));
      await tester.pumpAndSettle();

      expect(find.text(t.ark_wallet.renew_needed), findsOneWidget);
      expect(find.byType(CoconutSwitch), findsNothing);
    });

    Future<void> openList(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('ark-wallet-settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ark-settings-vtxos')));
      await tester.pumpAndSettle();
    }

    testWidgets('the VTXO summary shows the first future expiry only when the tip is known', (tester) async {
      late FakeArkBackend fake;
      final wallet = await walletWith(
        restored: true,
        setup: (backend) {
          fake = backend;
          backend.vtxoList = [fakeVtxo('future', expiry: 1060), fakeVtxo('expired', expiry: 999)];
        },
      );
      await pump(tester, wallet);
      await openList(tester);
      final summary = find.byKey(const Key('ark-vtxo-summary'));
      final count = t.ark_wallet.vtxo_count(n: 2);
      final next = t.ark_wallet.vtxo_next_expiry(time: t.ark_wallet.duration_hours(n: 10));
      expect(tester.widget<Text>(summary).data, '$count · $next');

      fake.tip = 1060;
      await wallet.syncNow();
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(summary).data, count);

      fake.tip = null;
      await wallet.syncNow();
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(summary).data, count);
    });

    testWidgets('the VTXO list groups VTXOs and renews the due ones', (tester) async {
      await pump(tester, await walletWith(restored: true, setup: dueSoon));
      await openList(tester);

      expect(find.byType(ArkVtxoListScreen), findsOneWidget);
      expect(find.byKey(const Key('ark-vtxo-about')), findsOneWidget);
      expect(
        find.text(
          '${t.ark_wallet.vtxo_count(n: 2)} · ${t.ark_wallet.vtxo_next_expiry(time: t.ark_wallet.duration_hours(n: 10))}',
        ),
        findsOneWidget,
      );
      expect(find.text(t.ark_wallet.vtxo_row_detail(block: '5,000', id: 'fine…')), findsOneWidget);
      expect(find.text('${t.ark_wallet.group_expiring} · 1'), findsOneWidget);
      expect(find.text('${t.ark_wallet.group_spendable} · 1'), findsOneWidget);
      expect(find.textContaining(t.ark_wallet.renew_button), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('ark-vtxo-fine')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ark-vtxo-lifetime')), findsOneWidget);
      expect(find.text('4,000'), findsOneWidget);
      expect(
        find.text(
          t.ark_wallet.vtxo_lifetime_line(
            total: t.ark_wallet.duration_days(n: 30),
            left: t.ark_wallet.duration_days(n: 27),
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a locked VTXO shows its expiry, an unknown tip, or a renewal without changing groups', (tester) async {
      late FakeArkBackend fake;
      final wallet = await walletWith(
        restored: true,
        setup: (backend) {
          fake = backend;
          backend.vtxoList = [fakeVtxo('busy', expiry: 999, locked: true)];
        },
      );
      await pump(tester, wallet);
      await openList(tester);
      final row = find.byKey(const ValueKey('ark-vtxo-busy'));
      expect(find.text('${t.ark_wallet.group_locked} · 1'), findsOneWidget);
      expect(find.descendant(of: row, matching: find.text(t.ark_wallet.expiry_expired)), findsOneWidget);

      fake.tip = null;
      await wallet.syncNow();
      await tester.pumpAndSettle();
      expect(find.descendant(of: row, matching: find.text('-')), findsOneWidget);

      fake.renewing = {'busy'};
      await wallet.syncNow();
      await tester.pumpAndSettle();
      expect(find.descendant(of: row, matching: find.text(t.ark_wallet.vtxo_renewing)), findsOneWidget);
    });

    testWidgets('VTXO detail shows the last block of its lifetime and drops the line at expiry', (tester) async {
      late FakeArkBackend fake;
      final wallet = await walletWith(
        restored: true,
        setup: (backend) {
          fake = backend;
          backend
            ..vtxoList = [fakeVtxo('last', expiry: 1001)]
            ..lifetime = 144;
        },
      );
      await pump(tester, wallet);
      await openList(tester);
      await tester.tap(find.byKey(const ValueKey('ark-vtxo-last')));
      await tester.pumpAndSettle();
      final line = find.byKey(const Key('ark-vtxo-lifetime-line'));
      expect(
        tester.widget<Text>(line).data,
        t.ark_wallet.vtxo_lifetime_line(total: t.ark_wallet.duration_one_day, left: t.ark_wallet.duration_under_hour),
      );

      for (final tip in [1001, 1002]) {
        fake.tip = tip;
        await wallet.syncNow();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('ark-vtxo-lifetime')), findsOneWidget);
        expect(find.text(t.ark_wallet.expiry_expired), findsWidgets);
        expect(line, findsNothing);
      }
    });

    testWidgets('an expired VTXO still gets the renew nudge, saying it already expired', (tester) async {
      await pump(
        tester,
        await walletWith(
          restored: true,
          setup: (backend) {
            dueSoon(backend);
            backend.vtxoList = [fakeVtxo('due', expiry: 990)];
          },
        ),
      );

      expect(find.text(arkWrapWords(t.ark_wallet.renew_line_expired)), findsOneWidget);
    });

    testWidgets('picking VTXOs starts with the due ones and renews what is picked', (tester) async {
      late FakeArkBackend fake;
      await pump(tester, await walletWith(restored: true, setup: (backend) => dueSoon(fake = backend)));
      await tester.tap(find.byKey(const Key('ark-wallet-settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ark-settings-vtxos')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('ark-vtxo-select')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ark-vtxo-fine')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.ark_wallet.renew_selected(n: 2)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ark-renew-confirm')));
      await tester.pumpAndSettle();

      expect(fake.renewed.single, ['due', 'fine']);
    });
    group('a due VTXO under the round minimum', () {
      void dustDue(FakeArkBackend backend) {
        dueSoon(backend);
        backend.vtxoList = [fakeVtxo('due', sats: 310, expiry: 1060), fakeVtxo('fine', expiry: 5000)];
      }

      testWidgets('gets no home nudge and the list asks to pick at least the minimum together', (tester) async {
        late FakeArkBackend fake;
        await pump(tester, await walletWith(restored: true, setup: (backend) => dustDue(fake = backend)));
        expect(find.byKey(const Key('ark-renew-nudge')), findsNothing);

        await openList(tester);
        expect(find.byKey(const ValueKey('ark-vtxo-renew-due')), findsNothing);

        await tester.tap(find.byKey(const Key('ark-vtxo-select')));
        await tester.pumpAndSettle();
        final minimum = TextUtils.preventLineBreakInsideWords(t.ark_wallet.renew_min_total(amount: '330 sats'));
        expect(find.text(minimum), findsOneWidget);
        await tester.tap(find.text(t.ark_wallet.renew_selected(n: 1)));
        await tester.pumpAndSettle();
        expect(find.text(t.ark_wallet.renew_sheet_title), findsNothing);

        await tester.tap(find.byKey(const ValueKey('ark-vtxo-fine')));
        await tester.pumpAndSettle();
        expect(find.text(minimum), findsNothing);
        await tester.tap(find.text(t.ark_wallet.renew_selected(n: 2)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('ark-renew-confirm')));
        await tester.pumpAndSettle();
        expect(fake.renewed.single, ['due', 'fine']);
      });

      testWidgets('its detail says it cannot be renewed alone', (tester) async {
        await pump(tester, await walletWith(restored: true, setup: dustDue));
        await openList(tester);
        await tester.tap(find.byKey(const ValueKey('ark-vtxo-due')));
        await tester.pumpAndSettle();

        expect(
          find.text(TextUtils.preventLineBreakInsideWords(t.ark_wallet.renew_alone_too_small(amount: '330 sats'))),
          findsOneWidget,
        );
        await tester.tap(find.text(t.ark_wallet.renew_button));
        await tester.pumpAndSettle();
        expect(find.text(t.ark_wallet.renew_sheet_title), findsNothing);
      });
    });
  });

  testWidgets('a payment shows a toast on any screen of the app, not only inside the Ark wallet', (tester) async {
    late FakeArkBackend fake;
    final wallet = await walletWith(restored: true, setup: (backend) => fake = backend);
    await tester.pumpWidget(
      ChangeNotifierProvider<ArkWalletProvider>.value(
        value: wallet,
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          home: const ArkReceivedToast(child: Scaffold(body: Text('home'))),
        ),
      ),
    );
    await tester.pumpAndSettle();

    fake.movements = [_movement(1, sats: 3000)];
    await wallet.syncNow();
    await tester.pump();

    expect(find.text(t.ark_wallet.received(amount: '3,000 sats')), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));

    fake.movements = [_movement(2, sats: 50000, subsystem: 'bark.board'), _movement(1, sats: 3000)];
    await wallet.syncNow();
    await tester.pump();
    expect(find.text(t.ark_wallet.filled(amount: '50,000 sats')), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  group('exit without the server', () {
    Future<void> frames(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> openExit(WidgetTester tester, ArkWalletProvider wallet) async {
      await pump(tester, wallet);
      await tester.tap(find.byKey(const Key('ark-wallet-settings')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('ark-settings-exit')));
      await frames(tester);
    }

    ArkExitQuote exitQuote({int? delay}) => ArkExitQuote(
      vtxoIds: ['a'],
      amountSats: 30000,
      feeSats: 2000,
      broadcastFeeSats: 2000,
      txCount: 2,
      feeRateSatPerVb: 2,
      claimFeeSats: 350,
      firstExpiryHeight: 5000,
      exitDelta: delay,
    );

    List<double> followingFactPositions(WidgetTester tester) => [
      for (final title in [t.ark_wallet.exit_fact_fee, t.ark_wallet.exit_fact_final, t.ark_wallet.exit_fact_ark])
        tester.getTopLeft(find.text(title)).dy,
    ];

    Future<void> openAwaitingQuote(WidgetTester tester, Completer<ArkExitQuote> gate) async {
      final wallet = await walletWith(
        restored: true,
        setup:
            (backend) =>
                backend
                  ..lifetime = 4320
                  ..quoteGate = gate,
      );
      await openExit(tester, wallet);
    }

    testWidgets('the exit intro keeps the following facts in place when the actual delay arrives', (tester) async {
      final gate = Completer<ArkExitQuote>();
      await openAwaitingQuote(tester, gate);
      final initialPositions = followingFactPositions(tester);
      final timeRow = find.ancestor(of: find.text(t.ark_wallet.exit_fact_time), matching: find.byType(Row)).first;
      expect(tester.renderObject(timeRow), paintsExactlyCountTimes(#drawParagraph, 1));
      expect(find.bySemanticsLabel(RegExp('0블록|144')), findsNothing);

      gate.complete(exitQuote(delay: 72));
      await frames(tester);
      expect(followingFactPositions(tester), initialPositions);
      expect(tester.renderObject(timeRow), paintsExactlyCountTimes(#drawParagraph, 2));
      final actualTime = t.ark_wallet.exit_fact_time_line(time: arkBlocksText(72));
      expect(find.text(actualTime), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(RegExp.escape(actualTime))), findsWidgets);
    });

    testWidgets('without server info the exit intro opens at its final height', (tester) async {
      final gate = Completer<ArkExitQuote>();
      final wallet = await walletWith(
        restored: true,
        setup:
            (backend) =>
                backend
                  ..serverTimesOut = true
                  ..serverReachable = false
                  ..quoteGate = gate,
      );
      await openExit(tester, wallet);
      final initial = followingFactPositions(tester);
      final sample = t.ark_wallet.exit_fact_time_line(time: arkBlocksText(144));
      expect(find.text(sample), findsNothing);
      expect(find.text(t.ark_wallet.exit_fact_time), findsOneWidget);
      gate.complete(exitQuote());
      await tester.pump();
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(followingFactPositions(tester), initial);
        expect(find.bySemanticsLabel(RegExp(RegExp.escape(sample))), findsNothing);
      }
    });

    testWidgets('an inconclusive server info lookup reserves space until the quote answers', (tester) async {
      final gate = Completer<ArkExitQuote>();
      final wallet = await walletWith(
        restored: true,
        setup:
            (backend) =>
                backend
                  ..failServerInfoRead = true
                  ..quoteGate = gate,
      );
      await openExit(tester, wallet);
      final initial = followingFactPositions(tester);
      final skeleton = find.byKey(const Key('ark-exit-time-skeleton'));
      expect(skeleton, findsOneWidget);
      final skeletonHeight = tester.getSize(skeleton).height;
      gate.complete(exitQuote(delay: 72));
      await frames(tester);
      expect(followingFactPositions(tester), initial);
      expect(skeleton, findsNothing);
      expect(
        tester.getSize(find.text(t.ark_wallet.exit_fact_time_line(time: arkBlocksText(72)))).height,
        lessThanOrEqualTo(skeletonHeight),
      );
      expect(find.text(t.ark_wallet.exit_fact_time_line(time: arkBlocksText(72))), findsOneWidget);
    });

    for (final fails in [false, true]) {
      testWidgets('the exit intro folds the reserved time gradually on ${fails ? 'quote failure' : 'unknown delay'}', (
        tester,
      ) async {
        final gate = Completer<ArkExitQuote>();
        await openAwaitingQuote(tester, gate);
        final initial = followingFactPositions(tester);
        var previous = initial;
        final sample = t.ark_wallet.exit_fact_time_line(time: arkBlocksText(144));
        expect(find.text(sample), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp(RegExp.escape(sample))), findsNothing);
        if (fails) {
          gate.completeError(StateError('quote failed'));
        } else {
          gate.complete(exitQuote());
        }
        await tester.pump();
        for (var frame = 0; frame < 20; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          final current = followingFactPositions(tester);
          for (var i = 0; i < current.length; i++) {
            expect(previous[i] - current[i], inInclusiveRange(0, 6), reason: 'frame $frame');
          }
          expect(find.bySemanticsLabel(RegExp(RegExp.escape(sample))), findsNothing);
          previous = current;
        }
        expect(previous.first, lessThan(initial.first));
        await frames(tester);
        expect(followingFactPositions(tester), previous);
      });
    }

    testWidgets('the exit intro keeps the time heading and drops the detail when the delay is unknown', (tester) async {
      final gate = Completer<ArkExitQuote>();
      await openAwaitingQuote(tester, gate);
      final heading = find.text(t.ark_wallet.exit_fact_time);
      expect(heading, findsOneWidget);
      gate.complete(exitQuote());
      await frames(tester);
      expect(heading, findsOneWidget);
      final timeRow = find.ancestor(of: heading, matching: find.byType(Row)).first;
      expect(find.descendant(of: timeRow, matching: find.byType(Text)), findsOneWidget);
    });

    testWidgets('the exit review keeps the claim fee without an arrival time when the delay is unknown', (
      tester,
    ) async {
      await openExit(tester, await walletWith(restored: true, setup: (backend) => backend.quote = exitQuote()));
      await tester.tap(find.byKey(const Key('ark-exit-next')));
      await frames(tester);
      expect(tester.widget<ArkMoveRoute>(find.byType(ArkMoveRoute)).arrivalDetail, '수수료 350 sats 제외');
    });

    testWidgets(
      'starts with what it is and the four facts, then reads from the Ark wallet down to the receiving one, asking for a hot wallet to pay fees',
      (tester) async {
        await openExit(tester, await walletWith(restored: true));

        expect(find.text(t.ark_wallet.exit_fact_time), findsOneWidget);
        expect(find.text(t.ark_wallet.exit_fact_ark), findsOneWidget);
        await tester.tap(find.byKey(const Key('ark-exit-next')));
        await frames(tester);

        final from = tester.getTopLeft(find.text(arkWrapWords(t.ark_wallet.wallet_name))).dy;
        final arrival = tester.getTopLeft(find.byKey(const Key('ark-move-arrival'))).dy;
        expect(find.byKey(const Key('ark-exit-route')), findsOneWidget);
        expect(from, lessThan(arrival));
        expect(find.byKey(const Key('ark-exit-fee-wallet')), findsNothing);
        expect(
          tester.widget<ArkMoveRoute>(find.byType(ArkMoveRoute)).arrivalDetail,
          t.ark_wallet.exit_arrival_detail(time: arkBlocksLaterText(146), fee: '0 sats'),
        );
        final arrivalSuffix = t.ark_wallet.exit_arrival_detail(time: 'T', fee: 'F').split('F').last;
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                (widget.data ?? widget.textSpan?.toPlainText() ?? '').replaceAll('\u2060', '').endsWith(arrivalSuffix),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('ark-move-to-change')), findsNothing);
        expect(find.byType(InfoRowArrow), findsNothing);
        expect(find.text(TextUtils.preventLineBreakInsideWords(t.ark_wallet.exit_no_fee_wallet)), findsOneWidget);
      },
    );

    testWidgets('lists the VTXOs it leaves out and why, from the VTXO count', (tester) async {
      await openExit(
        tester,
        await walletWith(
          restored: true,
          setup: (backend) {
            backend.vtxoList = [
              fakeVtxo('a', sats: 20000),
              fakeVtxo('dust', sats: 310),
              fakeVtxo('deep', sats: 700),
              fakeVtxo('busy', sats: 5000, locked: true),
              fakeVtxo('old', sats: 4000, expiry: 900),
            ];
            backend.quote = const ArkExitQuote(
              vtxoIds: ['a'],
              amountSats: 20000,
              feeSats: 400,
              txCount: 1,
              feeRateSatPerVb: 1,
              firstExpiryHeight: 5000,
              leftOutSats: 310,
              uneconomicSats: 700,
              excluded: {
                'dust': ArkExitExclusion.tooSmall,
                'deep': ArkExitExclusion.uneconomic,
                'busy': ArkExitExclusion.locked,
                'old': ArkExitExclusion.expired,
              },
            );
          },
        ),
      );
      await tester.tap(find.byKey(const Key('ark-exit-next')));
      await frames(tester);

      expect(
        find.text(t.ark_wallet.exit_vtxo_summary(n: 1, excluded: 4)),
        findsOneWidget,
        reason: 'counts what goes out',
      );
      expect(
        find.text(
          arkWrapWords(
            t.ark_wallet.exit_uneconomic_note(amount: BitcoinUnit.sats.displayBitcoinAmount(700, withUnit: true)),
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('ark-exit-vtxos')));
      await frames(tester);

      expect(find.byType(ArkExitVtxoList), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('ark-exit-excluded-dust')),
          matching: find.text(t.ark_wallet.exit_excluded_too_small),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('ark-exit-excluded-deep')),
          matching: find.text(t.ark_wallet.exit_excluded_uneconomic),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('ark-exit-excluded-busy')),
          matching: find.text(t.ark_wallet.exit_excluded_locked),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('ark-exit-excluded-old')),
          matching: find.text(t.ark_wallet.exit_excluded_expired),
        ),
        findsOneWidget,
      );
    });

    testWidgets('exit intro shows the quoted expiry only while it is in the future', (tester) async {
      late FakeArkBackend fake;
      final wallet = await walletWith(restored: true, setup: (backend) => fake = backend..tip = 4999);
      await openExit(tester, wallet);
      final line = find.byKey(const Key('ark-exit-expiry'));
      expect(
        tester.widget<Text>(line).data,
        TextUtils.preventLineBreakInsideWords(t.ark_wallet.exit_expiry(time: t.ark_wallet.expiry_within_hour)),
      );

      for (final tip in [null, 5000, 5001]) {
        fake.tip = tip;
        await wallet.syncNow();
        await frames(tester);
        expect(line, findsNothing, reason: 'tip $tip');
      }
    });

    testWidgets('the exit VTXO sheet shows a dash when the tip becomes unknown', (tester) async {
      late FakeArkBackend fake;
      final wallet = await walletWith(
        restored: true,
        setup: (backend) {
          fake = backend;
          backend.vtxoList = [fakeVtxo('a', expiry: 1012)];
        },
      );
      await openExit(tester, wallet);
      await tester.tap(find.byKey(const Key('ark-exit-next')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('ark-exit-vtxos')));
      await frames(tester);
      final row = find.byKey(const ValueKey('ark-vtxo-a'));
      final future = t.ark_wallet.expires(time: t.ark_wallet.expiry_hours(n: 2));
      expect(find.descendant(of: row, matching: find.text(future)), findsOneWidget);

      fake.tip = null;
      await wallet.syncNow();
      await frames(tester);
      expect(find.descendant(of: row, matching: find.text('-')), findsOneWidget);
    });

    testWidgets('a running exit shows its stage in settings and on the exit screen, and blocks deleting', (
      tester,
    ) async {
      final wallet = await walletWith(restored: true);
      await wallet.beginExit(
        ArkExitSession(
          vtxoIds: const ['a'],
          amountSats: 30000,
          destination: 'bcrt1qmine',
          fundingSats: 3000,
          feeRateSatPerVb: 2,
          firstExpiryHeight: 5000,
          startedAt: DateTime(2026, 11, 18),
        ),
      );
      await pump(tester, wallet);
      await tester.tap(find.byKey(const Key('ark-wallet-settings')));
      await frames(tester);

      expect(find.text(t.ark_wallet.exit_running), findsOneWidget);
      await tester.tap(find.byKey(const Key('ark-settings-exit')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(t.ark_wallet.exit_step_fund), findsOneWidget);
      expect(find.byKey(const Key('ark-exit-dismiss')), findsNothing);
      expect(find.text(t.ark_wallet.from), findsNothing);
      expect(find.text('bcrt1qmine'), findsOneWidget);
      expect(find.byKey(const Key('ark-exit-progress-address')), findsOneWidget);
      expect(find.byType(CopyTextContainer), findsNothing);
      expect(find.text('3,000 sats'), findsOneWidget);
      expect(find.byKey(const Key('ark-exit-wait-tooltip')), findsOneWidget);
      expect(find.byKey(const Key('ark-exit-wait-notice')), findsNothing);
    });

    testWidgets('a reclaimed exit does not say the funds stayed in Ark when other funds cover the amount', (
      tester,
    ) async {
      final wallet = await walletWith(restored: true, sats: 50000, setup: (backend) => backend.steps.swept = true);
      await wallet.beginExit(
        ArkExitSession(
          vtxoIds: const ['old'],
          amountSats: 30000,
          destination: 'bcrt1qmine',
          fundingSats: 3000,
          feeRateSatPerVb: 2,
          firstExpiryHeight: 999,
          startedAt: DateTime(2026, 11, 18),
          phase: ArkExitPhase.exiting,
        ),
      );
      await wallet.syncNow();
      await openExit(tester, wallet);
      expect(find.text(t.ark_wallet.exit_phase_kept), findsNothing);
      expect(find.text(t.ark_wallet.exit_phase_expired), findsOneWidget);
    });

    for (final left in [12, 0, -3, null]) {
      testWidgets('the wait step describes a claimable height $left blocks away', (tester) async {
        final wallet = await walletWith(restored: true);
        final tip = wallet.tipHeight ?? 1000;
        await wallet.beginExit(
          ArkExitSession(
            vtxoIds: const ['a'],
            amountSats: 30000,
            destination: 'bcrt1qmine',
            fundingSats: 3000,
            feeRateSatPerVb: 2,
            firstExpiryHeight: 5000,
            startedAt: DateTime(2026, 11, 18),
            phase: ArkExitPhase.waiting,
            claimableHeight: left == null ? null : tip + left,
          ),
        );
        await pump(tester, wallet);
        await tester.tap(find.byKey(const Key('ark-wallet-settings')));
        await frames(tester);
        await tester.tap(find.byKey(const Key('ark-settings-exit')));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        expect(find.textContaining(t.ark_wallet.expiry_expired), findsNothing);
        expect(find.text('곧 받을 수 있어요.'), left != null && left <= 0 ? findsOneWidget : findsNothing);
        expect(
          find.text(arkWrapWords(t.ark_wallet.exit_step_wait_notice)),
          left != null && left > 0 ? findsOneWidget : findsNothing,
        );
      });
    }

    testWidgets('while sending, the send step shows one cell per transaction and explains why there are several', (
      tester,
    ) async {
      final wallet = await walletWith(
        restored: true,
        setup:
            (backend) =>
                backend.steps.progress = const ArkExitProgress(
                  spent: false,
                  onChain: false,
                  allClaimable: false,
                  claimableHeight: null,
                  txDone: 1,
                  txTotal: 4,
                ),
      );
      await wallet.beginExit(
        ArkExitSession(
          vtxoIds: const ['a'],
          amountSats: 30000,
          destination: 'bcrt1qmine',
          fundingSats: 3000,
          feeRateSatPerVb: 2,
          firstExpiryHeight: 5000,
          startedAt: DateTime(2026, 11, 18),
          phase: ArkExitPhase.exiting,
          txDone: 1,
          txTotal: 4,
        ),
      );
      await pump(tester, wallet);
      await tester.tap(find.byKey(const Key('ark-wallet-settings')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('ark-settings-exit')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(tester.widget<Wrap>(find.byKey(const Key('ark-exit-tx-cells'))).children, hasLength(4));
      expect(find.text(t.ark_wallet.exit_step_send_detail(done: 1, total: 4)), findsOneWidget);
      await tester.tap(find.byKey(const Key('ark-exit-send-tooltip')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text(TextUtils.preventLineBreakInsideWords(t.ark_wallet.exit_step_send_tooltip), findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('a tiny shortfall still asks for at least the smallest amount that can be sent', (tester) async {
      final wallet = await walletWith(
        restored: true,
        setup:
            (backend) =>
                backend.steps.progress = const ArkExitProgress(
                  spent: false,
                  onChain: false,
                  allClaimable: false,
                  claimableHeight: null,
                  txDone: 0,
                  txTotal: 1,
                  feeShortSats: 180,
                ),
      );
      await wallet.beginExit(
        ArkExitSession(
          vtxoIds: const ['a'],
          amountSats: 30000,
          destination: 'bcrt1qmine',
          fundingSats: 500,
          feeRateSatPerVb: 1,
          firstExpiryHeight: 5000,
          startedAt: DateTime(2026, 11, 18),
          phase: ArkExitPhase.exiting,
          txTotal: 1,
          feeWalletId: 1,
        ).copyWith(feeShortSats: 180),
      );
      await pump(tester, wallet, wallets: FakeArkWallets()..wallets = [FakeArkWalletItem(1, '내 지갑')]);
      await tester.tap(find.byKey(const Key('ark-wallet-settings')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('ark-settings-exit')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      final line = t.ark_wallet.exit_fee_short_line(
        wallet: '내 지갑',
        amount: BitcoinUnit.sats.displayBitcoinAmount(kArkExitMinFundingSats, withUnit: true),
      );
      expect(find.text(arkWrapWords(line)), findsOneWidget, reason: '270 sats would be a dust output');
    });

    testWidgets('a short fee wallet slides in a card to add fee, and it slides away once the fee is enough', (
      tester,
    ) async {
      ArkExitProgress progress({int? short}) => ArkExitProgress(
        spent: false,
        onChain: false,
        allClaimable: false,
        claimableHeight: null,
        txDone: 2,
        txTotal: 4,
        feeShortSats: short,
      );
      late FakeArkBackend fake;
      final wallet = await walletWith(
        restored: true,
        setup: (backend) => (fake = backend).steps.progress = progress(short: 1500),
      );
      await wallet.beginExit(
        ArkExitSession(
          vtxoIds: const ['a'],
          amountSats: 30000,
          destination: 'bcrt1qmine',
          fundingSats: 3000,
          feeRateSatPerVb: 2,
          firstExpiryHeight: 5000,
          startedAt: DateTime(2026, 11, 18),
          phase: ArkExitPhase.exiting,
          txDone: 2,
          txTotal: 4,
          feeWalletId: 1,
        ).copyWith(feeShortSats: 1500),
      );
      await pump(tester, wallet, wallets: FakeArkWallets()..wallets = [FakeArkWalletItem(1, '내 지갑')]);
      await tester.tap(find.byKey(const Key('ark-wallet-settings')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('ark-settings-exit')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      final card = find.byKey(const Key('ark-exit-fee-short'));
      expect(card, findsOneWidget);
      expect(find.text(arkWrapWords(t.ark_wallet.exit_fee_short_title)), findsOneWidget);

      fake.steps.progress = progress();
      await wallet.syncNow();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(card, findsOneWidget);
      final fading = tester.widget<FadeTransition>(
        find.ancestor(of: card, matching: find.byType(FadeTransition)).first,
      );
      expect(fading.opacity.value, inExclusiveRange(0, 1));

      await tester.pump(const Duration(milliseconds: 300));
      expect(card, findsNothing);
    });

    testWidgets('a finished exit shows what arrived like the on-chain send done screen, and OK clears it', (
      tester,
    ) async {
      final wallet = await walletWith(
        restored: true,
        setup: (backend) => backend.steps.hasUnconfirmedTransaction = true,
      );
      await wallet.beginExit(
        ArkExitSession(
          vtxoIds: const ['a'],
          amountSats: 30000,
          destination: 'bcrt1qmine',
          fundingSats: 3000,
          feeRateSatPerVb: 2,
          firstExpiryHeight: 5000,
          startedAt: DateTime(2026, 11, 18, 10),
          phase: ArkExitPhase.done,
          receivedSats: 29700,
          finishedAt: DateTime(2026, 11, 18, 10, 30),
        ),
      );
      await openExit(tester, wallet);

      expect(find.text(arkWrapWords(t.ark_wallet.exit_phase_done_unknown)), findsOneWidget);
      expect(find.text(t.ark_wallet.duration_minutes(n: 30)), findsOneWidget);
      expect(find.text(t.ark_wallet.from), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const Key('ark-exit-done-address')), matching: find.text('bcrt1qmine')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('ark-exit-dismiss')));
      await frames(tester);
      expect(wallet.exit?.acknowledged, isTrue, reason: 'filed once the leftover fee is back');
    });
  });
}
