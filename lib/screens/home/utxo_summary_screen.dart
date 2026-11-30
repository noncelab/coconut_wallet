import 'package:coconut_design_system/coconut_design_system.dart' show CoconutLayout, CoconutTypography;
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/utxo_summary_fee_view_model.dart';
import 'package:coconut_wallet/screens/home/wallet_balance_history_screen.dart' show walletBalanceHistoryFlight;
import 'package:coconut_wallet/services/home/utxo_spend_estimator.dart';
import 'package:coconut_wallet/services/home/utxo_summary_detail_math.dart';
import 'package:coconut_wallet/services/home/wallet_balance_detail_math.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/activity_widget_views.dart' show UtxoStatusView;
import 'package:coconut_wallet/widgets/features/home/widgets/home_segment_chips.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/utxo_summary_view.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

/// 상세 화면의 상단 요약 카드와 인사이트 'UTXO 요약' 카드를 잇는 Hero 태그.
/// 인사이트를 홈 위젯에서 열었으면 그 카드의 태그를 그대로 쓴다.
const utxoSummaryHeroTag = 'hodl-utxo-summary';

/// UTXO 요약 상세: 구간 분포, 쓰는 데 드는 비용, 보유 기간, 태그, 작은 UTXO 합치기.
/// 계산은 [UtxoSummaryDetailMath]에 있고 이 화면은 데이터를 모아 보여 주기만 한다.
class UtxoSummaryScreen extends StatefulWidget {
  static const routeName = '/utxo-summary';

  final HodlInsightsViewModel viewModel;
  final Object heroTag;

  /// 테스트에서 추천 수수료 조회를 바꿔 끼울 때 쓴다. 없으면 화면이 직접 만들고 닫는다.
  final UtxoSummaryFeeViewModel? feeViewModel;

  const UtxoSummaryScreen({super.key, required this.viewModel, this.heroTag = utxoSummaryHeroTag, this.feeViewModel});

  /// 목표 수량·지갑별 잔액과 같은 전환: 배경은 서서히 바뀌고 카드는 제자리에서 이어진다.
  static Future<void> open(
    BuildContext context,
    HodlInsightsViewModel viewModel, {
    Object heroTag = utxoSummaryHeroTag,
  }) => Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      settings: const RouteSettings(name: routeName),
      opaque: false,
      transitionDuration: const Duration(milliseconds: 450),
      reverseTransitionDuration: const Duration(milliseconds: 400),
      pageBuilder: (_, __, ___) => UtxoSummaryScreen(viewModel: viewModel, heroTag: heroTag),
      transitionsBuilder:
          (_, animation, __, child) =>
              FadeTransition(opacity: animation.drive(CurveTween(curve: Curves.easeOutCubic)), child: child),
    ),
  );

  @override
  State<UtxoSummaryScreen> createState() => _UtxoSummaryScreenState();
}

class _WalletUtxos {
  final WalletItemBase wallet;
  final UtxoSpendEstimator estimator;
  final List<UtxoInput> utxos;

  const _WalletUtxos(this.wallet, this.estimator, this.utxos);
}

class _UtxoSummaryScreenState extends State<UtxoSummaryScreen> {
  UtxoFeeLevel _level = UtxoFeeLevel.normal;
  late final UtxoSummaryFeeViewModel _fees = widget.feeViewModel ?? UtxoSummaryFeeViewModel();
  final Map<int, (WalletItemBase, UtxoSpendEstimator)> _estimators = {};
  NodeProvider? _node;

  HodlInsightsViewModel get vm => widget.viewModel;

  @override
  void initState() {
    super.initState();
    _fees.load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _node = _maybeRead<NodeProvider>();
  }

