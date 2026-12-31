part of 'hodl_board.dart';

extension _CGoal on _BoardState {
  static const _levels = [0, 10, 40, 70, 100];

  // Only remember the growth stage, independently for each selection.
  // Spending does not reset the tree. A different goal starts a new tree.
  int _cStage(HomeSavingsGoal? goal) {
    if (goal == null) return 0;
    final key = '${_BoardState.key}tree.$scopeKey';
    final current = _levels.lastIndexWhere((n) => goal.balance * 100 >= goal.target * n).clamp(0, 4);
    final previous = prefs?.getString(key)?.split(':');
    if (previous != null && previous.length == 2 && previous.first == hash('${goal.target}')) {
      final best = (int.tryParse(previous.last) ?? 0).clamp(0, 4);
      if (best >= current) return best;
    }
    final result = '${hash('${goal.target}')}:$current';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && prefs?.getString(key) != result) prefs?.setString(key, result);
    });
    return current;
  }

  Widget _cTreeCard({bool detail = false}) {
    final b = t.hodl_c;
    final g = target;
    final pct = g == null ? 0 : (100 * g.balance ~/ g.target).clamp(0, 100);
    final stage = _cStage(g);
    return KeyedSubtree(
      key: const ValueKey('hodl-c-goal'),
      child: cCard(
        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _CIsland(stage: stage, dark: c.dark, height: detail ? 208 : 150),
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: cText(
                            g == null ? t.hodl_board.metrics.set_target : b.growth(name: b.stages[stage]),
                            18,
                            bold: true,
                          ),
                        ),
                        if (!detail) Icon(Icons.chevron_right_rounded, color: c.sub, size: 22),
                      ],
                    ),
                    if (g != null) ...[
                      const SizedBox(height: 14),
                      cProgress(pct / 100),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: HodlCount(
                              key: ValueKey((pct, selection)),
                              value: pct,
                              builder: (n) => cText('$scope $n%', 15, bold: true, color: c.accent, lines: 2),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: cText(
                              '${t.hodl_board.goal} ${cBtc(g.target)}',
                              14,
                              color: c.sub,
                              align: TextAlign.end,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        padding: 0,
        onTap: detail ? null : () => go(_Page.goal),
      ),
    );
  }

  List<Widget> _cGoalDetail() {
    final copy = t.hodl_board.goal_detail;
    final g = target;
    final stage = _cStage(g);
    return [
      _cTreeCard(detail: true),
      if (g != null)
        cCard(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              cText(copy.current(amount: cBtc(g.balance)), 18, bold: true),
              const SizedBox(height: 8),
              cText(
                g.balance >= g.target
                    ? copy.enough
                    : copy.preview(amount: cBtc(g.target - g.balance), percent: '${g.balance * 100 ~/ g.target}%'),
                15,
                color: c.sub,
              ),
              const SizedBox(height: 16),
              cTitle(copy.levels),
              for (final (i, n) in _levels.indexed)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    children: [
                      Icon(
                        i <= stage ? Icons.check_circle_rounded : Icons.circle_outlined,
                        color: i <= stage ? c.accent : c.mute,
                        size: 19,
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: cText(t.hodl_c.stages[i], 16, bold: i == stage)),
                      cText('$n%', 16, number: true, color: c.sub),
                    ],
                  ),
                ),
            ],
          ),
        ),
      KeyedSubtree(
        key: const ValueKey('hodl-c-set-goal'),
        child: cButton(g == null ? t.hodl_board.metrics.set_target : copy.edit, _cSetGoal, primary: true),
      ),
    ];
  }

  Future<void> _cSetGoal() async {
    final copy = t.hodl_board.goal_detail;
    final storage = goalKey;
    int? next = target?.target;
    final value = await cSheet<int>(
      t.hodl_board.goal_title,
      StatefulBuilder(
        builder:
            (ctx, refresh) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                cText('$scope · ${cBtc(closing)}', 15, color: c.sub),
                const SizedBox(height: 12),
                TextFormField(
                  autofocus: true,
                  initialValue: next == null ? '' : _btc(next!),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: cStyle(22, number: true, weight: FontWeight.w700),
                  decoration: _cInput(
                    '0.0',
                  ).copyWith(fillColor: c.bg, suffixText: 'BTC', helperText: copy.precision, helperMaxLines: 2),
                  onChanged: (s) => refresh(() => next = _readGoal(s)),
                ),
                const SizedBox(height: 16),
                cText(
                  next == null
                      ? copy.invalid
                      : next! <= closing
                      ? copy.enough
                      : copy.preview(amount: cBtc(next! - closing), percent: '${closing * 100 ~/ next!}%'),
                  15,
                  color: c.sub,
                ),
                const SizedBox(height: 18),
                cButton(copy.save, next == null ? null : () => Navigator.pop(ctx, next), primary: true),
              ],
            ),
      ),
    );
    if (!mounted || value == null) return;
    final saved = await prefs!.setInt(storage, value);
    if (!mounted) return;
    if (saved) {
      refreshGoal();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t.errors.storage_write_error)));
    }
  }
}

class _CIsland extends StatelessWidget {
  const _CIsland({required this.stage, required this.dark, required this.height});
  final int stage;
  final bool dark;
  final double height;
  static String? _template;
  static Future<String> _load() async => _template ??= await rootBundle.loadString('assets/images/hodl_c/island.svg');
  static const _night = {
    '#8FD6F2': '#5C7FC4',
    '#E3F4FA': '#C9C3EA',
    '#4DBAD8': '#3F8FB8',
    '#2D93BE': '#2B6E9C',
    '#FFD76B': '#FFF1CF',
    '#A9D3D6': '#7D8FC0',
  };

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: FutureBuilder<String>(
      initialData: _template,
      future: _template == null ? _load() : null,
      builder: (_, snapshot) {
        if (!snapshot.hasData) return const SizedBox.shrink();
        final layers = snapshot.data!.split('<g id="stage-');
        String layer(int i) => '<g id="stage-${layers[i + 1].replaceAll('</svg>', '')}';
        var svg = '${layers.first}${layer(math.min(3, stage))}${stage == 4 ? layer(4) : ''}</svg>';
        if (dark) _night.forEach((day, night) => svg = svg.replaceAll(day, night));
        return SvgPicture.string(svg, fit: BoxFit.cover, alignment: Alignment.bottomCenter, excludeFromSemantics: true);
      },
    ),
  );
}
