part of 'hodl_board.dart';

extension _CBalance on _BoardState {
  DateTime _cStart(int length) => DateTime(today.year, today.month, today.day + 1 - length);

  // History is newest first, with pending rows grouped ahead of confirmed rows.
  int get cDelta30 {
    final start = _cStart(30);
    var net = 0;
    for (final e in history) {
      if (e.isPending) continue;
      if (e.time.isBefore(start)) break;
      net += HodlLedger.delta(e);
    }
    return net;
  }

  HodlLedger _cBalanceWindow() {
    final start =
        cPeriod == 3
            ? DateUtils.dateOnly(history.lastOrNull?.isPending == false ? history.last.time : today)
            : _cStart(const [7, 30, 365][cPeriod]);
    return HodlLedger(history, start, _cStart(0), closing);
  }

  Widget cBalance() {
    final b = t.hodl_c;
    final m = t.hodl_board.metrics;
    final window = _cBalanceWindow();
    final rate = fiat && !hidden ? price(today) : null;
    final periodName = [m.week, b.bal_days, m.year, b.bal_all][cPeriod];
    final note =
        hidden
            ? '••••••'
            : fiat
            ? ((rate ?? 0) > 0 ? b.bal_rate : m.price_error)
            : '${_cChange(window.net)} · $periodName';

    return KeyedSubtree(
      key: const ValueKey('hodl-c-balance'),
      child: cCard(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              KeyedSubtree(
                key: const ValueKey('hodl-c-balance-unit'),
                child: cSegments([b.bal_amount, b.bal_value], fiat ? 1 : 0, (i) => cUpdate(() => fiat = i == 1)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 16, 4, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [_cBalanceAmount(rate), const SizedBox(height: 2), cText(note, 15, color: c.sub)],
                ),
              ),
              SizedBox(key: const ValueKey('hodl-c-balance-chart'), height: 110, child: _cBalanceChart(window)),
              const SizedBox(height: 12),
              KeyedSubtree(
                key: const ValueKey('hodl-c-balance-period'),
                child: cSegments(
                  [m.week, b.bal_month, m.year, m.all],
                  cPeriod,
                  (i) => cUpdate(() => cPeriod = i),
                  flat: true,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  _cBalanceStat('in', b.bal_in, window.received),
                  _cBalanceStat('out', b.bal_out, window.sent + window.fees),
                  _cBalanceStat('pockets', t.hodl_board.pockets, cPocketCount, tap: cPockets),
                ],
              ),
            ],
          ),
        ),
        padding: 16,
      ),
    );
  }

  String _cChange(int delta) {
    final b = t.hodl_c;
    if (delta == 0) return b.bal_same;
    final amount = cBtc(delta.abs());
    return delta > 0 ? b.bal_up(amount: amount) : b.bal_down(amount: amount);
  }

  // Split before multiplying so a large balance in sats cannot overflow Int64.
  String _cWon(int sats, int rate) {
    final won = (sats ~/ 100000000) * rate + ((sats % 100000000) * rate + 50000000) ~/ 100000000;
    final numbers = fmt;
    var amount = numbers.format(won);
    if (LocaleSettings.currentLocale.languageCode == 'ko' && won >= 10000) {
      final units = (won + 5000) ~/ 10000;
      amount = [
        if (units >= 10000) '${numbers.format(units ~/ 10000)}억',
        if (units % 10000 != 0) '${numbers.format(units % 10000)}만',
        '',
      ].join(' ');
    }
    return t.hodl_c.bal_worth(amount: amount);
  }

  Widget _cBalanceAmount(int? rate) {
    final size = fiat ? 30.0 : 34.0;
    final style = cStyle(
      size,
      weight: FontWeight.w700,
      height: fiat ? 1.3 : 1.2,
      number: true,
    ).copyWith(letterSpacing: -size * .02);
    Widget label(String value) =>
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: style));
    if (hidden) return label('••••••');
    if (fiat && (rate == null || rate <= 0)) return label('—');
    return HodlCount(
      key: ValueKey((selection, fiat)),
      value: closing,
      builder: (sats) => label(fiat ? _cWon(sats, rate!) : cBtc(sats)),
    );
  }

  Widget _cBalanceStat(String id, String title, int value, {VoidCallback? tap}) => Expanded(
    child: HodlPress(
      key: ValueKey('hodl-c-balance-$id'),
      onTap: tap,
      child: Container(
        decoration: id == 'in' ? null : BoxDecoration(border: Border(left: BorderSide(color: c.line))),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          children: [
            FittedBox(fit: BoxFit.scaleDown, child: cText(title, 14, color: c.sub)),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child:
                  hidden
                      ? cText('••••••', 16, bold: true)
                      : HodlCount(
                        key: ValueKey((id, selection, cPeriod, value)),
                        value: value,
                        builder:
                            (n) => cText(
                              id == 'pockets' ? t.hodl_c.bal_count(count: fmt.format(n)) : cBtc(n, unit: false),
                              16,
                              number: true,
                              bold: true,
                            ),
                      ),
            ),
          ],
        ),
      ),
    ),
  );

  // Day zero is the close preceding this period. All periods include today.
  List<double> _cBalanceSeries(HodlLedger window, bool inWon) {
    final start = window.start;
    final days =
        DateTime.utc(
          today.year,
          today.month,
          today.day,
        ).difference(DateTime.utc(start.year, start.month, start.day)).inDays +
        1;
    final balances = [window.opening, ...window.series(days)];
    final values = <double>[];
    for (var i = 0; i <= 60; i++) {
      final day = i * days ~/ 60;
      final sats = balances[day];
      if (!inWon || sats == 0) {
        values.add(sats.toDouble());
      } else {
        final rate = price(DateTime(start.year, start.month, start.day + day - 1));
        if (rate == null || rate <= 0) return [];
        values.add(sats / 1e8 * rate);
      }
    }
    return values;
  }

  Widget _cBalanceChart(HodlLedger window, {bool? inWon}) {
    final won = inWon ?? fiat;
    final locked = won && !plusPreview;
    // The teaser uses a blurred BTC silhouette only. Never draw a hidden wallet's series.
    final points = hidden ? <double>[] : _cBalanceSeries(window, won && !locked);
    final palette = c;
    final b = t.hodl_c;
    final chart =
        points.isEmpty
            ? Center(child: cText(hidden ? '••••••' : t.hodl_board.metrics.incomplete_prices, 14, color: c.sub))
            : Semantics(
              image: true,
              label: won ? b.bal_won_trend : b.bal_trend,
              child: RepaintBoundary(
                child: cGrow(
                  (progress) =>
                      CustomPaint(painter: _CBalanceArea(points, palette.soft, palette.accent, progress, locked)),
                  key: ValueKey((selection, cPeriod, won, locked)),
                ),
              ),
            );
    if (!locked) return chart;
    return HodlPress(
      key: const ValueKey('hodl-c-balance-plus'),
      onTap: cPlus,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeSemantics(child: chart),
          Center(
            child: Container(
              decoration: BoxDecoration(color: c.btn, borderRadius: BorderRadius.circular(14)),
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Align(
                widthFactor: 1,
                heightFactor: 1,
                child: cText(b.bal_question, 15, bold: true, color: c.btnInk, align: TextAlign.center),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CBalanceArea extends CustomPainter {
  const _CBalanceArea(this.values, this.fill, this.stroke, this.progress, this.blur);

  final List<double> values;
  final Color fill, stroke;
  final double progress;
  final bool blur;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress == 0 || size.isEmpty) return;
    final lo = values.reduce(math.min);
    final hi = values.reduce(math.max);
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = size.width * i / (values.length - 1);
      final y = size.height - 8 - (hi == lo ? .5 : (values[i] - lo) / (hi - lo)) * (size.height - 20);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final area =
        Path.from(path)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close();
    final filter = blur ? const MaskFilter.blur(BlurStyle.normal, 7) : null;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * progress, size.height));
    canvas.drawPath(
      area,
      Paint()
        ..color = fill
        ..maskFilter = filter,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = stroke
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 3
        ..maskFilter = filter,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CBalanceArea old) =>
      old.values != values || old.progress != progress || old.fill != fill || old.stroke != stroke || old.blur != blur;
}
