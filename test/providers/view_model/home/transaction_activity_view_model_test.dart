import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/transaction_address.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/transaction_activity_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/services/home/activity_detail_math.dart';
import 'package:coconut_wallet/utils/utxo_tier_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuple/tuple.dart';

import '../../../mock/wallet_mock.dart';

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  final List<WalletItemBase> items;
  final Map<int, List<TransactionRecord>> records;

  _Wallets(this.items, this.records);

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
  List<TransactionRecord> getTransactionRecordList(int walletId) => records[walletId] ?? const [];

  @override
  List<TransactionRecord> getConfirmedTransactionRecordListWithinDateRange(
    List<int> walletIds,
    Tuple2<DateTime, DateTime> dateRange,
  ) => [
    for (final id in walletIds)
      for (final tx in records[id] ?? const <TransactionRecord>[])
        if (tx.blockHeight > 0 && !tx.timestamp.isBefore(dateRange.item1) && !tx.timestamp.isAfter(dateRange.item2)) tx,
  ];

  @override
  List<UtxoState> getUtxoList(int walletId) => const [];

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

// 정오로 고정하면 '오늘 오전' 거래가 항상 과거다.
final _now = DateTime(2026, 12, 4, 12);

TransactionRecord _tx(
  String hash,
  TransactionType type, {
  required DateTime at,
  int amount = 100000,
  int fee = 200,
  double vSize = 100,
  int blockHeight = 10,
  String? memo,
  List<TransactionAddress> outputs = const [],
}) => TransactionRecord(hash, at, blockHeight, type, memo, amount, fee, [], outputs, vSize, at);

(TransactionActivityViewModel, HodlInsightsViewModel) _make(
  List<WalletItemBase> wallets,
  Map<int, List<TransactionRecord>> records, {
  List<int>? scope,
  HomeWidgetPeriod period = HomeWidgetPeriod.week,
}) {
  final data = HomeWidgetsViewModel(
    walletProvider: _Wallets(wallets, records),
    preferenceProvider: _Preferences(),
    priceProvider: _Prices(),
    targetSatsOf: (_) => null,
    now: () => _now,
    usesFakeBalance: false,
  );
  final insights = HodlInsightsViewModel(data, walletIds: scope, activityPeriod: period);
  final model = TransactionActivityViewModel(insights: insights);
  addTearDown(model.dispose);
  addTearDown(insights.dispose);
  return (model, insights);
}

