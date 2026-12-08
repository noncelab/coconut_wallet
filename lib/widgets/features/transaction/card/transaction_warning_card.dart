import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';

class TransactionWarningCard extends StatelessWidget {
  const TransactionWarningCard({
    super.key,
    required this.message,
    this.backgroundColor,
    this.foregroundColor,
    this.contentBuilder,
  });

  final String message;
  final Color? backgroundColor;
  final Color? foregroundColor;

  /// Lays out actions against the end of the longest visible line of the message.
  final Widget Function(BuildContext context, Widget message, double textEndInset)? contentBuilder;
  static const verticalPadding = 14.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final foreground = foregroundColor ?? colors.dangerText;
    final style = CoconutTypography.body2_14.setColor(foreground);
    final buildContent = contentBuilder;
    final icon = SvgPicture.asset(
      CommonStateIconPath.triangleWarning,
      colorFilter: ColorFilter.mode(foreground, BlendMode.srcIn),
    );
    return Container(
      width: MediaQuery.sizeOf(context).width,
      padding: EdgeInsets.symmetric(
        horizontal: CoconutLayout.defaultPadding,
        vertical: contentBuilder == null ? verticalPadding : 0,
      ),
      decoration: BoxDecoration(
        color: backgroundColor ?? colors.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(CoconutStyles.radius_200),
      ),
      child: Row(
        crossAxisAlignment: contentBuilder == null ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          if (contentBuilder == null)
            icon
          else
            Padding(
              padding: const EdgeInsets.only(top: verticalPadding),
              child: SizedBox(
                height: MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!,
                child: Center(child: icon),
              ),
            ),
          CoconutLayout.spacing_200w,
          Expanded(
            child: DefaultTextStyle.merge(
              style: style,
              child:
                  buildContent == null
                      ? Text(message)
                      : LayoutBuilder(
                        builder: (textContext, constraints) {
                          final bodyStyle = DefaultTextStyle.of(textContext).style;
                          final textWidth = TextPainter.computeWidth(
                            text: TextSpan(
                              text: message,
                              style:
                                  MediaQuery.boldTextOf(textContext)
                                      ? bodyStyle.copyWith(fontWeight: FontWeight.bold)
                                      : bodyStyle,
                            ),
                            textDirection: Directionality.of(textContext),
                            locale: Localizations.maybeLocaleOf(textContext),
                            textScaler: MediaQuery.textScalerOf(textContext),
                            maxWidth: constraints.maxWidth,
                            textWidthBasis: TextWidthBasis.longestLine,
                          );
                          return buildContent(
                            context,
                            Text(message, textWidthBasis: TextWidthBasis.longestLine),
                            constraints.maxWidth - textWidth,
                          );
                        },
                      ),
            ),
          ),
        ],
      ),
    );
  }
}
