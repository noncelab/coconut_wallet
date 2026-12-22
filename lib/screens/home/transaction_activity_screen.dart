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
import 'package:coconut_wallet/providers/view_model/home/transaction_activity_view_model.dart';
import 'package:coconut_wallet/screens/home/interactive_hero_page_route.dart';
import 'package:coconut_wallet/screens/home/wallet_balance_history_screen.dart' show walletBalanceHistoryFlight;
import 'package:coconut_wallet/services/home/activity_detail_math.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/utils/transaction_util.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/common/icon/transaction_status_gradient_mask.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/balance_history_period_chips.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart' show ActivityDateLabels;
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;

/// 상세 화면의 차트 카드와 인사이트 '거래 활동' 카드를 잇는 Hero 태그.
/// 인사이트를 홈 위젯에서 열었으면 그 카드의 태그를 그대로 쓴다.
const transactionActivityHeroTag = 'hodl-transaction-activity';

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
    InteractiveHeroPageRoute(
      name: routeName,
      builder: (_) => TransactionActivityScreen(viewModel: viewModel, heroTag: heroTag),
    ),
  );

  @override
  State<TransactionActivityScreen> createState() => _TransactionActivityScreenState();
}

class _TransactionActivityScreenState extends State<TransactionActivityScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  final _scrollController = ScrollController();

  /// 날짜 머리글·거래 행의 목록 항목 번호. 화면 밖 항목까지 번호로 찾아가기 위해 build 마다 새로 채운다.
  final Map<DateTime, int> _headerItemIndex = {};
  final Map<String, int> _rowItemIndex = {};

  /// 지금 만들어져 있는(화면 안과 그 근처) 목록 항목들
  final Map<int, _ItemMarkerState> _markers = {};
  int _itemCount = 0;
  late final TransactionActivityViewModel _model = TransactionActivityViewModel(insights: widget.viewModel);

  /// 기간 변경처럼 목록 내용이 바뀌는 것이 당연한 갱신에서는 읽던 위치를 붙잡지 않는다.
  bool _suppressAnchor = false;
  int _anchorToken = 0;

  /// 막대 탭 이동 요청의 세대 번호. 새 탭, 막대 선택 해제, 사용자 스크롤이 시작되면 올라가서 진행 중인 이동이 취소된다.
  int _moveToken = 0;

  /// 지금 진행 중인 이동 요청의 번호. [_moveToken]과 같으면 이동 중이다(끝나거나 취소되면 달라진다).
  int _movingToken = -1;
  bool get _moving => _movingToken == _moveToken;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));
    _model.addListener(_rememberAnchor);
  }

  @override
  void dispose() {
    _pulse.dispose();
    _model.removeListener(_rememberAnchor);
    _scrollController.dispose();
    _model.dispose();
    super.dispose();
  }

  void _selectPeriod(HomeWidgetPeriod period) {
    _suppressAnchor = true;
    _moveToken++;
    _pulse.reset();
    _model.selectPeriod(period);
    _suppressAnchor = false;
  }

  void _selectFilter(ActivityFilter filter) {
    _suppressAnchor = true;
    _moveToken++;
    _pulse.reset();
    _model.selectFilter(filter);
    _suppressAnchor = false;
  }

  void _openTransaction(ActivityEntry entry) {
    // 진행 중인 막대 탭 이동은 정리하고 지금 위치를 유지한다(복귀했을 때 위치가 바뀌지 않게).
    _moveToken++;
    if (_scrollController.hasClients) _scrollController.jumpTo(_scrollController.position.pixels);
    Navigator.pushNamed(
      context,
      AppRouteNames.transactionDetail,
      arguments: TransactionDetailRouteArgs(id: entry.walletId, txHash: entry.tx.transactionHash),
    );
  }

  /// 막대를 누르면 그 칸의 첫 거래 날짜로 목록을 스크롤하고 막대를 강조한다.
  void _onBarTap(int index, List<HomeDailyActivity> structure, List<ActivityEntry> visible, {bool dragged = false}) {
    _pulse.reset();
    final token = ++_moveToken;
    _suppressAnchor = true;
    final next = _model.toggleBar(index, dragged: dragged);
    _suppressAnchor = false;
    if (next == null) return;
    final day = _model.firstDayOfBar(index, structure, visible);
    if (day == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToDay(day, token));
  }

  /// 날짜 머리글이 있는 곳으로 스크롤한다. 화면 밖 항목은 지연 생성되므로 항목 번호를 기준으로 먼저 그 근처를 만든다.
  /// 머리글에 닿으면 true, 닿지 못하면 false(성공으로 보지 않는다).
  Future<bool> _scrollToDay(DateTime day, int token) async {
    bool active() => mounted && token == _moveToken;
    if (!active()) return false;
    if (_headerItemIndex[day] == null) return false;
    _movingToken = token;
    final instant = MediaQuery.disableAnimationsOf(context);
    final animateRows = !instant && !MediaQuery.accessibleNavigationOf(context);
    // 이동 중 새 거래가 들어와 목록이 바뀌어도 날짜 머리글의 현재 항목 번호를 다시 읽는다.
    final built = await _buildItem(() => _headerItemIndex[day], active: active);
    if (!built || !active()) {
      if (active()) _movingToken = -1;
      return false;
    }
    final keyContext = _markers[_headerItemIndex[day]]?.context;
    if (keyContext == null || !keyContext.mounted) {
      if (active()) _movingToken = -1;
      return false;
    }
    await Scrollable.ensureVisible(
      keyContext,
      alignment: 0.1,
      duration: instant ? Duration.zero : const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
    if (!active()) return false;
    _movingToken = -1;
    if (animateRows) _pulse.forward(from: 0);
    return true;
  }

  /// [indexOf]가 가리키는 목록 항목이 만들어질 때까지 목록을 옮긴다.
  /// 지금 만들어진 항목 번호 범위와 목표 번호를 비교해 위·아래 어느 쪽이든 옮기고, 추정이 빗나가면 반대로도 돌아온다.
  /// 평균 항목 높이는 목록이 아는 전체 길이를 항목 수로 나눠 추정한다(날짜별 거래 수 편차와 무관).
  /// [active]가 false가 되면(요청이 새 요청으로 대체되거나 사용자가 스크롤을 시작함) 더 옮기지 않고 false로 끝낸다.
  Future<bool> _buildItem(int? Function() indexOf, {required bool Function() active}) async {
    for (var attempt = 0; attempt < 400; attempt++) {
      if (!mounted || !active() || !_scrollController.hasClients) return false;
      // 목록이 바뀌면(항목 번호가 밀리면) 목표 번호를 매번 다시 해석한다. 목표가 사라졌으면 끝낸다.
      final index = indexOf();
      if (index == null) return false;
      if (_markers.containsKey(index)) return true;
      final position = _scrollController.position;
      final indexes = _markers.keys;
      if (indexes.isEmpty || _itemCount == 0) {
        await WidgetsBinding.instance.endOfFrame;
        continue;
      }
      final low = indexes.reduce(math.min);
      final high = indexes.reduce(math.max);
      if (index >= low && index <= high) {
        // 범위 안인데 아직 없다면 이번 프레임에 만들어지는 중이다.
        await WidgetsBinding.instance.endOfFrame;
        continue;
      }
      final average = math.max(24.0, (position.maxScrollExtent + position.viewportDimension) / _itemCount);
      final distance = (index < low ? low - index : index - high) * average;
      // 한 번에 너무 작게 움직이지 않고, 오래 걸리면 오차를 줄이도록 절반씩 움직인다.
      var step = math.max(distance, position.viewportDimension * 0.5);
      if (attempt > 40) step *= 0.5;
      final target = (position.pixels + (index < low ? -step : step)).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (target == position.pixels) return false;
      position.jumpTo(target);
      await WidgetsBinding.instance.endOfFrame;
    }
    return false;
  }

  /// 읽던 위치 기억: 화면 맨 위(잘리지 않은)에 보이는 첫 거래 행과 그 행의 화면 안 위치.
  ({String id, double dy})? _pendingAnchor;

  void _rememberAnchor() {
    // 막대 탭 이동 중에는 이동 목표가 우선이라 읽던 위치를 따로 맞추지 않는다.
    if (_suppressAnchor || _moving || !_scrollController.hasClients) return;
    final position = _scrollController.position;
    // 맨 위에 있으면 새 거래가 위에 보이는 기존 동작을 유지한다.
    if (position.isScrollingNotifier.value || position.pixels <= 1) return;
    final viewBox = position.context.storageContext.findRenderObject();
    if (viewBox is! RenderBox || !viewBox.attached) return;
    final viewTop = viewBox.localToGlobal(Offset.zero).dy;
    String? bestId;
    double? bestDy;
    for (final marker in _markers.values) {
      final rowId = marker.widget.rowId;
      if (rowId == null) continue;
      final box = marker.context.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final dy = box.localToGlobal(Offset.zero).dy - viewTop;
      if (dy < 0) continue;
      if (bestDy == null || dy < bestDy) {
        bestDy = dy;
        bestId = rowId;
      }
    }
    if (bestId == null || bestDy == null) return;
    _pendingAnchor = (id: bestId, dy: bestDy);
    final token = ++_anchorToken;
    WidgetsBinding.instance.addPostFrameCallback((_) => _restoreAnchor(token));
  }

  /// 갱신으로 목록이 바뀐 뒤, 기억한 행이 화면 안에서 같은 위치에 오도록 스크롤을 보정한다.
  Future<void> _restoreAnchor(int token) async {
    final anchor = _pendingAnchor;
    if (anchor == null || token != _anchorToken || !mounted) return;
    if (_rowItemIndex[anchor.id] == null) return; // 필터 등으로 행이 사라졌다.
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.isScrollingNotifier.value) return;
    final viewBox = position.context.storageContext.findRenderObject();
    if (!await _buildItem(() => _rowItemIndex[anchor.id], active: () => mounted && token == _anchorToken)) return;
    if (token != _anchorToken || !mounted || !_scrollController.hasClients) return;
    final box = _markers[_rowItemIndex[anchor.id]]?.context.findRenderObject();
    if (box is! RenderBox || viewBox is! RenderBox || !box.attached || !viewBox.attached) return;
    final dy = box.localToGlobal(Offset.zero).dy - viewBox.localToGlobal(Offset.zero).dy;
    final delta = dy - anchor.dy;
    if (delta.abs() > 0.5) {
      position.jumpTo((position.pixels + delta).clamp(position.minScrollExtent, position.maxScrollExtent));
    }
    _pendingAnchor = null;
  }

  String _text(int sats) => _model.amountText(sats);

  String _dateLabel(DateTime day) {
    final now = _model.now;
    return day.year == now.year
        ? t.transaction_activity_screen.date_header(month: day.month, day: day.day)
        : t.transaction_activity_screen.date_header_year(year: day.year, month: day.month, day: day.day);
  }

  String _scopeLabel(List<({int id, String name})> wallets, int allCount) {
    if (wallets.length == 1) return wallets.first.name;
    if (wallets.length == allCount) return t.transaction_activity_screen.all_wallets;
    return t.transaction_activity_screen.wallet_count(count: wallets.length);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return ListenableBuilder(
      listenable: _model,
      builder: (context, _) {
        final appBar = CoconutAppBar.build(
          context: context,
          backgroundColor: colors.homeBackground,
          title: t.hodl_insights.transaction_activity,
        );
        final state = _model.compute();
        final period = state.period;
        final structure = state.structure;
        final wallets = state.wallets;
        final now = state.now;
        final all = state.all;
        final inPeriod = state.inPeriod;
        final bars = state.bars;
        final totals = state.totals;
        final visible = state.visible;

        final labels = ActivityDateLabels(bars, monthly: structure.monthly, rangeEnd: now);
        final scope = '${_scopeLabel(wallets, state.totalWalletCount)} · ${labels.range}';
        // 화면 밖 행은 만들지 않도록 항목을 빌더 목록으로 둔다.
        _headerItemIndex.clear();
        _rowItemIndex.clear();
        final rowIds = <int, String>{};
        final items = <WidgetBuilder>[
          (context) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InsightPeriodFilter(
                keyPrefix: 'transaction-activity-detail',
                selected: period,
                onSelected: _selectPeriod,
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text(
                  scope,
                  key: const Key('transaction-activity-detail-scope'),
                  style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
                ),
              ),
            ],
          ),
          (context) => Hero(
            transitionOnUserGestures: true,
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
                  bars: bars,
                  labels: labels,
                  model: _model,
                  onBarTap:
                      (index, {bool dragged = false}) => _onBarTap(index, structure.bars, visible, dragged: dragged),
                ),
              ),
            ),
          ),
          (context) => const SizedBox(height: 40),
          ..._body(
            rowIds: rowIds,
            structure: structure.bars,
            loading: state.isLoading,
            period: period,
            all: all,
            inPeriod: inPeriod,
            visible: visible,
            totals: totals,
            multiWallet: wallets.length > 1,
          ),
        ];
        _itemCount = items.length;
        return Scaffold(
          backgroundColor: colors.homeBackground,
          appBar: appBar,
          body: SafeArea(
            top: false,
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification.depth != 0) return false;
                if (notification is ScrollStartNotification && notification.dragDetails != null) {
                  _model.deferUpdates();
                  _moveToken++;
                  _anchorToken++;
                } else if (notification is ScrollEndNotification) {
                  // 레이아웃 도중에는 목록을 다시 만들지 않는다.
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || !_scrollController.hasClients) return;
                    if (!_scrollController.position.isScrollingNotifier.value) _model.resumeUpdates();
                  });
                }
                return false;
              },
              child: ListView.builder(
                key: const Key('transaction-activity-detail-list'),
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                addAutomaticKeepAlives: false,
                itemCount: items.length,
                itemBuilder:
                    (context, index) =>
                        _ItemMarker(index: index, rowId: rowIds[index], owner: _markers, child: items[index](context)),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 본문 섹션을 항목 빌더로 돌려준다. 거래 목록은 날짜 머리글과 행이 각각 한 항목이다.
  List<WidgetBuilder> _body({
    required Map<int, String> rowIds,
    required List<HomeDailyActivity> structure,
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
        (context) => KeyedSubtree(
          key: const Key('transaction-activity-detail-loading-summary'),
          child: _SkeletonBlock(title: copy.summary_title, lines: 5),
        ),
        (context) => const SizedBox(height: 48),
        (context) => KeyedSubtree(
          key: const Key('transaction-activity-detail-loading-list'),
          child: _SkeletonBlock(title: copy.list_title, lines: 4),
        ),
      ];
    }
    if (all.isEmpty) {
      return [
        (context) => KeyedSubtree(
          key: const Key('transaction-activity-detail-empty-wallets'),
          child: _EmptyMessage(title: copy.empty_no_transactions),
        ),
      ];
    }
    if (inPeriod.isEmpty) {
      // 마지막 거래는 확인된 거래 중 가장 최근. 대기 중 거래가 있으면 위에서 이미 기간 안에 들어온다.
      final last = all.first;
      final canWiden = period != HomeWidgetPeriod.all;
      return [
        (context) => KeyedSubtree(
          key: const Key('transaction-activity-detail-empty-period'),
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
    final groups = _model.listGroups(visible);
    final colors = context.coconutColors;
    final timeFormat = DateFormat('HH:mm');
    final result = <WidgetBuilder>[
      (context) => KeyedSubtree(
        key: const Key('transaction-activity-detail-summary'),
        child: _SummaryCard(
          hasPending: inPeriod.any((entry) => entry.isPending),
          totals: totals,
          textOf: _text,
          dateLabelOf: _dateLabel,
          onOpen: _openTransaction,
        ),
      ),
      (context) => const SizedBox(height: 48),
      (context) => KeyedSubtree(
        key: const Key('transaction-activity-detail-list-card'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(copy.list_title, style: CoconutTypography.body1_16_Bold.copyWith(color: colors.primaryText)),
            CoconutLayout.spacing_300h,
            _FilterRow(selected: _model.filter, onSelected: _selectFilter),
            CoconutLayout.spacing_200h,
            if (groups.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    copy.empty_filter(type: _filterLabel(_model.filter)),
                    key: const Key('transaction-activity-detail-empty-filter'),
                    style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText),
                  ),
                ),
              ),
          ],
        ),
      ),
    ];
    // 항목 번호: 앞쪽 고정 항목 3개 + 본문 항목. 날짜 머리글·행의 번호를 기록해 번호로 찾아갈 수 있게 한다.
    const fixedItems = 3;
    final rowCounts = <String, int>{};
    for (final group in groups) {
      final day = group.day;
      if (day != null) _headerItemIndex[day] = fixedItems + result.length;
      final highlight =
          day != null &&
          _model.selectedBar != null &&
          ActivityDetailMath.barIndexOf(structure, day) == _model.selectedBar;
      result.add(
        (context) => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            day == null ? copy.pending : _dateLabel(day),
            style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText),
          ),
        ),
      );
      for (final entry in group.entries) {
        // 같은 지갑에 같은 해시가 겹쳐도 키가 겹치지 않도록 순번을 붙인다.
        final base = '${entry.walletId}-${entry.tx.transactionHash}';
        final id = '$base-${rowCounts[base] = (rowCounts[base] ?? -1) + 1}';
        final index = fixedItems + result.length;
        _rowItemIndex[id] = index;
        rowIds[index] = id;
        result.add((context) {
          final time = timeFormat.format(entry.time);
          final row = _EntryRow(
            entry: entry,
            time: day == null ? '${_dateLabel(ActivityDetailMath.dayOf(entry.time))} · $time' : time,
            showWallet: multiWallet,
            textOf: _text,
            onTap: () => _openTransaction(entry),
          );
          if (!highlight) return row;
          // 연속된 거래는 날짜별로 배경을 이어서 행 사이에 색이 겹치지 않게 한다.
          final first = identical(entry, group.entries.first);
          final last = identical(entry, group.entries.last);
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: -12,
                right: -12,
                top: first ? -4 : 0,
                bottom: last ? -4 : 0,
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _pulse,
                    builder: (_, _) {
                      final opacity = 0.07 * (1 - math.cos(2 * math.pi * _pulse.value));
                      return DecoratedBox(
                        key: ValueKey('activity-highlight-$id'),
                        decoration: BoxDecoration(
                          color: colors.primaryText.withValues(alpha: opacity),
                          borderRadius: BorderRadius.vertical(
                            top: first ? const Radius.circular(12) : Radius.zero,
                            bottom: last ? const Radius.circular(12) : Radius.zero,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              row,
            ],
          );
        });
      }
    }
    return result;
  }
}