  T? _maybeRead<T>() {
    try {
      return context.read<T>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  @override
  void dispose() {
    if (widget.feeViewModel == null) _fees.dispose();
    super.dispose();
  }

  UtxoSpendEstimator _estimatorOf(WalletItemBase wallet) {
    final cached = _estimators[wallet.id];
    if (cached != null && identical(cached.$1, wallet)) return cached.$2;
    final estimator = UtxoSpendEstimator(wallet);
    _estimators[wallet.id] = (wallet, estimator);
    return estimator;
  }

  /// 인사이트 범위 안에서 지금 있는 지갑들의 UTXO. 삭제된 지갑은 들어오지 않는다.
  List<_WalletUtxos> _collect() {
    final data = vm.data;
    final wallets = {for (final wallet in data.wallets) wallet.id: wallet};
    final ids = UtxoSummaryDetailMath.walletsInScope(data.wallets.map((wallet) => wallet.id), vm.walletIds);
    return [
      for (final id in ids)
        () {
          final wallet = wallets[id]!;
          final estimator = _estimatorOf(wallet);
          final inputVBytes = estimator.inputVBytes;
          final tagNames = data.utxoTagNamesOf(id);
          return _WalletUtxos(wallet, estimator, [
            for (final utxo in data.utxosOf(id))
              UtxoInput(
                walletId: id,
                id: utxo.utxoId,
                amount: utxo.amount,
                blockHeight: utxo.blockHeight,
                status: utxo.status,
                tags: tagNames[utxo.utxoId] ?? const [],
                inputVBytes: inputVBytes,
              ),
          ]);
        }(),
    ];
  }

  String _text(int sats) => vm.data.unit.displayBitcoinAmount(sats, withUnit: true);

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return ListenableBuilder(
      listenable: Listenable.merge([vm, _fees, if (_node != null) _node!.currentBlockNotifier]),
      builder: (context, _) {
        final appBar = CoconutAppBar.build(
          context: context,
          backgroundColor: colors.homeBackground,
          title: t.hodl_insights.utxo_summary,
        );
        final groups = _collect();
        if (groups.isEmpty) {
          return Scaffold(
            backgroundColor: colors.homeBackground,
            appBar: appBar,
            body: _EmptyMessage(
              key: const Key('utxo-summary-empty-wallets'),
              title: t.utxo_summary_screen.empty_wallets,
            ),
          );
        }
        final all = [for (final group in groups) ...group.utxos];
        final rate = _fees.rateOf(_level);
        final blockHeight = _node?.currentBlockHeight ?? 0;
        final cost = UtxoSummaryDetailMath.costSummary(all, rate);
        return Scaffold(
          backgroundColor: colors.homeBackground,
          appBar: appBar,
          body: SafeArea(
            top: false,
            bottom: false,
            child: ListView(
              key: const Key('utxo-summary-list'),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
              children: [
                Hero(
                  tag: widget.heroTag,
                  flightShuttleBuilder: walletBalanceHistoryFlight,
                  child: Material(
                    key: const Key('utxo-summary-summary'),
                    color: colors.homeSurface,
                    borderRadius: BorderRadius.circular(20),
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: _SummaryCard(groups: groups, all: all, textOf: _text, colors: vm.data.utxoBucketColors),
                    ),
                  ),
                ),
                if (all.isEmpty) ...[
                  CoconutLayout.spacing_400h,
                  _Card(
                    child: _EmptyMessage(
                      key: const Key('utxo-summary-empty-utxos'),
                      title: t.utxo_summary_screen.empty_utxos_title,
                      description: t.utxo_summary_screen.empty_utxos_desc,
                      expand: false,
                    ),
                  ),
                ] else ...[
                  CoconutLayout.spacing_400h,
                  _CostCard(
                    cost: cost,
                    level: _level,
                    onLevel: (level) => setState(() => _level = level),
                    isLoading: _fees.isLoading,
                    hasFailed: _fees.hasFailed,
                    onRetry: _fees.load,
                    textOf: _text,
                  ),
                  CoconutLayout.spacing_400h,
                  _HoldingCard(
                    summary: UtxoSummaryDetailMath.holdingSummary(all, blockHeight),
                    blockHeightKnown: blockHeight > 0,
                    textOf: _text,
                  ),
                  CoconutLayout.spacing_400h,
                  _TagCard(rows: UtxoSummaryDetailMath.tagRows(all), textOf: _text),
                  CoconutLayout.spacing_400h,
                  _MergeSection(groups: groups, rate: rate, textOf: _text),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

String _joinStatuses(UtxoExclusion exclusion) {
  final strings = t.utxo_summary_screen;
  return [
    if (exclusion.incomingCount > 0) strings.status_incoming(count: exclusion.incomingCount),
    if (exclusion.lockedCount > 0) strings.status_locked(count: exclusion.lockedCount),
    if (exclusion.outgoingCount > 0) strings.status_outgoing(count: exclusion.outgoingCount),
  ].join(' · ');
}

String _sats(int sats) => '${NumberFormat('#,###').format(sats)} sats';

String _rateText(double rate) => rate == rate.roundToDouble() ? rate.toStringAsFixed(0) : rate.toStringAsFixed(1);

String _kindTags(WalletItemBase wallet) {
  final strings = t.balance_by_wallet_screen;
  return WalletBalanceDetailMath.tagsOf(
        hasLocalKey: wallet.hasLocalKey,
        // 이 화면은 금고 지갑도 '보기 전용'으로 표시한다(지갑별 잔액 화면은 '금고'로 표시).
        isVault: false,
        isMultisig: wallet.walletType == WalletType.multiSignature,
      )
      .map(
        (tag) => switch (tag) {
          WalletKindTag.hot => strings.tag_hot,
          WalletKindTag.watchOnly => strings.tag_watch_only,
          WalletKindTag.vault => strings.tag_watch_only,
          WalletKindTag.multisig => strings.tag_multisig,
        },
      )
      .join(' · ');
}

class _Card extends StatelessWidget {
  final Widget child;
  final Key? cardKey;

  const _Card({required this.child, this.cardKey});

  @override
  Widget build(BuildContext context) => Container(
    key: cardKey,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(color: context.coconutColors.homeSurface, borderRadius: BorderRadius.circular(20)),
    child: child,
  );
}

class _EmptyMessage extends StatelessWidget {
  final String title;
  final String? description;
  final bool expand;

  const _EmptyMessage({super.key, required this.title, this.description, this.expand = true});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final column = Column(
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
    );
    return expand
        ? Center(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 32), child: column))
        : Center(child: column);
  }
}

/// 왼쪽 끝 / 오른쪽 끝 한 줄. 왼쪽은 길면 말줄임, 오른쪽은 줄어들되 왼쪽보다 먼저 줄지는 않는다.
class _EndsRow extends StatelessWidget {
  final Widget left;
  final Widget right;
  final CrossAxisAlignment crossAxisAlignment;

  const _EndsRow({required this.left, required this.right, this.crossAxisAlignment = CrossAxisAlignment.center});

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: crossAxisAlignment,
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Flexible(child: left),
      CoconutLayout.spacing_200w,
      Flexible(child: Align(alignment: Alignment.centerRight, child: right)),
    ],
  );
}

/// 이름 / 개수 / 금액 표의 한 줄. 개수·금액 칸은 고정 폭이라 줄마다 열이 어긋나지 않는다.
class _NameCountAmountRow extends StatelessWidget {
  static const countWidth = 36.0;
  static const amountWidth = 124.0;

  final String name;
  final String count;
  final String amount;
  final bool boldName;

  const _NameCountAmountRow({required this.name, required this.count, required this.amount, this.boldName = false});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Row(
      children: [
        Expanded(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: (boldName ? CoconutTypography.body3_12_Bold : CoconutTypography.body3_12).copyWith(
              color: boldName ? colors.primaryText : colors.secondaryTextStrong,
            ),
          ),
        ),
        CoconutLayout.spacing_200w,
        SizedBox(
          width: countWidth,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(count, style: CoconutTypography.body3_12_Number.copyWith(color: colors.primaryText)),
          ),
        ),
        CoconutLayout.spacing_200w,
        SizedBox(
          width: amountWidth,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(amount, style: CoconutTypography.body3_12_Number.copyWith(color: colors.primaryText)),
          ),
        ),
      ],
    );
  }
}

