import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/view_model/home/goal_amount_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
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

HomeGoalShare _share(int id, int balance, int? target) =>
    HomeGoalShare(walletId: id, name: 'w$id', balance: balance, target: target);

void main() {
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
    final model = GoalAmountViewModel(source);
    models.add(model);
    return model;
  }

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
  });
}
