import 'dart:io';

import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:flutter/material.dart';

class FixedBottomButton extends StatefulWidget {
  static const fixedBottomButtonDefaultHeight = 50.0;
  static const fixedBottomButtonDefaultBottomPadding = 16.0;

  /// 버튼 아래에 깔리는 스크롤 목록의 하단 여백. 경고 문구 두 줄까지 여유 포함
  static double scrollBottomPadding(BuildContext context) => 160 + MediaQuery.paddingOf(context).bottom;

  const FixedBottomButton({
    super.key,
    required this.onButtonClicked,
    required this.text,
    this.isVisibleAboveKeyboard = true,
    this.isActive = true,
    this.buttonHeight,
    this.horizontalPadding = CoconutLayout.defaultPadding,
    this.bottomPadding = FixedBottomButton.fixedBottomButtonDefaultBottomPadding,
    this.subWidget,
    this.backgroundColor,
    this.pressedBackgroundColor,
    this.textColor,
    this.buttonKey,
    this.showSurroundings = true,
    this.surroundingsPadding,
    this.surroundingsColor,
    this.surroundingsKey,
  });

  final Function onButtonClicked;
  final String text;
  final bool showSurroundings;
  final bool isVisibleAboveKeyboard;
  final bool isActive;
  final double? buttonHeight;
  final double horizontalPadding;
  final double bottomPadding;
  final EdgeInsets? surroundingsPadding;
  final Widget? subWidget;
  final Color? backgroundColor;
  final Color? pressedBackgroundColor;
  final Color? textColor;
  final Color? surroundingsColor;
  final Key? surroundingsKey;
  final Key? buttonKey;

  @override
  State<FixedBottomButton> createState() => _FixedBottomButtonState();
}

class _FixedBottomButtonState extends State<FixedBottomButton> {
  static const _fadeHeight = 40.0;

  /// 버튼 위 보조 문구 두 줄 자리
  static const _subWidgetAllowance = 40.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final resolvedBackgroundColor = widget.backgroundColor ?? colors.buttonPrimaryBackground;
    final resolvedTextColor = widget.textColor ?? colors.buttonPrimaryForeground;
    final resolvedSurroundingsColor = widget.surroundingsColor ?? colors.background;

    final mediaQuery = MediaQuery.of(context);
    final keyboardHeight = widget.isVisibleAboveKeyboard ? mediaQuery.viewInsets.bottom : 0.0;
    final anchoredBottomBase = keyboardHeight > 0 ? keyboardHeight : mediaQuery.padding.bottom;
    final anchoredBottom = anchoredBottomBase + widget.bottomPadding;
    final gradientBottom = keyboardHeight > 0 ? keyboardHeight : 0.0;
    double buttonHeight =
        widget.buttonHeight ??
        (Platform.isAndroid
            ? FixedBottomButton.fixedBottomButtonDefaultHeight
            : FixedBottomButton.fixedBottomButtonDefaultHeight + 3);
    final solidHeight =
        anchoredBottom - gradientBottom + buttonHeight + 12 + (widget.subWidget != null ? _subWidgetAllowance : 0);

