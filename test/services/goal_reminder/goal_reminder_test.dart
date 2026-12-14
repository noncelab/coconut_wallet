import 'dart:async';
import 'dart:convert';

import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/goal_reminder/goal_reminder.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/goal_plan_card.dart' show GoalPlanCycle;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('GoalReminderSchedule.next', () {
    const settings = GoalReminderSettings(hour: 21, minute: 0, weekday: DateTime.monday, dayOfMonth: 15);

    test('daily fires today if the time is still ahead, otherwise tomorrow', () {
      expect(
        GoalReminderSchedule.next(DateTime(2026, 11, 11, 20, 59), settings, GoalPlanCycle.daily),
        DateTime(2026, 11, 11, 21),
      );
      expect(
        GoalReminderSchedule.next(DateTime(2026, 11, 11, 21), settings, GoalPlanCycle.daily),
        DateTime(2026, 11, 12, 21),
      );
    });

    test('weekly fires on the next chosen weekday', () {
      // 2026-11-11 is a Wednesday.
      expect(
        GoalReminderSchedule.next(DateTime(2026, 11, 11, 9), settings, GoalPlanCycle.weekly),
        DateTime(2026, 11, 16, 21),
      );
      // Monday after the time has passed moves to the following Monday.
      expect(
        GoalReminderSchedule.next(DateTime(2026, 11, 16, 22), settings, GoalPlanCycle.weekly),
        DateTime(2026, 11, 23, 21),
      );
    });

    test('monthly fires on the chosen day this month or next month', () {
      expect(
        GoalReminderSchedule.next(DateTime(2026, 11, 11), settings, GoalPlanCycle.monthly),
        DateTime(2026, 11, 15, 21),
      );
      expect(
        GoalReminderSchedule.next(DateTime(2026, 12, 20), settings, GoalPlanCycle.monthly),
        DateTime(2027, 1, 15, 21),
      );
    });
  });

  group('GoalReminderSettings', () {
    test('round-trips through JSON and falls back on bad values', () {
      const settings = GoalReminderSettings(
        enabled: true,
        hour: 7,
        minute: 30,
        weekday: DateTime.friday,
        dayOfMonth: 28,
        showAmount: true,
      );
      expect(GoalReminderSettings.fromJsonString(jsonEncode(settings.toJson())), settings);
      expect(GoalReminderSettings.fromJsonString(null), const GoalReminderSettings());
      expect(GoalReminderSettings.fromJsonString('not json'), const GoalReminderSettings());
      final broken = GoalReminderSettings.fromJsonString(jsonEncode({'enabled': true, 'hour': 30, 'dayOfMonth': 31}));
      expect(broken.enabled, isTrue);
      expect(broken.hour, const GoalReminderSettings().hour);
      expect(broken.dayOfMonth, const GoalReminderSettings().dayOfMonth);
    });

    test('hides the amount by default', () {
      expect(const GoalReminderSettings().showAmount, isFalse);
    });
  });

  group('GoalReminderContent', () {
    setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

    test('includes the amount only when given', () {
      final withAmount = GoalReminderContent.of(GoalPlanCycle.weekly, amount: '0.01 BTC');
      final withoutAmount = GoalReminderContent.of(GoalPlanCycle.weekly);
      expect(withAmount.body, contains('0.01 BTC'));
      expect(withoutAmount.body, isNot(contains('BTC')));
      expect(withAmount.title, t.hodl_insights.goal_reminder_notification_title);
      expect(withoutAmount.title, t.hodl_insights.goal_reminder_notification_title);
    });
  });

  group('GoalReminderController.sync', () {
    test('never touches the plugin when the reminder was never turned on', () async {
      final scheduler = _CountingScheduler();
      final controller = GoalReminderController(scheduler: scheduler);
      await controller.sync(GoalPlanCycle.weekly, const GoalReminderContent('t', 'b'));
      await controller.sync(GoalPlanCycle.daily, const GoalReminderContent('t', 'b'));
      expect(scheduler.calls, 0);
    });

    test('retries the same request after a failed schedule instead of recording it as applied', () async {
      final scheduler = _CountingScheduler(fail: true);
      final controller = GoalReminderController(scheduler: scheduler);
      await controller.setEnabled(true);
      const content = GoalReminderContent('t', 'b');
      await controller.sync(GoalPlanCycle.weekly, content);
      await controller.sync(GoalPlanCycle.weekly, content);
      expect(scheduler.calls, 2);
    });

    test('does not repeat a successful schedule for the same content', () async {
      final scheduler = _CountingScheduler();
      final controller = GoalReminderController(scheduler: scheduler);
      await controller.setEnabled(true);
      const content = GoalReminderContent('t', 'b');
      await controller.sync(GoalPlanCycle.weekly, content);
      await controller.sync(GoalPlanCycle.weekly, content);
      expect(scheduler.calls, 1);
    });

    test('cancels once after being turned off', () async {
      final scheduler = _CountingScheduler();
      final controller = GoalReminderController(scheduler: scheduler);
      await controller.setEnabled(true);
      const content = GoalReminderContent('t', 'b');
      await controller.sync(GoalPlanCycle.weekly, content);
      await controller.setEnabled(false);
      await controller.sync(GoalPlanCycle.weekly, content);
      await controller.sync(GoalPlanCycle.daily, content);
      expect(scheduler.cancels, 1);
    });

    test('a slow earlier schedule cannot overwrite the latest turned-off state', () async {
      final scheduler = _GatedScheduler();
      final controller = GoalReminderController(scheduler: scheduler);
      await controller.setEnabled(true);
      const content = GoalReminderContent('t', 'b');
      final first = controller.sync(GoalPlanCycle.weekly, content);
      await pumpEventQueue();
      await controller.setEnabled(false);
      final second = controller.sync(GoalPlanCycle.weekly, content);
      scheduler.gate.complete();
      await Future.wait([first, second]);
      expect(scheduler.log, ['schedule started', 'schedule done', 'cancel']);
    });
  });
  _resetTests();
}

