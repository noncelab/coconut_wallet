part of 'hodl_board.dart';

extension _BoardGoal on _BoardState {
  static const _soft = Color(0xffa7a7af);
  static final _caption = CoconutTypography.body3_12.copyWith(color: _soft, height: 1.65, letterSpacing: -.49);
  static final _label = CoconutTypography.body2_14_Bold.copyWith(color: Colors.white, height: 1.5, letterSpacing: -.49);
  static final _heading = _label.copyWith(fontSize: 17, height: 1.4, letterSpacing: -.85);

  // Goals are always entered as BTC, independently of the display unit.
  String _btc(int sats) {
    final digits = (sats % 100000000).toString().padLeft(8, '0').replaceFirst(RegExp(r'0+$'), '');
    return '${sats ~/ 100000000}${digits.isEmpty ? '' : '${fmt.symbols.DECIMAL_SEP}$digits'}';
  }

  int? _readGoal(String input) {
    final raw = input.trim().replaceAll(fmt.symbols.DECIMAL_SEP, '.');
    if (!RegExp(r'^(?:[0-9]{1,5}(?:\.[0-9]{0,8})?|\.[0-9]{1,8})$').hasMatch(raw)) return null;
    final parts = raw.split('.');
    final whole = parts.first.isEmpty ? 0 : int.parse(parts.first);
    final sats = whole * 100000000 + (parts.length == 1 ? 0 : int.parse(parts.last.padRight(8, '0')));
    return sats >= 1 && sats <= 10000 * 100000000 ? sats : null;
  }

  String _percentLabel(int tenths) {
    final fraction = tenths % 10;
    return '${tenths ~/ 10}${fraction == 0 ? '' : '${fmt.symbols.DECIMAL_SEP}$fraction'}%';
  }

