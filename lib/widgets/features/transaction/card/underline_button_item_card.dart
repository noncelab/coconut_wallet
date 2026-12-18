import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/widgets/common/buttons/custom_underlined_button.dart';
import 'package:flutter/material.dart';

class UnderlineButtonItemCard extends StatelessWidget {
  final String label;
  final Widget child;
  final String? underlineButtonLabel;
  final VoidCallback? onTapUnderlineButton;
  final bool? showDivider;
  final bool isFirst;

  const UnderlineButtonItemCard({
    super.key,
    required this.label,
    required this.child,
    this.underlineButtonLabel,
    this.onTapUnderlineButton,
    this.showDivider = true,
    this.isFirst = false,
  });

  @override
  Widget build(BuildContext context) {
    // The space below a divider belongs to the following header's tap target.
    // This keeps all painted baselines in place while giving the button a full 48dp.
    final divider = Divider(color: context.coconutColors.divider);
    final leadingSpace = isFirst ? CoconutLayout.spacing_800h.height! : 12 + (DividerTheme.of(context).space ?? 16) / 2;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(context, leadingSpace),
          CoconutLayout.spacing_100h,
          child,
          CoconutLayout.spacing_300h,
          if (showDivider == true)
            Align(alignment: Alignment.topCenter, heightFactor: .5, child: divider)
          else
            CoconutLayout.spacing_300h,
        ],
      ),
    );
  }

  Widget _header(BuildContext context, double leadingSpace) {
    final style = CoconutTypography.body2_14.copyWith(color: context.coconutColors.secondaryText, height: 1);
    final title = Padding(padding: EdgeInsets.only(top: leadingSpace), child: Text(label, style: style));
    if (underlineButtonLabel == null) return title;
    final action = underlineButtonLabel!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        );
        double widthOf(String text, TextStyle style) {
          var effective = DefaultTextStyle.of(context).style.merge(style);
          if (MediaQuery.boldTextOf(context)) effective = effective.copyWith(fontWeight: FontWeight.bold);
          painter.text = TextSpan(text: text, style: effective);
          painter.layout();
          return painter.width;
        }

        const gap = CoconutLayout.spacing_100w;
        const horizontalPadding = 8.0;
        final fits =
            widthOf(label, style) +
                gap.width! +
                widthOf(action, CoconutTypography.body3_12.copyWith(height: 1)) +
                2 * horizontalPadding <=
            constraints.maxWidth;
        painter.dispose();
        final button = CustomUnderlinedButton(
          text: action,
          ensureMinTouchHeight: true,
          onTap: onTapUnderlineButton ?? () {},
          padding: EdgeInsets.fromLTRB(horizontalPadding, 8 + (fits ? leadingSpace : 0), horizontalPadding, 8),
        );
        if (fits) return Row(children: [Expanded(child: title), gap, button]);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, button]);
      },
    );
  }
}
