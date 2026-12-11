import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/extensions/string_extensions.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:flutter/material.dart';

enum SingleButtonPosition { none, top, middle, bottom }

extension SingleButtonBorderRadiusExtension on SingleButtonPosition {
  BorderRadius get radius {
    switch (this) {
      case SingleButtonPosition.none:
        return BorderRadius.circular(Sizes.size24);
      case SingleButtonPosition.top:
        return const BorderRadius.vertical(top: Radius.circular(Sizes.size24));
      case SingleButtonPosition.middle:
        return BorderRadius.zero;
      case SingleButtonPosition.bottom:
        return const BorderRadius.vertical(bottom: Radius.circular(Sizes.size24));
    }
  }

  EdgeInsets get padding {
    switch (this) {
      case SingleButtonPosition.none:
        return const EdgeInsets.symmetric(horizontal: Sizes.size20, vertical: Sizes.size24);
      case SingleButtonPosition.top:
        return const EdgeInsets.only(left: Sizes.size20, right: Sizes.size20, top: Sizes.size24, bottom: Sizes.size20);
      case SingleButtonPosition.middle:
        return const EdgeInsets.all(Sizes.size20);
      case SingleButtonPosition.bottom:
        return const EdgeInsets.only(left: Sizes.size20, right: Sizes.size20, top: Sizes.size20, bottom: Sizes.size24);
    }
  }
}

