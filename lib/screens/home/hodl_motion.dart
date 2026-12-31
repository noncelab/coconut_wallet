import 'dart:async';

import 'package:coconut_wallet/constants/lottie_path.dart';
import 'package:coconut_wallet/localization/strings.g.dart' as i18n;
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/widgets.dart';
import 'package:lottie/lottie.dart';

class HodlEntrance extends StatelessWidget {
  const HodlEntrance({super.key, required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final delay = index * 60;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 460 + delay),
      curve: Interval(delay / (460 + delay), 1, curve: Curves.easeOutCubic),
      child: child,
      builder:
          (_, value, content) =>
              Transform.translate(offset: Offset(0, 16 * (1 - value)), child: Opacity(opacity: value, child: content)),
    );
  }
}

class HodlCount extends StatelessWidget {
  const HodlCount({super.key, required this.value, required this.builder});
  final int value;
  final Widget Function(int) builder;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context)) return builder(value);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 900),
      builder: (_, t, _) {
        final step = (t * 20).floor();
        return builder(value * (400 - (20 - step) * (20 - step)) ~/ 400);
      },
    );
  }
}

class HodlCoconut extends StatefulWidget {
  final bool interactive;
  const HodlCoconut({super.key, this.interactive = false});
  @override
  State<HodlCoconut> createState() => _HodlCoconutState();
}

class _HodlCoconutState extends State<HodlCoconut> {
  // The first nine rows loop over six seconds. The final three hold the greeting.
  static const idleFrames = 144, greetingFrames = 48, columns = 16;
  Timer? timer;
  int frame = 0;
  int? greeting;
  bool reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    timer?.cancel();
    reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced) {
      frame = 0;
      greeting = null;
    } else if (TickerMode.of(context)) {
      timer = Timer.periodic(const Duration(microseconds: 41667), (_) {
        setState(() {
          frame = (frame + 1) % idleFrames;
          if (greeting case final int t) {
            greeting = t + 1 >= greetingFrames ? null : t + 1;
          }
        });
      });
    }
  }

  void greet() {
    if (greeting != null) return;
    setState(() => greeting = 0);
    if (reduced) {
      timer = Timer(const Duration(milliseconds: 900), () => setState(() => greeting = null));
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Widget tile(int index, double size) => ClipRect(
    child: OverflowBox(
      alignment: Alignment.topLeft,
      minWidth: size * columns,
      maxWidth: size * columns,
      minHeight: size * 12,
      maxHeight: size * 12,
      child: Transform.translate(
        offset: Offset(-(index % columns) * size, -(index ~/ columns) * size),
        child: Image.asset('assets/images/hodl_coconut.webp', excludeFromSemantics: true),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final size = widget.interactive ? 56.0 : 40.0;
    final t = greeting;
    final mix =
        t == null
            ? 0.0
            : reduced
            ? 1.0
            : (t < 4 ? t / 4 : (greetingFrames - t) / 4).clamp(0.0, 1.0);
    final actor = RepaintBoundary(
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (mix < 1) Opacity(opacity: 1 - mix, child: tile(frame, size)),
            if (t != null) Opacity(opacity: mix, child: tile(idleFrames + (reduced ? 15 : t), size)),
          ],
        ),
      ),
    );
    if (!widget.interactive) return actor;
    return Semantics(
      button: true,
      label: i18n.t.hodl_board.greet,
      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: greet, child: actor),
    );
  }
}

class HodlLayoutCheck extends StatefulWidget {
  const HodlLayoutCheck({super.key, required this.selected, required this.color});

  final bool selected;
  final Color color;

  @override
  State<HodlLayoutCheck> createState() => _HodlLayoutCheckState();
}

class _HodlLayoutCheckState extends State<HodlLayoutCheck> with SingleTickerProviderStateMixin {
  // Only the stroke is drawn between frames 26 and 38 of check-complete.json.
  static const _start = 26 / 60;
  static const _end = 38 / 60;
  late final AnimationController _controller;
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      lowerBound: _start,
      upperBound: _end,
      value: _end,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context);
    if (_reduced) _controller.value = _end;
  }

  @override
  void didUpdateWidget(HodlLayoutCheck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == widget.selected) return;
    if (widget.selected && !_reduced) {
      _controller.forward(from: _start);
    } else {
      _controller.value = _end;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 18,
    child:
        widget.selected
            ? Transform.scale(
              scale: 1.15,
              child: Lottie.asset(
                StateLottiePath.checkComplete,
                controller: _controller,
                frameRate: FrameRate.max,
                delegates: LottieDelegates(
                  values: [
                    ValueDelegate.transformOpacity(const ['Shape Layer 1'], value: 0),
                    ValueDelegate.strokeColor(const ['Path 1', 'Stroke'], value: widget.color),
                  ],
                ),
                errorBuilder: (_, _, _) => Icon(Icons.check, size: 16, color: widget.color),
              ),
            )
            : null,
  );
}
