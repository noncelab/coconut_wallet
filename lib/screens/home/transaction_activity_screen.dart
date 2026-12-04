import 'dart:math' as math;

import 'package:coconut_design_system/coconut_design_system.dart' show CoconutLayout, CoconutTypography;
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart' show TransactionStatus;
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/screens/home/wallet_balance_history_screen.dart' show walletBalanceHistoryFlight;
import 'package:coconut_wallet/services/home/activity_detail_math.dart';
import 'package:coconut_wallet/services/home/utxo_summary_detail_math.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/utils/transaction_util.dart';
import 'package:coconut_wallet/widgets/common/icon/transaction_status_gradient_mask.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_segment_chips.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart'
    show formatHomeMonth, formatHomeShortDate, homePeriodLabel;
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';

/// 상세 화면의 차트 카드와 인사이트 '거래 활동' 카드를 잇는 Hero 태그.
/// 인사이트를 홈 위젯에서 열었으면 그 카드의 태그를 그대로 쓴다.
const transactionActivityHeroTag = 'hodl-transaction-activity';

enum _ActivityFilter { all, received, sent, organized }

/// 거래 활동 상세: 기간 차트, 기간 요약(낸 수수료 포함), 유형 필터가 있는 거래 목록.
/// 집계·정책은 [ActivityDetailMath]·[ActivityDetailPolicy]에 있고 이 화면은 모아 보여 주기만 한다.
class TransactionActivityScreen extends StatefulWidget {
  static const routeName = '/transaction-activity';

  final HodlInsightsViewModel viewModel;
  final Object heroTag;

  const TransactionActivityScreen({super.key, required this.viewModel, this.heroTag = transactionActivityHeroTag});

  /// 지갑별 잔액·UTXO 요약과 같은 전환: 배경은 서서히 바뀌고 카드는 제자리에서 이어진다.
  static Future<void> open(
    BuildContext context,
    HodlInsightsViewModel viewModel, {
    Object heroTag = transactionActivityHeroTag,
  }) => Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      settings: const RouteSettings(name: routeName),
      opaque: false,
      transitionDuration: const Duration(milliseconds: 450),
      reverseTransitionDuration: const Duration(milliseconds: 400),
      pageBuilder: (_, __, ___) => TransactionActivityScreen(viewModel: viewModel, heroTag: heroTag),
      transitionsBuilder:
          (_, animation, __, child) =>
              FadeTransition(opacity: animation.drive(CurveTween(curve: Curves.easeOutCubic)), child: child),
    ),
  );

  @override
  State<TransactionActivityScreen> createState() => _TransactionActivityScreenState();
}

class _TransactionActivityScreenState extends State<TransactionActivityScreen> {
  final _scrollController = ScrollController();
  final Map<DateTime, GlobalKey> _dateKeys = {};
  _ActivityFilter _filter = _ActivityFilter.all;
  int? _selectedBar;

  HodlInsightsViewModel get vm => widget.viewModel;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _selectPeriod(HomeWidgetPeriod period) {
    setState(() => _selectedBar = null);
    vm.selectActivityPeriod(period);
  }

  void _openTransaction(ActivityEntry entry) {
    Navigator.pushNamed(
      context,
      AppRouteNames.transactionDetail,
      arguments: TransactionDetailRouteArgs(id: entry.walletId, txHash: entry.tx.transactionHash),
    );
  }

  bool _matches(ActivityEntry entry) => switch (_filter) {
    _ActivityFilter.all => true,
    _ActivityFilter.received => entry.kind == ActivityKind.received,
    _ActivityFilter.sent => entry.kind == ActivityKind.sent,
    _ActivityFilter.organized => entry.kind == ActivityKind.organized,
  };

