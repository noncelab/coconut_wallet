import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:flutter/material.dart';

class CustomUnderlinedButton extends StatefulWidget {
  final String text;
  final double fontSize;
  final double? lineHeight;
  final VoidCallback onTap;
  final EdgeInsetsGeometry? padding;
  final Color? defaultColor;
  final Color? pressingColor;
  final bool isEnable;
  final bool ensureMinTouchHeight;

  const CustomUnderlinedButton({
    super.key,
    required this.text,
    required this.onTap,
    this.fontSize = 12,
    this.lineHeight,
    this.padding,
    this.defaultColor,
    this.pressingColor,
    this.isEnable = true,
    this.ensureMinTouchHeight = false,
  });

  @override
  State<CustomUnderlinedButton> createState() => _CustomUnderlinedButtonState();
}

class _CustomUnderlinedButtonState extends State<CustomUnderlinedButton> {
  late bool _isPressing;

  @override
  void initState() {
    super.initState();
    _isPressing = false;
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () {
        if (!widget.isEnable) return;
        widget.onTap();
        setState(() {
          _isPressing = false;
        });
      },
      onTapDown: (details) {
        if (!widget.isEnable) return;
        setState(() {
          _isPressing = true;
        });
      },
      onTapCancel: () {
        if (!widget.isEnable) return;
        setState(() {
          _isPressing = false;
        });
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: widget.ensureMinTouchHeight ? kMinInteractiveDimension : 0),
        child: Align(
          widthFactor: 1,
          heightFactor: 1,
          child: Padding(
            padding: widget.padding ?? const EdgeInsets.all(8),
            child: Container(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color:
                        widget.isEnable
                            ? _isPressing
                                ? widget.pressingColor ?? context.coconutColors.secondaryText
                                : widget.defaultColor ?? context.coconutColors.primaryText
                            : context.coconutColors.primaryText.withValues(alpha: 0.2),
                    width: 0.5,
                  ),
                ),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  widget.text,
                  softWrap: false,
                  maxLines: 1,
                  style: CoconutTypography.body3_12.copyWith(
                    fontSize: widget.fontSize,
                    height: (widget.lineHeight ?? widget.fontSize) / widget.fontSize,
                    color:
                        widget.isEnable
                            ? _isPressing
                                ? widget.pressingColor ?? context.coconutColors.secondaryText
                                : widget.defaultColor ?? context.coconutColors.primaryText
                            : context.coconutColors.primaryText.withValues(alpha: 0.2),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
