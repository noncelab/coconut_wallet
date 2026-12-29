import 'dart:math' as math;

import 'package:coconut_design_system/coconut_design_system.dart' show CoconutChip, CoconutTypography;
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/utils/legible_color_util.dart';
import 'package:coconut_wallet/utils/transaction_util.dart';
import 'package:coconut_wallet/widgets/common/icon/transaction_status_gradient_mask.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter/cupertino.dart';

/// 4×2: 최근 24시간 거래 목록
/// 4×2: 가장 최근 거래 세 건. 거래가 모자라면 남은 줄 자리를 비워 두고 안내 문구를 둔다.
class RecentTransactionsView extends StatelessWidget {
  static const defaultRows = 3;

  /// 보여 줄 줄 수. 높이는 부모가 정하고 줄은 그 높이를 나눠 씀
  final int rows;

  /// 상태 아이콘을 회색 한 가지로
  final bool monochrome;

  /// 줄마다 상태 아이콘 대신 쓸 아이콘, null이면 상태 아이콘
  final String? Function(HomeRecentTransaction tx)? iconPathOf;

  /// [iconPathOf] 아이콘을 칠하지 않고 제 색 그대로
  final bool iconKeepsColor;

  /// 줄마다 아이콘을 칠할 색, null이면 위 규칙대로
  final Color? Function(BuildContext context, HomeRecentTransaction tx)? iconColorOf;

  /// 줄마다 시각 옆에 붙일 말(예: 경로), null이면 시각만
  final String? Function(HomeRecentTransaction tx)? timeDetailOf;

  /// 줄마다 상태 이름 대신 쓸 말, null이면 받기 완료·보내기 완료 같은 기본 이름
  final String? Function(HomeRecentTransaction tx)? statusTextOf;

  final List<HomeRecentTransaction> transactions;
  final String Function(int sats) amountText;
  final DateTime now;
  final bool showAllTransactions;
  final bool showWalletName;
  final String? emptyMessage;
  final String? highlightedTxHash;
  final Animation<double>? highlightAnimation;
  final void Function(int walletId)? onTransactionTap;

  /// 지갑 하나만 보여 주는 곳(지갑 상세)에서 거래 자체를 열 때 쓴다. 있으면 [onTransactionTap]보다 먼저 쓴다.
  final void Function(HomeRecentTransaction tx)? onTransactionSelected;

  const RecentTransactionsView({
    super.key,
    required this.transactions,
    required this.amountText,
    required this.now,
    this.onTransactionTap,
    this.onTransactionSelected,
    this.showAllTransactions = false,
    this.showWalletName = true,
    this.emptyMessage,
    this.highlightedTxHash,
    this.highlightAnimation,
    this.rows = defaultRows,
    this.monochrome = false,
    this.iconPathOf,
    this.iconKeepsColor = false,
    this.iconColorOf,
    this.timeDetailOf,
    this.statusTextOf,
  });

  /// [rows]줄을 줄 높이 [rowHeight]로 그릴 때의 전체 높이
  static double heightFor(int rows, {double rowHeight = 66}) => 16 + rows * rowHeight + (rows - 1);

  Widget _highlightRow(BuildContext context, HomeRecentTransaction tx, Widget child) {
    final animation = highlightAnimation;
    if (highlightedTxHash == null || tx.txHash != highlightedTxHash || animation == null) return child;
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder:
          (context, child) => DecoratedBox(
            key: ValueKey('recent-transaction-highlight-${tx.txHash}'),
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              color: context.coconutColors.primaryText.withValues(
                alpha: 0.08 * Curves.easeInOut.transform(animation.value),
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: child,
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (showAllTransactions) return _buildAll(context);
    final shown = transactions
        .take(rows)
        .map((tx) => tx.txHash ?? '${tx.walletId}@${tx.time.toIso8601String()}')
        .join(',');
    return HomeWidgetCard(
      padding: const EdgeInsets.symmetric(vertical: 8),
      // 이전 목록이 다 사라진 뒤 새 목록이 나타나 겹쳐 보이지 않음
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        switchInCurve: const Interval(0.5, 1, curve: Curves.easeOut),
        switchOutCurve: const Interval(0.5, 1, curve: Curves.easeIn),
        layoutBuilder:
            (current, previous) =>
                Stack(fit: StackFit.passthrough, children: [...previous, if (current != null) current]),
        child: KeyedSubtree(
          key: ValueKey('recent-transactions-shown-$shown'),
          child:
              transactions.isEmpty
                  ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Center(key: const Key('recent-transactions-empty'), child: _emptyText(context)),
                  )
                  : _rows(context),
        ),
      ),
    );
  }

