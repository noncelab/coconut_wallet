import 'dart:math' as math;

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/providers/view_model/home/goal_plan_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:flutter/foundation.dart';
import 'package:coconut_wallet/services/home/saving_plan.dart';

enum SavingTrendStatus { ahead, behind, steady }

typedef SavingTrend =
    ({
      DateTime today,
      int duration,
      Set<int> deadlines,
      Map<int, DateTime> dates,
      Map<int, int> planned,
      List<int> actual,
      int expectedToday,
      int difference,
      SavingTrendStatus status,
    });

/// 목표 수량 화면의 상태·집계. 칩으로 뺀 지갑, 목표 합계와 모으기 계획을 맡는다.
/// 화면은 이 모델을 구독해 그리고 이동·시트만 맡는다.
class GoalAmountViewModel extends ChangeNotifier {
  final HodlInsightsViewModel _source;
  final GoalPlanViewModel plan;
  final bool _ownsPlan;
  bool _disposed = false;

  /// 칩을 눌러 합산에서 뺀 지갑. 이 모델이 살아 있는 동안만 유지한다.
  final Set<int> _excluded = {};

  GoalAmountViewModel(this._source, {GoalPlanViewModel? plan})
    : plan = plan ?? GoalPlanViewModel(today: _source.data.now),
      _ownsPlan = plan == null {
    _source.addListener(_onSourceChanged);
    this.plan.addListener(_onPlanChanged);
  }

  Set<int> get excluded => Set.unmodifiable(_excluded);

  /// 목표를 정한 지갑들
  List<HomeGoalShare> get targeted => [
    for (final share in _source.goalShares)
      if (share.hasTarget) share,
  ];

  /// 목표가 여러 지갑에 걸쳐 있을 때만 그 지갑들을 칩과 지갑별 목표로 나눠 보여 준다.
  bool get multiple => targeted.length > 1;

  /// 합산에 넣는 지갑. 목표를 고치다 남은 지갑이 모두 꺼진 상태가 되면 다시 모두 넣는다.
  List<HomeGoalShare> get included {
    final all = targeted;
    final kept = [
      for (final share in all)
        if (all.length <= 1 || !_excluded.contains(share.walletId)) share,
    ];
    return kept.isEmpty ? all : kept;
  }

  /// 합산한 목표. 목표를 정한 지갑이 없으면 null
  HomeSavingsGoal? get goal {
    final shares = included;
    if (shares.isEmpty) return null;
    return HomeSavingsGoal(
      balance: shares.fold(0, (sum, share) => sum + share.balance),
      target: shares.fold(0, (sum, share) => sum + share.target!),
    );
  }

  Map<int, SavingPlan> get plans {
    final saved = _source.savingPlans;
    return {
      for (final share in included)
        if (saved[share.walletId] case final p?) share.walletId: p,
    };
  }

  Future<void> savePlan(int id, SavingPlan? value) => _source.savePlan(id, value);

  /// 가장 늦게 시작한 계획부터 같은 지갑 집합의 실제 잔액과 계획을 비교한다.
  SavingTrend? get savingTrend {
    final selected = plans;
    if (selected.isEmpty) return null;
    final now = today;
    final start = selected.values.map((p) => p.start).reduce((a, b) => a.isAfter(b) ? a : b);
    final startDay = SavingPlan.day(start);
    final elapsed = math.max(0, SavingPlan.day(now) - startDay);
    final deadlines = {
      for (final p in selected.values)
        if (!p.end.isBefore(start)) SavingPlan.day(p.end) - startDay,
    };
    final duration = deadlines.fold(math.max(1, elapsed), math.max);
    DateTime date(int offset) => DateTime(start.year, start.month, start.day + offset);
    int expected(DateTime day) => selected.values.fold(0, (sum, p) => sum + p.expected(day));
    final points = {0, duration, elapsed, ...deadlines}.toList()..sort();
    final actual = _source.data.dailyBalances(walletIds: selected.keys.toList(), days: elapsed + 1, asOf: now);
    final target = expected(now);
    final diff = actual.last - target;
    return (
      today: now,
      duration: duration,
      deadlines: deadlines,
      dates: {
        for (final i in points)
          if (i == 0 || i == duration || deadlines.contains(i)) i: date(i),
      },
      planned: {for (final i in points) i: expected(date(i))},
      actual: actual,
      expectedToday: target,
      difference: diff,
      status:
          diff > 0
              ? SavingTrendStatus.ahead
              : diff < 0
              ? SavingTrendStatus.behind
              : SavingTrendStatus.steady,
    );
  }

  DateTime get today => _source.data.now;

  /// 칩을 눌러 지갑을 빼거나 다시 넣는다. 마지막 남은 지갑은 뺄 수 없다.
  void toggleWallet(int walletId) {
    if (!_excluded.remove(walletId)) {
      final included = targeted.where((share) => !_excluded.contains(share.walletId)).length;
      if (included <= 1) return;
      _excluded.add(walletId);
    }
    notifyListeners();
  }

  String number(int sats) => _source.data.unit.displayBitcoinAmount(sats);
  String text(int sats) => _source.data.unit.displayBitcoinAmount(sats, withUnit: true);

  /// 법정화폐 환산값. 시세가 없으면 null
  int? fiatValue(int sats) => _source.data.fiatValueOf(sats, _source.data.fiat);

  FiatCode get fiat => _source.data.fiat;

  /// 잔액·목표가 바뀌면 화면을 다시 그린다.
  void _onSourceChanged() {
    if (_disposed) return;
    notifyListeners();
  }

  /// 모으기 계획을 바꾸면 화면을 다시 그린다.
  void _onPlanChanged() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _source.removeListener(_onSourceChanged);
    plan.removeListener(_onPlanChanged);
    if (_ownsPlan) plan.dispose();
    super.dispose();
  }
}
