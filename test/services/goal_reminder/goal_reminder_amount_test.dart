import 'package:coconut_wallet/services/goal_reminder/goal_reminder_amount.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('scope', () {
    test('저장된 선택이 없으면 모든 지갑', () {
      expect(GoalReminderAmount.scope(saved: null, existingIds: [1, 2, 3]), [1, 2, 3]);
    });

    test('저장된 선택은 그 범위, 없어진 지갑은 제외', () {
      expect(GoalReminderAmount.scope(saved: [2, 99], existingIds: [1, 2, 3]), [2]);
    });

    test('선택한 지갑이 모두 사라졌으면 모든 지갑으로 돌아간다', () {
      expect(GoalReminderAmount.scope(saved: [98, 99], existingIds: [1, 2]), [1, 2]);
    });
  });

  group('totals', () {
    int? targetOf(int id) => {1: 1000, 2: 3000, 3: null, 4: 0}[id];
    int balanceOf(int id) => {1: 400, 2: 500, 3: 100, 4: 50}[id] ?? 0;

    test('목표가 있는 지갑(목표 > 0)의 남은 수량만 합친다', () {
      final totals = GoalReminderAmount.totals(walletIds: [1, 2, 3, 4], targetOf: targetOf, balanceOf: balanceOf)!;
      expect(totals.walletIds, [1, 2]);
      expect(totals.remaining, 600 + 2500);
    });

    test('범위 안에 목표가 있는 지갑이 없으면 null', () {
      expect(GoalReminderAmount.totals(walletIds: [3, 4], targetOf: targetOf, balanceOf: balanceOf), isNull);
      expect(GoalReminderAmount.totals(walletIds: const [], targetOf: targetOf, balanceOf: balanceOf), isNull);
    });

    test('이미 달성했으면 수량이 없고, 남았으면 계획 함수로 나눈다', () {
      final done = GoalReminderAmount.totals(walletIds: [1], targetOf: targetOf, balanceOf: (_) => 1500)!;
      expect(done.remaining, lessThan(0));
      expect(done.amountSats((remaining) => remaining ~/ 2), isNull);

      final left = GoalReminderAmount.totals(walletIds: [1], targetOf: targetOf, balanceOf: balanceOf)!;
      expect(left.amountSats((remaining) => remaining ~/ 2), 300);
    });
  });
}
