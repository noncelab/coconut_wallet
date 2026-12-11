import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/providers/view_model/home/goal_plan_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/services/goal_reminder/goal_reminder.dart';
import 'package:flutter/foundation.dart';

/// 목표 수량 화면의 상태·집계. 칩으로 뺀 지갑, 목표 합계, 모으기 계획 수량과 모으기 알림 예약 동기화를 맡는다.
/// 화면은 이 모델을 구독해 그리고 이동·시트만 맡는다.
class GoalAmountViewModel extends ChangeNotifier {
  final HodlInsightsViewModel _source;
  final GoalPlanViewModel plan;
  final GoalReminderController reminder;
  final bool _ownsPlan;
  final bool _ownsReminder;
  bool _disposed = false;

  /// 칩을 눌러 합산에서 뺀 지갑. 이 모델이 살아 있는 동안만 유지한다.
  final Set<int> _excluded = {};

  GoalAmountViewModel(this._source, {GoalPlanViewModel? plan, GoalReminderController? reminder})
    : plan = plan ?? GoalPlanViewModel(today: _source.data.now),
      reminder = reminder ?? GoalReminderController(),
      _ownsPlan = plan == null,
      _ownsReminder = reminder == null {
    _source.addListener(_onSourceChanged);
    this.plan.addListener(_onSettingsChanged);
    this.reminder.addListener(_onSettingsChanged);
  }

  Set<int> get excluded => Set.unmodifiable(_excluded);

  /// 목표를 정한 지갑들
  List<HomeGoalShare> get targeted => [
    for (final share in _source.goalShares)
      if (share.hasTarget) share,
  ];

  /// 목표가 여러 지갑에 걸쳐 있을 때만 그 지갑들을 칩과 지갑별 목표로 나눠 보여 준다.
  bool get multiple => targeted.length > 1;

  /// 합산에 넣는 지갑. 목표를 고치다 남은 지갑이 모두 꺼진 상태가 되면 다시 모두 넣는다.
  List<HomeGoalShare> get included {
    final all = targeted;
    final kept = [
      for (final share in all)
        if (all.length <= 1 || !_excluded.contains(share.walletId)) share,
    ];
    return kept.isEmpty ? all : kept;
  }

  /// 합산한 목표. 목표를 정한 지갑이 없으면 null
  HomeSavingsGoal? get goal {
    final shares = included;
    if (shares.isEmpty) return null;
    return HomeSavingsGoal(
      balance: shares.fold(0, (sum, share) => sum + share.balance),
      target: shares.fold(0, (sum, share) => sum + share.target!),
    );
  }

  /// 알림에 쓰는 이번에 모을 수량. 칩(이 화면에서만 유지)과 분리해 목표가 있는 모든 지갑 기준으로 계산한다.
  /// 모으기 계획이 없으면(목표 없음·이미 달성) null
  int? get reminderAmountSats {
    final remaining = targeted.fold(0, (sum, share) => sum + (share.target! - share.balance));
    return remaining > 0 ? plan.perInstallment(remaining) : null;
  }

  DateTime get today => _source.data.now;

  /// 칩을 눌러 지갑을 빼거나 다시 넣는다. 마지막 남은 지갑은 뺄 수 없다.
  void toggleWallet(int walletId) {
    if (!_excluded.remove(walletId)) {
      final included = targeted.where((share) => !_excluded.contains(share.walletId)).length;
      if (included <= 1) return;
      _excluded.add(walletId);
    }
    notifyListeners();
  }

  String number(int sats) => _source.data.unit.displayBitcoinAmount(sats);
  String text(int sats) => _source.data.unit.displayBitcoinAmount(sats, withUnit: true);

  /// 법정화폐 환산값. 시세가 없으면 null
  int? fiatValue(int sats) => _source.data.fiatValueOf(sats, _source.data.fiat);

  FiatCode get fiat => _source.data.fiat;

  void refreshPermission() => reminder.refreshPermission();

  /// 잔액·목표가 바뀐 것은 화면만 다시 그린다. 예약 본문의 수량은 화면 밖에서도 돌아가는 [GoalReminderSync]가 맞춘다.
  void _onSourceChanged() {
    if (_disposed) return;
    notifyListeners();
  }

  /// 알림 설정·계획을 바꾼 순간에는 이 화면이 바로 예약을 맞춘다.
  void _onSettingsChanged() {
    if (_disposed) return;
    _syncReminder();
    notifyListeners();
  }

  /// 지금 계획·설정·수량으로 예약을 맞춘다. 내용이 같으면 컨트롤러가 다시 예약하지 않는다.
  void _syncReminder() {
    final amountSats = reminderAmountSats;
    final content = GoalReminderContent.of(
      plan.cycle,
      amount: reminder.settings.showAmount && amountSats != null ? text(amountSats) : null,
    );
    reminder.sync(plan.cycle, content);
  }

  @override
  void dispose() {
    _disposed = true;
    _source.removeListener(_onSourceChanged);
    plan.removeListener(_onSettingsChanged);
    reminder.removeListener(_onSettingsChanged);
    if (_ownsPlan) plan.dispose();
    if (_ownsReminder) reminder.dispose();
    super.dispose();
  }
}
