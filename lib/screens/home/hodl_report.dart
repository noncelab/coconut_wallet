part of 'hodl_board.dart';

extension _BoardReport on _BoardState {
  static const _printChannel = MethodChannel('onl.coconut.wallet/hodl_report');
  static const _rule = Divider(height: 19, thickness: 1, color: _historyRule);

  Iterable<Widget> reportScreen() sync* {
    final labels = t.hodl_board;
    final copy = labels.monthly;
    final metrics = labels.metrics;
    final detail = labels.detail;
    final source = scopedHistory;
    final report = HodlMonthlyReport(
      ledger: ledger,
      source: source,
      history: history,
      allEntries: allEntries,
      price: price,
      today: today,
    );
    final language = LocaleSettings.currentLocale.languageCode;
    final names = t.home_widgets.months_short;
    final months = [for (int offset = 3; offset >= 0; offset--) names[(today.month - 1 - offset) % 12]];
    final monthName = months.last;
    final heading = labels.panels.report_month(month: monthName);
    final confirmed = copy.confirmed(day: today.day);
    final range =
        language == 'ko'
            ? '${today.year}. ${today.month}. 1. – ${today.month}. ${today.day}.'
            : '${DateFormat.yMMMd(language).format(month)} – ${DateFormat.yMMMd(language).format(today)}';
    final stats = [
      (detail.received_count, hidden ? '••' : amount(report.count, unit: detail.times)),
      ('${detail.received_amount} · $coinUnit', hidden ? '••••••' : coinNumber(report.received)),
      ('${detail.sent_amount} · $coinUnit', hidden ? '••••••' : coinNumber(report.sent)),
    ];
    final goal = target;
    final goals = [
      (
        detail.progress,
        hidden
            ? '•••'
            : goal == null
            ? labels.phone.no_goal
            : _percentLabel(math.min(goal.balance, goal.target) * 1000 ~/ goal.target),
      ),
      (
        detail.remaining,
        hidden
            ? '••••••'
            : goal == null
            ? '—'
            : amount(math.max(0, goal.target - goal.balance)),
      ),
    ];
    final effects = [
      (metrics.flow_and_fees, report.flowKrw),
      (metrics.price_change, report.marketKrw),
      (metrics.value_change, report.totalKrw),
    ];
    final delta = report.received - report.average;
    final highlight = amount(delta.abs());
    final sentence =
        hidden
            ? labels.balance_hidden
            : delta > 0
            ? copy.more(month: monthName, amount: highlight)
            : delta < 0
            ? copy.less(month: monthName, amount: highlight)
            : copy.equal(month: monthName);
    final average = copy.average(range: '${months[0]}–${months[2]}', amount: amount(report.average));
    final note = copy.note(month: monthName, day: today.day);
    final bars = [for (final (i, value) in report.deposits.indexed) (months[i], _reportBarLabel(value), value)];

    yield Padding(
      padding: const EdgeInsets.fromLTRB(2, 12, 2, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          text('$scope · $range', size: 13, color: _muted),
          const SizedBox(height: 5),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              text(heading, size: 24, bold: true),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                decoration: BoxDecoration(color: _lime.withValues(alpha: .08), borderRadius: BorderRadius.circular(6)),
                child: text(copy.state, size: 11, color: _lime, bold: true),
              ),
            ],
          ),
          const SizedBox(height: 4),
          text(confirmed, size: 13, color: _muted),
        ],
      ),
    );
    yield Row(
      key: const ValueKey('hodl-report-summary'),
      spacing: 8,
      children: [for (final (label, value) in stats) _flowStat(label, value)],
    );
    yield const SizedBox(height: 12);
    yield KeyedSubtree(
      key: const ValueKey('hodl-report-change'),
      child: boardTile([
        text(copy.change, size: 13, color: _muted),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child:
              hidden
                  ? text('••••••', size: 29, bold: true, color: _lime)
                  : HodlCount(
                    value: ledger.net,
                    builder: (n) => text(_signed(n), size: 29, bold: true, color: _deltaColor(ledger.net)),
                  ),
        ),
        _rule,
        for (final (label, value) in goals) row(label, value),
      ]),
    );
    yield KeyedSubtree(key: const ValueKey('hodl-report-effects'), child: _reportEffects(effects));
    yield KeyedSubtree(key: const ValueKey('hodl-report-holdings'), child: _holdingsCard(source));
    yield KeyedSubtree(
      key: const ValueKey('hodl-report-comparison'),
      child: boardTile([
        text(copy.comparison, size: 17, bold: true),
        const SizedBox(height: 9),
        _reportSentence(sentence, highlight, delta),
        if (!hidden) ...[const SizedBox(height: 16), _reportBars(bars, average)],
        const SizedBox(height: 8),
        _reportNote(note),
      ]),
    );
    yield* _historyList(source, compact: true);
    yield Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: _reportNote(metrics.value_note));
    yield KeyedSubtree(
      key: const ValueKey('hodl-report-print'),
      child: editAction(
        copy.print_pdf,
        () => _printReport(
          () => hodlReportPdf(
            HodlReportPrintData(
              scope: '${metrics.wallet_count(count: wallets.length)} · $range',
              brand: 'Coconut Wallet / ${t.feature_registry.hodl_insights}',
              title: heading,
              badge: copy.state,
              subtitle: confirmed,
              changeLabel: copy.change,
              changeValue: _signed(ledger.net),
              change: ledger.net,
              effectsTitle: metrics.change_causes,
              balanceTitle: metrics.holdings_change,
              comparisonTitle: copy.comparison,
              comparisonText: sentence,
              comparisonHighlight: delta == 0 ? '' : highlight,
              comparisonDelta: delta,
              averageLabel: average,
              comparisonNote: note,
              historyTitle: labels.transactions,
              historyCount: labels.history.count(count: ledger.rows.length),
              footer: metrics.value_note,
              stats: stats,
              goals: goals,
              balances: _holdingValues(source),
              effects: [for (final (label, value) in effects) (label, _reportWon(value), value ?? 0)],
              months: bars,
              transactions: [
                for (final e in ledger.rows)
                  (
                    source.transfer(e) == null ? hodlActivityLabel(e.kind) : metrics.transfer,
                    shortDate(e.time),
                    !e.paysFee
                        ? ''
                        : e.isFeeUnknown
                        ? metrics.unavailable
                        : e.kind == ActivityKind.internalTransfer || e.kind == ActivityKind.organized
                        ? labels.history.fee_only
                        : labels.history.fee_included,
                    _signed(HodlLedger.delta(e)),
                  ),
              ],
            ),
          ),
        ),
        primary: true,
      ),
    );
    yield KeyedSubtree(
      key: const ValueKey('hodl-report-formula'),
      child: secondaryButton(copy.formula, _reportFormula),
    );
  }

  Widget _reportNote(String value) =>
      Text(value, style: CoconutTypography.body3_12.copyWith(color: _muted, height: 1.65));

  String _reportWon(int? value) =>
      hidden
          ? '••••••'
          : value == null
          ? t.hodl_board.metrics.no_price
          : _signed(value, unit: t.hodl_board.metrics.krw_suffix);

  Widget _reportEffects(List<(String, int?)> effects) {
    final metrics = t.hodl_board.metrics;
    final peak = effects.take(2).fold<int>(1, (m, pair) => math.max(m, pair.$2?.abs() ?? 0));
    return boardTile([
      Row(
        children: [
          Expanded(child: text(metrics.change_causes, size: 17, bold: true)),
          HodlPress(
            key: const ValueKey('hodl-report-info'),
            onTap: _reportFormula,
            child: SizedBox.square(
              dimension: 28,
              child: Icon(Icons.info_outline, size: 18, color: _muted, semanticLabel: t.hodl_board.monthly.formula),
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      for (final (label, value) in effects.take(2)) ...[
        row(label, _reportWon(value), color: value == null || hidden ? _muted : _deltaColor(value)),
        if (!hidden && value != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: SizedBox(
              height: 15,
              child: TweenAnimationBuilder<double>(
                duration: _reportDuration,
                tween: Tween(begin: 0, end: value.abs() / peak),
                curve: Curves.easeOutCubic,
                builder:
                    (_, progress, _) => Stack(
                      alignment: Alignment.center,
                      children: [
                        const ColoredBox(color: Color(0xff777777), child: SizedBox(width: 2, height: 15)),
                        Row(
                          children: [
                            if (value >= 0) const Spacer(),
                            Expanded(
                              child: Align(
                                alignment: value < 0 ? Alignment.centerRight : Alignment.centerLeft,
                                child: FractionallySizedBox(
                                  widthFactor: progress,
                                  child: Container(
                                    height: 9,
                                    decoration: BoxDecoration(
                                      color: _deltaColor(value),
                                      borderRadius: BorderRadius.circular(9),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (value < 0) const Spacer(),
                          ],
                        ),
                      ],
                    ),
              ),
            ),
          ),
      ],
      _rule,
      row(
        metrics.value_change,
        _reportWon(effects.last.$2),
        color: hidden || effects.last.$2 == null ? _muted : _deltaColor(effects.last.$2!),
      ),
      if (!hidden && effects.any((effect) => effect.$2 == null)) _reportNote(metrics.missing_krw),
    ]);
  }

  Duration get _reportDuration =>
      MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 750);

  Widget _reportSentence(String sentence, String highlight, int delta) {
    final start = hidden || delta == 0 ? -1 : sentence.indexOf(highlight);
    if (start < 0) return text(sentence, size: 18, bold: true);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: sentence.substring(0, start)),
          TextSpan(text: highlight, style: TextStyle(color: _deltaColor(delta))),
          TextSpan(text: sentence.substring(start + highlight.length)),
        ],
      ),
      style: CoconutTypography.body2_14_Bold.copyWith(fontSize: 18, color: Colors.white, height: 1.45),
    );
  }

  String _reportBarLabel(int value) {
    final language = LocaleSettings.currentLocale.languageCode;
    if (language == 'ko' && value >= 10000) return '${NumberFormat('#,##0.#', language).format(value / 10000)}만';
    return value < 10000 ? fmt.format(value) : NumberFormat.compact(locale: language).format(value);
  }

  Widget _reportBars(List<(String, String, int)> bars, String average) {
    const height = 90.0;
    final maxValue = bars.fold<int>(1, (max, item) => math.max(max, item.$3));
    final mean = bars.take(3).fold<int>(0, (n, bar) => n + bar.$3) / 3;
    Widget dashed() => LayoutBuilder(
      builder:
          (context, constraints) => Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(
              (constraints.maxWidth / 6).floor(),
              (_) => const ColoredBox(color: Color(0xffc5c5c9), child: SizedBox(width: 3, height: 1)),
            ),
          ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TweenAnimationBuilder<double>(
          duration: _reportDuration,
          tween: Tween(begin: 0, end: 1),
          curve: Curves.easeOutCubic,
          builder:
              (_, fraction, _) => Stack(
                children: [
                  Row(
                    children: [
                      for (final (i, (name, label, value)) in bars.indexed)
                        Expanded(
                          child: Semantics(
                            label: '$name, ${amount(value, unit: ' sats')}',
                            excludeSemantics: true,
                            child: Column(
                              children: [
                                SizedBox(
                                  height: height + 24,
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      SizedBox(
                                        height: 20,
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: text(label, size: 11, bold: true),
                                        ),
                                      ),
                                      Container(
                                        height: height * value / maxValue * fraction,
                                        width: 46,
                                        decoration: BoxDecoration(
                                          color: i == 3 ? _lime : const Color(0xff4a4a51),
                                          borderRadius: const BorderRadius.vertical(
                                            top: Radius.circular(9),
                                            bottom: Radius.circular(3),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                SizedBox(
                                  height: 22,
                                  child: FittedBox(fit: BoxFit.scaleDown, child: text(name, size: 11, color: _muted)),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  Positioned(left: 0, right: 0, bottom: 22 + height * mean / maxValue * fraction, child: dashed()),
                ],
              ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            SizedBox(width: 16, child: dashed()),
            const SizedBox(width: 5),
            Expanded(child: text(average, size: 11, color: const Color(0xffccccd2))),
          ],
        ),
      ],
    );
  }

  void _reportFormula() {
    final copy = t.hodl_board.monthly;
    final metrics = t.hodl_board.metrics;
    panel<void>(
      copy.formula_title,
      (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          sheetNote(copy.intro, muted: false),
          sheetSummary([
            text(metrics.flow_and_fees, bold: true),
            sheetNote(copy.flow),
            _rule,
            text(metrics.price_change, bold: true),
            sheetNote(copy.market),
          ]),
          sheetNote(metrics.value_note),
          secondaryButton(t.confirm, () => Navigator.pop(ctx)),
        ],
      ),
    );
  }

  Future<void> _printReport(Future<Uint8List> Function() render) async {
    if (hidden) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t.hodl_board.monthly.unhide)));
      return;
    }
    if (_printingReport) return;
    _printingReport = true;
    final name = "hodl-${DateFormat('yyyy-MM', 'en_US').format(month)}.pdf";
    final period = month;
    final reportSelection = selection;
    bool active() =>
        mounted &&
        !hidden &&
        page == _Page.report &&
        month == period &&
        selection == reportSelection &&
        context.read<PreferenceProvider?>()?.isFakeBalanceActive != true;
    try {
      final bytes = await render();
      if (!active()) return;
      try {
        if (await _printChannel.invokeMethod<bool>('printPdf', {'bytes': bytes, 'name': name}) == true) return;
      } on MissingPluginException {
        // The desktop build has no mobile system print channel.
      }
      if (!active()) return;
      await FilePicker.platform.saveFile(fileName: name, bytes: bytes);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t.hodl_board.detail.file_error)));
    } finally {
      _printingReport = false;
    }
  }
}
