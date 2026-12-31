part of 'hodl_board.dart';

const _historyCard = Color(0xff222225);
const _historyBlue = Color(0xff8acbff);
const _historyRule = Color(0xff343437);
const _historyRadius = Radius.circular(23);

extension _TransactionHistory on _BoardState {
  String _signed(int value, {String? unit}) => '${!hidden && value > 0 ? '+' : ''}${amount(value, unit: unit)}';

  Color _deltaColor(int value) => value < 0 ? _historyBlue : _lime;

  HodlHistory get scopedHistory => HodlHistory(ledger, allEntries, {
    for (final wallet in vm.data.wallets) wallet.id: vm.data.transactionRecordsOf(wallet.id),
  }, _names);

  Iterable<Widget> transactionHistory() sync* {
    final copy = t.hodl_board.history;
    final source = scopedHistory;
    yield scopeBar();
    yield const SizedBox(height: 12);
    yield periodButtons();
    yield Padding(
      padding: const EdgeInsets.fromLTRB(2, 20, 2, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          text('${shortDate(ledger.start)} – ${shortDate(today)} · ${copy.balance_change}', size: 13, color: _muted),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: HodlCount(
              key: ValueKey((selection, period)),
              value: ledger.net,
              builder: (n) => text(_signed(n), size: 29, bold: true, color: _deltaColor(ledger.net)),
            ),
          ),
        ],
      ),
    );
    yield _holdingsCard(source);
    yield* _historyList(source);
    yield secondaryButton(copy.export_csv, exportCsv);
    yield Padding(padding: const EdgeInsets.only(top: 12), child: text(copy.export_note, size: 12, color: _muted));
  }

  List<(String, String)> _holdingValues(HodlHistory source) {
    final copy = t.hodl_board.history;
    final metrics = t.hodl_board.metrics;
    return [
      (metrics.opening, amount(ledger.opening)),
      (copy.incoming, _signed(source.incoming)),
      (copy.outgoing, _signed(-source.outgoing)),
      if (source.hasTransfers) (metrics.transfer, _signed(source.moved)),
      (ledger.unknownFee ? metrics.known_fees : metrics.fee, _signed(-ledger.fees)),
      (metrics.net, _signed(ledger.net)),
      (metrics.ending, amount(ledger.closing)),
    ];
  }

  Widget _holdingsCard(HodlHistory source) {
    final metrics = t.hodl_board.metrics;
    final values = _holdingValues(source);
    return Container(
      decoration: BoxDecoration(color: _historyCard, borderRadius: BorderRadius.circular(23)),
      padding: const EdgeInsets.all(18),
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          text(metrics.holdings_change, size: 17, bold: true),
          const SizedBox(height: 10),
          for (final (i, (label, value)) in values.indexed) ...[
            if (i == values.length - 2) const Divider(height: 19, thickness: 1, color: _historyRule),
            row(label, value, color: !hidden && i == values.length - 2 ? _deltaColor(ledger.net) : Colors.white),
          ],
          if (ledger.unknownFee) text(t.hodl_board.detail.fee_note, size: 12, color: _muted),
        ],
      ),
    );
  }

  Iterable<Widget> _historyList(HodlHistory source, {bool compact = false}) sync* {
    final copy = t.hodl_board.history;
    final rows = ledger.rows;
    final latestSent = outgoing.firstOrNull;
    final pending = latestSent == null || flags.containsKey(id(latestSent)) ? null : id(latestSent);
    final weekday = compact ? null : DateFormat.EEEE(LocaleSettings.currentLocale.languageCode);
    // Keep the timeline inside the board's lazy list, including on a full-year selection.
    yield Container(
      key: compact ? const ValueKey('hodl-report-history') : null,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
      decoration: BoxDecoration(
        color: _historyCard,
        borderRadius: rows.isEmpty ? BorderRadius.circular(23) : const BorderRadius.vertical(top: _historyRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: text(t.hodl_board.transactions, size: 17, bold: true)),
              if (!hidden) text(copy.count(count: rows.length), size: 13, color: _muted),
            ],
          ),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: text(t.hodl_board.panels.no_activity, color: _muted),
            ),
        ],
      ),
    );
    for (final (i, e) in rows.indexed) {
      yield Builder(
        builder:
            (_) => _historyEntry(
              e,
              source,
              showDate: !compact && (i == 0 || !DateUtils.isSameDay(e.time, rows[i - 1].time)),
              compact: compact,
              inList: true,
              weekday: weekday,
              last: i == rows.length - 1,
              review: pending != null && e.kind == ActivityKind.sent && id(e) == pending,
            ),
      );
    }
  }

  Widget scopeBar() => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 38),
    child: Row(
      children: [
        Expanded(child: walletPickerButton(large: true)),
        const SizedBox(width: 8),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: HodlPress(
              key: const ValueKey('hodl-history-criteria'),
              onTap: criteria,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 3),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    children: [
                      const Icon(Icons.circle, size: 6, color: _lime),
                      const SizedBox(width: 5),
                      text(
                        '${t.hodl_board.as_of(date: shortDate(today))} · ${t.hodl_board.history.example}',
                        size: 12,
                        color: _muted,
                      ),
                      const SizedBox(width: 5),
                      const Icon(Icons.info_outline, size: 14, color: _muted),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _historyEntry(
    ActivityEntry e,
    HodlHistory source, {
    required bool showDate,
    required DateFormat? weekday,
    bool compact = false,
    bool inList = false,
    required bool last,
    required bool review,
  }) {
    final copy = t.hodl_board.history;
    final metrics = t.hodl_board.metrics;
    final movement = source.transfer(e);
    final (name, icon, color) = switch (movement != null ? ActivityKind.internalTransfer : e.kind) {
      ActivityKind.received => (metrics.receive, Icons.arrow_downward_rounded, _lime),
      ActivityKind.sent => (metrics.send, Icons.arrow_upward_rounded, _historyBlue),
      ActivityKind.internalTransfer => (metrics.transfer, Icons.swap_horiz_rounded, const Color(0xffbba9ff)),
      ActivityKind.organized => (metrics.consolidate, Icons.merge_rounded, const Color(0xffbba9ff)),
    };
    final delta = HodlLedger.delta(e);
    final wallet = movement == null ? e.walletName : '${movement.sender} → ${movement.receiver}';
    final feeOnly = e.kind == ActivityKind.internalTransfer || e.kind == ActivityKind.organized;
    return Container(
      decoration: BoxDecoration(
        color: _historyCard,
        borderRadius: last ? const BorderRadius.vertical(bottom: _historyRadius) : BorderRadius.zero,
      ),
      padding: !inList ? EdgeInsets.zero : EdgeInsets.fromLTRB(18, 0, 18, last ? 18 : 0),
      child: Stack(
        children: [
          if (!last && !compact)
            Positioned(
              left: 6,
              top: showDate ? 51 : 0,
              bottom: 0,
              child: const ColoredBox(color: Color(0xff46464b), child: SizedBox(width: 1)),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: compact ? 0 : 44,
                child:
                    showDate
                        ? Padding(
                          padding: const EdgeInsets.only(top: 14, right: 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FittedBox(fit: BoxFit.scaleDown, child: text(shortDate(e.time), size: 13, bold: true)),
                              const SizedBox(height: 3),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: text(weekday!.format(e.time), size: 11, color: _muted),
                              ),
                            ],
                          ),
                        )
                        : null,
              ),
              if (!compact) const SizedBox(width: 6),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: last ? null : const Border(bottom: BorderSide(color: _historyRule)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      HodlPress(
                        key: ValueKey(('hodl-history-entry', e.walletId, e.tx.transactionHash)),
                        onTap:
                            hidden
                                ? null
                                : review
                                ? () => openReview(e)
                                : () => _transactionSheet(e, source, name),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 63),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: .095),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(icon, color: color, size: 20),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 5,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        text(name, bold: true),
                                        if (review)
                                          text(t.hodl_board.detail.needs_check, size: 11, color: _gold, bold: true),
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      compact ? '${shortDate(e.time)} · $wallet' : wallet,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: CoconutTypography.body3_12.copyWith(color: _muted),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: text(_signed(delta), color: color, bold: true),
                                    ),
                                    if (e.paysFee) ...[
                                      const SizedBox(height: 3),
                                      text(
                                        e.isFeeUnknown
                                            ? metrics.unavailable
                                            : feeOnly
                                            ? copy.fee_only
                                            : copy.fee_included,
                                        size: 12,
                                        color: _muted,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (review && !compact) _reviewButtons(e),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _reviewButtons(ActivityEntry e) {
    final copy = t.hodl_board.history;
    Widget answer(bool mine) => Expanded(
      child: HodlPress(
        onTap: () async {
          await reviewTransfer(id(e), mine ? 'known' : 'unknown');
          if (!mine && mounted) go(_Page.health);
        },
        child: Container(
          alignment: Alignment.center,
          constraints: const BoxConstraints(minHeight: 36),
          decoration: BoxDecoration(
            color: mine ? _lime : const Color(0xff3a3a40),
            borderRadius: BorderRadius.circular(11),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(mine ? Icons.check : Icons.close, size: 15, color: mine ? _bg : Colors.white),
              const SizedBox(width: 4),
              Flexible(
                child: text(
                  mine ? t.hodl_board.detail.i_sent_it : copy.not_mine,
                  size: 12,
                  bold: true,
                  color: mine ? _bg : Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.all(10),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: const Color(0xff302921),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xff4a3a28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          text(copy.check_question, size: 12, bold: true, color: _gold),
          const SizedBox(height: 7),
          Row(children: [answer(true), const SizedBox(width: 6), answer(false)]),
        ],
      ),
    );
  }

  void _transactionSheet(ActivityEntry e, HodlHistory source, String name) {
    final copy = t.hodl_board.history;
    final metrics = t.hodl_board.metrics;
    final movement = source.transfer(e);
    final rate = price(e.time);
    final delta = HodlLedger.delta(e);
    final value =
        movement?.sats ?? (e.kind == ActivityKind.sent ? math.max(0, e.sats - math.max(0, e.tx.fee)) : e.sats);
    final date = DateFormat('yyyy-MM-dd HH:mm', 'en_US').format(e.time);
    panel<void>(
      name,
      (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          sheetNote(date),
          sheetSummary([
            if (movement == null)
              row(t.hodl_board.panels.wallet, e.walletName)
            else ...[
              row(copy.sender, movement.sender),
              row(copy.receiver, movement.receiver),
            ],
            row(
              movement == null ? copy.quantity : copy.moved,
              e.isAmountUnknown || (e.isFeeUnknown && e.kind == ActivityKind.sent && movement == null)
                  ? metrics.unavailable
                  : amount(value),
            ),
            row(metrics.fee, e.isFeeUnknown ? metrics.unavailable : amount(e.paysFee ? e.tx.fee : 0)),
            const Divider(height: 19, thickness: 1, color: _historyRule),
            row('$scope ${copy.balance_change}', _signed(delta), color: _deltaColor(delta)),
          ]),
          if (movement != null) sheetNote(copy.transfer_note, muted: false),
          row(copy.tx_price, krw(rate)),
          row(
            copy.krw_delta,
            rate == null || rate <= 0
                ? metrics.no_price
                : _signed((delta * rate / 1e8).round(), unit: metrics.krw_suffix),
          ),
          secondaryButton(t.confirm, () => Navigator.pop(ctx)),
        ],
      ),
    );
  }
}