  /// 막대를 누르면 그 칸의 첫 거래 날짜로 목록을 스크롤하고 막대를 강조한다.
  void _onBarTap(int index, List<HomeDailyActivity> structure, List<ActivityEntry> visible) {
    final next = _selectedBar == index ? null : index;
    setState(() => _selectedBar = next);
    if (next == null) return;
    final target = visible.where((entry) => ActivityDetailMath.barIndexOf(structure, entry.time) == index);
    if (target.isEmpty) return;
    final key = _dateKeys[ActivityDetailMath.dayOf(target.first.time)];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final keyContext = key?.currentContext;
      if (keyContext == null || !mounted) return;
      Scrollable.ensureVisible(
        keyContext,
        alignment: 0.1,
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    });
  }

  String _text(int sats) => vm.data.unit.displayBitcoinAmount(sats, withUnit: true);

  String _dateLabel(DateTime day) {
    final now = vm.data.now;
    return day.year == now.year
        ? t.transaction_activity_screen.date_header(month: day.month, day: day.day)
        : t.transaction_activity_screen.date_header_year(year: day.year, month: day.month, day: day.day);
  }

  String _scopeLabel(List<({int id, String name})> wallets) {
    final allCount = vm.data.wallets.length;
    if (wallets.length == 1) return wallets.first.name;
    if (wallets.length == allCount) return t.transaction_activity_screen.all_wallets;
    return t.transaction_activity_screen.wallet_count(count: wallets.length);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final appBar = CoconutAppBar.build(
          context: context,
          backgroundColor: colors.homeBackground,
          title: t.hodl_insights.transaction_activity,
        );
        final data = vm.data;
        final period = vm.activityPeriod;
        final structure = vm.activityBars;
        final ids = UtxoSummaryDetailMath.walletsInScope(data.wallets.map((wallet) => wallet.id), vm.walletIds);
        final names = {for (final wallet in data.wallets) wallet.id: wallet.name};
        final wallets = [for (final id in ids) (id: id, name: names[id] ?? '')];
        final now = data.now;
        final start = structure.bars.isEmpty ? now : structure.bars.first.day;

        // 범위 안 모든 거래(기간 무관)에서 기간 안 거래를 가른다. 빈 상태 문구가 마지막 거래일을 알아야 해서다.
        final all = ActivityDetailMath.entries(
          wallets: wallets,
          records: {for (final id in ids) id: data.transactionRecordsOf(id)},
          start: DateTime.fromMillisecondsSinceEpoch(0),
          end: DateTime(now.year + 100),
        );
        final inPeriod = [
          for (final entry in all)
            if (entry.isPending || (!entry.time.isBefore(start) && !entry.time.isAfter(now))) entry,
        ];
        final bars = ActivityDetailMath.bars(structure.bars, inPeriod);
        final totals = ActivityDetailMath.totals(inPeriod);
        final visible = inPeriod.where(_matches).toList();

        final scope = '${_scopeLabel(wallets)} · ${formatHomeShortDate(start)} ~ ${formatHomeShortDate(now)}';
        return Scaffold(
          backgroundColor: colors.homeBackground,
          appBar: appBar,
          body: SafeArea(
            top: false,
            bottom: false,
            child: ListView(
              key: const Key('transaction-activity-detail-list'),
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                  child: Text(
                    scope,
                    key: const Key('transaction-activity-detail-scope'),
                    style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
                  ),
                ),
                Hero(
                  tag: widget.heroTag,
                  flightShuttleBuilder: walletBalanceHistoryFlight,
                  child: Material(
                    key: const Key('transaction-activity-detail-chart-card'),
                    color: colors.homeSurface,
                    borderRadius: BorderRadius.circular(20),
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: _ChartCard(
                        period: period,
                        onPeriod: _selectPeriod,
                        bars: bars,
                        monthly: structure.monthly,
                        rangeEnd: now,
                        selected: _selectedBar,
                        onBarTap: (index) => _onBarTap(index, structure.bars, visible),
                      ),
                    ),
                  ),
                ),
                CoconutLayout.spacing_400h,
                ..._body(
                  loading: vm.isLoading,
                  period: period,
                  all: all,
                  inPeriod: inPeriod,
                  visible: visible,
                  totals: totals,
                  multiWallet: wallets.length > 1,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _body({
    required bool loading,
    required HomeWidgetPeriod period,
    required List<ActivityEntry> all,
    required List<ActivityEntry> inPeriod,
    required List<ActivityEntry> visible,
    required ActivityDetailTotals totals,
    required bool multiWallet,
  }) {
    final copy = t.transaction_activity_screen;
    if (loading) {
      return [
        _Card(
          cardKey: const Key('transaction-activity-detail-loading-summary'),
          child: _SkeletonBlock(title: copy.summary_title, lines: 5),
        ),
        CoconutLayout.spacing_400h,
        _Card(
          cardKey: const Key('transaction-activity-detail-loading-list'),
          child: _SkeletonBlock(title: copy.list_title, lines: 4),
        ),
      ];
    }
    if (all.isEmpty) {
      return [
        _Card(
          cardKey: const Key('transaction-activity-detail-empty-wallets'),
          child: _EmptyMessage(title: copy.empty_no_transactions),
        ),
      ];
    }
    if (inPeriod.isEmpty) {
      // 마지막 거래는 확인된 거래 중 가장 최근. 대기 중 거래가 있으면 위에서 이미 기간 안에 들어온다.
      final last = all.first;
      final canWiden = period != HomeWidgetPeriod.all;
      return [
        _Card(
          cardKey: const Key('transaction-activity-detail-empty-period'),
          child: Column(
            children: [
              _EmptyMessage(
                title: copy.empty_period_title(date: _dateLabel(ActivityDetailMath.dayOf(last.time))),
                description: copy.empty_period_description,
              ),
              if (canWiden) ...[
                CoconutLayout.spacing_400h,
                _PrimaryButton(
                  key: const Key('transaction-activity-widen-period'),
                  label: copy.widen_period,
                  onPressed: () => _selectPeriod(HomeWidgetPeriod.values[period.index + 1]),
                ),
              ],
            ],
          ),
        ),
      ];
    }
    final groups = ActivityDetailMath.groupByDay(visible);
    return [
      _Card(
        cardKey: const Key('transaction-activity-detail-summary'),
        child: _SummaryCard(totals: totals, textOf: _text, dateLabelOf: _dateLabel, onOpen: _openTransaction),
      ),
      CoconutLayout.spacing_400h,
      _Card(
        cardKey: const Key('transaction-activity-detail-list-card'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              copy.list_title,
              style: CoconutTypography.body1_16_Bold.copyWith(color: context.coconutColors.primaryText),
            ),
            CoconutLayout.spacing_300h,
            _FilterRow(selected: _filter, onSelected: (filter) => setState(() => _filter = filter)),
            CoconutLayout.spacing_200h,
            if (groups.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    copy.empty_filter(type: _filterLabel(_filter)),
                    key: const Key('transaction-activity-detail-empty-filter'),
                    style: CoconutTypography.body3_12.copyWith(color: context.coconutColors.secondaryText),
                  ),
                ),
              ),
            for (final group in groups) ...[
              Padding(
                key: _dateKeys.putIfAbsent(group.day, GlobalKey.new),
                padding: const EdgeInsets.fromLTRB(0, 12, 0, 4),
                child: Text(
                  _dateLabel(group.day),
                  style: CoconutTypography.body3_12.copyWith(color: context.coconutColors.secondaryText),
                ),
              ),
              for (final entry in group.entries)
                _EntryRow(entry: entry, showWallet: multiWallet, textOf: _text, onTap: () => _openTransaction(entry)),
            ],
          ],
        ),
      ),
    ];
  }
}

