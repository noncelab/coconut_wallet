import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/providers/goal_reminder_sync.dart';
import 'package:coconut_wallet/providers/view_model/home/goal_amount_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/goal_reminder/goal_reminder.dart';
import 'package:coconut_wallet/services/home/goal_plan_math.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

class _Data extends Fake implements HomeWidgetsViewModel {
  @override
  DateTime get now => DateTime(2026, 6, 15);

  @override
  BitcoinUnit get unit => BitcoinUnit.sats;

  @override
  FiatCode get fiat => FiatCode.KRW;
}

class _Source extends Fake with ChangeNotifier implements HodlInsightsViewModel {
  _Source(this.goalShares);

  @override
  List<HomeGoalShare> goalShares;

  final _data = _Data();

  @override
  HomeWidgetsViewModel get data => _data;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Scheduler scheduler;
  late ChangeNotifier changes;
  late Map<int, int> balances;
  late Map<int, int?> targets;
  var ready = true;
  GoalReminderSync? sync;
  final disposables = <VoidCallback>[];

  Future<void> prefs(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues({
      SharedPrefKeys.kGoalPlanPeriod: 'oneMonth',
      SharedPrefKeys.kGoalPlanCycle: 'monthly',
      ...values,
    });
    await SharedPrefsRepository().init();
  }

  GoalReminderSync create() => sync = GoalReminderSync(
    dataChanges: changes,
    isReady: () => ready,
    walletIds: () => balances.keys.toList(),
    balanceOf: (id) => balances[id] ?? 0,
    targetSatsOf: (id) => targets[id],
    amountText: (sats) => '$sats sats',
    reminder: GoalReminderController(scheduler: scheduler),
  );

  setUp(() {
    scheduler = _Scheduler();
    changes = ChangeNotifier();
    balances = {1: 0};
    targets = {1: 1000};
    ready = true;
    GoalReminderController.forgetLiveControllers();
  });
  tearDown(() {
    sync?.dispose();
    sync = null;
    for (final d in disposables) {
      d();
    }
    disposables.clear();
  });

  void notify() => changes.notifyListeners();

