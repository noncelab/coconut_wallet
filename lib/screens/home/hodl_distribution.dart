part of 'hodl_board.dart';

typedef _PocketPreview = ({int total, int missing, List<(int, Color)> largest});

extension _BoardDistribution on _BoardState {
  static const _grey = Color(0xffa7a7af);
  static const _card = BoxDecoration(color: Color(0xff222225), borderRadius: BorderRadius.all(Radius.circular(23)));
  static const _inset = EdgeInsets.symmetric(horizontal: 18, vertical: 19);
  static final _bold = CoconutTypography.body2_14_NumberBold.copyWith(
    color: const Color(0xfff9f9fc),
    fontFamilyFallback: const [CoconutTypography.kTextFontFamily],
    height: 1.5,
    letterSpacing: -.49,
  );
  static final _heading = _bold.copyWith(fontSize: 17, height: 1.4, letterSpacing: -.85);
  static final _small = CoconutTypography.body3_12.copyWith(color: _grey, height: 1.5, letterSpacing: -.49);

  // Keep the original wallet color when the picker excludes earlier wallets.
  Map<int, int> get _walletSlots => {for (final (i, w) in vm.data.wallets.indexed) w.id: i};
  Color _walletColor(int slot) => _WidgetHome._walletColors[slot % _WidgetHome._walletColors.length];

