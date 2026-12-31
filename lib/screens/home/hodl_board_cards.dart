part of 'hodl_board.dart';

enum _BoardCard {
  distribution,
  goal,
  calendar,
  pockets,
  market,
  recent,
  flow;

  // Keep in the same order as the saved layout choices in the board editor.
  static const layouts = [
    [flow, distribution, market, recent, goal, pockets, calendar],
    [flow, calendar, goal, market, recent, distribution, pockets],
    [pockets, distribution, flow, goal, recent, market, calendar],
  ];
}

extension _BoardCards on _BoardState {
  Widget boardTile(List<Widget> children, {VoidCallback? tap, Color color = _surface}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: HodlPress(
      onTap: tap,
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(23)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      ),
    ),
  );

  Widget underlined(String label, VoidCallback action) => HodlPress(
    onTap: action,
    child: Container(
      constraints: const BoxConstraints(minHeight: 36),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
      child: Text(
        label,
        style: CoconutTypography.body2_14_Bold.copyWith(
          fontSize: 13,
          color: _muted,
          decoration: TextDecoration.underline,
          decorationColor: _muted,
        ),
      ),
    ),
  );

  Iterable<Widget> boardCards() sync* {
    final current = HodlLedger(history, month, DateTime(today.year, today.month, today.day + 1), closing);
    final labels = t.hodl_board.panels;
    if (fiat) {
      yield _healthLink(
        labels.krw_change,
        labels.krw_explanation,
        Icons.show_chart,
        () => openPlus(_Page.analysis),
        color: _historyBlue,
        plus: true,
      );
    }
    for (final card in _BoardCard.layouts[layout]) {
      yield Builder(
        key: ValueKey('hodl-board-card-${card.index}'),
        builder:
            (_) => switch (card) {
              _BoardCard.flow => _flowPreview(current),
              _BoardCard.distribution => _distributionPreview(),
              _BoardCard.market => _pricePreview(),
              _BoardCard.recent => recentCard(),
              _BoardCard.goal => _calendarGoal(),
              _BoardCard.pockets => pocketCard(),
              _BoardCard.calendar => _monthPreview(current),
            },
      );
    }
    yield _healthLink(
      labels.report_month(month: t.home_widgets.months_short[today.month - 1]),
      labels.report_intro,
      Icons.description_outlined,
      () => openPlus(_Page.report),
      color: const Color(0xffbfb3fc),
      plus: true,
    );
    yield Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(child: underlined(t.hodl_board.edit_board, () => go(_Page.edit))),
        Flexible(child: underlined(t.hodl_board.cards.example, criteria)),
      ],
    );
  }

  Widget _headingLink(String label, {Widget? trailing}) => Row(
    children: [
      Expanded(child: text(label, size: 17, bold: true)),
      trailing ?? const Icon(Icons.chevron_right, size: 17, color: _muted),
    ],
  );

  String get _periodLabel => '${shortDate(ledger.start)} – ${shortDate(today)}';

  Widget _distributionPreview() {
    final balances = [for (final w in wallets) vm.data.confirmedBalanceOf(w.id)];
    final pct = NumberFormat('0.#', LocaleSettings.currentLocale.languageCode);
    return boardTile([
      _headingLink(t.hodl_board.panels.storage),
      const SizedBox(height: 14),
      Row(
        children: [
          SizedBox.square(
            dimension: 91,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    key: ValueKey(selection),
                    curve: Curves.easeOutCubic,
                    duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 850),
                    builder: (_, v, _) => CustomPaint(painter: _AllocationRing(balances, v)),
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    text('${wallets.length}', size: 24, bold: true),
                    text(t.hodl_board.panels.wallet, size: 12, color: _muted),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              children: [
                for (final (i, w) in wallets.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        Icon(
                          Icons.circle,
                          size: 9,
                          color: _WidgetHome._walletColors[i % _WidgetHome._walletColors.length],
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            w.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CoconutTypography.body3_12.copyWith(color: Colors.white),
                          ),
                        ),
                        const SizedBox(width: 6),
                        text(closing == 0 ? '—' : '${pct.format(balances[i] * 100 / closing)}%', bold: true),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ], tap: () => go(_Page.distribution));
  }

  Widget _chart(List<int?> values, {List<int>? previous, Set<int> markers = const {}}) => TweenAnimationBuilder<double>(
    key: ValueKey((selection, period, previous != null)),
    tween: Tween(begin: 0, end: 1),
    curve: Curves.easeOutCubic,
    duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 850),
    builder:
        (_, progress, _) => CustomPaint(
          size: Size(double.infinity, previous == null ? 76 : 96),
          painter: _MiniGraph(values, previous, markers, progress),
        ),
  );

  Widget _flowPreview(HodlLedger current) {
    final copy = t.hodl_board.cards;
    final data = flowData();
    final prior = data.prior, series = data.series, previous = data.previous.take(today.day).toList();
    final diff = series.last - previous.last;
    final names = t.home_widgets.months_short;
    final change = amount(diff.abs());
    final parts = (diff > 0 ? copy.more(amount: change) : copy.less(amount: change)).split(change);
    Widget legend(int m, Color color, {bool dashed = false}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dashed)
          for (var i = 0; i < 3; i++)
            Container(width: 3, height: 2, margin: const EdgeInsets.only(right: 2), color: color)
        else
          Container(width: 14, height: 2, color: color),
        const SizedBox(width: 5),
        text(names[m - 1], size: 11, color: _muted),
      ],
    );
    return boardTile([
      _headingLink(t.hodl_board.panels.savings_flow(month: names[current.start.month - 1])),
      const SizedBox(height: 10),
      Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          text(copy.through(day: today.day), size: 18, bold: true),
          count(series.last, color: _lime, size: 18),
          text(copy.received, size: 18, bold: true),
        ],
      ),
      const SizedBox(height: 4),
      if (diff == 0)
        text(copy.equal, size: 13, color: _muted)
      else
        Text.rich(
          TextSpan(
            children: [
              TextSpan(text: parts.first),
              TextSpan(text: change, style: const TextStyle(color: _lime, fontWeight: FontWeight.bold)),
              TextSpan(text: parts.last),
            ],
          ),
          style: CoconutTypography.body2_14.copyWith(fontSize: 13, color: _muted, height: 1.35),
        ),
      const SizedBox(height: 10),
      _chart(series, previous: previous),
      const SizedBox(height: 5),
      Row(children: [legend(month.month, _lime), const SizedBox(width: 12), legend(prior.month, _muted, dashed: true)]),
    ], tap: () => go(_Page.flow));
  }

  Widget _pricePreview() {
    final deposits = ledger.rows.where(_canMarkSaving).toList();
    final values = [
      for (int i = 0; i < days; i++) price(DateTime(ledger.start.year, ledger.start.month, ledger.start.day + i)),
    ];
    int index(DateTime d) =>
        DateTime.utc(
          d.year,
          d.month,
          d.day,
        ).difference(DateTime.utc(ledger.start.year, ledger.start.month, ledger.start.day)).inDays;
    return boardTile([
      _headingLink(t.hodl_board.panels.deposit_price, trailing: plusTag()),
      const SizedBox(height: 4),
      text(_periodLabel, size: 12, color: _muted),
      const SizedBox(height: 12),
      if (values.any((v) => v != null && v > 0)) ...[
        _chart(values, markers: deposits.map((e) => index(e.time)).toSet()),
        if (values.any((v) => v == null || v <= 0)) ...[
          const SizedBox(height: 6),
          text(t.hodl_board.metrics.incomplete_prices, size: 12, color: _muted),
        ],
      ] else
        Center(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: text(t.hodl_board.metrics.incomplete_prices, size: 13, color: _muted),
          ),
        ),
      const SizedBox(height: 12),
      Row(
        children: [
          if (deposits.isNotEmpty) ...[const Icon(Icons.circle, size: 8, color: _lime), const SizedBox(width: 5)],
          Expanded(
            flex: 2,
            child: text(
              deposits.isEmpty ? t.hodl_board.market_view.empty : t.hodl_board.cards.deposits(count: deposits.length),
              size: 12,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Align(
              alignment: Alignment.centerRight,
              child: text(t.hodl_board.panels.compare_market, size: 12, bold: true, color: _lime),
            ),
          ),
          const Icon(Icons.chevron_right, color: _lime, size: 14),
        ],
      ),
    ], tap: () => openPlus(_Page.market));
  }

  Widget recentCard() {
    final entries = ledger.rows.take(3).toList();
    final source = scopedHistory;
    final lastTx = outgoing.firstOrNull;
    return boardTile([
      _headingLink(
        t.hodl_board.panels.recent,
        trailing: HodlPress(
          onTap: openTransactions,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: text('$_periodLabel  ›', size: 12, color: _muted, bold: true),
          ),
        ),
      ),
      if (entries.isEmpty) text(t.hodl_board.panels.no_activity, color: _muted),
      for (final (i, e) in entries.indexed)
        _historyEntry(
          e,
          source,
          showDate: false,
          weekday: null,
          last: i == entries.length - 1,
          compact: true,
          review: lastTx != null && id(e) == id(lastTx) && !flags.containsKey(id(e)),
        ),
    ]);
  }
}

