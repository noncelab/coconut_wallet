/// 모으기 알림의 "이번에 모을 수량"을 계산하는 단일 정의. 목표 수량 화면(GoalAmountViewModel)과 앱 수준 갱신자
/// (GoalReminderSync)가 같은 입력으로 같은 수량을 만들도록 둘 다 이 함수를 쓴다.
///
/// 입력 규칙
/// - 잔액은 실제 잔액이다. 홈의 가짜 잔액 옵션은 알림 계산에 적용하지 않는다(호출하는 쪽이 실제 잔액을 넘긴다).
/// - 지갑 범위는 저장된 HODL 지갑 선택이 있으면 그 범위(없어진 지갑은 제외), 선택이 없거나 선택한 지갑이 모두
///   사라졌으면 모든 지갑이다. 진입한 홈 위젯의 범위는 저장되지 않으므로 알림 계산에 쓰지 않는다.
/// - 범위 안에서 목표를 정한 지갑(목표 > 0)의 남은 수량 합계를 모으기 계획으로 나눈다.
class GoalReminderAmount {
  const GoalReminderAmount._();

  /// 알림 수량의 지갑 범위. [saved]는 저장된 HODL 지갑 선택(없으면 null), [existingIds]는 지금 있는 모든 지갑.
  static List<int> scope({required List<int>? saved, required Iterable<int> existingIds}) {
    final all = existingIds.toList();
    if (saved == null) return all;
    final existing = all.toSet();
    final scoped = [
      for (final id in saved)
        if (existing.contains(id)) id,
    ];
    return scoped.isEmpty ? all : scoped;
  }

  /// [walletIds] 안에서 목표가 있는 지갑의 합계. 목표가 있는 지갑이 하나도 없으면 null.
  static GoalReminderTotals? totals({
    required Iterable<int> walletIds,
    required int? Function(int walletId) targetOf,
    required int Function(int walletId) balanceOf,
  }) {
    final targeted = [
      for (final id in walletIds)
        if ((targetOf(id) ?? 0) > 0) id,
    ];
    if (targeted.isEmpty) return null;
    final remaining = targeted.fold(0, (sum, id) => sum + (targetOf(id)! - balanceOf(id)));
    return GoalReminderTotals(targeted, remaining);
  }
}

/// 범위 안에서 목표가 있는 지갑들과 남은 수량(음수면 이미 달성)
class GoalReminderTotals {
  final List<int> walletIds;
  final int remaining;

  const GoalReminderTotals(this.walletIds, this.remaining);

  /// 모으기 계획 한 번에 모을 수량. 이미 달성했으면 null
  int? amountSats(int Function(int remaining) perInstallment) => remaining > 0 ? perInstallment(remaining) : null;
}
