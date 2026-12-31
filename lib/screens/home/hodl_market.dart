part of 'hodl_board.dart';

extension _BoardMarket on _BoardState {
  String _money(num? value) {
    if (value == null) return t.hodl_board.metrics.no_price;
    return marketUsd
        ? '\$${NumberFormat('#,##0.##', LocaleSettings.currentLocale.languageCode).format(value)}'
        : krw(value.round());
  }

  String _change(num? start, num? end) {
    if (start == null || start <= 0 || end == null) return '—';
    final delta = (end / start - 1) * 100;
    return '${delta > 0 ? '+' : ''}${NumberFormat('0.00', LocaleSettings.currentLocale.languageCode).format(delta)}%';
  }

  Widget _marketInfo(String title, String content) => HodlPress(
    key: const ValueKey('hodl-market-help'),
    onTap:
        () => panel<void>(
          title,
          (ctx) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [sheetNote(content), secondaryButton(t.confirm, () => Navigator.pop(ctx))],
          ),
        ),
    child: SizedBox.square(
      dimension: 32,
      child: Icon(Icons.info_outline, size: 16, color: _muted, semanticLabel: title),
    ),
  );

  Iterable<Widget> marketScreen() sync* {
    final c = t.hodl_board.market_view;
    final labels = t.hodl_board;
    yield scopeBar();
    yield const SizedBox(height: 12);
    yield periodButtons();
    yield const SizedBox(height: 12);
    if (hidden) {
      yield boardTile([
        const Icon(Icons.visibility_off_outlined),
        const SizedBox(height: 10),
        text(labels.hidden_note, bold: true),
      ]);
      return;
    }
    final modes = [c.rainbow, c.fear, c.price, c.spiral];
    final history = marketUsd ? vm.data.dailyPrices(FiatCode.USD, days: 800) ?? <int>[] : prices;
    final live = vm.data.priceOf(marketUsd ? FiatCode.USD : FiatCode.KRW);
    int? rateAt(int i) {
      final index = history.length - days + i;
      final n =
          i == days - 1
              ? live
              : index < 0
              ? null
              : history[index];
      return n == null || n <= 0 ? null : n;
    }

    final dates = [
      for (int i = 0; i < days; i++) DateTime(ledger.start.year, ledger.start.month, ledger.start.day + i),
    ];
    final indices = {for (final (i, date) in dates.indexed) date: i};
    final rates = [for (int i = 0; i < days; i++) rateAt(i)];
    final deposits = ledger.rows.where(_canMarkSaving).toList();
    final groups = <int, List<ActivityEntry>>{};
    for (final e in deposits) {
      final index = indices[DateUtils.dateOnly(e.time)];
      if (index != null) (groups[index] ??= []).add(e);
    }
    final active = indices[marketSelected];
    final chosen =
        active != null && groups.containsKey(active)
            ? active
            : groups.isEmpty
            ? null
            : groups.keys.reduce(math.max);
    final externalCount = labels.cards.deposits(count: deposits.length);
    String dayLabel(DateTime d) =>
        '${shortDate(d)} (${DateFormat.E(LocaleSettings.currentLocale.languageCode).format(d)})';
    String names(List<ActivityEntry> entries) => entries.map((e) => e.walletName).toSet().join(', ');
    int sum(List<ActivityEntry> entries) => entries.fold(0, (a, e) => a + e.sats);
    void open(int index, [ActivityEntry? only]) {
      if (!mounted || hidden) return;
      updateMarket(() => marketSelected = dates[index]);
      final entries = only == null ? groups[index]! : [only];
      final rate = rates[index];
      final sats = sum(entries);
      panel<void>(
        '${dayLabel(dates[index])} · ${labels.metrics.received}',
        (ctx) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            sheetSummary([
              row(labels.history.receiver, names(entries)),
              row(labels.detail.received_amount, _signed(sats), color: _lime),
              const Divider(),
              row(labels.history.tx_price, _money(rate)),
              row(c.value, _money(rate == null ? null : sats.toDouble() * rate / 1e8)),
            ]),
            sheetNote(labels.metrics.value_note),
            secondaryButton(c.back, () => Navigator.pop(ctx)),
          ],
        ),
      );
    }

    Widget entry(int i, List<ActivityEntry> entries, VoidCallback tap, {bool selected = false}) => HodlPress(
      key: selected ? const ValueKey('hodl-market-current') : null,
      onTap: tap,
      child: Container(
        padding: EdgeInsets.fromLTRB(selected ? 14 : 0, 12, selected ? 10 : 0, 12),
        decoration:
            selected
                ? BoxDecoration(color: const Color(0xff19191c), borderRadius: BorderRadius.circular(15))
                : const BoxDecoration(border: Border(bottom: BorderSide(color: _historyRule))),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  text('${dayLabel(dates[i])} · ${names(entries)}', bold: true),
                  const SizedBox(height: 2),
                  text('${_money(rates[i])} / BTC', size: 12, color: _muted),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              flex: 2,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: text(_signed(sum(entries)), bold: true, color: _lime),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right, size: 16, color: _muted),
          ],
        ),
      ),
    );
    Future<void> showList() async {
      final e = await panel<ActivityEntry>(
        externalCount,
        (ctx) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            sheetNote('${periods[period]} · ${labels.detail.price_at_receipt}'),
            for (final e in deposits) entry(indices[DateUtils.dateOnly(e.time)]!, [e], () => Navigator.pop(ctx, e)),
          ],
        ),
      );
      if (e != null && mounted) open(indices[DateUtils.dateOnly(e.time)]!, e);
    }

    final isSpiral = marketMode == 3;
    final ready = marketMode != 1 && (isSpiral || rates.any((n) => n != null));
    final note = [c.band, c.unavailable, c.line_note, c.loop][marketMode];
    final chartUnit = switch (marketMode) {
      1 => '${c.index_label} · 0–100',
      3 => c.one_week,
      _ => '1 BTC · ${marketUsd ? c.usd_unit : c.krw_unit}',
    };
    final hasVisibleDeposit = isSpiral || groups.keys.any((day) => rates[day] != null);

    final height = isSpiral ? 217.0 : 180.0;
    yield Container(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 4),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(color: _surface, borderRadius: BorderRadius.circular(23)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: text(c.title, size: 17, bold: true)),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(color: _bg, borderRadius: BorderRadius.circular(11)),
                child: Row(
                  children: [
                    for (final currency in ['KRW', 'USD'])
                      HodlPress(
                        key: ValueKey('hodl-market-$currency'),
                        onTap: () => updateMarket(() => marketUsd = currency == 'USD'),
                        child: Container(
                          width: 43,
                          height: 27,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: marketUsd == (currency == 'USD') ? const Color(0xff313135) : null,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: FittedBox(
                            child: text(
                              currency,
                              size: 11,
                              bold: true,
                              color: marketUsd == (currency == 'USD') ? _lime : _muted,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              _marketInfo(
                c.help,
                [c.tap, c.safety, c.band, c.unavailable, labels.metrics.value_note, c.loop].join('\n\n'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          boardSegments('hodl-market', modes, marketMode, (v) => updateMarket(() => marketMode = v)),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: text(chartUnit, size: 12, color: _muted)),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    const Icon(Icons.circle, size: 8, color: _lime),
                    const SizedBox(width: 6),
                    Flexible(child: text(externalCount, size: 12)),
                  ],
                ),
              ),
            ],
          ),
          if (ready)
            TweenAnimationBuilder<double>(
              key: ValueKey((marketMode, marketUsd, selection, period)),
              tween: Tween(begin: 0, end: 1),
              duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 580),
              curve: Curves.easeOutCubic,
              builder: (_, v, _) {
                final painter = _MarketPainter(
                  marketMode,
                  rates,
                  dates,
                  groups.keys.toSet(),
                  chosen,
                  marketUsd,
                  v,
                  shortDate,
                );
                return FittedBox(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (event) {
                      final index = painter.nearest(event.localPosition);
                      if (index != null) open(index);
                    },
                    child: CustomPaint(size: Size(328, height), painter: painter),
                  ),
                );
              },
            )
          else
            SizedBox(
              height: 154,
              child: Center(child: text(marketMode == 1 ? c.unavailable : labels.metrics.price_error, color: _muted)),
            ),
          const SizedBox(height: 12),
          if (ready) ...[
            text('$note${chosen != null && hasVisibleDeposit ? ' ${c.tap}' : ''}', size: 12, color: _muted),
            if (!isSpiral && rates.contains(null)) text(labels.metrics.incomplete_prices, size: 12, color: _muted),
          ],
          const SizedBox(height: 10),
          if (chosen != null) ...[
            entry(chosen, groups[chosen]!, () => open(chosen), selected: true),
            HodlPress(
              key: const ValueKey('hodl-market-all'),
              onTap: showList,
              child: Container(
                alignment: Alignment.center,
                constraints: const BoxConstraints(minHeight: 43),
                child: text('$externalCount ${c.view_all}  ›', size: 13, bold: true),
              ),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Center(child: text(c.empty, color: _muted)),
            ),
        ],
      ),
    );
    if (deposits.isNotEmpty) {
      final total = sum(deposits);
      final complete = groups.keys.every((i) => rates[i] != null);
      final weighted =
          complete ? groups.entries.fold<double>(0, (a, g) => a + sum(g.value).toDouble() * rates[g.key]!) : null;
      final average = weighted == null ? null : weighted / total;
      yield _averageCard(total, average, rates.last, history, showList);
    }
    yield _marketCompare(rateAt(-1), rates);
    yield text(c.safety, size: 12, color: _muted);
  }

  Widget _averageCard(int total, double? average, int? last, List<int> history, VoidCallback showList) {
    final c = t.hodl_board.market_view;
    final d = t.hodl_board.detail;
    final year = history.reversed.take(365).where((v) => v > 0).toList();
    final min = year.isEmpty ? 0 : year.reduce(math.min);
    final max = year.isEmpty ? 0 : year.reduce(math.max);
    Future<void> explain() async {
      final more = await panel<bool>(
        c.calculation,
        (ctx) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            sheetNote(c.formula_note),
            sheetSummary([
              row(c.deposit_sum, _money(average == null ? null : total * average / 1e8)),
              row(c.total, amount(total)),
              const Divider(),
              row(c.average, _money(average), color: _lime),
            ]),
            sheetNote(c.safety),
            secondaryButton(c.view_deposits, () => Navigator.pop(ctx, true)),
          ],
        ),
      );
      if (more == true && mounted && !hidden) showList();
    }

    return boardTile([
      Row(
        children: [
          Expanded(child: text(c.average, size: 17, bold: true)),
          HodlPress(
            key: const ValueKey('hodl-market-calc'),
            onTap: explain,
            child: SizedBox(
              height: 30,
              child: Row(
                children: [
                  text(c.formula, size: 12, color: _muted),
                  const SizedBox(width: 4),
                  const Icon(Icons.info_outline, size: 15, color: _muted),
                ],
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 6),
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(children: [text(_money(average), size: 25, bold: true), text(' / BTC', color: _muted, bold: true)]),
      ),
      const SizedBox(height: 10),
      row(c.total, amount(total)),
      row(c.reference_price, _money(last)),
      row(c.change, _change(average, last)),
      if (average != null && last != null && year.length == 365 && max > min) ...[
        const SizedBox(height: 12),
        text(c.range, size: 13, color: _muted),
        const SizedBox(height: 8),
        SizedBox(
          height: 52,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                height: 8,
                decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(8)),
              ),
              Align(
                alignment: Alignment((last - min) * 2 / (max - min) - 1, 0),
                child: const SizedBox(width: 4, height: 18, child: ColoredBox(color: Colors.white)),
              ),
              Align(
                alignment: Alignment((average - min) * 2 / (max - min) - 1, 0),
                child: const Icon(Icons.circle, size: 12, color: _lime),
              ),
              Align(alignment: Alignment.topCenter, child: text(d.weighted_average, size: 10, color: _lime)),
              Align(alignment: Alignment.bottomCenter, child: text(t.hodl_board.panels.as_of, size: 10)),
            ],
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(child: text(_money(min), size: 11, color: _muted)),
            Flexible(child: text(_money(max), size: 11, color: _muted)),
          ],
        ),
      ],
      const SizedBox(height: 8),
      text(average == null ? t.hodl_board.metrics.incomplete_prices : d.average_note, size: 12, color: _muted),
    ]);
  }

  Widget _marketCompare(int? prior, List<int?> rates) {
    final c = t.hodl_board.market_view;
    final pct = _change(prior, rates.last);
    final values = [prior, ...rates];
    final hasData = values.any((v) => v != null);
    final start = DateTime(ledger.start.year, ledger.start.month, ledger.start.day - 1);
    void trend() => panel<void>(
      '${t.bitcoin} · ${c.compare}',
      (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          sheetNote(c.benchmark),
          sheetSummary([
            if (hasData) _chart(values),
            if (values.contains(null)) text(t.hodl_board.metrics.incomplete_prices, size: 12, color: _muted),
            row(shortDate(start), _money(prior)),
            row(shortDate(today), _money(rates.last)),
            row(t.bitcoin, pct, color: _lime),
          ]),
          secondaryButton(t.confirm, () => Navigator.pop(ctx)),
        ],
      ),
    );
    return boardTile([
      Row(
        children: [
          Expanded(child: text(c.compare, size: 17, bold: true)),
          HodlPress(
            onTap: trend,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: text('${t.hodl_board.panels.criteria} ⓘ', size: 12, color: _muted),
            ),
          ),
        ],
      ),
      text('${shortDate(ledger.start)} – ${shortDate(today)}', size: 12, color: _muted),
      for (final label in [t.bitcoin, 'S&P 500', c.gold, c.ethereum, c.cpi])
        HodlPress(
          onTap: label == t.bitcoin ? trend : null,
          child: Container(
            constraints: const BoxConstraints(minHeight: 45),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _historyRule))),
            child: Row(
              children: [
                Expanded(flex: 3, child: text(label, size: 13, bold: true)),
                Expanded(
                  flex: 4,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(height: 9, color: Colors.white.withValues(alpha: .035)),
                      if (label == t.bitcoin && prior != null && rates.last != null && rates.last != prior)
                        Align(
                          alignment: rates.last! > prior ? Alignment.centerRight : Alignment.centerLeft,
                          child: FractionallySizedBox(widthFactor: .5, child: Container(height: 9, color: _lime)),
                        ),
                      Container(height: 18, width: 1, color: Colors.white30),
                    ],
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  flex: 2,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: text(
                        label == t.bitcoin ? pct : '—',
                        size: 13,
                        color: label == t.bitcoin ? _lime : _muted,
                        bold: true,
                      ),
                    ),
                  ),
                ),
                if (label == t.bitcoin)
                  const Icon(Icons.chevron_right, size: 14, color: _muted)
                else
                  const SizedBox(width: 14),
              ],
            ),
          ),
        ),
      const SizedBox(height: 8),
      text(c.comparison, size: 12, color: _muted),
    ]);
  }
}

