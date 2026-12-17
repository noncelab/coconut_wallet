import 'dart:math' as math;

import 'package:coconut_wallet/localization/strings.g.dart';

String goalPlanDeadlineLabel(int days) => switch (days) {
  < 0 => t.hodl_insights.goal_plan_expired,
  0 => t.hodl_insights.goal_plan_due_today,
  _ => t.hodl_insights.goal_plan_days_left(days: days),
};

/// 모으기 계획: 언제까지 채울지
enum GoalPlanPeriod {
  oneMonth(1),
  threeMonths(3),
  sixMonths(6),
  oneYear(12),

  /// 날짜를 직접 고른다. 기간은 고른 날짜로 정한다.
  custom(0);

  final int months;
  const GoalPlanPeriod(this.months);

  String get label => switch (this) {
    GoalPlanPeriod.oneMonth => t.hodl_insights.goal_plan_one_month,
    GoalPlanPeriod.threeMonths => t.hodl_insights.goal_plan_three_months,
    GoalPlanPeriod.sixMonths => t.hodl_insights.goal_plan_six_months,
    GoalPlanPeriod.oneYear => t.hodl_insights.goal_plan_one_year,
    GoalPlanPeriod.custom => t.hodl_insights.goal_plan_custom,
  };
}

/// 모으기 계획: 얼마나 자주 모을지
enum GoalPlanCycle {
  daily,
  weekly,
  monthly;

  String get label => switch (this) {
    GoalPlanCycle.daily => t.hodl_insights.goal_plan_daily,
    GoalPlanCycle.weekly => t.hodl_insights.goal_plan_weekly,
    GoalPlanCycle.monthly => t.hodl_insights.goal_plan_monthly,
  };
}

/// 남은 수량을 기간 안의 모으는 횟수로 나눈다.
abstract final class GoalPlanMath {
  /// 직접 고를 수 있는 가장 먼 날: 오늘부터 50년
  static const maxCustomYears = 50;

  static DateTime dateOnly(DateTime time) => DateTime(time.year, time.month, time.day);

  /// 채울 날. 직접 고르면 그 날, 아니면 오늘부터 [period] 뒤의 같은 날(그 달에 없으면 마지막 날).
  static DateTime deadline(DateTime today, GoalPlanPeriod period, {DateTime? customDate}) {
    if (period == GoalPlanPeriod.custom) return dateOnly(customDate!);
    final month = DateTime(today.year, today.month + period.months);
    final lastDay = DateTime(month.year, month.month + 1, 0).day;
    return DateTime(month.year, month.month, math.min(today.day, lastDay));
  }

  /// 기간 안에 모으는 횟수. 최소 1회
  static int installments(DateTime today, GoalPlanPeriod period, GoalPlanCycle cycle, {DateTime? customDate}) {
    final end = deadline(today, period, customDate: customDate);
    // 날짜만 비교한다. 서머타임 경계의 23시간짜리 하루도 하루로 센다.
    final days =
        DateTime.utc(end.year, end.month, end.day).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
    final count = switch (cycle) {
      GoalPlanCycle.daily => days,
      GoalPlanCycle.weekly => days ~/ 7,
      GoalPlanCycle.monthly => period == GoalPlanPeriod.custom ? _wholeMonths(today, end) : period.months,
    };
    return math.max(1, count);
  }

  /// 오늘부터 [end]까지 다 채운 달 수
  static int _wholeMonths(DateTime today, DateTime end) =>
      (end.year - today.year) * 12 + end.month - today.month - (end.day < today.day ? 1 : 0);

  /// 한 번에 모을 수량(sats). 합이 남은 수량보다 모자라지 않게 올림한다.
  static int perInstallment(int remainingSats, int installments) =>
      remainingSats <= 0 ? 0 : (remainingSats + installments - 1) ~/ installments;
}