/// 카드 제목 줄: 제목은 왼쪽 끝, 오른쪽 보조 문구는 오른쪽 끝
class _CardHeader extends StatelessWidget {
  final String title;
  final String? trailing;

  const _CardHeader({required this.title, this.trailing});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final titleText = Text(
      title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: CoconutTypography.body1_16_Bold.copyWith(color: colors.primaryText),
    );
    if (trailing == null) return titleText;
    return _EndsRow(
      crossAxisAlignment: CrossAxisAlignment.end,
      left: titleText,
      right: Text(
        trailing!,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.end,
        style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final List<_WalletUtxos> groups;
  final List<UtxoInput> all;
  final String Function(int sats) textOf;
  final List<Color> colors;

  const _SummaryCard({required this.groups, required this.all, required this.textOf, required this.colors});

  @override
  Widget build(BuildContext context) {
    final theme = context.coconutColors;
    final strings = t.utxo_summary_screen;
    final single = groups.length == 1;
    final exclusion = UtxoSummaryDetailMath.exclusionOf(all);
    final note =
        all.isEmpty
            ? null
            : exclusion.count == 0
            ? strings.all_usable
            : strings.summary_includes(items: _joinStatuses(exclusion));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _CardHeader(
          title: single ? groups.first.wallet.name : strings.all_wallets,
          trailing: single ? _kindTags(groups.first.wallet) : strings.wallet_count(count: groups.length),
        ),
        CoconutLayout.spacing_300h,
        UtxoSummaryView(
          keyPrefix: 'utxo-summary',
          buckets: UtxoSummaryDetailMath.summaryBuckets(all),
          bucketColors: colors,
          amountText: textOf,
        ),
        if (note != null) ...[
          CoconutLayout.spacing_200h,
          Text(
            note,
            key: const Key('utxo-summary-status-note'),
            style: CoconutTypography.body3_12.copyWith(color: theme.tertiaryText),
          ),
        ],
      ],
    );
  }
}

