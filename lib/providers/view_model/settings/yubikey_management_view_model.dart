import 'dart:async';

import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/providers/view_model/settings/yubikey_read_state.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_subscription.dart';
import 'package:flutter/foundation.dart';

export 'package:coconut_wallet/services/security/yubikey_subscription.dart' show yubikeySubscriptionOk;

enum YubikeyLockBody { loading, off, on, unreadable, paused }

enum YubikeyAddKeyBlock { checking, storage, off, paused, pinRequired, pinMismatch, premium, limit }

typedef YubikeyEnrollmentWallet = ({int id, String name, bool backedUp});
typedef YubikeyEnrollmentChecklist = ({List<YubikeyEnrollmentWallet> wallets, bool needsPin});

typedef YubikeySettingsRow = ({bool emphasized, bool? on, bool paused, bool openPremium});

YubikeySettingsRow yubikeySettingsRow(
  YubikeyLockSnapshot snapshot,
  EntitlementService? premium, {
  YubikeySubscription? subscription,
}) {
  final state = snapshot.state;
  if (snapshot.unreadable) return (emphasized: true, on: null, paused: false, openPremium: false);
  if (state?.isEnabled == true) return (emphasized: true, on: true, paused: false, openPremium: false);
  final subscribed = yubikeySubscriptionOk(premium);
  if (state?.pausedForExpiry == true) {
    final showSubscribed = subscription?.showsSubscription ?? subscribed;
    return (emphasized: showSubscribed, on: null, paused: showSubscribed, openPremium: !showSubscribed);
  }
  if (state == null) return (emphasized: subscribed, on: null, paused: false, openPremium: false);
  final status = premium?.state.value.status;
  final unsubscribed = !subscribed && (status == PremiumStatus.none || status == PremiumStatus.expired);
  return (emphasized: subscribed, on: subscribed ? false : null, paused: false, openPremium: unsubscribed);
}

class YubikeyManagementViewModel extends ChangeNotifier with YubikeyReadState {
  YubikeyManagementViewModel({
    required this.lock,
    required this.auth,
    required this.wallets,
    required this.premium,
    this.subscription,
  }) {
    _state.addListener(notifyListeners);
    _pinFlag = auth.isSetPin;
    auth.addListener(_pinFlagChanged);
    unawaited(refresh());
  }

  final YubikeyLockService lock;
  final AuthProvider auth;
  final WalletProvider wallets;
  final EntitlementService? premium;
  final YubikeySubscription? subscription;
  late final _state = Listenable.merge([
    lock.snapshot,
    wallets.walletLoadStateNotifier,
    wallets.walletItemListNotifier,
    subscription ?? premium?.state,
  ]);

  YubikeyPinAccess? pin;
  late bool _pinFlag;
  bool _disposed = false;

  YubikeyLockBody get body {
    final snapshot = lock.snapshot.value;
    final state = snapshot.state;
    if (snapshot.unreadable && !reading) return YubikeyLockBody.unreadable;
    if (state == null) return YubikeyLockBody.loading;
    if (state.pausedForExpiry) return YubikeyLockBody.paused;
    return state.isEnabled ? YubikeyLockBody.on : YubikeyLockBody.off;
  }

  List<YubikeyCredential> get keys =>
      [...?lock.snapshot.value.state?.credentials]..sort((a, b) => a.displayNumber.compareTo(b.displayNumber));
  bool get walletsLoaded => wallets.walletLoadState == WalletLoadState.loadCompleted;
  bool get subscribed => yubikeySubscriptionOk(premium);
  bool get showSubscribed => subscription?.showsSubscription ?? subscribed;
  bool get expired => subscription?.showsExpiry ?? false;
  bool get canEnrollKey => subscribed && auth.isSetPin;
  bool get canManage => !reading && body == YubikeyLockBody.on && pin == YubikeyPinAccess.ready;
  bool get canResume => !reading && body == YubikeyLockBody.paused && subscribed && pin == YubikeyPinAccess.ready;

