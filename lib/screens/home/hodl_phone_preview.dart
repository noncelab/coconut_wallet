part of 'hodl_board.dart';

// This is an in-app preview. It doesn't publish any balances to a platform widget.
extension _PhonePreview on _BoardState {
  Iterable<Widget> phonePreview() sync* {
    final labels = t.hodl_board;
    final copy = labels.phone;
    final sizes = [labels.detail.small, labels.detail.wide, labels.detail.lock_screen];
    yield Padding(
      padding: const EdgeInsets.fromLTRB(2, 4, 2, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          text(copy.eyebrow, size: 13, color: _muted),
          const SizedBox(height: 6),
          text(copy.headline, size: 24, bold: true),
          const SizedBox(height: 6),
          text(copy.intro, size: 13, color: _muted),
        ],
      ),
    );
    yield boardSegments('hodl-phone', sizes, previewSize, selectPreviewSize);
    yield Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: _wallpaper())),
    );
    yield Semantics(
      checked: !previewVisible,
      child: HodlPress(
        key: const ValueKey('hodl-phone-mask'),
        onTap: togglePreviewAmount,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 59),
          child: Row(
            children: [
              Container(
                height: 20,
                width: 20,
                decoration: BoxDecoration(
                  color: previewVisible ? palette.primaryText : _lime,
                  borderRadius: BorderRadius.circular(2),
                ),
                child: previewVisible ? null : const Icon(Icons.check_rounded, size: 18, color: _panel),
              ),
              const SizedBox(width: 10),
              Expanded(child: text(copy.mask, bold: true, size: 13)),
            ],
          ),
        ),
      ),
    );
    yield const SizedBox(height: 12);
    final steps = [
      (copy.first_title, copy.first_note),
      (copy.second_title, copy.second_note),
      (copy.third_title, copy.third_note),
    ];
    yield card([
      title(copy.guide),
      for (final (index, step) in steps.indexed) ...[
        if (index != 0) const Divider(height: 1, color: Colors.white10),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 12,
                backgroundColor: Colors.white12,
                child: text('${index + 1}', size: 12, bold: true),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    text(step.$1, bold: true, size: 15),
                    const SizedBox(height: 4),
                    text(step.$2, size: 13, color: _muted),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    ]);
    yield text(copy.notice, size: 12, color: _muted);
    yield const SizedBox(height: 14);
    yield HodlPress(
      key: const ValueKey('hodl-phone-return-home'),
      onTap: returnHome,
      child: Container(
        alignment: Alignment.center,
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0xff313135), borderRadius: BorderRadius.circular(15)),
        child: text(labels.in_app, bold: true),
      ),
    );
  }

  Widget _wallpaper() {
    final lock = previewSize == 2;
    final locale = LocaleSettings.currentLocale.languageCode;
    final now = vm.data.now.toLocal();
    final time = DateFormat('H:mm', locale).format(now);
    final date = (lock ? DateFormat.MMMMd(locale).add_EEEE() : DateFormat.MMMEd(locale)).format(now);
    final copy = t.hodl_board.phone;
    final masked = hidden || !previewVisible;
    final delta = ledger.net;
    final change = masked ? copy.hidden : copy.change(amount: '${delta > 0 ? "+" : ""}${coinNumber(delta)}');
    final health = healthStatus;
    final progress = '${health.done}/${health.total}';
    return DecoratedBox(
      key: ValueKey('hodl-wall-$previewSize'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: const RadialGradient(
          center: Alignment(-.6, -1),
          radius: 1.24,
          colors: [Color(0xff3b5230), Color(0xff1d2a24), Color(0xff121417)],
          stops: [0, .45, 1],
        ),
      ),
      child: Padding(
        padding: lock ? const EdgeInsets.fromLTRB(16, 30, 16, 34) : const EdgeInsets.fromLTRB(16, 16, 16, 20),
        child: Column(
          children: [
            if (lock) ...[
              text(date, size: 13, color: Colors.white.withValues(alpha: .8)),
              Text(
                time,
                style: CoconutTypography.heading3_21_NumberBold.copyWith(
                  color: palette.primaryText,
                  fontSize: 62,
                  height: 1.1,
                  letterSpacing: -2.4,
                ),
              ),
              const SizedBox(height: 14),
              _lockCards(masked, progress, change),
            ] else ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  text(time, size: 13, color: const Color(0xccffffff), bold: true),
                  text(date, size: 13, color: const Color(0xccffffff), bold: true),
                ],
              ),
              const SizedBox(height: 14),
              if (previewSize == 0)
                Row(
                  children: [
                    Expanded(
                      child: AspectRatio(aspectRatio: 1, child: _phoneTile(masked, change, progress, compact: true)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: _appIcons(2)),
                  ],
                )
              else
                _phoneTile(masked, change, progress, compact: false),
              const SizedBox(height: 14),
              _appIcons(4),
            ],
          ],
        ),
      ),
    );
  }

  Widget _appIcons(int columns) => ExcludeSemantics(
    child: Column(
      spacing: 14,
      children: [
        for (var row = 0; row < 2; row++)
          Row(
            spacing: 12,
            children: [
              for (var index = 0; index < columns; index++)
                Expanded(
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: LayoutBuilder(
                      builder:
                          (_, constraints) => DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0x1cffffff),
                              borderRadius: BorderRadius.circular(constraints.maxWidth * .24),
                            ),
                          ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    ),
  );

  Widget _phoneTile(bool masked, String change, String progress, {required bool compact}) {
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            SvgPicture.string(
              '<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path fill="none" stroke="#b9bbc2" stroke-width="1.7" stroke-linejoin="round" d="M3 12q9 4 18 0a9 9 0 0 1-18 0zm9 1v-3Q4 12 4 5q7-.5 8 5 0-8 8-8-1 8-8 8"/></svg>',
              width: 14,
              height: 14,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: text(t.feature_registry.hodl_insights, size: 11, color: const Color(0xffb9bbc2), bold: true),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                masked ? '••••••' : coinNumber(closing),
                style: CoconutTypography.heading3_21_NumberBold.copyWith(
                  fontSize: MediaQuery.sizeOf(context).width <= 360 ? 18 : 21,
                  height: 1.25,
                  letterSpacing: masked ? 3 : -.7,
                  color: palette.primaryText,
                ),
              ),
              const SizedBox(width: 3),
              text(coinUnit, size: 11, color: _muted, bold: true),
            ],
          ),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: text(change, size: 12, bold: true, color: _lime),
        ),
      ],
    );
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xff17181b),
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [BoxShadow(color: Color(0x66000000), offset: Offset(0, 10), blurRadius: 28)],
      ),
      child:
          compact
              ? Stack(
                children: [
                  Positioned(
                    left: 14,
                    top: 13,
                    right: 14,
                    bottom: 6,
                    child: Align(alignment: Alignment.topLeft, child: head),
                  ),
                  const Positioned(
                    right: 8,
                    bottom: 6,
                    child: SizedBox.square(dimension: 46, child: FittedBox(child: HodlCoconut())),
                  ),
                ],
              )
              : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                child: _wideTile(head, masked, progress),
              ),
    );
  }

  Widget _wideTile(Widget head, bool masked, String progress) {
    final copy = t.hodl_board.phone;
    final (:saved, :grid) = _savingsCalendar(ledger);
    final goal = masked ? null : target;
    final value =
        masked
            ? '••'
            : goal == null || goal.target <= 0
            ? copy.no_goal
            : '${(goal.balance * 100 / goal.target).round()}%';
    Widget stat(String label, Alignment alignment, {bool shield = false}) => Expanded(
      child: Align(
        alignment: alignment,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (shield) ...[const Icon(Icons.shield_outlined, size: 13, color: _muted), const SizedBox(width: 3)],
              text(label, size: 11, color: const Color(0xffc9c9cf)),
            ],
          ),
        ),
      ),
    );
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: head),
            const SizedBox(width: 8),
            SizedBox(width: 100, child: FittedBox(fit: BoxFit.scaleDown, child: grid)),
          ],
        ),
        const SizedBox(height: 12),
        const Divider(height: 1, color: Color(0x14ffffff)),
        const SizedBox(height: 10),
        Row(
          spacing: 6,
          children: [
            stat(copy.health(progress: progress), Alignment.centerLeft, shield: true),
            stat(copy.saved(month: t.home_widgets.months_short[month.month - 1], count: saved), Alignment.center),
            stat(copy.goal(value: value), Alignment.centerRight),
          ],
        ),
      ],
    );
  }

  Widget _lockCards(bool masked, String progress, String change) {
    final copy = t.hodl_board.phone;
    final border = Border.all(color: const Color(0x2effffff));
    const fill = Color(0x14ffffff);
    Widget line(String value, {bool emphasis = false}) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: text(
        value,
        size: emphasis ? 15 : 11,
        color: emphasis ? palette.primaryText : const Color(0xbbffffff),
        bold: emphasis,
      ),
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          height: 74,
          width: 74,
          decoration: BoxDecoration(color: fill, border: border, shape: BoxShape.circle),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              text(progress, bold: true, size: 18),
              text(t.hodl_board.check, color: const Color(0xbbffffff), size: 10),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Container(
            width: 178,
            constraints: const BoxConstraints(minHeight: 80),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            decoration: BoxDecoration(color: fill, border: border, borderRadius: BorderRadius.circular(18)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                line(t.feature_registry.hodl_insights),
                const SizedBox(height: 2),
                line(masked ? copy.hidden : amount(closing), emphasis: true),
                const SizedBox(height: 2),
                line(masked ? copy.unlock : change),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