class SingleButton extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? description;
  final VoidCallback? onPressed;
  final Widget? rightElement;
  final bool showRightArrowWithRightElement;
  final Widget? leftElement;
  final SingleButtonPosition buttonPosition;
  final TextStyle? titleStyle;
  final bool wrapTitle;
  final TextStyle? subtitleStyle;
  final Color? backgroundColor;
  final double? betweenGap;
  final EdgeInsets? customPadding;
  final bool enableShrinkAnim;
  final bool isVerticalSubtitle;

  /// 제목·값·화살표가 줄이지 않고 한 줄에 들어가지 않을 때만 값을 제목 아래로 내린다. 들어가면 [isVerticalSubtitle]이 false일 때와 같다.
  /// 오른쪽에 기본 화살표를 쓰는 줄에 적용한다.
  final bool verticalSubtitleWhenNarrow;
  final double animationEndValue;
  final bool showNotificationDot;

  const SingleButton({
    super.key,
    required this.title,
    this.subtitle,
    this.description,
    this.onPressed,
    this.rightElement,
    this.showRightArrowWithRightElement = false,
    this.leftElement,
    this.buttonPosition = SingleButtonPosition.none,
    this.titleStyle,
    this.wrapTitle = false,
    this.subtitleStyle,
    this.backgroundColor,
    this.betweenGap = 0,
    this.customPadding,
    this.enableShrinkAnim = false,
    this.isVerticalSubtitle = false,
    this.verticalSubtitleWhenNarrow = false,
    this.animationEndValue = 0.95,
    this.showNotificationDot = false,
  }) : assert(!verticalSubtitleWhenNarrow || rightElement == null);

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final resolvedBackgroundColor = backgroundColor ?? colors.surface;
    final buttonContent = _buildButtonContent(context);

    return enableShrinkAnim
        ? ShrinkAnimationButton(
            onPressed: onPressed ?? () {},
            defaultColor: resolvedBackgroundColor,
            pressedOverlayColor: colors.surfacePressOverlay,
            borderRadius: 24,
            animationEndValue: animationEndValue,
            child: Container(
              decoration: BoxDecoration(borderRadius: buttonPosition.radius),
              padding: getPadding(),
              child: buttonContent,
            ),
          )
        : GestureDetector(
            onTap: onPressed,
            child: Container(
              decoration: BoxDecoration(color: resolvedBackgroundColor, borderRadius: buttonPosition.radius),
              padding: getPadding(),
              child: buttonContent,
            ),
          );
  }

  /// padding을 계산하는 메서드 - 하위 클래스에서 오버라이드 가능
  EdgeInsets getPadding() {
    return customPadding ?? buttonPosition.padding;
  }

  /// [description]도 부제목과 같은 규칙을 쓴다. [text]를 주지 않으면 [subtitle] 기준이다.
  TextStyle _resolvedSubtitleStyle(BuildContext context, [String? text]) {
    final isCJK = (text ?? subtitle)?.containsCJK ?? false;
    final baseStyle =
        subtitleStyle != null
            ? isCJK
                ? subtitleStyle!.copyWith(height: 1.3)
                : subtitleStyle!
            : isCJK
            ? CoconutTypography.body3_12.copyWith(height: 1.3)
            : CoconutTypography.body3_12_Number;
    return baseStyle.setColor(subtitleStyle?.color ?? context.coconutColors.tertiaryText);
  }

  Widget _buildButtonContent(BuildContext context) {
    final content = verticalSubtitleWhenNarrow && !isVerticalSubtitle && subtitle != null
        ? LayoutBuilder(
            builder: (context, constraints) => _buildRow(context, !_fitsInOneLine(context, constraints.maxWidth)),
          )
        : _buildRow(context, isVerticalSubtitle);
    if (leftElement == null) return content;
    return Row(
      children: [
        leftElement!,
        CoconutLayout.spacing_400w,
        Expanded(child: content),
      ],
    );
  }

  /// 제목·값·화살표를 Text·Icon이 그리는 크기 그대로 재서 [maxWidth] 안에 들어가는지 본다.
  bool _fitsInOneLine(BuildContext context, double maxWidth) {
    double widthOf(String text, TextStyle style) {
      var effective = DefaultTextStyle.of(context).style.merge(style);
      if (MediaQuery.boldTextOf(context)) effective = effective.merge(const TextStyle(fontWeight: FontWeight.bold));
      final painter = TextPainter(
        text: TextSpan(text: text, style: effective),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final titleWidth = widthOf(title, titleStyle ?? CoconutTypography.body2_14_Bold);
    final subtitleWidth = widthOf(subtitle!, _resolvedSubtitleStyle(context));
    final arrowWidth = IconTheme.of(context).size ?? 24;
    return titleWidth + 8 + subtitleWidth + arrowWidth <= maxWidth + 0.01;
  }

  Widget _buildRow(BuildContext context, bool isVerticalSubtitle) {
    final titleText = Text(
      title,
      style: titleStyle ?? CoconutTypography.body2_14_Bold.setColor(context.coconutColors.primaryText),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  if (wrapTitle || (isVerticalSubtitle && verticalSubtitleWhenNarrow))
                    titleText
                  else
                    FittedBox(fit: BoxFit.scaleDown, child: titleText),
                  if (showNotificationDot)
                    Positioned(
                      top: -1,
                      right: -8,
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(color: CoconutColors.hotPink, shape: BoxShape.circle),
                      ),
                    ),
                ],
              ),
              if (isVerticalSubtitle) ...{
                SizedBox(height: betweenGap),
                if (wrapTitle)
                  Text(subtitle!, style: _resolvedSubtitleStyle(context))
                else
                  FittedBox(fit: BoxFit.scaleDown, child: Text(subtitle!, style: _resolvedSubtitleStyle(context))),
              },
              if (description != null)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(description!, style: _resolvedSubtitleStyle(context, description)),
                ),
            ],
          ),
        ),
        if (subtitle != null && !isVerticalSubtitle)
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(subtitle!, style: _resolvedSubtitleStyle(context)),
          ),
        if (rightElement != null) ...[
          rightElement!,
          if (showRightArrowWithRightElement) ...[CoconutLayout.spacing_200w, _rightArrow(context)],
        ] else
          _rightArrow(context),
      ],
    );
  }

  Widget _rightArrow(BuildContext context) =>
      Icon(Icons.keyboard_arrow_right_rounded, color: context.coconutColors.iconSecondary);
}
