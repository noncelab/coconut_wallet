part of 'hodl_board.dart';

extension _WalletPicker on _BoardState {
  Widget walletIcon(WalletItemBase wallet, {required double size}) =>
      SizedBox.square(dimension: size, child: FittedBox(child: WalletCard.iconOf(wallet, WalletAppearance.of(wallet))));

  Widget walletScopeIcon(List<WalletItemBase> selected, {required double size}) =>
      selected.length == 1 && vm.data.wallets.length > 1
          ? walletIcon(selected.single, size: size + 4)
          : Icon(Icons.account_balance_wallet_outlined, size: size);

  Widget walletPickerButton({bool large = false}) => Align(
    alignment: Alignment.centerLeft,
    child: HodlPress(
      key: const ValueKey('hodl-wallet-scope'),
      onTap: pickWallets,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: large ? 9 : 0),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            walletScopeIcon(wallets, size: large ? 18 : 16),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                scope,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: CoconutTypography.body2_14_Bold.copyWith(color: Colors.white, fontSize: large ? 15 : 14),
              ),
            ),
            const Icon(Icons.expand_more, size: 18),
          ],
        ),
      ),
    ),
  );

  Future<void> pickWallets() async {
    final available = vm.data.wallets;
    final ids = wallets.map((w) => w.id).toSet();
    final balances = {for (final w in available) w.id: vm.data.confirmedBalanceOf(w.id)};
    final total = balances.values.fold<int>(0, (sum, value) => sum + value);
    final copy = t.hodl_board.panels;
    final result = await panel<List<int>>(
      copy.choose_wallets,
      (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          final all = available.isNotEmpty && ids.length == available.length;
          final selectedTotal = ids.fold<int>(0, (sum, id) => sum + (balances[id] ?? 0));
          final bold = CoconutTypography.body2_14_Bold.copyWith(color: Colors.white, height: 1.5);
          final normal = CoconutTypography.body2_14.copyWith(color: _muted, height: 1.5);
          final small = CoconutTypography.body3_12.copyWith(color: const Color(0xffa7a7af), height: 1.5);

          Widget value(int sats, {Color color = Colors.white}) => Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(amount(sats), style: bold.copyWith(color: color)),
            ),
          );

          Widget option({
            required Key key,
            WalletItemBase? wallet,
            required String name,
            required String description,
            required int sats,
            required bool checked,
            required VoidCallback toggle,
            required bool last,
          }) => Semantics(
            checked: checked,
            child: HodlPress(
              key: key,
              onTap: () => refresh(toggle),
              child: Container(
                constraints: const BoxConstraints(minHeight: 71),
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  border: last ? null : const Border(bottom: BorderSide(color: Color(0xff343437))),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: checked ? _lime : const Color(0xff67676c)),
                        color: checked ? _lime : Colors.transparent,
                      ),
                      child: checked ? const Icon(Icons.check, size: 14, color: _bg) : null,
                    ),
                    const SizedBox(width: 10),
                    if (wallet == null)
                      const Icon(Icons.account_balance_wallet_outlined, size: 26, color: _lime)
                    else
                      walletIcon(wallet, size: 26),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name, style: bold, maxLines: 2, overflow: TextOverflow.ellipsis),
                          const SizedBox(height: 2),
                          Text(description, style: small),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    value(sats),
                  ],
                ),
              ),
            ),
          );

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(copy.choose_note, style: normal.copyWith(height: 1.68, color: const Color(0xffa7a7af))),
              option(
                key: const ValueKey('hodl-picker-all'),
                name: t.hodl_board.metrics.all_wallets,
                description: t.balance_by_wallet_screen.wallet_count(count: available.length),
                sats: total,
                checked: all,
                last: available.isEmpty,
                toggle: () {
                  ids.clear();
                  if (!all) ids.addAll(balances.keys);
                },
              ),
              for (final w in available)
                option(
                  key: ValueKey('hodl-picker-${w.id}'),
                  wallet: w,
                  name: w.name,
                  description: walletType(w),
                  sats: balances[w.id]!,
                  checked: ids.contains(w.id),
                  last: w.id == available.last.id,
                  toggle: () {
                    if (!ids.remove(w.id)) ids.add(w.id);
                  },
                ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  children: [
                    Expanded(child: Text(copy.selected(count: ids.length), style: normal)),
                    const SizedBox(width: 9),
                    value(selectedTotal, color: _lime),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Semantics(
                button: true,
                enabled: ids.isNotEmpty,
                child: HodlPress(
                  key: const ValueKey('hodl-picker-apply'),
                  onTap: ids.isEmpty ? null : () => Navigator.pop(ctx, balances.keys.where(ids.contains).toList()),
                  child: Opacity(
                    opacity: ids.isEmpty ? .4 : 1,
                    child: Container(
                      alignment: Alignment.center,
                      constraints: const BoxConstraints(minHeight: 52),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                      decoration: BoxDecoration(color: _lime, borderRadius: BorderRadius.circular(15)),
                      child: Text(
                        copy.apply,
                        textAlign: TextAlign.center,
                        style: bold.copyWith(fontSize: 15, height: 1.4, color: const Color(0xff151515)),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (mounted && result != null) applyWallets(result);
  }
}
