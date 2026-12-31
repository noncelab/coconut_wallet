part of 'hodl_board.dart';

// 앱 홈에 저장된 배치와 별개로 동작하는 전체 지갑 요약. 지갑 행을 누르면 해당 지갑의 보드를 연다.
extension _WidgetHome on _BoardState {
  static const _walletColors = [_lime, Color(0xffac9bff), Color(0xff65cdff), Color(0xffffaf86)];

  Iterable<Widget> widgetHome() sync* {
    final all = vm.data.wallets;
    final balances = [for (final wallet in all) vm.data.confirmedBalanceOf(wallet.id)];
    final total = balances.fold<int>(0, (sum, value) => sum + value);
    final end = DateTime(today.year, today.month, today.day + 1);
    final current = HodlLedger(allEntries, month, end, total);

    yield Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          text('COCONUT WALLET', color: _muted, bold: true, size: 11),
          const SizedBox(height: 4),
          text(
            t.hodl_board.panels.my_wallet(name: nickname.isEmpty ? t.hodl_board.coconut : nickname),
            size: 24,
            bold: true,
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: HodlPress(
                  onTap: openBoard,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            t.feature_registry.hodl_insights,
                            style: CoconutTypography.body3_12_Bold.copyWith(
                              color: _muted,
                              decoration: TextDecoration.underline,
                            ),
                          ),
                        ),
                        const Icon(Icons.chevron_right, color: _muted, size: 16),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(child: editButton(label: t.hodl_board.panels.edit_widget)),
            ],
          ),
        ],
      ),
    );
    switch (homeWidget) {
      case 1:
        yield _monthPreview(current);
      case 2:
        yield distributionPocketCard(all);
      case 3:
        yield health();
      default:
        yield card([
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    text(t.hodl_board.panels.total_balance, size: 13, color: _muted),
                    const SizedBox(height: 4),
                    count(total, size: 24),
                    const SizedBox(height: 4),
                    FittedBox(
                      child: text(
                        t.hodl_board.panels.month_delta(amount: _signed(current.net)),
                        color: current.net < 0 ? _walletColors[2] : _lime,
                        bold: true,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const SizedBox.square(dimension: 80, child: FittedBox(child: HodlCoconut())),
            ],
          ),
        ], tap: openBoard);
    }
    yield homeWidget == 3 ? _calendarGoal() : health();

    // 전체 합계에서는 내부 이동이 상쇄되지만 지갑별 증감에는 각 지갑에서 기록한 부호를 반영한다.
    yield card([
      Row(
        children: [
          Expanded(child: text(t.hodl_board.panels.balances, size: 16, bold: true)),
          const SizedBox(width: 8),
          Flexible(child: text(t.hodl_board.panels.monthly_change, size: 12, color: _muted)),
        ],
      ),
      const SizedBox(height: 16),
      _allocationStrip(balances, total),
      const SizedBox(height: 8),
      for (final (i, wallet) in all.indexed) ...[
        if (i > 0) const Divider(height: 1, color: Colors.white10),
        _walletRow(wallet, balances[i], total, end),
      ],
    ]);
    yield HodlPress(
      onTap: openBoard,
      child: IgnorePointer(
        child: CoconutButton(
          text: t.hodl_board.panels.open_board,
          onPressed: openBoard,
          height: 52,
          borderRadius: 16,
          backgroundColor: _lime,
          foregroundColor: _bg,
          textStyle: CoconutTypography.body2_14_Bold,
        ),
      ),
    );
  }

  Widget _allocationStrip(List<int> balances, int total) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: ColoredBox(
      color: Colors.white10,
      child: SizedBox(
        height: 10,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.0, end: 1.0),
          duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 900),
          curve: Curves.easeOutCubic,
          builder:
              (_, progress, child) =>
                  FractionallySizedBox(widthFactor: progress, alignment: Alignment.centerLeft, child: child),
          child: Row(
            children: [
              for (final (i, value) in balances.indexed)
                if (value > 0 && total > 0)
                  Expanded(
                    flex: math.max(1, (10000 * value / total).round()),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: _walletColors[i % _walletColors.length],
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _walletRow(WalletItemBase wallet, int balance, int total, DateTime end) {
    int net = 0;
    for (final tx in vm.data.transactionRecordsOf(wallet.id)) {
      if (tx.blockHeight > 0 && !tx.timestamp.isBefore(month) && tx.timestamp.isBefore(end)) net += tx.amount;
    }
    return HodlPress(
      onTap: () => openWallet(wallet),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            walletIcon(wallet, size: 34),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    wallet.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: CoconutTypography.body2_14_Bold.copyWith(color: Colors.white),
                  ),
                  const SizedBox(height: 4),
                  text('${total > 0 ? (balance * 100 / total).round() : 0}%', size: 12, color: _muted),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  FittedBox(child: text(amount(balance), bold: true)),
                  const SizedBox(height: 4),
                  FittedBox(child: text(_signed(net), size: 12, color: _muted)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right, size: 16, color: _muted),
          ],
        ),
      ),
    );
  }

  ({int saved, Widget grid}) _savingsCalendar(HodlLedger current) {
    final colors = <int, Color>{};
    int saved = 0;
    for (final e in current.rows) {
      if (e.kind == ActivityKind.received && flags[id(e)] == 'saved') {
        ++saved;
        colors[e.time.day] = _lime;
      } else {
        colors.putIfAbsent(
          e.time.day,
          () => switch (e.kind) {
            ActivityKind.received => _walletColors[2],
            ActivityKind.sent => _walletColors[3],
            _ => _walletColors[1],
          },
        );
      }
    }
    final leading = (month.weekday - MaterialLocalizations.of(context).firstDayOfWeekIndex) % 7;
    final daysInMonth = DateUtils.getDaysInMonth(month.year, month.month);
    return (
      saved: saved,
      grid: SizedBox(
        width: 105,
        child: Wrap(
          children: [
            for (int d = 1 - leading; d <= daysInMonth; d++)
              Container(
                width: 11,
                height: 11,
                margin: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: d < 1 ? Colors.transparent : colors[d] ?? Colors.white12,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _monthPreview(HodlLedger current) {
    final (:saved, :grid) = _savingsCalendar(current);
    return card([
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                text(
                  t.hodl_board.panels.calendar(month: t.home_widgets.months_short[month.month - 1]),
                  size: 16,
                  bold: true,
                ),
                const SizedBox(height: 8),
                _panelCount(saved, (v) => t.hodl_board.panels.marked(count: v), size: 20),
                text(t.hodl_board.panels.out_of(count: current.count), size: 12, color: _muted),
              ],
            ),
          ),
          const SizedBox(width: 8),
          grid,
          const SizedBox(width: 8),
          const Icon(Icons.chevron_right, size: 16, color: _muted),
        ],
      ),
    ], tap: () => go(_Page.calendar));
  }
}
