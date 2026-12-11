import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_segment_chips.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart';
import 'package:flutter/material.dart';

/// 기간 선택 칩. 그리는 일은 [HomeSegmentChips]가 하고, 여기서는 기간 목록·키·작은 칸 크기만 정한다.
class BalanceHistoryPeriodChips extends StatelessWidget {
  final HomeWidgetPeriod selected;
  final ValueChanged<HomeWidgetPeriod> onSelected;

  /// 칩 묶음 바탕. 없으면 화면 바탕색.
  final Color? backgroundColor;
  final Color? itemBackgroundColor;

  const BalanceHistoryPeriodChips({
    super.key,
    required this.selected,
    required this.onSelected,
    this.backgroundColor,
    this.itemBackgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    return HomeSegmentChips(
      selected: selected.index,
      items: [
        for (final period in HomeWidgetPeriod.values)
          (key: ValueKey('hodl-insights-period-${period.name}'), label: homePeriodLabel(period)),
      ],
      onSelected: (index) => onSelected(HomeWidgetPeriod.values[index]),
      backgroundColor: backgroundColor,
      itemBackgroundColor: itemBackgroundColor,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      textStyle: CoconutTypography.caption_10,
    );
  }
}
