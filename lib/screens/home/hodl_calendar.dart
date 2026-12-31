part of 'hodl_board.dart';

enum _CalendarKind {
  saving(_lime),
  received(Color(0xff85c4ff)),
  sent(Color(0xffffa679)),
  moved(Color(0xffc3aeff));

  const _CalendarKind(this.color);
  final Color color;

  String get label => switch (this) {
    saving => t.hodl_board.saving,
    received => t.hodl_board.metrics.receive,
    sent => t.hodl_board.metrics.send,
    moved => t.hodl_board.savings_calendar.transfer,
  };
}

extension _BoardCalendar on _BoardState {
  Iterable<Widget> calendarScreen() sync* {
    final copy = t.hodl_board.savings_calendar;
    final source = scopedHistory;
    final totals = <int, int>{};
    final kinds = <int, _CalendarKind>{};
    int saved = 0, savedAmount = 0;
    for (final e in ledger.rows) {
      final d = e.time.day;
      // A transfer from another owned wallet can look like a deposit in a one-wallet view.
      if (_canMarkSaving(e)) {
        totals[d] = (totals[d] ?? 0) + e.sats;
        if (flags[id(e)] == 'saved') {
          saved++;
          savedAmount += e.sats;
          kinds[d] = _CalendarKind.saving;
        } else if (kinds[d] != _CalendarKind.saving) {
          kinds[d] = _CalendarKind.received;
        }
      } else {
        kinds.putIfAbsent(
          d,
          () => e.kind == ActivityKind.sent && source.transfer(e) == null ? _CalendarKind.sent : _CalendarKind.moved,
        );
      }
    }
    final picked = kinds.containsKey(day) ? day : null;
    final rows = picked == null ? ledger.rows : ledger.rows.where((e) => e.time.day == picked).toList();

    yield scopeBar();
    yield const SizedBox(height: 12);
    yield card([
      _calendarMonthPicker(),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: HodlCount(
                      key: ValueKey((selection, month)),
                      value: saved,
                      builder: (n) => text(copy.saved(count: n), size: 24, bold: true),
                    ),
                  ),
                  const SizedBox(height: 4),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: text(copy.amount(amount: amount(savedAmount)), size: 13, color: _muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const SizedBox.square(dimension: 60, child: FittedBox(child: HodlCoconut(interactive: true))),
          ],
        ),
      ),
      _calendarGrid(kinds, totals, picked),
      const SizedBox(height: 14),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: 15,
        runSpacing: 6,
        children: [
          for (final kind in _CalendarKind.values)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.circle, size: 7, color: kind.color),
                const SizedBox(width: 5),
                text(kind.label, size: 11, color: const Color(0xffc7c7ce)),
              ],
            ),
        ],
      ),
      const SizedBox(height: 6),
      DefaultTextStyle.merge(textAlign: TextAlign.center, child: text(copy.hint, size: 12, color: _muted)),
    ], color: _historyCard);
    yield _calendarSection(picked);
    // Split the card at row boundaries so the board's lazy list can recycle long histories.
    yield Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
      decoration: BoxDecoration(
        color: _historyCard,
        borderRadius: rows.isEmpty ? BorderRadius.circular(23) : const BorderRadius.vertical(top: _historyRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          text(copy.note, color: _muted, size: 13),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: text(copy.empty, size: 12, color: _muted),
            ),
        ],
      ),
    );
    for (final (index, e) in rows.indexed) {
      yield Builder(builder: (_) => _calendarEntry(e, source, last: index == rows.length - 1));
    }
    yield const SizedBox(height: 16);
    yield _calendarGoal();
  }

  bool _canMarkSaving(ActivityEntry e) =>
      e.kind == ActivityKind.received && e.sats > 0 && external.contains(e.tx.transactionHash);

  Widget _calendarMonthPicker() {
    final labels = t.hodl_board.metrics;
    return Row(
      children: [
        pressIcon(
          const Icon(Icons.chevron_left, size: 20),
          labels.previous_month,
          month.isAfter(DateTime(2009)) ? () => selectCalendar(monthOffset: offset + 1) : null,
          width: 42,
          key: const ValueKey('hodl-calendar-previous'),
        ),
        Expanded(
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                children: [
                  text(MaterialLocalizations.of(context).formatMonthYear(month), size: 16, bold: true),
                  if (offset == 0)
                    text(' · ${t.hodl_board.savings_calendar.through(day: today.day)}', size: 12, color: _muted),
                ],
              ),
            ),
          ),
        ),
        pressIcon(
          const Icon(Icons.chevron_right, size: 20),
          labels.next_month,
          offset == 0 ? null : () => selectCalendar(monthOffset: offset - 1),
          width: 42,
          key: const ValueKey('hodl-calendar-next'),
        ),
      ],
    );
  }

  Widget _calendarGrid(Map<int, _CalendarKind> kinds, Map<int, int> totals, int? picked) {
    final locale = MaterialLocalizations.of(context);
    final pad = (month.weekday - locale.firstDayOfWeekIndex) % 7;
    final length = DateUtils.getDaysInMonth(month.year, month.month);
    final compact = NumberFormat.compact(locale: LocaleSettings.currentLocale.languageCode);
    final full = fmt;
    final duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150);

    Widget cell(int d) {
      if (d < 1 || d > length) return const SizedBox();
      final kind = kinds[d];
      final incoming = totals[d];
      final selected = d == picked;
      final ink = selected ? _bg : kind?.color ?? const Color(0xff8c8d94);
      final fill =
          kind == null
              ? const Color(0xff28282b)
              : selected
              ? kind.color
              : Color.lerp(_historyCard, kind.color, .18)!;
      final date = locale.formatFullDate(DateTime(month.year, month.month, d));
      return Semantics(
        label: [date, if (kind != null) kind.label, if (incoming != null) '${full.format(incoming)} sats'].join(', '),
        selected: selected,
        enabled: kind != null,
        child: HodlPress(
          key: ValueKey('hodl-calendar-day-$d'),
          onTap: kind == null ? null : () => selectCalendar(selectedDay: selected ? null : d),
          child: ExcludeSemantics(
            child: AnimatedContainer(
              duration: duration,
              decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(11)),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(2),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          text('$d', size: 14, color: ink, bold: true),
                          if (incoming != null)
                            text(
                              '+${(incoming >= 10000 ? compact : full).format(incoming)}',
                              size: 9,
                              color: ink,
                              bold: true,
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (kind != null && incoming == null)
                    Positioned(bottom: 3, child: Icon(Icons.circle, size: 4, color: ink)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Row(
          children: [
            for (int i = 0; i < 7; i++)
              Expanded(
                child: Center(
                  child: text(locale.narrowWeekdays[(locale.firstDayOfWeekIndex + i) % 7], color: _muted, size: 12),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        for (int start = 1 - pad; start <= length; start += 7)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                for (int i = 0; i < 7; i++) ...[
                  if (i > 0) const SizedBox(width: 3),
                  Expanded(child: AspectRatio(aspectRatio: 1, child: cell(start + i))),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _calendarSection(int? picked) {
    final copy = t.hodl_board.savings_calendar;
    final lang = LocaleSettings.currentLocale.languageCode;
    final heading =
        picked == null
            ? copy.month(month: DateFormat.MMMM(lang).format(month))
            : DateFormat.MMMd(lang).format(DateTime(month.year, month.month, picked));
    return Padding(
      padding: const EdgeInsets.fromLTRB(3, 2, 3, 9),
      child: Row(
        children: [
          Expanded(child: text(heading, size: 17, bold: true)),
          const SizedBox(width: 8),
          Flexible(
            child: Align(
              alignment: Alignment.centerRight,
              child: HodlPress(
                key: const ValueKey('hodl-calendar-action'),
                onTap: () {
                  if (picked != null || offset != 0) {
                    selectCalendar(monthOffset: picked != null ? offset : 0);
                  } else {
                    selectPeriod(1);
                    openTransactions();
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    picked != null
                        ? t.hodl_board.metrics.all_dates
                        : offset == 0
                        ? copy.view_history
                        : copy.this_month,
                    textAlign: TextAlign.end,
                    style: CoconutTypography.body2_14.copyWith(
                      color: _muted,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.underline,
                      decorationColor: _muted,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _calendarEntry(ActivityEntry e, HodlHistory source, {required bool last}) {
    final copy = t.hodl_board.savings_calendar;
    final metrics = t.hodl_board.metrics;
    final movement = source.transfer(e);
    final (name, icon, color) = switch (movement != null ? ActivityKind.internalTransfer : e.kind) {
      ActivityKind.received => (metrics.receive, Icons.arrow_downward_rounded, _lime),
      ActivityKind.sent => (metrics.send, Icons.arrow_upward_rounded, _historyBlue),
      ActivityKind.internalTransfer => (metrics.transfer, Icons.swap_horiz_rounded, const Color(0xffbba9ff)),
      ActivityKind.organized => (metrics.consolidate, Icons.merge_rounded, const Color(0xffbba9ff)),
    };
    final wallet = movement == null ? e.walletName : '${movement.sender} → ${movement.receiver}';
    final feeOnly = e.kind == ActivityKind.internalTransfer || e.kind == ActivityKind.organized;
    final markable = _canMarkSaving(e);
    final marked = markable && flags[id(e)] == 'saved';
    return Container(
      padding: EdgeInsets.fromLTRB(18, 0, 18, last ? 12 : 0),
      decoration: BoxDecoration(
        color: _historyCard,
        borderRadius: last ? const BorderRadius.vertical(bottom: _historyRadius) : BorderRadius.zero,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HodlPress(
            onTap: () => _transactionSheet(e, source, name),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon, size: 19, color: color),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        text(name, bold: true),
                        const SizedBox(height: 2),
                        Text(
                          '${shortDate(e.time)} · $wallet',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: CoconutTypography.body2_14.copyWith(fontSize: 12, color: _muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: text(
                              feeOnly && e.isFeeUnknown ? metrics.unavailable : _signed(HodlLedger.delta(e)),
                              bold: true,
                              color: color,
                            ),
                          ),
                          if (e.paysFee && !e.isFeeUnknown)
                            text(
                              feeOnly ? t.hodl_board.history.fee_only : t.hodl_board.history.fee_included,
                              size: 12,
                              color: _muted,
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!last || markable) const Divider(height: 1, thickness: 1, color: _historyRule),
          if (markable)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: HodlPress(
                key: ValueKey('hodl-calendar-mark-${e.tx.transactionHash}'),
                onTap: () {
                  mark(id(e), 'saved');
                  CoconutToast.showToast(
                    context: context,
                    text: marked ? copy.removed_message : copy.saved_message,
                    seconds: 2,
                  );
                },
                child: AnimatedContainer(
                  duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 160),
                  constraints: const BoxConstraints(minHeight: 36),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: marked ? const Color(0xff383f27) : const Color(0xff333338),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(marked ? Icons.check : Icons.add, color: marked ? _lime : Colors.white, size: 15),
                      const SizedBox(width: 5),
                      Flexible(
                        child: text(marked ? copy.undo : copy.save, size: 13, color: marked ? _lime : Colors.white),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _calendarGoal() {
    final g = target;
    if (g == null) return emptyGoal();
    if (g.target <= 0) return card([text(t.hodl_board.metrics.set_target)], tap: editGoal);
    final copy = t.hodl_board.savings_calendar;
    final percent = (g.balance * 100 ~/ g.target).clamp(0, 100);
    final size = 52 + (percent * .4).roundToDouble();
    return card(
      [
        Row(
          children: [
            Expanded(child: text(copy.goal(amount: '${_btc(g.target)} BTC'), size: 17, bold: true)),
            const SizedBox(width: 8),
            Container(
              decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: text(copy.stage(n: 1 + percent ~/ 25), size: 12, color: _muted),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right, size: 17, color: _muted),
          ],
        ),
        const SizedBox(height: 9),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (percent == 100)
                    text(copy.achieved, size: 24, bold: true, color: _lime)
                  else
                    count(percent, unit: '%', size: 30, color: _lime),
                  text(
                    percent == 100 ? copy.done : copy.left(amount: amount(g.target - g.balance)),
                    size: 13,
                    color: _muted,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            SizedBox.square(dimension: size, child: const FittedBox(child: HodlCoconut())),
          ],
        ),
        bar(g.balance / g.target),
      ],
      color: _historyCard,
      tap: () => go(_Page.goal),
    );
  }
}
