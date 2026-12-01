import 'dart:io';

import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/wallet/wallet_background_photo_store.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:realm/realm.dart';

/// 첫 실행 기록은 있는데 Realm 파일이 없는 설치(다른 기기에서 옮겨 옴)의 남은 설정값과 Keychain 항목 정리
/// Realm을 열기 전에 호출, Realm 파일 위치를 바꾸면 [_realmFileExists]도 함께 수정
class MigratedInstallCleanup {
  MigratedInstallCleanup({
    SharedPrefsRepository? sharedPrefs,
    SecureStorageRepository? secureStorage,
    Future<bool> Function()? realmFileExists,
    Future<void> Function()? deleteWalletBackgroundPhotos,
  }) : _sharedPrefs = sharedPrefs ?? SharedPrefsRepository(),
       _secureStorage = secureStorage ?? SecureStorageRepository(),
       _realmFileExists = realmFileExists ?? (() => File(Configuration.defaultRealmPath).exists()),
       _deleteWalletBackgroundPhotos = deleteWalletBackgroundPhotos ?? WalletBackgroundPhotoStore().deleteAll;

  final SharedPrefsRepository _sharedPrefs;
  final SecureStorageRepository _secureStorage;
  final Future<bool> Function() _realmFileExists;
  final Future<void> Function() _deleteWalletBackgroundPhotos;

  /// 정리했으면 true
  Future<bool> runIfNeeded() async {
    if (!_sharedPrefs.getBool(SharedPrefKeys.kHasLaunchedBefore)) return false;
    if (await _realmFileExists()) return false;

    Logger.log('Migrated install detected: clearing carried-over settings and keychain items');
    // 지울 지갑이 없는 시점을 지키려고 Realm을 열기 전 잠금 해제까지 대기
    await _secureStorage.waitForProtectedData();
    try {
      await _secureStorage.deleteAll();
    } catch (error) {
      Logger.error('Failed to clear carried-over keychain items: $error');
    }
    try {
      await _deleteWalletBackgroundPhotos();
    } catch (error) {
      Logger.error('Failed to clear carried-over wallet background photos: $error');
    }
    await _sharedPrefs.deleteMultipleKeys(SharedPrefKeys.keysToReset);
    return true;
  }
}
