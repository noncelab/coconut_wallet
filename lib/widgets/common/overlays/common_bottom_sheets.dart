import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/extensions/widget_animation_extensions.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/common/bottom_sheet/selectable_list_bottom_sheet.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:coconut_wallet/constants/icon_path.dart';

class CommonBottomSheets {
  static Future<T?> showBottomSheet<T>({
    required String title,
    String? subtitle,
    required BuildContext context,
    required Widget child,
    required String screenName,
    Object? routeArguments,
    List<Widget>? actionList,
    TextStyle? titleTextStyle,
    TextStyle? subtitleTextStyle,
    bool isDismissible = true,
    bool enableDrag = true,
    bool showCloseButton = false,
    bool showDragHandle = false,
    bool ignoreTextScaling = false,
    double? height,
    bool adjustForKeyboardInset = true,
    double keyboardBottomPadding = 20,
    Duration keyboardInsetAnimationDuration = const Duration(milliseconds: 280),
    Color? backgroundColor,
    AnimationStyle? sheetAnimationStyle,
    EdgeInsetsGeometry titlePadding = const EdgeInsets.symmetric(vertical: 20, horizontal: 20),
  }) {
    final resolvedBackgroundColor = backgroundColor ?? context.coconutColors.surfaceBottomSheet;
    return showModalBottomSheet<T>(
      context: context,
      routeSettings: RouteSettings(name: screenName, arguments: routeArguments),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(topLeft: Radius.circular(24.0), topRight: Radius.circular(24.0)),
      ),
      builder: (context) {
        final keyboardInset = MediaQuery.of(context).viewInsets.bottom;
        final sheet = AnimatedPadding(
          duration: keyboardInsetAnimationDuration,
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.only(bottom: adjustForKeyboardInset ? keyboardInset + keyboardBottomPadding : 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (showDragHandle)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Center(
                    child: Container(
                      width: 55,
                      height: 4,
                      decoration: BoxDecoration(
                        color: context.coconutColors.bottomSheetHandle,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
              Padding(
                padding: titlePadding,
                child: SizedBox(
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 40),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                style: (titleTextStyle ?? CoconutTypography.body2_14_Bold).setColor(
                                  context.coconutColors.primaryText,
                                ),
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (subtitle != null) ...[
                                const SizedBox(height: Sizes.size4),
                                Text(
                                  subtitle,
                                  style: (subtitleTextStyle ?? CoconutTypography.body2_14).setColor(
                                    context.coconutColors.secondaryText,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: GestureDetector(
                          onTap:
                              showCloseButton
                                  ? () {
                                    Navigator.pop(context);
                                  }
                                  : null,
                          child:
                              showCloseButton
                                  ? Icon(Icons.close_rounded, size: 24, color: context.coconutColors.iconPrimary)
                                  : const SizedBox(width: 24, height: 24),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child:
                            actionList != null
                                ? Row(mainAxisSize: MainAxisSize.min, children: actionList)
                                : const SizedBox(width: 28, height: 24),
                      ),
                    ],
                  ),
                ),
              ),
              Flexible(child: child),
            ],
          ),
        );
        final content = height == null ? sheet : SizedBox(height: height, child: sheet);
        if (!ignoreTextScaling) return content;
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1)),
          child: content,
        );
      },
      backgroundColor: resolvedBackgroundColor,
      isDismissible: isDismissible,
      isScrollControlled: true,
      enableDrag: enableDrag,
      useSafeArea: true,
      sheetAnimationStyle: sheetAnimationStyle,
    );
  }

  static Future<T?> showCustomHeightBottomSheet<T>({
    required BuildContext context,
    required String screenName,
    Widget? child,
    Widget Function(ScrollController scrollController)? childBuilder,
    // 생략하면 child의 콘텐츠 높이를 사용한다.
    double? heightRatio,
    Color? backgroundColor,
    // false로 주면 DraggableScrollableSheet 없이 고정 높이로 렌더링한다.
    // 내부 콘텐츠가 시트 높이보다 짧아 스크롤할 여백이 없는 경우, 그 드래그가
    // DraggableScrollableSheet의 "시트 크기 줄이기" 제스처로 흡수되면서
    // 배경은 그대로인 채 콘텐츠만 아래로 밀려나다 닫히는 것처럼 보이는 문제를 피한다.
    // 기본값 true는 기존 호출부 동작을 그대로 유지한다.
    bool enableDragToResize = true,
  }) async {
    assert(heightRatio == null || (heightRatio >= 0.4 && heightRatio <= 1.0));
    assert(child != null || childBuilder != null);
    assert(childBuilder == null || heightRatio != null);
    final isResizable = childBuilder != null && enableDragToResize;
    final resolvedBackgroundColor = backgroundColor ?? context.coconutColors.surfaceBottomSheet;
    final draggableController = DraggableScrollableController();
    bool isAnimating = false;
    final sheetHeight = heightRatio == null ? null : MediaQuery.sizeOf(context).height * heightRatio;
    return showModalBottomSheet<T>(
      context: context,
      routeSettings: RouteSettings(name: screenName),
      builder: (context) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
          child:
              childBuilder == null
                  ? SizedBox(height: sheetHeight, width: MediaQuery.of(context).size.width, child: child)
                  : SizedBox(
                    height: sheetHeight,
                    width: MediaQuery.of(context).size.width,
                    child:
                        !enableDragToResize
                            ? _FixedHeightSheetBody(builder: childBuilder)
                            : DraggableScrollableSheet(
                              controller: draggableController,
                              expand: false,
                              initialChildSize: 1.0,
                              minChildSize: 0.01,
                              maxChildSize: 1.0,
                              shouldCloseOnMinExtent: true,
                              builder: (context, scrollController) {
                                void handleDragEnd() {
                                  if (isAnimating || !draggableController.isAttached) {
                                    return;
                                  }

                                  final extent = draggableController.size;
                                  const closeThreshold = 0.7;
                                  if ((extent - 1.0).abs() < 0.001) return;

                                  isAnimating = true;
                                  final animation =
                                      extent <= closeThreshold
                                          ? draggableController.animateTo(
                                            0.01,
                                            duration: const Duration(milliseconds: 180),
                                            curve: Curves.easeOut,
                                          )
                                          : draggableController.animateTo(
                                            1.0,
                                            duration: const Duration(milliseconds: 180),
                                            curve: Curves.easeOut,
                                          );

                                  animation.whenComplete(() {
                                    if (extent <= closeThreshold && context.mounted) {
                                      // Navigator.of(context).pop();
                                    }
                                    isAnimating = false;
                                  });
                                }

                                return Material(
                                  color: resolvedBackgroundColor,
                                  shape: const RoundedRectangleBorder(
                                    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: NotificationListener<ScrollNotification>(
                                    onNotification: (notification) {
                                      if (notification is ScrollEndNotification) {
                                        handleDragEnd();
                                      }
                                      return false;
                                    },
                                    // Keep the content layout stable while the sheet shrinks.
                                    // Material clips it to the current draggable height.
                                    child: OverflowBox(
                                      alignment: Alignment.topCenter,
                                      minHeight: sheetHeight,
                                      maxHeight: sheetHeight,
                                      child: childBuilder(scrollController),
                                    ),
                                  ),
                                );
                              },
                            ),
                  ),
        );
      },
      backgroundColor: isResizable ? Colors.transparent : resolvedBackgroundColor,
      elevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      clipBehavior: Clip.antiAlias,
      isScrollControlled: true,
      enableDrag: true,
      useSafeArea: true,
    );
  }

  static Future<T?> showBottomSheet_100<T>({
    required BuildContext context,
    required Widget child,
    required String screenName,
    bool enableDrag = true,
    Color? backgroundColor,
    bool isDismissible = false,
    bool isScrollControlled = true,
    bool useSafeArea = true,
    AnimationController? animationController,
    ShapeBorder? shape,
  }) async {
    return showModalBottomSheet<T>(
      context: context,
      routeSettings: RouteSettings(name: screenName),
      builder: (context) {
        return child; // child screen에서 type <T>를 반환하면 반환됩니다.
      },
      transitionAnimationController: animationController,
      backgroundColor: backgroundColor ?? context.coconutColors.surfaceBottomSheet,
      isDismissible: isDismissible,
      isScrollControlled: isScrollControlled,
      enableDrag: enableDrag,
      shape: shape,
      clipBehavior: shape == null ? Clip.none : Clip.antiAlias,
      useSafeArea: useSafeArea,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height),
    );
  }

  /// ScrollController has to be passed to child when child has a scrollView
  /// child builder is a builder for making a widget with ScrollController
  static Future<T?> showDraggableBottomSheet<T>({
    required BuildContext context,
    required Widget Function(ScrollController) childBuilder,
    required String screenName,
    double minChildSize = 0.5,
    double maxChildSize = 0.9,
    double? initialChildSize,
    bool showDragHandle = true,
    String? title,
    String? subLabel,
    TextStyle? titleTextStyle,
    bool scaleDownTitle = false,
    List<Widget>? actionList,
    Color? backgroundColor,
    bool adjustForKeyboardInset = true,
    ValueChanged<DraggableScrollableController>? onControllerReady,
  }) async {
    final resolvedBackgroundColor = backgroundColor ?? context.coconutColors.surfaceBottomSheet;
    final draggableController = DraggableScrollableController();
    onControllerReady?.call(draggableController);
    bool isAnimating = false;

    // initialChildSize가 지정되지 않은 경우에만 자동 계산
    final calculatedInitialSize = initialChildSize ?? (minChildSize <= 0.95 ? minChildSize + 0.05 : minChildSize);

    // initialChildSize가 maxChildSize를 초과하지 않도록 보장
    final finalInitialSize = calculatedInitialSize > maxChildSize ? maxChildSize : calculatedInitialSize;

    return showModalBottomSheet<T>(
      context: context,
      routeSettings: RouteSettings(name: screenName),
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      // 옆 상태 열의 샘플 띠를 비우되 일반 폰의 기존 시트 높이는 유지한다.
      useSafeArea: MediaQuery.paddingOf(context).horizontal > 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(topLeft: Radius.circular(24), topRight: Radius.circular(24)),
      ),
      builder: (context) {
        return ClipRRect(
          borderRadius: const BorderRadius.only(topLeft: Radius.circular(24), topRight: Radius.circular(24)),
          child: DraggableScrollableSheet(
            controller: draggableController,
            initialChildSize: finalInitialSize,
            minChildSize: minChildSize,
            maxChildSize: maxChildSize,
            expand: false,
            builder: (context, scrollController) {
              void handleDrag() {
                if (isAnimating || !draggableController.isAttached) return;
                final extent = draggableController.size;
                final targetExtent =
                    (extent - minChildSize).abs() < (extent - maxChildSize).abs() ? minChildSize + 0.01 : maxChildSize;

                isAnimating = true;
                draggableController
                    .animateTo(targetExtent, duration: const Duration(milliseconds: 50), curve: Curves.easeOut)
                    .whenComplete(() {
                      isAnimating = false;
                    });
              }

              return NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification is ScrollEndNotification) {
                    handleDrag();
                    return true;
                  }
                  return false;
                },
                child: Container(
                  color: resolvedBackgroundColor,
                  child: Column(
                    children: [
                      if (showDragHandle)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onVerticalDragUpdate: (details) {
                            if (!draggableController.isAttached) return;
                            final delta = -details.primaryDelta! / MediaQuery.of(context).size.height;
                            draggableController.jumpTo((draggableController.size + delta).clamp(0.0, 1.0));
                          },
                          onVerticalDragEnd: (details) {
                            handleDrag();
                          },
                          child: Container(
                            color: resolvedBackgroundColor,
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Center(
                              child: Container(
                                width: 55,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: context.coconutColors.bottomSheetHandle,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (title != null)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onVerticalDragUpdate: (details) {
                            if (!draggableController.isAttached) return;
                            final delta = -details.primaryDelta! / MediaQuery.of(context).size.height;
                            draggableController.jumpTo((draggableController.size + delta).clamp(0.0, 1.0));
                          },
                          onVerticalDragEnd: (details) {
                            handleDrag();
                          },
                          child: CoconutAppBar.build(
                            context: context,
                            onBackPressed: null,
                            customTitle:
                                scaleDownTitle
                                    ? FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        title,
                                        style:
                                            titleTextStyle ??
                                            CoconutTypography.body2_14_Bold.setColor(context.coconutColors.primaryText),
                                        maxLines: 1,
                                      ),
                                    )
                                    : Text(
                                      title,
                                      style:
                                          titleTextStyle ??
                                          CoconutTypography.body2_14_Bold.setColor(context.coconutColors.primaryText),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                    ),
                            subLabel: Text(
                              subLabel ?? '',
                              style: CoconutTypography.body3_12.setColor(context.coconutColors.secondaryText),
                            ),
                            backgroundColor: resolvedBackgroundColor,
                            showSubLabel: subLabel != null,
                            isBottom: true,
                            actionButtonList: actionList,
                          ),
                        ),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            bottom: adjustForKeyboardInset ? MediaQuery.of(context).viewInsets.bottom : 0,
                          ),
                          child: _SheetDragForwarder(
                            controller: draggableController,
                            minChildSize: minChildSize,
                            maxChildSize: maxChildSize,
                            child: childBuilder(scrollController),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  /// 드래그 가능한 바텀시트 안에 선택 가능한 리스트를 보여줍니다.
  /// 확인 버튼을 누르면 선택된 아이템 T를 반환합니다.
  /// 선택 없이 닫으면 null을 반환합니다.
  static Future<T?> showSelectableDraggableSheet<T>({
    required BuildContext context,
    required String title,
    required String screenName,
    List<T>? items,
    Object Function(T item)? getItemId,
    SelectableItemBuilder<T>? itemBuilder,
    Object? initiallySelectedId,
    String? confirmText,
    double minChildSize = 0.5,
    double maxChildSize = 0.9,
    double? initialChildSize,
    Color? backgroundColor,
    TextStyle? titleTextStyle,
    bool showSurroundings = true,
    bool allowConfirmWhenSelectionUnchanged = false,
    Widget Function(ScrollController scrollController)? childBuilder,
    bool adjustForKeyboardInset = true,
    ValueChanged<DraggableScrollableController>? onControllerReady,
  }) async {
    assert(
      childBuilder != null || (items != null && getItemId != null && itemBuilder != null),
      'Either childBuilder or items/getItemId/itemBuilder must be provided.',
    );

    return showDraggableBottomSheet<T>(
      context: context,
      title: title,
      screenName: screenName,
      minChildSize: minChildSize,
      maxChildSize: maxChildSize,
      initialChildSize: initialChildSize,
      backgroundColor: backgroundColor,
      titleTextStyle: titleTextStyle,
      adjustForKeyboardInset: adjustForKeyboardInset,
      onControllerReady: onControllerReady,
      childBuilder:
          childBuilder ??
          (scrollController) {
            return SelectableBottomSheetBody<T>(
              scrollController: scrollController,
              items: items!,
              getItemId: getItemId!,
              itemBuilder: itemBuilder!,
              initiallySelectedId: initiallySelectedId,
              confirmText: confirmText ?? t.select,
              backgroundColor: backgroundColor ?? context.coconutColors.surfaceBottomSheet,
              showSurroundings: showSurroundings,
              allowConfirmWhenSelectionUnchanged: allowConfirmWhenSelectionUnchanged,
            );
          },
    );
  }

  static Future<T?> showDraggableScrollableSheet<T>({
    required BuildContext context,
    required Widget child,
    required String screenName,
    bool enableDrag = true,
    Color? backgroundColor,
    bool isDismissible = true,
    bool isScrollControlled = true,
    bool useSafeArea = true,
    bool expand = true,
    bool snap = true,
    double initialChildSize = 1,
    double maxChildSize = 1,
    double minChildSize = 0.9001,
    double maxHeight = 0.9,
  }) async {
    var adjustedMinChildSize = minChildSize;
    if (maxHeight >= adjustedMinChildSize) {
      adjustedMinChildSize = maxHeight + 0.0001;
    }
    return showModalBottomSheet<T>(
      context: context,
      routeSettings: RouteSettings(name: screenName),
      builder: (context) {
        return DraggableScrollableSheet(
          expand: expand,
          snap: snap,
          initialChildSize: initialChildSize,
          maxChildSize: maxChildSize,
          minChildSize: adjustedMinChildSize,
          builder: (_, controller) {
            return SingleChildScrollView(
              // physics: const ClampingScrollPhysics(),
              controller: controller,
              child: child,
            );
          },
        );
      },
      backgroundColor: backgroundColor ?? context.coconutColors.surfaceBottomSheet,
      isDismissible: isDismissible,
      isScrollControlled: isScrollControlled,
      enableDrag: enableDrag,
      useSafeArea: useSafeArea,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
    );
  }
}

class _FixedHeightSheetBody extends StatefulWidget {
  const _FixedHeightSheetBody({required this.builder});

  final Widget Function(ScrollController scrollController) builder;

  @override
  State<_FixedHeightSheetBody> createState() => _FixedHeightSheetBodyState();
}

class _FixedHeightSheetBodyState extends State<_FixedHeightSheetBody> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_scrollController);
}

class SelectableBottomSheetTextItem extends StatefulWidget {
  final Widget child;
  final bool isSelected;
  final VoidCallback? onTap;
  final bool isDisabled;
  final bool reserveCheckIconSpace;
  final double verticalPadding;

  const SelectableBottomSheetTextItem({
    super.key,
    required this.child,
    required this.isSelected,
    this.onTap,
    this.isDisabled = false,
    this.reserveCheckIconSpace = false,
    this.verticalPadding = 16,
  });

  @override
  State<SelectableBottomSheetTextItem> createState() => _SelectableBottomSheetTextItemState();
}

class _SelectableBottomSheetTextItemState extends State<SelectableBottomSheetTextItem> {
  bool _isPressed = false;

  void _setPressed(bool isPressed) {
    if (!mounted) return;
    setState(() => _isPressed = isPressed);
  }

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: widget.isDisabled ? 0.5 : 1.0,
      child: Listener(
        onPointerDown: (_) => _setPressed(true),
        onPointerUp: (_) => _setPressed(false),
        onPointerCancel: (_) => _setPressed(false),
        behavior: HitTestBehavior.opaque,
        child: ShrinkAnimationButton(
          onPressed: () {
            if (widget.isDisabled) return;
            if (widget.onTap != null) widget.onTap!();
          },
          defaultColor: context.coconutColors.surfaceBottomSheet,
          pressedOverlayColor: Color.alphaBlend(
            Colors.black.withValues(alpha: 0.08),
            context.coconutColors.surfaceBottomSheet,
          ),
          borderRadius: 8,
          borderWidth: 0,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: widget.verticalPadding, horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 100),
                    opacity: _isPressed ? 0.5 : 1.0,
                    child: widget.child,
                  ),
                ),
                if (widget.isSelected || widget.reserveCheckIconSpace)
                  Container(
                    margin: const EdgeInsets.only(left: 20, right: 8),
                    width: 18,
                    height: 18,
                    child:
                        widget.isSelected
                            ? SvgPicture.asset(
                              CommonActionIconPath.check,
                              width: 16,
                              height: 16,
                              colorFilter: ColorFilter.mode(context.coconutColors.primaryText, BlendMode.srcIn),
                            ).scaleInAnimation(duration: const Duration(milliseconds: 300))
                            : null,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SelectableBottomSheetBody<T> extends StatefulWidget {
  final ScrollController? scrollController;
  final List<T> items;
  final Object Function(T item) getItemId;
  final SelectableItemBuilder<T> itemBuilder;
  final Object? initiallySelectedId;
  final String confirmText;
  final Color backgroundColor;
  final bool showSurroundings;
  final bool showConfirmButton;
  final bool allowConfirmWhenSelectionUnchanged;
  final ValueChanged<T?>? onSelectionChanged;
  final double horizontalPadding;
  final double listBottomPadding;

  const SelectableBottomSheetBody({
    super.key,
    this.scrollController,
    required this.items,
    required this.getItemId,
    required this.itemBuilder,
    this.initiallySelectedId,
    required this.confirmText,
    required this.backgroundColor,
    this.showSurroundings = true,
    this.showConfirmButton = true,
    this.allowConfirmWhenSelectionUnchanged = false,
    this.onSelectionChanged,
    this.horizontalPadding = Sizes.size16,
    this.listBottomPadding = Sizes.size16,
  });

  @override
  State<SelectableBottomSheetBody<T>> createState() => _SelectableBottomSheetBodyState<T>();
}

class _SelectableBottomSheetBodyState<T> extends State<SelectableBottomSheetBody<T>> {
  Object? _selectedId;

  bool get _hasSelectionChanged => _selectedId != widget.initiallySelectedId;

  @override
  void initState() {
    super.initState();
    _selectedId = widget.initiallySelectedId;
  }

  @override
  void didUpdateWidget(covariant SelectableBottomSheetBody<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initiallySelectedId != widget.initiallySelectedId) {
      _selectedId = widget.initiallySelectedId;
    }
  }

  @override
  Widget build(BuildContext context) {
    const buttonSpacingHeight = Sizes.size12;
    const platformButtonHeightAdjustment = 3.0;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final buttonAreaHeight =
        widget.showConfirmButton
            ? FixedBottomButton.fixedBottomButtonDefaultHeight * textScale.clamp(1.0, double.infinity) +
                platformButtonHeightAdjustment +
                buttonSpacingHeight
            : 0.0;

    return Container(
      color: widget.backgroundColor,
      child: SafeArea(
        top: false,
        child: Stack(
          children: [
            Positioned.fill(
              bottom: buttonAreaHeight,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: widget.horizontalPadding),
                child: ListView.builder(
                  controller: widget.scrollController,
                  shrinkWrap: false,
                  primary: widget.scrollController == null,
                  physics: const ClampingScrollPhysics(),
                  padding: EdgeInsets.only(bottom: widget.listBottomPadding),
                  itemCount: widget.items.length,
                  itemBuilder: (context, index) {
                    final item = widget.items[index];
                    final id = widget.getItemId(item);
                    final isSelected = _selectedId == id;

                    void handleTap() {
                      vibrateExtraLight();
                      setState(() {
                        _selectedId = _selectedId == id ? null : id;
                      });
                      widget.onSelectionChanged?.call(
                        _selectedId == null
                            ? null
                            : widget.items.firstWhere((candidate) => widget.getItemId(candidate) == _selectedId),
                      );
                    }

                    return widget.itemBuilder(context, item, isSelected, handleTap);
                  },
                ),
              ),
            ),
            if (widget.showConfirmButton)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SizedBox(
                  height: buttonAreaHeight + 5,
                  child: FixedBottomButton(
                    showSurroundings: widget.showSurroundings,
                    isVisibleAboveKeyboard: false,
                    bottomPadding: 16,
                    onButtonClicked: () {
                      final selectedItem =
                          _selectedId == null
                              ? null
                              : widget.items.firstWhere((item) => widget.getItemId(item) == _selectedId);
                      Navigator.pop(context, selectedItem);
                    },
                    isActive:
                        _selectedId != null && (widget.allowConfirmWhenSelectionUnchanged || _hasSelectionChanged),
                    text: widget.confirmText,
                    surroundingsColor: Colors.transparent,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// [CommonBottomSheets.showDraggableBottomSheet]의 스크롤되지 않는 영역(헤더 등)에서
/// 시작된 수직 드래그를 시트 크기 변경으로 전달한다.
/// 자식 중 스크롤 가능한 영역의 드래그 recognizer가 gesture arena에서 우선권을 가지므로,
/// 이 GestureDetector는 드래그를 받는 자식이 없는 영역에서만 동작한다.
class _SheetDragForwarder extends StatefulWidget {
  const _SheetDragForwarder({
    required this.controller,
    required this.minChildSize,
    required this.maxChildSize,
    required this.child,
  });

  final DraggableScrollableController controller;
  final double minChildSize;
  final double maxChildSize;
  final Widget child;

  @override
  State<_SheetDragForwarder> createState() => _SheetDragForwarderState();
}

class _SheetDragForwarderState extends State<_SheetDragForwarder> {
  bool _isAnimating = false;

  void _handleDragEnd() {
    if (_isAnimating || !widget.controller.isAttached) return;

    final extent = widget.controller.size;
    final target =
        (extent - widget.minChildSize).abs() < (extent - widget.maxChildSize).abs()
            ? widget.minChildSize + 0.01
            : widget.maxChildSize;

    _isAnimating = true;
    widget.controller.animateTo(target, duration: const Duration(milliseconds: 50), curve: Curves.easeOut).whenComplete(
      () {
        _isAnimating = false;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: (details) {
        if (!widget.controller.isAttached) return;
        final delta = -details.primaryDelta! / MediaQuery.of(context).size.height;
        widget.controller.jumpTo((widget.controller.size + delta).clamp(0.0, 1.0));
      },
      onVerticalDragEnd: (_) => _handleDragEnd(),
      child: widget.child,
    );
  }
}