/// 목록 항목 하나가 만들어져 있는지 추적한다. 화면 밖 항목까지 번호로 이동할 때 현재 만들어진 번호 범위를 알려 준다.
class _ItemMarker extends StatefulWidget {
  final int index;
  // 강조 배경 등으로 행을 감싸도 동기화 직전의 거래를 식별한다. 머리글과 요약은 null.
  final String? rowId;
  final Map<int, _ItemMarkerState> owner;
  final Widget child;

  const _ItemMarker({required this.index, required this.rowId, required this.owner, required this.child});

  @override
  State<_ItemMarker> createState() => _ItemMarkerState();
}

class _ItemMarkerState extends State<_ItemMarker> {
  @override
  void initState() {
    super.initState();
    widget.owner[widget.index] = this;
  }

  @override
  void dispose() {
    widget.owner.remove(widget.index);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

String _filterLabel(ActivityFilter filter) => switch (filter) {
  ActivityFilter.all => t.transaction_activity_screen.filter_all,
  ActivityFilter.received => t.transaction_activity_screen.filter_received,
  ActivityFilter.sent => t.transaction_activity_screen.filter_sent,
  ActivityFilter.organized => t.transaction_activity_screen.filter_organized,
};

String _kindLabel(ActivityKind kind) => switch (kind) {
  ActivityKind.received => t.transaction_activity_screen.filter_received,
  ActivityKind.sent => t.transaction_activity_screen.filter_sent,
  ActivityKind.organized => t.transaction_activity_screen.filter_organized,
  ActivityKind.internalTransfer => t.transaction_activity_screen.internal_transfer,
};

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
        padding: const EdgeInsets.symmetric(vertical: 12),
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

  final List<HomeDailyActivity> bars;
  final ActivityDateLabels labels;
  final TransactionActivityViewModel model;
  final void Function(int index, {bool dragged}) onBarTap;

  const _ChartCard({required this.bars, required this.labels, required this.model, required this.onBarTap});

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

    Widget bar(int count, Color color, Key key, double width) => Container(
      key: key,
      width: width,
      height: count == 0 ? 0 : math.max(4.0, chartHeight * count / maxCount),
      decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.vertical(top: Radius.circular(3))),
    );

