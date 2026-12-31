part of 'hodl_board.dart';

typedef _FlowData =
    ({
      DateTime prior,
      List<int> series,
      List<int> previous,
      List<ActivityEntry> rows,
      Map<int, int> amounts,
      Map<int, int> priorAmounts,
    });

extension _BoardFlow on _BoardState {
  _FlowData flowData() {
    final prior = DateTime(today.year, today.month - 1);
    final current = DateTime(today.year, today.month);
    final cutoff = DateTime(today.year, today.month, today.day + 1);
    final series = List.filled(today.day, 0);
    // Compare month ends without rolling a short month into the next one.
    final previous = List.filled(math.max(today.day, DateUtils.getDaysInMonth(prior.year, prior.month)), 0);
    final amounts = {for (final wallet in wallets) wallet.id: 0};
    final priorAmounts = {...amounts};
    final rows = <ActivityEntry>[];
    // All-wallet classification keeps transfers out even with just the receiving wallet selected.
    for (final entry in allEntries) {
      if (entry.kind != ActivityKind.received || entry.isPending || !amounts.containsKey(entry.walletId)) continue;
      final date = entry.time;
      if (date.isBefore(prior) || !date.isBefore(cutoff)) continue;
      if (date.isBefore(current)) {
        previous[date.day - 1] += entry.sats;
        if (date.day <= today.day) priorAmounts[entry.walletId] = priorAmounts[entry.walletId]! + entry.sats;
      } else {
        rows.add(entry);
        series[date.day - 1] += entry.sats;
        amounts[entry.walletId] = amounts[entry.walletId]! + entry.sats;
      }
    }
    for (final list in [series, previous]) {
      for (int i = 1; i < list.length; i++) {
        list[i] += list[i - 1];
      }
    }
    return (prior: prior, series: series, previous: previous, rows: rows, amounts: amounts, priorAmounts: priorAmounts);
  }