class _MarketPainter extends CustomPainter {
  _MarketPainter(this.mode, this.rates, this.dates, this.markers, this.selected, this.usd, this.progress, this.label);
  final int mode;
  final List<int?> rates;
  final List<DateTime> dates;
  final Set<int> markers;
  final int? selected;
  final bool usd;
  final double progress;
  final String Function(DateTime) label;
  bool get _spiral => mode == 3;
  int get _span => math.max(1, dates.length - 1);
  int get _step => usd ? 1000 : 1000000;
  late final _values = rates.nonNulls.where((p) => p > 0).toList();
  late final _low = _values.isEmpty ? 0 : math.max(0, (_values.reduce(math.min) ~/ _step - 1) * _step);
  late final _high = _values.isEmpty ? _step : ((_values.reduce(math.max) / _step).ceil() + 1) * _step;
  double _x(int i) => dates.length == 1 ? 183.5 : 48 + 271 * i / _span;

  Offset _coil(double i, [double? radius]) {
    final angle = (dates.first.weekday - 1 + i) * math.pi * 2 / 7 - math.pi / 2;
    return const Offset(154, 109) + Offset.fromDirection(angle, radius ?? (18 + 65 * i / _span));
  }

  Offset? _point(int i) {
    if (i < 0 || i >= dates.length) return null;
    if (_spiral) return _coil(i.toDouble());
    final value = i < rates.length ? rates[i] : null;
    if (value == null || value <= 0) return null;
    return Offset(_x(i), 151 - (value - _low) * 138 / (_high - _low));
  }