class _MiniGraph extends CustomPainter {
  _MiniGraph(this.values, this.previous, this.markers, this.progress);
  final List<int?> values;
  final List<int>? previous;
  final Set<int> markers;
  final double progress;
  @override
  void paint(Canvas canvas, Size size) {
    final points = [...values.nonNulls.where((n) => previous != null || n > 0), ...?previous];
    if (points.isEmpty) return;
    final high = points.reduce(math.max);
    final low = previous == null ? points.reduce(math.min) : 0;
    Offset at(int i, int value) => Offset(
      5 + (size.width - 10) * i / math.max(values.length - 1, 1),
      high == low ? size.height / 2 : 8 + (size.height - 16) * (high - value) / (high - low),
    );
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * progress, size.height));
    if (previous == null) {
      const colors = [0xffee787b, 0xfff5af60, 0xffffd86a, 0xff85d1ac, 0xff67bae6, 0xff9d8aff, 0xffcc95e8];
      final h = (size.height - 9) / 7;
      for (final (i, c) in colors.indexed) {
        final y = i * h;
        canvas.drawPath(
          Path()
            ..moveTo(0, y + 9)
            ..lineTo(size.width, y)
            ..lineTo(size.width, y + h - 1)
            ..lineTo(0, y + h + 8)
            ..close(),
          Paint()..color = Color(c).withValues(alpha: .29),
        );
      }
    }
    void plot(List<int?> data, Color color, {bool dashed = false}) {
      final pen =
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = dashed ? 1.6 : 2.3
            ..strokeJoin = StrokeJoin.round;
      final path = Path();
      // Keep the full period on the x-axis. Never interpolate across missing closes.
      Offset? last;
      for (final (i, value) in data.indexed) {
        if (value == null || (previous == null && value <= 0)) {
          last = null;
          continue;
        }
        final p = at(i, value);
        if (last == null) {
          path.moveTo(p.dx, p.dy);
          if (previous == null) canvas.drawCircle(p, 1.2, Paint()..color = color);
        } else {
          if (previous != null) path.lineTo(p.dx, last.dy);
          path.lineTo(p.dx, p.dy);
        }
        last = p;
      }
      if (previous != null && data.length == 1 && last != null) path.lineTo(size.width - 5, last.dy);
      if (dashed) {
        for (final metric in path.computeMetrics()) {
          for (double start = 0; start < metric.length; start += 8) {
            canvas.drawPath(metric.extractPath(start, start + 4), pen);
          }
        }
      } else {
        canvas.drawPath(path, pen);
      }
    }

    if (previous != null) plot(previous!, _muted, dashed: true);
    plot(values, previous == null ? Colors.white : _lime);
    for (final i in previous == null ? markers : {values.length - 1}) {
      if (i < 0 || i >= values.length) continue;
      final value = values[i];
      if (value == null || (previous == null && value <= 0)) continue;
      canvas.drawCircle(at(i, value), 5, Paint()..color = _bg);
      canvas.drawCircle(at(i, value), 3.4, Paint()..color = _lime);
    }
  }

  @override
  bool shouldRepaint(_MiniGraph old) =>
      progress != old.progress || values != old.values || previous != old.previous || markers != old.markers;
}
