part of 'hodl_board.dart';

extension _BoardPlus on _BoardState {
  static const _grey = Color(0xffa7a7af);
  static final _bold = CoconutTypography.body2_14_Bold.copyWith(height: 1.5, letterSpacing: -.49);
  static final _small = CoconutTypography.body3_12.copyWith(color: _grey, height: 1.5, letterSpacing: -.49);

  Widget plusTag() => Container(
    constraints: const BoxConstraints(minHeight: 21),
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(color: const Color(0x15d9ff58), borderRadius: BorderRadius.circular(6)),
    child: Text('PLUS', style: _bold.copyWith(fontSize: 11, height: 1.45, letterSpacing: -.11, color: _lime)),
  );

  Future<bool> allowPreview(String name) async {
    if (plusPreview) return true;
    final labels = t.hodl_board.panels;
    final copy = t.hodl_board.plus;
    final features = [
      (title: labels.value_change, hint: copy.analysis_hint, note: copy.analysis_note),
      (title: labels.monthly_report, hint: copy.report_hint, note: copy.report_note),
      (title: labels.savings_plan, hint: copy.plan_hint, note: copy.plan_note),
      (title: labels.market_deposits, hint: copy.market_hint, note: copy.market_note),
      (title: labels.pocket_flow, hint: copy.flow_hint, note: copy.flow_note),
    ];
    final current = features.firstWhere((feature) => feature.title == name, orElse: () => features.first);
    final accepted = await panel<bool>(
      'Coconut Plus',
      (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    plusTag(),
                    const SizedBox(height: 6),
                    Text(current.title, style: _bold.copyWith(fontSize: 20, letterSpacing: -.9, color: Colors.white)),
                    const SizedBox(height: 6),
                  ],
                ),
              ),
              const SizedBox.square(dimension: 70, child: FittedBox(child: HodlCoconut())),
            ],
          ),
          sheetNote(current.note),
          Container(
            padding: const EdgeInsets.fromLTRB(15, 12, 15, 6),
            margin: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(color: const Color(0xff19191c), borderRadius: BorderRadius.circular(15)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  labels.plus_features,
                  style: _bold.copyWith(fontSize: 11, height: 1.1, letterSpacing: .66, color: const Color(0xffbdbdc4)),
                ),
                const SizedBox(height: 2),
                for (final feature in features) _plusFeature(feature.title, feature.hint, selected: feature == current),
              ],
            ),
          ),
          CustomPaint(
            painter: DashedBorderPainter(color: const Color(0xff5b5b62), borderRadius: 15, dashWidth: 3, dashSpace: 2),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Expanded(child: Text(copy.pricing, style: _bold.copyWith(color: Colors.white))),
                  const SizedBox(width: 10),
                  Expanded(child: Text(labels.price_pending, style: _small, textAlign: TextAlign.right)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          sheetNote(copy.free_features),
          const SizedBox(height: 12),
          editAction(labels.free_preview, () => Navigator.pop(ctx, true), primary: true),
          const SizedBox(height: 12),
          editAction(labels.later, () => Navigator.pop(ctx, false)),
          Text(copy.no_charge, textAlign: TextAlign.center, style: _small.copyWith(height: 1.65)),
        ],
      ),
    );
    if (accepted != true || !mounted) return false;
    plusPreview = true;
    return true;
  }

  Widget _plusFeature(String title, String hint, {required bool selected}) => Semantics(
    selected: selected,
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0x10ffffff)))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            margin: const EdgeInsets.only(top: 1),
            decoration: const BoxDecoration(color: Color(0xff32361f), shape: BoxShape.circle),
            child: const Icon(Icons.check_rounded, size: 12, color: _lime),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: _bold.copyWith(color: selected ? _lime : const Color(0xffe9e9ee))),
                const SizedBox(height: 1),
                Text(hint, style: _small),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