/// 초기화·목표 해제로 예약을 지우는 경로(PR #808 리뷰 2: 초기화 뒤에도 알림이 계속 울림)
void _resetTests() {
  group('GoalReminderController reset and cleanup', () {
    const content = GoalReminderContent('t', 'b');

    setUp(GoalReminderController.forgetLiveControllers);

    Future<void> prefs(Map<String, Object> values) async {
      SharedPreferences.setMockInitialValues(values);
      await SharedPrefsRepository().init();
    }

    test('an app reset cancels the scheduled reminder even without a live controller', () async {
      await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true}'});
      final scheduler = _CountingScheduler();
      await GoalReminderController.beginAppReset();
      await SharedPrefsRepository().deleteMultipleKeys(SharedPrefKeys.keysToReset);
      await GoalReminderController.resetForAppReset(scheduler: scheduler);
      expect(scheduler.cancels, 1);
      expect(SharedPrefsRepository().getBool(SharedPrefKeys.kGoalReminderCancelPending), isFalse);
    });

    test('a reset waits for the schedule in progress, ignores new requests and cancels last', () async {
      await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true}'});
      final scheduler = _GatedScheduler();
      final controller = GoalReminderController(scheduler: scheduler);
      addTearDown(controller.dispose);
      final inFlight = controller.sync(GoalPlanCycle.weekly, content);
      await pumpEventQueue();
      expect(scheduler.log, ['schedule started']);
      await GoalReminderController.beginAppReset();
      await SharedPrefsRepository().deleteMultipleKeys(SharedPrefKeys.keysToReset);
      final reset = GoalReminderController.resetForAppReset();
      await controller.sync(GoalPlanCycle.daily, content); // 초기화 중이라 무시
      scheduler.gate.complete();
      await inFlight;
      await reset;
      expect(scheduler.log, ['schedule started', 'schedule done', 'cancel']);
      expect(controller.settings.enabled, isFalse);
    });

    test('a cancel that fails is done again on the next run even though the reminder is now off', () async {
      await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true}'});
      final failing = _CountingScheduler()..failCancel = true;
      await GoalReminderController.beginAppReset();
      await SharedPrefsRepository().deleteMultipleKeys(SharedPrefKeys.keysToReset);
      await GoalReminderController.resetForAppReset(scheduler: failing);
      expect(SharedPrefsRepository().getBool(SharedPrefKeys.kGoalReminderCancelPending), isTrue);

      final next = _CountingScheduler();
      final after = GoalReminderController(scheduler: next);
      addTearDown(after.dispose);
      expect(after.settings.enabled, isFalse);
      await after.sync(GoalPlanCycle.weekly, content);
      expect(next.cancels, 1);
      expect(SharedPrefsRepository().getBool(SharedPrefKeys.kGoalReminderCancelPending), isFalse);
    });

    test('cancelIfNoGoal cancels only when no remaining wallet has a goal', () async {
      await prefs({
        SharedPrefKeys.kGoalReminder: '{"enabled":true}',
        SharedPrefKeys.kWalletTargetSatsMap: '{"1":1000000}',
      });
      final scheduler = _CountingScheduler();
      await GoalReminderController.cancelIfNoGoal([1, 2], scheduler: scheduler);
      expect(scheduler.cancels, 0, reason: '목표가 있는 지갑이 남아 있다');

      await GoalReminderController.cancelIfNoGoal([2], scheduler: scheduler);
      expect(scheduler.cancels, 1, reason: '목표가 있던 지갑이 사라졌다');
    });

    test('D-02: a cancel from another controller waits for the schedule in progress and is applied last', () async {
      await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true}'});
      final scheduler = _GatedScheduler();
      final live = GoalReminderController(scheduler: scheduler);
      addTearDown(live.dispose);
      final inFlight = live.sync(GoalPlanCycle.weekly, content);
      await pumpEventQueue();
      expect(scheduler.log, ['schedule started']);
      final cancel = GoalReminderController.cancelIfNoGoal([], scheduler: scheduler);
      await pumpEventQueue();
      scheduler.gate.complete();
      await Future.wait([inFlight, cancel]);
      expect(scheduler.log, ['schedule started', 'schedule done', 'cancel']);
    });

    test('D-02: an app reset waits for the schedule of a controller that was disposed meanwhile', () async {
      await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true}'});
      final scheduler = _GatedScheduler();
      final screen = GoalReminderController(scheduler: scheduler);
      final inFlight = screen.sync(GoalPlanCycle.weekly, content);
      await pumpEventQueue();
      screen.dispose();
      await GoalReminderController.beginAppReset();
      await SharedPrefsRepository().deleteMultipleKeys(SharedPrefKeys.keysToReset);
      final reset = GoalReminderController.resetForAppReset(scheduler: scheduler);
      await pumpEventQueue();
      scheduler.gate.complete();
      await Future.wait([inFlight, reset]);
      expect(scheduler.log, ['schedule started', 'schedule done', 'cancel']);
    });

    test('D-01: cancelling because no goal is left turns the reminder off until it is turned on again', () async {
      await prefs({
        SharedPrefKeys.kGoalReminder: '{"enabled":true,"showAmount":true,"hour":8}',
        SharedPrefKeys.kWalletTargetSatsMap: '{"1":1000000}',
      });
      final scheduler = _CountingScheduler();
      final live = GoalReminderController(scheduler: scheduler);
      addTearDown(live.dispose);
      await GoalReminderController.cancelIfNoGoal([2], scheduler: scheduler);
      expect(scheduler.cancels, 1);
      expect(live.settings.enabled, isFalse, reason: '열려 있는 컨트롤러도 꺼진 설정을 본다');
      expect(
        GoalReminderSettings.fromJsonString(SharedPrefsRepository().getString(SharedPrefKeys.kGoalReminder)).enabled,
        isFalse,
      );
      expect(
        GoalReminderSettings.fromJsonString(SharedPrefsRepository().getString(SharedPrefKeys.kGoalReminder)).hour,
        8,
      );

      // 화면을 다시 열어도(새 컨트롤러) 목표가 없는 알림을 다시 예약하지 않는다
      final reopened = GoalReminderController(scheduler: scheduler);
      addTearDown(reopened.dispose);
      await reopened.sync(GoalPlanCycle.weekly, content);
      await live.sync(GoalPlanCycle.weekly, content);
      expect(scheduler.calls, 1, reason: '취소 한 번뿐, 예약 없음');
    });

    test('D-01: a remaining goal keeps the reminder settings as they are', () async {
      await prefs({
        SharedPrefKeys.kGoalReminder: '{"enabled":true}',
        SharedPrefKeys.kWalletTargetSatsMap: '{"1":1000000}',
      });
      final scheduler = _CountingScheduler();
      final live = GoalReminderController(scheduler: scheduler);
      addTearDown(live.dispose);
      await GoalReminderController.cancelIfNoGoal([1], scheduler: scheduler);
      expect(scheduler.cancels, 0);
      expect(live.settings.enabled, isTrue);
    });

    test('cancelIfNoGoal does not touch the plugin when the reminder was never turned on', () async {
      await prefs({});
      final scheduler = _CountingScheduler();
      await GoalReminderController.cancelIfNoGoal([], scheduler: scheduler);
      expect(scheduler.calls, 0);
    });
  });
}

/// 예약을 붙잡아 두는 예약기(초기화와 진행 중인 예약의 순서를 본다)
class _GatedScheduler implements GoalReminderScheduler {
  final List<String> log = [];
  final Completer<void> gate = Completer<void>();

  @override
  Future<void> schedule(GoalReminderSettings settings, GoalPlanCycle cycle, GoalReminderContent content) async {
    log.add('schedule started');
    await gate.future;
    log.add('schedule done');
  }

  @override
  Future<void> cancel() async => log.add('cancel');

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

class _CountingScheduler implements GoalReminderScheduler {
  final bool fail;
  int calls = 0;
  int cancels = 0;
  bool failCancel = false;

  _CountingScheduler({this.fail = false});

  @override
  Future<void> schedule(GoalReminderSettings settings, GoalPlanCycle cycle, GoalReminderContent content) async {
    calls++;
    if (fail) throw StateError('no plugin');
  }

  @override
  Future<void> cancel() async {
    calls++;
    cancels++;
    if (failCancel) throw StateError('cancel failed');
  }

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
