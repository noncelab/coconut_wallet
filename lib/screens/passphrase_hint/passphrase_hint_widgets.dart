part of 'passphrase_hint_flows.dart';

const _settings = RouteSettings(name: PassphraseHintFlows.routeName);

bool _current(BuildContext context) => ModalRoute.of(context)?.isCurrent ?? true;

Future<T?> _push<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(CupertinoPageRoute<T>(settings: _settings, builder: (_) => page));

Future<bool> _popup(
  BuildContext context,
  String title,
  String body, {
  String? action,
  String? cancel,
  bool destructive = false,
}) async =>
    await showDialog<bool>(
      context: context,
      routeSettings: _settings,
      builder:
          (context) => CoconutPopup(
            languageCode: LocaleSettings.currentLocale.languageCode,
            title: title,
            description: body,
            stackActionsWhenNeeded: true,
            wrapTitleByWords: true,
            wrapDescriptionByWords: true,
            leftButtonText: cancel,
            onTapLeft: cancel == null ? null : () => Navigator.pop(context, false),
            rightButtonText: action ?? t.confirm,
            rightButtonColor: destructive ? context.coconutColors.danger : null,
            onTapRight: () => Navigator.pop(context, true),
          ),
    ) ??
    false;

Future<void> _unavailable(BuildContext context) async {
  final copy = t.passphrase_hint.notice;
  await _popup(context, copy.unavailable_title, copy.unavailable_body);
}

Future<void> _updateNotice(BuildContext context) async {
  final copy = t.passphrase_hint.notice;
  if (await _popup(context, copy.update_title, copy.update_body, cancel: t.close, action: copy.update_action)) {
    await InAppReview.instance.openStoreListing(appStoreId: appStoreId);
  }
}

enum _Care { active, verifying, off }

_Care _care(BuildContext context) {
  final service = context.read<EntitlementService>();
  final state = service.state.value;
  if (state.isActive || service.debugOverride) return _Care.active;
  return state.status == PremiumStatus.verifying ? _Care.verifying : _Care.off;
}

Widget _listen(BuildContext context, Widget Function(_Care) build) => ValueListenableBuilder<PremiumState>(
  valueListenable: context.read<EntitlementService>().state,
  builder: (context, _, _) => build(_care(context)),
);

Future<bool> _requireCare(BuildContext context) async {
  final care = _care(context);
  switch (care) {
    case _Care.active:
      return true;
    case _Care.verifying:
      return false;
    case _Care.off:
      final purchased = await PremiumPaywallScreen.open(context, source: PaywallSource.passphraseHint);
      return purchased && context.mounted && _current(context) && _care(context) == _Care.active;
  }
}

Widget _switch(BuildContext context, Widget child) => AnimatedSwitcher(
  duration: safetyReduceMotion(context) ? Duration.zero : const Duration(milliseconds: 300),
  child: child,
);

Widget _heading(BuildContext context, String text) =>
    Text(safetyKoText(text), style: CoconutTypography.heading3_21_Bold.setColor(context.coconutColors.primaryText));

Widget _line(BuildContext context, String text, {Key? key}) =>
    Text(safetyKoText(text), key: key, style: CoconutTypography.body2_14.setColor(context.coconutColors.secondaryText));

Widget _panel(BuildContext context, List<Widget> children) => Container(
  width: double.infinity,
  padding: const EdgeInsets.all(16),
  decoration: BoxDecoration(color: context.coconutColors.surface, borderRadius: BorderRadius.circular(16)),
  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
);

/// 힌트 카드. Care+가 아니면 같은 자리에서 글만 가리고, 누르면 Care+로 간다
class _HintCard extends StatefulWidget {
  const _HintCard(this.record, {this.busy = false});

  /// 새 힌트를 쓰다 구독이 끝나면 null
  final PassphraseHintRecord? record;

  /// 서버 일이 끝나기 전에는 눌러도 Care+로 가지 않는다
  final bool busy;

