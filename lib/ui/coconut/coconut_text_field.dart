import 'dart:math' as math;
import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:coconut_wallet/constants/icon_path.dart';

const List<FontFeature> _defaultTextFieldFontFeatures = [
  FontFeature.disable('calt'),
  FontFeature.disable('case'),
  FontFeature.disable('clig'),
  FontFeature.disable('dlig'),
  FontFeature.disable('frac'),
  FontFeature.disable('liga'),
  FontFeature.disable('numr'),
  FontFeature.disable('ordn'),
  FontFeature.disable('sinf'),
  FontFeature.disable('subs'),
  FontFeature.disable('sups'),
];

class LiteralTextEditingController extends TextEditingController {
  LiteralTextEditingController({super.text});

  LiteralTextEditingController.fromValue(super.value) : super.fromValue();

  String ghostText = '';
  Color? ghostTextColor;

  void updateGhostText(String text, Color? color) {
    ghostText = text;
    ghostTextColor = color;
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final composingRange = value.composing;
    final shouldStyleComposingRange =
        withComposing && composingRange.isValid && !composingRange.isCollapsed && composingRange.end <= text.length;

    return TextSpan(
      style: style,
      children: [
        ..._buildLiteralCharacterSpans(text: text, composingRange: shouldStyleComposingRange ? composingRange : null),
        if (ghostText.isNotEmpty) TextSpan(text: ghostText, style: style?.copyWith(color: ghostTextColor)),
      ],
    );
  }

  List<TextSpan> _buildLiteralCharacterSpans({required String text, required TextRange? composingRange}) {
    final spans = <TextSpan>[];
    var offset = 0;

    for (final rune in text.runes) {
      final character = String.fromCharCode(rune);
      final endOffset = offset + character.length;
      final isComposing = composingRange != null && composingRange.start <= offset && endOffset <= composingRange.end;

      spans.add(TextSpan(text: character, style: isComposing ? _composingStyle : null));
      offset = endOffset;
    }

    return spans;
  }

  static const TextStyle _composingStyle = TextStyle(decoration: TextDecoration.underline);
}

enum CoconutTextFieldStyle { bordered, underline }

enum CoconutTextFieldClearButtonVisibility { never, whenNotEmpty, always }

enum CoconutTextFieldSize { standard, compact, search }

enum CoconutTextFieldUnderlineSpacing { standard, compact }

typedef CoconutTextOverlayBuilder = Widget? Function(TextStyle style, StrutStyle strutStyle);

