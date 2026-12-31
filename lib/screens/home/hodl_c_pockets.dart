part of 'hodl_board.dart';

typedef _CBag = ({WalletItemBase wallet, UtxoState output, int age, List<String> tags, bool suspicious});
typedef _CChange = ({WalletItemBase wallet, Set<String> ids, int sats});

extension _CPockets on _BoardState {
  static const _sack = '''
<svg viewBox="2 2 28 34" xmlns="http://www.w3.org/2000/svg">
<path d="M12 9c-7 5-10 13-8 20 1 4 4 6 12 6s11-2 12-6c2-7-1-15-8-20z" fill="#F2C063"/>
<path d="M20 9c7 5 10 13 8 20-1 4-4 6-12 6 9-4 11-16 4-26zM10 3l6 3 6-3-2 7h-8z" fill="#D99F3C"/>
<path d="M11 10h10" stroke="#8A5A34" stroke-width="2.5" stroke-linecap="round"/>
</svg>''';

  Widget _bagIcon(double size) => SizedBox.square(
    dimension: size,
    child: SvgPicture.string(_sack, fit: BoxFit.contain, excludeFromSemantics: true),
  );

  int _bagSize(int sats) =>
      sats >= 10000000
          ? 0
          : sats >= 1000000
          ? 1
          : 2;
  int _bagAge(int days) =>
      days >= 365
          ? 0
          : days >= 90
          ? 1
          : 2;

  // Never combine different wallets, incoming payments, or locked funds.
  _CChange? _bagChange(WalletItemBase wallet, List<UtxoState> outputs) {
    final ids = <String>{};
    int sats = 0;
    for (final u in outputs) {
      if (u.status != UtxoStatus.unspent ||
          u.blockHeight <= 0 ||
          u.amount <= 0 ||
          u.amount >= UtxoSummaryAssumptions.smallUtxoSats ||
          !u.derivationPath.contains('/') ||
          !u.isChange ||
          external.contains(u.transactionHash)) {
        continue;
      }
      if (ids.add(u.utxoId)) sats += u.amount;
    }
    return ids.length < UtxoSummaryAssumptions.minMergeCount ? null : (wallet: wallet, ids: ids, sats: sats);
  }