  @override
  State<_HintCard> createState() => _HintCardState();
}

class _HintCardState extends State<_HintCard> {
  // 잠금이 풀려 누름 틀이 빠져도 안쪽 전환이 끊기지 않는다
  final _body = GlobalKey();

  /// 카드가 보여 주는 상태. 결제 화면 아래에서 풀리면 그 화면이 걷힐 때 연다(가리는 쪽은 미루지 않는다)
  _Care? _shown;

  @override
  Widget build(BuildContext context) => _listen(context, (care) {
    if (care != _Care.active || _current(context)) _shown = care;
    final shown = _shown ?? care;
    final record = widget.record;
    final copy = t.passphrase_hint.card;
    final colors = context.coconutColors;
    final small = CoconutTypography.body3_12.setColor(colors.secondaryText);
    final motion = safetyReduceMotion(context) ? Duration.zero : const Duration(milliseconds: 300);
    // 보관함 형식이 허용하는 정수 중 DateTime 범위를 벗어난 날짜는 표시하지 않는다.
    final date =
        record != null && record.day >= -100000000 && record.day <= 100000000
            ? DateFormat(
              'yyyy.MM.dd',
            ).format(DateTime.fromMillisecondsSinceEpoch(record.day * Duration.millisecondsPerDay, isUtc: true))
            : null;
    final body = Padding(
      key: _body,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(safetyKoText(copy.label), style: small),
          CoconutLayout.spacing_200h,
          AnimatedSize(
            // 가림이 걷히는 앞 절반 동안 자리를 다 잡아, 뒤따라 나오는 글이 잘려 보이지 않는다
            duration: motion * 0.5,
            curve: Curves.easeInOut,
            alignment: Alignment.topLeft,
            child: AnimatedSwitcher(
              duration: motion,
              // 가림이 먼저 걷히고 글이 뒤따라 나온다. 둘이 겹쳐 보이지 않는다
              transitionBuilder:
                  (child, animation) =>
                      FadeTransition(opacity: animation.drive(CurveTween(curve: const Interval(0.5, 1))), child: child),
              // 높이는 새 내용을 따르고(AnimatedSize가 잇는다) 나가는 내용은 그 위에서 흐려진다
              layoutBuilder:
                  (current, previous) => Stack(
                    fit: StackFit.passthrough,
                    clipBehavior: Clip.none,
                    children: [
                      for (final child in previous) Positioned(top: 0, left: 0, right: 0, child: child),
                      if (current != null) current,
                    ],
                  ),
              child:
                  shown == _Care.active && record != null
                      ? _HintText(record.hint, key: ValueKey(record.revision))
                      : _HintCover(key: ValueKey(shown), busy: shown == _Care.verifying),
            ),
          ),
          if (date != null) ...[
            CoconutLayout.spacing_300h,
            Text(safetyKoText(copy.meta(date: date, revision: record!.revision)), style: small),
          ],
        ],
      ),
    );
    if (care != _Care.off || widget.busy) {
      return DecoratedBox(
        decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(16)),
        child: body,
      );
    }
    return ShrinkAnimationButton(
      onPressed: () => _requireCare(context),
      defaultColor: colors.surface,
      pressedOverlayColor: colors.surfacePressOverlay,
      borderRadius: 16,
      border: const Border(),
      child: body,
    );
  });
}

/// 힌트 글은 여기서만 그린다. 구독이 끝나면 전환에 남아 있던 글도 같은 프레임에 사라진다
class _HintText extends StatelessWidget {
  const _HintText(this.hint, {super.key});
  final String hint;

  @override
  Widget build(BuildContext context) => _listen(
    context,
    (care) =>
        care == _Care.active
            ? Text(hint, style: CoconutTypography.body1_16.setColor(context.coconutColors.primaryText))
            : const SizedBox.shrink(),
  );
}

