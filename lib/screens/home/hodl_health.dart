part of 'hodl_board.dart';

const _amber = Color(0xffffcb77), _ok = Color(0xffc9fc72), _warning = Color(0xffff9286);
const _surface = Color(0xff222225);

extension _Health on _BoardState {
  Iterable<Widget> healthScreen() sync* {
    final copy = t.hodl_board.health;
    final metrics = t.hodl_board.metrics;
    final detail = t.hodl_board.detail;
    final (:ok, :flagged, :reviewed, :done, :total) = healthStatus;
    final all = vm.data.wallets;
    final missing = all.where((wallet) => !verified(wallet)).toList();
    final unknown = outgoing.where((e) => flags[id(e)] == 'unknown').toList();
    final check = unknown.firstOrNull ?? outgoing.firstOrNull;
    final risk = flagged > 0;
    final pending = check != null && !reviewed;
    final complete = done == total;
    final accent =
        risk
            ? _warning
            : complete
            ? _ok
            : _amber;
    final title =
        risk
            ? copy.risk
            : complete
            ? metrics.checked
            : metrics.to_review(count: total - done);
    final appLocked = locked;
    void openLock() => AppSettingsScreen.open(context, AppSettingsTarget.pin);
    void backups() => go(_Page.backups);
    final (tip, label, action) = switch (check) {
      final tx? when risk => (copy.risk_tip(wallet: tx.walletName), copy.review_risk, () => openReview(tx)),
      final tx? when pending => (copy.review_date(date: shortDate(tx.time)), copy.review, () => openReview(tx)),
      _ when missing.isNotEmpty => (copy.backup_tip(count: missing.length), copy.review_backup, backups),
      _ when !appLocked => (copy.lock_tip, copy.review_lock, openLock),
      _ => (copy.done_tip, copy.return_board, returnToBoard),
    };
    final now = DateFormat('${metrics.short_date_pattern} HH:mm', 'en_US').format(vm.data.now.toLocal());
    yield Container(
      padding: const EdgeInsets.all(19),
      decoration: BoxDecoration(
        border: Border.all(
          color:
              risk
                  ? const Color(0xff573337)
                  : complete
                  ? const Color(0xff374632)
                  : const Color(0xff493929),
        ),
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            risk
                ? const Color(0xff322426)
                : complete
                ? const Color(0xff222920)
                : const Color(0xff302922),
            const Color(0xff202024),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: risk ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          if (risk) const Icon(Icons.warning_amber_rounded, color: _warning, size: 54),
          text(copy.scope, color: accent, size: 12, bold: true),
          const SizedBox(height: 10),
          if (!risk) _gauge(done, total, accent),
          const SizedBox(height: 12),
          text(title, size: 24, bold: true),
          const SizedBox(height: 15),
          Text(
            tip,
            textAlign: risk ? TextAlign.start : TextAlign.center,
            style: CoconutTypography.body2_14.copyWith(color: const Color(0xffc6c6cc), fontSize: 13, height: 1.65),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: text(
              '${risk ? metrics.completed(total: total, done: done) : copy.score_note} · $now',
              size: 12,
              color: _muted,
            ),
          ),
          const SizedBox(height: 16),
          HodlPress(
            key: const ValueKey('hodl-health-action'),
            onTap: action,
            child: Container(
              constraints: const BoxConstraints(minHeight: 45),
              alignment: Alignment.center,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(13)),
              child: text(label, bold: true, color: _bg),
            ),
          ),
        ],
      ),
    );
    yield Padding(
      padding: const EdgeInsets.fromLTRB(3, 12, 3, 10),
      child: Row(
        children: [
          Expanded(child: text(copy.items, bold: true, size: 16)),
          Flexible(child: Align(alignment: Alignment.centerRight, child: underlined(copy.criteria, _healthCriteria))),
        ],
      ),
    );
    yield _healthLink(
      copy.sent,
      check == null ? detail.no_sent : '${check.walletName} · ${copy.withdrawal(date: shortDate(check.time))}',
      risk ? Icons.warning_amber_rounded : Icons.manage_search,
      check == null ? () => go(_Page.checkLog) : () => openReview(check),
      badge:
          risk
              ? metrics.unknown
              : pending
              ? copy.one_pending
              : check == null
              ? copy.clear
              : detail.checked,
      color:
          risk
              ? _warning
              : pending
              ? _amber
              : _ok,
    );
    yield _healthLink(
      copy.backup,
      missing.length == 1
          ? '${missing.first.name} · ${copy.missing}'
          : missing.isEmpty
          ? '${metrics.all_count(count: ok)} · ${copy.recorded}'
          : copy.check_each,
      Icons.backup_table_outlined,
      backups,
      badge: missing.isEmpty ? copy.recorded : copy.pending(count: missing.length),
      color: missing.isEmpty ? _ok : _amber,
    );
    yield _healthLink(
      detail.app_lock,
      copy.common,
      Icons.lock_outline,
      openLock,
      badge: appLocked ? detail.enabled : detail.disabled,
      color: appLocked ? _ok : _amber,
    );
    yield const SizedBox(height: 5);
    yield _healthLink(copy.log, copy.log_note, Icons.schedule_outlined, () => go(_Page.checkLog));
    yield Padding(padding: const EdgeInsets.fromLTRB(3, 0, 3, 17), child: text(copy.notice, size: 12, color: _muted));
    final checks = {...unknown, if (outgoing.isNotEmpty) outgoing.first};
    final affected = {
      for (final w in missing) w.id,
      for (final e in checks)
        if (flags[id(e)] != 'known') e.walletId,
    };
    final ordered = [...all.where((w) => affected.contains(w.id)), ...all.where((w) => !affected.contains(w.id))];
    yield boardTile([
      text(copy.by_wallet, size: 17, bold: true),
      const SizedBox(height: 3),
      text(copy.summary(total: all.length, count: affected.length), size: 13, color: _muted),
      for (final (i, w) in ordered.indexed) ...[
        if (i > 0) const Divider(height: 1, color: _historyRule),
        _walletCheck(w, checks.where((e) => e.walletId == w.id).toList(), all.indexOf(w)),
      ],
    ]);
    yield _healthLink(
      t.hodl_board.self_check,
      copy.self_note,
      Icons.manage_search,
      selfCheck,
      color: const Color(0xff8adfff),
    );
  }

  Widget _gauge(int done, int total, Color accent) => SizedBox(
    width: 176,
    height: 88,
    child: Stack(
      alignment: Alignment.bottomCenter,
      children: [
        Positioned.fill(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: done.toDouble()),
            duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 850),
            curve: Curves.easeOutCubic,
            builder: (_, progress, _) => CustomPaint(painter: _CheckGauge(progress, total, accent)),
          ),
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                HodlCount(value: done, builder: (value) => text('$value', size: 34, bold: true, color: accent)),
                text('/$total', size: 17, bold: true),
              ],
            ),
            text(t.hodl_board.metrics.checked, size: 12, color: _muted),
          ],
        ),
      ],
    ),
  );

  Widget _healthLink(
    String label,
    String description,
    IconData icon,
    VoidCallback onTap, {
    String? badge,
    Color color = const Color(0xffafbcec),
    bool plus = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: HodlPress(
      onTap: onTap,
      child: Container(
        constraints: BoxConstraints(minHeight: badge == null ? 74 : 78),
        decoration: BoxDecoration(color: _surface, borderRadius: BorderRadius.circular(20)),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
        child: Row(
          children: [
            Container(
              width: badge == null ? 40 : 36,
              height: badge == null ? 40 : 36,
              decoration: BoxDecoration(color: color.withValues(alpha: .1), borderRadius: BorderRadius.circular(12)),
              child: Icon(color == _ok ? Icons.check : icon, size: 20, color: color),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [text(label, size: 15, bold: true), if (plus) plusTag()],
                  ),
                  const SizedBox(height: 4),
                  text(description, size: 12, color: _muted),
                ],
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .27),
                child: text(badge, size: 12, color: color, bold: true),
              ),
            ],
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right, size: 16, color: _muted),
          ],
        ),
      ),
    ),
  );

  Widget _walletCheck(WalletItemBase w, List<ActivityEntry> checks, int index) {
    final total = 1 + checks.length;
    final done = (verified(w) ? 1 : 0) + checks.where((e) => flags[id(e)] == 'known').length;
    final ready = done == total;
    return HodlPress(
      onTap: () => _walletCheckSheet(w, checks),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 59),
        child: Row(
          children: [
            Icon(Icons.circle, size: 9, color: _WidgetHome._walletColors[index % _WidgetHome._walletColors.length]),
            const SizedBox(width: 12),
            Expanded(child: text(w.name, bold: true)),
            const SizedBox(width: 8),
            Flexible(
              child: text(
                ready ? t.hodl_board.health.clear : t.hodl_board.detail.needs_check,
                size: 13,
                color: ready ? _muted : _amber,
              ),
            ),
            const SizedBox(width: 12),
            SizedBox.square(
              dimension: 34,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: CircularProgressIndicator(
                      value: done / total,
                      strokeWidth: 3.5,
                      backgroundColor: Colors.white12,
                      color: ready ? _ok : _amber,
                    ),
                  ),
                  text('$done/$total', size: 11, bold: true),
                ],
              ),
            ),
            const SizedBox(width: 10),
            const Icon(Icons.chevron_right, size: 16, color: _muted),
          ],
        ),
      ),
    );
  }

  void _healthCriteria() {
    final copy = t.hodl_board.health;
    final rules = [
      (copy.sent, copy.sent_rule),
      (copy.backup, copy.backup_rule),
      (t.hodl_board.detail.app_lock, copy.lock_rule),
    ];
    panel<void>(
      copy.criteria,
      (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          sheetNote(copy.all_rule),
          for (final (i, item) in rules.indexed) ...[
            if (i > 0) const Divider(color: _historyRule),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(radius: 12, backgroundColor: const Color(0xff39393d), child: text('${i + 1}', size: 12)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [text(item.$1, bold: true), const SizedBox(height: 5), sheetNote(item.$2)],
                    ),
                  ),
                ],
              ),
            ),
          ],
          sheetSummary([sheetNote(copy.notice, muted: false)]),
          secondaryButton(t.hodl_board.panels.close, () => Navigator.pop(ctx)),
        ],
      ),
    );
  }

  Iterable<Widget> reviewScreen() sync* {
    final copy = t.hodl_board;
    final e = outgoing.where((tx) => id(tx) == reviewKey).firstOrNull;
    if (e == null) {
      yield text(copy.detail.no_sent);
      return;
    }
    final key = id(e);
    final flag = flags[key];
    final date = DateFormat(copy.metrics.full_date_pattern, 'en_US').format(e.time);
    yield text('${e.walletName} · $date', color: _muted, size: 13);
    yield Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: text(copy.history.check_question, size: 24, bold: true),
    );
    yield boardTile([
      row(
        copy.detail.sent_amount,
        flag == 'known'
            ? copy.detail.checked
            : flag == 'unknown'
            ? copy.metrics.unknown
            : copy.detail.needs_check,
        color: flag == 'known' ? _ok : _amber,
      ),
      if (e.isFeeUnknown) text(copy.metrics.unavailable) else count(math.max(0, e.sats - e.tx.fee)),
      const SizedBox(height: 12),
      row(copy.metrics.fee, e.isFeeUnknown ? copy.metrics.unavailable : amount(e.tx.fee)),
      row(copy.history.balance_change, _signed(HodlLedger.delta(e)), color: _historyBlue),
      const Divider(color: _historyRule),
      row(
        copy.metrics.tx,
        e.isPending ? copy.metrics.pending : copy.panels.confirmed,
        tap:
            () => Navigator.pushNamed(
              context,
              AppRouteNames.transactionDetail,
              arguments: TransactionDetailRouteArgs(id: e.walletId, txHash: e.tx.transactionHash),
            ),
      ),
    ]);
    yield boardTile([
      text(copy.detail.flag_note, size: 13),
    ], color: flag == 'unknown' ? const Color(0xff382629) : const Color(0xff302921));
    Future<void> classify(String value) async {
      await reviewTransfer(key, value);
      if (mounted && page == _Page.review && flags[key] == value) back();
    }

    if (flag != 'known') yield editAction(copy.detail.i_sent_it, () => classify('known'), primary: true);
    if (flag != 'unknown') yield secondaryButton(copy.history.not_mine, () => classify('unknown'));
    yield editAction(copy.panels.later, back);
  }

  Iterable<Widget> backupScreen() sync* {
    final all = vm.data.wallets;
    final n = all.where((w) => !verified(w)).length;
    final copy = t.hodl_board.health;
    yield text(t.hodl_board.metrics.all_count(count: all.length), color: _muted, size: 13);
    yield Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: text(n > 0 ? copy.backup_tip(count: n) : copy.clear, size: 22, bold: true),
    );
    for (final wallet in all) {
      final done = verified(wallet);
      yield _healthLink(
        wallet.name,
        walletType(wallet),
        Icons.backup_table_outlined,
        () => _walletCheckSheet(wallet, const []),
        badge: done ? copy.recorded : copy.missing,
        color: done ? _ok : _amber,
      );
    }
    yield boardTile([text(t.hodl_board.detail.backup_note), const SizedBox(height: 8), sheetNote(copy.notice)]);
    yield secondaryButton(t.hodl_board.metrics.wallet_health, back);
  }

  Future<void> _walletCheckSheet(WalletItemBase wallet, List<ActivityEntry> checks) async {
    final copy = t.hodl_board;
    final key = hash(wallet.descriptor);
    final config = hash('config:${wallet.descriptor}');
    final multi = wallet.walletType == WalletType.multiSignature;
    final draft = {key: flags[key] == 'checked', if (multi) config: flags[config] == 'checked'};
    final save = await panel<bool>(
      wallet.name,
      (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          Widget field(String k, String label) => row(
            label,
            draft[k]! ? copy.detail.checked : copy.detail.check_manually,
            color: draft[k]! ? _ok : _amber,
            tap: () => refresh(() => draft[k] = !draft[k]!),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              sheetNote(walletType(wallet)),
              sheetSummary([
                if (wallet.hasLocalKey)
                  row(
                    copy.detail.backup_check,
                    verified(wallet) ? copy.detail.backup_verified : copy.detail.needs_check,
                  )
                else ...[
                  field(key, multi ? copy.detail.signing_key : copy.detail.backup_check),
                  if (multi) field(config, copy.detail.config),
                ],
                for (final e in checks)
                  row(
                    '${copy.health.sent} · ${shortDate(e.time)}',
                    flags[id(e)] == 'known' ? copy.detail.checked : copy.detail.needs_check,
                    tap: () {
                      Navigator.pop(ctx);
                      openReview(e);
                    },
                  ),
              ]),
              sheetNote(copy.health.notice),
              if (!wallet.hasLocalKey) ...[
                const SizedBox(height: 12),
                editAction(copy.save, () => Navigator.pop(ctx, true), primary: true),
              ],
              secondaryButton(copy.panels.close, () => Navigator.pop(ctx)),
            ],
          );
        },
      ),
    );
    if (mounted && save == true) {
      for (final entry in draft.entries) {
        if (entry.value != (flags[entry.key] == 'checked')) mark(entry.key, 'checked');
      }
    }
  }

  Iterable<Widget> checkLog() sync* {
    final copy = t.hodl_board;
    final records = outgoing.where((e) => flags.containsKey(id(e)));
    final backups = vm.data.wallets.where(verified);
    if (records.isEmpty && backups.isEmpty) yield sheetNote(copy.health.no_log);
    for (final w in backups) {
      yield _healthLink(
        w.name,
        copy.detail.backup_verified,
        Icons.backup_outlined,
        () => _walletCheckSheet(w, const []),
      );
    }
    for (final e in records) {
      final known = flags[id(e)] == 'known';
      yield _healthLink(
        e.walletName,
        '${shortDate(e.time)} · ${amount(-e.sats)}',
        Icons.history,
        () => openReview(e),
        badge: known ? copy.detail.checked : copy.metrics.unknown,
        color: known ? _ok : _warning,
      );
    }
    yield sheetNote(copy.health.notice);
    yield Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: text(copy.detail.sent_history, size: 17, bold: true),
    );
    for (final e in outgoing.where((e) => !flags.containsKey(id(e)))) {
      yield _healthLink(e.walletName, shortDate(e.time), Icons.north_east, () => openReview(e), badge: amount(-e.sats));
    }
  }
}

class _CheckGauge extends CustomPainter {
  const _CheckGauge(this.progress, this.total, this.color);
  final double progress;
  final int total;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(center: const Offset(88, 78), radius: 62);
    final span = math.pi / total;
    final space = math.min(.26, span * .42);
    final paint =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.min(11, space * 44)
          ..strokeCap = StrokeCap.round;
    for (int i = 0; i < total; ++i) {
      final start = math.pi + i * span + (i == 0 ? 0 : space / 2);
      final length = math.pi + (i + 1) * span - (i == total - 1 ? 0 : space / 2) - start;
      canvas.drawArc(rect, start, length, false, paint..color = const Color(0x22ffffff));
      if (progress > i) canvas.drawArc(rect, start, length * math.min(1.0, progress - i), false, paint..color = color);
    }
  }

  @override
  bool shouldRepaint(_CheckGauge old) => progress != old.progress || total != old.total || color != old.color;
}