class _CostCard extends StatelessWidget {
  final UtxoCostSummary cost;
  final UtxoFeeLevel level;
  final ValueChanged<UtxoFeeLevel> onLevel;
  final bool isLoading;
  final bool hasFailed;
  final VoidCallback onRetry;
  final String Function(int sats) textOf;

  const _CostCard({
    required this.cost,
    required this.level,
    required this.onLevel,
    required this.isLoading,
    required this.hasFailed,
    required this.onRetry,
    required this.textOf,
  });

  String _levelLabel(UtxoFeeLevel level) {
    final strings = t.utxo_summary_screen;
    return switch (level) {
      UtxoFeeLevel.low => strings.fee_low,
      UtxoFeeLevel.normal => strings.fee_normal,
      UtxoFeeLevel.high => strings.fee_high,
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final strings = t.utxo_summary_screen;
    final rate = cost.feeRate;
    const bucketLabels = UtxoStatusView.bucketLabels;
    return _Card(
      cardKey: const Key('utxo-summary-cost'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeader(title: strings.cost_title),
          CoconutLayout.spacing_100h,
          Text(strings.cost_desc, style: CoconutTypography.body3_12.copyWith(color: colors.secondaryTextStrong)),
          Text(strings.cost_basis, style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText)),
          CoconutLayout.spacing_300h,
          Align(
            alignment: Alignment.centerLeft,
            child: HomeSegmentChips(
              key: const Key('utxo-summary-fee-levels'),
              selected: level.index,
              items: [
                for (final item in UtxoFeeLevel.values)
                  (key: Key('utxo-summary-fee-${item.name}'), label: _levelLabel(item)),
              ],
              onSelected: (index) => onLevel(UtxoFeeLevel.values[index]),
            ),
          ),
          CoconutLayout.spacing_300h,
          if (isLoading)
            Text(
              strings.fee_loading,
              key: const Key('utxo-summary-fee-loading'),
              style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
            )
          else if (hasFailed)
            _FeeError(onRetry: onRetry)
          else if (rate != null) ...[
            Text(
              '${strings.fee_rate_value(rate: _rateText(rate))} · ${strings.fee_recommended(level: _levelLabel(level))}',
              key: const Key('utxo-summary-fee-rate'),
              style: CoconutTypography.body2_14_NumberBold.copyWith(color: colors.primaryText),
            ),
          ],
          CoconutLayout.spacing_300h,
          if (rate != null) ...[
            // 값 줄(_CostRow)과 같은 5:4 열 폭이라 머리글과 값의 열이 어긋나지 않는다.
            Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Text(
                    strings.cost_table_left,
                    style: CoconutTypography.caption_10.copyWith(color: colors.tertiaryText),
                  ),
                ),
                CoconutLayout.spacing_200w,
                Expanded(
                  flex: 4,
                  child: Text(
                    strings.cost_table_right,
                    textAlign: TextAlign.end,
                    style: CoconutTypography.caption_10.copyWith(color: colors.tertiaryText),
                  ),
                ),
              ],
            ),
            for (var i = 0; i < cost.buckets.length; i++) ...[
              Divider(height: 1, thickness: 0.5, color: colors.divider),
              _CostRow(
                key: ValueKey('utxo-summary-cost-row-$i'),
                label: bucketLabels[i],
                bucket: cost.buckets[i],
                textOf: textOf,
              ),
            ],
            Divider(height: 1, thickness: 0.5, color: colors.divider),
            CoconutLayout.spacing_300h,
            _EndsRow(
              left: Text(
                strings.cost_total,
                style: CoconutTypography.body2_14_Bold.copyWith(color: colors.primaryText),
              ),
              right: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  _sats(cost.totalFeeSats ?? 0),
                  key: const Key('utxo-summary-cost-total'),
                  style: CoconutTypography.body2_14_NumberBold.copyWith(color: colors.primaryText),
                ),
              ),
            ),
          ] else if (!isLoading)
            Text(
              strings.cost_unavailable,
              key: const Key('utxo-summary-cost-unavailable'),
              style: CoconutTypography.body3_12.copyWith(color: colors.secondaryTextStrong),
            ),
          CoconutLayout.spacing_200h,
          Text(
            rate != null
                ? strings.usable_basis(count: cost.spendableCount, amount: textOf(cost.spendableAmount))
                : strings.basis_counts(
                  total: cost.totalCount,
                  usable: cost.spendableCount,
                  amount: textOf(cost.spendableAmount),
                ),
            key: const Key('utxo-summary-cost-basis'),
            style: CoconutTypography.body3_12_Number.copyWith(color: colors.secondaryTextStrong),
          ),
          Text(
            cost.excluded.count == 0
                ? strings.excluded_none
                : strings.excluded_items(items: _joinStatuses(cost.excluded)),
            key: const Key('utxo-summary-cost-excluded'),
            style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
          ),
          if (rate != null) ...[
            Text(strings.cost_scope_note, style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText)),
            CoconutLayout.spacing_400h,
            _LossBlock(loss: cost.loss!, rate: rate, textOf: textOf),
          ],
        ],
      ),
    );
  }
}