  test('D-03: 화면을 닫은 뒤 잔액이 바뀌어도 예약 본문의 수량을 갱신한다', () async {
    await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true,"showAmount":true}'});
    create();
    // 목표 수량 화면을 열었다 닫는다
    final source = _Source([const HomeGoalShare(walletId: 1, name: 'w', balance: 0, target: 1000)]);
    final screen = GoalAmountViewModel(source, reminder: GoalReminderController(scheduler: scheduler));
    await pumpEventQueue();
    expect(scheduler.scheduled.last.body, contains('1000'));
    screen.dispose();

    balances[1] = 400;
    notify();
    await pumpEventQueue();
    expect(scheduler.scheduled.last.body, contains('600'));
  });

  test('앱 시작 때 한 번 맞추고 같은 내용이면 다시 예약하지 않는다', () async {
    await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true,"showAmount":true}'});
    create();
    await pumpEventQueue();
    expect(scheduler.scheduled, hasLength(1));
    notify();
    notify();
    await pumpEventQueue();
    expect(scheduler.scheduled, hasLength(1));
  });

  test('연속된 변경은 한 번에 모아 처리한다', () async {
    await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true,"showAmount":true}'});
    create();
    await pumpEventQueue();
    balances[1] = 100;
    notify();
    balances[1] = 200;
    notify();
    await pumpEventQueue();
    expect(scheduler.scheduled, hasLength(2));
    expect(scheduler.scheduled.last.body, contains('800'));
  });

  test('목표가 바뀌어도, 앱이 다시 앞으로 와도 맞춘다', () async {
    await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true,"showAmount":true}'});
    create();
    await pumpEventQueue();
    targets[1] = 3000;
    notify();
    await pumpEventQueue();
    expect(scheduler.scheduled.last.body, contains('3000'));

    balances[1] = 1000; // 데이터 변경 알림 없이 바뀐 채 앱이 다시 앞으로 온다
    final binding = TestWidgetsFlutterBinding.instance;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(scheduler.scheduled.last.body, contains('2000'));
  });

  test('꺼져 있거나 유효한 목표가 없거나 지갑을 아직 못 읽었으면 예약하지 않는다', () async {
    await prefs({});
    create();
    await pumpEventQueue();
    expect(scheduler.scheduled, isEmpty);
    expect(scheduler.cancels, 0);
    sync!.dispose();

    await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true}'});
    GoalReminderController.forgetLiveControllers();
    targets = {1: null};
    create();
    await pumpEventQueue();
    expect(scheduler.scheduled, isEmpty, reason: '목표가 없으면 일반 본문으로도 만들지 않는다');
    sync!.dispose();

    targets = {1: 1000};
    ready = false;
    GoalReminderController.forgetLiveControllers();
    create();
    await pumpEventQueue();
    expect(scheduler.scheduled, isEmpty);
    ready = true;
    notify();
    await pumpEventQueue();
    expect(scheduler.scheduled, hasLength(1));
  });

  test('화면에서 바꾼 알림 설정(수량 표시)을 저장값에서 다시 읽어 따른다', () async {
    await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true}'});
    create();
    await pumpEventQueue();
    expect(scheduler.scheduled.last.body, isNot(contains('1000')));

    await SharedPrefsRepository().setString(SharedPrefKeys.kGoalReminder, '{"enabled":true,"showAmount":true}');
    notify();
    await pumpEventQueue();
    expect(scheduler.scheduled.last.body, contains('1000'));

    await SharedPrefsRepository().setString(SharedPrefKeys.kGoalReminder, '{"enabled":false}');
    notify();
    await pumpEventQueue();
    expect(scheduler.cancels, 1, reason: '꺼졌으면 지운다');
  });

  test('화면이 열려 있어도 데이터 변경 예약은 한 번만 한다(화면 모델은 설정 변경 때만 예약)', () async {
    await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true,"showAmount":true}'});
    create();
    await pumpEventQueue();
    final source = _Source([const HomeGoalShare(walletId: 1, name: 'w', balance: 0, target: 1000)]);
    final screen = GoalAmountViewModel(source, reminder: GoalReminderController(scheduler: scheduler));
    disposables.add(screen.dispose);
    await pumpEventQueue();
    expect(scheduler.scheduled, hasLength(1), reason: '화면을 열었다는 이유만으로는 다시 예약하지 않는다');

    balances[1] = 400;
    source.goalShares = [const HomeGoalShare(walletId: 1, name: 'w', balance: 400, target: 1000)];
    source.notifyListeners();
    notify();
    await pumpEventQueue();
    expect(scheduler.scheduled, hasLength(2));
    expect(scheduler.scheduled.last.body, contains('600'));
  });

  test('F-01: 저장된 HODL 지갑 선택 범위만으로 수량을 계산하고 선택이 바뀌면 갱신한다', () async {
    await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true,"showAmount":true}'});
    final repo = SharedPrefsRepository();
    balances = {1: 0, 2: 0};
    targets = {1: 1000, 2: 3000};
    await repo.setHodlInsightsWalletIds([1]);
    sync = GoalReminderSync(
      dataChanges: Listenable.merge([changes, repo.hodlSelectionChanges]),
      isReady: () => ready,
      walletIds: () => GoalReminderSync.scopedWalletIds(repo, balances.keys.toList()),
      balanceOf: (id) => balances[id] ?? 0,
      targetSatsOf: (id) => targets[id],
      amountText: (sats) => '$sats sats',
      reminder: GoalReminderController(scheduler: scheduler),
    );
    await pumpEventQueue();
    expect(scheduler.scheduled.last.body, contains('1000'), reason: '선택한 지갑 1만 합산한다');
    expect(scheduler.scheduled.last.body, isNot(contains('4000')));

    await repo.setHodlInsightsWalletIds(null); // 모든 지갑
    await pumpEventQueue();
    expect(scheduler.scheduled.last.body, contains('4000'));

    await repo.setHodlInsightsWalletIds([2, 99]); // 없는 지갑은 무시
    await pumpEventQueue();
    expect(scheduler.scheduled.last.body, contains('3000'));
  });

  test('F-03: 목표가 없어 새 예약을 만들지 않아도 남은 취소 표식이 있으면 시작 때 취소한다', () async {
    await prefs({
      SharedPrefKeys.kGoalReminder: '{"enabled":false}',
      SharedPrefKeys.kGoalReminderCancelPending: true,
    });
    targets = {1: null};
    create();
    await pumpEventQueue();
    expect(scheduler.scheduled, isEmpty);
    expect(scheduler.cancels, 1);
    expect(SharedPrefsRepository().getBool(SharedPrefKeys.kGoalReminderCancelPending), isFalse);

    // 표식이 없으면 플러그인을 건드리지 않는다
    notify();
    await pumpEventQueue();
    expect(scheduler.cancels, 1);
  });

  test('F-02: 앱이 이미 예약한 같은 내용은 화면 모델의 생성·권한 확인이 다시 예약하지 않는다', () async {
    await prefs({SharedPrefKeys.kGoalReminder: '{"enabled":true,"showAmount":true}'});
    // 화면과 같은 단위 표기를 쓴다(본문이 같아야 같은 내용이다)
    sync = GoalReminderSync(
      dataChanges: changes,
      isReady: () => ready,
      walletIds: () => balances.keys.toList(),
      balanceOf: (id) => balances[id] ?? 0,
      targetSatsOf: (id) => targets[id],
      amountText: (sats) => BitcoinUnit.sats.displayBitcoinAmount(sats, withUnit: true),
      reminder: GoalReminderController(scheduler: scheduler),
    );
    await pumpEventQueue();
    expect(scheduler.scheduled, hasLength(1));

    final source = _Source([const HomeGoalShare(walletId: 1, name: 'w', balance: 0, target: 1000)]);
    final screen = GoalAmountViewModel(source, reminder: GoalReminderController(scheduler: scheduler));
    disposables.add(screen.dispose);
    screen.refreshPermission();
    await pumpEventQueue();
    expect(scheduler.scheduled, hasLength(1), reason: '권한·설정·본문이 같으면 호출이 중복되지 않는다');

    // 본문이 달라지면 예약한다
    screen.plan.selectCycle(GoalPlanCycle.weekly);
    await pumpEventQueue();
    expect(scheduler.scheduled, hasLength(2));
  });

  test('목표 저장소의 변경 알림이 목표 수정 때마다 올라간다', () async {
    await prefs({});
    final repo = SharedPrefsRepository();
    final before = repo.targetChanges.value;
    await repo.setWalletTargetSats(1, 500);
    await repo.updateWalletTarget(1, null);
    expect(repo.targetChanges.value, greaterThan(before));
  });
}
