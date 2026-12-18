import 'package:flutter/foundation.dart';

/// 합산 대상은 그대로 두고 범례에서 고른 지갑만 강조한다.
class GoalLegendViewModel extends ValueNotifier<int?> {
  GoalLegendViewModel() : super(null);

  void toggle(int walletId) => value = value == walletId ? null : walletId;
}