class CoconutTextField extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final Function(String) onChanged;
  final VoidCallback? onTap;
  final ScrollController? scrollController;
  final ScrollPhysics? scrollPhysics;
  final bool showScrollFades;
  final VoidCallback? onEditingComplete;
  final EdgeInsets? padding;
  final Color? activeColor;
  final Color? cursorColor;
  final Color? placeholderColor;
  final Color? errorColor;
  final Color? borderColor;
  final Color? backgroundColor;
  final Color? textColor;
  final CoconutTextOverlayBuilder? textOverlayBuilder;
  final int? maxLength;
  final int? maxLines;
  final Widget? prefix;
  final Widget? suffix;
  final String? suffixIconAsset;
  final String? suffixSemanticLabel;
  final VoidCallback? onSuffixPressed;
  final Color? suffixIconColor;
  final double suffixIconSize;
  final CoconutTextFieldClearButtonVisibility clearButtonVisibility;
  final VoidCallback? onClear;
  final String? placeholderText;
  final String ghostText;
  final Color? ghostTextColor;
  final String? errorText;
  final String? descriptionText;
  final bool isErrorTextMultiline;
  final bool isError;
  final TextInputType? textInputType;
  final TextInputAction? textInputAction;
  final List<TextInputFormatter>? textInputFormatter;
  final bool obscureText;
  final bool isVisibleBorder;
  final double borderRadius;
  final double? height;
  final double fontSize;
  final String fontFamily;
  final double? letterSpacing;
  final FontWeight fontWeight;
  final TextAlign? textAlign;
  final bool isLengthVisible;
  final bool? enableInteractiveSelection;
  final bool autocorrect;
  final bool enableSuggestions;
  final bool enabled;
  final bool readOnly;
  final bool unfocusOnTapOutside;
  final TextOverflow? textOverflow;
  final List<FontFeature>? fontFeatures;
  final double fontHeight;
  final CoconutTextFieldStyle style;
  final CoconutTextFieldSize size;
  final CoconutTextFieldUnderlineSpacing underlineSpacing;

  const CoconutTextField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    this.onTap,
    this.scrollController,
    this.scrollPhysics,
    this.showScrollFades = false,
    this.onEditingComplete,
    this.readOnly = false,
    this.padding,
    this.activeColor,
    this.cursorColor,
    this.placeholderColor,
    this.errorColor,
    this.borderColor,
    this.backgroundColor,
    this.textColor,
    this.textOverlayBuilder,
    this.maxLength,
    this.maxLines,
    this.prefix,
    this.suffix,
    this.suffixIconAsset,
    this.suffixSemanticLabel,
    this.onSuffixPressed,
    this.suffixIconColor,
    this.suffixIconSize = 16,
    this.clearButtonVisibility = CoconutTextFieldClearButtonVisibility.never,
    this.onClear,
    this.placeholderText,
    this.ghostText = '',
    this.ghostTextColor,
    this.errorText,
    this.descriptionText,
    this.isErrorTextMultiline = false,
    this.isError = false,
    this.textInputType,
    this.textInputAction,
    this.textInputFormatter,
    this.obscureText = false,
    this.isVisibleBorder = true,
    this.borderRadius = 12,
    this.height,
    this.fontSize = 14,
    this.fontFamily = 'Pretendard',
    this.letterSpacing,
    this.fontWeight = FontWeight.normal,
    this.textAlign,
    this.isLengthVisible = true,
    this.enableInteractiveSelection,
    this.autocorrect = false,
    this.enableSuggestions = false,
    this.enabled = true,
    this.unfocusOnTapOutside = false,
    this.textOverflow = TextOverflow.ellipsis,
    this.fontFeatures,
    this.fontHeight = 1.4,
    this.style = CoconutTextFieldStyle.bordered,
    this.size = CoconutTextFieldSize.standard,
    this.underlineSpacing = CoconutTextFieldUnderlineSpacing.standard,
  }) : assert(!showScrollFades || scrollController != null);

  static TextStyle withDefaultFontFeatures(TextStyle style, {List<FontFeature>? fontFeatures}) {
    return style.copyWith(fontFeatures: [...?style.fontFeatures, ...?fontFeatures, ..._defaultTextFieldFontFeatures]);
  }

  @override
  State<CoconutTextField> createState() => _CoconutTextFieldState();
}

class _CoconutTextFieldState extends State<CoconutTextField> {
  final GlobalKey _prefixGlobalKey = GlobalKey();
  final GlobalKey _suffixGlobalKey = GlobalKey();

  Size _prefixSize = const Size(0, 0);
  Size _suffixSize = const Size(0, 0);
  String _text = '';
  String _placeholderText = '';
  bool _isFocus = false;
  bool _canScrollLeft = false;
  bool _canScrollRight = false;

  late Color _activeColor;
  late Color _cursorColor;
  late Color _placeholderColor;
  late Color _errorColor;
  late Color _borderColor;
  late Color _focusedBorderColor;
  late Color _backgroundColor;
  late TextEditingController _inputController;
  bool _isSyncingControllerValue = false;

