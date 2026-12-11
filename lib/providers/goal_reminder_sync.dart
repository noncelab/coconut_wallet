import 'dart:async';

import 'package:coconut_wallet/providers/view_model/home/goal_plan_view_model.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/goal_reminder/goal_reminder.dart';
import 'package:flutter/widgets.dart';

/// 앱이 켜져 있는 동안 잔액·목표·계획이 바뀌면 OS에 예약된 모으기 알림 본문(이번에 모을 수량)을 다시 맞춘다.
/// 목표 수량 화면이 닫혀 있어도 동작하므로 알림 수량이 화면을 닫은 시점 값에 머물지 않는다.
/// 책임: 이 클래스는 데이터 변경·앱 시작·앱 재개에서 맞춘다. 알림 설정(켜기·시각·수량 표시)과 계획을 바꾸는 순간의
/// 예약은 목표 수량 화면의 모델이 맡는다. 모든 예약·취소는 [GoalReminderController]의 공통 직렬화 줄을 지난다.
/// 알림 수량은 화면 칩과 무관하게 저장된 범위 전체(목표가 있는 모든 지갑) 기준이다.
class GoalReminderSync with WidgetsBindingObserver {
  GoalReminderSync({
    required Listenable dataChanges,
    required bool Function() isReady,
    required List<int> Function() walletIds,
    required int Function(int walletId) balanceOf,
    required int? Function(int walletId) targetSatsOf,
    required String Function(int sats) amountText,
    GoalReminderController? reminder,
    DateTime Function()? now,
  }) : _dataChanges = dataChanges,
       _isReady = isReady,
       _walletIds = walletIds,
       _balanceOf = balanceOf,
       _targetSatsOf = targetSatsOf,
       _amountText = amountText,
       _now = now ?? DateTime.now,
       _reminder = reminder ?? GoalReminderController(),
       _ownsReminder = reminder == null {
    _dataChanges.addListener(_request);
    WidgetsBinding.instance.addObserver(this);
    _request(); // 앱 시작
  }

  /// 알림 수량의 입력 범위. 화면(HODL 인사이트)과 같은 저장된 지갑 선택을 쓰고, 선택이 없으면 모든 지갑이다.
  static List<int> scopedWalletIds(SharedPrefsRepository preferences, List<int> existingIds) {
    final selected = preferences.getHodlInsightsWalletIds();
    if (selected == null) return existingIds;
    final existing = existingIds.toSet();
    final scoped = [
      for (final id in selected)
        if (existing.contains(id)) id,
    ];
    // 화면과 같다: 선택한 지갑이 모두 사라졌으면 모든 지갑으로 돌아간다
    return scoped.isEmpty ? existingIds : scoped;
  }

  final Listenable _dataChanges;
  final bool Function() _isReady;
  final List<int> Function() _walletIds;
  final int Function(int walletId) _balanceOf;
  final int? Function(int walletId) _targetSatsOf;
  final String Function(int sats) _amountText;
  final DateTime Function() _now;
  final GoalReminderController _reminder;
  final bool _ownsReminder;
  bool _requested = false;
  bool _disposed = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _request();
  }

  /// 같은 이벤트 루프 안의 여러 변경(동기화 중 연속 알림)은 한 번으로 모은다.
  void _request() {
    if (_disposed || _requested) return;
    _requested = true;
    scheduleMicrotask(() {
      _requested = false;
      if (!_disposed) sync();
    });
  }

  /// 지금 저장된 설정·목표·계획·잔액으로 예약을 맞춘다. 내용이 같으면 컨트롤러가 다시 예약하지 않는다.
  void sync() {
    if (_disposed || !_isReady()) return;
    _reminder.reloadSettings();
    final targeted = [
      for (final id in _walletIds())
        if ((_targetSatsOf(id) ?? 0) > 0) id,
    ];
    // 유효한 목표가 없으면 예약하지 않는다(목표가 사라져 취소한 알림을 다시 만들지 않는다)
    if (targeted.isEmpty) {
      // 다만 앞서 지우지 못한 예약이 있으면(취소 표식) 지운다
      unawaited(_reminder.retryPendingCancel());
      return;
    }
    final remaining = targeted.fold(0, (sum, id) => sum + (_targetSatsOf(id)! - _balanceOf(id)));
    final plan = GoalPlanViewModel(today: _now());
    try {
      final amountSats = remaining > 0 ? plan.perInstallment(remaining) : null;
      final content = GoalReminderContent.of(
        plan.cycle,
        amount: _reminder.settings.showAmount && amountSats != null ? _amountText(amountSats) : null,
      );
      unawaited(_reminder.sync(plan.cycle, content));
    } finally {
      plan.dispose();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _dataChanges.removeListener(_request);
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsReminder) _reminder.dispose();
  }
}
