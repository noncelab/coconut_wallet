part of 'hodl_board.dart';

class _CCheck {
  const _CCheck(
    this.wallet,
    this.label, {
    this.title = '',
    this.note = '',
    this.button = '',
    this.onTap,
    this.backup = false,
  });
  final WalletItemBase wallet;
  final String label, title, note, button;
  final VoidCallback? onTap;
  final bool backup;
  bool get pending => onTap != null;
}

extension _CHealth on _BoardState {
  // prepare() creates a fresh ledger for each build. Share a single wallet scan
  // between the card, score and character badges within that build only.
  static final _checkCache = Expando<Map<int, List<_CCheck>>>();
  Map<int, List<_CCheck>> get _checks => _checkCache[ledger] ??= _buildChecks();
  Iterable<_CCheck> _checksFor(Iterable<WalletItemBase> scope) =>
      scope.expand((w) => _checks[w.id] ?? const <_CCheck>[]);
  int get cIssues => _checksFor(wallets).where((e) => e.pending).length;
  int get cAllIssues => _checksFor(vm.data.wallets).where((e) => e.pending).length;
  int get _checkScore => math.max(0, 100 - 7 * cAllIssues);
  String get _checkTime => DateFormat('HH:mm', 'en_US').format(vm.data.now.toLocal());

  Map<int, List<_CCheck>> _buildChecks() {
    final s = t.hodl_c;
    final provider = context.read<WalletProvider?>();
    final latest = <int, ActivityEntry>{};
    final flagged = <int, ActivityEntry>{};
    final hasFlagged = flags.containsValue('unknown');
    for (final e in outgoing) {
      if (!e.isPending) latest.putIfAbsent(e.walletId, () => e);
      if (hasFlagged && flags[id(e)] == 'unknown') {
        flagged.putIfAbsent(e.walletId, () => e);
      }
    }
    final result = <int, List<_CCheck>>{};
    for (final w in vm.data.wallets) {
      final checks = result[w.id] = <_CCheck>[];
      checks.add(
        _CCheck(
          w,
          t.hodl_board.health.backup,
          backup: true,
          title: w.hasLocalKey ? s.check_seed_backup : s.check_backup,
          note: s.check_backup_note,
          button: s.check_backup,
          onTap: verified(w) ? null : () => _checkBackup(w),
        ),
      );
      final addresses = <String, List<String>>{};
      late final transactions = {for (final tx in vm.data.transactionRecordsOf(w.id)) tx.transactionHash: tx};
      final small = <UtxoState>[];
      for (final u in vm.data.utxosOf(w.id)) {
        if (u.isPending) continue;
        if (u.to.isNotEmpty) (addresses[u.to] ??= []).add(u.utxoId);
        if (u.status != UtxoStatus.unspent ||
            u.amount <= 0 ||
            u.amount >= SuspiciousTransactionUtil.suspiciousAmountThreshold ||
            !external.contains(u.transactionHash)) {
          continue;
        }
        if (provider == null || provider.isUtxoSuspicious(u, transactions[u.transactionHash])) {
          small.add(u);
        }
      }
      final reused = addresses.values.where((a) => a.length > 1).expand((a) => a).toList()..sort();
      final reuseKey = reused.isEmpty ? null : hash('reuse:${w.descriptor}:${reused.join(',')}');
      checks.add(
        _CCheck(
          w,
          s.check_reuse,
          title: s.check_reuse,
          note: s.check_reuse_note,
          button: s.check_review,
          onTap: reuseKey == null || flags[reuseKey] == 'checked' ? null : () => _reviewAddress(w, reuseKey),
        ),
      );
      if (small.isEmpty) checks.add(_CCheck(w, s.check_small));
      for (final u in small) {
        checks.add(
          _CCheck(
            w,
            s.check_small,
            title: s.check_dust,
            note: s.check_dust_note(amount: cBtc(u.amount)),
            button: provider == null ? s.check_review : s.check_lock,
            onTap:
                provider == null
                    ? () => Navigator.pushNamed(
                      context,
                      AppRouteNames.utxoDetail,
                      arguments: UtxoDetailRouteArgs(id: w.id, utxo: u),
                    )
                    : () => _lockCheckPocket(provider, w.id, u.utxoId),
          ),
        );
      }
      final tx = flagged[w.id] ?? latest[w.id];
      if (tx != null) {
        final risk = flagged.containsKey(w.id);
        checks.add(
          _CCheck(
            w,
            t.hodl_board.health.sent,
            title: risk ? t.hodl_board.health.risk : s.check_sent,
            note:
                risk
                    ? t.hodl_board.health.risk_tip(wallet: w.name)
                    : t.hodl_board.health.review_date(date: shortDate(tx.time)),
            button: s.check_review,
            onTap: flags[id(tx)] == 'known' ? null : () => openReview(tx),
          ),
        );
      }
    }
    return result;
  }

