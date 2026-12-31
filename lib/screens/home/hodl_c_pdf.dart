part of 'hodl_board.dart';

extension _CPdf on _BoardState {
  Future<void> cPrintMonth() => _printReport(() {
    final b = t.hodl_c, labels = t.hodl_board, metrics = labels.metrics;
    final source = scopedHistory;
    final change = source.incoming - cPreviousIncoming;
    final last = offset == 0 ? today : DateTime(month.year, month.month + 1, 0);
    final cutoff = DateTime(last.year, last.month, last.day + 1);
    final date = DateFormat(metrics.full_date_pattern, 'en_US');
    final range = '${date.format(month)} – ${date.format(last)}';
    final selected =
        wallets.length == vm.data.wallets.length ? metrics.all_wallets : metrics.wallet_count(count: wallets.length);
    final goal = target?.target;
    final progress = goal == null ? labels.phone.no_goal : '${(ledger.closing * 100 ~/ goal).clamp(0, 100)}%';
    final amounts = fmt;
    String signed(int n) =>
        '${n > 0
            ? "+"
            : n < 0
            ? "−"
            : ""}${amounts.format(n.abs())}';
    final aliases = {for (final (i, w) in wallets.indexed) w.id: '${labels.panels.wallet} ${i + 1}'};

    String rowLabel(ActivityEntry e) {
      final kind = source.transfer(e) == null ? hodlActivityLabel(e.kind) : metrics.transfer;
      final title = '${aliases[e.walletId]} $kind';
      if (!e.paysFee) return title;
      final fee =
          e.isFeeUnknown ? '${metrics.fee} ${metrics.unavailable}' : b.print_fee(amount: amounts.format(e.tx.fee));
      return '$title, $fee';
    }

    String method(WalletItemBase wallet) {
      final policy = wallet.multisigConfig;
      return policy == null
          ? walletType(wallet)
          : '${b.methods.first} ${policy.requiredSignature}/${policy.totalSigner}';
    }

    // Use each wallet's own records: a transfer shown as one row in the
    // combined ledger changes both per-wallet balances independently.
    int closingOf(WalletItemBase wallet) {
      final balance = vm.data.confirmedBalanceOf(wallet.id);
      if (offset == 0) return balance;
      final later = ActivityDetailMath.entries(
        wallets: [(id: wallet.id, name: wallet.name)],
        records: {wallet.id: vm.data.transactionRecordsOf(wallet.id)},
        start: cutoff,
        end: vm.data.now,
      );
      return later.where((e) => !e.isPending).fold<int>(balance, (n, e) => n - HodlLedger.delta(e));
    }

    return hodlCReportPdf(
      scope: '${b.print_brand} · $selected · $range',
      title: change == 0 ? labels.panels.report_month(month: cMonthName) : b.comparison(month: cMonthName),
      comparison: cComparison(change),
      highlight: change == 0 ? '' : cBtc(change.abs()),
      stats: [
        (offset == 0 ? b.print_balance : metrics.ending, cBtc(ledger.closing)),
        (b.print_receive, cBtc(source.incoming)),
        (b.print_send, cBtc(source.outgoing)),
        (b.print_goal, progress),
      ],
      balanceTitle: b.print_flow,
      balances: [
        (b.print_opening(month: cMonthName), '${amounts.format(ledger.opening)} sats'),
        (b.print_receive, '${signed(source.incoming)} sats'),
        (ledger.unknownFee ? metrics.sent_some_fees : b.print_send, '${signed(-source.outgoing)} sats'),
        if (source.moved != 0) (metrics.transfer, '${signed(source.moved)} sats'),
        (ledger.unknownFee ? metrics.known_fees : metrics.fee, '${signed(-ledger.fees)} sats'),
        (b.print_end(date: shortDate(last)), '${amounts.format(ledger.closing)} sats'),
      ],
      walletsTitle: t.home_widgets.balance_by_wallet,
      wallets: [for (final w in wallets) (aliases[w.id]!, method(w), cBtc(closingOf(w)))],
      transactionsTitle: b.print_tx(count: amounts.format(ledger.rows.length)),
      unit: b.print_unit,
      transactions: [for (final e in ledger.rows) (shortDate(e.time), rowLabel(e), signed(HodlLedger.delta(e)))],
      footer: [b.print_note, if (ledger.unknownFee) labels.detail.fee_note].join(' '),
    );
  });
}
