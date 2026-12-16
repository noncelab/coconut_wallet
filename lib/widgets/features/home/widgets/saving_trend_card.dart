import 'dart:math' as math;

import 'package:coconut_design_system/coconut_design_system.dart' show CoconutTypography;
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/view_model/home/goal_amount_view_model.dart';
import 'package:coconut_wallet/services/home/saving_plan.dart';
import 'package:flutter/material.dart';

/// 선택한 계획들이 모두 존재하는 시점부터 동일한 지갑들의 일별 잔액을 비교한다.
class SavingTrendCard extends StatelessWidget {
  final Map<int, SavingPlan> plans;
  final GoalAmountViewModel model;
  const SavingTrendCard({super.key, required this.plans, required this.model});

  @override
  Widget build(BuildContext context) {
    final c = context.coconutColors;
    final copy = t.hodl_insights;
    final today = model.today;
    final start = plans.values.map((p) => p.start).reduce((a, b) => a.isAfter(b) ? a : b);
    final end = plans.values.map((p) => p.end).reduce((a, b) => a.isAfter(b) ? a : b);
    final elapsed = math.max(0, SavingPlan.day(today) - SavingPlan.day(start));
    final duration = math.max(1, math.max(elapsed, SavingPlan.day(end) - SavingPlan.day(start)));
    int expected(DateTime date) => plans.values.fold(0, (sum, p) => sum + p.expected(date));
    final target = expected(today);
    final actual = model.history(plans.keys.toList(), elapsed + 1);
    final diff = actual.last - target;
    final amount = model.text(diff.abs());
    final status =
        diff > 0
            ? copy.goal_plan_ahead(amount: amount)
            : diff < 0
            ? copy.goal_plan_behind(amount: amount)
            : copy.goal_plan_steady;
    final label = CoconutTypography.body3_12.copyWith(color: c.secondaryTextStrong);
    final title = CoconutTypography.body1_16_Bold.copyWith(color: c.primaryText);
    String date(DateTime day) => '${day.year}.${day.month}.${day.day}';
    final points =
        <int>{
            0,
            duration,
            elapsed,
            for (final p in plans.values)
              if (p.end.isAfter(start)) SavingPlan.day(p.end) - SavingPlan.day(start),
          }.toList()
          ..sort();
    final planned = {for (final i in points) i: expected(DateTime(start.year, start.month, start.day + i))};
    return Column(
      key: const Key('saving-trend'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(copy.goal_plan_trend, style: title),
        const SizedBox(height: 8),
        Text(status, style: CoconutTypography.body2_14_Bold.copyWith(color: c.primaryText)),
        const SizedBox(height: 20),
        CustomPaint(
          size: const Size(double.infinity, 136),
          painter: _TrendPainter(
            actual: actual,
            planned: planned,
            duration: duration,
            accent: c.success,
            muted: c.secondaryTextStrong,
            grid: c.border,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          children: [Text(date(start), style: label), Text(date(end.isAfter(today) ? end : today), style: label)],
        ),
        const SizedBox(height: 16),
        Text('${copy.goal_plan_today} · ${date(today)}', style: label),
        for (final row in [
          (copy.goal_plan_planned, target, c.secondaryTextStrong),
          (copy.goal_plan_actual, actual.last, c.success),
        ])
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (int i = 0; i < 3; i++)
                      Container(
                        width: 4,
                        height: 2,
                        margin: EdgeInsets.only(right: row.$1 == copy.goal_plan_planned ? 2 : 0),
                        color: row.$3,
                      ),
                    const SizedBox(width: 8),
                    Text(row.$1, style: label.copyWith(color: row.$3)),
                  ],
                ),
                Text(model.text(row.$2), style: CoconutTypography.body2_14_NumberBold.copyWith(color: c.primaryText)),
              ],
            ),
          ),
      ],
    );
  }
}

class _TrendPainter extends CustomPainter {
  final List<int> actual;
  final Map<int, int> planned;
  final int duration;
  final Color accent, muted, grid;
  _TrendPainter({
    required this.actual,
    required this.planned,
    required this.duration,
    required this.accent,
    required this.muted,
    required this.grid,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final low = math.min(actual.reduce(math.min), planned.values.reduce(math.min));
    final high = math.max(actual.reduce(math.max), planned.values.reduce(math.max));
    Offset pt(int i, int y) => Offset(
      4 + (size.width - 8) * i / duration,
      size.height - 6 - (size.height - 12) * (y - low) / math.max(1, high - low),
    );
    final pen =
        Paint()
          ..color = grid
          ..strokeWidth = 1;
    for (int i = 0; i <= 4; i++) {
      final y = 6 + (size.height - 12) * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), pen);
    }
    final now = pt(actual.length - 1, actual.last);
    canvas.drawLine(Offset(now.dx, 0), Offset(now.dx, size.height), pen);
    pen
      ..color = muted
      ..strokeWidth = 1.5;
    var last = pt(0, planned[0]!);
    for (final entry in planned.entries) {
      final point = pt(entry.key, entry.value);
      final span = (point - last).distance;
      for (double i = 0; i < span; i += 8) {
        canvas.drawLine(
          Offset.lerp(last, point, i / span)!,
          Offset.lerp(last, point, math.min(1, (i + 4) / span))!,
          pen,
        );
      }
      last = point;
    }
    final path = Path()..moveTo(pt(0, actual.first).dx, pt(0, actual.first).dy);
    for (int i = 1; i < actual.length; i++) {
      final point = pt(i, actual[i]);
      path.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(
      path,
      pen
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = accent,
    );
    canvas.drawCircle(now, 4, pen..style = PaintingStyle.fill);
  }

  @override
  bool shouldRepaint(_TrendPainter old) => true;
}
