import 'dart:math';

import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/repository/realm/realm_manager.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/goal_reminder/goal_reminder.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/wallet/wallet_background_photo_store.dart';
import 'package:coconut_wallet/utils/hash_util.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import '../constants/secure_keys.dart';

enum PinStored { present, absent, unknown }

enum YubikeyPinAccess { ready, absent, unknown, flagMismatch }

class PinFlagStorageException implements Exception {
  const PinFlagStorageException();
}

class AuthProvider extends ChangeNotifier {
  static const MethodChannel _osChannel = MethodChannel('onl.coconut.wallet/os');

  final SharedPrefsRepository _sharedPrefs = SharedPrefsRepository();
  final SecureStorageRepository _secureStorageService = SecureStorageRepository();
  final LocalAuthentication _auth = LocalAuthentication();

  /// 사용자 생체인증 on/off 여부
  late bool _isSetBiometrics;
  bool get isSetBiometrics => _isSetBiometrics;

  /// 디바이스 생체인증 활성화 여부
  late bool _canCheckBiometrics;
  bool get canCheckBiometrics => _canCheckBiometrics;

  /// 비밀번호 설정 여부
  late bool _isSetPin;
  bool get isSetPin => _isSetPin;

  /// 비밀번호 길이
  late int _pinLength;
  int get pinLength => _pinLength;

  /// 인증 활성화 여부
  bool get isAuthEnabled => _isSetPin;

  /// 생체인식 인증 활성화 여부
  bool get isBiometricsAuthEnabled => _canCheckBiometrics && _isSetBiometrics;

  final RealmManager _realmManager;
  Future<void>? _resetting;
  int _pinRevision = 0;

  AuthProvider({required RealmManager realmManager}) : _realmManager = realmManager {
    _isSetBiometrics = _sharedPrefs.getBool(SharedPrefKeys.kIsSetBiometrics);
    _canCheckBiometrics = _sharedPrefs.getBool(SharedPrefKeys.kCanCheckBiometrics);
    _isSetPin = _sharedPrefs.getBool(SharedPrefKeys.kIsSetPin);
    _pinLength = _sharedPrefs.getInt(SharedPrefKeys.kPinLength);
    if (_pinLength == 0) {
      _pinLength = 4;
    }
    checkDeviceBiometrics();
  }

  /// 생체인증 성공했는지 여부 반환
  Future<bool> isBiometricsAuthValid() async {
    return isBiometricsAuthEnabled && await authenticateWithBiometrics();
  }

  /// 기기 잠금 비밀번호(PIN, 패턴, 비밀번호)가 설정되어 있는지 확인
  Future<bool> isDevicePasscodeSet() async {
    try {
      return await _osChannel.invokeMethod<bool>('isDevicePasscodeSet') ?? false;
    } on MissingPluginException catch (e) {
      Logger.log(e);
      return await _auth.isDeviceSupported();
    } on PlatformException catch (e) {
      Logger.log(e);
      return false;
    }
  }

  /// 기기의 화면 잠금 설정 화면 열기
  Future<void> openDeviceSecuritySettings() async {
    try {
      await _osChannel.invokeMethod<void>('openDeviceSecuritySettings');
    } on MissingPluginException catch (e) {
      Logger.log(e);
    } on PlatformException catch (e) {
      Logger.log(e);
    }
  }

  /// 기기의 생체인증 가능 여부 업데이트
  Future<void> checkDeviceBiometrics() async {
    List<BiometricType> availableBiometrics = [];

    try {
      final isEnabledBiometrics = await _auth.canCheckBiometrics;
      availableBiometrics = await _auth.getAvailableBiometrics();
      _canCheckBiometrics = isEnabledBiometrics && availableBiometrics.isNotEmpty;
      _sharedPrefs.setBool(SharedPrefKeys.kCanCheckBiometrics, _canCheckBiometrics);

      if (!_canCheckBiometrics) {
        _isSetBiometrics = false;
        _sharedPrefs.setBool(SharedPrefKeys.kIsSetBiometrics, false);
      }
    } on PlatformException catch (e) {
      // 생체 인식 기능 비활성화, 사용자가 권한 거부, 기기 하드웨어에 문제가 있는 경우, 기기 호환성 문제, 플랫폼 제한
      Logger.log(e);
      _canCheckBiometrics = false;
      _sharedPrefs.setBool(SharedPrefKeys.kCanCheckBiometrics, false);
      _isSetBiometrics = false;
      _sharedPrefs.setBool(SharedPrefKeys.kIsSetBiometrics, false);
    } finally {
      notifyListeners();
    }
  }