  Widget _emptyText(BuildContext context) => Text(
    emptyMessage ?? t.home_widgets.no_recent_transactions,
    textAlign: TextAlign.center,
    style: CoconutTypography.body3_12.copyWith(color: context.coconutColors.secondaryText),
  );

  Widget _buildAll(BuildContext context) {
    final colors = context.coconutColors;
    if (transactions.isEmpty) {
      return HomeWidgetCard(key: const Key('recent-transactions-empty'), child: Center(child: _emptyText(context)));
    }
    return SizedBox(
      height: 16 + transactions.length * 64 + transactions.length - 1,
      child: HomeWidgetCard(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, tx) in transactions.indexed) ...[
              if (index > 0)
                Container(margin: const EdgeInsets.symmetric(horizontal: 16), height: 1, color: colors.divider),
              _highlightRow(
                context,
                tx,
                _TransactionRow(
                  key: ValueKey('recent-transactions-row-$index'),
                  tx: tx,
                  amountText: amountText,
                  now: now,
                  showWalletName: showWalletName,
                  monochrome: monochrome,
                  iconPath: iconPathOf?.call(tx),
                  iconKeepsColor: iconKeepsColor,
                  iconColor: iconColorOf?.call(context, tx),
                  timeDetail: timeDetailOf?.call(tx),
                  statusText: statusTextOf?.call(tx),
                  height: 64,
                  onTap:
                      onTransactionSelected != null
                          ? () => onTransactionSelected!(tx)
                          : onTransactionTap == null
                          ? null
                          : () => onTransactionTap!(tx.walletId),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _rows(BuildContext context) {
    final colors = context.coconutColors;
    final shown = transactions.take(rows).toList();
    final emptyRows = rows - shown.length;
    Widget divider() => Container(margin: const EdgeInsets.symmetric(horizontal: 16), height: 1, color: colors.divider);
    return LayoutBuilder(
      builder: (context, constraints) {
        final rowHeight = (constraints.maxHeight - (rows - 1)) / rows;
        return Column(
          key: const Key('recent-transactions-list'),
          children: [
            for (final (index, tx) in shown.indexed) ...[
              if (index > 0) divider(),
              _highlightRow(
                context,
                tx,
                _TransactionRow(
                  key: ValueKey('recent-transactions-row-$index'),
                  tx: tx,
                  amountText: amountText,
                  now: now,
                  showWalletName: showWalletName,
                  monochrome: monochrome,
                  iconPath: iconPathOf?.call(tx),
                  iconKeepsColor: iconKeepsColor,
                  iconColor: iconColorOf?.call(context, tx),
                  timeDetail: timeDetailOf?.call(tx),
                  statusText: statusTextOf?.call(tx),
                  height: rowHeight,
                  onTap:
                      onTransactionSelected != null
                          ? () => onTransactionSelected!(tx)
                          : onTransactionTap == null
                          ? null
                          : () => onTransactionTap!(tx.walletId),
                ),
              ),
            ],
            if (emptyRows > 0) ...[
              divider(),
              SizedBox(
                key: const Key('recent-transactions-waiting'),
                height: rowHeight * emptyRows + (emptyRows - 1),
                child: Center(
                  child: Text(
                    t.home_widgets.waiting_for_transactions,
                    textAlign: TextAlign.center,
                    style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _TransactionRow extends StatelessWidget {
  final HomeRecentTransaction tx;
  final String Function(int sats) amountText;
  final DateTime now;
  final double height;
  final bool showWalletName;
  final VoidCallback? onTap;
  final bool monochrome;
  final String? iconPath;
  final String? timeDetail;
  final String? statusText;
  final bool iconKeepsColor;
  final Color? iconColor;

  const _TransactionRow({
    super.key,
    required this.tx,
    required this.amountText,
    required this.now,
    required this.height,
    this.showWalletName = true,
    this.monochrome = false,
    this.iconPath,
    this.iconKeepsColor = false,
    this.iconColor,
    this.timeDetail,
    this.statusText,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final sign = tx.amount > 0 ? '+ ' : (tx.amount < 0 ? '- ' : '');
    final status =
        tx.status ??
        switch (tx.type) {
          TransactionType.received => TransactionStatus.received,
          TransactionType.sent => TransactionStatus.sent,
          _ => TransactionStatus.self,
        };
    final statusText =
        this.statusText ??
        switch (status) {
          TransactionStatus.received => t.status_received,
          TransactionStatus.receiving => t.status_receiving,
          TransactionStatus.sent || TransactionStatus.self => t.status_sent,
          TransactionStatus.sending || TransactionStatus.selfsending => t.status_sending,
        };
    final statusStyle = CoconutTypography.body3_12.copyWith(color: colors.primaryText, height: 1);
    final statusText0 = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(statusText, maxLines: 1, softWrap: false, style: statusStyle),
    );
    final payjoinChip = Transform.translate(
      offset: const Offset(0, -1),
      child: CoconutChip(
        key: const ValueKey('recent-transactions-payjoin'),
        color: colors.surfaceInfoChip,
        borderColor: colors.surfaceInfoChip,
        label: t.payjoin.tx.badge,
        labelSize: 10,
        labelColor: colors.primaryText,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        minWidth: 0,
      ),
    );

    /// 상태 글자는 자르지 않고 줄 너비의 60%까지 쓰며 넘치면 줄인다, 자리가 모자라면 페이조인 칩을 뺀다
    Widget statusRow(Widget Function(Widget label) leading, Widget trailing, double maxWidth) {
      final scaler = MediaQuery.textScalerOf(context);
      final textWidth = _textWidth(statusText, statusStyle, scaler);
      final chipWidth = _textWidth(t.payjoin.tx.badge, CoconutTypography.caption_10, scaler) + 18;
      final withChip = tx.isPayjoin && textWidth + 4 + chipWidth <= maxWidth * 0.6;
      final label =
          withChip
              ? Row(mainAxisSize: MainAxisSize.min, children: [statusText0, const SizedBox(width: 4), payjoinChip])
              : statusText0;
      return Row(
        children: [
          ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth * 0.6), child: leading(label)),
          const SizedBox(width: 8),
          Expanded(child: trailing),
        ],
      );
    }

    final amountLabel = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Text(
        '$sign${amountText(tx.amount.abs())}',
        style: CoconutTypography.body2_14_NumberBold.copyWith(
          color: colors.primaryText,
          height: 1,
          decoration: tx.failed ? TextDecoration.lineThrough : null,
          decorationColor: colors.primaryText,
          decorationThickness: 2,
        ),
      ),
    );
    final time = formatHomeDateTime(tx.time, now);
    final timeLabel = Text(
      timeDetail == null ? time : '$time · $timeDetail',
      style: CoconutTypography.caption_10.copyWith(color: colors.tertiaryText, height: 1),
    );
    final row = SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            TransactionStatusGradientMask(
              enabled: !monochrome && (status == TransactionStatus.self || status == TransactionStatus.selfsending),
              child: SvgPicture.asset(
                iconPath ?? TransactionUtil.getStatusIconAsset(status),
                key: ValueKey('recent-transactions-icon-${status.name}'),
                fit: BoxFit.fill,
                width: 30,
                height: 30,
                colorFilter:
                    iconColor != null
                        ? ColorFilter.mode(iconColor!, BlendMode.srcIn)
                        : iconKeepsColor && iconPath != null
                        ? null
                        : monochrome
                        ? monochromeIconFilter(colors.secondaryText)
                        : ColorFilter.mode(switch (status) {
                          TransactionStatus.sent || TransactionStatus.sending => colors.sendingColor,
                          TransactionStatus.received || TransactionStatus.receiving => colors.receivingColor,
                          _ => colors.iconPrimary,
                        }, BlendMode.srcIn),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child:
                  showWalletName
                      ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          LayoutBuilder(
                            builder:
                                (context, constraints) =>
                                    statusRow((label) => label, amountLabel, constraints.maxWidth),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              timeLabel,
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  tx.walletName,
                                  maxLines: 1,
                                  textAlign: TextAlign.right,
                                  overflow: TextOverflow.ellipsis,
                                  style: CoconutTypography.caption_10.copyWith(color: colors.secondaryText, height: 1),
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                      : LayoutBuilder(
                        builder:
                            (context, constraints) => statusRow(
                              (label) => Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [label, const SizedBox(height: 2), timeLabel],
                              ),
                              amountLabel,
                              constraints.maxWidth,
                            ),
                      ),
            ),
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return HomePressableRow(onTap: onTap!, child: row);
  }
}

/// 4×2: 일별 받기·보내기·정리 횟수
class TransactionActivityView extends StatelessWidget {
  final List<HomeDailyActivity> days;
  final DateTime? rangeEnd;

  /// 막대 하나가 한 달이면 날짜 대신 달 이름을 쓴다.
  final bool monthly;

  /// 받기·보내기·정리 칸의 건수 아래에 붙이는 수량. 없으면 건수만 보인다.
  final List<String>? amountTexts;

  /// 호들 인사이트용: 기간 글자 없이, 막대는 카드 없이 그리고 요약만 카드에 담는다.
  final bool detailed;

  /// 처음 화면을 열 때 막대와 요약 숫자를 함께 채우는 비율.
  final double reveal;

  /// 호들 인사이트에서 기간 변경 시 막대 높이를 자연스럽게 전환한다.
  final bool animateChanges;

  const TransactionActivityView({
    super.key,
    required this.days,
    this.rangeEnd,
    this.monthly = false,
    this.amountTexts,
    this.detailed = false,
    this.reveal = 1,
    this.animateChanges = false,
  });

  static const double detailedChartHeight = 84;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final received = days.fold<int>(0, (sum, day) => sum + day.received);
    final sent = days.fold<int>(0, (sum, day) => sum + day.sent);
    final organized = days.fold<int>(0, (sum, day) => sum + day.organized);
    final maxCount = math.max(
      1,
      days
          .map((day) => math.max(day.received, math.max(day.sent, day.organized)))
          .fold<int>(0, (a, b) => math.max(a, b)),
    );
    final range =
        days.isEmpty
            ? ''
            : '${formatHomeShortDate(days.first.day)} ~ ${formatHomeShortDate(rangeEnd ?? days.last.day)}';
    final receivedColor = colors.receivingColor;
    final sentColor = colors.sendingColor;
    final organizedColor = colors.secondaryText;
    final isEmpty = received + sent + organized == 0;
    Widget barsRow() => Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final (index, day) in days.indexed)
          Expanded(
            child: Column(
              children: [
                Expanded(
                  child: Row(
                    key: ValueKey('transaction-activity-bars-$index'),
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      _Bar(
                        count: day.received,
                        max: maxCount,
                        color: receivedColor,
                        reveal: reveal,
                        barKey: ValueKey('transaction-activity-bar-$index-received'),
                        animateChanges: animateChanges,
                      ),
                      _Bar(
                        count: day.sent,
                        max: maxCount,
                        color: sentColor,
                        reveal: reveal,
                        barKey: ValueKey('transaction-activity-bar-$index-sent'),
                        animateChanges: animateChanges,
                      ),
                      _Bar(
                        count: day.organized,
                        max: maxCount,
                        color: organizedColor,
                        reveal: reveal,
                        barKey: ValueKey('transaction-activity-bar-$index-organized'),
                        animateChanges: animateChanges,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    monthly ? formatHomeMonth(day.day) : formatHomeShortDate(day.day),
                    maxLines: 1,
                    style: CoconutTypography.caption_10_Number.copyWith(color: colors.tertiaryText),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    Widget legend() => IntrinsicHeight(
      key: const Key('transaction-activity-legend'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Legend(
            color: receivedColor,
            label: t.home_widgets.received,
            count: (received * reveal).round(),
            amount: amountTexts?[0],
            countKey: const Key('transaction-activity-count-received'),
            amountKey: const Key('transaction-activity-amount-received'),
          ),
          Container(key: const ValueKey('transaction-activity-legend-divider-0'), width: 1, color: colors.divider),
          _Legend(
            color: sentColor,
            label: t.home_widgets.sent,
            count: (sent * reveal).round(),
            amount: amountTexts?[1],
            countKey: const Key('transaction-activity-count-sent'),
            amountKey: const Key('transaction-activity-amount-sent'),
          ),
          Container(key: const ValueKey('transaction-activity-legend-divider-1'), width: 1, color: colors.divider),
          _Legend(
            color: organizedColor,
            label: t.home_widgets.organized,
            count: (organized * reveal).round(),
            amount: amountTexts?[2],
            countKey: const Key('transaction-activity-count-organized'),
            amountKey: const Key('transaction-activity-amount-organized'),
          ),
        ],
      ),
    );
    if (detailed) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            key: const Key('transaction-activity-chart'),
            height: detailedChartHeight,
            child:
                isEmpty
                    ? Center(
                      child: Text(
                        t.home_widgets.no_period_transactions,
                        textAlign: TextAlign.center,
                        style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText),
                      ),
                    )
                    : barsRow(),
          ),
          const SizedBox(height: 16),
          Container(
            key: const Key('transaction-activity-summary'),
            padding: const EdgeInsets.symmetric(vertical: 16),
            decoration: BoxDecoration(color: HomeCardSurface.of(context), borderRadius: BorderRadius.circular(20)),
            child: legend(),
          ),
        ],
      );
    }
    if (isEmpty) {
      return HomeWidgetCard(
        key: const Key('transaction-activity-empty'),
        child: Column(
          children: [
            SizedBox(
              height: kHomeWidgetHeaderHeight,
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(range, style: CoconutTypography.caption_10_Number.copyWith(color: colors.tertiaryText)),
              ),
            ),
            Expanded(
              child: Center(
                child: Text(
                  t.home_widgets.no_period_transactions,
                  textAlign: TextAlign.center,
                  style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return HomeWidgetCard(
      child: Column(
        children: [
          SizedBox(
            height: kHomeWidgetHeaderHeight,
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(range, style: CoconutTypography.caption_10_Number.copyWith(color: colors.tertiaryText)),
            ),
          ),
          Expanded(child: barsRow()),
          const SizedBox(height: 8),
          legend(),
        ],
      ),
    );
  }
}

class _Bar extends StatefulWidget {
  final int count;
  final int max;
  final Color color;
  final double reveal;
  final Key? barKey;
  final bool animateChanges;

  const _Bar({
    required this.count,
    required this.max,
    required this.color,
    required this.reveal,
    required this.animateChanges,
    this.barKey,
  });

  @override
  State<_Bar> createState() => _BarState();
}

class _BarState extends State<_Bar> {
  static const double _width = 4;
  static const double _margin = 1;
  bool _animateChange = false;

  @override
  void didUpdateWidget(covariant _Bar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 진입 시에는 바깥 reveal 애니메이션을 그대로 따르고, 이후 값 변경만 보간한다.
    _animateChange = widget.animateChanges && oldWidget.reveal >= 1 && widget.reveal >= 1;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final height =
            widget.count == 0 ? 0.0 : math.max(2, constraints.maxHeight * widget.count / widget.max) * widget.reveal;
        final animate =
            _animateChange && !MediaQuery.disableAnimationsOf(context) && !MediaQuery.accessibleNavigationOf(context);
        return TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: height),
          duration: Duration(milliseconds: animate ? 400 : 0),
          curve: Curves.easeInOutCubic,
          builder:
              (context, value, _) => Container(
                key: widget.barKey,
                width: _width,
                margin: const EdgeInsets.symmetric(horizontal: _margin),
                height: value,
                decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(2)),
              ),
        );
      },
    );
  }
}

class _Legend extends StatelessWidget {
  final Color color;
  final String label;
  final int count;
  final String? amount;
  final Key? countKey;
  final Key? amountKey;

  const _Legend({
    required this.color,
    required this.label,
    required this.count,
    this.amount,
    this.countKey,
    this.amountKey,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Expanded(
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CoconutTypography.caption_10.copyWith(color: colors.secondaryText),
                ),
              ),
            ],
          ),
          Text(
            '$count',
            key: countKey,
            style: CoconutTypography.body1_16_NumberBold.copyWith(color: colors.primaryText),
          ),
          if (amount != null)
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                amount!,
                key: amountKey,
                maxLines: 1,
                style: CoconutTypography.caption_10_Number.copyWith(color: colors.secondaryText),
              ),
            ),
        ],
      ),
    );
  }
}

/// 2×2: 목표 수량 대비 잔액
class SavingsGoalView extends StatelessWidget {
  final HomeSavingsGoal? goal;
  final String Function(int sats) amountText;

  const SavingsGoalView({super.key, required this.goal, required this.amountText});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final goal = this.goal;
    return HomeWidgetCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HomeWidgetHeader(
            iconPath: FeatureWidgetIconPath.bullseyeArrow,
            iconKey: const Key('savings-goal-icon'),
            title: t.home_widgets.savings_goal,
            style: CoconutTypography.body3_12_Bold,
          ),
          const SizedBox(height: 8),
          if (goal == null)
            Expanded(
              key: const Key('savings-goal-empty'),
              child: Center(
                child: Text(
                  t.home_widgets.no_savings_goal,
                  textAlign: TextAlign.center,
                  style: CoconutTypography.caption_10.copyWith(color: colors.secondaryText),
                ),
              ),
            )
          else ...[
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${amountText(goal.balance)}\n/ ${amountText(goal.target)}',
                    style: CoconutTypography.body2_14_NumberBold.copyWith(color: colors.primaryText),
                  ),
                ),
              ),
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 8,
                child: Stack(
                  children: [
                    Container(color: colors.surfaceMuted),
                    FractionallySizedBox(
                      key: const Key('goal-progress-fill'),
                      widthFactor: goal.progress,
                      child: Container(
                        decoration: BoxDecoration(color: colors.success, borderRadius: BorderRadius.circular(4)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(goal.percentText, style: CoconutTypography.caption_10_NumberBold.copyWith(color: colors.primaryText)),
          ],
        ],
      ),
    );
  }
}

/// 2×2: UTXO 개수와 금액 구간 분포
class UtxoStatusView extends StatelessWidget {
  static const bucketLabels = ['≥ 0.1', '0.01 ~ 0.1', '0.001 ~ 0.01', '< 0.001'];

