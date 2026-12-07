import 'dart:async';
import 'dart:math' show max, pi;

import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:coconut_wallet/widgets/common/buttons/coconut_icon_button.dart';
import 'package:coconut_wallet/widgets/common/clipper/bubble_clipper.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_svg/flutter_svg.dart';

enum CoconutToastLevel {
  info,
  warning,
  error,
  success;

  Color borderColor(BuildContext context) {
    final colors = context.coconutColors;
    switch (this) {
      case CoconutToastLevel.info:
        return colors.borderStrong;
      case CoconutToastLevel.warning:
        return colors.warning;
      case CoconutToastLevel.error:
        return colors.danger;
      case CoconutToastLevel.success:
        return colors.success;
    }
  }

  Gradient borderGradient(BuildContext context) {
    final colors = context.coconutColors;
    return LinearGradient(
      colors: [borderColor(context), colors.popupBackground],
      transform: const GradientRotation(pi / 6),
    );
  }
}

class CoconutToast {
  static OverlayEntry? _currentToastOverlay;
  static bool _isToastVisible = false;
  static const _bottomToastKey = ValueKey(#coconutBottomToast);
  static final _insertions = ValueNotifier(0);

  /// Signals a toast inserted in any overlay, including nested navigators.
  static Listenable get insertions => _insertions;

  /// Identifies mounted app toast widgets for observers of the overlay.
  static bool isToastWidget(Widget widget) => widget is _CoconutToastWidget || widget.key == _bottomToastKey;

  static void showBottomToast({
    required BuildContext context,
    required String text,
    Color? backgroundColor,
    Color? borderColor,
    Color? textColor,
    int seconds = 2,
  }) {
    if (_isToastVisible) return;
    _isToastVisible = true;

    final colors = context.coconutColors;
    final fadeController = AnimationController(
      vsync: Navigator.of(context),
      duration: const Duration(milliseconds: 300),
    );

    final fadeAnimation = Tween<double>(
      begin: 1.0,
      end: 0.0,
    ).animate(CurvedAnimation(parent: fadeController, curve: const Interval(0.5, 1.0, curve: Curves.easeIn)));

    late OverlayEntry overlayEntry;

    Future<void> dismiss({bool isDelay = false}) async {
      try {
        final limitSeconds = seconds <= 3 ? seconds : 3;
        if (isDelay) await Future.delayed(Duration(seconds: limitSeconds));
        await fadeController.forward();
        overlayEntry.remove();
        fadeController.dispose();
      } catch (_) {
      } finally {
        _isToastVisible = false;
      }
    }

    overlayEntry = OverlayEntry(
      builder:
          (overlayContext) => Material(
            key: _bottomToastKey,
            type: MaterialType.transparency,
            child: SafeArea(
              child: FadeTransition(
                opacity: fadeAnimation,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: GestureDetector(
                    onVerticalDragUpdate: (details) {
                      if ((details.primaryDelta ?? 0) > 5) {
                        dismiss();
                      }
                    },
                    child: MediaQuery(
                      data: MediaQuery.of(overlayContext).copyWith(textScaler: TextScaler.noScaling),
                      child: Container(
                        margin: EdgeInsets.only(
                          left: 16,
                          right: 16,
                          bottom: MediaQuery.sizeOf(overlayContext).height / 13,
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                        decoration: BoxDecoration(
                          color: backgroundColor ?? colors.primaryText,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: borderColor ?? colors.border, width: 0.5),
                        ),
                        child: Text(
                          text,
                          overflow: TextOverflow.ellipsis,
                          style: CoconutTypography.body2_14.copyWith(
                            decoration: TextDecoration.none,
                            color: textColor ?? colors.background,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
    );

    Overlay.of(context).insert(overlayEntry);
    _insertions.value++;
    unawaited(dismiss(isDelay: true));
  }

  static void showToast({
    required BuildContext context,
    required String text,
    bool isVisibleIcon = false,
    bool removePrevToast = true,
    int seconds = 3,
    double iconSize = 16,
    double iconRightPadding = 4,
    double textPadding = 3.5,
    TextStyle textStyle = CoconutTypography.body2_14,
    Color? backgroundColor,
    Color? borderColor,
    Color? textColor,
    String? iconPath,
    CoconutToastLevel level = CoconutToastLevel.info,
    String? actionText,
    VoidCallback? onAction,
  }) {
    if (removePrevToast && _currentToastOverlay != null) {
      try {
        _currentToastOverlay?.remove();
      } catch (_) {}
      _currentToastOverlay = null;
      _isToastVisible = false;
    } else if (_isToastVisible) {
      return;
    }

    _isToastVisible = true;
    late OverlayEntry overlayEntry;
    overlayEntry = OverlayEntry(
      builder:
          (overlayContext) => Material(
            type: MaterialType.transparency,
            child: SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: _CoconutToastWidget(
                  context: overlayContext,
                  text: text,
                  isVisibleIcon: isVisibleIcon,
                  backgroundColor: backgroundColor,
                  borderColor: borderColor,
                  textColor: textColor,
                  iconColor:
                      borderColor ??
                      (level == CoconutToastLevel.info
                          ? textColor ?? overlayContext.coconutColors.primaryText
                          : level.borderColor(overlayContext)),
                  iconPath: iconPath,
                  iconSize: iconSize,
                  iconRightPadding: iconRightPadding,
                  textStyle: textStyle,
                  textPadding: textPadding,
                  level: level,
                  actionText: actionText,
                  onAction: onAction,
                  onDismiss: () {
                    overlayEntry.remove();
                    _currentToastOverlay = null;
                  },
                  duration: seconds <= 5 ? seconds : 5,
                ),
              ),
            ),
          ),
    );

    Overlay.of(context, rootOverlay: true).insert(overlayEntry);
    _currentToastOverlay = overlayEntry;
    _insertions.value++;
  }

  @Deprecated('Use showToast() with level: CoconutToastLevel.warning instead.')
  static void showWarningToast({
    required BuildContext context,
    required String text,
    bool removePrevToast = true,
    int seconds = 5,
    double iconSize = 16,
    double iconRightPadding = 4,
    double textPadding = 3.5,
    Color? backgroundColor,
    Color? borderColor,
    TextStyle textStyle = CoconutTypography.body2_14,
  }) {
    showToast(
      context: context,
      text: text,
      isVisibleIcon: true,
      removePrevToast: removePrevToast,
      seconds: seconds,
      iconSize: iconSize,
      iconRightPadding: iconRightPadding,
      textPadding: textPadding,
      textStyle: textStyle,
      backgroundColor: backgroundColor ?? context.coconutColors.tooltipBackground,
      borderColor: borderColor ?? context.coconutColors.warning,
      textColor: context.coconutColors.primaryText,
      iconPath: 'packages/coconut_design_system/assets/svg/triangle_warning.svg',
      level: CoconutToastLevel.warning,
    );
  }
}

class _CoconutToastWidget extends StatefulWidget {
  const _CoconutToastWidget({
    required this.context,
    required this.text,
    required this.isVisibleIcon,
    required this.duration,
    required this.onDismiss,
    required this.iconColor,
    required this.level,
    this.iconSize = 16,
    this.iconRightPadding = 4,
    this.textPadding = 3.5,
    this.textStyle = CoconutTypography.body2_14,
    this.backgroundColor,
    this.borderColor,
    this.textColor,
    this.iconPath,
    this.actionText,
    this.onAction,
  });

  final BuildContext context;
  final String text;
  final String? actionText;
  final VoidCallback? onAction;
  final bool isVisibleIcon;
  final int duration;
  final VoidCallback onDismiss;
  final double iconSize;
  final double iconRightPadding;
  final double textPadding;
  final TextStyle textStyle;
  final Color? backgroundColor;
  final Color? borderColor;
  final Color? textColor;
  final Color iconColor;
  final String? iconPath;
  final CoconutToastLevel level;

  @override
  State<_CoconutToastWidget> createState() => _CoconutToastWidgetState();
}

class _CoconutToastWidgetState extends State<_CoconutToastWidget> with SingleTickerProviderStateMixin {
  static const double _initialOffsetY = 12.0;
  static const double _dismissOffsetY = -80.0;

  late final AnimationController _controller;
  late final Animation<double> _slideAnimation;
  late final Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(duration: const Duration(milliseconds: 300), vsync: this);
    _slideAnimation = Tween<double>(
      begin: _initialOffsetY,
      end: _dismissOffsetY,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));
    _fadeAnimation = Tween<double>(
      begin: 1.0,
      end: 0.4,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));

    Future.delayed(Duration(seconds: widget.duration), () {
      if (mounted) {
        _startFadeOut();
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _startFadeOut() {
    _controller.forward().then((_) {
      CoconutToast._isToastVisible = false;
      if (mounted) {
        widget.onDismiss();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.context.coconutColors;

    return AnimatedBuilder(
      animation: _controller,
      builder:
          (context, child) => Transform.translate(
            offset: Offset(0, _slideAnimation.value),
            child: Opacity(opacity: _fadeAnimation.value, child: child),
          ),
      child: GestureDetector(
        onVerticalDragUpdate: (details) {
          if ((details.primaryDelta ?? 0) < -5) {
            _startFadeOut();
          }
        },
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
          child: Material(
            type: MaterialType.transparency,
            child: Container(
              margin: const EdgeInsets.fromLTRB(12, 24, 12, 12),
              width: double.maxFinite,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                gradient: widget.borderColor != null ? null : widget.level.borderGradient(widget.context),
                color: widget.borderColor,
                boxShadow: [
                  BoxShadow(color: colors.shadowDefault, blurRadius: 16, spreadRadius: 0, offset: const Offset(0, 4)),
                ],
              ),
              padding: const EdgeInsets.all(0.5),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 13),
                decoration: BoxDecoration(
                  color: widget.backgroundColor ?? colors.popupBackground,
                  borderRadius: BorderRadius.circular(11.5),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.isVisibleIcon)
                      Container(
                        height: (widget.textStyle.fontSize ?? 14) * (widget.textStyle.height ?? 1.4),
                        padding: EdgeInsets.only(right: widget.iconRightPadding),
                        child: Center(
                          child: SvgPicture.asset(
                            widget.iconPath ?? 'packages/coconut_design_system/assets/svg/circle_info.svg',
                            height: widget.iconSize,
                            colorFilter: ColorFilter.mode(widget.iconColor, BlendMode.srcIn),
                          ),
                        ),
                      )
                    else
                      SizedBox(height: widget.iconSize),
                    Flexible(
                      fit: widget.actionText == null ? FlexFit.loose : FlexFit.tight,
                      child: Text(
                        widget.text,
                        style: widget.textStyle.copyWith(
                          decoration: TextDecoration.none,
                          color: widget.textColor ?? colors.primaryText,
                          leadingDistribution: TextLeadingDistribution.even,
                        ),
                      ),
                    ),
                    if (widget.actionText != null)
                      GestureDetector(
                        key: const Key('coconut-toast-action'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          widget.onAction?.call();
                          _startFadeOut();
                        },
                        child: Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: Text(
                            widget.actionText!,
                            style: widget.textStyle.copyWith(
                              decoration: TextDecoration.none,
                              fontWeight: FontWeight.w700,
                              color: widget.textColor ?? colors.primaryText,
                              leadingDistribution: TextLeadingDistribution.even,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum CoconutTooltipState {
  info('info', 'packages/coconut_design_system/assets/svg/tooltip/info.svg'),
  normal('normal', 'packages/coconut_design_system/assets/svg/tooltip/normal.svg'),
  success('success', 'packages/coconut_design_system/assets/svg/tooltip/success.svg'),
  warning('warning', 'packages/coconut_design_system/assets/svg/tooltip/warning.svg'),
  error('error', 'packages/coconut_design_system/assets/svg/tooltip/error.svg');

  final String code;
  final String svgPath;
  const CoconutTooltipState(this.code, this.svgPath);
}

enum CoconutTooltipType { placement, fixed, fixedClosable }

class CoconutToolTip extends StatefulWidget {
  const CoconutToolTip({
    super.key,
    required this.tooltipType,
    required this.richText,
    this.tooltipState = CoconutTooltipState.info,
    this.isAvailableTapToClose = true,
    this.showIcon = true,
    this.icon,
    this.baseBackgroundColor = Colors.transparent,
    this.backgroundColor,
    this.borderColor,
    this.borderRadius,
    this.onTapRemove,
    this.padding,
    this.isBubbleClipperSideLeft = true,
    this.isBubbleClipperCentered = false,
    this.bubbleArrowPosition,
    this.isPlacementTooltipVisible = false,
    this.animateOnBuild = false,
    this.width,
    this.iconPosition = Offset.zero,
    this.iconSize = Size.zero,
    this.titleStyle = CoconutTypography.caption_10,
  }) : assert(
         tooltipType != CoconutTooltipType.placement || (width != null && onTapRemove != null),
         'When using CoconutTooltipType.placement, width and onTapRemove must not be null.',
       );

  final CoconutTooltipType tooltipType;
  final CoconutTooltipState tooltipState;
  final RichText richText;
  final bool showIcon;
  final Widget? icon;
  final Color? baseBackgroundColor;
  final Color? backgroundColor;
  final Color? borderColor;
  final double? borderRadius;
  final VoidCallback? onTapRemove;
  final EdgeInsets? padding;
  final double? width;
  final Offset iconPosition;
  final Size iconSize;
  final bool? isAvailableTapToClose;
  final bool isBubbleClipperSideLeft;
  final bool isBubbleClipperCentered;

  final double? bubbleArrowPosition;
  final bool isPlacementTooltipVisible;
  final bool animateOnBuild;
  final TextStyle titleStyle;

  @override
  State<CoconutToolTip> createState() => _CoconutToolTipState();
}

class _CoconutToolTipState extends State<CoconutToolTip> {
  bool _isVisibleAnimated = false;
  late Color _borderColor;
  late Color _backgroundColor;
  late EdgeInsets _padding;
  SvgPicture? _icon;
  late Color _accentColor;

  @override
  void initState() {
    super.initState();
    if (widget.tooltipType == CoconutTooltipType.fixed) {
      _padding = widget.padding ?? const EdgeInsets.all(CoconutLayout.defaultPadding);
    } else if (widget.tooltipType == CoconutTooltipType.fixedClosable) {
      _padding = widget.padding ?? const EdgeInsets.all(Sizes.size12);
    } else {
      _padding = widget.padding ?? const EdgeInsets.only(top: 25, left: 18, right: 18, bottom: 10);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (widget.isPlacementTooltipVisible) {
          _showTooltip();
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _initColors();
    if (widget.tooltipType == CoconutTooltipType.fixed) {
      _icon = SvgPicture.asset(
        widget.tooltipState.svgPath,
        colorFilter: ColorFilter.mode(_accentColor, BlendMode.srcIn),
        width: 18,
      );
    }
  }

  @override
  void didUpdateWidget(covariant CoconutToolTip oldWidget) {
    super.didUpdateWidget(oldWidget);
    _initColors();

    if (widget.isPlacementTooltipVisible != oldWidget.isPlacementTooltipVisible) {
      widget.isPlacementTooltipVisible ? _showTooltip() : _hideTooltip();
    }
  }

  void _initColors() {
    final colors = context.coconutColors;
    _accentColor = _resolveTooltipAccentColor(colors);

    if (widget.tooltipType == CoconutTooltipType.fixed) {
      _borderColor = widget.borderColor ?? _accentColor.withValues(alpha: 0.7);
      _backgroundColor = widget.backgroundColor ?? _resolveTooltipFillColor(colors).withValues(alpha: 0.22);
      return;
    }

    _borderColor = widget.borderColor ?? colors.popoverBackground;
    _backgroundColor = widget.backgroundColor ?? colors.popoverBackground;
  }

  Color _resolveTooltipAccentColor(dynamic colors) {
    switch (widget.tooltipState) {
      case CoconutTooltipState.info:
        return colors.primary;
      case CoconutTooltipState.normal:
        return colors.secondaryText;
      case CoconutTooltipState.success:
        return colors.success;
      case CoconutTooltipState.warning:
        return colors.warning;
      case CoconutTooltipState.error:
        return colors.danger;
    }
  }

  Color _resolveTooltipFillColor(dynamic colors) {
    switch (widget.tooltipState) {
      case CoconutTooltipState.info:
        return colors.surfaceInfoChip;
      case CoconutTooltipState.normal:
        return colors.surfaceMuted;
      case CoconutTooltipState.success:
        return colors.success;
      case CoconutTooltipState.warning:
        return colors.warning;
      case CoconutTooltipState.error:
        return colors.danger;
    }
  }

  void _showTooltip() => setState(() => _isVisibleAnimated = true);
  void _hideTooltip() => setState(() => _isVisibleAnimated = false);

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;

    switch (widget.tooltipType) {
      case CoconutTooltipType.placement:
        return Visibility(
          visible: widget.isPlacementTooltipVisible,
          child: AnimatedOpacity(
            opacity: widget.animateOnBuild ? (_isVisibleAnimated ? 1.0 : 0.0) : 1.0,
            duration: const Duration(milliseconds: 1000),
            child: GestureDetector(
              onTap: widget.onTapRemove,
              child: ClipPath(
                clipper:
                    widget.isBubbleClipperCentered
                        ? CenterTriangleBubbleClipper(arrowPosition: widget.bubbleArrowPosition)
                        : widget.isBubbleClipperSideLeft
                        ? LeftTriangleBubbleClipper()
                        : RightTriangleBubbleClipper(arrowPosition: widget.bubbleArrowPosition),
                child: Container(
                  padding: _padding,
                  color: _backgroundColor,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [Flexible(child: widget.richText)]),
                ),
              ),
            ),
          ),
        );
      case CoconutTooltipType.fixed:
        return Stack(
          children: [
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  color: widget.baseBackgroundColor,
                  borderRadius: BorderRadius.circular(widget.borderRadius ?? CoconutStyles.radius_250),
                ),
              ),
            ),
            Container(
              padding: _padding,
              decoration: BoxDecoration(
                color: _backgroundColor,
                borderRadius: BorderRadius.circular(widget.borderRadius ?? CoconutStyles.radius_250),
                border: Border.all(width: 1, color: _borderColor),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.showIcon)
                    if (widget.icon != null)
                      Padding(padding: const EdgeInsets.only(right: 8), child: widget.icon)
                    else
                      Padding(padding: const EdgeInsets.only(right: 8), child: _icon),
                  Expanded(child: widget.richText),
                ],
              ),
            ),
          ],
        );
      case CoconutTooltipType.fixedClosable:
        return LayoutBuilder(
          builder:
              (context, constraints) => Container(
                constraints: BoxConstraints(minHeight: Sizes.size60, minWidth: widget.width ?? constraints.maxWidth),
                decoration: BoxDecoration(
                  color: _backgroundColor,
                  borderRadius: BorderRadius.circular(widget.borderRadius ?? CoconutStyles.radius_250),
                  border: Border.all(width: 1, color: _borderColor),
                ),
                child: Stack(
                  children: [
                    Padding(padding: _padding, child: widget.richText),
                    Positioned(
                      right: 0,
                      top: 0,
                      child: CoconutIconButton(
                        iconSize: 16,
                        onPressed: widget.onTapRemove,
                        icon: SvgPicture.asset(
                          'packages/coconut_design_system/assets/svg/close.svg',
                          colorFilter: ColorFilter.mode(colors.popoverText, BlendMode.srcIn),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
        );
    }
  }
}

class CoconutPopup extends StatefulWidget {
  const CoconutPopup({
    super.key,
    required this.title,
    required this.description,
    required this.onTapRight,
    required this.languageCode,
    this.leftButtonText,
    this.rightButtonText,
    this.centerTitle = true,
    this.wrapTitleByWords = false,
    this.centerDescription = true,
    this.wrapDescriptionByWords = false,
    this.useFixedFontSize = false,
    this.onTapLeft,
    this.backgroundColor,
    this.titleColor,
    this.descriptionColor,
    this.leftButtonColor,
    this.rightButtonColor,
    this.titleTextStyle,
    this.descriptionTextStyle,
    this.descriptionSpan,
    this.checkboxText,
    this.checkboxTextStyle,
    this.isCheckboxSelected = false,
    this.onCheckboxChanged,
    this.checkboxNote,
    this.leftButtonTextStyle,
    this.rightButtonTextStyle,
    this.titlePadding,
    this.descriptionPadding,
    this.insetPadding,
    this.stackActionsWhenNeeded = false,
    this.footerAction,
  });

  final String title;
  final Function onTapRight;
  final String description;
  final Function? onTapLeft;
  final String? leftButtonText;
  final String? rightButtonText;
  final bool centerTitle;
  final bool wrapTitleByWords;
  final bool centerDescription;
  final bool wrapDescriptionByWords;
  final bool useFixedFontSize;
  final Color? backgroundColor;
  final Color? titleColor;
  final Color? descriptionColor;
  final Color? leftButtonColor;
  final Color? rightButtonColor;
  final TextStyle? titleTextStyle;
  final TextStyle? descriptionTextStyle;
  final TextStyle? checkboxTextStyle;
  final InlineSpan? descriptionSpan;
  final String? checkboxText;
  final bool isCheckboxSelected;
  final ValueChanged<bool>? onCheckboxChanged;

  /// 체크박스를 켰을 때만 그 아래에 펼쳐 보이는 경고 한 줄(위험 글자색). 끄면 다시 접힌다
  final String? checkboxNote;
  final TextStyle? leftButtonTextStyle;
  final TextStyle? rightButtonTextStyle;
  final EdgeInsets? titlePadding;
  final EdgeInsets? descriptionPadding;
  final EdgeInsets? insetPadding;
  final bool stackActionsWhenNeeded;
  final Widget? footerAction;
  final String languageCode;

  @override
  State<CoconutPopup> createState() => _CoconutPopupState();
}

class _CoconutPopupState extends State<CoconutPopup> {
  bool _isCheckboxTextPressing = false;
  bool _isLeftButtonPressing = false;
  bool _isRightButtonPressing = false;

  bool _compactSpacing(BuildContext context) =>
      widget.stackActionsWhenNeeded &&
      !widget.useFixedFontSize &&
      MediaQuery.sizeOf(context).width <= 360 &&
      MediaQuery.textScalerOf(context).scale(16) > 24;

  bool _fitsAction(BuildContext context, String label, TextStyle style, double width) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final fits = painter.width <= width;
    painter.dispose();
    return fits;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final compact = _compactSpacing(context);
    final titleStyle =
        widget.titleTextStyle?.setColor(widget.titleColor ?? colors.primaryText) ??
        CoconutTypography.heading4_18_Bold.setColor(widget.titleColor ?? colors.primaryText);
    final descriptionStyle =
        widget.descriptionTextStyle?.setColor(widget.descriptionColor ?? colors.primaryText) ??
        CoconutTypography.body1_16.setColor(widget.descriptionColor ?? colors.primaryText);
    final descriptionPadding =
        widget.descriptionPadding ??
        (compact ? const EdgeInsets.fromLTRB(16, 6, 16, 6) : const EdgeInsets.fromLTRB(24, 12, 24, 12));
    final checkboxTextStyle = widget.checkboxTextStyle ?? CoconutTypography.body3_12;
    final checkboxTextColor = checkboxTextStyle.color ?? colors.secondaryTextStrong;
    final checkboxTextPressingColor =
        widget.checkboxTextStyle?.color?.withValues(alpha: checkboxTextColor.a * 0.5) ?? colors.mutedText;

    final content = Container(
      decoration: BoxDecoration(
        color: widget.backgroundColor ?? colors.popupBackground,
        borderRadius: const BorderRadius.all(Radius.circular(16)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            padding:
                widget.titlePadding ??
                (compact ? const EdgeInsets.fromLTRB(8, 12, 8, 6) : const EdgeInsets.only(top: 24, bottom: 12)),
            child:
                widget.wrapTitleByWords
                    ? Semantics(
                      label: widget.title,
                      container: true,
                      child: ExcludeSemantics(
                        child: Wrap(
                          alignment: widget.centerTitle ? WrapAlignment.center : WrapAlignment.start,
                          spacing: (titleStyle.fontSize ?? 18) * 0.25,
                          children: [
                            for (final word in widget.title.split(RegExp(r'\s+'))) Text(word, style: titleStyle),
                          ],
                        ),
                      ),
                    )
                    : Text(
                      _keepWords(widget.title),
                      semanticsLabel: widget.title,
                      style: titleStyle,
                      textAlign: widget.centerTitle ? TextAlign.center : null,
                    ),
          ),
          // 설명이 길어도 제목과 버튼은 고정하고 설명 영역만 스크롤한다
          // 위아래 패딩은 스크롤 밖에 두어, 스크롤 중에도 제목·체크박스와의 간격을 유지한다
          Flexible(
            child: Padding(
              padding: EdgeInsets.only(top: descriptionPadding.top, bottom: descriptionPadding.bottom),
              // 더 볼 내용이 있는 쪽 가장자리만 흐리게 해서 스크롤할 수 있다는 걸 알려준다
              child: ScrollEdgeFade(
                child: SingleChildScrollView(
                  padding: EdgeInsets.only(left: descriptionPadding.left, right: descriptionPadding.right),
                  child: ConstrainedBox(
                    // 기존 설명 영역 최소 높이 66(패딩 포함)을 유지
                    constraints: BoxConstraints(minHeight: max(0, 66 - descriptionPadding.vertical)),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child:
                          widget.descriptionSpan != null
                              ? RichText(
                                text: TextSpan(
                                  style: descriptionStyle,
                                  children: [_keepWordsInSpan(widget.descriptionSpan!)],
                                ),
                                textAlign: widget.centerDescription ? TextAlign.center : TextAlign.start,
                                textScaler:
                                    widget.useFixedFontSize
                                        ? const TextScaler.linear(1)
                                        : MediaQuery.textScalerOf(context),
                              )
                              : widget.wrapDescriptionByWords
                              ? Semantics(
                                label: widget.description,
                                container: true,
                                child: ExcludeSemantics(
                                  child: Wrap(
                                    alignment: widget.centerDescription ? WrapAlignment.center : WrapAlignment.start,
                                    spacing: (descriptionStyle.fontSize ?? 16) * 0.25,
                                    children: [
                                      for (final word in widget.description.split(RegExp(r'\s+')))
                                        Text(word, style: descriptionStyle),
                                    ],
                                  ),
                                ),
                              )
                              : Text(
                                _keepWords(widget.description),
                                semanticsLabel: widget.description,
                                textAlign: widget.centerDescription ? TextAlign.center : null,
                                style: descriptionStyle,
                              ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (widget.checkboxText != null)
            Padding(
              padding: const EdgeInsets.only(left: 24, right: 24, bottom: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  CoconutCheckbox(
                    isSelected: widget.isCheckboxSelected,
                    color: colors.iconPrimary,
                    unSelectedColor: colors.iconPrimary,
                    inactiveColor: colors.iconDisabled,
                    onChanged: (value) => widget.onCheckboxChanged?.call(value),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        setState(() => _isCheckboxTextPressing = false);
                        widget.onCheckboxChanged?.call(!widget.isCheckboxSelected);
                      },
                      onTapCancel: () => setState(() => _isCheckboxTextPressing = false),
                      onTapDown: (_) => setState(() => _isCheckboxTextPressing = true),
                      child: Text(
                        _keepWords(widget.checkboxText!),
                        semanticsLabel: widget.checkboxText,
                        style: checkboxTextStyle.setColor(
                          _isCheckboxTextPressing ? checkboxTextPressingColor : checkboxTextColor,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (widget.checkboxText != null && widget.checkboxNote != null) _buildCheckboxNote(context),
          if (widget.footerAction != null) widget.footerAction!,
          _buildActions(context, compact),
        ],
      ),
    );

    return Dialog(
      insetPadding: widget.insetPadding ?? (compact ? const EdgeInsets.all(16) : null),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(16))),
      backgroundColor: Theme.of(context).dialogTheme.backgroundColor,
      child: ClipRRect(
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        child:
            widget.useFixedFontSize
                ? MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1)),
                  child: content,
                )
                : content,
      ),
    );
  }

  Widget _buildActions(BuildContext context, bool compact) {
    final colors = context.coconutColors;
    final leftLabel = widget.leftButtonText ?? _getLeftButtonText();
    final rightLabel = widget.rightButtonText ?? _getRightButtonText();
    final leftStyle = (widget.leftButtonTextStyle ?? CoconutTypography.body1_16_Bold).setColor(
      widget.leftButtonColor ?? colors.primaryText,
    );
    final rightStyle = (widget.rightButtonTextStyle ?? CoconutTypography.body1_16_Bold).setColor(
      widget.rightButtonColor ?? colors.primaryText,
    );
    Widget button(String label, TextStyle style, {required bool left}) {
      void press(bool value) => setState(() {
        if (left) {
          _isLeftButtonPressing = value;
        } else {
          _isRightButtonPressing = value;
        }
      });
      final pressed = left ? _isLeftButtonPressing : _isRightButtonPressing;
      return GestureDetector(
        onTap: () {
          press(false);
          if (left) {
            widget.onTapLeft?.call();
          } else {
            widget.onTapRight.call();
          }
        },
        onTapCancel: () => press(false),
        onTapDown: (_) => press(true),
        child: Container(
          padding: EdgeInsets.symmetric(vertical: compact ? 8 : 16),
          color:
              pressed
                  ? colors.surfacePressOverlay.withValues(alpha: colors.surfacePressOverlayOpacity)
                  : Colors.transparent,
          alignment: Alignment.center,
          child: Text(label, style: style, textAlign: widget.stackActionsWhenNeeded ? TextAlign.center : null),
        ),
      );
    }

    final actions = [
      if (widget.onTapLeft != null) button(leftLabel, leftStyle, left: true),
      button(rightLabel, rightStyle, left: false),
    ];
    final row = Row(children: [for (final action in actions) Expanded(child: action)]);
    if (!widget.stackActionsWhenNeeded || actions.length == 1) return row;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth / 2;
        return _fitsAction(context, leftLabel, leftStyle, width) && _fitsAction(context, rightLabel, rightStyle, width)
            ? row
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: actions);
      },
    );
  }

  /// 체크하면 경고를 높이와 투명도로 함께 펼친다(팍 뜨지 않게). 체크를 풀면 거꾸로 접힌다.
  /// 길이·곡선은 앱의 펼침 관례(hot_wallet_create_screen.dart:334-336, passphrase_options_section.dart:21-23: 220ms, easeOutCubic).
  /// 경고는 설명 스크롤 밖(체크박스 바로 아래)에 둔다: 설명이 길어도 체크한 순간 경고가 화면에 보인다.
  /// 작은 화면·큰 글자에서 제목·체크박스·경고·버튼이 다 들어가지 않으면 경고만 스크롤해서 버튼을 화면에 남긴다.
  /// 펼친 동안만 Flexible이라 체크 전 설명 영역은 그대로다.
  Widget _buildCheckboxNote(BuildContext context) {
    final colors = context.coconutColors;
    final reduceMotion = MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context);
    final style = CoconutTypography.body3_12.setColor(colors.dangerText);
    final scaler = widget.useFixedFontSize ? const TextScaler.linear(1) : MediaQuery.textScalerOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: widget.isCheckboxSelected ? 1 : 0),
      duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder:
          (context, value, child) =>
              value == 0
                  ? const SizedBox.shrink()
                  : Flexible(
                    child: ScrollEdgeFade(
                      child: SingleChildScrollView(
                        child: ClipRect(
                          child: Align(
                            alignment: Alignment.topCenter,
                            heightFactor: value,
                            child: Opacity(opacity: value, child: child),
                          ),
                        ),
                      ),
                    ),
                  ),
      child: Padding(
        padding: const EdgeInsets.only(left: 24, right: 24, bottom: 12),
        child: Semantics(
          container: true,
          liveRegion: true,
          label: widget.checkboxNote,
          child: ExcludeSemantics(
            child: Text.rich(
              TextSpan(
                children: [
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: SvgPicture.asset(
                        CommonStateIconPath.triangleWarning,
                        width: 14,
                        height: 14,
                        colorFilter: ColorFilter.mode(colors.dangerText, BlendMode.srcIn),
                      ),
                    ),
                  ),
                  TextSpan(text: _keepWords(widget.checkboxNote!)),
                ],
              ),
              style: style,
              textAlign: TextAlign.center,
              textScaler: scaler,
            ),
          ),
        ),
      ),
    );
  }

  bool get _isKorean => widget.languageCode == 'kr' || widget.languageCode == 'ko';

  String _keepWords(String text) => _isKorean ? TextUtils.preventLineBreakInsideWords(text) : text;

  InlineSpan _keepWordsInSpan(InlineSpan span) => _isKorean ? TextUtils.preventLineBreakInsideWordsInSpan(span) : span;

  String _getLeftButtonText() {
    switch (widget.languageCode) {
      case 'ko':
      case 'kr':
        return '취소';
      case 'jp':
        return 'キャンセル';
      case 'es':
        return 'Cancelar';
      case 'en':
      default:
        return 'Cancel';
    }
  }

  String _getRightButtonText() {
    switch (widget.languageCode) {
      case 'ko':
      case 'kr':
        return '확인';
      case 'jp':
        return '確認';
      case 'es':
        return 'Aceptar';
      case 'en':
      default:
        return 'OK';
    }
  }
}

/// 스크롤할 내용이 남아 있는 쪽(위/아래) 가장자리만 흐리게 처리한다.
/// 스크롤이 필요 없으면 아무 효과도 넣지 않는다.
class ScrollEdgeFade extends StatefulWidget {
  const ScrollEdgeFade({super.key, required this.child});

  /// 세로 스크롤 위젯
  final Widget child;

  @override
  State<ScrollEdgeFade> createState() => ScrollEdgeFadeState();
}

class ScrollEdgeFadeState extends State<ScrollEdgeFade> {
  static const double _fadeExtent = 24;

  bool _fadeTop = false;
  bool _fadeBottom = false;

  @visibleForTesting
  bool get fadeTop => _fadeTop;

  @visibleForTesting
  bool get fadeBottom => _fadeBottom;

  bool _onMetrics(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return false;
    final fadeTop = metrics.pixels > metrics.minScrollExtent + 0.5;
    final fadeBottom = metrics.pixels < metrics.maxScrollExtent - 0.5;
    if (fadeTop == _fadeTop && fadeBottom == _fadeBottom) return false;
    void apply() {
      if (!mounted) return;
      setState(() {
        _fadeTop = fadeTop;
        _fadeBottom = fadeBottom;
      });
    }

    // 레이아웃 중에 오는 알림에서는 바로 setState 할 수 없어 다음 프레임으로 미룬다
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => apply());
    } else {
      apply();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    // 스크롤 위치가 초기화되지 않도록 ShaderMask는 항상 두고 그라데이션만 바꾼다
    final child = ShaderMask(
      key: const Key('coconut-popup-description-fade'),
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) {
        final stop = bounds.height <= 0 ? 0.0 : (_fadeExtent / bounds.height).clamp(0.0, 0.5);
        return LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            _fadeTop ? Colors.transparent : Colors.black,
            Colors.black,
            Colors.black,
            _fadeBottom ? Colors.transparent : Colors.black,
          ],
          stops: [0, stop, 1 - stop, 1],
        ).createShader(bounds);
      },
      child: widget.child,
    );
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) => notification.depth == 0 && _onMetrics(notification.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) => notification.depth == 0 && _onMetrics(notification.metrics),
        child: child,
      ),
    );
  }
}