String _filterLabel(_ActivityFilter filter) => switch (filter) {
  _ActivityFilter.all => t.transaction_activity_screen.filter_all,
  _ActivityFilter.received => t.transaction_activity_screen.filter_received,
  _ActivityFilter.sent => t.transaction_activity_screen.filter_sent,
  _ActivityFilter.organized => t.transaction_activity_screen.filter_organized,
};

String _kindLabel(ActivityKind kind) => switch (kind) {
  ActivityKind.received => t.transaction_activity_screen.filter_received,
  ActivityKind.sent => t.transaction_activity_screen.filter_sent,
  ActivityKind.organized => t.transaction_activity_screen.filter_organized,
  ActivityKind.internalTransfer => t.transaction_activity_screen.internal_transfer,
};

class _Card extends StatelessWidget {
  final Widget child;
  final Key? cardKey;

  const _Card({required this.child, this.cardKey});

  @override
  Widget build(BuildContext context) => Container(
    key: cardKey,
    width: double.infinity,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(color: context.coconutColors.homeSurface, borderRadius: BorderRadius.circular(20)),
    child: child,
  );
}

class _EmptyMessage extends StatelessWidget {
  final String title;
  final String? description;

  const _EmptyMessage({required this.title, this.description});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: CoconutTypography.body2_14_Bold.copyWith(color: colors.primaryText),
            ),
            if (description != null) ...[
              CoconutLayout.spacing_200h,
              Text(
                description!,
                textAlign: TextAlign.center,
                style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback onPressed;

  const _PrimaryButton({super.key, required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return ShrinkAnimationButton(
      onPressed: onPressed,
      defaultColor: colors.primaryText,
      borderRadius: 28,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 14),
        alignment: Alignment.center,
        child: Text(label, style: CoconutTypography.body2_14_Bold.copyWith(color: colors.background)),
      ),
    );
  }
}

