part of 'hodl_board.dart';

/// The summary panels are single buttons. Lists within a panel own their individual actions.
extension _BoardPanels on _BoardState {
  Widget _panelCount(int value, String Function(String number) label, {required double size}) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child:
        hidden
            ? text('••••••', size: size)
            : HodlCount(value: value, builder: (v) => text(label(fmt.format(v)), color: _lime, bold: true, size: size)),
  );

  Widget pocketCard() => distributionPocketCard(wallets);

  String walletType(WalletItemBase w) =>
      w.hasLocalKey
          ? t.hodl_board.panels.hot_wallet
          : w.walletType == WalletType.multiSignature
          ? t.hodl_board.panels.watch_multi
          : t.hodl_board.panels.watch_single;

  Future<T?> panel<T>(String heading, WidgetBuilder body) => showModalBottomSheet<T>(
    context: context,
    backgroundColor: const Color(0xff222225),
    barrierColor: const Color(0x99000000),
    isScrollControlled: true,
    showDragHandle: false,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    clipBehavior: Clip.antiAlias,
    sheetAnimationStyle:
        MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : const AnimationStyle(duration: Duration(milliseconds: 180), reverseDuration: Duration(milliseconds: 180)),
    builder: (ctx) {
      final size = MediaQuery.sizeOf(ctx);
      final side = size.width <= 360 ? 15.0 : 20.0;
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: size.height * .95),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(side, 12, side, 25 + MediaQuery.paddingOf(ctx).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: text(heading, size: 20, bold: true)),
                  HodlPress(
                    onTap: () => Navigator.pop(ctx),
                    child: SizedBox.square(
                      dimension: 42,
                      child: Icon(Icons.close, size: 20, color: Colors.white, semanticLabel: t.hodl_board.panels.close),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              body(ctx),
            ],
          ),
        ),
      );
    },
  );

  Widget sheetNote(String value, {bool muted = true}) => Text(
    value,
    style: CoconutTypography.body2_14.copyWith(height: 1.68, color: muted ? const Color(0xffa7a7af) : Colors.white),
  );

  Widget sheetSummary(List<Widget> items) => Container(
    margin: const EdgeInsets.symmetric(vertical: 12),
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(color: const Color(0xff19191c), borderRadius: BorderRadius.circular(15)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: items),
  );

  Widget secondaryButton(String label, VoidCallback tap) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: HodlPress(
      onTap: tap,
      child: Container(
        alignment: Alignment.center,
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: const Color(0xff313135), borderRadius: BorderRadius.circular(15)),
        child: text(label, size: 15, bold: true),
      ),
    ),
  );

  String shortDate(DateTime date) => DateFormat(t.hodl_board.metrics.short_date_pattern, 'en_US').format(date);
  String krw(int? price) =>
      price == null || price <= 0
          ? t.hodl_board.metrics.no_price
          : amount(price, unit: t.hodl_board.metrics.krw_suffix);

  void criteria() {
    final copy = t.hodl_board.panels;
    final format = DateFormat(t.hodl_board.metrics.full_date_pattern, 'en_US');
    final start = DateTime(today.year, today.month, today.day - 6);
    panel<void>(
      copy.criteria,
      (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          sheetNote(
            t.hodl_board.history.criteria_example(start: shortDate(start), end: shortDate(today)),
            muted: false,
          ),
          sheetSummary([
            row(copy.as_of, '${format.format(today)} ${today.timeZoneName}'),
            row(t.hodl_board.history.price, krw(price(today))),
            row(copy.scope, scope),
            row(copy.balance_basis, copy.confirmed),
          ]),
          sheetNote(copy.criteria_note),
          secondaryButton(t.confirm, () => Navigator.pop(ctx)),
        ],
      ),
    );
  }

  Future<void> more() async {
    final result = await showModalBottomSheet<VoidCallback>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      backgroundColor: const Color(0xff222225),
      barrierColor: const Color(0x99000000),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      clipBehavior: Clip.antiAlias,
      builder: (ctx) {
        void finish([VoidCallback? next]) => Navigator.pop(ctx, next);
        Widget link(String label, VoidCallback next) => HodlPress(
          onTap: () => finish(next),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 54),
            child: Row(
              children: [
                Expanded(child: text(label, bold: true)),
                const SizedBox(width: 10),
                const Icon(Icons.chevron_right, size: 16, color: Colors.white),
              ],
            ),
          ),
        );
        final entries = [
          link(t.hodl_board.panels.customize, () => go(_Page.edit)),
          link(t.hodl_board.metrics.wallet_health, () => go(_Page.health)),
          link(t.hodl_board.news, () => go(_Page.news)),
          link(t.hodl_board.panels.home_widgets, returnHome),
          link(t.hodl_board.panels.phone_preview, () => go(_Page.widgets)),
          link(t.hodl_board.panels.criteria, criteria),
          link(plusPreview ? t.hodl_board.panels.end_plus : t.hodl_board.panels.preview_plus, togglePreview),
          link(t.hodl_board.panels.wallet_goals, widget.settings),
          link(t.hodl_board.panels.classic, widget.classic),
        ];
        final side = MediaQuery.sizeOf(ctx).width <= 360 ? 15.0 : 20.0;
        return FractionallySizedBox(
          heightFactor: .95,
          child: SingleChildScrollView(
            key: const ValueKey('hodl-settings-sheet'),
            padding: EdgeInsets.fromLTRB(side, 12, side, 25 + MediaQuery.paddingOf(ctx).bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: text(t.hodl_board.settings, size: 20, bold: true)),
                    IconButton(
                      tooltip: t.hodl_board.panels.close,
                      onPressed: () => finish(),
                      icon: const Icon(Icons.close, size: 22, color: Colors.white),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                text(t.hodl_board.display_unit, size: 13, color: const Color(0xffa7a7af)),
                const SizedBox(height: 9),
                StatefulBuilder(
                  builder:
                      (control, refresh) =>
                          boardSegments('hodl-unit', const ['sats', 'BTC'], displayBtc ? 1 : 0, (index) async {
                            await setDisplayUnit(index == 1);
                            if (control.mounted) refresh(() {});
                          }),
                ),
                const SizedBox(height: 13),
                for (int i = 0; i < entries.length; i++) ...[
                  if (i > 0) const Divider(height: 1, thickness: 1, color: Color(0xff343437)),
                  entries[i],
                ],
              ],
            ),
          ),
        );
      },
    );
    if (mounted) result?.call();
  }

  void pocketDetail(WalletItemBase w, UtxoState u, List<String> labels) async {
    final action = await panel<String>(
      t.hodl_board.panels.pocket_detail,
      (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          count(u.amount),
          row(t.hodl_board.panels.wallet, w.name),
          row(
            t.hodl_board.panels.created,
            DateFormat(t.hodl_board.metrics.full_date_pattern, 'en_US').format(u.timestamp.toLocal()),
          ),
          row(
            t.hodl_board.panels.tags,
            labels.isEmpty ? t.hodl_board.panels.add : labels.join(' · '),
            tap: () => Navigator.pop(ctx, 'detail'),
          ),
          row(t.hodl_board.panels.flow, t.hodl_board.panels.io_memo, tap: () => Navigator.pop(ctx, 'flow')),
          row(t.hodl_board.panels.pocket_info, t.hodl_board.panels.details, tap: () => Navigator.pop(ctx, 'detail')),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'flow') {
      if (await allowPreview(t.hodl_board.panels.pocket_flow) && mounted) showFlow(w, u);
    } else {
      Navigator.pushNamed(context, AppRouteNames.utxoDetail, arguments: UtxoDetailRouteArgs(utxo: u, id: w.id));
    }
  }
}

class _AllocationRing extends CustomPainter {
  const _AllocationRing(this.balances, this.progress);
  final List<int> balances;
  final double progress;
  @override
  void paint(Canvas canvas, Size size) {
    final total = balances.fold<int>(0, (sum, n) => sum + n);
    final pen =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.width * .13
          ..color = Colors.white10;
    final rect = (Offset.zero & size).deflate(pen.strokeWidth / 2);
    canvas.drawOval(rect, pen);
    if (total <= 0) return;
    const colors = _WidgetHome._walletColors;
    var angle = -math.pi / 2;
    for (final (index, value) in balances.indexed) {
      final sweep = 2 * math.pi * progress * value / total;
      if (sweep <= 0) continue;
      canvas.drawArc(rect, angle, sweep, false, pen..color = colors[index % colors.length]);
      angle += sweep;
    }
  }

  @override
  bool shouldRepaint(_AllocationRing old) => old.progress != progress || old.balances != balances;
}