  Iterable<Widget> distributionScreen() sync* {
    final copy = t.hodl_board.panels;
    final slots = _walletSlots;
    final balances = List.filled(slots.length, 0);
    if (!hidden) {
      for (final w in wallets) {
        balances[slots[w.id]!] = vm.data.confirmedBalanceOf(w.id);
      }
    }
    final pockets = _pocketSummary(wallets, slots);
    final percent = NumberFormat('0.0', LocaleSettings.currentLocale.languageCode);

    yield scopeBar();
    yield const SizedBox(height: 12);
    yield Container(
      decoration: _card,
      padding: _inset,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child:
                      hidden
                          ? Text(amount(0), style: _heading)
                          : HodlCount(value: closing, builder: (value) => Text(amount(value), style: _heading)),
                ),
              ),
              if (!hidden) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(copy.pocket_count(count: pockets.total), style: _small.copyWith(fontSize: 13)),
                  ),
                ),
              ],
            ],
          ),
          Padding(padding: const EdgeInsets.symmetric(vertical: 20), child: Center(child: _distributionRing(balances))),
          boardSegments('hodl-dist', [copy.by_wallet, copy.by_type], byType ? 1 : 0, selectDistribution),
          // The second tab reverses the labels without grouping wallets or changing tap targets.
          for (final w in wallets)
            _distributionEntry(w, slots[w.id]!, balances[slots[w.id]!], percent, last: w == wallets.last),
        ],
      ),
    );
    yield Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(copy.distribution_note, style: _small.copyWith(height: 1.65)),
    );
    yield _pocketButton(pockets);
  }

  Widget _distributionRing(List<int> balances) => SizedBox.square(
    dimension: 158,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child:
              hidden || closing == 0
                  ? DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: const Color(0xff464548), width: 158 * .13),
                    ),
                  )
                  : RepaintBoundary(
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey(selection),
                      tween: Tween(begin: 0, end: 1),
                      duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 850),
                      curve: Curves.easeOutCubic,
                      builder: (_, progress, _) => CustomPaint(painter: _AllocationRing(balances, progress)),
                    ),
                  ),
        ),
        SizedBox(
          width: 98,
          height: 84,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${wallets.length}', style: _bold.copyWith(fontSize: 35, height: 1.1, color: Colors.white)),
                Text(t.hodl_board.panels.wallet, style: _small.copyWith(fontSize: 14, color: const Color(0xffbcbcc4))),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _distributionEntry(WalletItemBase wallet, int slot, int balance, NumberFormat percent, {required bool last}) {
    final type = walletType(wallet);
    final share =
        hidden
            ? '•••'
            : closing == 0
            ? '—'
            : '${percent.format(balance * 100 / closing)}%';
    return HodlPress(
      key: ValueKey('hodl-dist-${wallet.id}'),
      onTap: () => inspectWallet(wallet),
      child: Container(
        constraints: BoxConstraints(minHeight: last ? 62 : 63),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: Color(0xff343437)))),
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(color: _walletColor(slot), borderRadius: BorderRadius.circular(3)),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(byType ? type : wallet.name, style: _bold, maxLines: 2, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(byType ? wallet.name : type, style: _small, maxLines: 2, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  FittedBox(fit: BoxFit.scaleDown, child: Text(amount(balance), style: _bold)),
                  const SizedBox(height: 2),
                  Text(share, style: _small),
                ],
              ),
            ),
            const SizedBox(width: 10),
            const Icon(Icons.chevron_right, size: 14, color: _grey),
          ],
        ),
      ),
    );
  }

  Widget distributionPocketCard(List<WalletItemBase> all) =>
      Padding(padding: const EdgeInsets.only(bottom: 12), child: _pocketButton(_pocketSummary(all, _walletSlots)));

  _PocketPreview _pocketSummary(List<WalletItemBase> all, Map<int, int> slots) {
    final largest = <(int, Color)>[];
    int total = 0, missing = 0;
    if (hidden) return (total: 0, missing: 0, largest: largest);
    for (final wallet in all) {
      final tags = vm.data.utxoTagNamesOf(wallet.id);
      final annotated = {
        for (final tx in vm.data.transactionRecordsOf(wallet.id))
          if (tx.memo?.trim().isNotEmpty == true) tx.transactionHash,
      };
      for (final u in vm.data.utxosOf(wallet.id)) {
        if (u.status != UtxoStatus.unspent && u.status != UtxoStatus.locked) continue;
        total++;
        if ((tags[u.utxoId]?.isEmpty ?? true) && !annotated.contains(u.transactionHash)) missing++;
        if (largest.length == 4 && largest.last.$1 >= u.amount) continue;
        final at = largest.indexWhere((other) => other.$1 < u.amount);
        largest.insert(at < 0 ? largest.length : at, (u.amount, _walletColor(slots[wallet.id]!)));
        if (largest.length > 4) largest.removeLast();
      }
    }
    return (total: total, missing: missing, largest: largest);
  }

  Widget _pocketButton(_PocketPreview pockets) {
    final copy = t.hodl_board.panels;
    final compact = MediaQuery.sizeOf(context).width <= 365;
    final title = switch (pockets) {
      _ when hidden => copy.browse_pockets,
      (total: 0, missing: _, largest: _) => copy.no_pockets,
      (total: final n, missing: 0, largest: _) => copy.all_pockets(total: n),
      _ => copy.missing_pockets(total: pockets.total, missing: pockets.missing),
    };
    return HodlPress(
      key: const ValueKey('hodl-pocket-preview'),
      onTap: () => go(_Page.pockets),
      child: Container(
        padding: _inset,
        decoration: _card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 7,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(t.hodl_board.pocket_title, style: _heading),
                      Text('UTXO', style: _bold.copyWith(fontSize: 11, color: _grey, letterSpacing: .22)),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, size: 17, color: _grey),
              ],
            ),
            const SizedBox(height: 11),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(title, style: _bold.copyWith(fontSize: compact ? 20 : 22, letterSpacing: -1.1)),
                      ),
                      if (hidden || pockets.total > 0) ...[
                        const SizedBox(height: 2),
                        Text(
                          hidden
                              ? copy.browse_pockets_note
                              : pockets.missing == 0
                              ? copy.annotated
                              : copy.unannotated,
                          style: _small.copyWith(
                            fontSize: compact ? 11 : 12,
                            color: const Color(0xffb4b4bb),
                            height: 1.65,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (pockets.largest.isNotEmpty) ...[
                  const SizedBox(width: 5),
                  SizedBox(
                    width: compact ? 98 : 109,
                    height: 67,
                    child: FittedBox(fit: BoxFit.scaleDown, child: _pocketBubbles(pockets.largest)),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _pocketBubbles(List<(int, Color)> largest) {
    const circles = [(7.0, 1.0, 52.0), (56.0, 4.0, 40.0), (40.0, 34.0, 32.0), (76.0, 46.0, 22.0)];
    const coin =
        '<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
        '<path d="M19 6a7 3 0 1 1-14 0 7 3 0 1 1 14 0M5 6v12a7 3 0 1 0 14 0V6M5 12a7 3 0 1 0 14 0" '
        'fill="none" stroke="#0d0f15" stroke-width="1.85" stroke-opacity=".24"/></svg>';
    return SizedBox(
      width: 109,
      height: 67,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final (i, pocket) in largest.indexed)
            Positioned(
              left: circles[i].$1,
              bottom: circles[i].$2,
              width: circles[i].$3,
              height: circles[i].$3,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0x20ffffff)),
                  boxShadow: const [BoxShadow(color: Color(0x240e0d19), offset: Offset(0, 4), blurRadius: 8)],
                  gradient: RadialGradient(
                    center: const Alignment(-.34, -.7),
                    radius: 1.08,
                    stops: const [.01, .3, .97],
                    colors: [const Color(0xffa4a4a6), pocket.$2, Color.lerp(pocket.$2, const Color(0xff383341), .35)!],
                  ),
                ),
                child: i < 2 ? Center(child: SvgPicture.string(coin, width: i == 0 ? 25 : 19)) : null,
              ),
            ),
        ],
      ),
    );
  }
}