class _SkeletonBlock extends StatelessWidget {
  final String title;
  final int lines;

  const _SkeletonBlock({required this.title, required this.lines});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: CoconutTypography.body1_16_Bold.copyWith(color: colors.primaryText)),
        for (var i = 0; i < lines; i++)
          Container(
            height: 24,
            margin: const EdgeInsets.only(top: 16),
            decoration: BoxDecoration(color: colors.divider, borderRadius: BorderRadius.circular(8)),
          ),
      ],
    );
  }
}

/// 기간 칩 + 막대 차트 + 범례. 막대를 누르면 [onBarTap].
class _ChartCard extends StatelessWidget {
  static const chartHeight = 140.0;
  static const _barWidth = 7.0;

  final HomeWidgetPeriod period;
  final ValueChanged<HomeWidgetPeriod> onPeriod;
  final List<HomeDailyActivity> bars;
  final bool monthly;
  final DateTime rangeEnd;
  final int? selected;
  final ValueChanged<int> onBarTap;

  const _ChartCard({
    required this.period,
    required this.onPeriod,
    required this.bars,
    required this.monthly,
    required this.rangeEnd,
    required this.selected,
    required this.onBarTap,
  });

  String _label(DateTime day) => monthly ? formatHomeMonth(day) : formatHomeShortDate(day);

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final maxCount = math.max(
      1,
      bars.fold<int>(0, (max, bar) => math.max(max, math.max(bar.received, math.max(bar.sent, bar.organized)))),
    );
    final receivedColor = colors.receivingColor;
    final sentColor = colors.sendingColor;
    final organizedColor = colors.secondaryText;

    Widget bar(int count, Color color, Key key) => Container(
      key: key,
      width: _barWidth,
      height: count == 0 ? 0 : math.max(4.0, chartHeight * count / maxCount),
      decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.vertical(top: Radius.circular(3))),
    );

    // 막대가 많아도 겹치지 않게 날짜 글자는 처음·가운데·끝 세 개만 둔다.
    final labelDays = bars.isEmpty ? <DateTime>[] : {bars.first.day, bars[bars.length ~/ 2].day}.toList();
    final lastLabel = bars.isEmpty ? null : (monthly ? bars.last.day : rangeEnd);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          // 12pt 칸을 쓰는 칩. 인사이트의 기간 칩(10pt)은 쓰지 않는다.
          child: HomeSegmentChips(
            selected: period.index,
            items: [
              for (final value in HomeWidgetPeriod.values)
                (key: Key('transaction-activity-detail-period-${value.name}'), label: homePeriodLabel(value)),
            ],
            onSelected: (index) => onPeriod(HomeWidgetPeriod.values[index]),
            backgroundColor: colors.homeBackground,
          ),
        ),
        CoconutLayout.spacing_400h,
        Semantics(
          label: t.transaction_activity_screen.chart_label,
          child: SizedBox(
            height: chartHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (index, day) in bars.indexed)
                  Expanded(
                    child: GestureDetector(
                      key: Key('transaction-activity-detail-bar-$index'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onBarTap(index),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: selected == index ? colors.homeBackground : Colors.transparent,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            bar(day.received, receivedColor, Key('transaction-activity-detail-bar-$index-received')),
                            const SizedBox(width: 2),
                            bar(day.sent, sentColor, Key('transaction-activity-detail-bar-$index-sent')),
                            const SizedBox(width: 2),
                            bar(day.organized, organizedColor, Key('transaction-activity-detail-bar-$index-organized')),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Container(height: 1, color: colors.divider),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final day in labelDays)
              Text(_label(day), style: CoconutTypography.body3_12_Number.copyWith(color: colors.tertiaryText)),
            if (lastLabel != null)
              Text(_label(lastLabel), style: CoconutTypography.body3_12_Number.copyWith(color: colors.tertiaryText)),
          ],
        ),
        CoconutLayout.spacing_400h,
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _LegendDot(color: receivedColor, label: t.home_widgets.received),
            _LegendDot(color: sentColor, label: t.home_widgets.sent),
            _LegendDot(color: organizedColor, label: t.home_widgets.organized),
          ],
        ),
      ],
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 9, height: 9, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
      const SizedBox(width: 6),
      Text(label, style: CoconutTypography.body3_12.copyWith(color: context.coconutColors.secondaryText)),
    ],
  );
}