  Future<void> editGoal() async {
    final copy = t.hodl_board.goal_detail;
    if (hidden) {
      CoconutToast.showToast(context: context, text: copy.unmask, seconds: 2);
      return;
    }
    final storageKey = goalKey;
    final current = target?.target;
    final initial = current == null ? '' : _btc(current);
    final balance = closing;
    final subtitle = '$scope · ${copy.current(amount: amount(balance))}';
    final reset = prefs?.getInt(storageKey) != null;
    int? valid = _readGoal(initial);
    final result = await panel<int>(
      current == null ? t.hodl_board.metrics.set_target : copy.edit,
      (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final n = valid;
          final preview =
              n == null
                  ? copy.invalid
                  : n <= balance
                  ? copy.enough
                  : copy.preview(amount: amount(n - balance), percent: _percentLabel(balance * 1000 ~/ n));
          void submit() {
            if (valid != null) Navigator.pop(ctx, valid);
          }

          final border = OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xff343437)),
          );
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                sheetNote(subtitle),
                const SizedBox(height: 18),
                Text('${t.hodl_board.goal_title} (BTC)', style: _label.copyWith(color: _muted)),
                const SizedBox(height: 8),
                TextFormField(
                  key: const ValueKey('hodl-goal-input'),
                  initialValue: initial,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.done,
                  style: CoconutTypography.heading4_18_NumberBold.copyWith(color: palette.primaryText),
                  cursorColor: palette.primaryText,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: const Color(0xff141417),
                    contentPadding: const EdgeInsets.all(14),
                    enabledBorder: border,
                    focusedBorder: border.copyWith(borderSide: BorderSide(color: palette.inputBorderFocused)),
                  ),
                  onChanged: (s) => update(() => valid = _readGoal(s)),
                  onFieldSubmitted: (_) => submit(),
                ),
                const SizedBox(height: 10),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    preview,
                    style: _label.copyWith(height: 1.65, color: n == null ? const Color(0xffff8052) : _lime),
                  ),
                ),
                Text(copy.precision, style: _caption),
                const SizedBox(height: 12),
                KeyedSubtree(
                  key: const ValueKey('hodl-goal-save'),
                  child: editAction(copy.save, n == null ? null : submit, primary: true),
                ),
                if (reset) editAction(t.hodl_board.metrics.wallet_defaults, () => Navigator.pop(ctx, 0)),
              ],
            ),
          );
        },
      ),
    );
    if (!mounted || result == null || hidden || goalKey != storageKey) return;
    bool saved;
    try {
      saved = result == 0 ? await prefs!.remove(storageKey) : await prefs!.setInt(storageKey, result);
    } catch (_) {
      saved = false;
    }
    if (!mounted) return;
    if (saved) refreshGoal();
    CoconutToast.showToast(context: context, text: saved ? copy.saved : t.errors.storage_write_error, seconds: 2);
  }

  Iterable<Widget> goalScreen() sync* {
    final copy = t.hodl_board.goal_detail;
    final goal = hidden ? null : target;
    yield Padding(
      padding: const EdgeInsets.fromLTRB(2, 9, 2, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$scope · ${t.hodl_board.as_of(date: shortDate(today))}',
            style: _caption.copyWith(fontSize: 13, height: 1.5),
          ),
          const SizedBox(height: 4),
          Text(copy.headline, style: _heading.copyWith(fontSize: 24, height: 1.43, letterSpacing: -1.34)),
        ],
      ),
    );
    yield _goalHero(goal);
    yield Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: KeyedSubtree(
        key: const ValueKey('hodl-goal-edit'),
        child: secondaryButton(hidden || goal != null ? copy.edit : t.hodl_board.metrics.set_target, editGoal),
      ),
    );
    if (goal != null) {
      yield _goalLevels(goal);
    } else if (hidden) {
      yield boardTile([
        Text(copy.levels, style: _heading),
        const SizedBox(height: 8),
        Text(copy.masked, style: _caption),
      ]);
    }
    yield KeyedSubtree(
      key: const ValueKey('hodl-goal-plan'),
      child: _healthLink(
        t.hodl_board.panels.savings_plan,
        copy.plan,
        Icons.track_changes_rounded,
        goal == null ? editGoal : () => openPlus(_Page.plan),
        color: _lime,
        plus: true,
      ),
    );
    yield _goalWallets();
    yield Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(copy.independent, style: _caption));
    yield _goalBlocks();
  }

  Widget _goalHero(HomeSavingsGoal? goal) {
    final copy = t.hodl_board.goal_detail;
    final calendar = t.hodl_board.savings_calendar;
    final small = MediaQuery.sizeOf(context).width <= 360;
    final imageSize = small ? 101.0 : 119.0;
    final delta = goal == null ? 0 : goal.target - closing;
    final title = goal == null ? t.hodl_board.goal_title : calendar.goal(amount: '${_btc(goal.target)} BTC');
    final subtitle =
        hidden
            ? t.hodl_board.balance_hidden
            : goal == null
            ? t.hodl_insights.no_goal
            : delta > 0
            ? calendar.left(amount: amount(delta))
            : delta == 0
            ? calendar.done
            : copy.extra(amount: amount(-delta));
    final large = CoconutTypography.heading1_32_NumberBold.copyWith(
      color: _lime,
      fontSize: small ? 28 : 32,
      height: 1.2,
      letterSpacing: -1.6,
      fontFamilyFallback: const [CoconutTypography.kTextFontFamily],
    );
    return HodlPress(
      key: const ValueKey('hodl-goal-card'),
      onTap: editGoal,
      child: DecoratedBox(
        decoration: BoxDecoration(color: _surface, borderRadius: BorderRadius.circular(23)),
        child: Stack(
          children: [
            Positioned(
              top: 0,
              right: 2,
              child: ColorFiltered(
                colorFilter: const ColorFilter.mode(_surface, BlendMode.screen),
                child: Image.asset(
                  'assets/images/hodl_goal.webp',
                  width: imageSize,
                  height: imageSize,
                  cacheWidth: 360,
                  excludeFromSemantics: true,
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.all(small ? 14 : 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.only(right: imageSize - 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(child: Text(title, style: _label.copyWith(fontSize: small ? 14 : 15))),
                            const SizedBox(width: 5),
                            const Icon(Icons.chevron_right, size: 15),
                          ],
                        ),
                        const SizedBox(height: 5),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child:
                              goal == null || delta <= 0
                                  ? Text(
                                    hidden
                                        ? '•••'
                                        : goal == null
                                        ? t.hodl_board.phone.no_goal
                                        : calendar.achieved,
                                    style: large,
                                  )
                                  : HodlCount(
                                    value: closing * 1000 ~/ goal.target,
                                    builder: (v) => Text(_percentLabel(v), style: large),
                                  ),
                        ),
                        const SizedBox(height: 3),
                        Text(subtitle, style: _caption.copyWith(fontSize: 13, height: 1.5)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  bar(goal?.progress ?? 0),
                  const SizedBox(height: 1),
                  Row(
                    children: [
                      Expanded(child: Text(amount(closing), style: _caption)),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Align(alignment: Alignment.centerRight, child: Text(copy.short_edit, style: _caption)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _goalLevels(HomeSavingsGoal g) {
    final copy = t.hodl_board.goal_detail;
    final m = t.hodl_board.metrics;
    final stages = [m.seed, m.sprout, m.sapling, m.fruit, m.harvest];
    final current = (closing * 4 ~/ g.target).clamp(0, 4);
    int threshold(int i) => (g.target * i + 3) ~/ 4;
    final left = current == 4 ? '' : amount(threshold(current + 1) - closing);
    final parts =
        current == 4
            ? [t.hodl_board.savings_calendar.done]
            : copy.next(stage: stages[current + 1], amount: left).split(left);
    return boardTile([
      Row(
        children: [
          Expanded(child: Text(copy.levels, style: _heading)),
          const SizedBox(width: 6),
          Flexible(
            child: Align(
              alignment: Alignment.centerRight,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(color: const Color(0x15d9ff58), borderRadius: BorderRadius.circular(6)),
                child: Text(
                  '${t.hodl_board.savings_calendar.stage(n: current + 1)} · ${stages[current]}',
                  style: _label.copyWith(fontSize: 11, color: _lime),
                ),
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 6),
      Text.rich(
        TextSpan(
          children: [
            TextSpan(text: parts.first),
            if (parts.length > 1) ...[
              TextSpan(text: left, style: const TextStyle(color: _lime, fontWeight: FontWeight.w700)),
              TextSpan(text: parts.last),
            ],
          ],
        ),
        style: _caption.copyWith(fontSize: 13, height: 1.5),
      ),
      _goalMilestones(g.progress),
      for (int i = stages.length - 1; i >= 0; --i)
        _goalStage(i, current, stages[i], i == 0 ? copy.beginning : '${_btc(threshold(i))} BTC · ${i * 25}%'),
      const SizedBox(height: 8),
      Text(copy.levels_note, style: _caption),
    ]);
  }

  Widget _goalMilestones(double progress) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 40, 4, 6),
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: progress),
          duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 850),
          curve: Curves.easeOutCubic,
          child: const SizedBox.square(dimension: 30, child: FittedBox(child: HodlCoconut())),
          builder:
              (_, value, character) => SizedBox(
                height: 10,
                child: LayoutBuilder(
                  builder:
                      (_, box) => Stack(
                        clipBehavior: Clip.none,
                        children: [
                          LinearProgressIndicator(
                            minHeight: 10,
                            value: value,
                            color: _lime,
                            backgroundColor: Colors.white12,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          for (int i = 1; i < 4; ++i)
                            Positioned(
                              left: box.maxWidth * i / 4 - 1,
                              child: const ColoredBox(color: _surface, child: SizedBox(width: 2, height: 10)),
                            ),
                          Positioned(left: box.maxWidth * value - 15, bottom: 7, child: character!),
                        ],
                      ),
                ),
              ),
        ),
      ),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (int i = 0; i <= 4; ++i)
            SizedBox(
              width: 32,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment:
                    i == 0
                        ? Alignment.centerLeft
                        : i == 4
                        ? Alignment.centerRight
                        : Alignment.center,
                child: Text('${i * 25}%', style: _label.copyWith(fontSize: 10, height: 1.2, color: _soft)),
              ),
            ),
        ],
      ),
      const SizedBox(height: 12),
    ],
  );

  Widget _goalStage(int i, int current, String name, String label) {
    final here = i == current, done = i < current;
    final color =
        here
            ? Colors.white
            : done
            ? const Color(0xffd9dadf)
            : const Color(0xff8f9097);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (here)
          Positioned(
            left: -8,
            right: -8,
            top: 2,
            bottom: 2,
            child: DecoratedBox(
              decoration: BoxDecoration(color: const Color(0xff272c1f), borderRadius: BorderRadius.circular(14)),
            ),
          ),
        if (i != 4)
          const Positioned(left: 11, top: 0, bottom: 20, width: 2, child: ColoredBox(color: Color(0xff35353a))),
        if (i != 0)
          const Positioned(left: 11, top: 20, bottom: 0, width: 2, child: ColoredBox(color: Color(0xff35353a))),
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: here ? 50 : 46),
          child: Row(
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color:
                      here
                          ? _lime
                          : done
                          ? const Color(0xff3a4424)
                          : const Color(0xff2e2e32),
                ),
                child:
                    done
                        ? const Icon(Icons.check_rounded, size: 13, color: _lime)
                        : text('${i + 1}', size: 11, bold: true, color: here ? _bg : _soft),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(name, style: _label.copyWith(color: color)),
                    if (here)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: _lime, borderRadius: BorderRadius.circular(20)),
                        child: text(t.hodl_board.goal_detail.here, size: 11, bold: true, color: _bg),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(label, style: _caption.copyWith(color: color), textAlign: TextAlign.right),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _goalWallets() {
    final all = vm.data.wallets;
    final defaults = hidden ? const <int, int?>{} : {for (final w in vm.data.savingsGoalShares()) w.walletId: w.target};
    return Builder(
      builder: (ctx) {
        void select(List<int> ids) {
          final position = Scrollable.of(ctx).position;
          position.jumpTo(position.minScrollExtent);
          applyWallets(ids);
        }

        return boardTile([
          Row(
            children: [
              Expanded(child: Text(t.hodl_insights.goal_by_wallet, style: _heading)),
              if (!hidden)
                HodlPress(
                  key: const ValueKey('hodl-goal-settings'),
                  onTap: () {
                    if (vm.goal == null) {
                      widget.settings();
                    } else {
                      GoalAmountScreen.open(context, vm);
                    }
                  },
                  child: SizedBox(
                    width: 40,
                    height: 36,
                    child: Icon(
                      Icons.tune_rounded,
                      color: _soft,
                      size: 18,
                      semanticLabel: t.hodl_board.detail.wallet_plans,
                    ),
                  ),
                ),
            ],
          ),
          for (final w in all) ...[
            if (w != all.first) const Divider(height: 1, thickness: 1, color: Color(0xff343437)),
            _goalWalletEntry(w, defaults[w.id], () => select([w.id])),
          ],
          if (wallets.length < all.length) ...[
            const Divider(height: 1, thickness: 1, color: Color(0xff343437)),
            HodlPress(
              key: const ValueKey('hodl-goal-all'),
              onTap: () => select([for (final w in all) w.id]),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 59),
                child: Row(
                  children: [
                    Expanded(child: Text(t.hodl_board.goal_detail.view_all, style: _label)),
                    const Icon(Icons.chevron_right, size: 16, color: _soft),
                  ],
                ),
              ),
            ),
          ],
        ]);
      },
    );
  }

  Widget _goalWalletEntry(WalletItemBase w, int? defaultTarget, VoidCallback onTap) {
    final sats = hidden ? 0 : vm.data.confirmedBalanceOf(w.id);
    final n = hidden ? null : prefs?.getInt('${_BoardState.key}target.${scopeKeyFor([w])}') ?? defaultTarget;
    final label =
        hidden
            ? '••••'
            : n == null || n <= 0
            ? '${_btc(sats)} BTC'
            : '${_btc(sats)} / ${_btc(n)} BTC';
    final progress =
        hidden
            ? '•••'
            : n == null || n <= 0
            ? t.hodl_board.phone.no_goal
            : _percentLabel(sats * 1000 ~/ n);
    return HodlPress(
      key: ValueKey('hodl-goal-wallet-${w.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Expanded(
              flex: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(w.name, style: _label, maxLines: 2, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(label, style: _caption),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(fit: BoxFit.scaleDown, child: Text(progress, style: _label.copyWith(color: _lime))),
              ),
            ),
            const SizedBox(width: 10),
            const Icon(Icons.chevron_right, size: 15, color: _soft),
          ],
        ),
      ),
    );
  }

  Widget _goalBlocks() {
    final copy = t.hodl_board.goal_detail;
    const block = 1000000;
    final format = NumberFormat('#,##0.###', LocaleSettings.currentLocale.languageCode);
    String units(int sats) => copy.units(count: format.format(sats / block));
    Widget line(String name, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(child: text(name, color: _muted)),
          const SizedBox(width: 9),
          Expanded(child: Text(value, style: _label, textAlign: TextAlign.right)),
        ],
      ),
    );
    return KeyedSubtree(
      key: const ValueKey('hodl-goal-grid'),
      child: boardTile([
        Row(
          children: [
            Expanded(child: Text(copy.blocks, style: _heading)),
            const Icon(Icons.grid_view_rounded, size: 18),
          ],
        ),
        const SizedBox(height: 8),
        if (hidden)
          Text(copy.masked, style: _caption)
        else ...[
          Text(copy.scale, style: _caption.copyWith(fontSize: 13)),
          const SizedBox(height: 10),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: (closing / block).clamp(0.0, 10.0)),
            duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 850),
            curve: Curves.easeOutCubic,
            builder:
                (_, value, _) => Row(
                  spacing: 4,
                  children: [
                    for (int i = 0; i < 10; i++)
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: (value - i).clamp(0.0, 1.0),
                            color: const Color(0xffbfe768),
                            backgroundColor: const Color(0xff393b3a),
                            minHeight: 26,
                          ),
                        ),
                      ),
                  ],
                ),
          ),
          line(closing > block * 10 ? t.hodl_board.panels.total_balance : copy.total, units(closing)),
          line(
            copy.month(month: t.home_widgets.months_short[month.month - 1]),
            '${ledger.net > 0 ? '+' : ''}${units(ledger.net)}',
          ),
        ],
      ]),
    );
  }
}
