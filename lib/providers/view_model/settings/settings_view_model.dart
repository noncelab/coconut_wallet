import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:flutter/material.dart';

enum AppPinSetup { allowed, verifyExisting, unreadable, alreadySet }

enum AppPinRemovalBlock { enabled, paused, unreadable }

class SettingsViewModel extends ChangeNotifier {
  late final AuthProvider _authProvider;
  late final PreferenceProvider _preferenceProvider;

  AuthProvider get authProvider => _authProvider;
  bool get isSetPin => _authProvider.isSetPin;
  bool get isSetBiometrics => _authProvider.isSetBiometrics;
  bool get isBalanceHidden => _preferenceProvider.isBalanceHidden;
  bool get canCheckBiometrics => _authProvider.canCheckBiometrics;
  bool get isManualUtxoSelectionMode => _preferenceProvider.isManualUtxoSelectionMode;

  SettingsViewModel(this._authProvider, this._preferenceProvider);

  Future<bool> authenticateWithBiometrics({bool isSave = false}) async {
    return await _authProvider.authenticateWithBiometrics(isSave: isSave);
  }

  Future<void> saveIsSetBiometrics(bool value) async {
    await _authProvider.saveIsSetBiometrics(value);
  }

  void changeIsBalanceHidden(bool value) {
    _preferenceProvider.changeIsBalanceHidden(value);
  }

  bool hasEnrolledLock(YubikeyLockService lock) => lock.snapshot.value.state?.enabledIntent == true;

  Future<AppPinSetup> pinSetupFor(YubikeyLockService lock) async {
    if (!hasEnrolledLock(lock)) return AppPinSetup.allowed;
    return switch (await _authProvider.readYubikeyPin()) {
      YubikeyPinAccess.ready => AppPinSetup.alreadySet,
      YubikeyPinAccess.absent => AppPinSetup.allowed,
      YubikeyPinAccess.unknown => AppPinSetup.unreadable,
      YubikeyPinAccess.flagMismatch => AppPinSetup.verifyExisting,
    };
  }

  Future<({AppPinRemovalBlock? block, VoidCallback? release})> beginPinRemoval(YubikeyLockService lock) async {
    try {
      final removal = await lock.beginPinRemoval();
      final state = removal.state;
      final block =
          state.isEnabled ? AppPinRemovalBlock.enabled : (state.enabledIntent ? AppPinRemovalBlock.paused : null);
      return (block: block, release: removal.release);
    } on YubikeyStorageException {
      return (block: AppPinRemovalBlock.unreadable, release: null);
    }
  }

  void setManualUtxoSelectionMode(bool value) {
    _preferenceProvider.setManualUtxoSelectionMode(value);
  }
}