  Future<void> _checkBackup(WalletItemBase wallet) async {
    if (!wallet.hasLocalKey) return _checkExternalBackup(wallet);
    await Navigator.pushNamed(
      context,
      AppRouteNames.walletInfo,
      arguments: WalletInfoRouteArgs(id: wallet.id, walletType: wallet.walletType, highlightMnemonicBackup: true),
    );
    if (mounted) vm.data.refresh();
  }

  Future<void> _reviewAddress(WalletItemBase wallet, String key) async {
    final choice = await cSheet<bool>(
      wallet.name,
      Builder(
        builder:
            (ctx) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                cText(t.hodl_c.check_reuse_note, 16),
                const SizedBox(height: 18),
                cButton(t.hodl_board.pockets, () => Navigator.pop(ctx, false)),
                const SizedBox(height: 10),
                cButton(t.hodl_board.detail.checked, () => Navigator.pop(ctx, true), primary: true),
              ],
            ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice) {
      if (flags[key] != 'checked') mark(key, 'checked');
    } else {
      await Navigator.pushNamed(context, AppRouteNames.utxoOverview, arguments: UtxoOverviewRouteArgs(id: wallet.id));
    }
  }

  Future<void> _lockCheckPocket(WalletProvider provider, int walletId, String utxoId) async {
    try {
      if (provider.getUtxoState(walletId, utxoId)?.status == UtxoStatus.unspent) {
        await provider.lockUtxos(walletId, [utxoId]);
      }
      if (!mounted) return;
      vm.data.refresh();
      if (provider.getUtxoState(walletId, utxoId)?.status == UtxoStatus.locked) {
        CoconutToast.showToast(context: context, text: t.hodl_c.check_locked, seconds: 2);
      }
    } catch (_) {
      if (mounted) CoconutToast.showToast(context: context, text: t.errors.storage_write_error, seconds: 2);
    }
  }

