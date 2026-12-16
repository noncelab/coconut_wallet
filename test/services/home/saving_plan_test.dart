import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/home/goal_plan_math.dart';
import 'package:coconut_wallet/services/home/saving_plan.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final start = DateTime(2026, 1, 31);
  final end = DateTime(2026, 4, 30);
  final plan = SavingPlan(start: start, end: end, initial: 100, target: 401, cycle: GoalPlanCycle.monthly);

  test('월말 일정과 고정 목표일은 화면을 다시 열어도 바뀌지 않는다', () {
    final copy = SavingPlan.fromJson(plan.toJson());
    expect(copy.end, end);
    expect(copy.remainingCount(start), 3);
    expect(copy.per(start, 100), 101);
    expect(copy.remainingCount(DateTime(2026, 2, 28)), 2);
    expect(copy.remainingCount(DateTime(2026, 3, 30)), 2);
    expect(copy.remainingCount(DateTime(2026, 3, 31)), 1);
    expect(copy.per(end, 380), 21);
    expect(copy.per(end, 420), 0);
    expect(copy.remainingCount(DateTime(2026, 5, 1)), 0);
  });

  test('실제 잔액이 달라지면 남은 회당 수량만 갱신한다', () {
    final weekly = SavingPlan(
      start: DateTime(2026, 1, 1),
      end: DateTime(2026, 1, 29),
      initial: 100,
      target: 500,
      cycle: GoalPlanCycle.weekly,
    );
    final mid = DateTime(2026, 1, 15);
    expect(weekly.expected(mid), 300);
    expect(weekly.per(mid, 200), 150);
    expect(weekly.per(mid, 400), 50);
    expect(weekly.expected(mid), 300);
    expect(weekly.expected(DateTime(2025)), 100);
    expect(weekly.expected(DateTime(2027)), 500);
  });

  test('긴 일별 계획에서도 sat 정밀도를 유지한다', () {
    final daily = SavingPlan(
      start: start,
      end: DateTime(2076, 1, 31),
      initial: 0,
      target: 2100000000000000,
      cycle: GoalPlanCycle.daily,
    );
    expect(daily.expected(daily.end), daily.target);
    expect(daily.remainingCount(start), daily.days);
    expect(daily.daysLeft(daily.end), 0);
  });

  test('목표 변경 및 삭제는 해당 지갑 계획만 지우고 같은 목표를 저장하면 유지한다', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = SharedPrefsRepository();
    await prefs.init();
    for (final id in [1, 2]) {
      await prefs.setWalletTargetSats(id, plan.target);
      await prefs.saveWalletPlan(id, plan);
    }
    await prefs.setWalletTargetSats(1, plan.target);
    expect(prefs.walletSavingPlans().length, 2);
    await prefs.setWalletTargetSats(1, 600);
    expect(prefs.walletSavingPlans().keys, [2]);
    await prefs.removeWalletTargetSats(2);
    expect(prefs.walletSavingPlans(), isEmpty);
    expect(prefs.getWalletTargetSats(1), 600);
    expect(SharedPrefKeys.keysToReset, contains(SharedPrefKeys.kWalletSavingPlans));
  });
  test('저장된 계획이 손상되어도 목표 수량은 수정하거나 해제할 수 있다', () async {
    SharedPreferences.setMockInitialValues({SharedPrefKeys.kWalletSavingPlans: '{'});
    final prefs = SharedPrefsRepository();
    await prefs.init();
    expect(prefs.walletSavingPlans(), isEmpty);
    await prefs.setWalletTargetSats(1, 1000);
    expect(prefs.getWalletTargetSats(1), 1000);
    await prefs.removeWalletTargetSats(1);
    expect(prefs.getWalletTargetSats(1), isNull);
  });
}
