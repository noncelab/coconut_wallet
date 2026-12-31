part of 'hodl_board.dart';

extension _CMarket on _BoardState {
  Widget cMarket() {
    final copy = t.hodl_board;
    final m = copy.metrics;
    final h = copy.market_view;
    if (hidden) return cText(copy.hidden_note, 16);
    if (!plusPreview) return cButton(copy.panels.preview_plus, cPlus);
    final window = _cBalanceWindow();
    final dates = [for (var day = window.start; !day.isAfter(today); day = DateUtils.addDaysToDate(day, 1)) day];
    final rates = [for (final date in dates) price(date) ?? 0];
    final index = {for (final (i, day) in dates.indexed) day: i};
    final amounts = <int, int>{};
    var total = 0;
    // An internal transfer must stay excluded even when only its receiving wallet is selected.
    for (final row in window.rows.where(_canMarkSaving)) {
      final i = index[DateUtils.dateOnly(row.time)]!;
      amounts[i] = (amounts[i] ?? 0) + row.sats;
      total += row.sats;
    }
    final complete = total > 0 && amounts.keys.every((i) => rates[i] > 0);
    final average =
        complete ? amounts.entries.fold<double>(0, (n, e) => n + e.value.toDouble() * rates[e.key]) / total : null;
    final selected = index[marketSelected];
    final active = selected != null && amounts.containsKey(selected) ? selected : amounts.keys.firstOrNull;
    final date = DateFormat(m.full_date_pattern, 'en_US');
    final palette = c;

    Widget metric(String name, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(child: cText(name, 14, color: c.sub)),
          const SizedBox(width: 8),
          Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: cText(value, 16, bold: true, number: true))),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KeyedSubtree(
          key: const ValueKey('hodl-c-market-period'),
          child: cSegments(
            [m.week, t.hodl_c.bal_month, m.year, m.all],
            cPeriod,
            (period) => cUpdate(() {
              cPeriod = period;
              marketSelected = null;
            }),
            flat: true,
          ),
        ),
        const SizedBox(height: 12),
        cCard(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              cTitle(copy.detail.price_and_receipts),
              const SizedBox(height: 8),
              cText(h.line_note, 14, color: c.sub),
              if (rates.every((r) => r <= 0))
                Padding(padding: const EdgeInsets.only(top: 16), child: cText(m.price_error, 15))
              else ...[
                const SizedBox(height: 16),
                SizedBox(
                  key: const ValueKey('hodl-c-market-chart'),
                  height: 170,
                  child: LayoutBuilder(
                    builder: (_, box) {
                      final size = box.biggest;
                      final known = rates.where((r) => r > 0);
                      final low = known.reduce(math.min);
                      final high = known.reduce(math.max);
                      final points = [
                        for (final (i, rate) in rates.indexed)
                          rate <= 0
                              ? null
                              : Offset(
                                12 + (size.width - 24) * (rates.length == 1 ? .5 : i / (rates.length - 1)),
                                12 + (size.height - 24) * (low == high ? .5 : (high - rate) / (high - low)),
                              ),
                      ];
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapUp: (tap) {
                          var best = 26.0;
                          int? hit;
                          for (final i in amounts.keys) {
                            final point = points[i];
                            if (point == null) continue;
                            final distance = (point - tap.localPosition).distance;
                            if (distance < best) {
                              best = distance;
                              hit = i;
                            }
                          }
                          if (hit != null) cUpdate(() => marketSelected = dates[hit!]);
                        },
                        child: RepaintBoundary(
                          child: cGrow(
                            (progress) =>
                                CustomPaint(painter: _CMarketChart(points, amounts, active, palette, progress)),
                            key: ValueKey(cPeriod),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(child: cText(date.format(dates.first), 13, color: c.sub)),
                    cText(m.live, 13, color: c.sub),
                  ],
                ),
                const SizedBox(height: 8),
                cText(h.band, 14, color: c.sub),
                if (amounts.keys.any((i) => rates[i] > 0)) cText(h.tap, 14, color: c.sub),
                if (rates.contains(0)) cText(m.incomplete_prices, 14, color: c.sub),
              ],
              const SizedBox(height: 16),
              if (active == null)
                cText(h.empty, 15)
              else
                Container(
                  key: const ValueKey('hodl-c-market-selection'),
                  decoration: BoxDecoration(color: c.bg, borderRadius: BorderRadius.circular(16)),
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    children: [
                      metric(date.format(dates[active]), cBtc(amounts[active]!)),
                      metric(copy.history.price, krw(rates[active])),
                      metric(h.value, rates[active] <= 0 ? m.no_price : _cWon(amounts[active]!, rates[active])),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        cCard(
          Column(
            key: const ValueKey('hodl-c-market-average'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              metric(h.total, cBtc(total)),
              metric(h.average, total == 0 ? '—' : krw(average?.round())),
              metric(h.reference_price, krw(rates.last)),
              metric(h.change, _change(average, rates.last > 0 ? rates.last : null)),
              const SizedBox(height: 12),
              cText(copy.detail.average_note, 14, color: c.sub),
              cText(h.safety, 14, color: c.sub),
            ],
          ),
        ),
        const SizedBox(height: 12),
        cCard(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              cTitle(t.hodl_c.bal_won_trend),
              const SizedBox(height: 12),
              SizedBox(height: 96, child: _cBalanceChart(window, inWon: true)),
              const SizedBox(height: 12),
              cText(m.value_note, 14, color: c.sub),
            ],
          ),
        ),
      ],
    );
  }
}

class _CMarketChart extends CustomPainter {
  const _CMarketChart(this.points, this.amounts, this.active, this.palette, this.progress);
  final List<Offset?> points;
  final Map<int, int> amounts;
  final int? active;
  final _CColors palette;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * progress, size.height));
    // Illustrative bands only. Prices and markers use actual wallet dates.
    const colors = [0xff5483e7, 0xff46b8a9, 0xff8cc865, 0xfff2cf5b, 0xfff09a4a, 0xffe4604e];
    const stops = [0, 12, 23, 35, 48, 62, 82];
    for (final (i, color) in colors.indexed) {
      final y = size.height * (1.03 - stops[i] / 110);
      final top = size.height * (1.03 - stops[i + 1] / 110);
      final rise = size.height * .29;
      canvas.drawPath(
        Path()
          ..moveTo(0, y)
          ..lineTo(size.width, y - rise)
          ..lineTo(size.width, top - rise)
          ..lineTo(0, top)
          ..close(),
        Paint()..color = Color(color).withValues(alpha: .5),
      );
    }
    final ink =
        Paint()
          ..color = palette.ink
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round;
    Offset? previous;
    for (final p in points) {
      if (p != null) canvas.drawLine(previous ?? p, p, ink);
      previous = p;
    }
    for (final i in [...amounts.keys.where((i) => i != active), if (active != null) active!]) {
      final p = points[i];
      if (p == null) continue;
      final r = math.min(10.0, 3.5 + math.sqrt(amounts[i]! / 1e6) * 1.6);
      if (i == active) canvas.drawCircle(p, r + 4, ink);
      canvas.drawCircle(p, r + 2, Paint()..color = Colors.white);
      canvas.drawCircle(p, r, Paint()..color = const Color(0xff5546dc));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CMarketChart old) =>
      old.points != points ||
      old.progress != progress ||
      old.active != active ||
      old.palette.dark != palette.dark ||
      old.amounts != amounts;
}