  Widget cPocketCard() {
    final copy = t.hodl_c;
    final counts = [0, 0, 0];
    int total = 0, changes = 0, sats = 0;
    if (!hidden) {
      for (final wallet in wallets) {
        final outputs = vm.data.utxosOf(wallet.id);
        for (final u in outputs) {
          if (u.isPending) continue;
          counts[_bagSize(u.amount)]++;
          total++;
        }
        final change = _bagChange(wallet, outputs);
        if (change != null) {
          changes += change.ids.length;
          sats += change.sats;
        }
      }
    }
    return cCard(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HodlPress(
            key: const ValueKey('hodl-c-pocket-card'),
            onTap: cPockets,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: cText(copy.bag_summary(count: hidden ? '••' : fmt.format(total)), 18, bold: true)),
                    Icon(Icons.chevron_right, color: c.sub, size: 18),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: 10,
                  children: [
                    for (int i = 0; i < 3; i++)
                      Expanded(
                        child: Column(
                          spacing: 6,
                          children: [
                            _bagIcon(const [76.0, 58.0, 40.0][i]),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text.rich(
                                TextSpan(
                                  style: cStyle(14),
                                  children: [
                                    TextSpan(
                                      text: copy.bag_sizes[i],
                                      style: const TextStyle(fontWeight: FontWeight.w700),
                                    ),
                                    TextSpan(
                                      text:
                                          ' ${hidden ? '••' : t.hodl_board.pocket.count(count: fmt.format(counts[i]))}',
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (changes > 0) ...[
            const SizedBox(height: 16),
            HodlPress(
              key: const ValueKey('hodl-c-pocket-change'),
              onTap: cPockets,
              child: Container(
                decoration: BoxDecoration(color: c.soft, borderRadius: BorderRadius.circular(16)),
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: cText(copy.bag_change(count: fmt.format(changes), amount: cBtc(sats)), 16, bold: true),
                    ),
                    Icon(Icons.chevron_right, color: c.accent, size: 18),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget cPocketDetail() {
    final copy = t.hodl_c, pocket = t.hodl_board.pocket;
    if (hidden) {
      return cCard(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            cText(pocket.masked, 18, bold: true),
            cText(pocket.unmask_note, 14, color: c.sub),
            cButton(pocket.unmask, toggle),
          ],
        ),
      );
    }
    final groups = [<_CBag>[], <_CBag>[], <_CBag>[]];
    final amounts = [0, 0, 0];
    final changes = <_CChange>[];
    final provider = context.read<WalletProvider?>();
    final now = DateTime.utc(today.year, today.month, today.day);
    int count = 0;
    for (final wallet in wallets) {
      final outputs = vm.data.utxosOf(wallet.id);
      final change = _bagChange(wallet, outputs);
      if (change != null) changes.add(change);
      final tags = vm.data.utxoTagNamesOf(wallet.id);
      late final txs = {for (final tx in vm.data.transactionRecordsOf(wallet.id)) tx.transactionHash: tx};
      for (final u in outputs) {
        if (u.isPending) continue;
        final date = u.timestamp.toLocal();
        final age = math.max(0, now.difference(DateTime.utc(date.year, date.month, date.day)).inDays);
        final index = cOldestFirst ? _bagAge(age) : _bagSize(u.amount);
        groups[index].add((
          wallet: wallet,
          output: u,
          age: age,
          tags: tags[u.utxoId] ?? const <String>[],
          suspicious:
              !u.isLocked &&
              u.amount > 0 &&
              u.amount < SuspiciousTransactionUtil.suspiciousAmountThreshold &&
              external.contains(u.transactionHash) &&
              (provider == null || provider.isUtxoSuspicious(u, txs[u.transactionHash])),
        ));
        amounts[index] += u.amount;
        count++;
      }
    }
    for (final items in groups) {
      items.sort((a, b) {
        final x = a.output, y = b.output;
        final order = cOldestFirst ? x.timestamp.compareTo(y.timestamp) : y.amount.compareTo(x.amount);
        if (order != 0) return order;
        final walletOrder = a.wallet.id.compareTo(b.wallet.id);
        return walletOrder != 0 ? walletOrder : x.utxoId.compareTo(y.utxoId);
      });
    }
    final titles = cOldestFirst ? copy.bag_ages : copy.bag_groups;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 4,
            children: [
              cText(copy.bag_headline, 24, bold: true),
              cText(copy.bag_intro(count: fmt.format(count)), 14, color: c.sub),
            ],
          ),
        ),
        for (final change in changes) _bagMergeCard(change, changes.length > 1),
        KeyedSubtree(
          key: const ValueKey('hodl-c-pocket-sort'),
          child: Container(
            decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(16)),
            padding: const EdgeInsets.all(4),
            child: cSegments(
              [pocket.by_size, pocket.sorts[1]],
              cOldestFirst ? 1 : 0,
              (i) => cUpdate(() => cOldestFirst = i == 1),
              flat: true,
            ),
          ),
        ),
        if (count == 0) cCard(cText(t.hodl_board.metrics.no_pockets, 14, color: c.sub)),
        for (final (i, items) in groups.indexed)
          if (items.isNotEmpty)
            _CBagGroup(
              key: ValueKey(('hodl-c-pocket-group', cOldestFirst, i)),
              board: this,
              title: '${titles[i]} ${pocket.count(count: fmt.format(items.length))}',
              amount: cBtc(amounts[i], unit: false),
              items: items,
            ),
        _CBagAddressCard(key: const ValueKey('hodl-c-pocket-addresses'), board: this),
      ],
    );
  }

  Widget _bagMergeCard(_CChange change, bool showName) {
    final copy = t.hodl_c;
    final amount = cBtc(change.sats);
    final title = copy.bag_change(count: fmt.format(change.ids.length), amount: amount);
    final parts = title.split(amount);
    return cCard(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showName) cText(change.wallet.name, 14, color: c.sub),
          Text.rich(
            TextSpan(
              style: cStyle(20, weight: FontWeight.bold, height: 1.4),
              children: [
                TextSpan(text: parts.first),
                TextSpan(text: amount, style: TextStyle(color: c.accent)),
                TextSpan(text: parts.last),
              ],
            ),
          ),
          const SizedBox(height: 6),
          cText(copy.bag_note, 14, color: c.sub),
          const SizedBox(height: 14),
          KeyedSubtree(
            key: ValueKey('hodl-c-pocket-merge-${change.wallet.id}'),
            child: cButton(copy.bag_merge, () {
              Navigator.pushNamed(
                context,
                AppRouteNames.utxoOrganizer,
                arguments: UtxoOrganizerRouteArgs(id: change.wallet.id, initialMergeUtxoIds: change.ids),
              );
            }, primary: true),
          ),
        ],
      ),
    );
  }

  String _bagTime(int age) {
    final copy = t.hodl_c;
    if (age == 0) return t.home_widgets.today;
    if (age < 60) return copy.bag_days(count: age);
    if (age < 365) return copy.bag_months(count: age ~/ 30);
    final years = age ~/ 365, months = math.min(11, (age % 365) ~/ 30);
    return months == 0 ? copy.bag_years(count: years) : copy.bag_ago(years: years, months: months);
  }

  Widget _bagRow(_CBag item) {
    final copy = t.hodl_c;
    final u = item.output;
    final flagged = u.isLocked || item.suspicious;
    final tag = item.tags.where(copy.bag_labels.contains).firstOrNull ?? item.tags.firstOrNull;
    final label =
        u.isLocked
            ? copy.bag_locked
            : item.suspicious
            ? copy.bag_unknown
            : tag ?? copy.bag_tag;
    return HodlPress(
      key: ValueKey(('hodl-c-pocket', item.wallet.id, u.utxoId)),
      onTap: () {
        if (item.suspicious) {
          go(_Page.health);
        } else if (u.isLocked) {
          Navigator.pushNamed(
            context,
            AppRouteNames.utxoDetail,
            arguments: UtxoDetailRouteArgs(utxo: u, id: item.wallet.id),
          );
        } else {
          _bagTags(item, tag);
        }
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 66),
        child: Row(
          spacing: 12,
          children: [
            SizedBox(width: 46, child: Center(child: _bagIcon(const [46.0, 36.0, 25.0][_bagSize(u.amount)]))),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: cText(cBtc(u.amount, unit: false), 17, number: true, bold: true),
                  ),
                  cText('${item.wallet.name} · ${_bagTime(item.age)}', 13, color: c.sub, lines: 2),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 110),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
                decoration: BoxDecoration(
                  color:
                      flagged
                          ? c.line
                          : tag != null
                          ? c.soft
                          : null,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: cText(
                  label,
                  13,
                  color:
                      flagged
                          ? c.ink
                          : tag != null
                          ? c.accent
                          : c.sub,
                  align: TextAlign.center,
                  bold: true,
                  lines: 2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _bagTags(_CBag item, String? selected) async {
    final copy = t.hodl_c;
    final labels = copy.bag_labels;
    final id = item.wallet.id, utxoId = item.output.utxoId;
    final choice = await cSheet<int>(
      '${cBtc(item.output.amount)}\n${copy.bag_choose}',
      Builder(
        builder:
            (sheet) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                cText(copy.bag_tip, 14, color: c.sub),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (i, title) in [...labels, copy.bag_remove].indexed)
                      Semantics(
                        selected: selected == title,
                        child: HodlPress(
                          key: ValueKey('hodl-c-pocket-tag-$i'),
                          onTap: () => Navigator.pop(sheet, i),
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 48),
                            decoration: BoxDecoration(
                              color: selected == title ? c.accent : c.bg,
                              borderRadius: BorderRadius.circular(24),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                            child: cText(title, 16, bold: true, color: selected == title ? c.card : c.ink),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                HodlPress(
                  onTap: () => Navigator.pop(sheet, -1),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: cText(t.hodl_board.panels.pocket_info, 15, color: c.sub, align: TextAlign.center),
                  ),
                ),
              ],
            ),
      ),
    );
    if (!mounted || choice == null || hidden) return;
    if (choice == -1) {
      pocketDetail(item.wallet, item.output, item.tags);
      return;
    }
    final next = choice == labels.length ? null : labels[choice];
    if (selected == next) return;
    final provider = context.read<UtxoTagProvider?>();
    if (provider == null) {
      pocketDetail(item.wallet, item.output, item.tags);
      return;
    }

    // Re-read the live tag set. Changing the quick label must not discard
    // other labels the user assigned in the wallet's full UTXO editor.
    final names = provider.getUtxoTagsByUtxoId(id, utxoId).map((tag) => tag.name).toSet();
    if (next == null || labels.contains(selected)) names.remove(selected);
    if (next != null) {
      names.add(next);
      if (names.length > 5) {
        CoconutToast.showToast(context: context, text: t.tag_bottom_sheet.max_tag_count, seconds: 2);
        return;
      }
      if (!provider.getUtxoTagList(id).any((tag) => tag.name == next)) {
        final newTag = UtxoTag(id: '', walletId: id, name: next, colorIndex: choice);
        if (!provider.addUtxoTag(id, newTag)) {
          CoconutToast.showToast(context: context, text: t.toast.tag_add_failed, seconds: 2);
          return;
        }
      }
    }
    provider.updateUtxoTagIdList(walletId: id, utxoId: utxoId, tagNamesToApply: names.toList());
    final applied = provider.getUtxoTagsByUtxoId(id, utxoId).map((tag) => tag.name).toSet();
    if (applied.length != names.length || !applied.containsAll(names)) {
      CoconutToast.showToast(context: context, text: t.toast.tag_update_failed, seconds: 2);
    }
    vm.data.refresh();
  }

  int? _bagAddressCount() {
    final provider = context.read<WalletProvider?>();
    if (provider == null) return null;
    // Count distinct owned addresses from confirmed history, including spent
    // outputs. No outside address lookup is needed.
    final seen = <String>{};
    for (final w in wallets) {
      final owned = {for (final a in provider.searchWalletAddressList(w, '')) a.address};
      for (final tx in vm.data.transactionRecordsOf(w.id)) {
        if (tx.blockHeight <= 0) continue;
        for (final a in tx.inputAddressList.followedBy(tx.outputAddressList)) {
          if (a.address.isNotEmpty && owned.contains(a.address)) seen.add(a.address);
        }
      }
    }
    return seen.length;
  }
}

class _CBagAddressCard extends StatefulWidget {
  const _CBagAddressCard({super.key, required this.board});
  final _BoardState board;

  @override
  State<_CBagAddressCard> createState() => _CBagAddressState();
}

class _CBagAddressState extends State<_CBagAddressCard> {
  int? _count;
  @override
  Widget build(BuildContext context) {
    final board = widget.board, copy = t.hodl_c;
    return board.cCard(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          board.cText(copy.bag_addresses, 18, bold: true),
          board.cText(
            _count == null ? copy.bag_reveal : copy.bag_result(count: board.fmt.format(_count!)),
            15,
            color: board.c.accent,
            bold: true,
          ),
        ],
      ),
      onTap: () {
        final count = board._bagAddressCount();
        if (count == null) {
          CoconutToast.showToast(context: context, text: t.hodl_board.metrics.unavailable, seconds: 2);
          return;
        }
        setState(() => _count = count);
      },
    );
  }
}

// The surrounding board owns the scroll view. Mount a bounded batch of rows
// per group and keep the complete counts and totals visible above them.
class _CBagGroup extends StatefulWidget {
  const _CBagGroup({super.key, required this.board, required this.title, required this.amount, required this.items});
  final _BoardState board;
  final String title, amount;
  final List<_CBag> items;
  @override
  State<_CBagGroup> createState() => _CBagGroupState();
}

class _CBagGroupState extends State<_CBagGroup> {
  static const _batch = 24;
  int _visible = _batch;

  @override
  Widget build(BuildContext context) {
    final board = widget.board;
    return board.cCard(
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: 6,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(child: board.cText(widget.title, 18, bold: true)),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 112),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: board.cText(widget.amount, 15, number: true, color: board.c.sub),
                  ),
                ),
              ],
            ),
            for (final item in widget.items.take(_visible)) board._bagRow(item),
            if (widget.items.length > _visible) board.cButton(t.view_more, () => setState(() => _visible += _batch)),
          ],
        ),
      ),
      padding: 0,
    );
  }
}
