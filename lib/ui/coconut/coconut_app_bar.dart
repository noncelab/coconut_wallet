import 'package:coconut_wallet/app/router/feature_entry_routes.dart';
import 'dart:ui';
import 'package:coconut_wallet/constants/icon_path.dart';

import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutUnderlinedButton;
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/coconut_icon_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:coconut_wallet/utils/system_chrome_util.dart';
import 'package:flutter_svg/flutter_svg.dart';

class CoconutAppBar {
  /// 앱바 기본 높이
  static const double defaultHeight = 56;

  static Widget _title(String title, TextStyle style, {VoidCallback? onPressed, EdgeInsets padding = EdgeInsets.zero}) {
    final fitted = LayoutBuilder(
      builder: (context, constraints) {
        final size = style.fontSize!;
        final scale = MediaQuery.textScalerOf(context).scale(size) / size;
        // At the base font size even a long wallet name stays legible and keeps its full semantics label.
        return FittedBox(
          fit: BoxFit.scaleDown,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth * (scale > 1 ? scale : 1)),
            child:
                onPressed == null
                    ? Text(title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: style)
                    : CoconutUnderlinedButton(
                      text: title,
                      textStyle: style,
                      onTap: onPressed,
                      padding: padding,
                      ellipsize: true,
                    ),
          ),
        );
      },
    );
    return onPressed == null ? Padding(padding: padding, child: fitted) : fitted;
  }

  static AppBar build({
    required BuildContext context,
    String title = '',
    EdgeInsets titlePadding = EdgeInsets.zero,
    Key? entireWidgetKey,
    Key? faucetIconKey,
    Color? backgroundColor,
    Color? foregroundColor,
    Color? leadingHighlightColor,
    SystemUiOverlayStyle? systemOverlayStyle,
    bool isBottom = false,
    bool isLeadingVisible = true,
    bool showSubLabel = false,
    bool isBackButton = false,
    bool hasBackDropFilter = false,
    double? height,
    VoidCallback? onTitlePressed,
    VoidCallback? onBackPressed,
    Widget? subLabel,
    Widget? customTitle,
    List<Widget>? actionButtonList,
  }) {
    final colors = context.coconutColors;
    final brightness = Theme.of(context).brightness;
    final resolvedForegroundColor = foregroundColor ?? colors.primaryText;
    final titleWidget =
        customTitle != null
            ? GestureDetector(onTap: onTitlePressed, child: Padding(padding: titlePadding, child: customTitle))
            : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _title(
                  title,
                  CoconutTypography.body1_16.setColor(resolvedForegroundColor),
                  padding: titlePadding,
                  onPressed: onTitlePressed,
                ),
                if (showSubLabel) ...[
                  const SizedBox(height: 3),
                  FittedBox(fit: BoxFit.scaleDown, child: subLabel ?? const SizedBox.shrink()),
                ] else
                  const SizedBox(width: 1),
              ],
            );

    final leading = _AppBarLeading(
      iconKey: faucetIconKey,
      assetName:
          (isBottom && !isBackButton) || FeatureEntryRoutes.instance.contains(ModalRoute.of(context))
              ? CommonActionIconPath.close
              : CommonNavigationIconPath.arrowBack,
      iconColor: resolvedForegroundColor,
      highlightColor: leadingHighlightColor,
      onPressed: () {
        if (onBackPressed != null) {
          onBackPressed();
          return;
        }
        Navigator.pop(context);
      },
    );

    return AppBar(
      key: entireWidgetKey,
      systemOverlayStyle:
          systemOverlayStyle ?? buildSystemBarStyle(backgroundColor: colors.background, brightness: brightness),
      toolbarHeight: height ?? (isBottom ? 60 : defaultHeight),
      title: titleWidget,
      scrolledUnderElevation: 0,
      centerTitle: true,
      automaticallyImplyLeading: false,
      backgroundColor: backgroundColor ?? Colors.transparent,
      leading: Visibility(
        visible: isLeadingVisible && Navigator.canPop(context),
        maintainAnimation: true,
        maintainState: true,
        maintainSize: true,
        child: leading,
      ),
      actions: [
        if (actionButtonList != null)
          ...actionButtonList
        else
          Visibility(visible: false, maintainSize: true, maintainState: true, maintainAnimation: true, child: leading),
        CoconutLayout.spacing_100w,
      ],
      flexibleSpace:
          hasBackDropFilter || (!isBottom && backgroundColor == null)
              ? ClipRect(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: Container(color: Colors.transparent),
                ),
              )
              : const SizedBox.shrink(),
    );
  }

  static AppBar buildWithNext({
    required String title,
    required BuildContext context,
    required VoidCallback onNextPressed,
    bool isActive = true,
    bool isBottom = false,
    bool usePrimaryActiveColor = false,
    String nextButtonTitle = '다음',
    double? height,
    Color? backgroundColor,
    Color? foregroundColor,
    VoidCallback? onBackPressed,
    List<Widget>? actionButtonList,
    EdgeInsets? padding,
  }) {
    final colors = context.coconutColors;
    final brightness = Theme.of(context).brightness;
    final resolvedForegroundColor = foregroundColor ?? colors.primaryText;

    return AppBar(
      systemOverlayStyle: buildSystemBarStyle(backgroundColor: colors.background, brightness: brightness),
      title: Padding(
        padding: padding ?? const EdgeInsets.symmetric(horizontal: 20),
        child: _title(title, CoconutTypography.heading4_18.setColor(resolvedForegroundColor)),
      ),
      centerTitle: true,
      scrolledUnderElevation: 0,
      toolbarHeight: height ?? (isBottom ? 60 : 56),
      backgroundColor: backgroundColor ?? Colors.transparent,
      leading:
          Navigator.canPop(context)
              ? _AppBarLeading(
                assetName:
                    isBottom || FeatureEntryRoutes.instance.contains(ModalRoute.of(context))
                        ? CommonActionIconPath.close
                        : CommonNavigationIconPath.arrowBack,
                iconColor: resolvedForegroundColor,
                onPressed: () {
                  if (onBackPressed != null) {
                    onBackPressed();
                    return;
                  }
                  Navigator.pop(context);
                },
              )
              : null,
      actions: [
        if (actionButtonList != null) ...actionButtonList,
        Padding(
          padding: const EdgeInsets.only(right: 16),
          child: CoconutAppBarButton(
            isActive: isActive,
            isActivePrimaryColor: usePrimaryActiveColor,
            text: nextButtonTitle,
            onPressed: onNextPressed,
          ),
        ),
      ],
      flexibleSpace:
          !isBottom && backgroundColor == null
              ? ClipRect(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: Container(color: Colors.transparent),
                ),
              )
              : const SizedBox.shrink(),
    );
  }
}

