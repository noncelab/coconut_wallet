import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/services/home/activity_detail_math.dart';
import 'package:coconut_wallet/services/home/utxo_summary_detail_math.dart';
import 'package:flutter/foundation.dart';

/// 거래 목록의 유형 필터
enum ActivityFilter {
  all,
  received,
  sent,
  organized;

  bool matches(ActivityEntry entry) => switch (this) {
    ActivityFilter.all => true,
    ActivityFilter.received => entry.kind == ActivityKind.received,
    ActivityFilter.sent => entry.kind == ActivityKind.sent,
    ActivityFilter.organized => entry.kind == ActivityKind.organized,
  };
}

/// 한 번 그릴 때 쓰는 집계 결과 묶음
class TransactionActivityState {
  final bool isLoading;
  final HomeWidgetPeriod period;

  /// 기간 안 막대 구조(막대·월별 여부·일수)
  final ({List<HomeDailyActivity> bars, bool monthly, int days}) structure;

  /// 범위 안 지갑(id·이름)
  final List<({int id, String name})> wallets;

  /// 앱에 있는 지갑 수. 범위가 전체인지 가르는 데 쓴다.
  final int totalWalletCount;
  final DateTime now;

  /// 기간의 첫 날
  final DateTime start;

  /// 범위 안 모든 거래(기간 무관). 빈 상태 문구가 마지막 거래일을 알아야 해서다.
  final List<ActivityEntry> all;

  /// 기간 안 거래
  final List<ActivityEntry> inPeriod;

  /// 기간 안 거래를 막대에 모은 것
  final List<HomeDailyActivity> bars;
  final ActivityDetailTotals totals;

  /// 필터를 통과한 기간 안 거래(목록에 보이는 것)
  final List<ActivityEntry> visible;

  const TransactionActivityState({
    required this.isLoading,
    required this.period,
    required this.structure,
    required this.wallets,
    required this.totalWalletCount,
    required this.now,
    required this.start,
    required this.all,
    required this.inPeriod,
    required this.bars,
    required this.totals,
    required this.visible,
  });
}

/// '거래 활동' 상세의 상태·집계. 유형 필터와 선택한 막대를 갖고, 범위 안 거래를 모아 기간 요약·막대·목록으로 가른다.
/// 스크롤 위치·읽던 행 보정은 화면이 맡는다.
class TransactionActivityViewModel extends ChangeNotifier {
  final HodlInsightsViewModel _insights;
  ActivityFilter _filter = ActivityFilter.all;
  int? _selectedBar;

  /// 탐색 중에는 차트만 갱신한다. 거래 집계와 목록은 손을 뗄 때까지 유지한다.
  final barPreview = ValueNotifier<int?>(null);

  bool previewBar(int index) {
    final previous = barPreview.value;
    barPreview.value = index;
    return previous != null && previous != index;
  }

  void cancelPreview() => barPreview.value = null;

  TransactionActivityViewModel({required HodlInsightsViewModel insights}) : _insights = insights {
    _insights.addListener(_onInsightsChanged);
  }

  bool _deferUpdates = false;
  bool _pendingUpdate = false;

  void _onInsightsChanged() {
    if (_deferUpdates) {
      _pendingUpdate = true;
      return;
    }
    notifyListeners();
  }

  /// 드래그와 관성 이동 중에는 외부 갱신만 모은다. 필터·막대 선택은 즉시 반영한다.
  void deferUpdates() => _deferUpdates = true;

  void resumeUpdates() {
    _deferUpdates = false;
    if (!_pendingUpdate) return;
    _pendingUpdate = false;
    notifyListeners();
  }

  ActivityFilter get filter => _filter;
  int? get selectedBar => _selectedBar;

  void selectFilter(ActivityFilter filter) {
    _filter = filter;
    notifyListeners();
  }

  /// 기간을 바꾸면 막대 선택은 풀린다.
  void selectPeriod(HomeWidgetPeriod period) {
    cancelPreview();
    _selectedBar = null;
    _insights.selectActivityPeriod(period);
    notifyListeners();
  }

  /// 막대를 누른다. 이미 선택한 막대면 선택을 풀고 null, 아니면 그 막대를 고르고 번호를 돌려준다.
  int? toggleBar(int index, {bool dragged = false}) {
    cancelPreview();
    final next = !dragged && _selectedBar == index ? null : index;
    _selectedBar = next;
    notifyListeners();
    return next;
  }

  // 미확정 거래는 날짜별 목록과 차트 이동 대상에서 분리한다.
  List<({DateTime? day, List<ActivityEntry> entries})> listGroups(List<ActivityEntry> visible) {
    final pending = visible.where((entry) => entry.isPending).toList();
    return [
      if (pending.isNotEmpty) (day: null, entries: pending),
      ...ActivityDetailMath.groupByDay(visible.where((entry) => !entry.isPending)),
    ];
  }

  /// 선택한 막대 칸의 첫 거래가 있는 날. 그 칸에 보이는 거래가 없으면 null.
  DateTime? firstDayOfBar(int index, List<HomeDailyActivity> structure, List<ActivityEntry> visible) {
    final target = visible.where(
      (entry) => !entry.isPending && ActivityDetailMath.barIndexOf(structure, entry.time) == index,
    );
    if (target.isEmpty) return null;
    return ActivityDetailMath.dayOf(target.first.time);
  }

  /// 기준 시각(오늘). 날짜 머리글이 올해인지 가르는 데 쓴다.
  DateTime get now => _insights.data.now;

  String amountText(int sats) => _insights.data.unit.displayBitcoinAmount(sats, withUnit: true);

  /// 지금 상태로 집계한 결과. 그릴 때마다 한 번 부른다.
  TransactionActivityState compute() {
    final data = _insights.data;
    final structure = _insights.activityBars;
    final ids = UtxoSummaryDetailMath.walletsInScope(data.wallets.map((wallet) => wallet.id), _insights.walletIds);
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
    return TransactionActivityState(
      isLoading: _insights.isLoading,
      period: _insights.activityPeriod,
      structure: structure,
      wallets: wallets,
      totalWalletCount: data.wallets.length,
      now: now,
      start: start,
      all: all,
      inPeriod: inPeriod,
      bars: ActivityDetailMath.bars(structure.bars, inPeriod),
      totals: ActivityDetailMath.totals(inPeriod),
      visible: inPeriod.where(_filter.matches).toList(),
    );
  }

  @override
  void dispose() {
    barPreview.dispose();
    _insights.removeListener(_onInsightsChanged);
    super.dispose();
  }
}
