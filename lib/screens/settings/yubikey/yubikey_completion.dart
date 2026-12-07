import 'dart:async';

import 'package:coconut_design_system/coconut_design_system.dart'
    show CoconutColors, CoconutTheme, CoconutToastLevel, CoconutToastWidget, CoconutTypography;
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutToast;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show BoxHitTestResult, PaintingContext, PipelineOwner, RenderBox, RenderObjectVisitor, RenderProxyBox;

bool get _foreground {
  final state = WidgetsBinding.instance.lifecycleState;
  return state == null || state == AppLifecycleState.resumed;
}

final _activeToasts = Expando<OverlayEntry>();

bool _ordinaryToastShowing(OverlayState overlay) {
  var showing = false;
  void visit(Element element) {
    if (showing) return;
    final widget = element.widget;
    if (widget is Offstage && widget.offstage) return;
    if (CoconutToast.isToastWidget(widget) || widget is CoconutToastWidget) {
      showing = true;
      return;
    }
    element.visitChildElements(visit);
  }

  // The design-system toast API does not expose its overlay state.
  overlay.context.visitChildElements(visit);
  return showing;
}

OverlayState? _availableToastOverlay(BuildContext origin) {
  if (!origin.mounted || !_foreground || AppGuard.coverVisibleOf(origin)) return null;
  if (ModalRoute.of(origin)?.isCurrent == false) return null;
  final overlay = Navigator.of(origin, rootNavigator: true).overlay;
  if (overlay == null || _activeToasts[overlay] != null || _ordinaryToastShowing(overlay)) return null;
  return overlay;
}

/// Check availability at save time and again after the outgoing page finishes fading.
Future<void> showYubikeyCompletionToastAfterExit(
  BuildContext origin,
  String message,
  Future<void> exit, {
  bool atBottom = false,
}) async {
  if (_availableToastOverlay(origin) == null) return;
  await exit;
  if (origin.mounted) showYubikeyCompletionToast(origin, message, atBottom: atBottom);
}

/// Show a save notice only on its originating screen, without deferring it.
void showYubikeyCompletionToast(BuildContext origin, String message, {bool atBottom = false}) {
  final overlay = _availableToastOverlay(origin);
  if (overlay == null) return;
  final route = ModalRoute.of(origin);
  late final OverlayEntry entry;
  void dismiss() {
    if (_activeToasts[overlay] != entry) return;
    _activeToasts[overlay] = null;
    entry.remove();
    entry.dispose();
  }

  entry = OverlayEntry(
    builder: (context) {
      final covered = AppGuard.coverVisibleOf(context, listen: true);
      return _CompletionToastVisibility(
        canPaint:
            () =>
                origin.mounted &&
                route?.isCurrent != false &&
                _foreground &&
                !covered &&
                !_ordinaryToastShowing(overlay),
        onSuppressed: dismiss,
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
            child: Align(
              alignment: atBottom ? Alignment.bottomCenter : Alignment.topCenter,
              child: Semantics(
                liveRegion: true,
                child: _YubikeyCompletionToast(message: message, onDismiss: dismiss, atBottom: atBottom),
              ),
            ),
          ),
        ),
      );
    },
  );
  _activeToasts[overlay] = entry;
  overlay.insert(entry);
}

/// Startup keeps its acknowledgement on the start route until it can lead to home.
Future<void> showYubikeyStartupRecoveryDone(
  BuildContext context,
  WidgetBuilder builder, {
  required Future<void> Function() prepare,
  required VoidCallback onAcknowledged,
}) {
  final origin = ModalRoute.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlay = navigator.overlay!;
  final done = Completer<void>();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    maintainState: true,
    builder:
        (_) => _StartupRecoveryDone(
          origin: origin,
          navigator: navigator,
          prepare: prepare,
          dialog: builder,
          onAcknowledged: onAcknowledged,
          onClose: () {
            entry.remove();
            entry.dispose();
          },
          onDispose: () => done.complete(),
        ),
  );
  overlay.insert(entry);
  return done.future;
}

class _StartupRecoveryDone extends StatefulWidget {
  const _StartupRecoveryDone({
    required this.origin,
    required this.navigator,
    required this.prepare,
    required this.dialog,
    required this.onAcknowledged,
    required this.onClose,
    required this.onDispose,
  });

  final ModalRoute<dynamic>? origin;
  final NavigatorState navigator;
  final Future<void> Function() prepare;
  final WidgetBuilder dialog;
  final VoidCallback onAcknowledged;
  final VoidCallback onClose;
  final VoidCallback onDispose;

  @override
  State<_StartupRecoveryDone> createState() => _StartupRecoveryDoneState();
}