class _FeeError extends StatelessWidget {
  final VoidCallback onRetry;

  const _FeeError({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final strings = t.utxo_summary_screen;
    return Container(
      key: const Key('utxo-summary-fee-error'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: colors.homeBackground, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: colors.secondaryTextStrong),
          CoconutLayout.spacing_200w,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  strings.fee_error_title,
                  style: CoconutTypography.body3_12_Bold.copyWith(color: colors.primaryText),
                ),
                Text(strings.fee_error_desc, style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText)),
              ],
            ),
          ),
          CoconutLayout.spacing_200w,
          ShrinkAnimationButton(
            key: const Key('utxo-summary-fee-retry'),
            defaultColor: colors.homeSurface,
            pressedOverlayColor: colors.homeSurfacePressOverlay,
            pressedOverlayOpacity: colors.homeSurfacePressOverlayOpacity,
            borderRadius: 8,
            onPressed: onRetry,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                strings.fee_retry,
                style: CoconutTypography.body3_12_Bold.copyWith(color: colors.primaryText),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CostRow extends StatelessWidget {
  final String label;
  final UtxoCostBucket bucket;
  final String Function(int sats) textOf;

  const _CostRow({super.key, required this.label, required this.bucket, required this.textOf});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final ratio = bucket.ratioPercent;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: CoconutTypography.body3_12_Number.copyWith(color: colors.primaryText)),
                Text(
                  t.utxo_summary_screen.count_amount(count: bucket.count, amount: textOf(bucket.amount)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CoconutTypography.caption_10_Number.copyWith(color: colors.tertiaryText),
                ),
              ],
            ),
          ),
          CoconutLayout.spacing_200w,
          Expanded(
            flex: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _sats(bucket.feeSats ?? 0),
                    style: CoconutTypography.body3_12_NumberBold.copyWith(color: colors.primaryText),
                  ),
                ),
                Text(
                  ratio == null ? '—' : '${ratio.toStringAsFixed(3)}%',
                  style: CoconutTypography.caption_10_Number.copyWith(color: colors.tertiaryText),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LossBlock extends StatelessWidget {
  final UtxoLoss loss;
  final double rate;
  final String Function(int sats) textOf;

  const _LossBlock({required this.loss, required this.rate, required this.textOf});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final strings = t.utxo_summary_screen;
    // 붉은 경고 대신 건수·합계·기준만 중립적으로 보여 준다.
    return Container(
      key: const Key('utxo-summary-loss'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: colors.homeBackground, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (loss.count == 0)
            Text(
              strings.loss_none(rate: _rateText(rate)),
              style: CoconutTypography.body3_12.copyWith(color: colors.secondaryTextStrong),
            )
          else ...[
            _EndsRow(
              left: Text(
                strings.loss_title,
                style: CoconutTypography.body2_14_Bold.copyWith(color: colors.primaryText),
              ),
              right: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  strings.count_amount(count: loss.count, amount: textOf(loss.amount)),
                  style: CoconutTypography.body3_12_NumberBold.copyWith(color: colors.primaryText),
                ),
              ),
            ),
            CoconutLayout.spacing_100h,
            Text(
              strings.loss_desc(rate: _rateText(rate)),
              style: CoconutTypography.body3_12.copyWith(color: colors.secondaryTextStrong),
            ),
          ],
          Text(strings.loss_basis, style: CoconutTypography.caption_10.copyWith(color: colors.tertiaryText)),
        ],
      ),
    );
  }
}

