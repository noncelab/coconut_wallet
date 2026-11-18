import 'dart:async';
import 'dart:io';

import 'package:coconut_wallet/analytics/user_cohort_analytics.dart';
import 'package:coconut_wallet/app.dart';
import 'package:coconut_wallet/constants/app_info.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/model/safety/safety_inputs.dart';
import 'package:coconut_wallet/services/model/response/app_version_response.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/safety_provider.dart';
import 'package:coconut_wallet/providers/visibility_provider.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/app_version_service.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

class StartupCleanupException implements Exception {
  const StartupCleanupException();
}

class StartViewModel extends ChangeNotifier {
  /// Common variables ---------------------------------------------------------
  late final VisibilityProvider _visibilityProvider;
  late final AuthProvider _authProvider;
  final AnalyticsService _analyticsService;

  final SharedPrefsRepository _sharedPrefs = SharedPrefsRepository();
  final AppVersion _appVersionRepository;

  late PackageInfo _packageInfo;
  final Completer<void> _versionCheckCompleter = Completer<void>();

  bool _canUpdate = false;
  bool _isLoading = true;
  String? _storeUrl;

  StartViewModel(
    this._visibilityProvider,
    this._authProvider,
    this._analyticsService, {
    AppVersion? appVersionRepository,
  }) : _appVersionRepository = appVersionRepository ?? AppVersion() {
    _initialize();
  }

  bool get canUpdate => _canUpdate;
  bool get hasLaunchedBefore => _visibilityProvider.hasLaunchedBefore;
  bool get isLoading => _isLoading;
  bool get isSetPin => _authProvider.isSetPin;
  int get walletCount => _visibilityProvider.walletCount;

  /// 시작 화면 결정
  Future<AppEntryFlow> determineStartScreen({Future<void>? walletReset}) async {
    if (walletReset != null) {
      try {
        await walletReset;
      } catch (_) {
        throw const StartupCleanupException();
      }
      _visibilityProvider.reloadWalletCount();
    } else {
      await Future.delayed(const Duration(seconds: 1));
    }
    await ensureVersionChecked();
    await _recordAppLaunch();
    try {
      await _sharedPrefs.sharedPrefs.reload();
      if (await _authProvider.resumePendingWalletReset()) _visibilityProvider.reloadWalletCount();
      if (hasLaunchedBefore) {
        await YubikeyLockService.instance.confirmFirstLaunchMarker();
      } else {
        await _visibilityProvider.setHasLaunchedBefore();
      }
    } catch (_) {
      throw const StartupCleanupException();
    }

    debugPrint(
      'walletCount = ${_visibilityProvider.walletCount} isAuthEnabled = ${_authProvider.isAuthEnabled} isBiometricsAuthEnabled = ${_authProvider.isBiometricsAuthEnabled}',
    );
    if (_visibilityProvider.walletCount == 0 || !_authProvider.isAuthEnabled) {
      return AppEntryFlow.main;
    }

    if (await _authProvider.isBiometricsAuthValid()) {
      return AppEntryFlow.main;
    }
    return AppEntryFlow.pinCheck;
  }

  Future<void> _recordAppLaunch() async {
    final currentVersion = _packageInfo.version;
    final lastRunAppVersion = _visibilityProvider.lastRunAppVersion;
    if (lastRunAppVersion == currentVersion) return;

    final cohort = UserCohortAnalytics.resolve(
      lastRunAppVersion: lastRunAppVersion,
      hasLaunchedBefore: hasLaunchedBefore,
      walletCount: walletCount,
    );
    if (cohort != null) {
      await _analyticsService.setUserCohort(cohort);
    }
    await _visibilityProvider.setLastRunAppVersion(currentVersion);
  }

  /// 플랫폼별 앱스토어 URL
  String get storeUrl =>
      _storeUrl ??
      (Platform.isAndroid
          ? 'https://play.google.com/store/apps/details?id=${_packageInfo.packageName}'
          : 'https://apps.apple.com/kr/app/$appStoreId');

  Future<void> setNextUpdateDialogDate() async {
    final nextShowDate = DateTime.now().add(const Duration(days: 7));
    _sharedPrefs.setString(SharedPrefKeys.kNextVersionUpdateDialogDate, nextShowDate.toIso8601String());
  }

  /// 앱 최신 버전 확인
  Future<void> _checkLatestVersion() async {
    try {
      final response = await _appVersionRepository.getLatestAppVersion();
      if (response is AppVersionResponse) {
        _storeUrl = response.storeUrl;
        if (response.updateAvailable != null) {
          _canUpdate = response.updateAvailable! && await _shouldShowUpdateDialog();
          return;
        }
        String currentVersion = _packageInfo.version;
        String newVersion = response.latestVersion;
        Logger.log('currentVersion : $currentVersion\nnewVersion : $newVersion');
        // 스토어 버전이 더 새로우면 패치·마이너·메이저 모두 띄운다(지갑 점검과 같은 비교)
        if (SafetyProvider.compareAppVersions(currentVersion, newVersion) == AppUpdateStatus.available) {
          _canUpdate = await _shouldShowUpdateDialog();
        }
      }
    } catch (e) {
      Logger.log('[앱 버전 체크 ERROR] ${e.toString()}');
    }
  }

  /// 초기화
  Future<void> _initialize() async {
    await _initPackageInfo();
    await _checkLatestVersion();
    _isLoading = false;
    notifyListeners();
    _versionCheckCompleter.complete();
  }

  Future<void> ensureVersionChecked() => _versionCheckCompleter.future;

  Future<void> _initPackageInfo() async {
    _packageInfo = await PackageInfo.fromPlatform();
  }

  /// 업데이트 다이얼로그 표시 여부 결정
  Future<bool> _shouldShowUpdateDialog() async {
    final nextShowDateString = _sharedPrefs.getString(SharedPrefKeys.kNextVersionUpdateDialogDate);

    if (nextShowDateString.isEmpty) return true;

    final nextShowDate = DateTime.parse(nextShowDateString);
    return DateTime.now().isAfter(nextShowDate);
  }
}