  Widget _checkHeading(String label, String count, double size) {
    final index = label.indexOf(count);
    if (index < 0) return cText(label, size, bold: true);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: label.substring(0, index)),
          TextSpan(text: count, style: TextStyle(color: c.accent)),
          TextSpan(text: label.substring(index + count.length)),
        ],
      ),
      style: cStyle(size, weight: FontWeight.w700, height: 1.35),
    );
  }

  Widget cHealthCard() {
    final s = t.hodl_c;
    if (wallets.isEmpty) return cCard(cText(t.balance_by_wallet_screen.empty_wallets, 16, color: c.sub));
    final checks = _checksFor(wallets);
    final issues = checks.where((e) => e.pending).toList();
    void open() => go(_Page.health);
    if (issues.isEmpty) {
      return KeyedSubtree(
        key: const ValueKey('c-health-clear'),
        child: cCard(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Row(
              children: [
                IgnorePointer(child: ExcludeSemantics(child: cCoconut(44))),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      cText(s.check_clear, 16, bold: true),
                      cText('${s.check_items(count: checks.length)} · $_checkTime', 13, color: c.sub),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 18, color: c.sub),
              ],
            ),
          ),
          onTap: open,
          padding: 0,
        ),
      );
    }
    final single = wallets.length == 1;
    final done = wallets.length - issues.map((e) => e.wallet.id).toSet().length;
    final n = s.check_count(count: issues.length);
    final score = _checkScore;
    return cCard(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KeyedSubtree(key: const ValueKey('c-health-header'), child: cTitle(s.check_title, onTap: open)),
          const SizedBox(height: 8),
          if (single)
            _checkHeading(s.check_single(count: n), n, 22)
          else if (cScoreFirst)
            Row(
              children: [
                Flexible(flex: 5, child: _checkGauge(detail: false)),
                const SizedBox(width: 18),
                Expanded(
                  flex: 6,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      cText(score >= 85 ? s.check_good : s.check_focus, 18, bold: true),
                      const SizedBox(height: 4),
                      cText(s.check_headline(count: n), 14, color: c.sub),
                    ],
                  ),
                ),
              ],
            )
          else
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.check_pending, style: cStyle(24, weight: FontWeight.w700, height: 1.35)),
                      _checkHeading(s.check_count_note(count: n), n, 24),
                      const SizedBox(height: 4),
                      cText(s.check_summary(total: wallets.length, done: done), 14, color: c.sub),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                cCoconut(84, alert: cAllIssues > 0),
              ],
            ),
          const SizedBox(height: 14),
          Divider(height: 1, thickness: 1, color: c.line),
          for (final (index, issue) in issues.indexed)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 68),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        cText(issue.title, 16, bold: true),
                        cText(issue.wallet.name, 13, color: c.sub, lines: 1),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    key: ValueKey('c-health-issue-$index'),
                    constraints: const BoxConstraints(maxWidth: 122),
                    child: cButton(issue.backup ? s.check_confirm : s.check_review, open, compact: true),
                  ),
                ],
              ),
            ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              cText(s.check_time(time: _checkTime), 13, color: c.sub),
              if (!single && !cScoreFirst) cText(s.check_score(value: score), 13, color: c.sub),
            ],
          ),
        ],
      ),
    );
  }

  Widget _checkGauge({required bool detail}) {
    final score = _checkScore;
    final width = detail ? 270.0 : 136.0;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(
        width: width,
        height: detail ? 172 : 84,
        child: Stack(
          alignment: Alignment.topCenter,
          children: [
            cGrow(
              (progress) => CustomPaint(
                size: Size(width, width * 134 / 240),
                painter: _CCheckArc(score * progress / 100, c.line, c.accent, detail ? 16 : 20),
              ),
              key: ValueKey(score),
            ),
            if (detail)
              Positioned(top: 42, child: cCoconut(120, alert: cAllIssues > 0))
            else
              Positioned(
                bottom: 0,
                child: SizedBox(
                  width: 102,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '$score',
                            style: cStyle(34, number: true, weight: FontWeight.w700, height: 1.15),
                          ),
                          TextSpan(text: t.hodl_c.check_points, style: cStyle(15, color: c.sub)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget cHealthDetail() {
    final s = t.hodl_c;
    final all = vm.data.wallets;
    if (all.isEmpty) return cCard(cText(t.balance_by_wallet_screen.empty_wallets, 16, color: c.sub));
    final issues = _checksFor(all).where((e) => e.pending).toList();
    final appLocked = locked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        _checkGauge(detail: true),
        Text(
          issues.isEmpty ? s.check_complete : s.check_headline(count: s.check_count(count: issues.length)),
          textAlign: TextAlign.center,
          style: cStyle(24, height: 1.35, weight: FontWeight.w700),
        ),
        cText('${s.check_score(value: _checkScore)} · $_checkTime', 14, color: c.sub, align: TextAlign.center),
        const SizedBox(height: 20),
        if (issues.isNotEmpty) ...[
          cCard(
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  cTitle(s.check_todo),
                  for (final (i, issue) in issues.indexed) ...[
                    if (i > 0) Divider(height: 1, thickness: 1, color: c.line),
                    const SizedBox(height: 14),
                    cText(issue.title, 17, bold: true),
                    const SizedBox(height: 2),
                    cText('${issue.wallet.name} · ${issue.note}', 14, color: c.sub),
                    const SizedBox(height: 12),
                    KeyedSubtree(key: ValueKey('c-health-action-$i'), child: cButton(issue.button, issue.onTap)),
                    const SizedBox(height: 14),
                  ],
                ],
              ),
            ),
            padding: 0,
          ),
          const SizedBox(height: 12),
        ],
        cCard(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [cTitle(s.check_by_wallet), for (final w in all) _checkWallet(w, _checks[w.id]!)],
          ),
        ),
        const SizedBox(height: 12),
        _checkSelfCard(),
        const SizedBox(height: 12),
        cCard(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              cTitle(s.check_strengthen),
              const SizedBox(height: 6),
              cText(s.check_protect, 14, color: c.sub),
              const SizedBox(height: 14),
              cButton(
                appLocked
                    ? '${t.hodl_board.detail.app_lock} · ${t.hodl_board.detail.enabled}'
                    : t.hodl_board.health.review_lock,
                () => AppSettingsScreen.open(context, AppSettingsTarget.pin),
              ),
            ],
          ),
        ),
        HodlPress(
          key: const ValueKey('c-health-log'),
          onTap: () => go(_Page.checkLog),
          child: Container(
            alignment: Alignment.center,
            constraints: const BoxConstraints(minHeight: 44),
            child: Text(
              t.hodl_board.health.log,
              style: cStyle(14, color: c.sub).copyWith(decoration: TextDecoration.underline),
            ),
          ),
        ),
        cText(s.check_score_note, 13, color: c.sub, align: TextAlign.center),
      ],
    );
  }

  Widget _checkWallet(WalletItemBase w, List<_CCheck> checks) {
    final done = checks.where((e) => !e.pending).length;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: cText(w.name, 16, bold: true)),
              const SizedBox(width: 8),
              cText(
                '$done/${checks.length}',
                16,
                bold: true,
                number: true,
                color: done == checks.length ? c.sub : c.accent,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final item in checks)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: item.pending ? c.accent : c.bg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: cText(
                    item.pending ? '${t.hodl_c.check_required} · ${item.label}' : '✓ ${item.label}',
                    13,
                    bold: true,
                    color: item.pending ? c.card : c.ink,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _checkSelfCard() {
    final s = t.hodl_c;
    final labels = [s.check_passphrase, s.check_written, s.check_offline, s.check_family];
    final count = cSelfChecks.length;
    return cCard(
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            cTitle(s.check_self),
            const SizedBox(height: 4),
            cText(s.check_self_note, 14, color: c.sub),
            const SizedBox(height: 8),
            for (final (i, label) in labels.indexed)
              _checkBox(
                'c-health-self-$i',
                label,
                cSelfChecks.contains(i),
                () => cUpdate(() {
                  if (!cSelfChecks.remove(i)) cSelfChecks.add(i);
                }),
              ),
            if (count > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 10),
                child: cText(
                  count == labels.length ? s.check_done : s.check_progress(count: count),
                  15,
                  bold: true,
                  color: c.accent,
                ),
              ),
          ],
        ),
      ),
      padding: 0,
    );
  }

  Future<void> _checkExternalBackup(WalletItemBase wallet) async {
    final copy = t.hodl_board;
    final multi = wallet.walletType == WalletType.multiSignature;
    final fields = {
      hash(wallet.descriptor): multi ? copy.detail.signing_key : copy.detail.backup_check,
      if (multi) hash('config:${wallet.descriptor}'): copy.detail.config,
    };
    final checked = {
      for (final key in fields.keys)
        if (flags[key] == 'checked') key,
    };
    final save = await cSheet<bool>(
      wallet.name,
      StatefulBuilder(
        builder: (ctx, update) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              cText(walletType(wallet), 14, color: c.sub),
              const SizedBox(height: 8),
              cText(copy.detail.backup_note, 16),
              const SizedBox(height: 12),
              for (final (index, field) in fields.entries.indexed)
                _checkBox(
                  'c-health-backup-$index',
                  field.value,
                  checked.contains(field.key),
                  () => update(() {
                    if (!checked.remove(field.key)) checked.add(field.key);
                  }),
                ),
              const SizedBox(height: 12),
              cText(copy.health.notice, 14, color: c.sub),
              const SizedBox(height: 16),
              KeyedSubtree(
                key: const ValueKey('c-health-backup-save'),
                child: cButton(copy.save, () => Navigator.pop(ctx, true), primary: true),
              ),
              const SizedBox(height: 8),
              cButton(copy.panels.close, () => Navigator.pop(ctx)),
            ],
          );
        },
      ),
    );
    if (!mounted || save != true) return;
    for (final key in fields.keys) {
      if ((flags[key] == 'checked') != checked.contains(key)) mark(key, 'checked');
    }
  }

  Widget _checkBox(String key, String label, bool checked, VoidCallback onTap) => Semantics(
    checked: checked,
    child: HodlPress(
      key: ValueKey(key),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 54),
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(color: checked ? c.accent : c.line, borderRadius: BorderRadius.circular(9)),
              child: checked ? Icon(Icons.check_rounded, size: 18, color: c.card) : null,
            ),
            const SizedBox(width: 12),
            Expanded(child: cText(label, 16)),
          ],
        ),
      ),
    ),
  );

  Widget cCheckLog() {
    final copy = t.hodl_board;
    final backups = vm.data.wallets.where(verified).toList();
    final reviewed = <ActivityEntry>[];
    final unreviewed = <ActivityEntry>[];
    final hasReviews = flags.containsValue('known') || flags.containsValue('unknown');
    for (final e in outgoing) {
      final status = hasReviews ? flags[id(e)] : null;
      (status == 'known' || status == 'unknown' ? reviewed : unreviewed).add(e);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        cText(copy.health.log_note, 15, color: c.sub),
        const SizedBox(height: 12),
        if (backups.isEmpty && reviewed.isEmpty) cCard(cText(copy.health.no_log, 16, color: c.sub)),
        if (backups.isNotEmpty) ...[
          cCard(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                cTitle(copy.health.backup),
                for (final wallet in backups)
                  _checkLogRow(
                    'c-health-backup-log-${wallet.id}',
                    wallet.name,
                    wallet.hasLocalKey ? copy.detail.backup_verified : copy.detail.manually_checked,
                    () => _checkBackup(wallet),
                  ),
              ],
            ),
          ),
          if (reviewed.isNotEmpty) const SizedBox(height: 12),
        ],
        if (reviewed.isNotEmpty) _checkTransactions(reviewed, checked: true),
        const SizedBox(height: 12),
        cText(copy.health.notice, 14, color: c.sub),
        if (unreviewed.isNotEmpty) ...[const SizedBox(height: 12), _checkTransactions(unreviewed, checked: false)],
      ],
    );
  }

  Widget _checkLogRow(String key, String title, String sub, VoidCallback open, {String? status}) => HodlPress(
    key: ValueKey(key),
    onTap: open,
    child: Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                cText(title, 16, bold: true, lines: 2),
                cText(sub, 14, color: c.sub),
                if (status != null) cText(status, 14, bold: true, color: c.accent),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(Icons.chevron_right_rounded, size: 20, color: c.sub),
        ],
      ),
    ),
  );

  Widget _checkTransactions(List<ActivityEntry> entries, {required bool checked}) {
    final copy = t.hodl_board;
    final key = checked ? 'c-health-reviewed' : 'c-health-unreviewed';
    return StatefulBuilder(
      builder: (ctx, update) {
        final bucket = PageStorage.of(ctx);
        final limit = bucket.readState(ctx, identifier: key) as int? ?? 25;
        return cCard(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              cTitle(checked ? copy.detail.sent_history : copy.detail.review_sent),
              for (final (index, e) in entries.take(limit).indexed) ...[
                if (index > 0) Divider(height: 1, color: c.line),
                _checkLogRow(
                  '$key-$index',
                  e.walletName,
                  '${shortDate(e.time)} · ${cBtc(-e.sats)}',
                  () => openReview(e),
                  status: checked ? (flags[id(e)] == 'known' ? copy.detail.checked : copy.metrics.unknown) : null,
                ),
              ],
              if (entries.length > limit)
                cButton(t.view_more, () => update(() => bucket.writeState(ctx, limit + 25, identifier: key))),
            ],
          ),
        );
      },
    );
  }

  Widget cReview() {
    final copy = t.hodl_board;
    final tx = outgoing.where((e) => id(e) == reviewKey).firstOrNull;
    if (tx == null) return cCard(cText(copy.detail.no_sent, 16, color: c.sub));
    final key = id(tx);
    final status = flags[key];
    final date = DateFormat(copy.metrics.full_date_pattern, 'en_US').format(tx.time);
    Future<void> classify(String next) async {
      await reviewTransfer(key, next);
      if (mounted && page == _Page.review && reviewKey == key && flags[key] == next) back();
    }

    Widget field(String label, String value) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 12,
        children: [cText(label, 15, color: c.sub), cText(value, 15, bold: true)],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        cText('${tx.walletName} · $date', 14, color: c.sub),
        const SizedBox(height: 8),
        cText(copy.history.check_question, 24, bold: true),
        const SizedBox(height: 16),
        cCard(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                children: [
                  cText(copy.detail.sent_amount, 16, bold: true),
                  cText(
                    switch (status) {
                      'known' => copy.detail.checked,
                      'unknown' => copy.metrics.unknown,
                      _ => copy.detail.needs_check,
                    },
                    15,
                    color: c.accent,
                    bold: true,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (tx.isFeeUnknown)
                cText(copy.metrics.unavailable, 22, bold: true)
              else
                FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: cText(cBtc(math.max(0, tx.sats - tx.tx.fee)), 26, bold: true, number: true),
                ),
              field(copy.metrics.fee, tx.isFeeUnknown ? copy.metrics.unavailable : cBtc(tx.tx.fee)),
              field(copy.history.balance_change, cBtc(HodlLedger.delta(tx))),
              const SizedBox(height: 14),
              Divider(height: 1, color: c.line),
              _checkLogRow(
                'c-health-transaction',
                copy.metrics.tx,
                tx.isPending ? copy.metrics.pending : copy.panels.confirmed,
                () => Navigator.pushNamed(
                  context,
                  AppRouteNames.transactionDetail,
                  arguments: TransactionDetailRouteArgs(id: tx.walletId, txHash: tx.tx.transactionHash),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        cText(copy.detail.flag_note, 14, color: c.sub),
        const SizedBox(height: 20),
        if (status != 'known') ...[
          KeyedSubtree(
            key: const ValueKey('c-health-known'),
            child: cButton(copy.detail.i_sent_it, () => classify('known'), primary: true),
          ),
          const SizedBox(height: 8),
        ],
        if (status != 'unknown') ...[
          KeyedSubtree(
            key: const ValueKey('c-health-unknown'),
            child: cButton(copy.history.not_mine, () => classify('unknown')),
          ),
          const SizedBox(height: 8),
        ],
        HodlPress(
          onTap: back,
          child: Container(
            alignment: Alignment.center,
            constraints: const BoxConstraints(minHeight: 44),
            child: cText(copy.panels.later, 15, bold: true, color: c.sub),
          ),
        ),
      ],
    );
  }
}

class _CCheckArc extends CustomPainter {
  const _CCheckArc(this.progress, this.track, this.fill, this.stroke);
  final double progress, stroke;
  final Color track, fill;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 240);
    final pen =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = stroke;
    const bounds = Rect.fromLTWH(22, 22, 196, 196);
    canvas.drawArc(bounds, math.pi, math.pi, false, pen..color = track);
    if (progress > 0) canvas.drawArc(bounds, math.pi, math.pi * progress, false, pen..color = fill);
  }

  @override
  bool shouldRepaint(_CCheckArc old) =>
      progress != old.progress || stroke != old.stroke || fill != old.fill || track != old.track;
}
