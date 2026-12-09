import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart'
    show safetyReduceMotion, whenRouteSettled;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 첫 등장은 본문과 함께 끝내고, 후광은 마크가 보이는 동안만 반복한다.
class CarePlusMotion extends StatefulWidget {
  const CarePlusMotion({
    super.key,
    required this.duration,
    required this.builder,
    this.period,
    this.layout,
    this.onEnter,
    this.initiallyComplete = false,
  });

  final bool initiallyComplete;
  final Duration duration;
  final Duration? period;
  final Widget Function(Animation<double> arrival, Animation<double> phase) builder;
  final Widget Function(Animation<double> arrival, Widget mark)? layout;
  final VoidCallback? onEnter;

  @override
  State<CarePlusMotion> createState() => _CarePlusMotionState();
}

class _CarePlusMotionState extends State<CarePlusMotion> with TickerProviderStateMixin, WidgetsBindingObserver {
  final _mark = GlobalKey();
  late final _arrival = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: widget.initiallyComplete ? 1 : 0,
  )..addStatusListener(_arrivalChanged);
  late final _phase = widget.period == null ? null : AnimationController(vsync: this, duration: widget.period);
  ScrollPosition? _scroll;
  VoidCallback? _cancelSettle;
  bool _settled = false;
  bool _entered = false;
  bool _current = false;
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.sizeOf(context);
    _reduced = safetyReduceMotion(context);
    _current = TickerMode.of(context) && ModalRoute.isCurrentOf(context) != false;
    if (_reduced) _phase?.value = 0;
    if (_reduced || !_foreground || (_settled && !_current)) _finishWithoutMotion();
    _cancelSettle ??= whenRouteSettled(context, () {
      _settled = true;
      _measure();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  bool get _foreground => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  void _arrivalChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_reduced) _measure();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
      WidgetsBinding.instance.ensureVisualUpdate();
    } else {
      _finishWithoutMotion();
    }
  }

  void _finishWithoutMotion() {
    _phase?.stop();
    if (!_arrival.isCompleted) _arrival.value = 1;
  }

  void _measure() {
    if (!mounted || !_settled) return;
    if (!_current || !_foreground) {
      _finishWithoutMotion();
      return;
    }
    final mark = _mark.currentContext;
    final box = mark?.findRenderObject();
    if (mark == null || box is! RenderBox || !box.hasSize || !box.attached) return;
    final scroll = Scrollable.maybeOf(mark)?.position;
    if (!identical(scroll, _scroll)) {
      _scroll?.removeListener(_measure);
      _scroll = scroll?..addListener(_measure);
    }
    if (scroll != null && scroll.hasViewportDimension && scroll.hasPixels) {
      final top = RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset - scroll.pixels;
      if (top + box.size.height <= 0 || top >= scroll.viewportDimension) {
        _finishWithoutMotion();
        return;
      }
    }
    if (!_entered) {
      _entered = true;
      widget.onEnter?.call();
    }
    if (_reduced) return;
    if (!_arrival.isCompleted) {
      if (!_arrival.isAnimating) _arrival.forward();
    } else if (_phase != null && !_phase.isAnimating) {
      _phase.repeat();
    }
  }

  @override
  Widget build(BuildContext context) {
    final arrival = _arrival.view;
    final mark = RepaintBoundary(
      key: _mark,
      child: widget.builder(arrival, _phase?.view ?? const AlwaysStoppedAnimation(0.0)),
    );
    return widget.layout?.call(arrival, mark) ?? mark;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelSettle?.call();
    _scroll?.removeListener(_measure);
    _arrival.dispose();
    _phase?.dispose();
    super.dispose();
  }
}
