import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:flutter/material.dart';

class CoconutUnderlinedButton extends StatefulWidget {
  final String text;
  final TextStyle textStyle;

  /// Height of the single-line underline bar, in logical pixels.
  final double lineWidth;
  final VoidCallback onTap;
  final EdgeInsetsGeometry? padding;
  final Color? defaultColor;
  final Color? pressingColor;
  final bool isActive;
  final bool ellipsize;

  /// Wrapping labels keep their full text size and underline each line.
  final int? maxLines;
  final TextAlign textAlign;
  final String? semanticsLabel;
  final bool ensureMinTouchTarget;

  /// Align the label with the text column and keep the default tap width on the trailing side.
  final bool flushStart;

  /// Keep the requested text size where a footer can make room for more lines.
  final bool wrapLabel;

  CoconutUnderlinedButton({
    super.key,
    required this.text,
    TextStyle? textStyle,
    this.lineWidth = 1,
    required this.onTap,
    this.padding,
    this.defaultColor,
    this.pressingColor,
    this.isActive = true,
    this.ellipsize = false,
    this.maxLines = 1,
    this.textAlign = TextAlign.center,
    this.semanticsLabel,
    this.ensureMinTouchTarget = false,
    this.flushStart = false,
    this.wrapLabel = false,
  }) : assert(!ellipsize || !wrapLabel),
       textStyle = textStyle ?? CoconutTypography.body2_14_Bold;

  @override
  State<CoconutUnderlinedButton> createState() => _CoconutUnderlinedButtonState();
}

class _CoconutUnderlinedButtonState extends State<CoconutUnderlinedButton> {
  bool _isPressing = false;

  @override
  Widget build(BuildContext context) {
    final singleLine = widget.maxLines == 1;
    final color = _resolvedColor(context);
    final style = widget.textStyle.setColor(color);

    final label = Text(
      widget.text,
      semanticsLabel: widget.semanticsLabel,
      textAlign: widget.flushStart ? TextAlign.start : widget.textAlign,
      maxLines: widget.wrapLabel ? null : widget.maxLines,
      softWrap: widget.wrapLabel || !singleLine,
      overflow: widget.ellipsize ? TextOverflow.ellipsis : null,
      style: singleLine ? style : style.copyWith(decoration: TextDecoration.underline, decorationColor: color),
    );
    const defaultPadding = EdgeInsets.all(4);
    final padding = (widget.padding ?? defaultPadding).resolve(Directionality.of(context));
    final paddedLabel = Padding(
      padding:
          widget.flushStart
              ? EdgeInsetsDirectional.only(top: padding.top, bottom: padding.bottom, end: defaultPadding.horizontal)
              : padding,
      child:
          singleLine
              ? IntrinsicWidth(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: widget.flushStart ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                  children: [
                    if (widget.ellipsize || widget.wrapLabel) label else FittedBox(fit: BoxFit.scaleDown, child: label),
                    Container(width: _getTextWidth(context) + 4, height: widget.lineWidth, color: color),
                  ],
                ),
              )
              : label,
    );
    final target =
        widget.ensureMinTouchTarget
            ? ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: kMinInteractiveDimension,
                minHeight: kMinInteractiveDimension,
              ),
              child: paddedLabel,
            )
            : paddedLabel;
    final Widget button;
    if (singleLine) {
      button = GestureDetector(
        excludeFromSemantics: !widget.isActive,
        behavior: HitTestBehavior.translucent,
        onTap: () {
          if (!widget.isActive) return;
          widget.onTap();
          setState(() => _isPressing = false);
        },
        onTapDown: (_) {
          if (!widget.isActive) return;
          setState(() => _isPressing = true);
        },
        onTapCancel: () {
          if (!widget.isActive) return;
          setState(() => _isPressing = false);
        },
        child: target,
      );
    } else {
      button = Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.isActive ? widget.onTap : null,
          onHighlightChanged: widget.isActive ? (pressed) => setState(() => _isPressing = pressed) : null,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          highlightColor: Colors.transparent,
          splashFactory: NoSplash.splashFactory,
          child: target,
        ),
      );
    }
    return Semantics(button: true, enabled: widget.isActive, child: button);
  }

  Color _resolvedColor(BuildContext context) {
    final colors = context.coconutColors;
    final baseColor = widget.defaultColor ?? colors.primaryText;

    if (!widget.isActive) {
      return baseColor.withValues(alpha: 0.2);
    }
    if (_isPressing) {
      return widget.pressingColor ?? baseColor.withValues(alpha: 0.5);
    }
    return baseColor;
  }

  double _getTextWidth(BuildContext context) {
    final textPainter = TextPainter(
      text: TextSpan(text: widget.text, style: widget.textStyle),
      maxLines: 1,
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    return textPainter.width;
  }
}
