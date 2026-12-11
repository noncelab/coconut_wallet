import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/view_model/home/balance_by_wallet_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/services/home/wallet_balance_detail_math.dart';
import 'package:coconut_wallet/utils/utxo_tier_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../mock/wallet_mock.dart';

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


HodlInsightsViewModel _insights(List<WalletItemBase> wallets, {List<int>? walletIds}) {
  final data = HomeWidgetsViewModel(
    walletProvider: _Wallets(wallets, const {}),
    preferenceProvider: _Preferences(),
    priceProvider: _Prices(),
    targetSatsOf: (_) => null,
    now: () => DateTime(2026, 11, 27, 12),
    usesFakeBalance: false,
  );
  return HodlInsightsViewModel(data, walletIds: walletIds);
}

void main() {
  final wallet1 = WalletMock.createSingleSigWalletItem(id: 31, name: 'A');
  final wallet2 = WalletMock.createSingleSigWalletItem(id: 32, name: 'B');
  final wallet3 = WalletMock.createSingleSigWalletItem(id: 33, name: 'C');

  (BalanceByWalletViewModel, HodlInsightsViewModel) make(List<WalletItemBase> wallets, {List<int>? scope}) {
    final insights = _insights(wallets, walletIds: scope);
    final model = BalanceByWalletViewModel(insights: insights);
    addTearDown(model.dispose);
    addTearDown(insights.dispose);
    return (model, insights);
  }

  test('starts on the month period with every wallet in scope and nothing excluded', () {
    final (model, _) = make([wallet1, wallet2]);
    final state = model.compute();
    expect(model.period, HomeWidgetPeriod.month);
    expect(model.sort, WalletBalanceSort.balance);
    expect(state.days, HomeWidgetPeriod.month.days);
    expect(state.dates, hasLength(state.days));
    expect(state.wallets.map((wallet) => wallet.walletId), [31, 32]);
    expect(state.excluded, isEmpty);
    expect(state.focused, isNull);
  });

  test('only wallets inside the insights scope are listed', () {
    final (model, _) = make([wallet1, wallet2, wallet3], scope: [32, 33]);
    expect(model.compute().wallets.map((wallet) => wallet.walletId), [32, 33]);
  });

  test('toggling a wallet chip excludes and re-includes it and clears the focused day', () {
    final (model, _) = make([wallet1, wallet2]);
    var notified = 0;
    model.addListener(() => notified++);
    model.focus(3);
    expect(model.compute().focused, 3);

    model.toggleWallet(31);
    var state = model.compute();
    expect(state.excluded, {31});
    expect(state.focused, isNull);

    model.toggleWallet(31);
    expect(model.compute().excluded, isEmpty);
    expect(notified, 3);
  });

  test('the last remaining wallet cannot be excluded', () {
    final (model, _) = make([wallet1, wallet2]);
    model.toggleWallet(31);
    model.toggleWallet(32);
    final state = model.compute();
    expect(state.excluded, {31});
    expect(state.wallets.map((wallet) => wallet.walletId).toSet().difference(state.excluded), {32});
  });

  test('changing the period or sort notifies; changing the period clears the focused day', () {
    final (model, _) = make([wallet1]);
    var notified = 0;
    model.addListener(() => notified++);
    model.focus(2);
    model.selectPeriod(HomeWidgetPeriod.week);
    expect(model.period, HomeWidgetPeriod.week);
    expect(model.compute().days, HomeWidgetPeriod.week.days);
    expect(model.compute().focused, isNull);
    model.selectSort(WalletBalanceSort.change);
    expect(model.sort, WalletBalanceSort.change);
    expect(notified, 3);
  });

  test('a focused day outside the period is ignored', () {
    final (model, _) = make([wallet1]);
    model.selectPeriod(HomeWidgetPeriod.week);
    model.focus(HomeWidgetPeriod.week.days);
    expect(model.compute().focused, isNull);
    model.focus(HomeWidgetPeriod.week.days - 1);
    expect(model.compute().focused, HomeWidgetPeriod.week.days - 1);
  });

  test('forwards insights changes and formats amounts in the current unit', () {
    final (model, insights) = make([wallet1]);
    var notified = 0;
    model.addListener(() => notified++);
    insights.selectBalancePeriod(HomeWidgetPeriod.year);
    expect(notified, greaterThan(0));
    expect(model.unit, BitcoinUnit.btc);
    expect(model.number(100000000), model.text(100000000).replaceAll(RegExp(r'\s*BTC'), ''));
    expect(model.text(100000000), contains('BTC'));
  });
}
