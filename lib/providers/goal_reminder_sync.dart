import 'dart:async';

import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/view_model/home/goal_plan_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/goal_reminder/goal_reminder.dart';
import 'package:coconut_wallet/services/goal_reminder/goal_reminder_amount.dart';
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
    _request(verifyReservation: true); // 앱 시작
  }

  /// 앱 시작 때 만드는 갱신자. 앱 provider가 쓰는 연결을 한곳에 두어 테스트할 수 있게 한다.
  static GoalReminderSync forApp({
    required WalletProvider walletProvider,
    required PreferenceProvider preferences,
    required NodeProvider nodeProvider,
    SharedPrefsRepository? sharedPrefs,
    GoalReminderController? reminder,
  }) {
    final prefs = sharedPrefs ?? SharedPrefsRepository();
    return GoalReminderSync(
      dataChanges: Listenable.merge([
        walletProvider,
        walletProvider.walletLoadStateNotifier,
        walletProvider.walletItemListNotifier,
        preferences,
        nodeProvider,
        nodeProvider.currentBlockNotifier,
        prefs.targetChanges,
        prefs.hodlSelectionChanges,
      ]),
      isReady: () => walletProvider.walletLoadState == WalletLoadState.loadCompleted,
      walletIds: () => scopedWalletIds(prefs, [for (final wallet in walletProvider.walletItemList) wallet.id]),
      // 홈의 가짜 잔액은 알림 계산에 쓰지 않는다. 화면(목표 수량)도 실제 잔액으로 계산한다.
      balanceOf: (id) => walletProvider.getWalletBalance(id).total,
      targetSatsOf: prefs.getWalletTargetSats,
      amountText: (sats) => preferences.currentUnit.displayBitcoinAmount(sats, withUnit: true),
      reminder: reminder,
    );
  }

  /// 알림 수량의 입력 범위. 화면(HODL 인사이트)과 같은 [GoalReminderAmount.scope]를 쓴다.
  static List<int> scopedWalletIds(SharedPrefsRepository preferences, List<int> existingIds) =>
      GoalReminderAmount.scope(saved: preferences.getHodlInsightsWalletIds(), existingIds: existingIds);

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
  bool _verifyRequested = false;
  bool _disposed = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 재개 때는 같은 내용이어도 OS에 예약이 남아 있는지 확인한다(그 사이 OS가 예약을 지웠을 수 있다)
    if (state == AppLifecycleState.resumed) _request(verifyReservation: true);
  }

  /// 같은 이벤트 루프 안의 여러 변경(동기화 중 연속 알림)은 한 번으로 모은다.
  /// 모은 요청 중 하나라도 [verifyReservation]이면 그 한 번은 OS 예약 존재를 확인한다.
  void _request({bool verifyReservation = false}) {
    if (_disposed) return;
    _verifyRequested = _verifyRequested || verifyReservation;
    if (_requested) return;
    _requested = true;
    scheduleMicrotask(() {
      _requested = false;
      final verify = _verifyRequested;
      _verifyRequested = false;
      if (!_disposed) sync(verifyReservation: verify);
    });
  }

  /// 지금 저장된 설정·목표·계획·잔액으로 예약을 맞춘다. 내용이 같으면 컨트롤러가 다시 예약하지 않는다.
  /// [verifyReservation]이면 같은 내용이어도 OS에 예약이 남아 있는지 확인해 없으면 다시 예약한다(앱 시작·재개).
  void sync({bool verifyReservation = false}) {
    if (_disposed || !_isReady()) return;
    _reminder.reloadSettings();
    final totals = GoalReminderAmount.totals(walletIds: _walletIds(), targetOf: _targetSatsOf, balanceOf: _balanceOf);
    // 유효한 목표 범위가 없으면 예약하지 않고, 앞서 예약한 이전 수량 알림은 지운다(목표를 지운 경로와 무관하게 여기서 한 번에).
    if (totals == null) {
      unawaited(_reminder.cancelForNoGoal());
      return;
    }
    final plan = GoalPlanViewModel(today: _now());
    try {
      final amountSats = totals.amountSats(plan.perInstallment);
      final content = GoalReminderContent.of(
        plan.cycle,
        amount: _reminder.settings.showAmount && amountSats != null ? _amountText(amountSats) : null,
      );
      unawaited(_reminder.sync(plan.cycle, content, verifyReservation: verifyReservation));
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
