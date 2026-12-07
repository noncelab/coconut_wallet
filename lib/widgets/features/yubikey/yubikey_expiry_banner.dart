import 'dart:async';

import 'package:coconut_design_system/coconut_design_system.dart' show CoconutTypography;
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/services/security/yubikey_expiry_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';

class YubikeyNoticeDot extends StatelessWidget {
  const YubikeyNoticeDot({super.key, required this.show, required this.child, this.top = 4, this.end = 4});

  final bool show;
  final Widget child;
  final double top;
  final double end;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      hint: show ? t.yubikey_lock.expiry.new_notice : null,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          if (show)
            PositionedDirectional(
              top: top,
              end: end,
              child: IgnorePointer(
                child: DecoratedBox(
                  key: const ValueKey('yubikey-notice-dot'),
                  decoration: BoxDecoration(color: context.coconutColors.warning, shape: BoxShape.circle),
                  child: const SizedBox.square(dimension: 8),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class YubikeyExpiryNoticeLine extends StatefulWidget {
  const YubikeyExpiryNoticeLine({super.key, required this.kind, required this.message, required this.actions});

  final YubikeyExpiryBanner kind;
  final String message;
  final List<Widget> actions;

  @override
  State<YubikeyExpiryNoticeLine> createState() => _YubikeyExpiryNoticeLineState();
}

class _YubikeyExpiryNoticeLineState extends State<YubikeyExpiryNoticeLine> {
  final _message = GlobalKey();
  final _visibility = UniqueKey();
  late final AppLifecycleListener _lifecycle;
  ModalRoute<dynamic>? _route;
  bool _visible = false;
  bool _framePending = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _afterFrame);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != _route) {
      _route?.animation?.removeStatusListener(_animationChanged);
      _route = route;
      _route?.animation?.addStatusListener(_animationChanged);
    }
    _afterFrame();
  }

  void _animationChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed) _afterFrame();
  }

  void _afterFrame() {
    if (_framePending || !mounted) return;
    _framePending = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _framePending = false;
      if (!_canMarkSeen()) return;
      final notice = context.read<YubikeyExpiryNotice?>();
      if (notice != null) unawaited(notice.markVisible(widget.kind, _canMarkSeen));
    });
    binding.ensureVisualUpdate();
  }

  bool _canMarkSeen() {
    final app = WidgetsBinding.instance.lifecycleState;
    if (!mounted ||
        !_visible ||
        (app != null && app != AppLifecycleState.resumed) ||
        _route?.isCurrent == false ||
        _route?.animation?.isCompleted == false ||
        AppGuard.coverVisibleOf(context)) {
      return false;
    }
    final label = _message.currentContext?.findRenderObject();
    if (label is! RenderBox || !label.attached || !label.hasSize) return false;
    final Object? viewport = RenderAbstractViewport.maybeOf(label);
    if (viewport is! RenderBox || !viewport.attached || !viewport.hasSize) return false;
    // The paint notification may be batched. Check the current scroll geometry again before the preference write.
    final bounds = MatrixUtils.transformRect(label.getTransformTo(viewport), Offset.zero & label.size);
    final clip = (Offset.zero & viewport.size).inflate(.5);
    return clip.intersect(bounds) == bounds && !bounds.isEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final notice = context.watch<YubikeyExpiryNotice?>();
    AppGuard.coverVisibleOf(context, listen: true);
    if (notice?.showDot == true) _afterFrame();
    final colors = context.coconutColors;
    final label = Text(
      widget.message,
      key: _message,
      style: CoconutTypography.body2_14.copyWith(color: colors.primaryText),
    );
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.warning.withValues(alpha: .45)),
        color: colors.warning.withValues(alpha: .08),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (notice != null)
            VisibilityDetector(
              key: _visibility,
              onVisibilityChanged: (info) {
                _visible = info.visibleFraction >= .99;
                if (_visible) _afterFrame();
              },
              child: label,
            )
          else
            label,
          const SizedBox(height: 4),
          Wrap(spacing: 4, children: widget.actions),
        ],
      ),
    );
  }

  @override
  void dispose() {
    VisibilityDetectorController.instance.forget(_visibility);
    _route?.animation?.removeStatusListener(_animationChanged);
    _lifecycle.dispose();
    super.dispose();
  }
}
