import 'dart:async';
import 'dart:math' as math;

import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutPopup;
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/transaction_value.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutPopup;
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class TransactionValueSlot extends StatelessWidget {
  const TransactionValueSlot({
    super.key,
    required this.tx,
    required this.amountKnown,
    required this.blockTimePending,
    required this.child,
  });
  final TransactionRecord tx;
  final bool amountKnown;
  final bool blockTimePending;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final entitlement = context.watch<EntitlementService?>();
    if (entitlement == null || !entitlement.showsPremium) return child;
    return ValueListenableBuilder(
      valueListenable: entitlement.state,
      child: child,
      builder:
          (_, state, fallback) =>
              state.isActive
                  ? _PremiumValue(tx: tx, amountKnown: amountKnown, blockTimePending: blockTimePending)
                  : fallback!,
    );
  }
}

class _PremiumValue extends StatefulWidget {
  const _PremiumValue({required this.tx, required this.amountKnown, required this.blockTimePending});
  final TransactionRecord tx;
  final bool amountKnown;
  final bool blockTimePending;
  @override
  State<_PremiumValue> createState() => _PremiumValueState();
}

class _PremiumValueState extends State<_PremiumValue> {
  Timer? _expiry;
  DateTime? _received;

  @override
  Widget build(BuildContext context) {
    final fiat = context.select((PreferenceProvider p) => p.selectedFiat);
    final online = context.select((ConnectivityProvider p) => p.isInternetOn);
    final prices = context.watch<PriceProvider>();
    final history = context.watch<PriceHistoryQuotes?>();
    final received = online ? prices.priceReceivedAt(fiat) : null;
    if (_received != received) {
      _received = received;
      _expiry?.cancel();
      if (received != null && !prices.isPriceStale(fiat)) {
        final expires = received.add(PriceProvider.staleAfter + const Duration(milliseconds: 1));
        _expiry = Timer(expires.difference(DateTime.now()), () {
          if (mounted) setState(() {});
        });
      }
    }
    return TransactionValueCard(
      value: TransactionValue.forRecord(
        widget.tx,
        fiat,
        history,
        currentPrice: online && !prices.isPriceStale(fiat) ? prices.getBitcoinPriceForFiat(fiat) : null,
        amountKnown: widget.amountKnown,
        blockTimePending: widget.blockTimePending,
      ),
    );
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }
}

class TransactionValueCard extends StatelessWidget {
  const TransactionValueCard({super.key, required this.value});
  final TransactionValue value;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final labels = t.transaction_detail_screen.fiat_value;
    final label = CoconutTypography.body3_12.setColor(colors.secondaryText);
    final primary = CoconutTypography.body3_12.setColor(colors.primaryText);
    void showBasis() => showDialog<void>(
      context: context,
      builder:
          (dialog) => CoconutPopup(
            languageCode: LocaleSettings.currentLocale.languageCode,
            title: labels.basis_title,
            description: value.basis,
            rightButtonText: t.OK,
            onTapRight: () => Navigator.pop(dialog),
          ),
    );
    Widget title(String text) => Padding(padding: const EdgeInsets.only(right: 8), child: Text(text, style: label));
    Widget number(String text, TextStyle style, String key) =>
        Text(text, key: ValueKey(key), textAlign: TextAlign.end, style: style);

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        button: true,
        child: GestureDetector(
          onTap: showBasis,
          behavior: HitTestBehavior.opaque,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(12)),
            child: LayoutBuilder(
              builder: (context, constraints) {
                // Reserve the taller of the status and quote layouts. Publishing a close does not shift the details below.
                final style = DefaultTextStyle.of(context).style.merge(label);
                Size measure(String text, [double width = double.infinity]) {
                  final painter = TextPainter(
                    text: TextSpan(text: text, style: style),
                    textDirection: Directionality.of(context),
                    textScaler: MediaQuery.textScalerOf(context),
                  )..layout(maxWidth: width);
                  final size = painter.size;
                  painter.dispose();
                  return size;
                }

                final labelWidth = math.min(
                  constraints.maxWidth * 0.48,
                  math.max(measure(labels.at_time).width, measure(labels.current).width).ceilToDouble() + 8,
                );
                final width = constraints.maxWidth - labelWidth;
                final firstLabel = measure(labels.at_time, labelWidth - 8).height;
                final secondLabel = measure(labels.current, labelWidth - 8).height;
                final statusHeight = [
                  labels.pending,
                  labels.checking,
                  labels.tomorrow,
                  labels.no_record,
                  labels.unavailable,
                ].map((s) => measure(s, width).height).reduce(math.max);
                final amount = value.current == '–' ? value.atTime : value.current;
                final amountHeight = measure(amount, width).height;
                final delta = value.changeLabel ?? '+21%';
                final deltaHeight =
                    width < measure('000,000 +100%').width || measure(amount).width + 8 + measure(delta).width > width
                        ? measure(delta, width).height + 2
                        : 0.0;
                final minHeight =
                    8.0 +
                    math.max(
                      math.max(firstLabel, statusHeight) + math.max(secondLabel, amountHeight),
                      math.max(firstLabel, amountHeight) + math.max(secondLabel, amountHeight + deltaHeight),
                    );
                return ConstrainedBox(
                  constraints: BoxConstraints(minHeight: minHeight),
                  child: Table(
                    defaultVerticalAlignment: TableCellVerticalAlignment.top,
                    columnWidths: {0: FixedColumnWidth(labelWidth), 1: const FlexColumnWidth()},
                    children: [
                      TableRow(
                        children: [
                          title(labels.at_time),
                          Align(
                            alignment: Alignment.centerRight,
                            child: number(value.atTime, primary, 'fiat-historical'),
                          ),
                        ],
                      ),
                      const TableRow(children: [SizedBox(height: 8), SizedBox(height: 8)]),
                      TableRow(
                        children: [
                          title(labels.current),
                          Wrap(
                            alignment: WrapAlignment.end,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 2,
                            children: [
                              number(value.current, label, 'fiat-current'),
                              if (value.changeLabel case final change?)
                                number(
                                  change,
                                  label.setColor(
                                    homePriceColorOf(
                                      context,
                                      value.change?.sign.toDouble(),
                                      neutral: colors.secondaryText,
                                    ),
                                  ),
                                  'fiat-change',
                                ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