class _AppBarLeading extends StatelessWidget {
  const _AppBarLeading({
    required this.assetName,
    required this.iconColor,
    required this.onPressed,
    this.iconKey,
    this.highlightColor,
  });

  final String assetName;
  final Color iconColor;
  final VoidCallback onPressed;
  final Key? iconKey;
  final Color? highlightColor;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: CoconutAppBarActionButton(
        buttonKey: iconKey,
        tooltip:
            assetName == CommonActionIconPath.close
                ? MaterialLocalizations.of(context).closeButtonTooltip
                : MaterialLocalizations.of(context).backButtonTooltip,
        onPressed: onPressed,
        highlightColor: highlightColor,
        icon: SvgPicture.asset(
          assetName,
          width: 24,
          height: 24,
          colorFilter: ColorFilter.mode(iconColor, BlendMode.srcIn),
        ),
      ),
    );
  }
}

/// 직접 그린 헤더용 뒤로가기 버튼. All Features·바로가기로 연 화면이면 닫기(X) 버튼으로 보여 준다.
/// [CoconutAppBar]의 뒤로가기와 같은 모양이므로, 헤더 왼쪽 끝(x=0)에 두면 위치도 같아진다.
class FeatureAwareBackButton extends StatelessWidget {
  final VoidCallback onPressed;
  final Color color;

  const FeatureAwareBackButton({super.key, required this.onPressed, required this.color});

  @override
  Widget build(BuildContext context) {
    final isFeatureEntry = FeatureEntryRoutes.instance.contains(ModalRoute.of(context));
    return _AppBarLeading(
      iconKey: isFeatureEntry ? const Key('feature-aware-close-button') : null,
      assetName: isFeatureEntry ? CommonActionIconPath.close : CommonNavigationIconPath.arrowBack,
      iconColor: color,
      onPressed: onPressed,
    );
  }
}