class _SummaryCard extends StatelessWidget {
  final ActivityDetailTotals totals;
  final String Function(int sats) textOf;
  final String Function(DateTime day) dateLabelOf;
  final ValueChanged<ActivityEntry> onOpen;

  const _SummaryCard({required this.totals, required this.textOf, required this.dateLabelOf, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final copy = t.transaction_activity_screen;
    Widget divider() => Container(height: 1, color: colors.divider);
    Widget line({required Widget label, required String value, Key? valueKey}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          label,
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              key: valueKey,
              textAlign: TextAlign.right,
              style: CoconutTypography.body2_14_Number.copyWith(color: colors.primaryText),
            ),
          ),
        ],
      ),
    );
    Widget kindLabel(Color color, String text) => _LegendDot(color: color, label: text);
    // 거래가 없는 줄은 횟수만 보여 준다.
    String countAmount(int count, int sats) =>
        count == 0 ? copy.count_only(count: count) : copy.count_amount(count: count, amount: textOf(sats));

    final feeText =
        totals.feeSats == 0 && totals.unknownFeeCount > 0
            ? '-'
            : '${NumberFormat('#,###').format(totals.feeSats)} ${copy.unit_sat}';
    final rate = totals.averageFeeRate;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(copy.summary_title, style: CoconutTypography.body1_16_Bold.copyWith(color: colors.primaryText)),
        const SizedBox(height: 4),
        line(
          label: kindLabel(colors.receivingColor, copy.filter_received),
          value: countAmount(totals.receivedCount, totals.receivedSats),
          valueKey: const Key('transaction-activity-detail-received'),
        ),
        divider(),
        line(
          label: kindLabel(colors.sendingColor, copy.filter_sent),
          value: countAmount(totals.sentCount, totals.sentSats),
          valueKey: const Key('transaction-activity-detail-sent'),
        ),
        divider(),
        line(
          label: kindLabel(colors.secondaryText, copy.filter_organized),
          value: countAmount(totals.organizedCount, totals.organizedSats),
          valueKey: const Key('transaction-activity-detail-organized'),
        ),
        if (totals.internalCount > 0) ...[
          divider(),
          line(
            label: Text(
              copy.internal_transfer,
              style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText),
            ),
            value: countAmount(totals.internalCount, totals.internalSats),
            valueKey: const Key('transaction-activity-detail-internal'),
          ),
        ],
        const SizedBox(height: 20),
        Text(copy.fee_paid, style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText)),
        const SizedBox(height: 4),
        Text(
          feeText,
          key: const Key('transaction-activity-detail-fee'),
          style: CoconutTypography.heading3_21_Bold.copyWith(color: colors.primaryText),
        ),
        if (totals.unknownFeeCount > 0) ...[
          const SizedBox(height: 8),
          Text(
            copy.fee_unknown_note(count: totals.unknownFeeCount),
            key: const Key('transaction-activity-detail-fee-unknown'),
            style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText),
          ),
        ],
        const SizedBox(height: 8),
        line(
          label: Text(copy.average_fee_rate, style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText)),
          value: rate == null ? '-' : '${rate.toStringAsFixed(1)} ${copy.fee_rate_unit}',
          valueKey: const Key('transaction-activity-detail-fee-rate'),
        ),
        if (totals.largestReceived != null) ...[
          divider(),
          _LargestRow(
            key: const Key('transaction-activity-detail-largest-received'),
            label: copy.largest_received,
            entry: totals.largestReceived!,
            textOf: textOf,
            dateLabelOf: dateLabelOf,
            onOpen: onOpen,
          ),
        ],
        if (totals.largestSent != null) ...[
          divider(),
          _LargestRow(
            key: const Key('transaction-activity-detail-largest-sent'),
            label: copy.largest_sent,
            entry: totals.largestSent!,
            textOf: textOf,
            dateLabelOf: dateLabelOf,
            onOpen: onOpen,
          ),
        ],
      ],
    );
  }
}

