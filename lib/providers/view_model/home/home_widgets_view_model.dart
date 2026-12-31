import 'dart:async';

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/services/historical_bitcoin_price_service.dart';
import 'package:coconut_wallet/services/home/activity_detail_math.dart';
import 'package:coconut_wallet/services/home/home_widget_math.dart';
import 'package:coconut_wallet/utils/fiat_util.dart';
import 'package:coconut_wallet/utils/transaction_util.dart';
import 'package:coconut_wallet/utils/utxo_tier_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:tuple/tuple.dart';

/// 새 홈의 위젯들이 함께 쓰는 데이터
/// 가짜 잔액이 켜져 있으면 금액이 드러나는 값은 모두 가짜로 반환
class HomeWidgetsViewModel extends ChangeNotifier {
  static const defaultDays = 7;

  final WalletProvider _walletProvider;
  final PreferenceProvider _preferenceProvider;
  final PriceProvider _priceProvider;
  final HistoricalBitcoinPriceService _historicalPriceService;
  final int? Function(int walletId) _targetSatsOf;
  final DateTime Function() _now;
  final Listenable? _walletUpdates;

  final Map<FiatCode, List<double>> _dailyCloses = {};
  final Set<FiatCode> _loadingCloses = {};

  /// 과거 시세를 못 받은 CoinGecko 통화와 그때의 시세 수신 시각. 같은 서버의 시세가 새로 들어오면 다시 받는다.
  final Map<FiatCode, DateTime?> _failedClosesAtReceivedAt = {};

  /// 과거 시세를 못 받은 거래소 통화의 재시도 대기. 실패할 때마다 간격을 늘린다.
  final Map<FiatCode, Timer> _closesRetryTimers = {};
  final Map<FiatCode, Duration> _closesRetryDelays = {};
  static const _closesRetryMaxDelay = Duration(minutes: 10);

  /// 종가를 받은 UTC 날짜. 종가는 UTC 날짜로 마감되므로 날짜가 바뀌면 그 통화의 종가를 다시 받는다.
  final Map<FiatCode, DateTime> _closesUtcDay = {};
  static const priceWaitLimit = Duration(seconds: 10);

  final Map<String, Object?> _cache = {};
  DateTime? _cacheCalendarDay;
  bool _disposed = false;
  bool _priceWaitExpired = false;
  Timer? _priceWaitTimer;

  HomeWidgetsViewModel({
    required WalletProvider walletProvider,
    required PreferenceProvider preferenceProvider,
    required PriceProvider priceProvider,
    required int? Function(int walletId) targetSatsOf,
    HistoricalBitcoinPriceService? historicalPriceService,
    DateTime Function()? now,
    Listenable? walletUpdates,
    this.usesFakeBalance = true,
  }) : _walletProvider = walletProvider,
       _walletUpdates = walletUpdates,
       _preferenceProvider = preferenceProvider,
       _priceProvider = priceProvider,
       _targetSatsOf = targetSatsOf,
       _historicalPriceService = historicalPriceService ?? HistoricalBitcoinPriceService(),
       _now = now ?? DateTime.now {
    _walletProvider.walletLoadStateNotifier.addListener(_onDataChanged);
    _walletProvider.walletItemListNotifier.addListener(_onDataChanged);
    _preferenceProvider.addListener(_onDataChanged);
    _walletUpdates?.addListener(_onDataChanged);
    _priceProvider.addListener(_onPriceChanged);
    _priceWaitTimer = Timer(priceWaitLimit, () {
      _priceWaitExpired = true;
      if (!_disposed) notifyListeners();
    });
  }

  /// Clock injected at construction. Callers that bucket by calendar day use this
  /// instead of [DateTime.now], so labels and balances share one anchor.
  DateTime get now {
    final value = _now().toLocal();
    final day = DateTime(value.year, value.month, value.day);
    if (_cacheCalendarDay != day) {
      _cacheCalendarDay = day;
      _cache.clear();
    }
    return value;
  }

  bool get isWalletDataLoading => _walletProvider.walletLoadState != WalletLoadState.loadCompleted;

  /// 시세를 아직 못 받았으면 잠깐 기다리는 중으로 본다.
  /// 오래 오지 않으면(오프라인 등) 기다리지 않고 값 없음으로 보여 준다.
  bool isPriceLoading(FiatCode fiatCode) => priceOf(fiatCode) == null && !_priceWaitExpired;

