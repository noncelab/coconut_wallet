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

  /// 거래 행(`지갑-해시-순번`)의 위치 확인용 키. 지연 생성되므로 만들어진 행만 context 가 있다.
  final Map<String, GlobalKey> _rowKeys = {};

  /// 날짜 머리글·거래 행의 목록 항목 번호. 화면 밖 항목까지 번호로 찾아가기 위해 build 마다 새로 채운다.
  final Map<DateTime, int> _headerItemIndex = {};
  final Map<String, int> _rowItemIndex = {};

  /// 지금 만들어져 있는(화면 안과 그 근처) 목록 항목들
  final Set<_ItemMarkerState> _markers = {};
  int _itemCount = 0;
  _ActivityFilter _filter = _ActivityFilter.all;
  int? _selectedBar;

  /// 기간 변경처럼 목록 내용이 바뀌는 것이 당연한 갱신에서는 읽던 위치를 붙잡지 않는다.
  bool _suppressAnchor = false;
  int _anchorToken = 0;

  /// 막대 탭 이동 요청의 세대 번호. 새 탭, 막대 선택 해제, 사용자 스크롤이 시작되면 올라가서 진행 중인 이동이 취소된다.
  int _moveToken = 0;

  /// 지금 진행 중인 이동 요청의 번호. [_moveToken]과 같으면 이동 중이다(끝나거나 취소되면 달라진다).
  int _movingToken = -1;
  bool get _moving => _movingToken == _moveToken;

  HodlInsightsViewModel get vm => widget.viewModel;

  @override
  void initState() {
    super.initState();
    // 목록을 다시 그리기 전(ListenableBuilder 보다 먼저)에 읽던 행을 기억한다.
    vm.addListener(_rememberAnchor);
  }

  @override
  void dispose() {
    vm.removeListener(_rememberAnchor);
    _scrollController.dispose();
    super.dispose();
  }

  void _selectPeriod(HomeWidgetPeriod period) {
    setState(() => _selectedBar = null);
    _suppressAnchor = true;
    vm.selectActivityPeriod(period);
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

  bool _matches(ActivityEntry entry) => switch (_filter) {
    _ActivityFilter.all => true,
    _ActivityFilter.received => entry.kind == ActivityKind.received,
    _ActivityFilter.sent => entry.kind == ActivityKind.sent,
    _ActivityFilter.organized => entry.kind == ActivityKind.organized,
  };

  /// 막대를 누르면 그 칸의 첫 거래 날짜로 목록을 스크롤하고 막대를 강조한다.
  void _onBarTap(int index, List<HomeDailyActivity> structure, List<ActivityEntry> visible) {
    final next = _selectedBar == index ? null : index;
    final token = ++_moveToken;
    setState(() => _selectedBar = next);
    if (next == null) return;
    final target = visible.where((entry) => ActivityDetailMath.barIndexOf(structure, entry.time) == index);
    if (target.isEmpty) return;
    final day = ActivityDetailMath.dayOf(target.first.time);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToDay(day, token));
  }

  /// 날짜 머리글이 있는 곳으로 스크롤한다. 화면 밖 항목은 지연 생성되므로 항목 번호를 기준으로 먼저 그 근처를 만든다.
  /// 머리글에 닿으면 true, 닿지 못하면 false(성공으로 보지 않는다).
  Future<bool> _scrollToDay(DateTime day, int token) async {
    bool active() => mounted && token == _moveToken;
    if (!active()) return false;
    final key = _dateKeys[day];
    if (key == null || _headerItemIndex[day] == null) return false;
    _movingToken = token;
    final instant = MediaQuery.disableAnimationsOf(context);
    // 이동 중 새 거래가 들어와 목록이 바뀌어도 날짜 머리글의 현재 항목 번호를 다시 읽는다.
    final built = await _buildItem(() => _headerItemIndex[day], key, active: active);
    if (!built || !active()) {
      if (active()) _movingToken = -1;
      return false;
    }
    final keyContext = key.currentContext;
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
    if (active()) _movingToken = -1;
    return true;
  }

  /// 목록 항목 [index]([key]를 가진 항목)가 만들어질 때까지 목록을 옮긴다.
  /// 지금 만들어진 항목 번호 범위와 목표 번호를 비교해 위·아래 어느 쪽이든 옮기고, 추정이 빗나가면 반대로도 돌아온다.
  /// 평균 항목 높이는 목록이 아는 전체 길이를 항목 수로 나눠 추정한다(날짜별 거래 수 편차와 무관).
  /// [active]가 false가 되면(요청이 새 요청으로 대체되거나 사용자가 스크롤을 시작함) 더 옮기지 않고 false로 끝낸다.
  Future<bool> _buildItem(int? Function() indexOf, GlobalKey key, {required bool Function() active}) async {
    for (var attempt = 0; attempt < 400; attempt++) {
      if (!mounted || !active() || !_scrollController.hasClients) return false;
      // 목록이 바뀌면(항목 번호가 밀리면) 목표 번호를 매번 다시 해석한다. 목표가 사라졌으면 끝낸다.
      final index = indexOf();
      if (index == null) return false;
      if (key.currentContext != null) return true;
      final position = _scrollController.position;
      final indexes = [for (final marker in _markers) marker.widget.index];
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
    if (position.pixels <= 1) return;
    final viewBox = position.context.storageContext.findRenderObject();
    if (viewBox is! RenderBox || !viewBox.attached) return;
    final viewTop = viewBox.localToGlobal(Offset.zero).dy;
    String? bestId;
    double? bestDy;
    for (final entry in _rowKeys.entries) {
      final box = entry.value.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final dy = box.localToGlobal(Offset.zero).dy - viewTop;
      if (dy < 0) continue;
      if (bestDy == null || dy < bestDy) {
        bestDy = dy;
        bestId = entry.key;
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
    final key = _rowKeys[anchor.id];
    if (key == null || _rowItemIndex[anchor.id] == null) return; // 필터 등으로 행이 사라졌다.
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final viewBox = position.context.storageContext.findRenderObject();
    if (!await _buildItem(() => _rowItemIndex[anchor.id], key, active: () => mounted && token == _anchorToken)) return;
    if (token != _anchorToken || !mounted || !_scrollController.hasClients) return;
    final box = key.currentContext?.findRenderObject();
    if (box is! RenderBox || viewBox is! RenderBox || !box.attached || !viewBox.attached) return;
    final dy = box.localToGlobal(Offset.zero).dy - viewBox.localToGlobal(Offset.zero).dy;
    final delta = dy - anchor.dy;
    if (delta.abs() > 0.5) {
      position.jumpTo((position.pixels + delta).clamp(position.minScrollExtent, position.maxScrollExtent));
    }
    _pendingAnchor = null;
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
        // 화면 밖 행은 만들지 않도록 항목을 빌더 목록으로 둔다. 거래 목록 카드는 항목마다 카드 조각을 그려 이어 붙인다.
        _headerItemIndex.clear();
        _rowItemIndex.clear();
        final items = <WidgetBuilder>[
          (context) => Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
            child: Text(
              scope,
              key: const Key('transaction-activity-detail-scope'),
              style: CoconutTypography.body3_12.copyWith(color: colors.tertiaryText),
            ),
          ),
          (context) => Hero(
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
          (context) => CoconutLayout.spacing_400h,
          ..._body(
            loading: vm.isLoading,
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
            bottom: false,
            child: NotificationListener<ScrollStartNotification>(
              onNotification: (notification) {
                // 손가락으로 목록을 잡으면 진행 중인 막대 탭 이동을 취소한다.
                if (notification.dragDetails != null) _moveToken++;
                return false;
              },
              child: ListView.builder(
                key: const Key('transaction-activity-detail-list'),
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                itemCount: items.length,
                itemBuilder:
                    (context, index) => _ItemMarker(index: index, owner: _markers, child: items[index](context)),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 본문 카드들을 항목 빌더로 돌려준다. 거래 목록은 날짜 머리글과 행이 각각 한 항목이다.
  List<WidgetBuilder> _body({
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
        (context) => _Card(
          cardKey: const Key('transaction-activity-detail-loading-summary'),
          child: _SkeletonBlock(title: copy.summary_title, lines: 5),
        ),
        (context) => CoconutLayout.spacing_400h,
        (context) => _Card(
          cardKey: const Key('transaction-activity-detail-loading-list'),
          child: _SkeletonBlock(title: copy.list_title, lines: 4),
        ),
      ];
    }
    if (all.isEmpty) {
      return [
        (context) => _Card(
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
        (context) => _Card(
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
    final colors = context.coconutColors;
    // 머리글은 지연 생성되므로 스크롤 대상이 될 키는 미리 만들어 둔다.
    for (final group in groups) {
      _dateKeys.putIfAbsent(group.day, GlobalKey.new);
    }
    final result = <WidgetBuilder>[
      (context) => _Card(
        cardKey: const Key('transaction-activity-detail-summary'),
        child: _SummaryCard(totals: totals, textOf: _text, dateLabelOf: _dateLabel, onOpen: _openTransaction),
      ),
      (context) => CoconutLayout.spacing_400h,
      // 거래 목록 카드: 위쪽 조각(제목·필터) → 날짜 머리글·행 조각 → 마지막 조각이 아래 모서리를 둥글게 한다.
      (context) => _CardSegment(
        key: const Key('transaction-activity-detail-list-card'),
        top: true,
        bottom: groups.isEmpty,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(copy.list_title, style: CoconutTypography.body1_16_Bold.copyWith(color: colors.primaryText)),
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
    for (final (groupIndex, group) in groups.indexed) {
      _headerItemIndex[group.day] = fixedItems + result.length;
      result.add(
        (context) => _CardSegment(
          key: _dateKeys[group.day],
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 12, 0, 4),
            child: Text(_dateLabel(group.day), style: CoconutTypography.body3_12.copyWith(color: colors.secondaryText)),
          ),
        ),
      );
      for (final (rowIndex, entry) in group.entries.indexed) {
        // 같은 지갑에 같은 해시가 겹쳐도 키가 겹치지 않도록 순번을 붙인다.
        final base = '${entry.walletId}-${entry.tx.transactionHash}';
        final id = '$base-${rowCounts[base] = (rowCounts[base] ?? -1) + 1}';
        _rowItemIndex[id] = fixedItems + result.length;
        result.add(
          (context) => _CardSegment(
            key: _rowKeys.putIfAbsent(id, GlobalKey.new),
            bottom: groupIndex == groups.length - 1 && rowIndex == group.entries.length - 1,
            child: _EntryRow(
              entry: entry,
              showWallet: multiWallet,
              textOf: _text,
              onTap: () => _openTransaction(entry),
            ),
          ),
        );
      }
    }
    return result;
  }
}

/// 목록 항목 하나가 만들어져 있는지 추적한다. 화면 밖 항목까지 번호로 이동할 때 현재 만들어진 번호 범위를 알려 준다.
class _ItemMarker extends StatefulWidget {
  final int index;
  final Set<_ItemMarkerState> owner;
  final Widget child;

  const _ItemMarker({required this.index, required this.owner, required this.child});

  @override
  State<_ItemMarker> createState() => _ItemMarkerState();
}

class _ItemMarkerState extends State<_ItemMarker> {
  @override
  void initState() {
    super.initState();
    widget.owner.add(this);
  }

  @override
  void dispose() {
    widget.owner.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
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

/// 하나의 둥근 카드를 항목 여러 개로 나눠 그릴 때의 한 조각.
/// 위·아래 조각만 모서리와 안쪽 여백을 갖고, 가운데 조각은 이어 붙어 한 카드처럼 보인다.
class _CardSegment extends StatelessWidget {
  final Widget child;
  final bool top;
  final bool bottom;

  const _CardSegment({super.key, required this.child, this.top = false, this.bottom = false});

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: EdgeInsets.fromLTRB(20, top ? 20 : 0, 20, bottom ? 20 : 0),
    decoration: BoxDecoration(
      color: context.coconutColors.homeSurface,
      borderRadius: BorderRadius.vertical(top: Radius.circular(top ? 20 : 0), bottom: Radius.circular(bottom ? 20 : 0)),
    ),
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

    Widget bar(int count, Color color, Key key, double width) => Container(
      key: key,
      width: width,
      height: count == 0 ? 0 : math.max(4.0, chartHeight * count / maxCount),
      decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.vertical(top: Radius.circular(3))),
    );

    // 막대가 많아도 겹치지 않게 날짜 글자는 처음·가운데·끝 세 개만 둔다.
    final labelDays = bars.isEmpty ? <DateTime>[] : {bars.first.day, bars[bars.length ~/ 2].day}.toList();
    final lastLabel = bars.isEmpty ? null : (monthly ? bars.last.day : rangeEnd);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 12pt 칸을 쓰는 칩. 좁은 화면·큰 글씨에서는 글자를 줄이지 않고 가로로 스크롤한다.
        // 칩 자체는 공용 HomeSegmentChips를 쓰고, 스크롤은 이 화면에서만 감싼다.
        SingleChildScrollView(
          key: const Key('transaction-activity-detail-periods-scroll'),
          scrollDirection: Axis.horizontal,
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
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: selected == index ? colors.homeBackground : Colors.transparent,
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
                                bar(
                                  day.received,
                                  receivedColor,
                                  Key('transaction-activity-detail-bar-$index-received'),
                                  width,
                                ),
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
            ),
          ),
        ),
        Container(height: 1, color: colors.divider),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final label in [for (final day in labelDays) _label(day), if (lastLabel != null) _label(lastLabel)])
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
          // 긴 번역·큰 글씨에서는 라벨도 줄바꿈한다.
          Flexible(child: label),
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
      _ => entry.isAmountUnknown ? copy.amount_unknown : textOf(entry.sats),
    };
    final time = DateFormat('HH:mm').format(entry.time);
    final memo = entry.tx.memo;
    return GestureDetector(
      key: Key('transaction-activity-row-${entry.walletId}-${entry.tx.transactionHash}'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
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
