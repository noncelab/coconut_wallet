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

class _HintCard extends StatelessWidget {
  const _HintCard(this.record, {super.key});
  final PassphraseHintRecord record;

  @override
  Widget build(BuildContext context) {
    final copy = t.passphrase_hint.card;
    final colors = context.coconutColors;
    final small = CoconutTypography.body3_12.setColor(colors.secondaryText);
    // 보관함 형식이 허용하는 정수 중 DateTime 범위를 벗어난 날짜는 표시하지 않는다.
    final date =
        record.day >= -100000000 && record.day <= 100000000
            ? DateFormat(
              'yyyy.MM.dd',
            ).format(DateTime.fromMillisecondsSinceEpoch(record.day * Duration.millisecondsPerDay, isUtc: true))
            : null;
    return _panel(context, [
      Text(safetyKoText(copy.label), style: small),
      CoconutLayout.spacing_200h,
      Text(record.hint, style: CoconutTypography.body1_16.setColor(colors.primaryText)),
      if (date != null) ...[
        CoconutLayout.spacing_300h,
        Text(safetyKoText(copy.meta(date: date, revision: record.revision)), style: small),
      ],
    ]);
  }
}

Widget _locked(BuildContext context, _Care care, {required bool busy, bool showCareLink = true}) {
  final copy = t.passphrase_hint.manage;
  if (care == _Care.verifying) return _line(context, copy.care_verifying);
  return _panel(context, [
    _heading(context, copy.care_off_title),
    CoconutLayout.spacing_200h,
    _line(context, copy.care_off_body),
    if (showCareLink) ...[
      CoconutLayout.spacing_300h,
      CoconutUnderlinedButton(
        text: safetyKoText(copy.care_view),
        padding: const EdgeInsets.symmetric(vertical: 4),
        flushStart: true,
        wrapLabel: true,
        isActive: !busy,
        onTap: () => _requireCare(context),
      ),
    ],
  ]);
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
