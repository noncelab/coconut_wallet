import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// 상세 화면을 옆으로 밀지 않고 기존 Hero와 페이드를 함께 되감는다.
class InteractiveHeroPageRoute extends PageRouteBuilder<void> {
  InteractiveHeroPageRoute({required String name, required WidgetBuilder builder})
    : super(
        settings: RouteSettings(name: name),
        opaque: false,
        transitionDuration: const Duration(milliseconds: 450),
        reverseTransitionDuration: const Duration(milliseconds: 400),
        pageBuilder: (context, _, __) => builder(context),
      );

  bool _dragging = false;
  NavigatorState? _gestureNavigator;

  void _update(DragUpdateDetails details, double width) {
    final delta = details.primaryDelta!;
    if (!_dragging) {
      if (delta <= 0 || !isCurrent || !popGestureEnabled || popGestureInProgress) return;
      _dragging = true;
      _gestureNavigator = navigator!..didStartUserGesture();
    }
    if (isCurrent) controller!.value -= delta / width;
  }

  void _end({double? velocity}) {
    if (!_dragging) return;
    _dragging = false;
    final motion = controller!;
    final commit = velocity != null && (velocity.abs() >= 1 ? velocity > 0 : motion.value <= 0.5);
    if (isCurrent && commit && popDisposition != RoutePopDisposition.doNotPop) {
      navigator!.pop();
    }
    // 이미 다른 경로에서 pop한 경우에는 다시 pop하지 않는다.
    if (isActive) {
      motion.animateTo(1, curve: Curves.easeOutCubic);
    } else if (motion.isAnimating) {
      motion.animateBack(0, curve: Curves.easeOutCubic);
    }
    if (motion.isAnimating) {
      motion.addStatusListener(_onSettled);
    } else {
      _stopGesture();
    }
  }

  void _onSettled(AnimationStatus status) {
    if (status == AnimationStatus.completed || status == AnimationStatus.dismissed) {
      controller?.removeStatusListener(_onSettled);
      _stopGesture();
    }
  }

  void _stopGesture() {
    final owner = _gestureNavigator;
    _gestureNavigator = null;
    if (owner != null && owner.mounted) owner.didStopUserGesture();
  }

  @override
  void dispose() {
    if (_gestureNavigator != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _stopGesture());
    }
    super.dispose();
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final width = MediaQuery.sizeOf(context).width;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Hero는 Navigator 오버레이에서 움직인다. 본문끼리는 동시에 읽히지 않게
        // 상세 내용을 먼저 걷고 그 뒤에 인사이트 화면을 드러낸다.
        AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (context, page) {
            final value = animation.value;
            final interactive = _gestureNavigator != null;
            return ColoredBox(
              color: context.coconutColors.homeBackground.withValues(
                alpha: interactive ? const Interval(0, 0.58).transform(value) : 0,
              ),
              child: Opacity(
                opacity: interactive ? const Interval(0.48, 1).transform(value) : Curves.easeOutCubic.transform(value),
                child: page,
              ),
            );
          },
        ),
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: 24,
          // 승인된 드래그는 PointerCancel도 속도 0인 종료로 전달되므로 먼저 취소한다.
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerCancel: (_) => _end(),
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              excludeFromSemantics: true,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragUpdate: (details) => _update(details, width),
              onHorizontalDragEnd: (details) => _end(velocity: details.primaryVelocity! / width),
              onHorizontalDragCancel: _end,
            ),
          ),
        ),
      ],
    );
  }
}
