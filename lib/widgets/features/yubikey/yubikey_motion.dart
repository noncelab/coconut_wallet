import 'package:flutter/widgets.dart';

bool yubikeyReduceMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ||
    MediaQuery.accessibleNavigationOf(context) ||
    View.of(context).platformDispatcher.accessibilityFeatures.reduceMotion;

const yubikeyRetryNoticeFade = Duration(milliseconds: 360);

Widget _fadeInput({required double opacity, required Widget child}) => ExcludeFocus(
  excluding: opacity == 0,
  child: ExcludeSemantics(excluding: opacity == 0, child: IgnorePointer(ignoring: opacity == 0, child: child)),
);

class YubikeyOpacity extends StatelessWidget {
  const YubikeyOpacity({super.key, required this.opacity, required this.child});

  final double opacity;
  final Widget child;

  @override
  Widget build(BuildContext context) => _fadeInput(opacity: opacity, child: Opacity(opacity: opacity, child: child));
}

class YubikeyAnimatedOpacity extends StatelessWidget {
  const YubikeyAnimatedOpacity({
    super.key,
    required this.opacity,
    required this.duration,
    this.curve = Curves.linear,
    required this.child,
  });

  final double opacity;
  final Duration duration;
  final Curve curve;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: opacity),
    duration: duration,
    curve: curve,
    child: child,
    builder: (_, value, child) => YubikeyOpacity(opacity: value, child: child!),
  );
}

Widget yubikeyFadeTransition(Widget child, Animation<double> opacity) => AnimatedBuilder(
  key: ValueKey(child.key),
  animation: opacity,
  child: FadeTransition(opacity: opacity, child: child),
  builder: (_, child) => _fadeInput(opacity: opacity.value, child: child!),
);

PageRoute<T> yubikeyFadeRoute<T>(BuildContext context, {required Color background, required WidgetBuilder builder}) {
  final duration = yubikeyReduceMotion(context) ? Duration.zero : const Duration(milliseconds: 300);
  return PageRouteBuilder<T>(
    transitionDuration: duration,
    reverseTransitionDuration: duration,
    pageBuilder: (context, _, _) => builder(context),
    transitionsBuilder:
        (context, animation, _, child) => yubikeyFadeTransition(
          ColoredBox(
            color: background,
            child: yubikeyFadeTransition(child, animation.drive(CurveTween(curve: const Interval(.5, 1)))),
          ),
          animation.drive(CurveTween(curve: const Interval(0, .5))),
        ),
  );
}

Future<void> waitForYubikeyRetryFade(BuildContext context) async {
  if (yubikeyReduceMotion(context)) return;
  final binding = WidgetsBinding.instance;
  // Start counting after the outgoing notice is rebuilt, and commit its last frame before opening the sheet.
  await binding.endOfFrame;
  await Future<void>.delayed(yubikeyRetryNoticeFade);
  await binding.endOfFrame;
}

class YubikeyFadeSwap extends StatelessWidget {
  const YubikeyFadeSwap({
    super.key,
    required this.duration,
    required this.child,
    this.alignment = Alignment.center,
    this.transitionBuilder = yubikeyFadeTransition,
  });

  final Duration duration;
  final Widget child;
  final AlignmentGeometry alignment;
  final AnimatedSwitcherTransitionBuilder transitionBuilder;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    key: ValueKey(duration),
    duration: duration,
    switchInCurve: const Interval(.5, 1, curve: Curves.easeOutCubic),
    switchOutCurve: const Interval(.5, 1),
    transitionBuilder: transitionBuilder,
    layoutBuilder:
        (current, previous) => Stack(
          alignment: alignment,
          children: [
            for (final entry in [...previous, if (current != null) current])
              ExcludeFocus(
                key: entry.key,
                excluding: entry != current,
                child: ExcludeSemantics(
                  excluding: entry != current,
                  child: IgnorePointer(ignoring: entry != current, child: entry),
                ),
              ),
          ],
        ),
    child: child,
  );
}
