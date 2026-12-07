// VisibilityProvider

// 1. 최초 구동인지 - 홈 / 온보딩
// 2. 지갑 목록이 비었는지 → 지갑이 몇 개인지?! - 홈

import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/repository/realm/realm_manager.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:flutter/material.dart';

class VisibilityProvider extends ChangeNotifier {
  final SharedPrefsRepository _sharedPrefs = SharedPrefsRepository();
  final RealmManager _realmManager;
  bool _isDisposed = false;

  /// iOS에서 앱 지워도 secureStorage가 남아있어서 지우기 위해 사용
  /// onBoading 노출 여부
  bool get hasLaunchedBefore => _sharedPrefs.getBool(SharedPrefKeys.kHasLaunchedBefore);

  late int _walletCount;
  int get walletCount => _walletCount;

  late String? _lastRunAppVersion;
  String? get lastRunAppVersion => _lastRunAppVersion;

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }

  VisibilityProvider(this._realmManager) {
    _walletCount = _sharedPrefs.getInt(SharedPrefKeys.kWalletCount);
    final lastRunAppVersion = _sharedPrefs.getString(SharedPrefKeys.kLastRunAppVersion);
    _lastRunAppVersion = lastRunAppVersion.isEmpty ? null : lastRunAppVersion;
  }

  Future<void> setHasLaunchedBefore() async {
    Future<void> markLaunched() => _sharedPrefs.persistBool(SharedPrefKeys.kHasLaunchedBefore, true);
    if (_realmManager.hasWalletData) {
      await YubikeyLockService.instance.confirmFirstLaunchMarker(hasWalletData: true);
      await markLaunched();
      return;
    }
    await YubikeyLockService.instance.clearForWalletReset(firstLaunch: true, afterClear: markLaunched);
  }

  Future<void> setLastRunAppVersion(String version) async {
    _lastRunAppVersion = version;
    await _sharedPrefs.setString(SharedPrefKeys.kLastRunAppVersion, version);
  }

  void reloadWalletCount() {
    _walletCount = _sharedPrefs.getInt(SharedPrefKeys.kWalletCount);
    if (!_isDisposed) notifyListeners();
  }

  Future<void> setWalletCount(int count) async {
    _walletCount = count;
    await _sharedPrefs.setInt(SharedPrefKeys.kWalletCount, count);
    if (!_isDisposed) notifyListeners();
  }
}
