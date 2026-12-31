part of 'hodl_board.dart';

// The prototype provides address counts in millions, not a count of people.
// No wallet balance or address is sent to a ranking service.
extension _CPlace on _BoardState {
  static const _thresholds = [0, 1, 10, 100, 1000];

  int _grade(int sats) => _thresholds.lastIndexWhere((n) => sats >= n * 100000000).clamp(0, 4);
  Widget _gradeIcon(int index, double size) =>
      SvgPicture.asset('assets/images/hodl_c/grade_$index.svg', width: size, height: size, excludeFromSemantics: true);

  Widget _cRankBanner() {
    final b = t.hodl_c;
    final grade = hidden ? 0 : _grade(closing);
    return HodlPress(
      key: const ValueKey('hodl-c-rank'),
      onTap: hidden ? null : () => go(_Page.place),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(20)),
        child: Row(
          children: [
            if (hidden) Icon(Icons.visibility_off_outlined, color: c.sub, size: 36) else _gradeIcon(grade, 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  cText(
                    hidden
                        ? t.hodl_board.balance_hidden
                        : grade == 0
                        ? b.shrimp
                        : b.grade(amount: fmt.format(_thresholds[grade]), name: b.grades[grade]),
                    14,
                    color: c.sub,
                  ),
                  cText(b.rank_title, 17, bold: true),
                ],
              ),
            ),
            if (!hidden) Icon(Icons.chevron_right_rounded, color: c.sub, size: 20),
          ],
        ),
      ),
    );
  }

  String _rank(double btc) {
    const bands = [
      (1e-5, 51.9),
      (1e-4, 39.2),
      (1e-3, 25.0),
      (.01, 12.8),
      (.1, 4.47),
      (1.0, .97),
      (10.0, .15),
      (100.0, .02),
      (1000.0, .002),
      (10000.0, .000094),
    ];
    if (btc <= bands.first.$1) return '100';
    for (var i = 1; i < bands.length; i++) {
      final (low, a) = bands[i - 1];
      final (high, b) = bands[i];
      if (btc >= high) continue;
      final v = 100 * a * math.pow(b / a, math.log(btc / low) / math.log(high / low)) / 59.7;
      final scale =
          v >= 1
              ? 1
              : v >= .01
              ? 100
              : 1000;
      return NumberFormat('#,##0.###', LocaleSettings.currentLocale.languageCode).format((v * scale).ceil() / scale);
    }
    return '0${fmt.symbols.DECIMAL_SEP}0002';
  }

  Widget _cPlace() {
    final b = t.hodl_c;
    bool manual = false;
    int? entry = 100000000;
    String input = '1';
    return StatefulBuilder(
      builder: (ctx, refresh) {
        final sats = manual ? entry : closing;
        final index = _grade(sats ?? 0);
        final btc = (sats ?? 0) / 100000000;
        final area = btc * 148.94 / 21;
        final number = NumberFormat('#,##0.###', LocaleSettings.currentLocale.languageCode);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            cSegments([b.own, b.manual], manual ? 1 : 0, (i) => refresh(() => manual = i == 1), flat: true),
            if (manual)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: TextFormField(
                  initialValue: input,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: _cInput(
                    'BTC',
                  ).copyWith(suffixText: 'BTC', errorText: entry == null ? t.hodl_board.goal_detail.invalid : null),
                  style: cStyle(20, number: true),
                  onChanged:
                      (v) => refresh(() {
                        input = v;
                        entry = _readGoal(v);
                      }),
                ),
              ),
            if (sats != null) ...[
              const SizedBox(height: 12),
              cCard(
                Column(
                  children: [
                    _gradeIcon(index, 80),
                    const SizedBox(height: 12),
                    cText('${b.grades[index]} · ${cBtc(sats)}', 17, bold: true),
                    const SizedBox(height: 6),
                    cText(b.rank(percent: _rank(btc)), 25, bold: true, color: c.accent, align: TextAlign.center),
                    const SizedBox(height: 18),
                    cProgress(index == 4 ? 1 : btc / _thresholds[index + 1]),
                    const SizedBox(height: 14),
                    cText(b.rank_note, 13, color: c.sub),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              cCard(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    cTitle(b.land),
                    const SizedBox(height: 8),
                    HodlCount(
                      key: ValueKey(sats),
                      value: (area * 1000).round(),
                      builder:
                          (n) => cText('${number.format(n / 1000)} km²', 28, number: true, bold: true, color: c.accent),
                    ),
                    cText(b.field(count: number.format((area / .00714 * 10).round() / 10)), 15, color: c.sub),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              cCard(
                Column(
                  children: [
                    for (final (i, name) in b.grades.indexed)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            _gradeIcon(i, 34),
                            const SizedBox(width: 12),
                            Expanded(child: cText(name, 16, bold: true, color: i == index ? c.accent : c.ink)),
                            cText(i == 0 ? '< 1 BTC' : '≥ ${fmt.format(_thresholds[i])} BTC', 15, color: c.sub),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
