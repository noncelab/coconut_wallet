import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/providers/view_model/home/goal_plan_view_model.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/home/goal_plan_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final today = DateTime(2026, 6, 15);

  Future<void> prefs([Map<String, Object> values = const {}]) async {
    SharedPreferences.setMockInitialValues(values);
    await SharedPrefsRepository().init();
  }

  String? saved(String key) => SharedPrefsRepository().getString(key);

  test('저장값이 없으면 기본 기간·주기로 시작한다', () async {
    await prefs();
    final plan = GoalPlanViewModel(today: today);
    addTearDown(plan.dispose);
    expect(plan.period, GoalPlanViewModel.defaultPeriod);
    expect(plan.cycle, GoalPlanViewModel.defaultCycle);
    expect(plan.customDate, isNull);
  });

  test('저장된 기간·주기를 읽고, 알 수 없는 값은 기본값으로 돌린다', () async {
    await prefs({SharedPrefKeys.kGoalPlanPeriod: 'oneYear', SharedPrefKeys.kGoalPlanCycle: 'daily'});
    final plan = GoalPlanViewModel(today: today);
    addTearDown(plan.dispose);
    expect(plan.period, GoalPlanPeriod.oneYear);
    expect(plan.cycle, GoalPlanCycle.daily);

    await prefs({SharedPrefKeys.kGoalPlanPeriod: 'bogus', SharedPrefKeys.kGoalPlanCycle: ''});
    final fallback = GoalPlanViewModel(today: today);
    addTearDown(fallback.dispose);
    expect(fallback.period, GoalPlanViewModel.defaultPeriod);
    expect(fallback.cycle, GoalPlanViewModel.defaultCycle);
  });

  test('고른 날짜가 미래면 유지하고 지났으면 기본 기간으로 돌아간다', () async {
    await prefs({
      SharedPrefKeys.kGoalPlanPeriod: 'custom',
      SharedPrefKeys.kGoalPlanCustomDate: DateTime(2026, 9, 1).toIso8601String(),
    });
    final future = GoalPlanViewModel(today: today);
    addTearDown(future.dispose);
    expect(future.period, GoalPlanPeriod.custom);
    expect(future.customDate, DateTime(2026, 9, 1));

    await prefs({
      SharedPrefKeys.kGoalPlanPeriod: 'custom',
      SharedPrefKeys.kGoalPlanCustomDate: DateTime(2026, 6, 15).toIso8601String(),
    });
    final past = GoalPlanViewModel(today: today);
    addTearDown(past.dispose);
    expect(past.period, GoalPlanViewModel.defaultPeriod);
    expect(past.customDate, isNull);
  });

  test('선택은 알리고 저장한다. 같은 값이나 custom 직접 선택은 무시한다', () async {
    await prefs();
    final plan = GoalPlanViewModel(today: today);
    addTearDown(plan.dispose);
    var notified = 0;
    plan.addListener(() => notified++);

    plan.selectPeriod(GoalPlanPeriod.sixMonths);
    plan.selectCycle(GoalPlanCycle.monthly);
    plan.selectPeriod(GoalPlanPeriod.sixMonths);
    plan.selectCycle(GoalPlanCycle.monthly);
    plan.selectPeriod(GoalPlanPeriod.custom);
    expect(notified, 2);
    await pumpEventQueue();
    expect(saved(SharedPrefKeys.kGoalPlanPeriod), 'sixMonths');
    expect(saved(SharedPrefKeys.kGoalPlanCycle), 'monthly');

    plan.selectCustomDate(DateTime(2026, 12, 25, 18));
    await pumpEventQueue();
    expect(plan.period, GoalPlanPeriod.custom);
    expect(plan.customDate, DateTime(2026, 12, 25));
    expect(saved(SharedPrefKeys.kGoalPlanPeriod), 'custom');
    expect(saved(SharedPrefKeys.kGoalPlanCustomDate), DateTime(2026, 12, 25).toIso8601String());
  });

  test('회차 수량은 계획의 기간·주기로 나눠 올림한다', () async {
    await prefs({SharedPrefKeys.kGoalPlanPeriod: 'threeMonths', SharedPrefKeys.kGoalPlanCycle: 'monthly'});
    final plan = GoalPlanViewModel(today: today);
    addTearDown(plan.dispose);
    expect(plan.installments, 3);
    expect(plan.perInstallment(100), 34);
    expect(plan.perInstallment(0), 0);
  });
}