  @override
  void initState() {
    super.initState();
    _placeholderText = widget.placeholderText ?? '';
    _isFocus = widget.focusNode.hasFocus;
    _inputController = LiteralTextEditingController.fromValue(widget.controller.value);
    _inputController.addListener(_inputControllerListener);
    widget.controller.addListener(_controllerListener);
    widget.focusNode.addListener(_focusNodeListener);
    widget.scrollController?.addListener(_updateScrollEdges);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureAffixes());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateResolvedColors();
    _updateGhostText();
  }

  @override
  void didUpdateWidget(covariant CoconutTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    _placeholderText = widget.placeholderText ?? '';
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_controllerListener);
      widget.controller.addListener(_controllerListener);
      _syncInputControllerFromWidget();
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_focusNodeListener);
      widget.focusNode.addListener(_focusNodeListener);
      _isFocus = widget.focusNode.hasFocus;
    }

    if (oldWidget.scrollController != widget.scrollController) {
      oldWidget.scrollController?.removeListener(_updateScrollEdges);
      widget.scrollController?.addListener(_updateScrollEdges);
    }
    _updateResolvedColors();
    _updateGhostText();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureAffixes());
  }

  @override
  void dispose() {
    _inputController.removeListener(_inputControllerListener);
    _inputController.dispose();
    widget.controller.removeListener(_controllerListener);
    widget.focusNode.removeListener(_focusNodeListener);
    widget.scrollController?.removeListener(_updateScrollEdges);
    super.dispose();
  }

  void _inputControllerListener() {
    if (_isSyncingControllerValue) return;

    if (_trimTextToMaxLength(_inputController)) return;

    _isSyncingControllerValue = true;
    widget.controller.value = _inputController.value;
    _isSyncingControllerValue = false;

    _handleTextChanged(_inputController.text);
  }

  void _controllerListener() {
    if (_isSyncingControllerValue) return;

    if (_trimTextToMaxLength(widget.controller)) return;

    _syncInputControllerFromWidget();
    _handleTextChanged(widget.controller.text);
  }

  bool _trimTextToMaxLength(TextEditingController controller) {
    final maxLength = widget.maxLength;
    final text = controller.text;
    if (maxLength == null || text.runes.length <= maxLength) return false;

    final trimmedText = String.fromCharCodes(text.runes.take(maxLength));
    controller.value = controller.value.copyWith(
      text: trimmedText,
      selection: TextSelection.collapsed(offset: trimmedText.length),
      composing: TextRange.empty,
    );
    return true;
  }

  void _syncInputControllerFromWidget() {
    if (_inputController.value == widget.controller.value) return;

    _isSyncingControllerValue = true;
    _inputController.value = widget.controller.value;
    _isSyncingControllerValue = false;
  }

  void _handleTextChanged(String text) {
    if (text == _text) return;
    _text = text;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureAffixes());
    widget.onChanged(_text);
  }

  void _focusNodeListener() {
    _isFocus = widget.focusNode.hasFocus;
    setState(() {});
  }

  void _updateResolvedColors() {
    final colors = context.coconutColors;
    _activeColor = widget.activeColor ?? colors.primaryText;
    _cursorColor = widget.cursorColor ?? colors.primaryText;
    _placeholderColor = widget.placeholderColor ?? (widget.enabled ? colors.inputPlaceholder : colors.mutedText);
    _errorColor = widget.errorColor ?? colors.dangerText;
    _borderColor = widget.borderColor ?? colors.inputBorderUnfocused;
    _focusedBorderColor = widget.activeColor ?? colors.inputBorderFocused;
    _backgroundColor = widget.backgroundColor ?? colors.inputSurface;
    _text = widget.controller.text;
  }

  void _updateGhostText() {
    (_inputController as LiteralTextEditingController).updateGhostText(
      widget.ghostText,
      widget.ghostTextColor ?? context.coconutColors.tertiaryText,
    );
  }

  void _measureAffixes() {
    if (!mounted) return;
    _updateScrollEdges();

    Size nextPrefixSize = const Size(0, 0);
    Size nextSuffixSize = const Size(0, 0);

    if (_prefixGlobalKey.currentContext != null) {
      nextPrefixSize = (_prefixGlobalKey.currentContext!.findRenderObject() as RenderBox).size;
    }
    if (_suffixGlobalKey.currentContext != null) {
      nextSuffixSize = (_suffixGlobalKey.currentContext!.findRenderObject() as RenderBox).size;
    }
    if (nextPrefixSize != _prefixSize || nextSuffixSize != _suffixSize) {
      setState(() {
        _prefixSize = nextPrefixSize;
        _suffixSize = nextSuffixSize;
      });
    }
  }

  void _updateScrollEdges() {
    if (!mounted) return;
    final controller = widget.scrollController;
    final position = controller != null && controller.hasClients ? controller.position : null;
    final canFade =
        widget.showScrollFades && position != null && position.hasContentDimensions && position.axis == Axis.horizontal;
    final left = canFade && position.pixels > position.minScrollExtent + 0.5;
    final right = canFade && position.pixels < position.maxScrollExtent - 0.5;
    if (left == _canScrollLeft && right == _canScrollRight) return;
    setState(() {
      _canScrollLeft = left;
      _canScrollRight = right;
    });
  }

  Widget _buildEdgeFade({double? left, double? right, required double width}) {
    return Positioned(
      top: 0,
      bottom: 0,
      left: left,
      right: right,
      child: IgnorePointer(
        child: Container(
          width: width,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: left != null ? Alignment.centerRight : Alignment.centerLeft,
              end: left != null ? Alignment.centerLeft : Alignment.centerRight,
              colors: [
                _backgroundColor.withValues(alpha: 0),
                _backgroundColor.withValues(alpha: 0.78),
                _backgroundColor,
              ],
              stops: const [0, 0.55, 1],
            ),
          ),
        ),
      ),
    );
  }

  bool get _showClearButton {
    if (_text.isEmpty) {
      return false;
    }
    switch (widget.clearButtonVisibility) {
      case CoconutTextFieldClearButtonVisibility.never:
        return false;
      case CoconutTextFieldClearButtonVisibility.whenNotEmpty:
        return _text.isNotEmpty;
      case CoconutTextFieldClearButtonVisibility.always:
        return true;
    }
  }

  Color _resolvedClearButtonColor(BuildContext context) {
    final colors = context.coconutColors;
    if (!widget.enabled) return colors.iconDisabled;
    if (widget.isError) {
      return widget.errorColor ?? colors.danger;
    }
    return colors.iconSecondary;
  }

  Widget _buildClearButton(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: 6, right: _hasTrailingSuffix ? 4 : 0),
      child: MergeSemantics(
        child: Semantics(
          enabled: widget.enabled,
          child: IgnorePointer(
            ignoring: !widget.enabled,
            child: CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(24, 24),
              onPressed: widget.enabled ? widget.onClear : null,
              child: SizedBox(
                width: 20,
                height: 20,
                child: Center(
                  child: SvgPicture.asset(
                    CommonFormIconPath.textFieldClear,
                    semanticsLabel: CupertinoLocalizations.of(context).clearButtonLabel,
                    width: 16,
                    height: 16,
                    colorFilter: ColorFilter.mode(_resolvedClearButtonColor(context), BlendMode.srcIn),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool get _hasTrailingSuffix => widget.suffixIconAsset != null || widget.suffix != null;

  Widget _buildSuffixIconButton(BuildContext context) {
    final colors = context.coconutColors;

    return MergeSemantics(
      child: Semantics(
        enabled: widget.enabled && widget.onSuffixPressed != null,
        child: IgnorePointer(
          ignoring: !widget.enabled || widget.onSuffixPressed == null,
          child: CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(20, 20),
            onPressed: widget.enabled ? widget.onSuffixPressed : null,
            child: SizedBox(
              width: 20,
              height: 20,
              child: Center(
                child: SvgPicture.asset(
                  widget.suffixIconAsset!,
                  semanticsLabel: widget.suffixSemanticLabel,
                  width: widget.suffixIconSize,
                  height: widget.suffixIconSize,
                  colorFilter: ColorFilter.mode(
                    widget.enabled ? (widget.suffixIconColor ?? colors.iconPrimary) : colors.iconDisabled,
                    BlendMode.srcIn,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget? _buildResolvedSuffix(BuildContext context) {
    final children = <Widget>[];

    if (_showClearButton && widget.onClear != null) {
      children.add(_buildClearButton(context));
    }

    if (widget.suffixIconAsset != null) {
      if (children.isNotEmpty) {
        children.add(const SizedBox(width: 4));
      }
      children.add(_buildSuffixIconButton(context));
    }

    if (widget.suffix != null) {
      if (children.isNotEmpty) {
        children.add(const SizedBox(width: 4));
      }
      children.add(widget.suffix!);
    }

    if (children.isEmpty) {
      return null;
    }

    return Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: children);
  }

  EdgeInsets _resolvedDefaultPadding(bool isUnderline) {
    if (isUnderline) {
      switch (widget.underlineSpacing) {
        case CoconutTextFieldUnderlineSpacing.standard:
          return const EdgeInsets.only(left: 4, right: 4, top: 6, bottom: 6);
        case CoconutTextFieldUnderlineSpacing.compact:
          return const EdgeInsets.only(left: 4, right: 4, top: 4, bottom: 4);
      }
    }

    switch (widget.size) {
      case CoconutTextFieldSize.standard:
        return EdgeInsets.fromLTRB(widget.prefix != null ? 0 : 16, 16, 16, 16);
      case CoconutTextFieldSize.compact:
        return EdgeInsets.fromLTRB(widget.prefix != null ? 0 : 5, 7, 5, 7);
      case CoconutTextFieldSize.search:
        return EdgeInsets.zero;
    }
  }

  double _resolvedSuffixEdgePadding(bool isUnderline) {
    if (widget.suffixIconAsset != null) {
      return 16;
    }

    if (widget.padding != null) {
      return widget.padding!.right;
    }

    if (widget.size == CoconutTextFieldSize.search) {
      return 12;
    }

    return _resolvedDefaultPadding(isUnderline).right;
  }

  double? _resolvedDefaultHeight(bool isUnderline) {
    if (isUnderline) {
      return null;
    }

    switch (widget.size) {
      case CoconutTextFieldSize.standard:
        return 52;
      case CoconutTextFieldSize.compact:
        return 30;
      case CoconutTextFieldSize.search:
        return 48;
    }
  }

  double _resolvedTextHeight(int? resolvedMaxLines) {
    final isSingleLine = resolvedMaxLines == null || resolvedMaxLines == 1;
    return isSingleLine ? 1.0 : widget.fontHeight;
  }

  double _resolvedClearFadeWidth() {
    if (!_showClearButton || widget.onClear == null) {
      return 0;
    }

    return 20;
  }

  double _resolvedSuffixBackgroundWidth(double resolvedSuffixEdgePadding) {
    if (_suffixSize.width == 0) {
      return 0;
    }

    return _suffixSize.width + resolvedSuffixEdgePadding;
  }

  @override
  Widget build(BuildContext context) {
    final isUnderline = widget.style == CoconutTextFieldStyle.underline;
    final resolvedSuffix = _buildResolvedSuffix(context);
    final resolvedPadding = widget.padding ?? _resolvedDefaultPadding(isUnderline);
    final resolvedHeight = widget.height ?? _resolvedDefaultHeight(isUnderline);
    final resolvedSuffixEdgePadding = _resolvedSuffixEdgePadding(isUnderline);
    final resolvedMaxLines = widget.obscureText ? 1 : widget.maxLines;
    final scaledFontSize = MediaQuery.textScalerOf(context).scale(widget.fontSize);
    final useThaiLineMetrics =
        resolvedHeight != null &&
        scaledFontSize > 0 &&
        resolvedMaxLines == 1 &&
        !widget.obscureText &&
        RegExp(r'[\u0E01-\u0E3A\u0E40-\u0E5B]').hasMatch('$_text${widget.ghostText}');
    final resolvedTextHeight = useThaiLineMetrics ? kTextHeightNone : _resolvedTextHeight(resolvedMaxLines);
    final thaiStrutHeight =
        useThaiLineMetrics
            ? (resolvedHeight - (widget.isVisibleBorder ? (isUnderline ? 1 : 2) : 0)).clamp(0.0, double.infinity) /
                scaledFontSize
            : null;
    final inputPadding = useThaiLineMetrics ? resolvedPadding.copyWith(top: 0, bottom: 0) : resolvedPadding;

    final errorBorderColor = widget.errorColor ?? context.coconutColors.danger;
    final resolvedBorderColor =
        widget.isError
            ? errorBorderColor
            : _isFocus
            ? (widget.maxLength != null && _text.runes.length > widget.maxLength!
                ? errorBorderColor
                : _focusedBorderColor)
            : _borderColor;

    final resolvedTextColor =
        widget.enabled ? widget.textColor ?? context.coconutColors.primaryText : context.coconutColors.secondaryText;
    final placeholderLeftInset = widget.prefix == null ? resolvedPadding.left : _prefixSize.width;
    final placeholderRightInset =
        resolvedSuffix != null ? _suffixSize.width + resolvedSuffixEdgePadding : resolvedPadding.right;
    final clearFadeWidth = _resolvedClearFadeWidth();
    final suffixBackgroundWidth = _resolvedSuffixBackgroundWidth(resolvedSuffixEdgePadding);
    final showClearFade = resolvedSuffix != null && clearFadeWidth > 0;

    final inputStyle = CoconutTextField.withDefaultFontFeatures(
      CoconutTypography.body2_14.copyWith(
        color: resolvedTextColor,
        fontSize: widget.fontSize,
        fontFamily: widget.fontFamily,
        letterSpacing: widget.letterSpacing,
        fontWeight: widget.fontWeight,
        height: resolvedTextHeight,
      ),
      fontFeatures: widget.fontFeatures,
    );
    final inputStrut = StrutStyle(
      fontSize: widget.fontSize,
      // Use the existing field's inner space without increasing its height.
      height: thaiStrutHeight ?? resolvedTextHeight,
      leadingDistribution: useThaiLineMetrics ? TextLeadingDistribution.even : null,
      fontFamily: widget.fontFamily,
      fontWeight: widget.fontWeight,
      forceStrutHeight: true,
    );
    final field = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: resolvedHeight,
          decoration: BoxDecoration(
            border:
                widget.isVisibleBorder
                    ? isUnderline
                        ? Border(bottom: BorderSide(color: resolvedBorderColor, width: 1))
                        : Border.all(color: resolvedBorderColor)
                    : null,
            borderRadius: isUnderline ? null : BorderRadius.circular(widget.borderRadius),
            color: _backgroundColor,
          ),
          child: ClipRRect(
            borderRadius:
                isUnderline || !widget.isVisibleBorder
                    ? BorderRadius.circular(isUnderline ? 0 : widget.borderRadius)
                    : BorderRadius.circular(math.max(0, widget.borderRadius - 1)),
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                Semantics(
                  label: widget.placeholderText,
                  child: NotificationListener<ScrollMetricsNotification>(
                    onNotification: (_) {
                      _updateScrollEdges();
                      return false;
                    },
                    child: CupertinoTextField(
                      focusNode: widget.focusNode,
                      controller: _inputController,
                      onTap: widget.onTap,
                      scrollController: widget.scrollController,
                      scrollPhysics: widget.scrollPhysics,
                      inputFormatters: widget.textInputFormatter,
                      obscureText: widget.obscureText,
                      textAlign: widget.textAlign ?? TextAlign.start,
                      padding: inputPadding.copyWith(right: inputPadding.right + _suffixSize.width),
                      style: inputStyle,
                      strutStyle: inputStrut,
                      cursorColor: _cursorColor,
                      cursorHeight: useThaiLineMetrics ? scaledFontSize.roundToDouble() : null,
                      decoration: const BoxDecoration(color: Colors.transparent),
                      maxLength: widget.maxLength,
                      maxLines: resolvedMaxLines,
                      prefix:
                          widget.prefix == null
                              ? null
                              : Container(key: _prefixGlobalKey, alignment: Alignment.center, child: widget.prefix),
                      suffix: null,
                      keyboardType: widget.textInputType,
                      textInputAction: widget.textInputAction,
                      textAlignVertical: TextAlignVertical.center,
                      enableInteractiveSelection: widget.enableInteractiveSelection,
                      autocorrect: widget.autocorrect,
                      enableSuggestions: widget.enableSuggestions,
                      onEditingComplete: widget.onEditingComplete,
                      onTapOutside: widget.unfocusOnTapOutside ? (_) => widget.focusNode.unfocus() : null,
                      enabled: widget.enabled,
                      readOnly: widget.readOnly,
                    ),
                  ),
                ),
                Positioned.fill(
                  child: ExcludeSemantics(
                    child: IgnorePointer(
                      child: Padding(
                        padding: EdgeInsets.only(
                          left: placeholderLeftInset,
                          right: placeholderRightInset,
                          top: resolvedPadding.top,
                          bottom: resolvedPadding.bottom,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child:
                              widget.placeholderText == null || _isFocus || _text.isNotEmpty
                                  ? Text(
                                    '',
                                    style: CoconutTypography.body2_14.copyWith(
                                      color: _placeholderColor,
                                      fontSize: widget.fontSize,
                                      fontWeight: widget.fontWeight,
                                      height: resolvedTextHeight,
                                    ),
                                  )
                                  : FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      _placeholderText,
                                      style: CoconutTypography.body2_14.copyWith(
                                        color: _placeholderColor,
                                        fontSize: widget.fontSize,
                                        fontWeight: widget.fontWeight,
                                        height: resolvedTextHeight,
                                      ),
                                    ),
                                  ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (resolvedSuffix != null && suffixBackgroundWidth > 0)
                  Positioned(
                    top: 0,
                    right: 0,
                    bottom: 0,
                    child: IgnorePointer(child: Container(width: suffixBackgroundWidth, color: _backgroundColor)),
                  ),
                if (showClearFade) _buildEdgeFade(right: suffixBackgroundWidth, width: clearFadeWidth),
                if (_canScrollLeft) _buildEdgeFade(left: _prefixSize.width + resolvedPadding.left, width: 20),
                if (_canScrollRight && !showClearFade)
                  _buildEdgeFade(right: _suffixSize.width + resolvedPadding.right, width: 20),
                if (resolvedSuffix != null)
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    child: Align(
                      alignment: Alignment.centerRight,
                      widthFactor: 1,
                      child: Padding(
                        padding: EdgeInsets.only(right: resolvedSuffixEdgePadding),
                        child: KeyedSubtree(key: _suffixGlobalKey, child: resolvedSuffix),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.errorText != null && widget.isError)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    widget.errorText ?? '',
                    maxLines: widget.isErrorTextMultiline ? null : 1,
                    overflow: widget.isErrorTextMultiline ? null : (widget.textOverflow ?? TextOverflow.ellipsis),
                    style: CoconutTypography.body3_12.copyWith(color: _errorColor),
                  ),
                ),
              )
            else if (widget.descriptionText != null)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    widget.descriptionText ?? '',
                    style: CoconutTypography.body3_12.copyWith(
                      color: _isFocus ? _activeColor : context.coconutColors.secondaryTextStrong,
                    ),
                  ),
                ),
              ),
            if (widget.maxLength != null && widget.isLengthVisible) ...[
              Container(),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${_text.runes.length}/${widget.maxLength}',
                  style: CoconutTypography.body3_12_Number.copyWith(
                    color: _isFocus ? _activeColor : context.coconutColors.secondaryTextStrong,
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
    final buildOverlay = widget.textOverlayBuilder;
    if (buildOverlay == null) return field;

    // Keep the editor mounted while the overlay appears and disappears. Reserve the measured affixes.
    final overlay = buildOverlay(CupertinoTheme.of(context).textTheme.textStyle.merge(inputStyle), inputStrut);
    return Stack(
      children: [
        field,
        if (overlay != null)
          Positioned(
            left: placeholderLeftInset,
            right: placeholderRightInset,
            top: 0,
            height: resolvedHeight,
            child: ExcludeSemantics(
              child: IgnorePointer(child: Align(alignment: Alignment.centerLeft, child: overlay)),
            ),
          ),
      ],
    );
  }
}
