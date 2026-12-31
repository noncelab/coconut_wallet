import 'dart:math' as math;

import 'package:coconut_design_system/coconut_design_system.dart' show CoconutTypography;
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

/// Daily balances on the HODL board. Touch and keyboard navigation use the
/// same five-unit horizontal inset as the line and its endpoint.
class HodlPlot extends StatefulWidget {
  final List<int> values;
  final DateTime start;
  final bool fiat;

  final String Function(int)? formatCoin;

  const HodlPlot({super.key, this.formatCoin, required this.values, required this.start, required this.fiat});

  @override
  State<HodlPlot> createState() => _HodlPlotState();
}

class _HodlPlotState extends State<HodlPlot> {
  final _focus = FocusNode();
  NumberFormat get _format => NumberFormat.decimalPattern(LocaleSettings.currentLocale.languageCode);
  int? _index;
  int get _last => widget.values.length - 1;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(HodlPlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.start != widget.start ||
        oldWidget.fiat != widget.fiat ||
        oldWidget.values.length != widget.values.length) {
      _index = null;
    }
  }

  void _select(int? index) {
    if (index != _index) setState(() => _index = index);
  }

  void _inspect(double dx, double width) {
    if (width <= 0) return;
    final ratio = ((dx / width * 320 - 5) / 310).clamp(0.0, 1.0);
    _select((ratio * _last).round());
  }

  KeyEventResult _move(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => 0,
    };
    if (direction == 0) return KeyEventResult.ignored;
    _select(((_index ?? _last) + direction).clamp(0, _last));
    return KeyEventResult.handled;
  }

  String _date(int index) {
    final start = widget.start;
    final date = DateTime(start.year, start.month, start.day + index);
    return DateFormat(t.hodl_board.metrics.short_date_pattern, 'en_US').format(date);
  }

  String _tip(int index) {
    final raw = widget.values[index];
    final value = _format.format(raw);
    final strings = t.hodl_board.metrics;
    final formatted = widget.fiat ? '$value${strings.krw_suffix}' : widget.formatCoin?.call(raw) ?? '$value sats';
    return '${_date(index)} ${index == _last ? strings.live : strings.close_price} · $formatted';
  }

  @override
  Widget build(BuildContext context) {
    if (widget.values.isEmpty) return const SizedBox.shrink();
    final index = _index ?? _last;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      slider: true,
      label: t.hodl_board.metrics.plot_label,
      value: _tip(index),
      onDecrease: index > 0 ? () => _select(index - 1) : null,
      decreasedValue: index > 0 ? _tip(index - 1) : null,
      onIncrease: index < _last ? () => _select(index + 1) : null,
      increasedValue: index < _last ? _tip(index + 1) : null,
      child: Focus(
        focusNode: _focus,
        onKeyEvent: _move,
        onFocusChange: (hasFocus) {
          if (!hasFocus && mounted) _select(null);
        },
        child: TapRegion(
          onTapOutside: (_) => _select(null),
          child: LayoutBuilder(
            builder: (context, bounds) {
              void show(Offset p) => _inspect(p.dx, bounds.maxWidth);
              return MouseRegion(
                cursor: SystemMouseCursors.precise,
                onHover: (event) => show(event.localPosition),
                onExit: (_) => _select(null),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTapDown: (details) => show(details.localPosition),
                  onTap: _focus.requestFocus,
                  onTapCancel: () => _select(null),
                  onHorizontalDragStart: (details) => show(details.localPosition),
                  onHorizontalDragUpdate: (details) => show(details.localPosition),
                  child: ExcludeSemantics(child: _plot(index, reduce)),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _plot(int index, bool reduce) => Column(
    children: [
      SizedBox(
        height: 100,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            TweenAnimationBuilder<double>(
              key: ValueKey((widget.start, widget.fiat, _last)),
              tween: Tween(begin: 0.0, end: 1.0),
              duration: reduce ? Duration.zero : const Duration(milliseconds: 950),
              curve: Curves.easeOutCubic,
              builder:
                  (_, t, _) =>
                      CustomPaint(painter: _DailyLine(widget.values, widget.fiat, _index, _index == null ? t : 1)),
            ),
            if (_index != null)
              CustomSingleChildLayout(
                delegate: _TipPosition(_last == 0 ? 1 : index / _last),
                child: Container(
                  decoration: BoxDecoration(color: const Color(0xfff7f7f8), borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _tip(index),
                      style: CoconutTypography.body3_12_Bold.copyWith(color: const Color(0xff141318)),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 1, 2, 6),
        child: Row(
          mainAxisAlignment: _last == 0 ? MainAxisAlignment.end : MainAxisAlignment.spaceBetween,
          children: [
            for (final i in {for (int n = 0; n <= 4; n++) (_last * n / 4).round()})
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _date(i),
                    style: CoconutTypography.caption_10_Number.copyWith(color: const Color(0xffb2b1b9), height: 1.8),
                  ),
                ),
              ),
          ],
        ),
      ),
    ],
  );
}

class _TipPosition extends SingleChildLayoutDelegate {
  final double ratio;
  const _TipPosition(this.ratio);
  @override
  Offset getPositionForChild(Size size, Size childSize) =>
      Offset((size.width * ratio - childSize.width / 2).clamp(0.0, size.width - childSize.width), 1);
  @override
  bool shouldRelayout(_TipPosition oldDelegate) => ratio != oldDelegate.ratio;
}

class _DailyLine extends CustomPainter {
  final List<int> values;
  final bool fiat;
  final int? selected;
  final double reveal;
  const _DailyLine(this.values, this.fiat, this.selected, this.reveal);

  @override
  void paint(Canvas canvas, Size size) {
    final low = values.reduce(math.min), high = values.reduce(math.max);
    final color = fiat ? const Color(0xff91c7ff) : const Color(0xffdaff51);
    final last = values.length - 1;
    double x(int i) => size.width * (5 + 310 * (last == 0 ? 1 : i / last)) / 320;
    double y(int i) => size.height * (low == high ? 55 : 92 - 77 * (values[i] - low) / (high - low)) / 108;
    final dashed = Paint()..color = const Color(0x1cffffff);
    for (final level in [16, 54, 92]) {
      final dy = level * size.height / 108;
      for (double dx = 4; dx < size.width - 4; dx += 6) {
        canvas.drawLine(Offset(dx, dy), Offset(dx + 2, dy), dashed);
      }
    }
    final path = Path()..moveTo(size.width * 5 / 320, y(0));
    if (last == 0) path.lineTo(x(0), y(0));
    for (int i = 1; i <= last; i++) {
      if (!fiat) path.lineTo(x(i), y(i - 1));
      path.lineTo(x(i), y(i));
    }
    canvas.save();
    if (reveal < 1) canvas.clipRect(Rect.fromLTWH(0, 0, size.width * reveal, size.height));
    final fill =
        Path.from(path)
          ..lineTo(x(last), size.height)
          ..lineTo(size.width * 5 / 320, size.height)
          ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .2), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.7
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    final end = Offset(x(last), y(last));
    canvas.drawCircle(end, 9, Paint()..color = color.withValues(alpha: .15));
    canvas.drawCircle(end, 4.2, Paint()..color = color);
    canvas.restore();
    if (selected case final int index) {
      dashed.color = const Color(0x88ffffff);
      final dx = x(index);
      for (double dy = 0; dy < size.height - 2; dy += 6) {
        canvas.drawLine(Offset(dx, dy), Offset(dx, dy + 3), dashed);
      }
    }
  }

  @override
  bool shouldRepaint(_DailyLine oldDelegate) =>
      selected != oldDelegate.selected ||
      reveal != oldDelegate.reveal ||
      fiat != oldDelegate.fiat ||
      !listEquals(values, oldDelegate.values);
}
