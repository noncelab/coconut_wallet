import 'dart:async';

import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/home/goal_plan_math.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:flutter/foundation.dart';

/// 모으기 계획의 기간·주기. 기기에 저장해 화면을 다시 열어도 그대로이고, 모으기 알림도 이 주기를 따른다.
class GoalPlanViewModel extends ChangeNotifier {
  static const defaultPeriod = GoalPlanPeriod.threeMonths;
  static const defaultCycle = GoalPlanCycle.weekly;

  final DateTime today;
  late GoalPlanPeriod _period;
  late GoalPlanCycle _cycle;

  /// [GoalPlanPeriod.custom]일 때 고른 날
  DateTime? _customDate;

  GoalPlanViewModel({required this.today}) {
    final preferences = _preferences;
    _period = _read(preferences, SharedPrefKeys.kGoalPlanPeriod, GoalPlanPeriod.values, defaultPeriod);
    _cycle = _read(preferences, SharedPrefKeys.kGoalPlanCycle, GoalPlanCycle.values, defaultCycle);
    if (_period == GoalPlanPeriod.custom) {
      final saved = DateTime.tryParse(preferences?.getString(SharedPrefKeys.kGoalPlanCustomDate) ?? '');
      // 고른 날이 지났으면 기본 기간으로 돌아간다.
      if (saved != null && GoalPlanMath.dateOnly(saved).isAfter(GoalPlanMath.dateOnly(today))) {
        _customDate = GoalPlanMath.dateOnly(saved);
      } else {
        _period = defaultPeriod;
      }
    }
  }

  GoalPlanPeriod get period => _period;
  GoalPlanCycle get cycle => _cycle;
  DateTime? get customDate => _customDate;

  int get installments => GoalPlanMath.installments(today, _period, _cycle, customDate: _customDate);

  int perInstallment(int remainingSats) => GoalPlanMath.perInstallment(remainingSats, installments);

  static SharedPrefsRepository? get _preferences {
    final preferences = SharedPrefsRepository();
    return preferences.isInitialized ? preferences : null;
  }

  static T _read<T extends Enum>(SharedPrefsRepository? preferences, String key, List<T> values, T fallback) {
    final name = preferences?.getString(key) ?? '';
    for (final value in values) {
      if (value.name == name) return value;
    }
    return fallback;
  }

  static void _save(String key, String value) {
    final preferences = _preferences;
    if (preferences == null) return;
    unawaited(
      preferences.setStringAndConfirm(key, value).then((saved) {
        if (!saved) Logger.error('Failed to save goal plan: $key');
      }),
    );
  }

  void selectPeriod(GoalPlanPeriod period) {
    if (period == GoalPlanPeriod.custom || period == _period) return;
    _period = period;
    notifyListeners();
    _save(SharedPrefKeys.kGoalPlanPeriod, period.name);
  }

  void selectCustomDate(DateTime date) {
    final day = GoalPlanMath.dateOnly(date);
    _period = GoalPlanPeriod.custom;
    _customDate = day;
    notifyListeners();
    _save(SharedPrefKeys.kGoalPlanCustomDate, day.toIso8601String());
    _save(SharedPrefKeys.kGoalPlanPeriod, GoalPlanPeriod.custom.name);
  }

  void selectCycle(GoalPlanCycle cycle) {
    if (cycle == _cycle) return;
    _cycle = cycle;
    notifyListeners();
    _save(SharedPrefKeys.kGoalPlanCycle, cycle.name);
  }
}