class _StartupRecoveryDoneState extends State<_StartupRecoveryDone> {
  late final AppLifecycleListener _lifecycle;
  bool _prepared = false;
  bool _acknowledged = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: WidgetsBinding.instance.ensureVisualUpdate);
    _checkNextFrame();
  }

  void _checkNextFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_showIfReady());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _showIfReady() async {
    if (widget.origin?.isActive == false) {
      widget.onClose();
      return;
    }
    if (!_canShow) {
      // Route, cover and toast transitions produce another frame. Resume schedules one as well.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_showIfReady());
      });
      return;
    }
    if (_acknowledged) {
      widget.onClose();
      widget.onAcknowledged();
      return;
    }
    if (!_prepared) {
      await widget.prepare();
      if (!mounted) return;
      _prepared = true;
      if (!_canShow) {
        _checkNextFrame();
        return;
      }
    }
    await widget.navigator.push(DialogRoute<void>(context: context, barrierDismissible: false, builder: widget.dialog));
    if (!mounted) return;
    _acknowledged = true;
    _checkNextFrame();
  }

  bool get _canShow =>
      _foreground &&
      widget.origin?.isCurrent != false &&
      widget.origin?.secondaryAnimation?.isDismissed != false &&
      !AppGuard.coverVisibleOf(context) &&
      (_acknowledged || !_ordinaryToastShowing(widget.navigator.overlay!));

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.onDispose();
    super.dispose();
  }
}

/// Resolves visibility after the overlay has built every toast in the frame.
class _CompletionToastVisibility extends SingleChildRenderObjectWidget {
  const _CompletionToastVisibility({required this.canPaint, required this.onSuppressed, required super.child});

  final bool Function() canPaint;
  final VoidCallback onSuppressed;

  @override
  _RenderCompletionToastVisibility createRenderObject(BuildContext context) =>
      _RenderCompletionToastVisibility(canPaint, onSuppressed);

  @override
  void updateRenderObject(BuildContext context, _RenderCompletionToastVisibility renderObject) {
    renderObject
      ..canPaint = canPaint
      ..onSuppressed = onSuppressed
      ..markNeedsPaint();
  }
}

class _RenderCompletionToastVisibility extends RenderProxyBox {
  _RenderCompletionToastVisibility(this.canPaint, this.onSuppressed);

  bool Function() canPaint;
  VoidCallback onSuppressed;
  bool _visible = false;
  bool _suppressed = false;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    CoconutToast.insertions.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    CoconutToast.insertions.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final visible = !_suppressed && canPaint();
    if (visible != _visible) {
      _visible = visible;
      markNeedsSemanticsUpdate();
    }
    if (visible) {
      super.paint(context, offset);
    } else if (!_suppressed) {
      _suppressed = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => onSuppressed());
    }
  }

  @override
  bool paintsChild(RenderBox child) => _visible && super.paintsChild(child);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      _visible && super.hitTestChildren(result, position: position);

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (_visible) super.visitChildrenForSemantics(visitor);
  }
}

/// Uses the design-system toast styling with a lifetime owned by the announcement.
class _YubikeyCompletionToast extends StatefulWidget {
  const _YubikeyCompletionToast({required this.message, required this.onDismiss, required this.atBottom});

  final String message;
  final VoidCallback onDismiss;
  final bool atBottom;

  @override
  State<_YubikeyCompletionToast> createState() => _YubikeyCompletionToastState();
}

class _YubikeyCompletionToastState extends State<_YubikeyCompletionToast> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(duration: const Duration(milliseconds: 300), vsync: this);
  late final _curve = CurvedAnimation(parent: _controller, curve: Curves.easeInOut);
  late final Timer _lifetime;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifetime = Timer(const Duration(seconds: 3), _fadeOut);
    _lifecycle = AppLifecycleListener(onInactive: widget.onDismiss);
  }

  void _fadeOut() {
    _lifetime.cancel();
    if (_controller.isAnimating) return;
    unawaited(
      _controller.forward().then((_) {
        if (mounted) widget.onDismiss();
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final brightness = CoconutTheme.brightness();
    final direction = widget.atBottom ? -1.0 : 1.0;
    return AnimatedBuilder(
      animation: _curve,
      builder:
          (_, child) => Transform.translate(
            offset: Offset(0, direction * (12 - 92 * _curve.value)),
            child: Opacity(opacity: 1 - .6 * _curve.value, child: child),
          ),
      child: GestureDetector(
        onVerticalDragUpdate: (details) {
          if (direction * (details.primaryDelta ?? 0) < -5) _fadeOut();
        },
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
          child: Container(
            width: double.maxFinite,
            margin:
                widget.atBottom ? const EdgeInsets.fromLTRB(12, 12, 12, 80) : const EdgeInsets.fromLTRB(12, 24, 12, 12),
            padding: const EdgeInsets.all(.5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: CoconutToastLevel.info.borderGradient(brightness),
              boxShadow: [
                BoxShadow(
                  color: CoconutColors.black.withValues(alpha: brightness == Brightness.dark ? .4 : .12),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 13),
              decoration: BoxDecoration(
                color: CoconutColors.onGray100(brightness),
                borderRadius: BorderRadius.circular(11.5),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 16),
                  Flexible(
                    child: Text(
                      widget.message,
                      style: CoconutTypography.body2_14.copyWith(
                        decoration: TextDecoration.none,
                        color: CoconutColors.onGray900(brightness),
                        leadingDistribution: TextLeadingDistribution.even,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _lifetime.cancel();
    _lifecycle.dispose();
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }
}
