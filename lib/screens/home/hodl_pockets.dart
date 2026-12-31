part of 'hodl_board.dart';

// Pocket selection is local to this page. Initially inherit the board's selection.
class _PocketFilters {
  int axis = 0, sort = 0;
  int? group, walletId;
  bool all = false, missing = false;

  void clear() {
    group = null;
    missing = false;
  }

  void reset() {
    clear();
    all = false;
    walletId = null;
    axis = sort = 0;
  }
}

typedef _Pocket = ({WalletItemBase wallet, UtxoState output, List<String> tags, String memo, int age, Color color});

extension _BoardPockets on _BoardState {
  static const _cardColor = Color(0xff222225);
  static const _rule = Color(0xff343437);
  static const _edge = Radius.circular(23);
  static const _shades = [Color(0xff7fcef8), Color(0xffbca8ff), Color(0xffdbff56)];

  Iterable<Widget> pocketsScreen() sync* {
    final f = _pocketFilters;
    final copy = t.hodl_board.pocket;
    final available = vm.data.wallets;
    final chosen = available.where((w) => w.id == f.walletId).firstOrNull;
    final selected =
        f.all
            ? available
            : chosen == null
            ? wallets
            : [chosen];
    final label =
        selected.length == available.length
            ? t.hodl_board.metrics.all_wallets
            : selected.length == 1
            ? selected.single.name
            : t.hodl_board.panels.selected(count: selected.length);
    yield _pocketHeader(label, selected);
    if (hidden) {
      yield Container(
        decoration: BoxDecoration(color: _cardColor, borderRadius: BorderRadius.circular(23)),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
        child: Column(
          children: [
            _pocketIcon(Icons.visibility_off_outlined, _lime),
            const SizedBox(height: 15),
            text(copy.masked, size: 17, bold: true),
            const SizedBox(height: 10),
            text(copy.unmask_note, size: 13, color: _muted),
            const SizedBox(height: 10),
            secondaryButton(copy.unmask, toggle),
          ],
        ),
      );
      return;
    }

    final rows = <_Pocket>[];
    final totals = [0, 0, 0], counts = [0, 0, 0];
    final todayUtc = DateTime.utc(today.year, today.month, today.day);
    final colors = {for (final (i, w) in available.indexed) w.id: _pocketColor(i)};
    final internal = {
      for (final e in allEntries)
        if (e.kind == ActivityKind.internalTransfer) e.tx.transactionHash,
    };
    final date = DateFormat(t.hodl_board.metrics.full_date_pattern, 'en_US');
    int missing = 0, total = 0;
    _Pocket? sample;
    int priority(_Pocket p) =>
        p.output.isChange
            ? 1
            : internal.contains(p.output.transactionHash)
            ? 2
            : 0;
    for (final wallet in selected) {
      final tags = vm.data.utxoTagNamesOf(wallet.id);
      final transactions = {for (final tx in vm.data.transactionRecordsOf(wallet.id)) tx.transactionHash: tx};
      for (final output in vm.data.utxosOf(wallet.id)) {
        if (output.isPending) continue;
        final day = output.timestamp.toLocal();
        final age = math.max(0, todayUtc.difference(DateTime.utc(day.year, day.month, day.day)).inDays);
        final tx = transactions[output.transactionHash];
        final _Pocket item = (
          wallet: wallet,
          output: output,
          tags: tags[output.utxoId] ?? const <String>[],
          memo: tx?.memo?.trim() ?? '',
          age: age,
          color: colors[wallet.id] ?? _lime,
        );
        final group =
            f.axis == 0
                ? (output.amount < 100000
                    ? 0
                    : output.amount < 1000000
                    ? 1
                    : 2)
                : (age < 30
                    ? 0
                    : age < 365
                    ? 1
                    : 2);
        totals[group] += output.amount;
        counts[group]++;
        total += output.amount;
        final empty = item.tags.isEmpty && item.memo.isEmpty;
        if (empty) missing++;
        if (tx != null &&
            (sample == null ||
                priority(item) > priority(sample) ||
                (priority(item) == priority(sample) && output.timestamp.isAfter(sample.output.timestamp)))) {
          sample = item;
        }
        if ((f.group == null || group == f.group) && (!f.missing || empty)) rows.add(item);
      }
    }
    rows.sort((a, b) {
      final x = a.output, y = b.output;
      final order = switch (f.sort) {
        1 => x.timestamp.compareTo(y.timestamp),
        2 => y.amount.compareTo(x.amount),
        3 => x.amount.compareTo(y.amount),
        _ => y.timestamp.compareTo(x.timestamp),
      };
      return order != 0 ? order : x.utxoId.compareTo(y.utxoId);
    });
    yield _pocketHero(total, totals, counts, date);
    if (sample != null) yield _pocketFlow(sample, priority(sample));
    yield _pocketToolbar(missing);
    yield _pocketListHeading(rows.length);
    if (rows.isEmpty) {
      yield Container(
        decoration: const BoxDecoration(color: _cardColor, borderRadius: BorderRadius.vertical(bottom: _edge)),
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 22),
        child: text(t.hodl_board.metrics.no_pockets, size: 13, color: _muted),
      );
    }
    for (final (i, item) in rows.indexed) {
      yield Builder(builder: (_) => _pocketListItem(item, date, i == rows.length - 1));
    }
  }

  Color _pocketColor(int i) => _WidgetHome._walletColors[i % _WidgetHome._walletColors.length];

  Widget _pocketIcon(IconData icon, Color color, {double size = 40}) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color.withValues(alpha: .1), borderRadius: BorderRadius.circular(size * .35)),
    child: Icon(icon, size: 18, color: color),
  );

  Widget _pocketHeader(String label, List<WalletItemBase> selected) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 0, 2, 12),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: HodlPress(
              key: const ValueKey('hodl-pocket-wallet'),
              onTap: () => _pickPocketWallet(selected),
              child: SizedBox(
                height: 38,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    walletScopeIcon(selected, size: 18),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: CoconutTypography.body2_14_Bold.copyWith(fontSize: 15, color: Colors.white),
                      ),
                    ),
                    const Icon(Icons.expand_more, size: 18),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Align(
            alignment: Alignment.centerRight,
            widthFactor: 1,
            child: HodlPress(
              key: const ValueKey('hodl-pocket-help'),
              onTap: _pocketHelp,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 38),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: text(t.hodl_board.pocket.help, size: 12, color: _muted)),
                    const SizedBox(width: 4),
                    const Icon(Icons.info_outline, size: 16, color: _muted),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  void _pocketHelp() {
    final copy = t.hodl_board.pocket;
    panel<void>(
      copy.help,
      (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          sheetNote(copy.explanation, muted: false),
          sheetSummary([text(copy.age_title, bold: true), sheetNote(copy.age_note)]),
          sheetNote(copy.record_note, muted: false),
          const SizedBox(height: 12),
          editAction(t.confirm, () => Navigator.pop(ctx), primary: true),
        ],
      ),
    );
  }

  Future<void> _pickPocketWallet(List<WalletItemBase> selected) async {
    final copy = t.hodl_board.pocket;
    final all = vm.data.wallets;
    final counts = [
      for (final w in all)
        if (!hidden) vm.data.utxosOf(w.id).where((u) => !u.isPending).length,
    ];
    final amounts = [
      for (final w in all)
        if (!hidden) vm.data.confirmedBalanceOf(w.id),
    ];
    int value(List<int> values, int i) => i == 0 ? values.fold(0, (a, b) => a + b) : values[i - 1];
    final choice = await panel<int>(
      copy.picker,
      (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          sheetNote(copy.picker_note),
          for (int i = 0; i <= all.length; i++)
            _pocketOption(
              i == 0 ? t.hodl_board.metrics.all_wallets : all[i - 1].name,
              i == 0
                  ? selected.length == all.length
                  : selected.length == 1 && selected.single.id == all[i - 1].id && all.length > 1,
              () => Navigator.pop(ctx, i),
              description:
                  hidden
                      ? t.hodl_board.balance_hidden
                      : '${copy.count(count: value(counts, i))} · ${amount(value(amounts, i))}',
              key: ValueKey(i == 0 ? 'hodl-pocket-wallet-all' : 'hodl-pocket-wallet-${all[i - 1].id}'),
              leading:
                  i == 0
                      ? _pocketIcon(Icons.account_balance_wallet_outlined, _lime, size: 34)
                      : walletIcon(all[i - 1], size: 34),
              last: i == all.length,
            ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    changePockets(() {
      _pocketFilters
        ..all = choice == 0
        ..walletId = choice == 0 ? null : all[choice - 1].id
        ..clear();
    });
  }

  Widget _pocketOption(
    String label,
    bool selected,
    VoidCallback choose, {
    String? description,
    Key? key,
    Widget? leading,
    required bool last,
  }) => Semantics(
    selected: selected,
    child: HodlPress(
      key: key,
      onTap: choose,
      child: Container(
        constraints: BoxConstraints(minHeight: description == null ? 59 : 71),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: _rule))),
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            if (leading != null) ...[leading, const SizedBox(width: 10)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  text(label, bold: true),
                  if (description != null) ...[const SizedBox(height: 4), text(description, size: 12, color: _muted)],
                ],
              ),
            ),
            if (selected) const Icon(Icons.check, size: 20, color: _muted),
          ],
        ),
      ),
    ),
  );

  Widget _pocketHero(int total, List<int> totals, List<int> counts, DateFormat date) {
    final copy = t.hodl_board.pocket, f = _pocketFilters;
    final labels =
        f.axis == 1
            ? copy.ages
            : displayBtc
            ? copy.btc_sizes
            : copy.sizes;
    final top = totals.fold<int>(1, math.max);
    return Container(
      decoration: BoxDecoration(color: _cardColor, borderRadius: BorderRadius.circular(23)),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 18),
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(child: text(copy.current(count: counts.reduce((a, b) => a + b)), size: 13, color: _muted)),
                    const SizedBox(width: 6),
                    Flexible(child: text(t.hodl_board.as_of(date: date.format(today)), size: 12, color: _muted)),
                  ],
                ),
                const SizedBox(height: 7),
                count(total, size: 29),
                const SizedBox(height: 19),
                boardSegments(
                  'hodl-pocket-axis',
                  [copy.by_size, copy.by_age],
                  f.axis,
                  (i) => changePockets(() {
                    f.axis = i;
                    f.group = null;
                  }),
                  firstFraction: 65 / 165,
                ),
              ],
            ),
          ),
          const SizedBox(height: 11),
          Row(
            spacing: 4,
            children: [
              for (int i = 0; i < 3; i++)
                Expanded(flex: i == 1 ? 11 : 10, child: _pocketGroup(i, labels[i], counts[i], totals[i], top)),
            ],
          ),
          const SizedBox(height: 3),
          Center(child: text(copy.legend(unit: coinUnit), size: 11, color: _muted)),
        ],
      ),
    );
  }

  Widget _pocketGroup(int i, String label, int n, int sats, int top) {
    final color = _shades[i], f = _pocketFilters;
    final selected = f.group == i;
    final disabled = n == 0;
    final size = math.max(42.0, (75 * math.sqrt(sats / top)).roundToDouble());
    final delay = [0, 45, 95][i];
    final duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : Duration(milliseconds: 320 + delay);
    return Semantics(
      selected: selected,
      enabled: !disabled,
      child: Opacity(
        opacity: disabled ? .52 : 1,
        child: HodlPress(
          key: ValueKey('hodl-pocket-group-$i'),
          onTap: disabled ? null : () => changePockets(() => f.group = selected ? null : i),
          child: Container(
            decoration: BoxDecoration(
              color: selected ? color.withValues(alpha: .08) : null,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: selected ? color : Colors.transparent),
            ),
            padding: const EdgeInsets.fromLTRB(1, 6, 1, 10),
            child: Column(
              children: [
                SizedBox(
                  height: 80,
                  child: Center(
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey((f.axis, n, sats)),
                      tween: Tween(begin: 0.0, end: 1.0),
                      duration: duration,
                      curve: Interval(delay / (320 + delay), 1, curve: Curves.easeOut),
                      builder:
                          (_, progress, child) => Transform.translate(
                            offset: Offset(0, 3 * (1 - progress)),
                            child: Transform.scale(scale: .94 + .06 * progress, child: child),
                          ),
                      child: CustomPaint(
                        foregroundPainter: (disabled || selected) ? _PocketRing(disabled ? null : color) : null,
                        child: Container(
                          width: size,
                          height: size,
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: disabled ? null : Border.all(color: Colors.white12),
                            gradient:
                                disabled
                                    ? null
                                    : RadialGradient(
                                      center: const Alignment(-.4, -.8),
                                      radius: 1.14,
                                      colors: [
                                        const Color(0x94ffffff),
                                        color,
                                        Color.lerp(color, const Color(0xff373344), .28)!,
                                      ],
                                      stops: const [0, .28, 1],
                                    ),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: HodlCount(
                              value: n,
                              builder: (v) {
                                final value = t.hodl_board.pocket.count(count: v);
                                final split = value.split(v.toString());
                                final style = CoconutTypography.body3_12_Bold.copyWith(
                                  color: disabled ? _muted : const Color(0xff171921),
                                  fontSize: 11,
                                );
                                return Text.rich(
                                  TextSpan(
                                    style: style,
                                    children: [
                                      TextSpan(text: split.first),
                                      TextSpan(
                                        text: '$v',
                                        style: style.copyWith(fontSize: 17, fontWeight: FontWeight.w800),
                                      ),
                                      if (split.length > 1) TextSpan(text: split.last),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 7),
                SizedBox(
                  height: 17,
                  child: FittedBox(fit: BoxFit.scaleDown, child: text(label, size: 11, color: _muted)),
                ),
                const SizedBox(height: 2),
                SizedBox(
                  height: 19,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: HodlCount(value: sats, builder: (v) => text(coinNumber(v), bold: true, size: 13)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pocketFlow(_Pocket item, int priority) {
    final copy = t.hodl_board.pocket;
    final date = DateFormat.MMMd(LocaleSettings.currentLocale.languageCode).format(item.output.timestamp.toLocal());
    final subtitle = switch (priority) {
      2 => copy.transfer_note(date: date),
      1 => copy.change_note(date: date),
      _ => copy.flow_note,
    };
    return HodlPress(
      key: const ValueKey('hodl-pocket-flow'),
      onTap: () async {
        if (await allowPreview(t.hodl_board.panels.pocket_flow) && mounted && !hidden) {
          showFlow(item.wallet, item.output);
        }
      },
      child: Container(
        constraints: const BoxConstraints(minHeight: 74),
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 14),
        decoration: BoxDecoration(color: _cardColor, borderRadius: BorderRadius.circular(20)),
        child: Row(
          spacing: 12,
          children: [
            _pocketIcon(Icons.account_tree_outlined, _shades[1]),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(child: text(copy.flow, bold: true, size: 15)),
                      const SizedBox(width: 4),
                      Container(
                        decoration: BoxDecoration(
                          color: _lime.withValues(alpha: .08),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        child: text('PLUS', size: 11, color: _lime, bold: true),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  text(subtitle, size: 12, color: _muted),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 15, color: _muted),
          ],
        ),
      ),
    );
  }

  Widget _pocketToolbar(int missing) {
    final f = _pocketFilters;
    final copy = t.hodl_board.pocket;
    final color = f.missing ? _bg : const Color(0xffdedee3);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 12, 2, 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            flex: 2,
            child: Semantics(
              selected: f.missing,
              child: HodlPress(
                key: const ValueKey('hodl-pocket-missing'),
                onTap: () => changePockets(() => f.missing = !f.missing),
                child: Container(
                  decoration: BoxDecoration(
                    color: f.missing ? _lime : const Color(0xff313135),
                    borderRadius: BorderRadius.circular(30),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  constraints: const BoxConstraints(minHeight: 40),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      Icon(f.missing ? Icons.check : Icons.sell_outlined, color: color, size: 16),
                      Flexible(child: text(copy.missing(count: missing), size: 13, color: color, bold: true)),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: HodlPress(
              key: const ValueKey('hodl-pocket-sort'),
              onTap: _sortPockets,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 39),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    Flexible(child: text(copy.sorts[f.sort], color: _muted, size: 12)),
                    const Icon(Icons.expand_more, color: _muted, size: 15),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _sortPockets() async {
    final copy = t.hodl_board.pocket;
    final choice = await panel<int>(
      copy.sort,
      (ctx) => Column(
        children: [
          for (final (i, label) in copy.sorts.indexed)
            _pocketOption(
              i == 0 ? copy.newest : label,
              i == _pocketFilters.sort,
              () => Navigator.pop(ctx, i),
              last: i == copy.sorts.length - 1,
            ),
        ],
      ),
    );
    if (mounted && choice != null) changePockets(() => _pocketFilters.sort = choice);
  }

  Widget _pocketListHeading(int n) {
    final f = _pocketFilters;
    final copy = t.hodl_board.pocket;
    final filtered = f.group != null || f.missing;
    return Container(
      decoration: const BoxDecoration(color: _cardColor, borderRadius: BorderRadius.vertical(top: _edge)),
      padding: const EdgeInsets.fromLTRB(18, 15, 18, 0),
      child: Container(
        constraints: const BoxConstraints(minHeight: 37),
        padding: const EdgeInsets.only(bottom: 9),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _rule))),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          spacing: 6,
          children: [
            Flexible(child: text(filtered ? copy.selected(count: n) : copy.all(count: n), bold: true)),
            Flexible(
              child:
                  filtered
                      ? HodlPress(
                        key: const ValueKey('hodl-pocket-clear'),
                        onTap: () => changePockets(f.clear),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 31),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 4,
                            children: [
                              Flexible(child: text(copy.clear, size: 12, color: _muted)),
                              const Icon(Icons.close, size: 14, color: _muted),
                            ],
                          ),
                        ),
                      )
                      : text(copy.columns, size: 12, color: _muted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pocketListItem(_Pocket item, DateFormat date, bool last) {
    final u = item.output;
    final label =
        item.tags.isNotEmpty
            ? '#${item.tags.first}'
            : item.memo.isNotEmpty
            ? item.memo
            : u.isChange
            ? t.change
            : t.receive;
    return Container(
      decoration: BoxDecoration(
        color: _cardColor,
        borderRadius: last ? const BorderRadius.vertical(bottom: _edge) : null,
      ),
      padding: EdgeInsets.fromLTRB(18, 0, 18, last ? 6 : 0),
      child: HodlPress(
        key: ValueKey(('hodl-pocket', item.wallet.id, u.utxoId)),
        onTap: () => pocketDetail(item.wallet, u, item.tags),
        child: Container(
          constraints: const BoxConstraints(minHeight: 73),
          decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: _rule))),
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            spacing: 6,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Row(
                      spacing: 8,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(color: item.color, shape: BoxShape.circle),
                        ),
                        if (u.isLocked)
                          Icon(Icons.lock_outline, size: 14, color: _muted, semanticLabel: t.hodl_board.metrics.locked),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: CoconutTypography.body2_14_Bold.copyWith(color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      '${item.wallet.name} · ${date.format(u.timestamp.toLocal())}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: CoconutTypography.body3_12.copyWith(color: _muted),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: 4,
                  children: [
                    FittedBox(fit: BoxFit.scaleDown, child: text(amount(u.amount), bold: true)),
                    text(t.hodl_board.pocket.days(count: item.age), size: 12, color: _muted),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 15, color: _muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// A dashed empty group and a solid outline just outside a selected bubble.
class _PocketRing extends CustomPainter {
  const _PocketRing(this.color);
  final Color? color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint =
        Paint()
          ..style = PaintingStyle.stroke
          ..color = color ?? Colors.white30;
    if (color != null) {
      canvas.drawCircle(size.center(Offset.zero), size.width / 2 + 3.5, paint);
      return;
    }
    final bounds = (Offset.zero & size).deflate(2);
    const step = math.pi * 2 / 24;
    for (int i = 0; i < 24; i++) {
      canvas.drawArc(bounds, step * i, step * .55, false, paint);
    }
  }

  @override
  bool shouldRepaint(_PocketRing oldDelegate) => oldDelegate.color != color;
}
