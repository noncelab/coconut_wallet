import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Bark Wallet 로고 크기, 색은 테마를 따름
const double arkSplashLogoSize = 88;
const double arkWelcomeLogoSize = 64;

/// 아크 지갑을 다른 앱처럼 여는 짧은 스플래시. 누른 아이콘에서 로고가 커지고, 지갑이 없으면 시작 화면 로고 자리로 옮겨 감
class ArkWalletEntrance extends StatefulWidget {
  const ArkWalletEntrance({super.key, required this.child, this.origin});

  final Widget child;

  /// 누른 아이콘의 화면 위치
  final Rect? origin;

  static Route<void> route(Widget child, {Rect? origin}) => PageRouteBuilder<void>(
    settings: const RouteSettings(name: AnalyticsScreenNames.ccosArkWalletHome),
    opaque: origin == null,
    transitionDuration: Duration(milliseconds: origin == null ? 200 : 0),
    reverseTransitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (_, _, _) => ArkWalletEntrance(origin: origin, child: child),
    transitionsBuilder: (_, animation, _, page) => FadeTransition(opacity: animation, child: page),
  );

  /// [context] 아래에서 [keys] 중 하나를 가진 위젯의 화면 위치
  static Rect? originIn(BuildContext context, Set<Key> keys) {
    Rect? found;
    void visit(Element element) {
      if (found != null) return;
      if (keys.contains(element.widget.key)) {
        final box = element.renderObject;
        if (box is RenderBox && box.hasSize && box.attached) found = box.localToGlobal(Offset.zero) & box.size;
        return;
      }
      element.visitChildElements(visit);
    }

    if (context is Element && context.mounted) context.visitChildElements(visit);
    return found;
  }

  @override
  State<ArkWalletEntrance> createState() => _ArkWalletEntranceState();
}

class _ArkWalletEntranceState extends State<ArkWalletEntrance> with SingleTickerProviderStateMixin {
  static const _grow = Duration(milliseconds: 420);
  static const _hold = Duration(milliseconds: 500);
  static const _out = Duration(milliseconds: 450);

  final GlobalKey _target = GlobalKey();
  late final bool _fromIcon = widget.origin != null && !_reduceMotionAtStart;
  late final bool _reduceMotionAtStart =
      WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;
  late final Duration _growTime = _fromIcon ? _grow : Duration.zero;
  late final Duration _total = _growTime + _hold + _out;
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: _total)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed) setState(() => _done = true);
        })
        ..forward();
  late final Animation<double> _enter = CurvedAnimation(
    parent: _controller,
    curve: Interval(0, _fraction(_growTime), curve: Curves.easeOutCubic),
  );
  late final Animation<double> _backdrop = CurvedAnimation(
    parent: _controller,
    curve: Interval(0, _fraction(_growTime) * 0.6, curve: Curves.easeOut),
  );
  late final Animation<double> _leave = CurvedAnimation(
    parent: _controller,
    curve: Interval(_fraction(_growTime + _hold), 1, curve: Curves.easeInOutCubic),
  );
  bool _done = false;

  double _fraction(Duration time) => _total == Duration.zero ? 0 : time.inMicroseconds / _total.inMicroseconds;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Rect? _targetRect(BuildContext overlay) {
    final target = _target.currentContext?.findRenderObject() as RenderBox?;
    final origin = overlay.findRenderObject() as RenderBox?;
    if (target == null || origin == null || !target.hasSize) return null;
    return origin.globalToLocal(target.localToGlobal(Offset.zero)) & target.size;
  }

  Rect? _originRect(BuildContext overlay) {
    final origin = widget.origin;
    final box = overlay.findRenderObject() as RenderBox?;
    if (origin == null || box == null || !box.hasSize) return null;
    return box.globalToLocal(origin.topLeft) & origin.size;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return ArkSplashScope(
      target: _target,
      covering: !_done,
      child: Stack(
        children: [
          AnimatedBuilder(
            animation: _backdrop,
            builder: (_, child) => Opacity(opacity: _fromIcon && _backdrop.value < 1 ? 0 : 1, child: child),
            child: widget.child,
          ),
          if (!_done)
            Positioned.fill(
              key: const Key('ark-splash'),
              child: AbsorbPointer(
                child: LayoutBuilder(
                  builder:
                      (overlay, constraints) => AnimatedBuilder(
                        animation: _controller,
                        builder: (overlay, _) {
                          final center = Rect.fromCenter(
                            center: constraints.biggest.center(Offset.zero),
                            width: arkSplashLogoSize,
                            height: arkSplashLogoSize,
                          );
                          final origin = _fromIcon ? _originRect(overlay) : null;
                          final start = origin == null ? center : Rect.lerp(origin, center, _enter.value)!;
                          final target = reduceMotion ? null : _targetRect(overlay);
                          final t = _leave.value;
                          final rect = Rect.lerp(start, target ?? center.inflate(center.width * 0.05), t)!;
                          final backdrop = (origin == null ? 1.0 : _backdrop.value) * (1 - t);
                          return Stack(
                            children: [
                              Positioned.fill(child: ColoredBox(color: colors.background.withValues(alpha: backdrop))),
                              Positioned.fromRect(
                                key: const Key('ark-splash-image'),
                                rect: rect,
                                child: Opacity(
                                  opacity: target == null ? 1 - t : 1,
                                  child: SvgPicture.asset(
                                    FeatureArkIconPath.barkWalletLogo,
                                    fit: BoxFit.contain,
                                    theme: SvgTheme(currentColor: colors.primaryText),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 스플래시가 덮고 있는 동안 시작 화면 로고를 숨기고, 그 자리를 스플래시에 알려 줌
class ArkSplashScope extends InheritedWidget {
  const ArkSplashScope({super.key, required this.target, required this.covering, required super.child});

  final GlobalKey target;
  final bool covering;

  static ArkSplashScope? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ArkSplashScope>();

  @override
  bool updateShouldNotify(ArkSplashScope oldWidget) => covering != oldWidget.covering || target != oldWidget.target;
}
