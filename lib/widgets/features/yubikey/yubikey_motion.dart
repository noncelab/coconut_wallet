import 'package:flutter/widgets.dart';

bool yubikeyReduceMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ||
    MediaQuery.accessibleNavigationOf(context) ||
    View.of(context).platformDispatcher.accessibilityFeatures.reduceMotion;

const yubikeyRetryNoticeFade = Duration(milliseconds: 360);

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
    this.transitionBuilder = AnimatedSwitcher.defaultTransitionBuilder,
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
    switchOutCurve: const Interval(.5, 1, curve: Curves.easeInCubic),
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