  /// 생체인증 진행 후 성공 여부 반환
  Future<bool> authenticateWithBiometrics({bool isSave = false}) async {
    bool authenticated = false;
    try {
      authenticated = await _auth.authenticate(
        localizedReason: t.bio_auth_required,
        options: const AuthenticationOptions(stickyAuth: true, biometricOnly: true),
      );

      if (isSave) {
        saveIsSetBiometrics(authenticated);
      }

      return authenticated;
    } on PlatformException catch (e) {
      Logger.log(e);
    }
    return false;
  }

  /// 사용자 생체인증 활성화 여부 저장
  Future<void> saveIsSetBiometrics(bool value) async {
    _isSetBiometrics = value;
    await _sharedPrefs.setBool(SharedPrefKeys.kIsSetBiometrics, value);
    notifyListeners();
  }

  /// 비밀번호 저장
  Future<void> savePinSet(String hashedPin, int pinLength) async {
    _pinRevision++;
    await _secureStorageService.write(key: kSecureStoragePinKey, value: hashedPin);
    _isSetPin = true;
    _pinLength = pinLength;
    _sharedPrefs.setBool(SharedPrefKeys.kIsSetPin, _isSetPin);
    _sharedPrefs.setInt(SharedPrefKeys.kPinLength, pinLength);
    notifyListeners();
  }

  Future<PinStored> readPinStored() async {
    final revision = _pinRevision;
    try {
      final pin = await _secureStorageService.read(key: kSecureStoragePinKey);
      if (revision != _pinRevision || _resetting != null) return PinStored.unknown;
      return pin == null ? PinStored.absent : PinStored.present;
    } catch (_) {
      return PinStored.unknown;
    }
  }

  Future<YubikeyPinAccess> readYubikeyPin() async => switch (await readPinStored()) {
    PinStored.present => isSetPin ? YubikeyPinAccess.ready : YubikeyPinAccess.flagMismatch,
    PinStored.absent => YubikeyPinAccess.absent,
    PinStored.unknown => YubikeyPinAccess.unknown,
  };

  /// The original PIN remains in secure storage. Repair only its local settings.
  Future<bool> verifyExistingPinAndRestoreFlag(String pin, {required bool Function() isCurrent}) async {
    final revision = ++_pinRevision;
    bool latest() => revision == _pinRevision && _resetting == null;
    final bool matches;
    try {
      matches = await verifyPin(pin);
    } catch (_) {
      if (!latest() || !isCurrent()) return false;
      throw const PinFlagStorageException();
    }
    if (!matches || !latest() || !isCurrent()) return false;
    try {
      // SharedPreferences can cache the new length even if the previous write was refused.
      if (!await _sharedPrefs.setIntAndConfirm(SharedPrefKeys.kPinLength, pin.length)) {
        throw const PinFlagStorageException();
      }
      if (!latest() || !isCurrent()) return false;
      if (!await _sharedPrefs.setBoolAndConfirm(SharedPrefKeys.kIsSetPin, true)) {
        throw const PinFlagStorageException();
      }
    } catch (_) {
      if (!latest() || !isCurrent()) return false;
      throw const PinFlagStorageException();
    }
    if (!latest()) return false;
    _pinLength = pin.length;
    _isSetPin = true;
    notifyListeners();
    return isCurrent();
  }

  /// After registered-key entry, reconcile the settings only when the PIN hash is absent.
  Future<void> reconcileMissingPin({required bool Function() isCurrent}) async {
    final revision = ++_pinRevision;
    if (await readPinStored() != PinStored.absent || revision != _pinRevision || !isCurrent()) return;
    _isSetPin = false;
    _isSetBiometrics = false;
    _pinLength = 0;
    try {
      await Future.wait([
        _sharedPrefs.setBoolAndConfirm(SharedPrefKeys.kIsSetPin, false),
        _sharedPrefs.setBoolAndConfirm(SharedPrefKeys.kIsSetBiometrics, false),
        _sharedPrefs.deleteSharedPrefsWithKey(SharedPrefKeys.kPinLength),
      ]);
    } catch (_) {
      // The verified storage read remains authoritative for this run.
    } finally {
      if (revision == _pinRevision) notifyListeners();
    }
  }

