import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/view_model/home/goal_amount_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/home/goal_plan_math.dart';
import 'package:coconut_wallet/services/home/saving_plan.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Item extends Fake implements WalletItemBase {
  _Item(this.id);

  @override
  final int id;
}

class _Data extends Fake with ChangeNotifier implements HomeWidgetsViewModel {
  _Data(this._shares, {this.history = const {}});

  final Map<int, List<int>> history;

  final List<HomeGoalShare> Function() _shares;

  @override
  List<WalletItemBase> get wallets => [for (final share in _shares()) _Item(share.walletId)];

  @override
  List<HomeGoalShare> savingsGoalShares({List<int>? walletIds}) => [
    for (final share in _shares())
      if (walletIds == null || walletIds.contains(share.walletId)) share,
  ];

  @override
  bool get isWalletDataLoading => false;

  @override
  bool get usesFakeBalance => false;

  @override
  List<int> dailyBalances({List<int>? walletIds, int days = 7, DateTime? asOf}) {
    final shares = savingsGoalShares(walletIds: walletIds);
    return List.generate(
      days,
      (i) => shares.fold<int>(0, (sum, share) => sum + (history[share.walletId]?[i] ?? share.balance)),
    );
  }

  @override
  DateTime get now => DateTime(2026, 6, 15);

  @override
  BitcoinUnit get unit => BitcoinUnit.sats;

  @override
  FiatCode get fiat => FiatCode.KRW;

  @override
  int? fiatValueOf(int sats, FiatCode fiatCode) => sats * 2;
}

class _Source extends Fake with ChangeNotifier implements HodlInsightsViewModel {
  _Source(this.goalShares);

  @override
  List<HomeGoalShare> goalShares;

  late final _data = _Data(() => goalShares);

  @override
  HomeWidgetsViewModel get data => _data;

  void change(List<HomeGoalShare> shares) {
    goalShares = shares;
    notifyListeners();
  }
}

HomeGoalShare _share(int id, int balance, int? target) =>
    HomeGoalShare(walletId: id, name: 'w$id', balance: balance, target: target);

