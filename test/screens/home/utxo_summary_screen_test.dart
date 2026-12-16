import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/utxo_summary_fee_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/screens/home/utxo_summary_screen.dart';
import 'package:coconut_wallet/services/model/response/recommended_fee.dart';
import 'package:coconut_wallet/utils/utxo_tier_theme.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../mock/utxo_mock.dart';
import '../../mock/wallet_mock.dart';

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  final List<WalletItemBase> items;
  final Map<int, List<UtxoState>> utxos;

  _Wallets(this.items, this.utxos);

  @override
  WalletLoadState get walletLoadState => WalletLoadState.loadCompleted;

  @override
  late final ValueNotifier<WalletLoadState> walletLoadStateNotifier = ValueNotifier(walletLoadState);

  @override
  late final ValueNotifier<List<WalletItemBase>> walletItemListNotifier = ValueNotifier(items);

  @override
  List<WalletItemBase> get walletItemList => items;

  @override
  Balance getWalletBalance(int walletId) => Balance(0, 0);

  @override
  List<TransactionRecord> getTransactionRecordList(int walletId) => const [];

  @override
  List<UtxoState> getUtxoList(int walletId) => utxos[walletId] ?? const [];

  @override
  List<RealmUtxoTag> getUtxoTags(int walletId) => const [];
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  BitcoinUnit get currentUnit => BitcoinUnit.btc;

  @override
  FiatCode get selectedFiat => FiatCode.KRW;

  @override
  bool get isFakeBalanceActive => false;

  @override
  List<int> get walletOrder => const [];

  @override
  UtxoTierTheme get utxoTierTheme => UtxoTierThemes.pastelWallet;
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {}

UtxoState _utxo(int wallet, int n, int amount, {UtxoStatus status = UtxoStatus.unspent, int height = 100}) =>
    UtxoMock.createMockUtxoState(
      walletId: wallet,
      transactionHash: n.toRadixString(16).padLeft(64, '0'),
      index: 0,
      address: 'a$wallet-$n',
      amount: amount,
      status: status,
      blockHeight: height,
    );

Future<HodlInsightsViewModel> _pump(
  WidgetTester tester, {
  required List<WalletItemBase> wallets,
  required Map<int, List<UtxoState>> utxos,
  required UtxoSummaryFeeViewModel fees,
  List<RouteSettings>? pushed,
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(390 * 2, 2400 * 2);
  addTearDown(tester.view.reset);
  final data = HomeWidgetsViewModel(
    walletProvider: _Wallets(wallets, utxos),
    preferenceProvider: _Preferences(),
    priceProvider: _Prices(),
    targetSatsOf: (_) => null,
    now: () => DateTime(2026, 11, 27, 12),
    usesFakeBalance: false,
  );
  final viewModel = HodlInsightsViewModel(data);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildCoconutThemeData(),
      onGenerateRoute: (settings) {
        pushed?.add(settings);
        return MaterialPageRoute<void>(settings: settings, builder: (_) => const Scaffold(body: Text('pushed')));
      },
      home: UtxoSummaryScreen(viewModel: viewModel, feeViewModel: fees),
    ),
  );
  await tester.pump();
  // HomeWidgetsViewModel이 시세를 기다리는 10초 타이머를 끝낸다.
  await tester.pump(const Duration(seconds: 11));
  return viewModel;
}

UtxoSummaryFeeViewModel _fees({bool fail = false}) =>
    UtxoSummaryFeeViewModel(loader: () async => fail ? null : RecommendedFee(30, 20, 10, 5, 1));

int _satsOf(WidgetTester tester, Key key) {
  final text = tester.widget<Text>(find.byKey(key)).data!;
  return int.parse(text.replaceAll(RegExp(r'[^0-9]'), ''));
}