class _HoldingCard extends StatelessWidget {
  final UtxoHoldingSummary summary;
  final bool blockHeightKnown;
  final String Function(int sats) textOf;

  const _HoldingCard({required this.summary, required this.blockHeightKnown, required this.textOf});

  String _label(UtxoHoldingPeriod period) {
    final strings = t.utxo_summary_screen;
    return switch (period) {
      UtxoHoldingPeriod.underMonth => strings.holding_under_month,
      UtxoHoldingPeriod.oneToSixMonths => strings.holding_one_six,
      UtxoHoldingPeriod.sixMonthsToYear => strings.holding_six_year,
      UtxoHoldingPeriod.overYear => strings.holding_over_year,
      UtxoHoldingPeriod.unknown => strings.holding_unknown,
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final strings = t.utxo_summary_screen;
    final percent = summary.overYearPercent;
    final sentence =
        !blockHeightKnown
            ? strings.holding_height_missing
            : percent == null
            ? strings.holding_none
            : strings.holding_long(percent: percent.toStringAsFixed(1));
    return _Card(
      cardKey: const Key('utxo-summary-holding'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeader(title: strings.holding_title, trailing: strings.holding_basis),
          CoconutLayout.spacing_200h,
          Text(
            sentence,
            key: const Key('utxo-summary-holding-sentence'),
            style: CoconutTypography.body3_12.copyWith(color: colors.secondaryTextStrong),
          ),
          CoconutLayout.spacing_200h,
          for (final bucket in summary.buckets) ...[
            Divider(height: 1, thickness: 0.5, color: colors.divider),
            Padding(
              key: ValueKey('utxo-summary-holding-row-${bucket.period.name}'),
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: _NameCountAmountRow(
                name: _label(bucket.period),
                count: '${bucket.count}',
                amount: textOf(bucket.amount),
              ),
            ),
          ],
          Divider(height: 1, thickness: 0.5, color: colors.divider),
          if (summary.unknownIncomingCount > 0) ...[
            CoconutLayout.spacing_200h,
            Text(
              strings.holding_unknown_note(
                items:
                    '${strings.status_incoming(count: summary.unknownIncomingCount)} · ${textOf(summary.unknownIncomingAmount)}',
              ),
              style: CoconutTypography.body3_12_Number.copyWith(color: colors.secondaryTextStrong),
            ),
            Text(strings.holding_unknown_desc, style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText)),
          ],
        ],
      ),
    );
  }
}

class _TagCard extends StatelessWidget {
  final List<UtxoTagRow> rows;
  final String Function(int sats) textOf;