void main() {
  final models = <GoalAmountViewModel>[];

  Future<void> prefs(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues({
      SharedPrefKeys.kGoalPlanPeriod: 'oneMonth',
      SharedPrefKeys.kGoalPlanCycle: 'monthly',
      ...values,
    });
    await SharedPrefsRepository().init();
  }

  GoalAmountViewModel create(_Source source) {
    final model = GoalAmountViewModel(source);
    models.add(model);
    return model;
  }

  tearDown(() {
    for (final model in models) {
      model.dispose();
    }
    models.clear();
  });

  group('모으기 추이와 인사이트 요약', () {
    DateTime day(int d) => DateTime(2026, 6, d);
    SavingPlan saving(int start, int end, int target) =>
        SavingPlan(start: day(start), end: day(end), initial: 0, target: target, cycle: GoalPlanCycle.daily);

    Future<HodlInsightsViewModel> source(
      List<HomeGoalShare> shares,
      Map<int, SavingPlan> plans, {
      Map<int, List<int>> history = const {},
    }) async {
      await prefs({});
      final repo = SharedPrefsRepository();
      for (final entry in plans.entries) {
        await repo.updateWalletTarget(entry.key, entry.value.target);
        await repo.saveWalletPlan(entry.key, entry.value);
      }
      final insights = HodlInsightsViewModel(_Data(() => shares, history: history));
      addTearDown(insights.dispose);
      return insights;
    }

    test('목표일에 한 지갑의 초과분이 다른 지갑의 부족분을 상쇄하지 않는다', () async {
      final insights = await source(
        [_share(1, 200, 100), _share(2, 0, 100)],
        {1: saving(5, 15, 100), 2: saving(5, 15, 100)},
      );
      final model = GoalAmountViewModel(insights);
      addTearDown(model.dispose);
      final trend = model.savingTrend!;
      expect(trend.actual.last, 100);
      expect(trend.expectedToday, 200);
      expect(trend.difference, -100);
      expect(trend.status, SavingTrendStatus.behind);
      model.toggleWallet(2);
      expect(model.savingTrend!.status, SavingTrendStatus.steady);
    });

    test('매일 지갑별 목표까지만 합산하고 초과 달성 후 출금도 반영한다', () async {
      final insights = await source(
        [_share(1, 80, 100), _share(2, 60, 200)],
        {1: saving(12, 16, 100), 2: saving(12, 16, 200)},
        history: {
          1: [0, 120, 180, 80],
          2: [0, 20, 40, 60],
        },
      );
      final model = GoalAmountViewModel(insights);
      addTearDown(model.dispose);
      expect(model.savingTrend!.actual, [0, 120, 140, 140]);
      model.toggleWallet(2);
      expect(model.savingTrend!.actual, [0, 100, 100, 80]);
      expect(model.savingTrend!.status, SavingTrendStatus.ahead);
    });

    for (final (delta, status) in [
      (10, SavingTrendStatus.ahead),
      (-10, SavingTrendStatus.behind),
      (0, SavingTrendStatus.steady),
    ]) {
      test('시작일과 마감일이 다른 계획을 같은 기간으로 비교한다: ${status.name}', () async {
        final insights = await source(
          [_share(1, 100 + delta, 200), _share(2, 150, 300), _share(3, 999, 1000)],
          {1: saving(5, 25, 200), 2: saving(10, 20, 300)},
        );
        final model = GoalAmountViewModel(insights);
        addTearDown(model.dispose);
        final trend = model.savingTrend!;
        expect(insights.goalPlanSummary, isNull);
        expect(trend.dates, {0: day(10), 10: day(20), 15: day(25)});
        expect(trend.deadlines, {10, 15});
        expect(trend.duration, 15);
        expect(trend.planned, {0: 50, 5: 250, 10: 450, 15: 500});
        expect(trend.expectedToday, 250);
        expect(trend.actual.length, 6);
        expect(trend.difference, delta);
        expect(trend.status, status);
        model.toggleWallet(2);
        expect(model.savingTrend!.expectedToday, 100);
        expect(model.savingTrend!.actual.last, 100 + delta);
        expect(model.savingTrend!.dates[0], day(5));
        model.toggleWallet(1);
        expect(model.savingTrend, isNull);
      });
    }

    for (final (end, balance, status, per) in [
      (20, 51, GoalPlanStatus.active, 10),
      (15, 51, GoalPlanStatus.active, 49),
      (14, 51, GoalPlanStatus.expired, 0),
      (14, 100, GoalPlanStatus.reached, 0),
    ]) {
      test('목표 카드 상태 ${status.name}, 남은 일수 ${end - 15}', () async {
        final insights = await source([_share(1, balance, 100), _share(2, 0, 200)], {1: saving(1, end, 100)});
        final summary = insights.goalPlanSummary!;
        expect(summary.status, status);
        expect(summary.daysLeft, end - 15);
        expect(summary.perInstallment, per);
        expect(summary.walletName, 'w1');
        expect(summary.cycle, GoalPlanCycle.daily);
      });
    }
  });

  group('집계', () {
    test('목표 미달 시에만 표시를 99.9%로 제한한다', () {
      String percent(int sats) => HomeSavingsGoal(balance: sats, target: 100000000).percentText;
      expect(percent(66666667), '66.7%');
      expect(percent(99990000), '99.9%');
      expect(percent(99999999), '99.9%');
      expect(percent(100000000), '100.0%');
      expect(percent(150000000), '150.0%');
    });

    test('목표가 있는 지갑만 모아 합산 목표를 만든다', () async {
      await prefs({});
      final model = create(_Source([_share(1, 100, 1000), _share(2, 50, 3000), _share(3, 10, null)]));
      expect(model.targeted.map((s) => s.walletId), [1, 2]);
      expect(model.multiple, isTrue);
      expect(model.goal!.balance, 150);
      expect(model.goal!.target, 4000);
    });

    test('목표 지갑이 하나면 실제 잔액과 초과 달성률을 표시하고 막대만 100%로 제한한다', () async {
      await prefs({});
      final model = create(_Source([_share(1, 150000000, 100000000), _share(2, 100, null)]));
      expect(model.multiple, isFalse);
      expect(model.goal!.balance, 150000000);
      expect(model.goal!.percentText, '150.0%');
      expect(model.goal!.progress, 1);
    });

    test('초과 달성분은 다른 지갑의 부족분을 줄이지 않는다', () async {
      await prefs({});
      final model = create(_Source([_share(1, 10000000, 5000000), _share(2, 20000000, 100000000)]));
      final goal = model.goal!;
      expect(goal.balance, 25000000);
      expect(goal.target - goal.balance, 80000000);
      expect(goal.percentText, '23.8%');
      expect(model.included.first.goal!.ratio, 2);
      model.toggleWallet(2);
      expect(model.goal!.percentText, '200.0%');
      expect(model.goal!.balance, 10000000);
      model.toggleWallet(2);
      expect(model.goal!.balance, 25000000);
    });

    test('목표가 없으면 합산 목표도 알림 수량도 없다', () async {
      await prefs({});
      final model = create(_Source([_share(1, 100, null)]));
      expect(model.goal, isNull);
      expect(model.multiple, isFalse);
    });

    test('선택한 유일한 지갑의 목표를 삭제하면 남은 칩과 합산 대상이 모두 선택된다', () async {
      await prefs({});
      final source = _Source([_share(1, 10, 100), _share(2, 20, 200), _share(3, 30, 300)]);
      final model = create(source);
      model.toggleWallet(2);
      model.toggleWallet(3);
      source.change([_share(1, 10, null), _share(2, 20, 200), _share(3, 30, 300)]);

      expect(model.excluded, isEmpty);
      expect(model.included.map((s) => s.walletId), [2, 3]);
      expect(model.goal!.target, 500);
      expect(model.toggleWallet(2), isTrue);
      expect(model.excluded, {2});
      expect(model.goal!.target, 300);
      expect(model.toggleWallet(3), isFalse);
    });

    test('목표 편집 후 유효한 제외 상태만 유지하고 삭제한 목표의 제외 기록은 지운다', () async {
      await prefs({});
      final source = _Source([_share(1, 10, 100), _share(2, 20, 200), _share(3, 30, 300)]);
      final model = create(source);
      model.toggleWallet(2);
      model.toggleWallet(3);
      source.change([_share(1, 10, 150), _share(2, 20, 200), _share(3, 30, null)]);
      expect(model.excluded, {2});
      expect(model.goal!.target, 150);
      source.change([_share(1, 10, 150), _share(2, 20, 200), _share(3, 30, 300)]);
      expect(model.included.map((s) => s.walletId), [1, 3]);
    });

    test('칩으로 뺀 지갑은 합산에서 빠지고 마지막 남은 지갑은 뺄 수 없다', () async {
      await prefs({});
      final model = create(_Source([_share(1, 100, 1000), _share(2, 50, 3000)]));
      var notified = 0;
      model.addListener(() => notified++);

      model.toggleWallet(2);
      expect(model.excluded, {2});
      expect(model.goal!.target, 1000);
      model.toggleWallet(1); // 마지막 남은 지갑
      expect(model.excluded, {2});
      expect(notified, 1);

      model.toggleWallet(2);
      expect(model.excluded, isEmpty);
      expect(model.goal!.target, 4000);
      expect(notified, 2);
    });
  });
}