  Iterable<Widget> flowScreen() sync* {
    final data = flowData(), copy = t.hodl_board.flow_detail;
    final rows = data.rows;
    final current = data.series.last;
    final diff = current - data.previous[today.day - 1];
    final priorDay = math.min(today.day, DateUtils.getDaysInMonth(data.prior.year, data.prior.month));
    final compare = shortDate(DateTime(data.prior.year, data.prior.month, priorDay));
    final summary =
        diff > 0
            ? copy.more(date: compare, amount: amount(diff))
            : diff < 0
            ? copy.less(date: compare, amount: amount(-diff))
            : copy.equal(date: compare);
    yield scopeBar();
    yield Padding(
      padding: const EdgeInsets.fromLTRB(2, 21, 2, 17),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          text('${shortDate(month)} – ${shortDate(today)} · ${copy.external}', size: 13, color: _muted),
          const SizedBox(height: 2),
          count(current, size: 29, color: _lime),
          const SizedBox(height: 6),
          text(summary, size: 13, color: _muted),
        ],
      ),
    );
    yield _flowComparison(data);
    final best = rows.isEmpty ? null : rows.reduce((a, b) => a.sats >= b.sats ? a : b);
    yield Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        spacing: 8,
        children: [
          _flowStat(t.hodl_board.detail.received_count, t.wallet_balance_history_screen.flow_count(count: rows.length)),
          _flowStat(copy.average(unit: coinUnit), rows.isEmpty ? '–' : coinNumber((current / rows.length).round())),
          _flowStat(copy.best, best == null ? '–' : shortDate(best.time)),
        ],
      ),
    );
    yield _flowWallets(data);
    yield Container(
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.vertical(top: _historyRadius, bottom: rows.isEmpty ? _historyRadius : Radius.zero),
      ),
      padding: EdgeInsets.fromLTRB(18, 18, 18, rows.isEmpty ? 18 : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: text(copy.receipts(month: t.home_widgets.months_short[today.month - 1]), size: 17, bold: true),
              ),
              HodlPress(
                key: const ValueKey('hodl-flow-calendar'),
                onTap: () => go(_Page.calendar),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    spacing: 4,
                    children: [
                      text(t.hodl_board.calendar, size: 12, color: _muted),
                      const Icon(Icons.chevron_right, size: 14, color: _muted),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (rows.isEmpty)
            Padding(padding: const EdgeInsets.only(top: 10), child: text(copy.empty, size: 13, color: _muted)),
        ],
      ),
    );
    late final source = scopedHistory;
    for (final (i, entry) in rows.indexed) {
      final last = i == rows.length - 1;
      yield Builder(
        builder:
            (_) => Container(
              decoration: BoxDecoration(
                color: _surface,
                borderRadius: last ? const BorderRadius.vertical(bottom: _historyRadius) : null,
              ),
              padding: EdgeInsets.fromLTRB(18, 0, 18, last ? 18 : 0),
              child: _historyEntry(
                entry,
                source,
                showDate: false,
                weekday: null,
                compact: true,
                last: last,
                review: false,
              ),
            ),
      );
    }
    yield Padding(padding: const EdgeInsets.only(top: 12), child: text(copy.note, size: 12, color: _muted));
  }

  Widget _flowStat(String label, String value) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      constraints: const BoxConstraints(minHeight: 72),
      decoration: BoxDecoration(color: _surface, borderRadius: BorderRadius.circular(17)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 4,
        children: [
          FittedBox(fit: BoxFit.scaleDown, child: text(label, size: 11, color: _muted)),
          FittedBox(fit: BoxFit.scaleDown, child: text(value, size: 17, bold: true)),
        ],
      ),
    ),
  );

  Widget _flowTitle(String title, String hint) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    spacing: 8,
    children: [
      Flexible(child: text(title, size: 17, bold: true)),
      Flexible(child: text(hint, size: 13, color: _muted)),
    ],
  );

  Widget _flowWallets(_FlowData data) {
    final copy = t.hodl_board.flow_detail;
    final maxValue = [...data.amounts.values, ...data.priorAmounts.values].fold<int>(1, math.max);
    final previous = t.home_widgets.months_short[data.prior.month - 1];
    final colors = {
      for (final (i, w) in vm.data.wallets.indexed)
        w.id: _WidgetHome._walletColors[i % _WidgetHome._walletColors.length],
    };
    Widget bar(int value, Color color) => TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: value / maxValue),
      duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 600),
      curve: Curves.easeOutCubic,
      builder:
          (_, v, _) => LayoutBuilder(
            builder:
                (_, box) => Container(
                  width: math.max(2.0, box.maxWidth * v),
                  height: 7,
                  decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7)),
                ),
          ),
    );
    return boardTile([
      _flowTitle(copy.wallets, copy.cutoff(unit: coinUnit)),
      const SizedBox(height: 8),
      for (final w in wallets)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            spacing: 9,
            children: [
              SizedBox(
                width: 82,
                child: Row(
                  spacing: 6,
                  children: [
                    Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(color: colors[w.id], borderRadius: BorderRadius.circular(3)),
                    ),
                    Expanded(
                      child: Text(
                        w.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: CoconutTypography.body2_14.copyWith(color: Colors.white, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [bar(data.amounts[w.id]!, _lime), bar(data.priorAmounts[w.id]!, const Color(0xff6d6d75))],
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 108),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: text(coinNumber(data.amounts[w.id]!), size: 13, bold: true),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: text('$previous ${coinNumber(data.priorAmounts[w.id]!)}', size: 11, color: _muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
    ]);
  }

  Widget _flowComparison(_FlowData data) {
    final copy = t.hodl_board.flow_detail;
    final names = t.home_widgets.months_short;
    final current = names[today.month - 1], previous = names[data.prior.month - 1];
    final last = DateUtils.getDaysInMonth(data.prior.year, data.prior.month);
    final maxDay = today.day;
    final key = ('hodl-flow-day', today.year, today.month);
    Widget legend(String label, Color color, {bool dashed = false}) => Row(
      spacing: 5,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dashed)
          Row(spacing: 4, children: [for (int i = 0; i < 2; i++) Container(width: 5, height: 2, color: color)])
        else
          Container(width: 14, height: 2, color: color),
        text(label, size: 11, color: const Color(0xffc7c7ce)),
      ],
    );
    return boardTile([
      _flowTitle(copy.total, copy.hint),
      const SizedBox(height: 10),
      StatefulBuilder(
        builder: (ctx, refresh) {
          final bucket = PageStorage.of(ctx);
          final picked = (bucket.readState(ctx, identifier: key) as int? ?? maxDay).clamp(1, maxDay);
          final a = data.series[picked - 1], b = data.previous[picked - 1], diff = a - b;
          final label = copy.through(month: current, day: picked);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 320 / 150,
                child: TweenAnimationBuilder<double>(
                  key: ValueKey((selection, today)),
                  tween: Tween(begin: 0.0, end: 1.0),
                  curve: Curves.easeOutCubic,
                  duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(ctx) ? 0 : 770),
                  builder: (_, v, _) => CustomPaint(painter: _FlowPainter(data, picked, v)),
                ),
              ),
              const SizedBox(height: 8),
              Row(spacing: 14, children: [legend(current, _lime), legend(previous, _FlowPainter.gray, dashed: true)]),
              const Divider(height: 19, thickness: 1, color: _historyRule),
              row(label, amount(a), color: _lime),
              row(copy.through(month: previous, day: math.min(picked, last)), amount(b)),
              row(
                copy.difference,
                diff == 0 ? copy.same : '${diff > 0 ? '+' : ''}${amount(diff)}',
                color:
                    diff == 0
                        ? Colors.white
                        : diff > 0
                        ? _lime
                        : _historyBlue,
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 30,
                child: Semantics(
                  label: copy.select_day,
                  child: SliderTheme(
                    data: SliderTheme.of(ctx).copyWith(
                      trackHeight: 6,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 12, elevation: 4),
                      overlayShape: SliderComponentShape.noOverlay,
                      tickMarkShape: SliderTickMarkShape.noTickMark,
                      showValueIndicator: ShowValueIndicator.never,
                      activeTrackColor: _lime,
                      inactiveTrackColor: const Color(0x24ffffff),
                      thumbColor: Colors.white,
                    ),
                    child: Slider(
                      key: const ValueKey('hodl-flow-slider'),
                      value: picked.toDouble(),
                      min: 1,
                      max: maxDay.toDouble(),
                      divisions: maxDay > 1 ? maxDay - 1 : null,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      semanticFormatterCallback: (v) => copy.through(month: current, day: v.round()),
                      onChanged:
                          maxDay == 1 ? null : (v) => refresh(() => bucket.writeState(ctx, v.round(), identifier: key)),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ]);
  }
}

class _FlowPainter extends CustomPainter {
  const _FlowPainter(this.data, this.picked, this.progress);
  final _FlowData data;
  final int picked;
  final double progress;
  static const gray = Color(0xff8e8e96);

  @override
  void paint(Canvas canvas, Size size) {
    final high = math.max(1, math.max(data.series.last, data.previous.last));
    const baseline = 128.0;
    double x(int day) => 12 + (day - 1) / 30 * 296;
    double y(int value) => baseline - value / high * 114;
    canvas.save();
    canvas.scale(size.width / 320, size.height / 150);
    final pen =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = const Color(0x1cffffff);
    canvas.drawLine(const Offset(12, baseline), const Offset(308, baseline), pen);
    canvas.drawLine(Offset(x(picked), 6), Offset(x(picked), baseline), pen..color = const Color(0x66ffffff));
    for (final d in [1, 8, 15, 22, 29]) {
      final label = TextPainter(
        text: TextSpan(
          text: t.hodl_board.flow_detail.tick(day: d),
          style: CoconutTypography.body3_12.copyWith(fontSize: 10, color: const Color(0xff8f9098)),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(x(d) - label.width / 2, 149 - label.height));
      label.dispose();
    }
    canvas.clipRect(Rect.fromLTWH(0, 0, 320 * progress, 150));
    void line(List<int> values, int length, Color color, {bool dashed = false}) {
      final path = Path()..moveTo(x(1), baseline);
      for (int i = 0; i < length; i++) {
        path
          ..lineTo(x(i + 1), y(i == 0 ? 0 : values[i - 1]))
          ..lineTo(x(i + 1), y(values[i]));
      }
      pen
        ..color = color
        ..strokeWidth = dashed ? 2 : 3
        ..strokeJoin = StrokeJoin.round;
      if (dashed) {
        for (final m in path.computeMetrics()) {
          for (double pos = 0; pos < m.length; pos += 8) {
            canvas.drawPath(m.extractPath(pos, pos + 4), pen);
          }
        }
      } else {
        canvas.drawPath(path, pen..strokeCap = StrokeCap.round);
      }
    }

    line(data.previous, DateUtils.getDaysInMonth(data.prior.year, data.prior.month), gray, dashed: true);
    line(data.series, data.series.length, _lime);
    void marker(int v, Color color, double r) {
      final point = Offset(x(picked), y(v));
      canvas.drawCircle(point, r + 1, Paint()..color = _surface);
      canvas.drawCircle(point, r - 1, Paint()..color = color);
    }

    marker(data.previous[picked - 1], gray, 4);
    marker(data.series[picked - 1], _lime, 5);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FlowPainter old) => old.data != data || old.picked != picked || old.progress != progress;
}
