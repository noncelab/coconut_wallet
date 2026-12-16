import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_segment_chips.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:flutter/material.dart';

/// 기간 선택 칩. 그리는 일은 [HomeSegmentChips]가 하고, 여기서는 기간 목록·키·작은 칸 크기만 정한다.
class BalanceHistoryPeriodChips extends StatelessWidget {
  final String keyPrefix;
  final HomeWidgetPeriod selected;
  final ValueChanged<HomeWidgetPeriod> onSelected;

  /// 칩 묶음 바탕. 없으면 화면 바탕색.
  final Color? backgroundColor;
  final Color? itemBackgroundColor;
  final TextStyle? textStyle;

  const BalanceHistoryPeriodChips({
    super.key,
    this.keyPrefix = 'hodl-insights',
    required this.selected,
    required this.onSelected,
    this.backgroundColor,
    this.itemBackgroundColor,
    this.textStyle,
  });

  @override
  Widget build(BuildContext context) {
    return HomeSegmentChips(
      selected: selected.index,
      items: [
        for (final period in HomeWidgetPeriod.values)
          (key: ValueKey('$keyPrefix-period-${period.name}'), label: homePeriodLabel(period)),
      ],
      onSelected: (index) => onSelected(HomeWidgetPeriod.values[index]),
      backgroundColor: backgroundColor,
      itemBackgroundColor: itemBackgroundColor,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      textStyle: textStyle ?? CoconutTypography.caption_10,
    );
  }
}

/// 상세 화면에서 모든 카드에 적용되는 기간.
class InsightPeriodFilter extends StatelessWidget {
  final HomeWidgetPeriod selected;
  final ValueChanged<HomeWidgetPeriod> onSelected;
  final String keyPrefix;

  const InsightPeriodFilter({
    super.key,
    required this.selected,
    required this.onSelected,
    this.keyPrefix = 'hodl-insights',
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Align(
      alignment: Alignment.centerRight,
      child: SingleChildScrollView(
        key: ValueKey('$keyPrefix-periods-scroll'),
        scrollDirection: Axis.horizontal,
        child: BalanceHistoryPeriodChips(
          keyPrefix: keyPrefix,
          selected: selected,
          onSelected: onSelected,
          backgroundColor: context.coconutColors.homeSurface,
          textStyle: CoconutTypography.body3_12,
        ),
      ),
    ),
  );
}
