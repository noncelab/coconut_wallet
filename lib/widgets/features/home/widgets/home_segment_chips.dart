import 'package:coconut_design_system/coconut_design_system.dart' show CoconutTypography;
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 선택 칩 묶음의 단일 구현(묶음 막대 + 선택 칸 슬라이드). 기간 칩([BalanceHistoryPeriodChips])도 이 위젯으로 그린다.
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
    final style = textStyle ?? CoconutTypography.body3_12;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: backgroundColor ?? colors.homeBackground,
        borderRadius: BorderRadius.circular(10),
      ),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: selected.toDouble()),
        duration:
            MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        builder:
            (context, position, child) => _SegmentChipBackground(
              position: position,
              selectedColor: colors.primaryText,
              itemColor: itemBackgroundColor,
              child: child!,
            ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++)
              GestureDetector(
                key: items[i].key,
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelected(i),
                child: Padding(
                  padding: padding,
                  child: Text(
                    items[i].label,
                    style: style.copyWith(color: i == selected ? colors.background : colors.tertiaryText),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SegmentChipBackground extends SingleChildRenderObjectWidget {
  final double position;
  final Color selectedColor;
  final Color? itemColor;

  const _SegmentChipBackground({
    required this.position,
    required this.selectedColor,
    required this.itemColor,
    required super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSegmentChipBackground(position, selectedColor, itemColor);

  @override
  void updateRenderObject(BuildContext context, _RenderSegmentChipBackground renderObject) {
    renderObject
      ..position = position
      ..selectedColor = selectedColor
      ..itemColor = itemColor
      ..markNeedsPaint();
  }
}

class _RenderSegmentChipBackground extends RenderProxyBox {
  double position;
  Color selectedColor;
  Color? itemColor;

  _RenderSegmentChipBackground(this.position, this.selectedColor, this.itemColor);

  @override
  void paint(PaintingContext context, Offset offset) {
    final row = child! as RenderFlex;
    final rects = <Rect>[];
    final paint = Paint();
    // 배치된 칸 경계를 그대로 쓴다. 번역·글자 배율이 바뀌어도 칸 모양을 따라간다.
    for (RenderBox? chip = row.firstChild; chip != null; chip = row.childAfter(chip)) {
      rects.add((chip.parentData! as FlexParentData).offset & chip.size);
    }
    final value = position.clamp(0.0, rects.length - 1.0);
    final selectedRect = Rect.lerp(rects[value.floor()], rects[value.ceil()], value - value.floor())!;
    if (itemColor != null) {
      for (final rect in rects) {
        if (rect == selectedRect) continue;
        context.canvas.drawRRect(
          RRect.fromRectAndRadius(rect.shift(offset), const Radius.circular(8)),
          paint..color = itemColor!,
        );
      }
    }
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(selectedRect.shift(offset), const Radius.circular(8)),
      paint..color = selectedColor,
    );
    super.paint(context, offset);
  }
}