  YubikeyAddKeyBlock? get addKeyBlock {
    if (reading) return YubikeyAddKeyBlock.checking;
    switch (body) {
      case YubikeyLockBody.loading:
        return YubikeyAddKeyBlock.checking;
      case YubikeyLockBody.unreadable:
        return YubikeyAddKeyBlock.storage;
      case YubikeyLockBody.off:
        return YubikeyAddKeyBlock.off;
      case YubikeyLockBody.paused:
        return YubikeyAddKeyBlock.paused;
      case YubikeyLockBody.on:
        break;
    }
    switch (pin) {
      case null:
      case YubikeyPinAccess.unknown:
        return YubikeyAddKeyBlock.storage;
      case YubikeyPinAccess.absent:
        return YubikeyAddKeyBlock.pinRequired;
      case YubikeyPinAccess.flagMismatch:
        return YubikeyAddKeyBlock.pinMismatch;
      case YubikeyPinAccess.ready:
        break;
    }
    if (!auth.isSetPin) return YubikeyAddKeyBlock.pinRequired;
    if (!subscribed) return YubikeyAddKeyBlock.premium;
    if (keys.length >= YubikeyLockService.maximumKeys) return YubikeyAddKeyBlock.limit;
    return null;
  }

  YubikeyEnrollmentRequirements get requirements => (
    subscriptionIsActive: subscribed,
    hasPin: !reading && auth.isSetPin && pin == YubikeyPinAccess.ready,
    allHotWalletsBackedUp: walletsLoaded && _hotWallets.every((wallet) => wallet.hotWalletMetadata!.backupVerified),
  );

  Iterable<WalletItemBase> get _hotWallets => wallets.walletItemList.where((wallet) => wallet.hasLocalKey);

  bool get _needsPin => pin == YubikeyPinAccess.absent;

  YubikeyEnrollmentChecklist? get enrollmentChecklist {
    if (!walletsLoaded || (requirements.allHotWalletsBackedUp && !_needsPin)) return null;
    return (
      wallets: [
        for (final wallet in _hotWallets)
          (id: wallet.id, name: wallet.name, backedUp: wallet.hotWalletMetadata!.backupVerified),
      ],
      needsPin: _needsPin,
    );
  }

  HotWalletMetadata? enrollmentBackupFor(int walletId) {
    if (body != YubikeyLockBody.off || !walletsLoaded || reading) return null;
    for (final wallet in _hotWallets) {
      if (wallet.id != walletId) continue;
      final metadata = wallet.hotWalletMetadata!;
      return metadata.backupVerified ? null : metadata;
    }
    return null;
  }

  bool get canSetEnrollmentPin => body == YubikeyLockBody.off && walletsLoaded && !reading && _needsPin;

  void _pinFlagChanged() {
    final flag = auth.isSetPin;
    if (flag == _pinFlag) return;
    _pinFlag = flag;
    unawaited(refreshPin());
  }

  Future<bool> confirmPinStored() async {
    final result = await refreshPin();
    return result == YubikeyPinAccess.ready && auth.isSetPin;
  }

  Future<YubikeyPinAccess> refreshPin() async {
    if (_disposed) return YubikeyPinAccess.unknown;
    final access = await readLatest(YubikeyReadSource.pin, (isCurrent) async {
      final result = await auth.readYubikeyPin();
      if (isCurrent()) pin = result;
      return result;
    });
    return access ?? YubikeyPinAccess.unknown;
  }

  Future<void> refresh() async {
    await Future.wait([refreshPin(), refreshLock()]);
  }

  Future<void> refreshLock() async {
    if (_disposed) return;
    await readLatest(YubikeyReadSource.lock, (_) async {
      try {
        await lock.read();
      } on YubikeyStorageException {
        // The lock snapshot already reports the failure with its last confirmed state.
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _state.removeListener(notifyListeners);
    auth.removeListener(_pinFlagChanged);
    super.dispose();
  }
}
