import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';

class PremiumIntroRoute<T> extends CupertinoPageRoute<T> {
  PremiumIntroRoute({required super.settings, required super.builder, required this.fromSubscription})
    : super(fullscreenDialog: true);

  final bool fromSubscription;
  static const _slideEnd = .75;
  static const _iconFade = Interval(_slideEnd, 1, curve: Curves.easeInOut);
  late final _slide = animation!.drive(CurveTween(curve: const Interval(0, _slideEnd)));

  // 구독에서만 마지막 구간을 고정된 앱 바 버튼에 남긴다. 닫을 때는 버튼이 먼저 돌아온다.
  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => super.buildTransitions(context, fromSubscription ? _slide : animation, secondaryAnimation, child);
}

class PremiumIntroScaffold extends StatelessWidget {
  const PremiumIntroScaffold({super.key, required this.body, this.bottomNavigationBar});

  final Widget body;
  final Widget? bottomNavigationBar;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final route = ModalRoute.of(context);
    final sharedTitleAnimation = route is PremiumIntroRoute && route.fromSubscription ? route.animation : null;
    final appBar = CoconutAppBar.build(
      context: context,
      title: t.premium.name,
      isBottom: true,
      height: sharedTitleAnimation != null ? kToolbarHeight : null,
      backgroundColor: colors.background,
    );
    return Scaffold(
      // 구독 화면이 비치도록 Scaffold가 투명하므로 본문과 하단 영역은 직접 배경을 칠한다.
      backgroundColor: sharedTitleAnimation == null ? colors.background : Colors.transparent,
      // 전환 중 중앙 제목은 아래 구독 화면이 그린다.
      appBar:
          sharedTitleAnimation == null
              ? appBar
              : PreferredSize(
                preferredSize: appBar.preferredSize,
                child: AnimatedBuilder(
                  animation: sharedTitleAnimation,
                  child: appBar,
                  builder: (context, bar) {
                    if (sharedTitleAnimation.isCompleted) return bar!;
                    final fade = PremiumIntroRoute._iconFade.transform(sharedTitleAnimation.value);
                    if (fade == 0) return const SizedBox.expand();
                    // 화살표를 완전히 가린 뒤 같은 자리에서 ✕를 드러내 두 획이 섞이지 않게 한다.
                    return SafeArea(
                      bottom: false,
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: SizedBox.square(
                          dimension: kToolbarHeight,
                          child: ColoredBox(
                            color: colors.background.withValues(alpha: (2 * fade).clamp(0, 1)),
                            child: fade <= .5 ? null : Opacity(opacity: 2 * fade - 1, child: appBar.leading),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
      body: SizedBox.expand(child: ColoredBox(color: colors.background, child: body)),
      bottomNavigationBar:
          bottomNavigationBar == null ? null : ColoredBox(color: colors.background, child: bottomNavigationBar),
    );
  }
}
