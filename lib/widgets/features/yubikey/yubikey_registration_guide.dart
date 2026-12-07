import 'dart:async';
import 'dart:math' as math;

import 'package:coconut_design_system/coconut_design_system.dart' show CoconutTypography, Sizes, TextColorExtension;
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_guide.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_layout.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_recovery_reveal.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';

enum _RegistrationStep { connection, code, lock }

/// Illustrates registration. The connection sheet handles live hardware progress.
class YubikeyRegistrationGuide extends StatefulWidget {
  const YubikeyRegistrationGuide({super.key});

  @override
  State<YubikeyRegistrationGuide> createState() => _YubikeyRegistrationGuideState();
}

class _YubikeyRegistrationGuideState extends State<YubikeyRegistrationGuide>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _panelHeight = 248.0;
  static const _approachEnd = 1200;
  static const _holdSeconds = 3;
  static const _holdMs = _holdSeconds * 1000;
  static const _holdFadeMs = 250;
  static const _connectionEnd = 5700;
  static const _codeEnd = _connectionEnd + 1850;
  static const _duration = _codeEnd + 1200;
  static const _sceneTransition = Duration(milliseconds: 450);
  static const _lockHold = Duration(milliseconds: 480);
  late final _isIos = defaultTargetPlatform == TargetPlatform.iOS;
  late final _timeline = AnimationController(vsync: this, duration: const Duration(milliseconds: _duration))
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) _holdLock();
    });
  Timer? _nextLoop;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateMotion();
  }

  @override
  void didChangeAccessibilityFeatures() => setState(_updateMotion);

  void _updateMotion() {
    if (yubikeyReduceMotion(context) || !TickerMode.of(context)) {
      _nextLoop?.cancel();
      _nextLoop = null;
      _timeline.stop();
    } else if (_timeline.isCompleted) {
      _holdLock();
    } else if (!_timeline.isAnimating) {
      _timeline.forward();
    }
  }

  void _holdLock() {
    _nextLoop ??= Timer(_lockHold, () {
      _nextLoop = null;
      _timeline.forward(from: 0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final reduceMotion = yubikeyReduceMotion(context);
    final palette = (
      line: colors.secondaryTextStrong,
      edge: colors.borderStrong,
      surface: colors.surface,
      accent: colors.success,
    );
    final scenes = Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: _panelHeight,
          child: DecoratedBox(
            key: const ValueKey('yubikey-registration-panel'),
            decoration: BoxDecoration(color: colors.surfaceMuted, borderRadius: BorderRadius.circular(20)),
          ),
        ),
        AnimatedBuilder(
          animation: _timeline,
          builder: (context, _) {
            final elapsed = reduceMotion ? _approachEnd.toDouble() : _timeline.value * _duration;
            final step = switch (elapsed) {
              < _connectionEnd => _RegistrationStep.connection,
              < _codeEnd => _RegistrationStep.code,
              _ => _RegistrationStep.lock,
            };
            final copy = t.yubikey_lock;
            return YubikeyFadeSwap(
              duration: reduceMotion ? Duration.zero : _sceneTransition,
              alignment: Alignment.topCenter,
              child: switch (step) {
                _RegistrationStep.connection => _connectionScene(context, elapsed, reduceMotion: reduceMotion),
                _RegistrationStep.code || _RegistrationStep.lock => Column(
                  key: ValueKey(step),
                  children: [
                    SizedBox(
                      height: _panelHeight,
                      child: Center(
                        child: ExcludeSemantics(
                          child: SizedBox(
                            width: 200,
                            height: 166,
                            child: CustomPaint(
                              painter:
                                  step == _RegistrationStep.code
                                      ? _Code(elapsed - _connectionEnd, palette)
                                      : _Lock(_ease(elapsed, _codeEnd, _duration - 210), palette),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _captionText(
                      context,
                      step == _RegistrationStep.code ? copy.recovery.write_down : copy.setup_lock_guide,
                    ),
                  ],
                ),
              },
            );
          },
        ),
      ],
    );
    return LayoutBuilder(
      builder:
          (context, constraints) =>
              SizedBox(height: _panelHeight + 12 + _footerHeight(context, constraints.maxWidth), child: scenes),
    );
  }

  double _footerHeight(BuildContext context, double width) {
    final copy = t.yubikey_lock;
    final slotWidth = (width - Sizes.size16) / 2;
    final style = CoconutTypography.body2_14_Bold;
    double caption(String label, double width) => measureYubikeyText(context, label, style, width).height;
    final nfc = _isIos ? copy.ios_nfc_guide : copy.nfc_placement;
    return [
      caption(nfc, slotWidth) + 8 + _NfcHoldTimer.heightFor(context, slotWidth),
      caption(copy.usb_c_guide, slotWidth),
      caption(copy.recovery.write_down, width),
      caption(copy.setup_lock_guide, width),
    ].reduce(math.max);
  }

  Widget _connectionScene(BuildContext context, double elapsed, {required bool reduceMotion}) {
    final copy = t.yubikey_lock;
    final nfcCaption = _isIos ? copy.ios_nfc_guide : copy.nfc_placement;
    final approach = Curves.easeInOutCubic.transform((elapsed / _approachEnd).clamp(0, 1));
    final heldMs = elapsed - _approachEnd;
    final remaining = 1 - (heldMs / _holdMs).clamp(0.0, 1.0);
    final holding = heldMs >= 0 && remaining > 0;
    final fade = (math.min(heldMs, _holdMs - heldMs) / _holdFadeMs).clamp(0.0, 1.0);
    final timerOpacity = reduceMotion ? 1.0 : .9 * fade + .1 * Curves.easeInOutCubic.transform(fade);

    Widget connectionColumn({required bool nfc, required String caption}) => Expanded(
      child: Column(
        children: [
          SizedBox(
            height: _panelHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 16),
              child: Center(
                child: YubikeyConnectionIllustration(
                  key: ValueKey(nfc ? 'yubikey-registration-nfc' : 'yubikey-registration-usb'),
                  nfcNearTop: _isIos,
                  showApproach: true,
                  contactHighlight: !nfc && holding ? .32 * math.sin(math.pi * remaining) : 0,
                  frame: () => (nfc: nfc, approach: approach),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _captionText(context, caption),
          if (nfc)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: IgnorePointer(
                ignoring: timerOpacity == 0,
                child: Opacity(
                  opacity: timerOpacity,
                  child: Center(
                    child: _NfcHoldTimer(remaining: remaining, seconds: math.max(1, (_holdSeconds * remaining).ceil())),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return Semantics(
      key: const ValueKey(_RegistrationStep.connection),
      container: true,
      excludeSemantics: true,
      label: '$nfcCaption, ${copy.nfc_hold_guide}, ${copy.connection_or} ${copy.usb_c_guide}',
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          connectionColumn(nfc: true, caption: nfcCaption),
          SizedBox(
            height: _panelHeight,
            child: VerticalDivider(
              width: Sizes.size16,
              indent: Sizes.size24,
              endIndent: Sizes.size24,
              color: context.coconutColors.dividerStrong,
            ),
          ),
          connectionColumn(nfc: false, caption: copy.usb_c_guide),
        ],
      ),
    );
  }

  Widget _captionText(BuildContext context, String text) => Text(
    text,
    textAlign: TextAlign.center,
    style: CoconutTypography.body2_14_Bold.setColor(context.coconutColors.primaryText),
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _nextLoop?.cancel();
    _timeline.dispose();
    super.dispose();
  }
}

class _NfcHoldTimer extends StatelessWidget {
  const _NfcHoldTimer({required this.remaining, required this.seconds});

  final double remaining;
  final int seconds;
  static const _dial = 36.0;
  static const _spacing = 8.0;
  static const _runSpacing = 4.0;

  static double heightFor(BuildContext context, double width) {
    final label = measureYubikeyText(context, t.yubikey_lock.nfc_hold_guide, CoconutTypography.body2_14, width);
    return _dial + _spacing + label.width <= width ? math.max(_dial, label.height) : _dial + _runSpacing + label.height;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: _spacing,
      runSpacing: _runSpacing,
      children: [
        ExcludeSemantics(
          child: SizedBox.square(
            dimension: _dial,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    key: const ValueKey('yubikey-nfc-hold-ring'),
                    painter: _NfcHoldRing(remaining, colors.borderStrong, colors.success),
                  ),
                ),
                // The localised label stays at the user's text scale. Only the dial numeral is fixed.
                Text(
                  '$seconds',
                  textScaler: TextScaler.noScaling,
                  style: CoconutTypography.body2_14_Bold.setColor(colors.primaryText),
                ),
              ],
            ),
          ),
        ),
        Text(
          t.yubikey_lock.nfc_hold_guide,
          textAlign: TextAlign.center,
          style: CoconutTypography.body2_14.setColor(colors.primaryText),
        ),
      ],
    );
  }
}

class _NfcHoldRing extends CustomPainter {
  const _NfcHoldRing(this.remaining, this.track, this.accent);

  final double remaining;
  final Color track;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 1.5;
    canvas.drawCircle(center, radius, _line(track, 2));
    if (remaining > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        2 * math.pi * remaining,
        false,
        _line(accent, 2),
      );
    }
  }

  @override
  bool shouldRepaint(_NfcHoldRing old) => old.remaining != remaining || old.track != track || old.accent != accent;
}

typedef _DiagramPalette = ({Color line, Color edge, Color surface, Color accent});

double _ease(double ms, int start, int end) =>
    Curves.easeOutCubic.transform(((ms - start) / (end - start)).clamp(0, 1));

Paint _fill(Color color) => Paint()..color = color;
Paint _line(Color color, [double width = 1.5]) =>
    Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

RRect _rounded(Rect rect, double radius) => RRect.fromRectAndRadius(rect, Radius.circular(radius));

void _panel(Canvas canvas, Rect rect, double radius, Color surface, Color edge) {
  final shape = _rounded(rect, radius);
  canvas.drawRRect(shape, _fill(surface));
  canvas.drawRRect(shape, _line(edge));
}

void _fit(Canvas canvas, Size size, double width, double height) {
  final scale = math.min(size.width / width, size.height / height);
  canvas.translate((size.width - scale * width) / 2, (size.height - scale * height) / 2);
  canvas.scale(scale);
}

class _Code extends CustomPainter {
  const _Code(this.elapsedMs, this.colors);
  final double elapsedMs;
  final _DiagramPalette colors;
  static const _sample = ['A0B1', '2C3D', '4E5F', '6071', '82A3', 'B4C5', 'D6E7', 'F809'];

  @override
  void paint(Canvas canvas, Size size) {
    _fit(canvas, size, 112, 110);
    for (final (index, group) in _sample.indexed) {
      final (text, settled) = rollYubikeyRecoveryGroup(group, index, elapsedMs);
      final cell = Rect.fromLTWH(10 + 48.0 * (index % 2), 13 + 22.0 * (index ~/ 2), 44, 18);
      _panel(canvas, cell, 5, colors.surface, colors.edge);
      _caption(canvas, text, cell.center, settled ? colors.line : colors.edge, 10);
    }
  }

  @override
  bool shouldRepaint(_Code old) => old.elapsedMs != elapsedMs || old.colors != colors;
}

class _Lock extends CustomPainter {
  const _Lock(this.progress, this.colors);
  final double progress;
  final _DiagramPalette colors;

  @override
  void paint(Canvas canvas, Size size) {
    _fit(canvas, size, 112, 110);
    final edge = Color.lerp(colors.line, colors.accent, progress)!;
    canvas.save();
    canvas.translate(11 * (1 - progress), -4 * (1 - progress));
    canvas.drawRRect(_rounded(const Rect.fromLTWH(39, 22, 34, 43), 16), _line(edge, 2.3));
    canvas.restore();
    _panel(canvas, const Rect.fromLTWH(28, 51, 56, 37), 8, colors.surface, edge);
    final tick =
        Path()
          ..moveTo(46, 69)
          ..lineTo(53, 76)
          ..lineTo(67, 63);
    final stroke = tick.computeMetrics().first;
    canvas.drawPath(stroke.extractPath(0, stroke.length * progress), _line(edge, 2.3));
  }

  @override
  bool shouldRepaint(_Lock old) => old.progress != progress || old.colors != colors;
}

void _caption(Canvas canvas, String text, Offset center, Color color, double size) {
  final label = TextPainter(
    text: TextSpan(text: text, style: yubikeyRecoveryCodeStyle.copyWith(fontSize: size, color: color)),
    textDirection: TextDirection.ltr,
  )..layout();
  label.paint(canvas, center - Offset(label.width / 2, label.height / 2));
  label.dispose();
}