    return SizedBox(
      width: MediaQuery.sizeOf(context).width,
      child: Stack(
        children: [
          if (widget.showSurroundings)
            Positioned(
              key: widget.surroundingsKey,
              left: 0,
              right: 0,
              bottom: gradientBottom,
              child: IgnorePointer(
                ignoring: true,
                child: Container(
                  height: widget.surroundingsPadding == null ? solidHeight + _fadeHeight : null,
                  padding: widget.surroundingsPadding,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [resolvedSurroundingsColor.withValues(alpha: 0.0), resolvedSurroundingsColor],
                      stops:
                          widget.surroundingsPadding == null
                              ? [0.0, _fadeHeight / (solidHeight + _fadeHeight)]
                              : const [0.0, 0.5],
                    ),
                  ),
                ),
              ),
            ),
          Positioned(
            left: widget.horizontalPadding,
            right: widget.horizontalPadding,
            bottom: anchoredBottom,
            child: Column(
              key: widget.buttonKey,
              children: [
                widget.subWidget ?? Container(),
                CoconutLayout.spacing_300h,
                ShrinkAnimationButton(
                  onPressed: () {
                    widget.onButtonClicked();
                  },
                  isActive: widget.isActive,
                  defaultColor: resolvedBackgroundColor,
                  pressedOverlayColor:
                      widget.pressedBackgroundColor ??
                      (resolvedBackgroundColor == colors.buttonPrimaryBackground
                          ? colors.buttonPrimaryPressOverlay
                          : getDarkerColor(resolvedBackgroundColor)),
                  pressedOverlayOpacity:
                      widget.pressedBackgroundColor == null && resolvedBackgroundColor == colors.buttonPrimaryBackground
                          ? colors.buttonPrimaryPressOverlayOpacity
                          : null,
                  disabledColor: colors.buttonPrimaryDisabledBackground,
                  borderRadius: 12,
                  child: Container(
                    width: MediaQuery.sizeOf(context).width,
                    constraints: BoxConstraints(minHeight: buttonHeight),
                    child: Center(
                      heightFactor: 1,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        child: Text(
                          widget.text,
                          textAlign: TextAlign.center,
                          style: CoconutTypography.body2_14_Bold
                              .setColor(widget.isActive ? resolvedTextColor : colors.buttonPrimaryDisabledForeground)
                              .copyWith(height: 1.0),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// [FixedBottomButton]과 동일한 외형과 색상 토큰을 사용하는 인라인 버튼.
/// [FixedBottomButton]이 Stack + Positioned 구조로 화면에 고정되는 반면,
/// 이 위젯은 일반 레이아웃 흐름 안에 배치되어 intrinsic height 컨텍스트에서도 사용 가능.
class InlineActionButton extends StatelessWidget {
  static const defaultHeight = 50.0;

  const InlineActionButton({
    super.key,
    required this.onPressed,
    this.text,
    this.child,
    this.isActive = true,
    this.buttonHeight,
    this.backgroundColor,
    this.pressedBackgroundColor,
    this.textColor,
  }) : assert(text != null || child != null, 'text 또는 child 중 하나는 반드시 제공해야 합니다.');

  final VoidCallback onPressed;
  final String? text;
  final Widget? child;
  final bool isActive;
  final double? buttonHeight;
  final Color? backgroundColor;
  final Color? pressedBackgroundColor;
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final resolvedBackgroundColor = backgroundColor ?? colors.buttonPrimaryBackground;
    final resolvedTextColor = textColor ?? colors.buttonPrimaryForeground;
    final resolvedHeight =
        buttonHeight ?? (Platform.isAndroid ? InlineActionButton.defaultHeight : InlineActionButton.defaultHeight + 3);

    return ShrinkAnimationButton(
      onPressed: onPressed,
      isActive: isActive,
      defaultColor: resolvedBackgroundColor,
      pressedOverlayColor:
          pressedBackgroundColor ??
          (resolvedBackgroundColor == colors.buttonPrimaryBackground
              ? colors.buttonPrimaryPressOverlay
              : getDarkerColor(resolvedBackgroundColor)),
      pressedOverlayOpacity:
          pressedBackgroundColor == null && resolvedBackgroundColor == colors.buttonPrimaryBackground
              ? colors.buttonPrimaryPressOverlayOpacity
              : null,
      disabledColor: colors.buttonPrimaryDisabledBackground,
      borderRadius: 12,
      child: Container(
        width: double.infinity,
        constraints: BoxConstraints(minHeight: resolvedHeight),
        child: Center(
          heightFactor: 1,
          child:
              child ??
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Text(
                  text!,
                  textAlign: TextAlign.center,
                  style: CoconutTypography.body2_14_Bold
                      .setColor(isActive ? resolvedTextColor : colors.buttonPrimaryDisabledForeground)
                      .copyWith(height: 1.0),
                ),
              ),
        ),
      ),
    );
  }
}

Color getDarkerColor(Color color, [double amount = 0.15]) {
  final hsl = HSLColor.fromColor(color);
  final darker = hsl.withLightness((hsl.lightness - amount).clamp(0.0, 1.0));
  return darker.toColor();
}
