import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/widgets/common/icon/glow_dot.dart';
import 'package:flutter/material.dart';

/// 상태 표시 칸, 눈에 보이는 원 지름을 모두 같게 맞춘다
class PayjoinStatusMark extends StatelessWidget {
  const PayjoinStatusMark._(this._kind, {this.color, this.icon, this.diameter = 20});

  const PayjoinStatusMark.done({Color? color, double diameter = 20})
    : this._(_Kind.done, color: color, diameter: diameter);
  const PayjoinStatusMark.loading({Color? color, double diameter = 20})
    : this._(_Kind.loading, color: color, diameter: diameter);
  const PayjoinStatusMark.pending({double diameter = 20}) : this._(_Kind.pending, diameter: diameter);
  const PayjoinStatusMark.failed({double diameter = 20}) : this._(_Kind.failed, diameter: diameter);
  const PayjoinStatusMark.live({required Color color}) : this._(_Kind.live, color: color);
  const PayjoinStatusMark.icon(IconData icon, {required Color color}) : this._(_Kind.icon, color: color, icon: icon);

  @visibleForTesting
  bool get isFailed => _kind == _Kind.failed;

  static const double box = 24;

  final _Kind _kind;
  final Color? color;
  final IconData? icon;
  final double diameter;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final stroke = diameter / 10;
    final Widget mark = switch (_kind) {
      _Kind.done => Container(
        width: diameter,
        height: diameter,
        decoration: BoxDecoration(color: color ?? colors.primary, shape: BoxShape.circle),
        child: CustomPaint(painter: _CheckPainter(color: colors.background, strokeWidth: diameter * 0.15)),
      ),
      _Kind.loading => SizedBox(
        width: diameter,
        height: diameter,
        child: CircularProgressIndicator(
          strokeWidth: stroke,
          strokeAlign: CircularProgressIndicator.strokeAlignInside,
          color: color ?? colors.primaryText,
        ),
      ),
      _Kind.failed => Container(
        width: diameter,
        height: diameter,
        decoration: BoxDecoration(color: colors.danger, shape: BoxShape.circle),
        child: CustomPaint(painter: _CrossPainter(color: colors.background, strokeWidth: diameter * 0.15)),
      ),
      _Kind.pending => Container(
        width: diameter,
        height: diameter,
        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: colors.divider, width: stroke)),
      ),
      _Kind.live => GlowDot(color: color!, size: 8),
      _Kind.icon => Icon(icon, size: box, color: color),
    };
    final side = diameter > box - 4 ? box : diameter + 4;
    return SizedBox(width: side, height: side, child: Center(child: mark));
  }
}

class _CheckPainter extends CustomPainter {
  const _CheckPainter({required this.color, required this.strokeWidth});

  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final path =
        Path()
          ..moveTo(w * 0.28, w * 0.52)
          ..lineTo(w * 0.44, w * 0.68)
          ..lineTo(w * 0.73, w * 0.36);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.color != color || old.strokeWidth != strokeWidth;
}

class _CrossPainter extends CustomPainter {
  const _CrossPainter({required this.color, required this.strokeWidth});

  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final paint =
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(Offset(w * 0.34, w * 0.34), Offset(w * 0.66, w * 0.66), paint)
      ..drawLine(Offset(w * 0.66, w * 0.34), Offset(w * 0.34, w * 0.66), paint);
  }

  @override
  bool shouldRepaint(_CrossPainter old) => old.color != color || old.strokeWidth != strokeWidth;
}

enum _Kind { done, loading, pending, failed, live, icon }
