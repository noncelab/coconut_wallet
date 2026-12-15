import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_address.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_exit_screen.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_move_parts.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_info_tooltip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../ccos/ccos_store_test_fakes.dart';
import '../../../ccos/features/ark/ark_test_fakes.dart';
import '../../../mock/wallet_mock.dart';

class _SigningMetadata extends Fake implements HotWalletMetadata {
  _SigningMetadata({this.enterPassphraseWhenSigning = false});
  @override
  final bool enterPassphraseWhenSigning;
}

class _Wallets extends FakeArkWallets {
  @override
  Balance getWalletBalance(int walletId) => Balance(walletId * 1000, 0);
  @override
  List<UtxoState> getUtxoList(int walletId) => [];
  @override
  List<TransactionRecord> getTransactionRecordList(int walletId) => [];
  @override
  WalletAddress getChangeAddress(int walletId) => WalletAddress('', "m/84'/1'/0'/1/0", 0, true, false, 0, 0, 0);
}

class _Preferences extends FakeStorePreferences {
  @override
  List<int> get walletOrder => [];
}

class _Node extends Fake with ChangeNotifier implements NodeProvider {
  @override
  final currentBlockNotifier = ValueNotifier<BlockTimestamp?>(null);
}

class _Utxos extends Fake implements UtxoRepository {}

void main() {
  setUp(() {
    LocaleSettings.setLocaleSync(AppLocale.en);
    NetworkType.setNetworkType(NetworkType.regtest);
  });
  final feeRow = find.byKey(const Key('ark-exit-fee-wallet'));
  final route = find.byKey(const Key('ark-exit-route'));
  final noFeeWallet = find.text(TextUtils.preventLineBreakInsideWords('No hot wallet to pay fees'));

  Future<void> openReview(WidgetTester tester, List<WalletItemBase> items) async {
    final wallet = await fakeArkWalletProvider();
    await wallet.createNew();
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ArkWalletProvider>.value(value: wallet),
          ChangeNotifierProvider<PreferenceProvider>(create: (_) => _Preferences()),
          ChangeNotifierProvider<NodeProvider>(create: (_) => _Node()),
          Provider<UtxoRepository>(create: (_) => _Utxos()),
          ...fakeArkPriceProviders(wallets: _Wallets()..wallets = items),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          home: const ArkExitScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ark-exit-next')));
    await tester.pumpAndSettle();
  }

  for (final scenario in ['no wallets', 'watch-only', 'passphrase required']) {
    testWidgets('the exit review offers no fee wallet choice for $scenario', (tester) async {
      final items = [
        if (scenario != 'no wallets')
          WalletMock.createSingleSigWalletItem(
            name: 'Destination ',
            hotWalletMetadata: scenario == 'watch-only' ? null : _SigningMetadata(enterPassphraseWhenSigning: true),
          ),
      ];
      await openReview(tester, items);
      expect(noFeeWallet, findsOneWidget);
      expect(find.text('Wallet for fees Choose'), findsNothing);
      expect(feeRow, findsNothing);
      expect(find.text('Choose'), findsNothing);
      expect(tester.widget<ArkMoveRoute>(route).toName, items.isEmpty ? '-' : items.single.name);
      expect(find.byKey(const Key('ark-move-to-change')), findsNothing);
    });
  }

  for (final count in [1, 2]) {
    testWidgets('the fee wallet and destination can change only with a choice of $count wallets', (tester) async {
      final items = [
        for (var id = 1; id <= count; id++)
          WalletMock.createSingleSigWalletItem(id: id, name: 'Wallet ', hotWalletMetadata: _SigningMetadata()),
      ];
      await openReview(tester, items);
      final choose = count > 1;
      expect(noFeeWallet, findsNothing);
      expect(tester.widget<GestureDetector>(feeRow).onTap != null, choose);
      expect(tester.widget<ArkMoveRoute>(route).onToTap != null, choose);
      Finder feeLine(String name) => find.descendant(
        of: feeRow,
        matching: find.textContaining('3,000\u00a0sats leaves $name', findRichText: true),
      );
      expect(feeLine(items.last.name), findsWidgets);
      final tooltip = find.descendant(of: feeRow, matching: find.byType(ArkInfoTooltip));
      await tester.tap(tooltip);
      await tester.pumpAndSettle();
      final detail = find.text(
        TextUtils.preventLineBreakInsideWords(
          t.ark_wallet.exit_funding_detail(funding: '3,000 sats', fee: '0 sats', total: '3,000 sats'),
        ),
        findRichText: true,
      );
      expect(detail, findsWidgets);
      await tester.pump(const Duration(seconds: 6));
      expect(detail, findsWidgets, reason: 'the long note stays until it is closed');
      await tester.tap(find.byKey(const Key('ark-info-tooltip-close')));
      await tester.pumpAndSettle();
      expect(detail, findsNothing);
      await tester.tap(tooltip);
      await tester.pumpAndSettle();
      expect(detail, findsWidgets);
      await tester.tap(tooltip);
      await tester.pumpAndSettle();
      expect(detail, findsNothing, reason: 'the icon closes it again');
      if (choose) {
        await tester.tap(feeRow);
        await tester.pumpAndSettle();
        expect(find.text(t.ark_wallet.exit_fee_from), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('select-wallet-card-1')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(t.complete));
        await tester.pumpAndSettle();
        expect(feeLine(items.first.name), findsWidgets);
      }
    });
  }
}
