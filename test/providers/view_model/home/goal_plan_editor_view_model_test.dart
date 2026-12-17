import 'package:coconut_wallet/providers/view_model/home/goal_plan_editor_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/goal_plan_view_model.dart';
import 'package:coconut_wallet/services/home/goal_plan_math.dart';
import 'package:coconut_wallet/services/home/saving_plan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final today = DateTime(2026, 1, 31, 12);
  late GoalPlanViewModel defaults;
  setUp(() {
    defaults = GoalPlanViewModel(today: today);
    addTearDown(defaults.dispose);
  });

  GoalPlanEditorViewModel editor([SavingPlan? current]) {
    final model = GoalPlanEditorViewModel(
      today: today,
      balance: 100,
      target: 401,
      defaults: defaults,
      current: current,
    );
    addTearDown(model.dispose);
    return model;
  }

  SavingPlan existing(DateTime end) =>
      SavingPlan(start: DateTime(2025, 12, 1), end: end, initial: 20, target: 401, cycle: GoalPlanCycle.monthly);

  test('기간과 주기 변경은 초안만 갱신하고 저장할 계획과 동일한 수량을 표시한다', () {
    final draft = editor();
    var updates = 0;
    draft.addListener(() => updates++);
    draft.selectPeriod(GoalPlanPeriod.oneMonth);
    expect(draft.deadline, DateTime(2026, 2, 28));
    expect(draft.remaining, 301);
    expect(draft.installments, 4);
    expect(draft.perInstallment, 76);
    draft.selectCycle(GoalPlanCycle.daily);
    expect(draft.installments, 28);
    expect(draft.perInstallment, 11);
    expect(draft.result.plan.per(today, 100), draft.perInstallment);
    expect(draft.result.period, GoalPlanPeriod.oneMonth);
    expect(updates, 2);
    expect(defaults.period, GoalPlanPeriod.threeMonths);
    expect(defaults.cycle, GoalPlanCycle.weekly);
  });

  test('다시 시작할 때 기존 마감일과 주기를 유지하고 오늘 잔액을 기준으로 계산한다', () {
    final original = existing(DateTime(2026, 3, 31));
    final draft = editor(original);
    expect(draft.period, GoalPlanPeriod.custom);
    expect(draft.deadline, original.end);
    expect(draft.cycle, original.cycle);
    expect(draft.result.plan.start, DateTime(2026, 1, 31));
    expect(draft.result.plan.initial, 100);
    expect(draft.installments, 2);
    draft.selectCustomDate(DateTime(2026, 4, 15));
    draft.selectPeriod(GoalPlanPeriod.oneMonth);
    expect(draft.pickerInitialDate, DateTime(2026, 4, 15));
    expect(original.end, DateTime(2026, 3, 31));
    expect(defaults.customDate, isNull);
  });

  test('목표일이 오늘이거나 지났으면 기본 기간을 사용하고 지난 날짜를 선택할 수 없다', () {
    for (final day in [30, 31]) {
      final draft = editor(existing(DateTime(2026, 1, day)));
      expect(draft.period, GoalPlanViewModel.defaultPeriod);
      draft.selectCustomDate(today);
      expect(draft.deadline, DateTime(2026, 4, 30));
      draft.selectCustomDate(DateTime(2026, 2, 1));
      expect(draft.result.period, GoalPlanPeriod.custom);
      expect(draft.installments, 1);
      expect(draft.perInstallment, 301);
    }
  });
}