  /// 처음 받을 때만 로딩이다. 날짜가 바뀌어 다시 받는 동안은 받아 둔 종가를 그대로 보여 준다.
  bool isDailyClosesLoading(FiatCode fiatCode) => _closesOf(fiatCode) == null && _loadingCloses.contains(fiatCode);

  void _onDataChanged() {
    _cache.clear();
    notifyListeners();
  }

  void _onPriceChanged() {
    _failedClosesAtReceivedAt.removeWhere((fiat, failedAt) {
      final receivedAt = _priceProvider.priceReceivedAt(fiat);
      return receivedAt != null && receivedAt != failedAt;
    });
    notifyListeners();
  }

  /// 지갑 목표처럼 이 뷰모델이 듣지 않는 저장값이 바뀌었을 때 다시 그린다.
  void refresh() => _onDataChanged();

  T _cached<T>(String key, T Function() compute) => _cache.putIfAbsent(key, compute) as T;

  BitcoinUnit get unit => _preferenceProvider.currentUnit;
  FiatCode get fiat => _preferenceProvider.selectedFiat;
  bool get isFakeBalance => usesFakeBalance && _preferenceProvider.isFakeBalanceActive;

  /// 가짜 잔액은 홈에만 쓴다. 홈 밖(지갑 목록, 상세, 호들 인사이트 등)에서는 이 사본으로 실제 값을 본다.
  final bool usesFakeBalance;

  HomeWidgetsViewModel withoutFakeBalance() => HomeWidgetsViewModel(
    walletProvider: _walletProvider,
    preferenceProvider: _preferenceProvider,
    priceProvider: _priceProvider,
    targetSatsOf: _targetSatsOf,
    historicalPriceService: _historicalPriceService,
    now: _now,
    walletUpdates: _walletUpdates,
    usesFakeBalance: false,
  );

  List<WalletItemBase> get wallets => _cached('wallets', () {
    final order = _preferenceProvider.walletOrder;
    final rank = {for (var i = 0; i < order.length; i++) order[i]: i};
    final list = [..._walletProvider.walletItemList];
    final original = {for (var i = 0; i < list.length; i++) list[i].id: i};
    list.sort(
      (a, b) => (rank[a.id] ?? order.length + original[a.id]!).compareTo(rank[b.id] ?? order.length + original[b.id]!),
    );
    return list;
  });

  List<WalletItemBase> get hotWallets => wallets.where((wallet) => wallet.hasLocalKey).toList();
  List<WalletItemBase> get watchOnlyWallets => wallets.where((wallet) => !wallet.hasLocalKey).toList();

  /// null이면 전체 지갑. 빈 목록이거나 고른 id가 모두 사라져도 남은 지갑으로 넓히지 않는다.
  List<int> _idsOf(List<int>? walletIds) {
    if (walletIds == null) {
      return [for (final wallet in wallets) wallet.id];
    }
    return [
      for (final id in walletIds)
        if (wallets.any((wallet) => wallet.id == id)) id,
    ];
  }

  int balanceOf(int walletId) =>
      isFakeBalance
          ? _preferenceProvider.getFakeBalance(walletId).round()
          : _walletProvider.getWalletBalance(walletId).total;

  int confirmedBalanceOf(int id) => isFakeBalance ? balanceOf(id) : _walletProvider.getWalletBalance(id).confirmed;

  int totalBalance([List<int>? walletIds]) => _idsOf(walletIds).fold(0, (sum, id) => sum + balanceOf(id));

  int? priceOf(FiatCode fiatCode) => _priceProvider.getBitcoinPriceForFiat(fiatCode);

  int? fiatValueOf(int sats, FiatCode fiatCode) {
    final price = priceOf(fiatCode);
    return price == null ? null : FiatUtil.calculateFiatAmount(sats, price);
  }

  /// 앱을 켜 둔 채 UTC 자정(한국 오전 9시)을 넘기면 새로 마감된 종가를 다시 받는다.
  /// 기기 현지 날짜로 비우는 [_cache]와 경계가 달라서 여기서 UTC 날짜를 따로 비교한다.
  List<double>? _closesOf(FiatCode fiatCode) {
    final closes = _dailyCloses[fiatCode];
    final isWaitingToRetry =
        _failedClosesAtReceivedAt.containsKey(fiatCode) || _closesRetryTimers.containsKey(fiatCode);
    // CoinGecko는 마감된 날의 종가를 다음 날 00:35 UTC 뒤에 준다. 그 전에 받으면 새 종가가 없으므로 날짜 경계를 40분 늦춘다.
    final utcNow = _now().toUtc().subtract(fiatCode.hasExchangeSource ? Duration.zero : const Duration(minutes: 40));
    final utcDay = DateTime.utc(utcNow.year, utcNow.month, utcNow.day);
    // 처음이거나 UTC 날짜가 바뀌었으면 받는다. 실패 뒤에는 기존 재시도 규칙(거래소: 간격 늘림, CoinGecko: 새 시세)을 따른다
    final isStale = closes != null && _closesUtcDay[fiatCode] != utcDay;
    if ((closes == null || isStale) && !isWaitingToRetry && _loadingCloses.add(fiatCode)) {
      unawaited(_loadCloses(fiatCode, utcDay));
    }
    return closes;
  }