    Widget barsRow(int? selected) => Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final (index, day) in bars.indexed)
          Expanded(
            child: Semantics(
              key: Key('transaction-activity-detail-bar-$index'),
              button: true,
              onTap: () => onBarTap(index),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: selected == index ? colors.surfaceMuted : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                ),
                // 칸이 좁으면(막대 12개·좁은 화면) 막대 폭을 줄여 넘치지 않게 한다.
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = ((constraints.maxWidth - 4) / 3).clamp(2.0, _barWidth);
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        bar(day.received, receivedColor, Key('transaction-activity-detail-bar-$index-received'), width),
                        const SizedBox(width: 2),
                        bar(day.sent, sentColor, Key('transaction-activity-detail-bar-$index-sent'), width),
                        const SizedBox(width: 2),
                        bar(
                          day.organized,
                          organizedColor,
                          Key('transaction-activity-detail-bar-$index-organized'),
                          width,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
      ],
    );

    // 막대가 많아도 겹치지 않게 날짜 글자는 처음·가운데·끝 세 개만 둔다.
    final ticks = [
      if (bars.isNotEmpty) ...[labels.at(0), if (bars.length > 1) labels.at(bars.length ~/ 2), labels.lastTick],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          label: t.transaction_activity_screen.chart_label,
          child: SizedBox(
            height: chartHeight,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final rtl = Directionality.of(context) == TextDirection.rtl;
                if (bars.isEmpty || constraints.maxWidth <= 0) return const SizedBox.shrink();
                int indexAt(Offset position) {
                  final x = rtl ? constraints.maxWidth - position.dx : position.dx;
                  return (x * bars.length / constraints.maxWidth).floor().clamp(0, bars.length - 1);
                }

                void preview(Offset position) {
                  if (model.previewBar(indexAt(position))) vibrateExtraLight();
                }

                return GestureDetector(
                  excludeFromSemantics: true,
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (details) => onBarTap(indexAt(details.localPosition)),
                  onHorizontalDragDown: (details) => preview(details.localPosition),
                  onHorizontalDragStart: (details) => preview(details.localPosition),
                  onHorizontalDragUpdate: (details) => preview(details.localPosition),
                  onHorizontalDragCancel: model.cancelPreview,
                  onHorizontalDragEnd: (_) {
                    final index = model.barPreview.value;
                    if (index != null && index < bars.length) onBarTap(index, dragged: true);
                  },
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    // 드래그 임계값보다 짧은 이동도 경계를 지나면 바로 반영한다.
                    onPointerMove: (event) {
                      if (model.barPreview.value != null) preview(event.localPosition);
                    },
                    onPointerCancel: (_) => model.cancelPreview(),
                    child: ValueListenableBuilder<int?>(
                      valueListenable: model.barPreview,
                      builder: (context, previewIndex, _) {
                        final selected = previewIndex ?? model.selectedBar;
                        return barsRow(selected);
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        Container(height: 1, color: colors.divider),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final label in ticks)
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CoconutTypography.body3_12_Number.copyWith(color: colors.tertiaryText),
                ),
              ),
          ],
        ),
        CoconutLayout.spacing_400h,
        // 큰 글씨에서는 줄바꿈한다.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 8,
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
      Flexible(
        child: Text(label, style: CoconutTypography.body3_12.copyWith(color: context.coconutColors.secondaryText)),
      ),
    ],
  );
}