/// 가린 자리: 점 여덟 개와 작은 자물쇠 한 줄. 글과 무관한 고정 모양이라 글자 수와 줄 수가 새지 않는다.
/// [busy](Care+ 확인 중)면 점 대신 막대가 은은하게 반짝인다
class _HintCover extends StatelessWidget {
  const _HintCover({super.key, required this.busy});
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    const style = CoconutTypography.body1_16;
    final line = MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    final copy = t.passphrase_hint.manage;
    final Widget cover;
    if (busy) {
      final bar = FractionallySizedBox(
        widthFactor: 0.6,
        child: Container(
          height: line * 0.55,
          decoration: BoxDecoration(color: colors.surfaceMuted, borderRadius: BorderRadius.circular(4)),
        ),
      );
      cover =
          safetyReduceMotion(context)
              ? bar
              : Shimmer.fromColors(
                baseColor: colors.surfaceMuted,
                highlightColor: colors.surfaceSkeletonHighlight,
                child: bar,
              );
    } else {
      final dot = line * 0.45;
      // 작은 화면에 큰 글자면 줄여서 한 줄에 둔다
      cover = FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Row(
          children: [
            for (var i = 0; i < 8; i++)
              Container(
                width: dot,
                height: dot,
                margin: EdgeInsetsDirectional.only(end: dot * 0.6),
                decoration: BoxDecoration(color: colors.secondaryText, shape: BoxShape.circle),
              ),
            SvgPicture.asset(
              CommonSecurityIconPath.lock,
              width: line * 0.7,
              height: line * 0.7,
              colorFilter: ColorFilter.mode(colors.secondaryText, BlendMode.srcIn),
            ),
          ],
        ),
      );
    }
    // 화면을 읽어 주는 사람에게는 가린 모양 대신 지금 상태를 말한다
    return Semantics(
      label: busy ? copy.care_verifying : copy.care_view,
      child: ExcludeSemantics(
        child: SizedBox(height: line, child: Align(alignment: AlignmentDirectional.centerStart, child: cover)),
      ),
    );
  }
}

Widget _banner(BuildContext context, String title, {String body = '', bool success = false}) {
  final colors = context.coconutColors;
  return SafetyStatusBanner(
    key: ValueKey(title),
    title: title,
    body: body,
    background: success ? colors.successSurface : colors.warningSurface,
    iconColor: success ? colors.success : colors.warningText,
    iconPath: success ? CommonStateIconPath.shieldCheck : CommonStateIconPath.triangleWarning,
  );
}

class _HintPage extends StatelessWidget {
  const _HintPage({
    super.key,
    required this.title,
    required this.children,
    required this.button,
    required this.onPressed,
    this.progress,
    this.secondary,
    this.onBack,
  });

  final String title;
  final List<Widget> children;
  final String button;
  final VoidCallback? onPressed;
  final String? progress;
  final Widget? secondary;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final sub = secondary != null || progress != null;
    return Scaffold(
      backgroundColor: colors.background,
      appBar: CoconutAppBar.build(
        context: context,
        title: title,
        backgroundColor: colors.background,
        onBackPressed: onBack ?? () => Navigator.maybePop(context),
      ),
      body: SafetyFooterScope(
        builder: (context) {
          final clearance = safetyFooterClearance(context, hasSubWidget: sub);
          return Stack(
            children: [
              SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 24, 20, clearance),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
              ),
              FixedBottomButton(
                text: button,
                isActive: onPressed != null,
                onButtonClicked: onPressed ?? () {},
                isVisibleAboveKeyboard: false,
                surroundingsPadding: EdgeInsets.fromLTRB(16, clearance, 16, 40),
                subWidget:
                    progress == null
                        ? secondary
                        : Column(
                          children: [
                            Semantics(liveRegion: true, child: _line(context, progress!)),
                            if (secondary != null) secondary!,
                          ],
                        ),
              ),
            ],
          );
        },
      ),
    );
  }
}
