import 'dart:math' as math;

import 'package:coconut_wallet/enums/fiat_enums.dart' show BitcoinUnit;
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/services/home/home_widget_math.dart';
import 'package:coconut_wallet/services/home/wallet_balance_detail_math.dart';
import 'package:flutter/foundation.dart';

/// 한 번 그릴 때 쓰는 계산 결과 묶음
class BalanceByWalletState {
  final int days;
  final List<DateTime> dates;

  /// 범위 안의 지갑별 입력(삭제된 지갑은 없다)
  final List<WalletBalanceInput> wallets;

  /// 칩에서 뺀 지갑. 없는 지갑·전부 제외된 상태를 바로잡은 값
  final Set<int> excluded;
  final WalletBalanceBreakdown breakdown;

  /// 차트에서 길게 누른 날. 기간을 벗어나면 null
  final int? focused;

  const BalanceByWalletState({
    required this.days,
    required this.dates,
    required this.wallets,
    required this.excluded,
    required this.breakdown,
    required this.focused,
  });
}

/// '지갑별 잔액' 상세의 상태·집계. 기간·정렬·제외한 지갑·차트에서 누른 날을 갖고,
/// 지갑마다 거래 이력으로 일별 잔액을 만들어 [WalletBalanceDetailMath]로 묶는다.
class BalanceByWalletViewModel extends ChangeNotifier {
  final HodlInsightsViewModel _insights;
  HomeWidgetPeriod _period;
  WalletBalanceSort _sort = WalletBalanceSort.balance;

  /// 칩을 눌러 뺀 지갑. 이 화면에 있는 동안만 유지한다.
  Set<int> _excluded = {};

  /// 차트를 길게 누른 날(기간 안 몇 번째 날). 누르고 있는 동안만 있다.
  int? _focused;

  BalanceByWalletViewModel({required HodlInsightsViewModel insights, HomeWidgetPeriod period = HomeWidgetPeriod.month})
    : _insights = insights,
      _period = period {
    _insights.addListener(notifyListeners);
  }

  HomeWidgetPeriod get period => _period;
  WalletBalanceSort get sort => _sort;

  /// 이 화면이 쓰는 표시 단위
  BitcoinUnit get unit => _insights.data.unit;

  String number(int sats) => unit.displayBitcoinAmount(sats);
  String text(int sats) => unit.displayBitcoinAmount(sats, withUnit: true);

  void selectPeriod(HomeWidgetPeriod period) {
    _period = period;
    _focused = null;
    notifyListeners();
  }

  void selectSort(WalletBalanceSort sort) {
    _sort = sort;
    notifyListeners();
  }

  void focus(int? index) {
    _focused = index;
    notifyListeners();
  }

  /// 지갑 칩을 눌러 합산에서 빼거나 다시 넣는다. 마지막 하나는 뺄 수 없다.
  bool toggleWallet(int walletId) {
    final wallets = _inputs(_days);
    final next = WalletBalanceDetailMath.toggleExcluded(_excluded, walletId, [for (final w in wallets) w.walletId]);
    if (next.contains(walletId) == _excluded.contains(walletId)) return false;
    _excluded = next;
    _focused = null;
    notifyListeners();
    return true;
  }

  int get _days =>
      _period == HomeWidgetPeriod.all
          ? math.max(2, _insights.data.daysSinceFirstTransaction(walletIds: _insights.walletIds))
          : _period.days;

  List<WalletBalanceInput> _inputs(int days) {
    final data = _insights.data;
    final scope = _insights.walletIds;
    return [
      for (final wallet in data.wallets)
        if (scope == null || scope.contains(wallet.id))
          () {
            final isVault = wallet.walletImportSource == WalletImportSource.coconutVault;
            DateTime? first;
            for (final tx in data.transactionRecordsOf(wallet.id)) {
              if (first == null || tx.timestamp.isBefore(first)) first = tx.timestamp;
            }
            return WalletBalanceInput(
              walletId: wallet.id,
              name: wallet.name,
              balances: data.dailyBalances(walletIds: [wallet.id], days: days),
              firstTransactionAt: first,
              tags: WalletBalanceDetailMath.tagsOf(
                hasLocalKey: wallet.hasLocalKey,
                isVault: isVault,
                isMultisig: wallet.walletType == WalletType.multiSignature,
              ),
              colorIndex: isVault ? wallet.colorIndex : null,
            );
          }(),
    ];
  }

  /// 지금 상태로 계산한 결과. 그릴 때마다 한 번 부른다.
  BalanceByWalletState compute() {
    final days = _days;
    final dates = HomeWidgetMath.lastDays(_insights.data.now, days);
    final wallets = _inputs(days);
    final existing = {for (final wallet in wallets) wallet.walletId};
    // 삭제된 지갑·전부 제외된 상태를 바로잡아 칩·안내·집계가 같은 지갑을 가리키게 한다.
    final excluded = WalletBalanceDetailMath.normalizeExcluded(_excluded, existing);
    final breakdown = WalletBalanceDetailMath.compose(wallets: wallets, excluded: excluded, days: dates, sort: _sort);
    final focused = _focused != null && _focused! < dates.length ? _focused : null;
    return BalanceByWalletState(
      days: days,
      dates: dates,
      wallets: wallets,
      excluded: excluded,
      breakdown: breakdown,
      focused: focused,
    );
  }

  @override
  void dispose() {
    _insights.removeListener(notifyListeners);
    super.dispose();
  }
}