void main() {
  final wallet1 = WalletMock.createSingleSigWalletItem(id: 21, name: 'A');
  final wallet2 = WalletMock.createSingleSigWalletItem(id: 22, name: 'B');

  Map<int, List<UtxoState>> basicUtxos() => {
    21: [
      _utxo(21, 1, 5000),
      _utxo(21, 2, 6000),
      _utxo(21, 3, 7000),
      _utxo(21, 4, 2000000),
      _utxo(21, 5, 1500, status: UtxoStatus.incoming, height: 0),
      _utxo(21, 6, 2500, status: UtxoStatus.locked),
    ],
  };

  testWidgets('shows summary, cost rows, holding, tags and a merge card for one wallet', (tester) async {
    final fees = _fees();
    addTearDown(fees.dispose);
    await _pump(tester, wallets: [wallet1], utxos: basicUtxos(), fees: fees);

    expect(find.byKey(const Key('utxo-summary-summary')), findsOneWidget);
    expect(find.byKey(const Key('utxo-summary-utxo-total')), findsOneWidget);
    expect(find.byKey(const Key('utxo-summary-cost')), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      expect(find.byKey(ValueKey('utxo-summary-cost-row-$i')), findsOneWidget);
    }
    expect(find.byKey(const Key('utxo-summary-holding')), findsOneWidget);
    expect(find.byKey(const Key('utxo-summary-tags')), findsOneWidget);
    expect(find.byKey(const Key('utxo-summary-merge-card-21')), findsOneWidget);
    expect(find.byKey(const Key('utxo-summary-privacy')), findsOneWidget);
    expect(find.byKey(const Key('utxo-summary-fee-error')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing the fee level scales the total cost', (tester) async {
    final fees = _fees();
    addTearDown(fees.dispose);
    await _pump(tester, wallets: [wallet1], utxos: basicUtxos(), fees: fees);

    await tester.tap(find.byKey(const Key('utxo-summary-fee-low')));
    await tester.pump(const Duration(milliseconds: 300));
    final low = _satsOf(tester, const Key('utxo-summary-cost-total'));
    await tester.tap(find.byKey(const Key('utxo-summary-fee-high')));
    await tester.pump(const Duration(milliseconds: 300));
    final high = _satsOf(tester, const Key('utxo-summary-cost-total'));

    expect(low, greaterThan(0));
    // 낮음 10 → 높음 30 sat/vB. 구간별 올림 때문에 정확히 3배는 아니어도 그 근처다.
    expect(high, inInclusiveRange(low * 3 - 4, low * 3));
  });

  testWidgets('a failed fee lookup shows the error, disables merging, and retry recovers', (tester) async {
    var calls = 0;
    final fees = UtxoSummaryFeeViewModel(loader: () async => ++calls == 1 ? null : RecommendedFee(30, 20, 10, 5, 1));
    addTearDown(fees.dispose);
    await _pump(tester, wallets: [wallet1], utxos: basicUtxos(), fees: fees);

    expect(find.byKey(const Key('utxo-summary-fee-error')), findsOneWidget);
    expect(find.byKey(const Key('utxo-summary-cost-unavailable')), findsOneWidget);
    expect(find.byKey(const Key('utxo-summary-cost-total')), findsNothing);
    expect(find.byKey(const Key('utxo-summary-loss')), findsNothing);
    final button = tester.widget<ShrinkAnimationButton>(find.byKey(const Key('utxo-summary-merge-button-21')));
    expect(button.isActive, isFalse);

    await tester.tap(find.byKey(const Key('utxo-summary-fee-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byKey(const Key('utxo-summary-fee-error')), findsNothing);
    expect(find.byKey(const Key('utxo-summary-cost-total')), findsOneWidget);
    expect(
      tester.widget<ShrinkAnimationButton>(find.byKey(const Key('utxo-summary-merge-button-21'))).isActive,
      isTrue,
    );
  });

  testWidgets('merge button opens the organizer with this wallet and only its usable small UTXOs', (tester) async {
    final fees = _fees();
    addTearDown(fees.dispose);
    final pushed = <RouteSettings>[];
    final utxos = basicUtxos();
    utxos[21]!.add(_utxo(21, 7, 100000));
    await _pump(tester, wallets: [wallet1], utxos: utxos, fees: fees, pushed: pushed);
    final copy = t.utxo_summary_screen;
    expect(find.text(copy.merge_sentence(count: 3)), findsOneWidget);
    expect(find.text(copy.merge_cost_prefix), findsOneWidget);
    expect(find.text(copy.merge_button(count: 3)), findsOneWidget);
    final fee = tester.widget<Text>(find.byKey(const Key('utxo-summary-merge-fee-21')));
    expect(fee.data, contains('sats'));

    await tester.ensureVisible(find.byKey(const Key('utxo-summary-merge-button-21')));
    await tester.tap(find.byKey(const Key('utxo-summary-merge-button-21')));
    await tester.pump();

    final settings = pushed.lastWhere((route) => route.name == AppRouteNames.utxoOrganizer);
    final args = settings.arguments! as UtxoOrganizerRouteArgs;
    expect(args.id, 21);
    expect(args.initialMergeUtxoIds, {for (var n = 1; n <= 3; n++) _utxo(21, n, 1).utxoId});
  });

  testWidgets('several wallets repeat the merge card per wallet and show the privacy note once', (tester) async {
    final fees = _fees();
    addTearDown(fees.dispose);
    await _pump(
      tester,
      wallets: [wallet1, wallet2],
      utxos: {
        ...basicUtxos(),
        22: [_utxo(22, 1, 3000), _utxo(22, 2, 4000)],
      },
      fees: fees,
    );

    expect(find.byKey(const Key('utxo-summary-merge-card-21')), findsOneWidget);
    expect(find.byKey(const Key('utxo-summary-merge-card-22')), findsOneWidget);
    expect(find.byKey(const Key('utxo-summary-privacy-all')), findsOneWidget);
    expect(find.byKey(const Key('utxo-summary-privacy')), findsNothing);
  });

  testWidgets('a wallet with a single small UTXO offers no merge', (tester) async {
    final fees = _fees();
    addTearDown(fees.dispose);
    await _pump(
      tester,
      wallets: [wallet1],
      utxos: {
        21: [_utxo(21, 1, 5000), _utxo(21, 2, 2000000)],
      },
      fees: fees,
    );

    expect(find.byKey(const Key('utxo-summary-merge-none-21')), findsOneWidget);
    expect(find.byKey(const Key('utxo-summary-merge-button-21')), findsNothing);
  });

  testWidgets('no wallets keeps the app bar and shows a message', (tester) async {
    final fees = _fees();
    addTearDown(fees.dispose);
    await _pump(tester, wallets: const [], utxos: const {}, fees: fees);

    expect(find.byKey(const Key('utxo-summary-empty-wallets')), findsOneWidget);
    expect(find.byType(AppBar), findsOneWidget);
  });

  testWidgets('wallets without UTXOs show the summary and an empty message, not zero-filled cards', (tester) async {
    final fees = _fees();
    addTearDown(fees.dispose);
    await _pump(tester, wallets: [wallet1], utxos: const {}, fees: fees);

    expect(find.byKey(const Key('utxo-summary-summary')), findsOneWidget);
    expect(find.byKey(const Key('utxo-summary-empty-utxos')), findsOneWidget);
    expect(find.byKey(const Key('utxo-summary-cost')), findsNothing);
    expect(find.byKey(const Key('utxo-summary-merge')), findsNothing);
  });

  testWidgets('many wallets with long names do not overflow', (tester) async {
    final fees = _fees();
    addTearDown(fees.dispose);
    final wallets = [
      for (var i = 0; i < 12; i++)
        WalletMock.createSingleSigWalletItem(id: 30 + i, name: 'A very long wallet name that keeps going and going '),
    ];
    await _pump(
      tester,
      wallets: wallets,
      utxos: {
        for (final wallet in wallets) wallet.id: [_utxo(wallet.id, 1, 1234), _utxo(wallet.id, 2, 99999999)],
      },
      fees: fees,
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('utxo-summary-merge')), findsOneWidget);
  });

  testWidgets('labels and values align to section edges or card padding', (tester) async {
    final fees = _fees();
    addTearDown(fees.dispose);
    await _pump(
      tester,
      wallets: [wallet1, wallet2],
      utxos: {
        ...basicUtxos(),
        22: [_utxo(22, 1, 3000), _utxo(22, 2, 4000)],
      },
      fees: fees,
    );

    Rect card(String key) => tester.getRect(find.byKey(Key(key)));
    Rect textIn(String key, String text) =>
        tester.getRect(find.descendant(of: find.byKey(Key(key)), matching: find.text(text)));
    double inset(String key) => key == 'utxo-summary-summary' || key.startsWith('utxo-summary-merge-card-') ? 20 : 0;
    double left(String key) => card(key).left + inset(key);
    double right(String key) => card(key).right - inset(key);
    expect(left('utxo-summary-cost'), 20);
    expect(card('utxo-summary-cost').top - card('utxo-summary-summary').bottom, 40);
    expect(card('utxo-summary-holding').top - card('utxo-summary-cost').bottom, 48);

    // 제목 줄: 왼쪽 끝 / 오른쪽 끝
    expect(textIn('utxo-summary-summary', t.utxo_summary_screen.all_wallets).left, left('utxo-summary-summary'));
    expect(
      textIn('utxo-summary-summary', t.utxo_summary_screen.wallet_count(count: 2)).right,
      right('utxo-summary-summary'),
    );
    expect(textIn('utxo-summary-holding', t.utxo_summary_screen.holding_title).left, left('utxo-summary-holding'));
    expect(textIn('utxo-summary-holding', t.utxo_summary_screen.holding_basis).right, right('utxo-summary-holding'));
    expect(textIn('utxo-summary-tags', t.utxo_summary_screen.tag_title).left, left('utxo-summary-tags'));
    expect(textIn('utxo-summary-tags', t.utxo_summary_screen.tag_top).right, right('utxo-summary-tags'));

    // 지갑 이름 / 라벨
    expect(textIn('utxo-summary-merge-card-21', 'A21').left, left('utxo-summary-merge-card-21'));
    expect(
      textIn('utxo-summary-merge-card-21', t.balance_by_wallet_screen.tag_watch_only).right,
      right('utxo-summary-merge-card-21'),
    );

    // 비용 표: 머리글 오른쪽 끝과 값 줄 오른쪽 끝이 같다
    final header = textIn('utxo-summary-cost', t.utxo_summary_screen.cost_table_right);
    expect(header.right, right('utxo-summary-cost'));
    final firstRow = tester.getRect(find.byKey(const ValueKey('utxo-summary-cost-row-0')));
    expect(firstRow.right, right('utxo-summary-cost'));
    expect(textIn('utxo-summary-cost', t.utxo_summary_screen.cost_table_left).left, left('utxo-summary-cost'));

    // 보유 기간 표: 개수 칸 오른쪽이 줄마다 같고, 금액 칸은 오른쪽 끝
    final rights = <double>{};
    for (final period in ['underMonth', 'oneToSixMonths', 'sixMonthsToYear', 'overYear', 'unknown']) {
      final row = find.byKey(ValueKey('utxo-summary-holding-row-$period'));
      final texts =
          find
              .descendant(of: row, matching: find.byType(Text))
              .evaluate()
              .map((e) => tester.getRect(find.byWidget(e.widget)))
              .toList();
      expect(texts.first.left, left('utxo-summary-holding'));
      expect(texts.last.right, right('utxo-summary-holding'));
      rights.add(texts[1].right);
    }
    expect(rights.length, 1);
  });
}