  Future<void> _loadCloses(FiatCode fiatCode, DateTime utcDay) async {
    List<double>? closes;
    try {
      closes = await _historicalPriceService.fetchDailyCloses(fiatCode);
    } catch (_) {
      closes = null;
    }
    if (_disposed) return;
    _loadingCloses.remove(fiatCode);
    if (closes != null && closes.isNotEmpty) {
      _dailyCloses[fiatCode] = closes;
      _closesUtcDay[fiatCode] = utcDay;
      _closesRetryDelays.remove(fiatCode);
    } else if (fiatCode.hasExchangeSource) {
      // 실패하면 받아 둔 종가는 그대로 두고 재시도한다
      _scheduleClosesRetry(fiatCode);
    } else {
      _failedClosesAtReceivedAt[fiatCode] = _priceProvider.priceReceivedAt(fiatCode);
    }
    notifyListeners();
  }

  void _scheduleClosesRetry(FiatCode fiatCode) {
    final previous = _closesRetryDelays[fiatCode];
    final delay =
        previous == null
            ? const Duration(minutes: 1)
            : (previous * 2 > _closesRetryMaxDelay ? _closesRetryMaxDelay : previous * 2);
    _closesRetryDelays[fiatCode] = delay;
    _closesRetryTimers[fiatCode] = Timer(delay, () {
      _closesRetryTimers.remove(fiatCode);
      if (!_disposed) notifyListeners();
    });
  }

  /// 최근 [days]일의 시세: 지난 날들은 일별 종가, 마지막은 현재 시세. 시세나 종가가 없으면 null.
  List<int>? dailyPrices(FiatCode fiatCode, {int days = defaultDays}) {
    final closes = _closesOf(fiatCode);
    final price = priceOf(fiatCode);
    if (closes == null || closes.isEmpty || price == null) return null;
    final past = closes.length >= days - 1 ? closes.sublist(closes.length - (days - 1)) : closes;
    return [for (final close in past) close.round(), price];
  }

  /// 어제 종가 대비 현재 시세 변화율. 시세나 과거 종가가 없으면 null.
  double? priceChange24h(FiatCode fiatCode) {
    final closes = _closesOf(fiatCode);
    final price = priceOf(fiatCode);
    if (closes == null || closes.isEmpty || price == null) return null;
    return HomeWidgetMath.changeRate(closes.last, price);
  }

  /// Uses the same invalidation signals as the derived balance series. The
  /// immutable snapshot avoids rereading Realm for every chart animation frame.
  List<TransactionRecord> transactionRecordsOf(int walletId) {
    final today = now;
    return _cached(
      'transactions:$walletId:${today.year}-${today.month}-${today.day}',
      () => List<TransactionRecord>.unmodifiable(_walletProvider.getTransactionRecordList(walletId)),
    );
  }

  List<int> dailyBalances({List<int>? walletIds, int days = defaultDays, DateTime? asOf}) {
    final ids = _idsOf(walletIds);
    final today = (asOf ?? now).toLocal();
    // The day is part of the key so a call after local midnight does not reuse yesterday.
    return _cached('daily:$ids:$days:$isFakeBalance:${today.year}-${today.month}-${today.day}', () {
      if (isFakeBalance) {
        return HomeWidgetMath.fakeTrend(
          end: totalBalance(ids),
          seed: HomeWidgetMath.seed(['trend', ...ids, days]),
          points: days,
        );
      }
      final perWallet = [
        for (final id in ids) HomeWidgetMath.dailyBalances(transactionRecordsOf(id), balanceOf(id), today, days),
      ];
      return [for (var i = 0; i < days; i++) perWallet.fold(0, (sum, balances) => sum + balances[i])];
    });
  }

  static const recentTransactionLimit = 3;

