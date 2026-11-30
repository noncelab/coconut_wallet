import 'package:coconut_design_system/coconut_design_system.dart' show CoconutTypography;
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 선택 칩 묶음. 모양·동작은 [BalanceHistoryPeriodChips]와 같고(묶음 막대 + 선택 칸 슬라이드),
/// 칸 크기만 키웠다(가로 12·세로 6, body3_12). 지갑별 잔액 상세의 정렬 칩, UTXO 요약 상세의 수수료율 선택이 쓴다.
/// 기간 칩 위젯은 다른 화면이 쓰므로 건드리지 않았다.
class HomeSegmentChips extends StatelessWidget {
  final int selected;
  final List<({Key key, String label})> items;
  final ValueChanged<int> onSelected;

  /// 묶음 바탕. 없으면 화면 바탕색.
  final Color? backgroundColor;

  const HomeSegmentChips({
    super.key,
    required this.selected,
    required this.items,
    required this.onSelected,
    this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Container(
      padding: const EdgeInsets.all(3),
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
            (context, position, child) =>
                _SegmentChipBackground(position: position, selectedColor: colors.primaryText, child: child!),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++)
              GestureDetector(
                key: items[i].key,
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelected(i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Text(
                    items[i].label,
                    style: CoconutTypography.body3_12.copyWith(
                      color: i == selected ? colors.background : colors.tertiaryText,
                    ),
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

  const _SegmentChipBackground({required this.position, required this.selectedColor, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSegmentChipBackground(position, selectedColor);

  @override
  void updateRenderObject(BuildContext context, _RenderSegmentChipBackground renderObject) {
    renderObject
      ..position = position
      ..selectedColor = selectedColor
      ..markNeedsPaint();
  }
}

class _RenderSegmentChipBackground extends RenderProxyBox {
  double position;
  Color selectedColor;

  _RenderSegmentChipBackground(this.position, this.selectedColor);

  @override
  void paint(PaintingContext context, Offset offset) {
    final row = child! as RenderFlex;
    final rects = <Rect>[];
    for (RenderBox? chip = row.firstChild; chip != null; chip = row.childAfter(chip)) {
      rects.add((chip.parentData! as FlexParentData).offset & chip.size);
    }
    final value = position.clamp(0.0, rects.length - 1.0);
    final selectedRect = Rect.lerp(rects[value.floor()], rects[value.ceil()], value - value.floor())!;
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(selectedRect.shift(offset), const Radius.circular(8)),
      Paint()..color = selectedColor,
    );
    super.paint(context, offset);
  }
}
