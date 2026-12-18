import 'dart:math' as math;

import 'package:coconut_wallet/services/home/goal_plan_math.dart';

/// 목표 수량과 별도로, 사용자가 시작을 확정한 날의 기준을 보존한다.
class SavingPlan {
  final DateTime start;
  final DateTime end;
  final int initial;
  final int target;
  final GoalPlanCycle cycle;

  SavingPlan({
    required DateTime start,
    required DateTime end,
    required this.initial,
    required this.target,
    required this.cycle,
  }) : start = GoalPlanMath.dateOnly(start),
       end = GoalPlanMath.dateOnly(end) {
    if (!this.end.isAfter(this.start) ||
        initial < 0 ||
        target <= initial ||
        this.end.year - this.start.year > GoalPlanMath.maxCustomYears + 1) {
      throw ArgumentError('Invalid saving plan');
    }
  }

  static int day(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
  int get days => day(end) - day(start);
  int daysLeft(DateTime today) => day(end) - day(today);

  /// 매주·매월의 입금 여부와 무관하게 목표일까지 일정한 속도로 모을 때의 기준선.
  int expected(DateTime date) {
    final elapsed = (day(date) - day(start)).clamp(0, days);
    final delta = target - initial;
    // 최대 비트코인 수량과 긴 기간의 곱이 int64 범위를 넘지 않게 먼저 나눈다.
    return initial + (delta ~/ days) * elapsed + ((delta % days) * elapsed ~/ days);
  }

  // 시작일부터 센 주기 중 아직 지나지 않은 횟수. 마지막 회차는 목표일에 맞춘다.
  int remainingCount(DateTime today) {
    if (daysLeft(today) < 0) return 0;
    int periods(DateTime date) {
      final elapsed = day(date) - day(start);
      if (elapsed <= 0) return 0;
      if (cycle == GoalPlanCycle.daily) return elapsed;
      if (cycle == GoalPlanCycle.weekly) return elapsed ~/ 7;
      final months = (date.year - start.year) * 12 + date.month - start.month;
      final due = math.min(start.day, DateTime(date.year, date.month + 1, 0).day);
      return months - (date.day < due ? 1 : 0);
    }

    return math.max(1, periods(end) - periods(today));
  }

  int per(DateTime today, int balance) {
    final count = remainingCount(today);
    return count == 0 ? 0 : GoalPlanMath.perInstallment(target - balance, count);
  }

  Map<String, Object> toJson() => {
    'start': start.toIso8601String(),
    'end': end.toIso8601String(),
    'initial': initial,
    'target': target,
    'cycle': cycle.name,
  };

  factory SavingPlan.fromJson(Map<String, dynamic> json) => SavingPlan(
    start: DateTime.parse(json['start'] as String),
    end: DateTime.parse(json['end'] as String),
    initial: json['initial'] as int,
    target: json['target'] as int,
    cycle: GoalPlanCycle.values.byName(json['cycle'] as String),
  );
}