  /// 기간과 상관없이 가장 최근 거래부터 [recentTransactionLimit]개. 아직 확인되지 않은 거래가 먼저 온다.
  List<HomeRecentTransaction> recentTransactions({List<int>? walletIds}) {
    final ids = _idsOf(walletIds);
    final today = now;
    final calendarKey = isFakeBalance ? ':${today.year}-${today.month}-${today.day}' : '';
    return _cached('recent:$ids:$isFakeBalance$calendarKey', () {
      final names = {for (final wallet in wallets) wallet.id: wallet.name};
      if (isFakeBalance) {
        return HomeWidgetMath.fakeRecentTransactions(
          seed: HomeWidgetMath.seed(['recent', ...ids]),
          now: today,
          wallets: [for (final id in ids) (walletId: id, walletName: names[id] ?? '', balance: balanceOf(id))],
        );
      }
      final all = [
        for (final id in ids)
          for (final tx in _walletProvider.getTransactionRecordList(id))
            HomeRecentTransaction(
              walletId: id,
              walletName: names[id] ?? '',
              amount: tx.amount,
              time: tx.timestamp,
              type: tx.transactionType,
              status: TransactionUtil.getStatus(tx),
              txHash: tx.transactionHash,
            ),
      ];
      bool pending(HomeRecentTransaction tx) =>
          tx.status == TransactionStatus.receiving ||
          tx.status == TransactionStatus.sending ||
          tx.status == TransactionStatus.selfsending;
      all.sort((a, b) {
        if (pending(a) != pending(b)) return pending(a) ? -1 : 1;
        return b.time.compareTo(a.time);
      });
      return all.take(recentTransactionLimit).toList();
    });
  }

  /// 지갑별 사본을 구분한 채 상세 화면과 같은 정책으로 분류하고 막대와 합계에서 공유한다.
  List<ActivityEntry> _activityEntries(List<int> ids, DateTime today, int days) {
    return _cached('activityEntries:$ids:$days:${today.year}-${today.month}-${today.day}', () {
      final start = DateTime(today.year, today.month, today.day - days + 1);
      final range = Tuple2(start, today);
      final selected = [
        for (final wallet in wallets)
          if (ids.contains(wallet.id)) (id: wallet.id, name: wallet.name),
      ];
      return ActivityDetailMath.entries(
        wallets: selected,
        records: {
          for (final wallet in selected)
            wallet.id: _walletProvider.getConfirmedTransactionRecordListWithinDateRange([wallet.id], range),
        },
        start: start,
        end: today,
      );
    });
  }

  List<HomeDailyActivity> dailyActivity({List<int>? walletIds, int days = defaultDays}) {
    final ids = _idsOf(walletIds);
    final today = now;
    return _cached('activity:$ids:$days:$isFakeBalance:${today.year}-${today.month}-${today.day}', () {
      final now = today;
      if (isFakeBalance) {
        return HomeWidgetMath.fakeDailyActivity(
          seed: HomeWidgetMath.seed(['activity', now.year, now.month, now.day, ...ids]),
          now: now,
          days: days,
        );
      }
      return HomeWidgetMath.dailyActivity(_activityEntries(ids, today, days), today, days);
    });
  }

  /// 기간 동안의 받기·보내기·정리 횟수와 수량
  HomeActivityTotals activityTotals({List<int>? walletIds, int days = defaultDays}) {
    final ids = _idsOf(walletIds);
    final today = now;
    return _cached('totals:$ids:$days:$isFakeBalance:${today.year}-${today.month}-${today.day}', () {
      final now = today;
      if (isFakeBalance) {
        return HomeWidgetMath.fakeActivityTotals(
          seed: HomeWidgetMath.seed(['totals', now.year, now.month, now.day, ...ids, days]),
          days: dailyActivity(walletIds: walletIds, days: days),
          balance: totalBalance(ids),
        );
      }
      return HomeWidgetMath.activityTotals(_activityEntries(ids, today, days));
    });
  }

  /// 첫 거래일부터 오늘까지의 일수(최소 7일). 가짜 잔액이면 실제 사용 기간이 드러나지 않게 1년으로 본다.
  int daysSinceFirstTransaction({List<int>? walletIds, DateTime? asOf}) {
    if (isFakeBalance) return 365;
    final ids = _idsOf(walletIds);
    final today = (asOf ?? now).toLocal();
    return _cached('first:$ids:${today.year}-${today.month}-${today.day}', () {
      DateTime? first;
      for (final id in ids) {
        for (final tx in transactionRecordsOf(id)) {
          final local = tx.timestamp.toLocal();
          if (first == null || local.isBefore(first)) first = local;
        }
      }
      if (first == null) return defaultDays;
      // UTC date-only difference counts calendar days. Duration.inDays drops a day across a
      // 23h spring-forward, and a UTC timestamp's own year/month/day is not the local date.
      final start = DateTime.utc(first.year, first.month, first.day);
      final end = DateTime.utc(today.year, today.month, today.day);
      final days = end.difference(start).inDays + 1;
      return days < defaultDays ? defaultDays : days;
    });
  }