  const _TagCard({required this.rows, required this.textOf});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final strings = t.utxo_summary_screen;
    final hasTags = rows.any((row) => row.kind != UtxoTagRowKind.untagged);
    return _Card(
      cardKey: const Key('utxo-summary-tags'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeader(title: strings.tag_title, trailing: strings.tag_top),
          CoconutLayout.spacing_200h,
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 0.5, color: colors.divider),
            Padding(
              key: ValueKey('utxo-summary-tag-row-$i'),
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: _NameCountAmountRow(
                boldName: true,
                name: switch (rows[i].kind) {
                  UtxoTagRowKind.tag => rows[i].name!,
                  UtxoTagRowKind.others => strings.tag_others,
                  UtxoTagRowKind.untagged => strings.tag_untagged,
                },
                count: '${rows[i].count}',
                amount: textOf(rows[i].amount),
              ),
            ),
          ],
          if (hasTags) ...[
            CoconutLayout.spacing_200h,
            Text(strings.tag_multi_note, style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText)),
            if (rows.any((row) => row.kind == UtxoTagRowKind.others))
              Text(strings.tag_others_note, style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText)),
          ],
        ],
      ),
    );
  }
}

/// 작은 UTXO 합치기. 지갑이 하나면 카드 하나, 여러 개면 지갑마다 카드를 반복한다(같은 지갑 안에서만 합친다).
class _MergeSection extends StatelessWidget {
  final List<_WalletUtxos> groups;
  final double? rate;
  final String Function(int sats) textOf;

  const _MergeSection({required this.groups, required this.rate, required this.textOf});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final strings = t.utxo_summary_screen;
    final multi = groups.length > 1;
    final privacy = _Privacy(key: Key(multi ? 'utxo-summary-privacy-all' : 'utxo-summary-privacy'));
    return Column(
      key: const Key('utxo-summary-merge'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (multi) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  strings.merge_title_multi,
                  style: CoconutTypography.body1_16_Bold.copyWith(color: colors.primaryText),
                ),
                CoconutLayout.spacing_100h,
                Text(
                  strings.merge_multi_desc,
                  style: CoconutTypography.body3_12.copyWith(color: colors.secondaryTextStrong),
                ),
              ],
            ),
          ),
          CoconutLayout.spacing_200h,
          privacy,
          CoconutLayout.spacing_300h,
        ],
        for (var i = 0; i < groups.length; i++) ...[
          if (i > 0) CoconutLayout.spacing_300h,
          _MergeCard(
            key: ValueKey('utxo-summary-merge-${groups[i].wallet.id}'),
            group: groups[i],
            rate: rate,
            multi: multi,
            privacy: multi ? null : privacy,
            textOf: textOf,
          ),
        ],
      ],
    );
  }
}

class _Privacy extends StatelessWidget {
  const _Privacy({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    // 툴팁에 숨기지 않고 버튼 근처에 고정해서 보여 준다.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline, size: 14, color: colors.tertiaryText),
        CoconutLayout.spacing_100w,
        Expanded(
          child: Text(
            t.utxo_summary_screen.merge_privacy,
            style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
          ),
        ),
      ],
    );
  }
}

class _MergeCard extends StatelessWidget {
  final _WalletUtxos group;
  final double? rate;
  final bool multi;
  final Widget? privacy;
  final String Function(int sats) textOf;

  const _MergeCard({
    super.key,
    required this.group,
    required this.rate,
    required this.multi,
    required this.privacy,
    required this.textOf,
  });

