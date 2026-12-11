import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/utxo_summary_fee_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/utxo_summary_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/services/home/utxo_summary_detail_math.dart';
import 'package:coconut_wallet/services/model/response/recommended_fee.dart';
import 'package:coconut_wallet/utils/utxo_tier_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../mock/utxo_mock.dart';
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


HodlInsightsViewModel _insights(List<WalletItemBase> wallets, Map<int, List<UtxoState>> utxos, {List<int>? walletIds}) {
  final data = HomeWidgetsViewModel(
    walletProvider: _Wallets(wallets, utxos),
    preferenceProvider: _Preferences(),
    priceProvider: _Prices(),
    targetSatsOf: (_) => null,
    now: () => DateTime(2026, 11, 27, 12),
    usesFakeBalance: false,
  );
  return HodlInsightsViewModel(data, walletIds: walletIds);
}

UtxoSummaryFeeViewModel _fees({bool fail = false}) =>
    UtxoSummaryFeeViewModel(loader: () async => fail ? null : RecommendedFee(30, 20, 10, 5, 1));

void main() {
  final wallet1 = WalletMock.createSingleSigWalletItem(id: 21, name: 'A');
  final wallet2 = WalletMock.createSingleSigWalletItem(id: 22, name: 'B');
  final utxos = {
    21: [_utxo(21, 1, 5000), _utxo(21, 2, 2000000), _utxo(21, 3, 2500, status: UtxoStatus.locked)],
    22: [_utxo(22, 4, 7000)],
  };

  test('collects UTXOs of every wallet in scope and only those', () {
    final insights = _insights([wallet1, wallet2], utxos, walletIds: [22]);
    final model = UtxoSummaryViewModel(insights: insights, fees: _fees());
    addTearDown(model.dispose);
    addTearDown(insights.dispose);

    final summary = model.compute();
    expect(summary.groups.map((group) => group.wallet.id), [22]);
    expect(summary.all.map((utxo) => utxo.amount), [7000]);
    expect(summary.all.single.walletId, 22);
  });

  test('without a scope every existing wallet is collected with its status', () {
    final insights = _insights([wallet1, wallet2], utxos);
    final model = UtxoSummaryViewModel(insights: insights, fees: _fees());
    addTearDown(model.dispose);
    addTearDown(insights.dispose);

    final summary = model.compute();
    expect(summary.groups.map((group) => group.wallet.id), [21, 22]);
    expect(summary.all, hasLength(4));
    expect(summary.all.where((utxo) => utxo.status == UtxoStatus.locked), hasLength(1));
    expect(summary.blockHeight, 0);
  });

  test('keeps one estimator per wallet across computes', () {
    final insights = _insights([wallet1], utxos);
    final model = UtxoSummaryViewModel(insights: insights, fees: _fees());
    addTearDown(model.dispose);
    addTearDown(insights.dispose);

    final first = model.compute().groups.single.estimator;
    final second = model.compute().groups.single.estimator;
    expect(identical(first, second), isTrue);
  });

  test('the selected fee level sets the rate and the cost, and notifies once per change', () async {
    final fees = _fees();
    final insights = _insights([wallet1], utxos);
    final model = UtxoSummaryViewModel(insights: insights, fees: fees);
    addTearDown(model.dispose);
    addTearDown(insights.dispose);
    addTearDown(fees.dispose);
    await model.loadFees();

    var notified = 0;
    model.addListener(() => notified++);
    expect(model.level, UtxoFeeLevel.normal);
    expect(model.compute().rate, 20);

    model.selectLevel(UtxoFeeLevel.high);
    model.selectLevel(UtxoFeeLevel.high);
    expect(notified, 1);
    final high = model.compute();
    expect(high.rate, 30);
    model.selectLevel(UtxoFeeLevel.low);
    final low = model.compute();
    expect(low.rate, 10);
    expect(low.cost.totalFeeSats, lessThan(high.cost.totalFeeSats!));
  });

  test('a failed fee lookup gives no rate and no cost until a retry succeeds; fee changes are forwarded', () async {
    var calls = 0;
    final fees = UtxoSummaryFeeViewModel(loader: () async => ++calls == 1 ? null : RecommendedFee(30, 20, 10, 5, 1));
    final insights = _insights([wallet1], utxos);
    final model = UtxoSummaryViewModel(insights: insights, fees: fees);
    addTearDown(model.dispose);
    addTearDown(insights.dispose);
    addTearDown(fees.dispose);

    var notified = 0;
    model.addListener(() => notified++);
    expect(await model.loadFees(), isFalse);
    expect(notified, greaterThan(0));
    var summary = model.compute();
    expect(summary.rate, isNull);
    expect(summary.cost.totalFeeSats, isNull);

    expect(await model.loadFees(), isTrue);
    summary = model.compute();
    expect(summary.rate, 20);
    expect(summary.cost.totalFeeSats, isNotNull);
  });

  test('formats amounts in the current unit and owns a fee model it created', () {
    final insights = _insights([wallet1], utxos);
    final model = UtxoSummaryViewModel(insights: insights);
    addTearDown(insights.dispose);
    expect(model.amountText(100000000), contains('1'));
    model.dispose();
    // 직접 만든 수수료 뷰모델은 함께 닫힌다(닫힌 ChangeNotifier에 리스너를 달면 오류).
    expect(() => model.fees.addListener(() {}), throwsFlutterError);
  });
}