  // The caller passes coordinates in the original 328-wide chart space.
  int? nearest(Offset localPosition) {
    int? best;
    double radius = 32;
    for (final i in markers) {
      final position = _point(i);
      if (position == null) continue;
      final d = (position - localPosition).distance;
      if (d < radius) {
        best = i;
        radius = d;
      }
    }
    return best;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (dates.isEmpty) return;
    canvas.save();
    final h = _spiral ? 217.0 : 180.0;
    canvas.scale(size.width / 328, size.height / h);
    void caption(
      String value,
      double x,
      double y, {
      double anchor = .5,
      Color color = const Color(0xffbbbbc5),
      double font = 12,
    }) {
      final p = TextPainter(
        text: TextSpan(
          text: value,
          style: CoconutTypography.body3_12.copyWith(
            fontSize: font,
            color: color,
            fontWeight: FontWeight.w600,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      p.paint(canvas, Offset(x - p.width * anchor, y - p.height * .84));
      p.dispose();
    }

    void stroke(Path path, Color color, double width) => canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color
        ..strokeWidth = width,
    );
    final pen =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1;
    if (_spiral) {
      for (final r in [18.0, 40.0, 62.0, 84.0]) {
        canvas.drawCircle(const Offset(154, 109), r, pen..color = const Color(0x18ffffff));
      }
      final format = DateFormat.E(LocaleSettings.currentLocale.languageCode);
      for (int j = 0; j < 7; j++) {
        final i = j.toDouble(), p = _coil(i, 99);
        canvas.drawLine(_coil(i, 15), _coil(i, 86), pen..color = const Color(0x22ffffff));
        caption(
          format.format(DateTime(dates.first.year, dates.first.month, dates.first.day + j)),
          p.dx,
          p.dy + 4,
          font: 12,
        );
      }
      final last = (dates.length - 1).toDouble(), tip = _coil(last);
      final path = Path()..moveTo(_coil(0).dx, _coil(0).dy);
      for (int k = 1; k <= last * 10 * progress; k++) {
        final p = _coil(k / 10);
        path.lineTo(p.dx, p.dy);
      }
      stroke(
        path,
        const Color(0xffad9af8),
        last > 180
            ? 0.55
            : last > 45
            ? 1.5
            : 2.7,
      );
      caption(t.hodl_board.metrics.live, 320, 18, anchor: 1, color: const Color(0xffe0ff6d));
      stroke(
        Path()
          ..moveTo(296, 24)
          ..lineTo(272, 24)
          ..lineTo(tip.dx, tip.dy),
        const Color(0x80bade62),
        1,
      );
      caption(t.hodl_board.goal_detail.beginning, 154, 113, font: 11);
    } else {
      if (mode == 0) {
        const colors = [0xffff7880, 0xffffa369, 0xffffd467, 0xff9feda2, 0xff67dddd, 0xff6ba3fa, 0xffab8dfe];
        for (final (j, color) in colors.indexed) {
          final band = Path();
          for (int k = 0; k < 50; k++) {
            final u = (k < 25 ? k : 49 - k) / 24;
            final n = j + (k < 25 ? -.8 : .12);
            final y = 13 + 138 * (.1 + n * .138 + .13 * (1 - u) - .02 * math.sin(u * math.pi));
            if (k == 0) {
              band.moveTo(48, y);
            } else {
              band.lineTo(48 + 271 * u, y);
            }
          }
          canvas.drawPath(band..close(), Paint()..color = Color(color).withValues(alpha: .32));
        }
      }
      final fmt = NumberFormat.decimalPattern(LocaleSettings.currentLocale.languageCode);
      for (int j = 0; j < 3; j++) {
        final y = 13.0 + 69 * j, value = _high - (_high - _low) * j / 2;
        for (double x = 48; x < 319; x += 7) {
          canvas.drawLine(Offset(x, y), Offset(x + 3, y), pen..color = const Color(0x38ffffff));
        }
        if (_values.isNotEmpty) caption(fmt.format((value / (usd ? 1 : 10000)).round()), 40, y + 4, anchor: 1);
      }
      caption(label(dates.first), 43, 177, anchor: 0);
      if (dates.length > 2) caption(label(dates[(_span / 2).round()]), 183.5, 177);
      if (dates.length > 1) caption(label(dates.last), 321, 177, anchor: 1);
      if (selected != null && _point(selected!) != null) {
        final x = _x(selected!);
        for (double y = 13; y < 151; y += 7) {
          canvas.drawLine(Offset(x, y), Offset(x, y + 3), pen..color = const Color(0xa6def676));
        }
      }
      canvas.clipRect(Rect.fromLTWH(0, 0, 328 * progress, h));
      final gradient =
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x4090c3ff), Color(0x0390c3ff)],
            ).createShader(const Rect.fromLTRB(48, 13, 319, 151));
      Path? path;
      double firstX = 0, lastX = 0;
      for (int i = 0; i <= dates.length; i++) {
        final p = _point(i);
        if (p == null) {
          if (path == null) continue;
          if (mode == 2) {
            canvas.drawPath(
              Path.from(path)
                ..lineTo(lastX, 151)
                ..lineTo(firstX, 151)
                ..close(),
              gradient,
            );
          }
          final color = mode == 2 ? const Color(0xff9ed0ff) : const Color(0xfffafaff);
          if (firstX == lastX) {
            canvas.drawCircle(_point(i - 1)!, 2.4, Paint()..color = color);
          } else {
            stroke(path, color, markers.length > 15 ? 1.6 : 2.3);
          }
          path = null;
        } else {
          if (path == null) {
            firstX = p.dx;
            path = Path()..moveTo(p.dx, p.dy);
          }
          lastX = p.dx;
          path.lineTo(p.dx, p.dy);
        }
      }
    }
    final fill = Paint();
    for (final i in [
      ...markers.where((i) => i != selected),
      if (selected != null && markers.contains(selected)) selected!,
    ]) {
      final p = _point(i);
      if (p == null || (_spiral && i > _span * progress)) continue;
      final r = markers.length > 15 ? 3.35 : 5.45;
      if (i == selected) {
        canvas.drawCircle(p, r + 5, fill..color = const Color(0x38dbff55));
        canvas.drawCircle(p, r + 5, pen..color = const Color(0xe6e0ff67));
      }
      canvas.drawCircle(p, r, fill..color = const Color(0xffe1ff5a));
      canvas.drawCircle(
        p,
        r,
        pen
          ..strokeWidth = 1.85
          ..color = const Color(0xff181a12),
      );
      pen.strokeWidth = 1;
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarketPainter old) =>
      old.mode != mode ||
      old.rates != rates ||
      old.dates != dates ||
      old.markers != markers ||
      old.selected != selected ||
      old.usd != usd ||
      old.progress != progress ||
      old.label != label;
}