  final HomeUtxoBuckets buckets;
  final List<Color> bucketColors;

  const UtxoStatusView({super.key, required this.buckets, required this.bucketColors});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final total = buckets.total;
    const tabular = [FontFeature.tabularFigures()];
    return HomeWidgetCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HomeWidgetHeader(
            iconPath: FeatureWidgetIconPath.coinStack,
            iconKey: const Key('utxo-status-icon'),
            title: t.home_widgets.utxo_count(count: total),
            style: CoconutTypography.body2_14_Bold,
          ),
          const SizedBox(height: 14),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const dotSize = 8.0;
                const dotGap = 8.0;
                const columnGap = 8.0;
                final labelStyle = CoconutTypography.caption_10.copyWith(
                  color: colors.secondaryText,
                  fontFeatures: tabular,
                );
                final countStyle = CoconutTypography.body3_12.copyWith(
                  color: colors.primaryText,
                  fontFeatures: tabular,
                );
                final counts = [
                  for (var i = 0; i < bucketLabels.length; i++)
                    '${buckets.counts[i]} (${total == 0 ? 0 : (buckets.counts[i] * 100 / total).toStringAsFixed(1)}%)',
                ];
                double widest(List<String> texts, TextStyle style) =>
                    texts
                        .map((text) => measureHomeText(context, text, style))
                        .fold<double>(0, (a, b) => a > b ? a : b)
                        .ceilToDouble();
                final labelWidth = widest(bucketLabels, labelStyle);
                final countWidth = widest(counts, countStyle);
                final needed = dotSize + dotGap + labelWidth + columnGap + countWidth;
                final scale = needed > constraints.maxWidth ? constraints.maxWidth / needed : 1.0;
                final rows = Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (var i = 0; i < bucketLabels.length; i++)
                      Row(
                        key: ValueKey('utxo-status-bucket-$i'),
                        children: [
                          Container(
                            width: dotSize,
                            height: dotSize,
                            decoration: BoxDecoration(
                              color: legibleOn(bucketColors[i], colors.homeSurface),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: dotGap),
                          SizedBox(
                            width: labelWidth,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(bucketLabels[i], maxLines: 1, style: labelStyle),
                            ),
                          ),
                          const SizedBox(width: columnGap),
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text(counts[i], maxLines: 1, style: countStyle),
                            ),
                          ),
                        ],
                      ),
                  ],
                );
                return FittedBox(
                  fit: BoxFit.contain,
                  alignment: Alignment.centerLeft,
                  child: SizedBox(
                    width: constraints.maxWidth / scale,
                    height: constraints.maxHeight / scale,
                    child: rows,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

double _textWidth(String text, TextStyle style, TextScaler scaler) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
  )..layout();
  final width = painter.width.ceilToDouble();
  painter.dispose();
  return width;
}

/// 모노크롬 아이콘에서 이만큼 아래의 불투명도를 깎아 반투명 원 채움을 카드 바탕에 가깝게. 테두리·그림은 그대로
const _monochromeFillCut = 0.06;

double monochromeIconAlpha(double alpha) =>
    ((alpha - _monochromeFillCut) / (1 - _monochromeFillCut)).clamp(0, 1).toDouble();

/// [color] 한 색으로 칠하면서 [monochromeIconAlpha]로 불투명도를 바꿈
ColorFilter monochromeIconFilter(Color color) {
  final scale = color.a / (1 - _monochromeFillCut);
  return ColorFilter.matrix(<double>[
    0, 0, 0, 0, color.r * 255, //
    0, 0, 0, 0, color.g * 255,
    0, 0, 0, 0, color.b * 255,
    0, 0, 0, scale, -_monochromeFillCut * scale * 255,
  ]);
}
