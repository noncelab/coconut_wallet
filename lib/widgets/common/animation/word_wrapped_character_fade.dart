import 'dart:async';

import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:flutter/material.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/utils/text_utils.dart';

/// Shares one animation clock across words so a line break never restarts the character sequence.
class WordWrappedCharacterFade extends StatefulWidget {
  const WordWrappedCharacterFade({
    super.key,
    required this.text,
    required this.fadeOut,
    required this.duration,
    required this.delay,
    required this.curve,
    required this.autoStart,
    required this.fadePortion,
    required this.slideDirection,
    required this.slideOffset,
    this.textStyle,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.onCompleted,
  });

  final String text;
  final bool fadeOut;
  final TextStyle? textStyle;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final Duration duration;
  final Duration delay;
  final Curve curve;
  final bool autoStart;
  final double fadePortion;
  final CoconutCharacterFadeSlideDirection slideDirection;
  final double slideOffset;
  final VoidCallback? onCompleted;

  @override
  State<WordWrappedCharacterFade> createState() => _WordWrappedCharacterFadeState();
}

class _WordWrappedCharacterFadeState extends State<WordWrappedCharacterFade> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: widget.duration)..addStatusListener((status) {
    if (status == AnimationStatus.completed) widget.onCompleted?.call();
  });
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _start();
      });
    }
  }

  @override
  void didUpdateWidget(WordWrappedCharacterFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.duration = widget.duration;
    if (widget.autoStart && (widget.text != oldWidget.text || widget.fadeOut != oldWidget.fadeOut)) _start();
  }

  void _start() {
    _delay?.cancel();
    if (widget.delay > Duration.zero) {
      _delay = Timer(widget.delay, () => _controller.forward(from: 0));
    } else {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var style = DefaultTextStyle.of(context).style.merge(widget.textStyle);
    if (MediaQuery.boldTextOf(context)) style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    final defaults = DefaultTextStyle.of(context);
    final align = widget.textAlign ?? defaults.textAlign ?? TextAlign.start;
    final overflow = widget.overflow ?? defaults.overflow;
    final fontSize = style.fontSize ?? 14;
    final chars = widget.text.characters.toList();
    final length = chars.length;
    final step = length == 0 ? 0.0 : 1 / length;
    final interval = (step * widget.fadePortion).clamp(.0001, 1.0);
    final slide = switch (widget.slideDirection) {
      CoconutCharacterFadeSlideDirection.none => 0.0,
      CoconutCharacterFadeSlideDirection.slideUp => widget.slideOffset,
      CoconutCharacterFadeSlideDirection.slideDown => -widget.slideOffset,
    };
    Widget glyph(int index) => AnimatedBuilder(
      animation: _controller,
      child: Text(chars[index], style: style, maxLines: 1, softWrap: false),
      builder: (context, child) {
        final start = index * step;
        final end = (start + interval).clamp(0.0, 1.0);
        final progress = widget.curve.transform(_controller.value);
        final reveal = ((progress - start) / (end - start)).clamp(0.0, 1.0);
        return Transform.translate(
          offset: Offset(0, widget.fadeOut ? -slide * reveal : slide * (1 - reveal)),
          child: Opacity(opacity: widget.fadeOut ? 1 - reveal : reveal, child: child),
        );
      },
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final text =
            LocaleSettings.currentLocale == AppLocale.ko
                ? TextUtils.preventLineBreakInsideWords(widget.text)
                : widget.text;
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: direction,
          textAlign: align,
          textScaler: scaler,
          locale: locale,
          maxLines: widget.maxLines ?? defaults.maxLines,
          ellipsis: overflow == TextOverflow.ellipsis ? '…' : null,
          textHeightBehavior: defaults.textHeightBehavior ?? DefaultTextHeightBehavior.maybeOf(context),
        )..layout(minWidth: constraints.minWidth, maxWidth: constraints.maxWidth);
        try {
          final lines = painter.computeLineMetrics();
          // On fitting lines keep the original separately painted glyph advances, including spaces.
          if (lines.length == 1 &&
              !painter.didExceedMaxLines &&
              scaler.scale(fontSize) == fontSize &&
              _originalGlyphsFit(chars, style, direction, locale, constraints.maxWidth)) {
            return Text.rich(
              TextSpan(
                style: style,
                children: [
                  for (var i = 0; i < length; i++)
                    WidgetSpan(
                      alignment: PlaceholderAlignment.baseline,
                      baseline: TextBaseline.alphabetic,
                      child: glyph(i),
                    ),
                ],
              ),
              textAlign: align,
              semanticsLabel: widget.text,
            );
          }
          final positioned = <Widget>[];
          var offset = 0;
          var line = 0;
          for (var i = 0; i < length; i++) {
            final c = chars[i];
            final start = text.indexOf(c, offset);
            offset = start + c.length;
            if (c.trim().isEmpty) continue;
            final boxes = painter.getBoxesForSelection(TextSelection(baseOffset: start, extentOffset: offset));
            if (boxes.isEmpty && painter.didExceedMaxLines) continue;
            final box = boxes.firstOrNull;
            // Some ligatures have no selection box for an individual character.
            final caret = box == null ? painter.getOffsetForCaret(TextPosition(offset: start), Rect.zero) : null;
            final x = box?.left ?? caret!.dx;
            final centerY = box == null ? caret!.dy + fontSize / 2 : (box.top + box.bottom) / 2;
            while (line + 1 < lines.length && centerY >= lines[line].baseline + lines[line].descent) {
              line++;
            }
            final top = lines[line].baseline - lines[line].ascent;
            positioned.add(
              Positioned(
                left: x,
                top: top,
                child: Baseline(baseline: lines[line].ascent, baselineType: TextBaseline.alphabetic, child: glyph(i)),
              ),
            );
          }
          if (painter.didExceedMaxLines && overflow == TextOverflow.ellipsis && lines.isNotEmpty) {
            final last = lines.last;
            final ellipsis = TextPainter(
              text: TextSpan(text: '…', style: style),
              textDirection: direction,
              textScaler: scaler,
              locale: locale,
            )..layout();
            final x = direction == TextDirection.ltr ? last.left + last.width - ellipsis.width : last.left;
            ellipsis.dispose();
            positioned.add(
              Positioned(
                left: x,
                top: last.baseline - last.ascent,
                child: Baseline(
                  baseline: last.ascent,
                  baselineType: TextBaseline.alphabetic,
                  child: Text('…', style: style),
                ),
              ),
            );
          }
          return Semantics(
            label: widget.text,
            excludeSemantics: true,
            child: SizedBox(
              width: painter.width,
              height: painter.height,
              child: Stack(clipBehavior: Clip.none, children: positioned),
            ),
          );
        } finally {
          painter.dispose();
        }
      },
    );
  }

  bool _originalGlyphsFit(
    List<String> chars,
    TextStyle style,
    TextDirection direction,
    Locale? locale,
    double maxWidth,
  ) {
    final painter = TextPainter(textDirection: direction, locale: locale);
    final advances = <String, double>{};
    var width = 0.0;
    try {
      for (final char in chars) {
        if (char.contains('\n') || char.contains('\r')) return false;
        width += advances.putIfAbsent(char, () {
          painter.text = TextSpan(text: char, style: style);
          painter.layout();
          return painter.width;
        });
        if (width > maxWidth) return false;
      }
      return true;
    } finally {
      painter.dispose();
    }
  }
}