  /// UTXO 한눈에 보기의 금액 구간 색. 위젯 구간 ≥0.1 / 0.01~0.1 / 0.001~0.01 / <0.001 순
  List<Color> get utxoBucketColors {
    final theme = _preferenceProvider.utxoTierTheme;
    return [UtxoTier.huge, UtxoTier.large, UtxoTier.medium, UtxoTier.small].map(theme.bg).toList();
  }

  /// 지갑의 UTXO 원본 목록(모든 상태). 'UTXO 요약' 상세가 비용·보유 기간·태그를 계산할 때 쓴다.
  /// 가짜 잔액과 무관하게 실제 값이므로, 홈 밖(상세)에서만 쓴다.
  List<UtxoState> utxosOf(int walletId) => _walletProvider.getUtxoList(walletId);

  /// UTXO id별 태그 이름. 태그가 없는 UTXO는 키가 없다.
  Map<String, List<String>> utxoTagNamesOf(int walletId) {
    final result = <String, List<String>>{};
    for (final tag in _walletProvider.getUtxoTags(walletId)) {
      for (final utxoId in tag.utxoIdList) {
        result.putIfAbsent(utxoId, () => []).add(tag.name);
      }
    }
    return result;
  }

  HomeUtxoBuckets utxoBuckets({List<int>? walletIds}) {
    final ids = _idsOf(walletIds);
    return _cached('utxo:$ids:$isFakeBalance', () {
      if (isFakeBalance) {
        return HomeWidgetMath.fakeUtxoBuckets(seed: HomeWidgetMath.seed(['utxo', ...ids]), total: totalBalance(ids));
      }
      return HomeWidgetMath.utxoBuckets([
        for (final id in ids)
          for (final utxo in _walletProvider.getUtxoList(id)) utxo.amount,
      ]);
    });
  }

  HomeSavingsGoal? savingsGoal({List<int>? walletIds}) =>
      HomeSavingsGoal.aggregate(savingsGoalShares(walletIds: walletIds));

  /// 범위 안 지갑마다 잔액과 목표 수량. 지갑 목록 순서이며 목표가 없는 지갑도 포함한다.
  List<HomeGoalShare> savingsGoalShares({List<int>? walletIds}) {
    final ids = _idsOf(walletIds).toSet();
    return [
      for (final wallet in wallets)
        if (ids.contains(wallet.id))
          HomeGoalShare(
            walletId: wallet.id,
            name: wallet.name,
            balance: balanceOf(wallet.id),
            target: _targetSatsOf(wallet.id),
            colorIndex: wallet.walletImportSource == WalletImportSource.coconutVault ? wallet.colorIndex : null,
          ),
    ];
  }

  List<HomeBalanceShare> balanceShares({List<int>? walletIds, required String othersName}) {
    final ids = _idsOf(walletIds).toSet();
    return HomeWidgetMath.balanceShares([
      for (final wallet in wallets)
        if (ids.contains(wallet.id))
          HomeBalanceShare(
            walletId: wallet.id,
            name: wallet.name,
            balance: balanceOf(wallet.id),
            colorIndex: wallet.walletImportSource == WalletImportSource.coconutVault ? wallet.colorIndex : null,
          ),
    ], othersName: othersName);
  }

  DateTime? lastTransactionTime(int walletId) => _cached('last:$walletId', () {
    final transactions = _walletProvider.getTransactionRecordList(walletId);
    if (transactions.isEmpty) return null;
    return transactions.map((tx) => tx.timestamp).reduce((a, b) => a.isAfter(b) ? a : b);
  });

  @override
  void dispose() {
    _disposed = true;
    _priceWaitTimer?.cancel();
    for (final timer in _closesRetryTimers.values) {
      timer.cancel();
    }
    _walletProvider.walletLoadStateNotifier.removeListener(_onDataChanged);
    _walletProvider.walletItemListNotifier.removeListener(_onDataChanged);
    _preferenceProvider.removeListener(_onDataChanged);
    _walletUpdates?.removeListener(_onDataChanged);
    _priceProvider.removeListener(_onPriceChanged);
    super.dispose();
  }
}
