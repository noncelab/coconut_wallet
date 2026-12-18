import 'package:coconut_design_system/coconut_design_system.dart' show CoconutSegmentedControl, CoconutTypography;
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:flutter/material.dart';

/// 선택 칩 묶음. 디자인 시스템의 [CoconutSegmentedControl]을 내용 크기·작은 칸 모양으로 감싼 얇은 어댑터다.
/// 기간 칩([BalanceHistoryPeriodChips]) 외의 화면 칩(정렬·수수료 단계·거래 활동 기간)이 쓴다.
/// 칸 크기·글자는 [padding]·[textStyle]로 정한다. 기본은 가로 12·세로 4, body3_12.
class HomeSegmentChips extends StatelessWidget {
  final int selected;
  final List<({Key key, String label})> items;
  final ValueChanged<int> onSelected;

  /// 묶음 바탕. 없으면 화면 바탕색.
  final Color? backgroundColor;

  /// 선택되지 않은 칸의 바탕. 없으면 칠하지 않는다.
  final Color? itemBackgroundColor;

  /// 칸 안쪽 여백. 없으면 가로 12·세로 4.
  final EdgeInsets padding;

  /// 칸 글자. 없으면 body3_12. 색은 선택 여부에 따라 덮어쓴다.
  final TextStyle? textStyle;

  const HomeSegmentChips({
    super.key,
    required this.selected,
    required this.items,
    required this.onSelected,
    this.backgroundColor,
    this.itemBackgroundColor,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    this.textStyle,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    // 기존 칩의 Text 가 주변 기본 글자 스타일(자간 등)을 이어받던 것과 같게, 디자인 시스템이 덮는 기본 스타일에 합친다.
    final style = DefaultTextStyle.of(context).style.merge(textStyle ?? CoconutTypography.body3_12);
    return CoconutSegmentedControl(
      shrinkWrap: true,
      segmentInset: 0,
      containerPadding: const EdgeInsets.all(4),
      containerBorderRadius: 10,
      labelBorderRadius: 8,
      labelPadding: padding,
      segmentedControlContainerColor: backgroundColor ?? colors.homeBackground,
      selectedColor: colors.primaryText,
      selectedTextColor: colors.background,
      unselectedTextColor: colors.tertiaryText,
      unselectedColor: itemBackgroundColor ?? Colors.transparent,
      applyUnselectedColorWhenAnimated: itemBackgroundColor != null,
      selectedTextStyle: style,
      unselectedTextStyle: style,
      animationDuration: const Duration(milliseconds: 180),
      animationCurve: Curves.easeOutCubic,
      segmentKeys: [for (final item in items) item.key],
      isSelected: [for (var i = 0; i < items.length; i++) i == selected],
      onPressed: onSelected,
      children: [for (final item in items) Text(item.label)],
    );
  }
}