  /// 비밀번호 삭제
  Future<void> deletePin() async {
    _pinRevision++;
    await _secureStorageService.delete(key: kSecureStoragePinKey);
    _isSetPin = false;
    _isSetBiometrics = false;
    _pinLength = 0;
    _sharedPrefs.setBool(SharedPrefKeys.kIsSetPin, _isSetPin);
    _sharedPrefs.setBool(SharedPrefKeys.kIsSetBiometrics, _isSetBiometrics);
    _sharedPrefs.deleteSharedPrefsWithKey(SharedPrefKeys.kPinLength);
    notifyListeners();
  }

  /// 비밀번호 검증
  Future<bool> verifyPin(String inputPin) async {
    String hashedInput = generateHashString(inputPin);
    final savedPin = await _secureStorageService.read(key: kSecureStoragePinKey);
    return savedPin == hashedInput;
  }

  /// 비밀번호 분실
  Future<void> resetPassword() async {
    if (_resetting == null && !_realmManager.hasPendingWalletReset) {
      _commitWalletReset(pending: true);
    }
    await _clearPendingWalletReset();
  }

  /// A missing receipt with no active reset means S5 already finished before the splash mounted.
  Future<void>? get walletResetCompletion {
    try {
      return _resetting ?? (_realmManager.hasPendingWalletReset ? null : Future<void>.value());
    } catch (_) {
      return null;
    }
  }

  Future<bool> resumePendingWalletReset() async {
    if (_resetting == null && !_realmManager.hasPendingWalletReset) return false;
    await _clearPendingWalletReset();
    return true;
  }

  void _commitWalletReset({required bool pending}) {
    try {
      _realmManager.reset(pendingSecureCleanup: pending);
    } catch (_) {
      // The marker and wallet rows commit together, even when the acknowledgement is lost.
      if (_realmManager.hasPendingWalletReset != pending) rethrow;
    }
  }

  Future<void> _clearPendingWalletReset() {
    if (_resetting case final pending?) return pending;
    _pinRevision++;
    return _resetting = YubikeyLockService.instance.clearForWalletReset(afterClear: _finishWalletReset).whenComplete(
      () {
        _resetting = null;
      },
    );
  }

  Future<void> _finishWalletReset() async {
    _isSetBiometrics = false;
    _canCheckBiometrics = false;
    _isSetPin = false;
    _pinLength = 0;

    // 모으기 알림 설정 키만 지우면 기기에 예약한 알림이 남는다(B⑥ 버그 #2). 키를 지우기 전에 새 맞춤을 막고 '다음 실행에
    // 다시 지움' 표시를 남겨, 진행 중인 예약을 기다리다 앱이 꺼져도 다음 실행이 지운다(R3). 예약이 끝나면 마지막으로 지우고,
    // 지우지 못하면 다음 실행에서 다시 지운다. 키 지우기가 실패해도 막아 둔 알림은 풀고, 초기화는 이어 간다
    await GoalReminderController.beginAppReset();
    try {
      await _sharedPrefs.deleteMultipleKeys(SharedPrefKeys.keysToReset, confirm: true);
    } finally {
      try {
        await GoalReminderController.resetForAppReset();
      } catch (error) {
        Logger.error('Failed to reset goal reminders: $error');
      }
    }
    await WalletBackgroundPhotoStore().deleteAll();
    await checkDeviceBiometrics();
    _commitWalletReset(pending: false);
  }

  List<String> getShuffledNumberPad({bool isSettings = false}) {
    final random = Random();
    var randomNumberPad = List<String>.generate(10, (index) => index.toString());
    randomNumberPad.shuffle(random);
    randomNumberPad.insert(randomNumberPad.length - 1, !isSettings && _isSetBiometrics ? 'bio' : '');
    randomNumberPad.add('<');
    return randomNumberPad;
  }
}
