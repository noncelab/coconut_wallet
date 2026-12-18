import 'package:coconut_wallet/providers/view_model/home/goal_plan_view_model.dart';
import 'package:coconut_wallet/services/home/goal_plan_math.dart';
import 'package:coconut_wallet/services/home/saving_plan.dart';
import 'package:flutter/foundation.dart';

/// 편집 시트 한 번의 초안. 시작을 확정하기 전에는 기존 계획과 저장된 기본값을 변경하지 않는다.
class GoalPlanEditorViewModel extends ChangeNotifier {
  final DateTime today;
  final int balance;
  final int target;
  late GoalPlanPeriod _period;
  GoalPlanCycle _cycle;
  DateTime? _customDate;
  late SavingPlan _plan;

  GoalPlanEditorViewModel({
    required DateTime today,
    required this.balance,
    required this.target,
    required GoalPlanViewModel defaults,
    SavingPlan? current,
  }) : today = GoalPlanMath.dateOnly(today),
       _cycle = current?.cycle ?? defaults.cycle {
    final previous = current?.end ?? defaults.customDate;
    if (previous != null && GoalPlanMath.dateOnly(previous).isAfter(this.today)) {
      _customDate = GoalPlanMath.dateOnly(previous);
    }
    _period = current == null ? defaults.period : GoalPlanPeriod.custom;
    if (_period == GoalPlanPeriod.custom && _customDate == null) _period = GoalPlanViewModel.defaultPeriod;
    _plan = _buildPlan();
  }

  GoalPlanPeriod get period => _period;
  GoalPlanCycle get cycle => _cycle;
  DateTime get deadline => _plan.end;
  DateTime get pickerInitialDate => _customDate ?? deadline;
  int get remaining => target - balance;
  int get installments => _plan.remainingCount(today);
  int get perInstallment => _plan.per(today, balance);
  ({SavingPlan plan, GoalPlanPeriod period}) get result => (plan: _plan, period: _period);

  SavingPlan _buildPlan() => SavingPlan(
    start: today,
    end: GoalPlanMath.deadline(today, _period, customDate: _customDate),
    initial: balance,
    target: target,
    cycle: _cycle,
  );

  void _refresh() {
    _plan = _buildPlan();
    notifyListeners();
  }

  void selectPeriod(GoalPlanPeriod period) {
    if (period == GoalPlanPeriod.custom || period == _period) return;
    _period = period;
    _refresh();
  }

  void selectCustomDate(DateTime date) {
    final day = GoalPlanMath.dateOnly(date);
    if (!day.isAfter(today)) return;
    _period = GoalPlanPeriod.custom;
    _customDate = day;
    _refresh();
  }

  void selectCycle(GoalPlanCycle cycle) {
    if (_cycle == cycle) return;
    _cycle = cycle;
    _refresh();
  }
}
