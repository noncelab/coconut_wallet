import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/view_model/home/goal_amount_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/goal_reminder/goal_reminder.dart';
import 'package:coconut_wallet/services/home/goal_plan_math.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Item extends Fake implements WalletItemBase {
  _Item(this.id);

  @override
  final int id;
}

class _Data extends Fake implements HomeWidgetsViewModel {
  _Data(this._shares);

  final List<HomeGoalShare> Function() _shares;

  @override
  List<WalletItemBase> get wallets => [for (final share in _shares()) _Item(share.walletId)];

  @override
  List<HomeGoalShare> savingsGoalShares({List<int>? walletIds}) => [
    for (final share in _shares())
      if (walletIds == null || walletIds.contains(share.walletId)) share,
  ];

  @override
  DateTime get now => DateTime(2026, 6, 15);

  @override
  BitcoinUnit get unit => BitcoinUnit.sats;

  @override
  FiatCode get fiat => FiatCode.KRW;

  @override
  int? fiatValueOf(int sats, FiatCode fiatCode) => sats * 2;
}

class _Source extends Fake with ChangeNotifier implements HodlInsightsViewModel {
  _Source(this.goalShares);

  @override
  List<HomeGoalShare> goalShares;

  late final _data = _Data(() => goalShares);

  @override
  HomeWidgetsViewModel get data => _data;

  void change(List<HomeGoalShare> shares) {
    goalShares = shares;
    notifyListeners();
  }
}

class _Scheduler implements GoalReminderScheduler {
  final scheduled = <GoalReminderContent>[];
  int cancels = 0;

  @override
  Future<void> schedule(GoalReminderSettings settings, GoalPlanCycle cycle, GoalReminderContent content) async =>
      scheduled.add(content);

  @override
  Future<void> cancel() async => cancels++;

  @override
  Future<bool?> hasPermission() async => true;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> openSettings() async {}

  @override
  Stream<void> get taps => const Stream.empty();

  @override
  Future<bool> consumeLaunchTap() async => false;
}

HomeGoalShare _share(int id, int balance, int? target) =>
    HomeGoalShare(walletId: id, name: 'w$id', balance: balance, target: target);

