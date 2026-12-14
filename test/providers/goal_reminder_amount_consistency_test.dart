import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/goal_reminder_sync.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/view_model/home/goal_amount_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/goal_reminder/goal_reminder.dart';
import 'package:coconut_wallet/services/home/goal_plan_math.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Scheduler implements GoalReminderScheduler, GoalReminderScheduleQuery {
  final scheduled = <GoalReminderContent>[];
  bool pending = false;

  @override
  Future<bool?> hasScheduled() async => pending;

  @override
  Future<void> schedule(GoalReminderSettings settings, GoalPlanCycle cycle, GoalReminderContent content) async {
    scheduled.add(content);
    pending = true;
  }

  @override
  Future<void> cancel() async => pending = false;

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

class _Item extends Fake implements WalletItemBase {
  _Item(this.id);

  @override
  final int id;
}

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  _Wallets(this.balances) : walletItemListNotifier = ValueNotifier([for (final id in balances.keys) _Item(id)]);

  final Map<int, int> balances;

  @override
  final ValueNotifier<List<WalletItemBase>> walletItemListNotifier;

  @override
  final ValueNotifier<WalletLoadState> walletLoadStateNotifier = ValueNotifier(WalletLoadState.loadCompleted);

  @override
  WalletLoadState get walletLoadState => walletLoadStateNotifier.value;

  @override
  List<WalletItemBase> get walletItemList => walletItemListNotifier.value;

  @override
  Balance getWalletBalance(int walletId) => Balance(balances[walletId] ?? 0, 0);
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  _Preferences({this.fakeBalances});

  /// null이면 가짜 잔액을 쓰지 않는다
  final Map<int, int>? fakeBalances;

  @override
  bool get isFakeBalanceActive => fakeBalances != null;

  @override
  double getFakeBalance(int walletId) => (fakeBalances?[walletId] ?? 0).toDouble();

  @override
  BitcoinUnit get currentUnit => BitcoinUnit.sats;
}

class _Node extends Fake with ChangeNotifier implements NodeProvider {
  @override
  final ValueNotifier<BlockTimestamp?> currentBlockNotifier = ValueNotifier<BlockTimestamp?>(null);
}

/// 화면이 쓰는 홈 위젯 데이터(실제 잔액). 지갑 [wallets]·목표 [targets]·잔액 [balances]를 돌려준다.
class _Data extends Fake implements HomeWidgetsViewModel {
  _Data(this.balances, this.targets);

  final Map<int, int> balances;
  final Map<int, int?> targets;

  @override
  DateTime get now => DateTime(2026, 6, 15);

  @override
  BitcoinUnit get unit => BitcoinUnit.sats;

  @override
  FiatCode get fiat => FiatCode.KRW;

  @override
  List<WalletItemBase> get wallets => [for (final id in balances.keys) _Item(id)];

  @override
  List<HomeGoalShare> savingsGoalShares({List<int>? walletIds}) => [
    for (final id in walletIds ?? balances.keys)
      HomeGoalShare(walletId: id, name: 'w$id', balance: balances[id] ?? 0, target: targets[id]),
  ];
}

class _Source extends Fake with ChangeNotifier implements HodlInsightsViewModel {
  _Source(this._data, {List<int>? entryWalletIds}) : _entryWalletIds = entryWalletIds;

  final _Data _data;
  final List<int>? _entryWalletIds;

  @override
  HomeWidgetsViewModel get data => _data;

  /// 화면 칩 범위(저장된 선택이 없을 때는 진입한 위젯의 범위)
  @override
  List<HomeGoalShare> get goalShares => _data.savingsGoalShares(walletIds: _entryWalletIds);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Scheduler scheduler;
  final disposables = <VoidCallback>[];

  Future<void> prefs(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues({
      SharedPrefKeys.kGoalPlanPeriod: 'oneMonth',
      SharedPrefKeys.kGoalPlanCycle: 'monthly',
      SharedPrefKeys.kGoalReminder: '{"enabled":true,"showAmount":true}',
      ...values,
    });
    await SharedPrefsRepository().init();
  }

  setUp(() {
    scheduler = _Scheduler();
    GoalReminderController.forgetLiveControllers();
  });
  tearDown(() {
    for (final d in disposables) {
      d();
    }
    disposables.clear();
  });

  GoalReminderSync appSync({required _Wallets wallets, required _Preferences preferences}) {
    final sync = GoalReminderSync.forApp(
      walletProvider: wallets,
      preferences: preferences,
      nodeProvider: _Node(),
      reminder: GoalReminderController(scheduler: scheduler),
    );
    disposables.add(sync.dispose);
    return sync;
  }

  test('I-01: 홈의 가짜 잔액이 켜져 있어도 알림 수량은 실제 잔액으로 계산한다', () async {
    await prefs({SharedPrefKeys.kWalletTargetSatsMap: '{"1":1000}'});
    // 실제 잔액 0, 가짜 잔액 800, 목표 1000, 월 1회: 화면은 1000 sats를 보여 준다
    appSync(wallets: _Wallets({1: 0}), preferences: _Preferences(fakeBalances: {1: 800}));
    await pumpEventQueue();
    expect(scheduler.scheduled.last.body, contains('1,000'), reason: '가짜 잔액 800으로 계산하면 200 sats가 예약된다');
    expect(scheduler.scheduled.last.body, isNot(contains('200')));
  });

  test('I-02: 화면과 앱 수준 갱신자는 같은 입력(저장된 선택 범위, 실제 잔액)으로 같은 수량을 만든다', () async {
    await prefs({SharedPrefKeys.kWalletTargetSatsMap: '{"1":1000,"2":3000}'});
    final repo = SharedPrefsRepository();
    await repo.setHodlInsightsWalletIds([1]);
    final data = _Data({1: 0, 2: 0}, {1: 1000, 2: 3000});

    // 화면: 진입 위젯 범위는 모든 지갑이지만 저장된 선택은 지갑 1뿐이다
    final screen = GoalAmountViewModel(
      _Source(data, entryWalletIds: [1, 2]),
      reminder: GoalReminderController(scheduler: _Scheduler()),
    );
    disposables.add(screen.dispose);

    appSync(wallets: _Wallets({1: 0, 2: 0}), preferences: _Preferences());
    await pumpEventQueue();
    expect(scheduler.scheduled.last.body, contains('1,000'));
    expect(screen.reminderAmountSats, 1000, reason: '진입 위젯 범위(전 지갑) 4000이 아니라 저장된 선택 범위 1000이어야 한다');
  });

  test('I-02: 저장된 선택이 없으면 화면도 앱 수준 갱신자도 모든 지갑 범위를 쓴다', () async {
    await prefs({SharedPrefKeys.kWalletTargetSatsMap: '{"1":1000,"2":3000}'});
    final data = _Data({1: 0, 2: 0}, {1: 1000, 2: 3000});
    final screen = GoalAmountViewModel(
      _Source(data, entryWalletIds: [1]), // 진입 위젯은 지갑 1만 보여 준다
      reminder: GoalReminderController(scheduler: _Scheduler()),
    );
    disposables.add(screen.dispose);

    appSync(wallets: _Wallets({1: 0, 2: 0}), preferences: _Preferences());
    await pumpEventQueue();
    expect(scheduler.scheduled.last.body, contains('4,000'));
    expect(screen.reminderAmountSats, 4000);
  });
}
