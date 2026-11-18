import 'package:coconut_design_system/coconut_design_system.dart' show CoconutColors;
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:flutter/material.dart';

typedef YubikeyConnectionFrame = ({bool nfc, double approach});

/// The flat phone and key illustration used by the connection sheet and setup guide.
class YubikeyConnectionIllustration extends StatelessWidget {
  const YubikeyConnectionIllustration({
    super.key,
    required this.frame,
    this.contactHighlight = 0,
    this.nfcNearTop = false,
    this.showApproach = false,
  });

  final YubikeyConnectionFrame Function() frame;
  final double contactHighlight;
  final bool nfcNearTop;
  final bool showApproach;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return ExcludeSemantics(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 358),
        child: AspectRatio(
          aspectRatio: 358 / 250,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _ConnectionPainter(
                contactHighlight: contactHighlight,
                scene: frame,
                nfcNearTop: nfcNearTop,
                showApproach: showApproach,
                surface: colors.surfaceBottomSheet,
                line: colors.secondaryText,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ConnectionPainter extends CustomPainter {
  _ConnectionPainter({
    required this.contactHighlight,
    required this.scene,
    required this.nfcNearTop,
    required this.showApproach,
    required this.surface,
    required this.line,
  });

  static const _centerX = 179.0;
  static const _gold = CoconutColors.yellow;
  final YubikeyConnectionFrame Function() scene;
  final bool nfcNearTop;
  final bool showApproach;
  final double contactHighlight;
  final Color surface;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = scene();
    canvas.save();
    canvas.scale(size.width / 358);
    canvas.clipRect(const Rect.fromLTWH(0, 0, 358, 250));
    if (frame.nfc) {
      _paintNfc(canvas, frame);
    } else {
      _paintUsb(canvas, frame);
    }
    canvas.restore();
  }

  void _outline(Canvas canvas, RRect shape) {
    canvas.drawRRect(shape, Paint()..color = surface);
    canvas.drawRRect(shape, _stroke(line));
  }

  RRect _rounded(double left, double top, double right, double bottom, double radius) =>
      RRect.fromLTRBR(left, top, right, bottom, Radius.circular(radius));

  Paint _stroke(Color color) =>
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6;

  void _paintUsb(Canvas canvas, YubikeyConnectionFrame frame) {
    final port = showApproach ? 106.0 : 146.0;
    final top = port - 16 + 46 * (1 - frame.approach);
    canvas.clipRect(const Rect.fromLTRB(0, 8, 358, 250));
    _paintKey(canvas, _centerX, top);
    _outline(canvas, _rounded(_centerX - 66, -200, _centerX + 66, port, 24));
    canvas.drawRRect(_rounded(_centerX - 13, port - 4.5, _centerX + 13, port + .5, 2.5), Paint()..color = line);
    if (contactHighlight > 0) {
      final pad = Offset(_centerX, top + 50);
      canvas.drawCircle(pad, 19, _stroke(_gold.withValues(alpha: contactHighlight)));
      canvas.drawCircle(pad, 24, _stroke(_gold.withValues(alpha: contactHighlight * .35)));
    }
  }

  void _paintNfc(Canvas canvas, YubikeyConnectionFrame frame) {
    _outline(canvas, _rounded(_centerX - 66, 8, _centerX + 66, 242, 24));
    const lens = Offset(_centerX - 40, 34);
    canvas.drawCircle(lens, 11, _stroke(line));
    canvas.drawCircle(lens, 5, Paint()..color = line);
    canvas.drawCircle(const Offset(_centerX - 18, 28), 2.5, Paint()..color = line);
    final gap = 1 - frame.approach;
    _paintKey(canvas, _centerX + 146 * gap, (nfcNearTop ? 19 : 61) + 44 * gap);
  }

  void _paintKey(Canvas canvas, double x, double top) {
    _outline(canvas, _rounded(x - 11, top, x + 11, top + 20, 4));
    _outline(canvas, _rounded(x - 24, top + 16, x + 24, top + 112, 10));
    final pad = Offset(x, top + 50);
    canvas.drawCircle(pad, 12, Paint()..color = _gold);
    canvas.drawCircle(pad, 12, _stroke(Color.lerp(_gold, Colors.black, .28)!));
    canvas.drawCircle(Offset(x, top + 96), 6, _stroke(line));
  }

  @override
  bool shouldRepaint(_ConnectionPainter oldDelegate) => true;
}