  void _open(BuildContext context, UtxoMergeTarget target) {
    Navigator.of(context).pushNamed(
      AppRouteNames.utxoOrganizer,
      arguments: UtxoOrganizerRouteArgs(id: group.wallet.id, initialMergeUtxoIds: target.ids.toSet()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final strings = t.utxo_summary_screen;
    final wallet = group.wallet;
    final target = UtxoSummaryDetailMath.mergeTarget(
      utxos: group.utxos,
      walletId: wallet.id,
      txVBytesOf: group.estimator.mergeTxVBytes,
      feeRate: rate,
    );
    final signer = UtxoSummaryDetailMath.signerOf(
      hasLocalKey: wallet.hasLocalKey,
      importSource: wallet.walletImportSource,
    );
    // 작은 UTXO 중 합치기에서 빠지는 것(받는 중·잠김·보내는 중)
    final excluded = UtxoSummaryDetailMath.exclusionOf([
      for (final utxo in group.utxos)
        if (utxo.amount < UtxoSummaryAssumptions.smallUtxoSats) utxo,
    ]);
    final canTap = target.canMerge && target.feeSats != null;
    final label = switch (signer) {
      UtxoMergeSigner.app => canTap ? strings.merge_button(count: target.count) : strings.merge_button_fee_wait,
      UtxoMergeSigner.vault => strings.sign_vault_review,
      UtxoMergeSigner.device => strings.sign_device_review,
      UtxoMergeSigner.external => strings.sign_external_review,
      UtxoMergeSigner.unavailable => '',
    };
    final hint = switch (signer) {
      UtxoMergeSigner.app => strings.merge_hint,
      UtxoMergeSigner.vault => strings.sign_vault_desc,
      UtxoMergeSigner.device => strings.sign_device_desc,
      UtxoMergeSigner.external => strings.sign_external_desc,
      UtxoMergeSigner.unavailable => '',
    };
    return _Card(
      cardKey: Key('utxo-summary-merge-card-${wallet.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeader(
            title: multi ? wallet.name : strings.merge_title,
            trailing: multi ? _kindTags(wallet) : '${wallet.name} · ${_kindTags(wallet)}',
          ),
          CoconutLayout.spacing_300h,
          if (!target.canMerge) ...[
            Text(
              strings.merge_none_title,
              key: Key('utxo-summary-merge-none-${wallet.id}'),
              style: CoconutTypography.body2_14_Bold.copyWith(color: colors.primaryText),
            ),
            CoconutLayout.spacing_100h,
            Text(strings.merge_none_desc, style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText)),
          ] else ...[
            Text(
              strings.merge_sentence(count: target.count),
              style: CoconutTypography.body2_14.copyWith(color: colors.secondaryTextStrong),
            ),
            CoconutLayout.spacing_100h,
            Text(strings.merge_cost_prefix, style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText)),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                target.feeSats == null ? '— sats' : _sats(target.feeSats!),
                key: Key('utxo-summary-merge-fee-${wallet.id}'),
                style: CoconutTypography.heading3_21_NumberBold.copyWith(color: colors.primaryText),
              ),
            ),
            Text(
              rate == null ? strings.merge_cost_unavailable : strings.merge_cost_note(rate: _rateText(rate!)),
              style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
            ),
            if (excluded.count > 0)
              Text(
                strings.excluded_items(items: _joinStatuses(excluded)),
                style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
              ),
            CoconutLayout.spacing_300h,
            if (privacy != null) ...[privacy!, CoconutLayout.spacing_200h],
            if (signer == UtxoMergeSigner.unavailable) ...[
              Container(
                key: Key('utxo-summary-merge-unavailable-${wallet.id}'),
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: colors.homeBackground, borderRadius: BorderRadius.circular(12)),
                child: Column(
                  children: [
                    Text(
                      strings.sign_unavailable_title,
                      textAlign: TextAlign.center,
                      style: CoconutTypography.body3_12_Bold.copyWith(color: colors.primaryText),
                    ),
                    CoconutLayout.spacing_100h,
                    Text(
                      strings.sign_unavailable_desc,
                      textAlign: TextAlign.center,
                      style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
                    ),
                  ],
                ),
              ),
            ] else ...[
              ShrinkAnimationButton(
                key: Key('utxo-summary-merge-button-${wallet.id}'),
                isActive: canTap,
                defaultColor: colors.primaryText,
                disabledColor: colors.surfaceMuted,
                pressedOverlayColor: colors.background,
                pressedOverlayOpacity: 0.15,
                borderRadius: 12,
                onPressed: () => _open(context, target),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  alignment: Alignment.center,
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: CoconutTypography.body2_14_Bold.copyWith(
                      color: canTap ? colors.background : colors.tertiaryText,
                    ),
                  ),
                ),
              ),
              CoconutLayout.spacing_100h,
              Text(
                hint,
                textAlign: TextAlign.center,
                style: CoconutTypography.caption_10.copyWith(color: colors.tertiaryText),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