void main() {
  late _Scheduler scheduler;
  final models = <GoalAmountViewModel>[];

  Future<void> prefs(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues({
      SharedPrefKeys.kGoalPlanPeriod: 'oneMonth',
      SharedPrefKeys.kGoalPlanCycle: 'monthly',
      ...values,
    });
    await SharedPrefsRepository().init();
  }

  GoalAmountViewModel create(_Source source) {
    final model = GoalAmountViewModel(source, reminder: GoalReminderController(scheduler: scheduler));
    models.add(model);
    return model;
  }

  setUp(() {
    scheduler = _Scheduler();
    GoalReminderController.forgetLiveControllers();
  });
  tearDown(() {
    for (final model in models) {
      model.dispose();
    }
    models.clear();
  });

  group('집계', () {
    test('목표가 있는 지갑만 모아 합산 목표를 만든다', () async {
      await prefs({});
      final model = create(_Source([_share(1, 100, 1000), _share(2, 50, 3000), _share(3, 10, null)]));
      expect(model.targeted.map((s) => s.walletId), [1, 2]);
      expect(model.multiple, isTrue);
      expect(model.goal!.balance, 150);
      expect(model.goal!.target, 4000);
    });

    test('목표가 없으면 합산 목표도 알림 수량도 없다', () async {
      await prefs({});
      final model = create(_Source([_share(1, 100, null)]));
      expect(model.goal, isNull);
      expect(model.multiple, isFalse);
      expect(model.reminderAmountSats, isNull);
    });

    test('칩으로 뺀 지갑은 합산에서 빠지고 마지막 남은 지갑은 뺄 수 없다', () async {
      await prefs({});
      final model = create(_Source([_share(1, 100, 1000), _share(2, 50, 3000)]));
      var notified = 0;
      model.addListener(() => notified++);

      model.toggleWallet(2);
      expect(model.excluded, {2});
      expect(model.goal!.target, 1000);
      model.toggleWallet(1); // 마지막 남은 지갑
      expect(model.excluded, {2});
      expect(notified, 1);

      model.toggleWallet(2);
      expect(model.excluded, isEmpty);
      expect(model.goal!.target, 4000);
      expect(notified, 2);
    });

    test('알림 수량은 칩과 분리해 목표가 있는 모든 지갑 기준이다', () async {
      await prefs({});
      final model = create(_Source([_share(1, 100, 1000), _share(2, 50, 3000)]));
      // 한 달·매월 = 1회: 남은 수량 3850 전부
      final all = model.reminderAmountSats;
      expect(all, 3850);
      model.toggleWallet(2);
      expect(model.reminderAmountSats, all);
    });

    test('다 채웠으면 알림 수량이 없다', () async {
      await prefs({});
      final model = create(_Source([_share(1, 1000, 1000)]));
      expect(model.reminderAmountSats, isNull);
    });
  });

  group('알림 예약 동기화', () {
    test('꺼져 있으면 만들어도 플러그인을 부르지 않는다', () async {
      await prefs({});
      create(_Source([_share(1, 0, 1000)]));
      await pumpEventQueue();
      expect(scheduler.scheduled, isEmpty);
      expect(scheduler.cancels, 0);
    });

    test('만들기만 해서는 예약하지 않고, 계획을 바꾸면 수량 표시 설정에 따라 예약한다', () async {
      await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true,"showAmount":true}'});
      final model = create(_Source([_share(1, 0, 1000)]));
      await pumpEventQueue();
      expect(scheduler.scheduled, isEmpty, reason: '앱 시작·데이터 변경은 GoalReminderSync가 맡는다');
      model.plan.selectCycle(GoalPlanCycle.weekly);
      await pumpEventQueue();
      expect(scheduler.scheduled.single.body, contains('250'));

      scheduler.scheduled.clear();
      await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true}'});
      GoalReminderController.forgetLiveControllers();
      final hidden = create(_Source([_share(1, 0, 1000)]));
      hidden.plan.selectCycle(GoalPlanCycle.weekly);
      await pumpEventQueue();
      expect(scheduler.scheduled.single.body, isNot(contains('250')));
    });

    test('설정·계획을 바꾸면 다시 맞추고 같은 내용이면 다시 예약하지 않는다. 잔액 변화는 앱 수준 갱신자가 맡는다', () async {
      await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true,"showAmount":true}'});
      final source = _Source([_share(1, 0, 1000)]);
      final model = create(source);
      model.plan.selectCycle(GoalPlanCycle.weekly); // 계획이 바뀐 순간 맞춘다
      await pumpEventQueue();
      final before = scheduler.scheduled.length;

      source.change([_share(1, 0, 1000)]); // 같은 내용
      source.change([_share(1, 400, 1000)]); // 잔액 변화: 화면은 다시 그리기만 하고 예약은 GoalReminderSync가 한다
      await pumpEventQueue();
      expect(scheduler.scheduled, hasLength(before));

      model.plan.selectCycle(GoalPlanCycle.monthly);
      await pumpEventQueue();
      expect(scheduler.scheduled, hasLength(before + 1));
      expect(scheduler.scheduled.last.body, contains('600'));
    });

    test('칩 조작은 예약을 다시 하지 않는다', () async {
      await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true,"showAmount":true}'});
      final model = create(_Source([_share(1, 0, 1000), _share(2, 0, 2000)]));
      model.plan.selectCycle(GoalPlanCycle.weekly);
      await pumpEventQueue();
      expect(scheduler.scheduled, hasLength(1));
      model.toggleWallet(2);
      await pumpEventQueue();
      expect(scheduler.scheduled, hasLength(1));
    });

    test('D-01: 마지막 목표가 사라져 취소한 알림은 화면을 다시 열어도 다시 예약하지 않는다', () async {
      await prefs({
        SharedPrefKeys.kGoalReminder: '{"enabled":true,"showAmount":true}',
        SharedPrefKeys.kWalletTargetSatsMap: '{"1":1000}',
      });
      await GoalReminderController.cancelIfNoGoal([2], scheduler: scheduler);
      expect(scheduler.cancels, 1);
      create(_Source([_share(2, 0, null)]));
      await pumpEventQueue();
      expect(scheduler.scheduled, isEmpty);
    });

    test('dispose 뒤에는 원본이 바뀌어도 예약하지 않는다', () async {
      await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true,"showAmount":true}'});
      final source = _Source([_share(1, 0, 1000)]);
      final model = GoalAmountViewModel(source, reminder: GoalReminderController(scheduler: scheduler));
      await pumpEventQueue();
      model.dispose();
      scheduler.scheduled.clear();
      source.change([_share(1, 500, 1000)]);
      await pumpEventQueue();
      expect(scheduler.scheduled, isEmpty);
    });
  });
}
