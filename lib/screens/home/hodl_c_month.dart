part of 'hodl_board.dart';

extension _CMonth on _BoardState {
  String get cMonthName => t.home_widgets.months_short[month.month - 1];
  int get cPreviousIncoming => _cDeposits(2).first;
  bool _cReceipt(ActivityEntry e) =>
      !e.isPending && e.kind == ActivityKind.received && external.contains(e.tx.transactionHash);
  List<int> _cDeposits(int count) {
    final sums = List.filled(count, 0);
    for (final e in history) {
      if (!_cReceipt(e)) continue;
      final age = (month.year - e.time.year) * 12 + month.month - e.time.month;
      if (age >= 0 && age < count) sums[count - age - 1] += e.sats;
    }
    return sums;
  }

  String cComparison(int change) =>
      change == 0
          ? t.hodl_c.same
          : change > 0
          ? t.hodl_c.more(amount: cBtc(change))
          : t.hodl_c.less(amount: cBtc(-change));
  Widget _cConclusion(int change, {double size = 20}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (change != 0) cText(t.hodl_c.comparison(month: cMonthName), size, bold: true),
      HodlCount(
        key: ValueKey((selection, month, change)),
        value: change,
        builder: (n) => cText(cComparison(n), size, color: c.accent, bold: true),
      ),
    ],
  );

  Widget _cMonthCard() {
    final totals = _cDeposits(7);
    final max = totals.reduce(math.max);
    final received = ledger.rows.where(_cReceipt);
    final marked = received.map((e) => e.time.day).toSet();
    final sent = ledger.rows.where((e) => e.kind == ActivityKind.sent).length;
    final copy = t.hodl_board;
    return cCard(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HodlPress(
            key: const ValueKey('hodl-c-report'),
            onTap: () => go(_Page.report),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: _cConclusion(totals.last - totals[5])),
                    Icon(Icons.chevron_right_rounded, color: c.sub, size: 22),
                  ],
                ),
                const SizedBox(height: 18),
                cGrow(
                  (p) => Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (final (i, value) in totals.indexed)
                        Expanded(
                          child: Column(
                            children: [
                              SizedBox(
                                height: 76,
                                child: Align(
                                  alignment: Alignment.bottomCenter,
                                  child: Container(
                                    width: 14,
                                    height: max == 0 ? 3 : math.max(3.0, 72 * value / max * p),
                                    decoration: BoxDecoration(
                                      color: i == 6 ? c.accent : c.mute,
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: cText(t.home_widgets.months_short[(month.month - 7 + i) % 12], 13, color: c.sub),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  key: ValueKey(selection),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              for (final (label, count) in [(copy.metrics.receive, received.length), (copy.metrics.send, sent)]) ...[
                if (label == copy.metrics.send) const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                    decoration: BoxDecoration(color: c.bg, borderRadius: BorderRadius.circular(14)),
                    child: FittedBox(
                      alignment: Alignment.centerLeft,
                      fit: BoxFit.scaleDown,
                      child: cText('$label $count${copy.detail.times}', 15, bold: true),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          if (cOrder != 2)
            HodlPress(
              key: const ValueKey('hodl-c-calendar'),
              onTap: () => go(_Page.calendar),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  cText(t.hodl_c.saved_days(days: marked.length), 16, bold: true),
                  const SizedBox(height: 8),
                  _cGrid(marked, summary: true),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _cGrid(Set<int> marked, {bool summary = false}) {
    final leading = month.weekday % 7;
    final length = DateUtils.getDaysInMonth(month.year, month.month);
    const width = 7;
    Widget cell(int d) {
      if (d < 1 || d > length) return const SizedBox.shrink();
      final selected = summary ? marked.contains(d) : day == d;
      final disabled = offset == 0 && d > today.day;
      return Semantics(
        selected: selected,
        label: shortDate(DateTime(month.year, month.month, d)),
        child: HodlPress(
          key: ValueKey('hodl-c-day-$d'),
          onTap:
              summary || disabled
                  ? null
                  : () => cUpdate(() {
                    day = day == d ? null : d;
                    cLimit = 30;
                  }),
          child: Center(
            child: Container(
              width: summary ? 30 : 36,
              height: summary ? 30 : 36,
              decoration: BoxDecoration(shape: BoxShape.circle, color: selected ? c.accent : Colors.transparent),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  cText(
                    '$d',
                    summary ? 13 : 15,
                    color:
                        selected
                            ? c.card
                            : disabled
                            ? c.mute
                            : c.sub,
                    bold: marked.contains(d),
                    number: true,
                  ),
                  if (!summary && marked.contains(d))
                    Positioned(bottom: 2, child: Icon(Icons.circle, size: 4, color: selected ? c.card : c.accent)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        for (int i = 0; i < leading + length; i += width)
          SizedBox(
            height: summary ? 34 : 44,
            child: Row(children: [for (int j = 0; j < width; j++) Expanded(child: cell(i + j + 1 - leading))]),
          ),
      ],
    );
  }

  Widget _cMonthPicker() {
    final earliest = history.lastOrNull?.time ?? today;
    final canBack = month.isAfter(DateTime(earliest.year, earliest.month));
    void move(int delta) => cUpdate(() {
      offset += delta;
      day = null;
      cLimit = 30;
    });
    final l = MaterialLocalizations.of(context);
    return Row(
      children: [
        pressIcon(
          Icon(Icons.chevron_left, color: c.ink),
          l.previousMonthTooltip,
          canBack ? () => move(1) : null,
          key: const ValueKey('hodl-c-previous'),
          width: 44,
        ),
        Expanded(child: cText(l.formatMonthYear(month), 18, bold: true, align: TextAlign.center)),
        pressIcon(
          Icon(Icons.chevron_right, color: c.ink),
          l.nextMonthTooltip,
          offset > 0 ? () => move(-1) : null,
          key: const ValueKey('hodl-c-next'),
          width: 44,
        ),
      ],
    );
  }

  Widget _cValue(String label, int value, {bool emphasis = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        Expanded(child: cText(label, 15, color: emphasis ? c.ink : c.sub, bold: emphasis)),
        const SizedBox(width: 8),
        Expanded(
          child: FittedBox(
            alignment: Alignment.centerRight,
            fit: BoxFit.scaleDown,
            child: HodlCount(
              key: ValueKey((month, label, value)),
              value: value,
              builder: (n) => cText(cBtc(n), 16, number: true, bold: true, color: emphasis ? c.accent : c.ink),
            ),
          ),
        ),
      ],
    ),
  );

  List<Widget> _cReport() {
    final b = t.hodl_c;
    final copy = t.hodl_board;
    final src = scopedHistory;
    final previous = DateTime(month.year, month.month - 1);
    final length = DateUtils.getDaysInMonth(month.year, month.month);
    final last = DateUtils.getDaysInMonth(previous.year, previous.month);
    final prior = List.filled(last, 0), now = List.filled(offset == 0 ? today.day : length, 0);
    for (final e in history) {
      if (!_cReceipt(e) || e.time.isBefore(previous)) continue;
      if (e.time.isBefore(month)) {
        prior[e.time.day - 1] += e.sats;
      } else if (DateUtils.isSameMonth(e.time, month) && e.time.day <= now.length) {
        now[e.time.day - 1] += e.sats;
      }
    }
    for (final list in [now, prior]) {
      for (int i = 1; i < list.length; i++) {
        list[i] += list[i - 1];
      }
    }
    return [
      _cMonthPicker(),
      cCard(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            cText(scope, 14, color: c.sub),
            const SizedBox(height: 8),
            _cConclusion(src.incoming - prior.last, size: 22),
            const SizedBox(height: 20),
            cGrow(
              (v) => CustomPaint(
                size: const Size(double.infinity, 128),
                painter: _CCumulative(now, prior, math.max(length, last), v, c),
              ),
              key: ValueKey(month),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                cText(t.home_widgets.months_short[previous.month - 1], 14, color: c.sub),
                cText(cMonthName, 14, color: c.accent, bold: true),
              ],
            ),
            const SizedBox(height: 12),
            cText(copy.flow_detail.note, 13, color: c.sub),
          ],
        ),
      ),
      cCard(
        Column(
          children: [
            cTitle(b.print_flow),
            const SizedBox(height: 8),
            _cValue(b.print_opening(month: cMonthName), ledger.opening),
            _cValue(b.print_receive, src.incoming),
            _cValue(b.print_send, -src.outgoing),
            if (src.moved != 0) _cValue(copy.metrics.transfer, src.moved),
            _cValue(ledger.unknownFee ? copy.detail.confirmed_fees : copy.metrics.fee, -ledger.fees),
            Divider(color: c.line),
            _cValue(
              b.print_end(date: shortDate(DateTime(month.year, month.month, now.length))),
              ledger.closing,
              emphasis: true,
            ),
          ],
        ),
      ),
      cCard(cTitle(copy.transactions, onTap: () => go(_Page.calendar)), onTap: () => go(_Page.calendar)),
      KeyedSubtree(
        key: const ValueKey('hodl-c-print'),
        child: cButton(copy.detail.save_pdf, cPrintMonth, primary: true),
      ),
      cText(b.print_note, 13, color: c.sub),
    ];
  }

  List<Widget> _cCalendar() {
    final src = scopedHistory;
    final m = t.hodl_board.metrics;
    final rows =
        ledger.rows
            .where(
              (e) =>
                  (day == null || day == e.time.day) &&
                  (cFilter == 0 || (cFilter == 1 ? e.kind == ActivityKind.received : e.kind == ActivityKind.sent)),
            )
            .toList();
    return [
      _cMonthPicker(),
      cCard(_cGrid(ledger.rows.map((e) => e.time.day).toSet()), padding: 12),
      cSegments(
        [m.all, m.receive, m.send],
        cFilter,
        (v) => cUpdate(() {
          cFilter = v;
          cLimit = 30;
        }),
        flat: true,
      ),
      if (rows.isEmpty) cCard(cText(t.hodl_board.panels.no_activity, 15, color: c.sub)),
      for (final e in rows.take(cLimit)) _cTransaction(e, src),
      if (rows.length > cLimit) cButton(t.hodl_board.detail.view_all, () => cUpdate(() => cLimit += 30)),
    ];
  }

  Widget _cTransaction(ActivityEntry e, HodlHistory src) {
    final m = t.hodl_board.metrics;
    final delta = HodlLedger.delta(e);
    final label =
        src.transfer(e) != null
            ? m.transfer
            : switch (e.kind) {
              ActivityKind.received => m.receive,
              ActivityKind.sent => m.send,
              ActivityKind.internalTransfer => m.transfer,
              ActivityKind.organized => m.consolidate,
            };
    return cCard(
      Row(
        children: [
          CircleAvatar(
            radius: 19,
            backgroundColor: delta > 0 ? c.soft : c.bg,
            child: Icon(delta > 0 ? Icons.south_west : Icons.north_east, size: 18, color: delta > 0 ? c.accent : c.sub),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                cText(label, 16, bold: true),
                cText('${shortDate(e.time)} · ${e.walletName}', 13, color: c.sub, lines: 2),
              ],
            ),
          ),
          Expanded(
            child: FittedBox(
              alignment: Alignment.centerRight,
              fit: BoxFit.scaleDown,
              child: cText(
                '${delta > 0 ? "+" : ""}${cBtc(delta)}',
                15,
                number: true,
                bold: true,
                color: delta > 0 ? c.accent : c.ink,
              ),
            ),
          ),
        ],
      ),
      padding: 16,
      onTap: () => _cTxSheet(e, src, label),
    );
  }

  void _cTxSheet(ActivityEntry entry, HodlHistory source, String title) {
    final copy = t.hodl_board.history;
    final metrics = t.hodl_board.metrics;
    final transfer = source.transfer(entry);
    final delta = HodlLedger.delta(entry);
    final rate = price(entry.time);
    final time = DateFormat('yyyy-MM-dd HH:mm', 'en_US').format(entry.time);
    cSheet<void>(
      title,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          cText(time, 14, color: c.sub),
          const SizedBox(height: 6),
          if (transfer == null)
            cText(entry.walletName, 17, bold: true)
          else ...[
            cText('${transfer.sender} → ${transfer.receiver}', 17, bold: true),
            _cValue(copy.moved, transfer.sats),
          ],
          _cValue('$scope · ${copy.balance_change}', delta, emphasis: true),
          if (entry.paysFee)
            if (entry.isFeeUnknown)
              cText(t.hodl_board.detail.fee_note, 14, color: c.sub)
            else
              _cValue(metrics.fee, entry.tx.fee),
          if (transfer != null) cText(copy.transfer_note, 14, color: c.sub),
          const SizedBox(height: 12),
          cText('${copy.tx_price} · ${krw(rate)}', 14, color: c.sub),
          const SizedBox(height: 20),
          cButton(t.confirm, () => Navigator.pop(context), primary: true),
        ],
      ),
    );
  }
}

class _CCumulative extends CustomPainter {
  final List<int> current, prior;
  final int days;
  final double progress;
  final _CColors colors;
  const _CCumulative(this.current, this.prior, this.days, this.progress, this.colors);
  @override
  void paint(Canvas canvas, Size size) {
    final peak = math.max(1, math.max(current.last, prior.last));
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * progress, size.height));
    void line(List<int> series, Color tone, bool fill) {
      var previousY = size.height - 3;
      final path = Path()..moveTo(0, previousY);
      for (final (i, n) in series.indexed) {
        final x = size.width * i / days, y = size.height - 3 - (size.height - 8) * n / peak;
        path.lineTo(x, previousY);
        previousY = y;
        path.lineTo(size.width * (i + 1) / days, y);
      }
      if (fill) {
        final area =
            Path.from(path)
              ..lineTo(size.width * series.length / days, size.height)
              ..lineTo(0, size.height)
              ..close();
        canvas.drawPath(area, Paint()..color = tone.withValues(alpha: .10));
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = tone
          ..strokeWidth = 3
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke,
      );
    }

    line(prior, colors.mute, false);
    line(current, colors.accent, true);
  }

  @override
  bool shouldRepaint(_CCumulative old) =>
      progress != old.progress || colors.dark != old.colors.dark || current != old.current || prior != old.prior;
}