class _LargestRow extends StatelessWidget {
  final String label;
  final ActivityEntry entry;
  final String Function(int sats) textOf;
  final String Function(DateTime day) dateLabelOf;
  final ValueChanged<ActivityEntry> onOpen;

  const _LargestRow({
    super.key,
    required this.label,
    required this.entry,
    required this.textOf,
    required this.dateLabelOf,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onOpen(entry),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText)),
            const SizedBox(width: 8),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    textOf(entry.sats),
                    style: CoconutTypography.body2_14_Number.copyWith(color: colors.primaryText),
                  ),
                  Text(
                    '${dateLabelOf(ActivityDetailMath.dayOf(entry.time))}  ›',
                    style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterRow extends StatelessWidget {
  final _ActivityFilter selected;
  final ValueChanged<_ActivityFilter> onSelected;

  const _FilterRow({required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final filter in _ActivityFilter.values)
          ShrinkAnimationButton(
            key: Key('transaction-activity-filter-${filter.name}'),
            onPressed: () => onSelected(filter),
            borderRadius: 24,
            defaultColor: filter == selected ? colors.primaryText : Colors.transparent,
            border: Border.all(color: filter == selected ? colors.primaryText : colors.divider),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                _filterLabel(filter),
                style: CoconutTypography.body3_12.copyWith(
                  color: filter == selected ? colors.background : colors.secondaryText,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _EntryRow extends StatelessWidget {
  final ActivityEntry entry;
  final bool showWallet;
  final String Function(int sats) textOf;
  final VoidCallback onTap;

  const _EntryRow({required this.entry, required this.showWallet, required this.textOf, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final copy = t.transaction_activity_screen;
    // 앱에 이미 있는 거래 아이콘을 쓴다. 내 지갑 간 이동은 전용 아이콘이 없어 정리와 같다.
    final status = switch (entry.kind) {
      ActivityKind.received => entry.isPending ? TransactionStatus.receiving : TransactionStatus.received,
      ActivityKind.sent => entry.isPending ? TransactionStatus.sending : TransactionStatus.sent,
      ActivityKind.organized ||
      ActivityKind.internalTransfer => entry.isPending ? TransactionStatus.selfsending : TransactionStatus.self,
    };
    final amount = switch (entry.kind) {
      ActivityKind.received => '+ ${textOf(entry.sats)}',
      ActivityKind.sent => '- ${textOf(entry.sats)}',
      _ => textOf(entry.sats),
    };
    final time = DateFormat('HH:mm').format(entry.time);
    final memo = entry.tx.memo;
    return GestureDetector(
      key: Key('transaction-activity-row-${entry.walletId}-${entry.tx.transactionHash}'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: colors.divider))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 아이콘 SVG에 원형 배경이 들어 있어 36 크기로 그대로 둔다.
            TransactionStatusGradientMask(
              enabled: status == TransactionStatus.self || status == TransactionStatus.selfsending,
              child: SvgPicture.asset(
                TransactionUtil.getStatusIconAsset(status),
                key: ValueKey('transaction-activity-icon-${status.name}'),
                width: 36,
                height: 36,
                colorFilter: ColorFilter.mode(switch (status) {
                  TransactionStatus.sent || TransactionStatus.sending => colors.sendingColor,
                  TransactionStatus.received || TransactionStatus.receiving => colors.receivingColor,
                  _ => colors.iconPrimary,
                }, BlendMode.srcIn),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    showWallet ? entry.walletName : _kindLabel(entry.kind),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: CoconutTypography.body2_14_Bold.copyWith(color: colors.primaryText),
                  ),
                  if (memo != null && memo.isNotEmpty)
                    Text(
                      memo,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText),
                    ),
                  Text(
                    showWallet ? '${_kindLabel(entry.kind)} · $time' : time,
                    style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
                  ),
                  if (entry.isPending || entry.isFeeUnknown)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          if (entry.isPending)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(
                                border: Border.all(color: colors.secondaryText),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                copy.pending,
                                style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText),
                              ),
                            ),
                          if (entry.isFeeUnknown)
                            Text(
                              copy.fee_unknown,
                              style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(amount, style: CoconutTypography.body2_14_Number.copyWith(color: colors.primaryText)),
          ],
        ),
      ),
    );
  }
}