class _SummaryCard extends StatelessWidget {
  final bool hasPending;
  final ActivityDetailTotals totals;
  final String Function(int sats) textOf;
  final String Function(DateTime day) dateLabelOf;
  final ValueChanged<ActivityEntry> onOpen;

  const _SummaryCard({
    required this.hasPending,
    required this.totals,
    required this.textOf,
    required this.dateLabelOf,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final copy = t.transaction_activity_screen;
    Widget note(String text) => Text(text, style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText));
    Widget divider() => Container(height: 1, color: colors.divider);
    Widget line({required Widget label, required String value, Key? valueKey}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: LayoutBuilder(
        builder:
            (context, constraints) => Row(
              children: [
                // 짧은 라벨은 필요한 폭만 쓰고, 긴 번역은 절반 안에서 줄바꿈한다.
                ConstrainedBox(constraints: BoxConstraints(maxWidth: (constraints.maxWidth - 8) / 2), child: label),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    value,
                    key: valueKey,
                    textAlign: TextAlign.right,
                    style: CoconutTypography.body2_14_Number.copyWith(color: colors.primaryText),
                  ),
                ),
              ],
            ),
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
        if (hasPending) ...[const SizedBox(height: 8), note(copy.pending_summary_note)],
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
          value:
              // 금액을 하나도 알 수 없으면 0이 아니라 확인 불가로 보여 준다.
              totals.organizedUnknownCount > 0 && totals.organizedSats == 0
                  ? copy.count_amount(count: totals.organizedCount, amount: copy.amount_unknown)
                  : countAmount(totals.organizedCount, totals.organizedSats),
          valueKey: const Key('transaction-activity-detail-organized'),
        ),
        if (totals.organizedUnknownCount > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              copy.organized_unknown_note(count: totals.organizedUnknownCount),
              key: const Key('transaction-activity-detail-organized-unknown'),
              style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText),
            ),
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
          note(copy.internal_summary_note),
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
        if (rate != null) ...[note(copy.weighted_rate_note), const SizedBox(height: 12)],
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
            Flexible(child: Text(label, style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText))),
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
  final ActivityFilter selected;
  final ValueChanged<ActivityFilter> onSelected;

  const _FilterRow({required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final filter in ActivityFilter.values)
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
  final String time;
  final ActivityEntry entry;
  final bool showWallet;
  final String Function(int sats) textOf;
  final VoidCallback onTap;

  const _EntryRow({
    required this.time,
    required this.entry,
    required this.showWallet,
    required this.textOf,
    required this.onTap,
  });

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
      _ => entry.isAmountUnknown ? copy.amount_unknown : textOf(entry.sats),
    };
    final memo = entry.tx.memo;
    return ShrinkAnimationButton(
      key: Key('transaction-activity-row-${entry.walletId}-${entry.tx.transactionHash}'),
      defaultColor: Colors.transparent,
      border: const Border(),
      borderRadius: 8,
      onPressed: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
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
                      padding: const EdgeInsets.only(top: 8),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          if (entry.isPending)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
            // 큰 금액은 행 폭의 절반까지만 쓰고 넘으면 줄바꿈한다.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.45),
              child: Text(
                amount,
                textAlign: TextAlign.right,
                style: CoconutTypography.body2_14_Number.copyWith(color: colors.primaryText),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