void main() {
  final wallet1 = WalletMock.createSingleSigWalletItem(id: 41, name: 'A');
  final wallet2 = WalletMock.createSingleSigWalletItem(id: 42, name: 'B');
  final records = {
    41: [
      _tx('aa11', TransactionType.received, at: DateTime(2026, 12, 3, 18, 42), amount: 200000),
      _tx('bb22', TransactionType.sent, at: DateTime(2026, 12, 3, 10, 5), amount: -300000, fee: 1000),
      _tx('cc33', TransactionType.sent, at: DateTime(2026, 12, 4, 9, 18), amount: -100000, blockHeight: 0),
      _tx('old1', TransactionType.received, at: DateTime(2026, 10, 1, 9), amount: 50000),
    ],
    42: [_tx('dd44', TransactionType.received, at: DateTime(2026, 12, 2, 8), amount: 70000)],
  };

  for (final (scope, amount, sent, received) in [
    (null, -50200, 0, 0),
    (null, -80200, 30200, 0),
    ([41], -50200, 50200, 0),
    ([42], -50200, 0, 50000),
  ]) {
    test('홈·인사이트·상세의 내부 이동 집계 일치: scope=$scope, amount=$amount', () {
      final (model, insights) = _make(
        [wallet1, wallet2],
        {
          41: [
            _tx('transfer', TransactionType.sent, at: _now, amount: amount),
            _tx('pending', TransactionType.sent, at: _now, blockHeight: 0),
            _tx('self', TransactionType.self, at: _now, amount: -300, fee: 300),
          ],
          42: [_tx('transfer', TransactionType.received, at: _now, amount: 50000)],
        },
        scope: scope,
      );
      final state = model.compute();
      final totals = insights.activityTotals;
      expect(totals.sentSats, sent);
      expect(totals.receivedSats, received);
      expect(totals.organizedFeeSats, scope == null || scope.contains(41) ? 300 : 0);
      expect(totals.sentCount, state.totals.sentCount);
      expect(totals.receivedCount, state.totals.receivedCount);
      expect(totals.sentSats, state.totals.sentSats);
      expect(totals.receivedSats, state.totals.receivedSats);
      expect(insights.activityBars.bars, state.bars);
      expect(insights.data.dailyActivity(walletIds: scope), state.bars);
    });
  }

  test('splits all transactions in scope into the period and the filtered list', () {
    final (model, _) = _make([wallet1, wallet2], records);
    final state = model.compute();

    expect(state.wallets.map((wallet) => wallet.id), [41, 42]);
    expect(state.totalWalletCount, 2);
    expect(state.now, _now);
    expect(state.isLoading, isFalse);
    // 기간(주) 밖의 옛 거래는 all에만 있다.
    expect(state.all.map((entry) => entry.tx.transactionHash), contains('old1'));
    expect(state.inPeriod.map((entry) => entry.tx.transactionHash), isNot(contains('old1')));
    expect(state.inPeriod, hasLength(4));
    expect(state.visible, hasLength(4));
    expect(state.bars, hasLength(state.structure.bars.length));
    expect(state.totals.receivedCount, 2);
    // 확인 전(대기) 보내기는 목록에는 있지만 기간 요약 집계에서는 빠진다.
    expect(state.totals.sentCount, 1);
    expect(state.inPeriod.where((entry) => entry.isPending), hasLength(1));
  });

  test('only wallets inside the insights scope are collected', () {
    final (model, _) = _make([wallet1, wallet2], records, scope: [42]);
    final state = model.compute();
    expect(state.wallets.map((wallet) => wallet.id), [42]);
    expect(state.totalWalletCount, 2);
    expect(state.all.map((entry) => entry.walletId).toSet(), {42});
  });

  test('the type filter narrows only the visible list, not the period totals', () {
    final (model, _) = _make([wallet1, wallet2], records);
    var notified = 0;
    model.addListener(() => notified++);

    model.selectFilter(ActivityFilter.sent);
    var state = model.compute();
    expect(model.filter, ActivityFilter.sent);
    expect(state.visible.map((entry) => entry.kind).toSet(), {ActivityKind.sent});
    expect(state.visible, hasLength(2));
    expect(state.inPeriod, hasLength(4));
    expect(state.totals.receivedCount, 2);

    model.selectFilter(ActivityFilter.received);
    expect(model.compute().visible.map((entry) => entry.tx.transactionHash).toSet(), {'aa11', 'dd44'});
    model.selectFilter(ActivityFilter.all);
    expect(model.compute().visible, hasLength(4));
    expect(notified, 3);
  });

  test('막대 탐색은 구간이 바뀔 때만 진동을 요청하고 목록을 갱신하지 않는다', () {
    final (model, _) = _make([wallet1, wallet2], records);
    model.toggleBar(2);
    var updates = 0;
    model.addListener(() => updates++);
    expect(model.previewBar(3), isFalse);
    expect(model.previewBar(3), isFalse);
    expect(model.previewBar(4), isTrue);
    expect(model.previewBar(4), isFalse);
    expect(model.previewBar(2), isTrue);
    expect(updates, 0);
    expect(model.toggleBar(2, dragged: true), 2);
    expect(model.barPreview.value, isNull);
    expect(updates, 1);
  });

  test('tapping a bar selects it, tapping it again clears it, and a new period clears it', () {
    final (model, insights) = _make([wallet1, wallet2], records);
    expect(model.selectedBar, isNull);
    expect(model.toggleBar(3), 3);
    expect(model.selectedBar, 3);
    expect(model.toggleBar(5), 5);
    expect(model.toggleBar(5), isNull);
    expect(model.selectedBar, isNull);

    model.toggleBar(2);
    model.selectPeriod(HomeWidgetPeriod.month);
    expect(model.selectedBar, isNull);
    expect(insights.activityPeriod, HomeWidgetPeriod.month);
    expect(model.compute().period, HomeWidgetPeriod.month);
  });

  test('과거 미확정 거래는 확정 거래의 날짜 순서와 차트 이동에 영향을 주지 않는다', () {
    final (model, _) = _make(
      [wallet1],
      {
        41: [
          _tx('p', TransactionType.sent, at: DateTime(2026, 12, 1), blockHeight: 0),
          _tx('x', TransactionType.sent, at: DateTime(2026, 12, 3)),
          _tx('old', TransactionType.sent, at: DateTime(2026, 12, 1)),
        ],
      },
      period: HomeWidgetPeriod.month,
    );
    final state = model.compute();
    final groups = model.listGroups(state.visible);
    expect(groups.map((g) => g.day?.day), [null, 3, 1]);
    expect(groups.first.entries.single.isPending, isTrue);
    final bars = state.structure.bars;
    expect(model.firstDayOfBar(bars.length - 1, bars, state.visible), DateTime(2026, 12, 3));
  });

  test('finds the first day with a visible transaction in the tapped bar', () {
    final (model, _) = _make([wallet1, wallet2], records);
    final state = model.compute();
    final first = state.visible.firstWhere((e) => !e.isPending);
    final index = ActivityDetailMath.barIndexOf(state.structure.bars, first.time)!;
    expect(model.firstDayOfBar(index, state.structure.bars, state.visible), ActivityDetailMath.dayOf(first.time));

    final empty = [
      for (var i = 0; i < state.structure.bars.length; i++)
        if (!state.visible.any((entry) => ActivityDetailMath.barIndexOf(state.structure.bars, entry.time) == i)) i,
    ];
    if (empty.isNotEmpty) {
      expect(model.firstDayOfBar(empty.first, state.structure.bars, state.visible), isNull);
    }
  });

  test('forwards insights changes and formats amounts in the current unit', () {
    final (model, insights) = _make([wallet1], records);
    var notified = 0;
    model.addListener(() => notified++);
    insights.selectActivityPeriod(HomeWidgetPeriod.month);
    expect(notified, greaterThan(0));
    expect(model.amountText(100000000), contains('BTC'));
    expect(model.now, _now);
  });
}
