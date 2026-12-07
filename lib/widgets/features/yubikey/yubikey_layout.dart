import 'package:flutter/widgets.dart';

Size measureYubikeyText(BuildContext context, String text, TextStyle style, double width) {
  final defaults = DefaultTextStyle.of(context);
  final painter = TextPainter(
    text: TextSpan(text: text, style: defaults.style.merge(style)),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
    textHeightBehavior: defaults.textHeightBehavior ?? DefaultTextHeightBehavior.maybeOf(context),
  )..layout(maxWidth: width);
  final size = painter.size;
  painter.dispose();
  return size;
}
