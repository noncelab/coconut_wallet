import 'dart:async';
import 'dart:math';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_exit_addresses.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_balance.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_board.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_background_sync.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_expiry_reminder.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_open_reminder.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_vtxo.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_backend.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_store.dart';
import 'package:coconut_wallet/constants/dust_constants.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

enum ArkWalletState { none, opening, open, failed }

enum ArkCreateStep { creating, backingUp, restoring, findingFunds, ready }

enum ArkSendOutcome { sent, pending, failed }

enum ArkBalanceUpdate { done, busy, failed }

enum ArkDeletionBlock { notReady, activeExit, balance, renewalStuck, expiredLeft, feeReturn }

class ArkSendResult {
  const ArkSendResult(this.outcome, {this.movementId, this.error});

  final ArkSendOutcome outcome;
  final int? movementId;
  final Object? error;
}

Uint8List _randomMnemonic(int wordCount) {
  final seed = Seed.random(mnemonicLength: wordCount, passphrase: Uint8List(0));
  try {
    return Uint8List.fromList(seed.mnemonic);
  } finally {
    seed.wipe();
  }
}

Future<Uint8List> _generateMnemonicInIsolate() => compute(_randomMnemonic, 12);

/// 앱의 아크 지갑 하나. 앱이 켜져 있는 동안 bark 지갑을 열어 둠
class ArkWalletProvider extends ChangeNotifier {
  ArkWalletProvider({
    required ArkWalletStore store,
    required ArkWalletBackend backend,
    Future<Uint8List> Function()? generateMnemonic,
    ArkExpiryReminder? reminder,
    ArkBackgroundSync? backgroundSync,
    bool remindToOpen = false,
    bool releaseInBackground = false,
    bool autoSync = true,
    DateTime Function()? now,
  }) : _store = store,
       _now = now ?? DateTime.now,
       _reminder = reminder,
       _backgroundSync = backgroundSync,
       _remindToOpen = remindToOpen,
       _releaseInBackground = releaseInBackground,
       _autoSync = autoSync,
       _backend = backend,
       _generateMnemonic = generateMnemonic ?? _generateMnemonicInIsolate,
       _info = store.read(),
       _exit = store.readExit(),
       _exitHistory = store.readExitHistory(),
       _balanceOutdated = store.readBalanceOutdated(),
       _unit = store.readUnit();

  final ArkWalletStore _store;
  final ArkWalletBackend _backend;
  final Future<Uint8List> Function() _generateMnemonic;
  final bool _autoSync;
  final ArkExpiryReminder? _reminder;
  final ArkBackgroundSync? _backgroundSync;

  /// 백그라운드 동기화가 끊겨도 앱을 열라고 알릴지
  final bool _remindToOpen;

  /// 앱이 뒤로 가면 bark 지갑을 닫아 백그라운드 동기화가 열 수 있게 하는 Android
  final bool _releaseInBackground;

  ArkWalletInfo? _info;
  BitcoinUnit _unit;
  ArkExitSession? _exit;
  List<ArkExitSession> _exitHistory;
  bool _advancingExit = false;
  bool _balanceOutdated;
  ArkWalletState _state = ArkWalletState.none;
  ArkCreateStep? _step;
  ArkBalance _balance = ArkBalance.zero;
  bool _isRecoveryPending = false;
  List<ArkMovement> _movements = const [];
  Map<int, ArkMovementStatus> _statuses = const {};
  String? _arkAddress;
  final DateTime Function() _now;

  /// 받기 화면을 닫아도 수령·실패·1시간까지 기다리는 인보이스(결제 해시 → 기한)
  final Map<String, DateTime> _awaitedInvoices = {};

  /// 받기 화면이 결제 완료를 직접 보여 주는 인보이스, 이 결제는 토스트 없이
  final Map<String, bool> _invoicesOnScreen = {}; // 결제 해시 → bark의 정산 기록을 확인했는지
  void showInvoiceOnScreen(String paymentHash) => _invoicesOnScreen.putIfAbsent(paymentHash, () => false);
  void hideInvoiceFromScreen(String paymentHash) => _invoicesOnScreen.remove(paymentHash);
  bool isInvoiceOnScreen(String? paymentHash) => _invoicesOnScreen.containsKey(paymentHash);

  /// 받기 화면이 떠 있으면 아크로 받은 결제는 그 화면의 완료 화면이 알림
  int _receiveScreens = 0;
  void showReceiveScreen() {
    _receiveScreens++;
    final info = _info;
    if (_arkAddress == null && info != null) unawaited(_prepareAddress(info.fingerprint).catchError((Object _) {}));
  }

  void hideReceiveScreen() => _receiveScreens = _receiveScreens > 0 ? _receiveScreens - 1 : 0;
  bool get isReceiveScreenOpen => _receiveScreens > 0;

  /// 아크 서버 상태. 서버가 필요한 bark 호출의 결과로 판단하고, 장애 중에는 [serverCheckInterval]마다 다시 확인
  ArkServerStatus get serverStatus => _serverStatus;
  ArkServerStatus _serverStatus = ArkServerStatus.unknown;
  int _serverFailures = 0;
  DateTime? _serverCheckedAt;
  static const serverDownAfterFailures = 2;
  static const serverCheckInterval = Duration(seconds: 30);

  /// 서버가 필요한 호출. 장애로 판단했으면 부르지 않음([recovering]은 복구 확인용 동기화). 실패하면 서버에 닿는지 확인해 장애를 판단
  Future<T> _server<T>(Future<T> Function() call, {bool recovering = false}) async {
    if (_serverStatus == ArkServerStatus.down && !recovering) throw const ArkServerDownException();
    try {
      return await call();
    } catch (error) {
      if (error is ArkServerTimeoutException) _serverFailed();
      await _checkServer();
      rethrow;
    }
  }

  /// 서버에 닿는지만 확인. 정상 판단은 동기화 성공으로만 함
  bool _serverReached = false;

  Future<bool> _checkServer() async {
    _serverCheckedAt = _now();
    final reachable = await _backend.canReachServer();
    _serverReached = reachable;
    if (reachable) {
      _serverFailures = 0;
    } else {
      _serverFailed();
    }
    return reachable;
  }

  /// 동기화가 성공함. 장애였으면 정상으로
  void _serverAnswered() {
    _serverFailures = 0;
    if (_serverStatus == ArkServerStatus.online) return;
    _serverStatus = ArkServerStatus.online;
    notifyListeners();
  }

  void _serverFailed() {
    _serverFailures++;
    if (_serverFailures < serverDownAfterFailures || _serverStatus == ArkServerStatus.down) return;
    _serverStatus = ArkServerStatus.down;
    notifyListeners();
  }

  /// 장애 중 만료가 이만큼 남았으면 서버 없이 출금을 권함(블록)
  static const suggestExitWithinBlocks = 288;

  /// 서버 장애 중 로컬에서 확인할 수 있는 출금 후보 중 가장 먼저 만료되는 것까지 남은 블록
  int? get exitSuggestionBlocksLeft {
    final tip = _tipHeight;
    if (_serverStatus != ArkServerStatus.down || tip == null || isBalanceOutdated) return null;
    for (final vtxo in _vtxos) {
      final left = vtxo.expiryHeight - tip;
      if (left > suggestExitWithinBlocks) break;
      if (left > 0 && !vtxo.isLocked && vtxo.amountSats >= DustThresholds.taproot) return left;
    }
    return null;
  }

  /// 사용자가 다시 연결을 누름. 기다리지 않고 바로 확인하고 동기화
  Future<void> retryServer() async {
    _serverCheckedAt = null;
    await syncNow();
  }

  /// 동기화에서 서버 작업을 해도 되는지. 장애 중이면 [serverCheckInterval]이 지났고 서버에 닿을 때만 해 봄
  Future<bool> _serverUsable() async {
    if (_serverStatus != ArkServerStatus.down) return true;
    final checkedAt = _serverCheckedAt;
    if (checkedAt != null && _now().difference(checkedAt) < serverCheckInterval) return false;
    return _checkServer();
  }

  Timer? _syncTimer;
  AppLifecycleListener? _lifecycle;
  List<ArkVtxo> _vtxos = const [];
  int? _tipHeight;
  int? _vtxoLifetime;
  bool _serverInfoMissing = false;
  Set<String> _renewingIds = const {};
  Map<int, String>? _memos;
  ArkBoardTerms? _boardTerms;
  ArkBoardFunding? _boardFunding;
  Set<int>? _settledIncomingIds;
  final StreamController<ArkMovement> _received = StreamController.broadcast();

  static const _normalSync = Duration(seconds: 30);
  static const _invoiceSync = Duration(seconds: 3);

  /// 서버가 예약된 갱신을 하는 때(만료 전 블록). bark 기본값 메인넷 216 - 72, 그 밖 36 - 12
  static int get renewWindowBlocks => NetworkType.currentNetworkType.isTestnet ? 24 : 144;

  /// 서버가 예약된 갱신을 이때까지 안 하면 서버 없이 출금해야 함. bark 기본값 메인넷 216 - 72 - 24, 그 밖 36 - 12 - 12
  static int get renewMissedBlocks => NetworkType.currentNetworkType.isTestnet ? 12 : 120;

  ArkWalletInfo? get info => _info;

  /// 서버 없이 출금 중이거나 끝난 기록
  ArkExitSession? get exit => _exit;

  /// 출금하려던 VTXO가 갱신 등으로 먼저 쓰여 잔액이 아크 지갑에 남은 경우
  bool get exitKeptBalance => _exit?.failure == ArkExitFailure.spent && _balance.total >= (_exit?.amountSats ?? 0);
  bool get hasActiveExit => _exit?.isActive ?? false;

  /// 지난 출금으로 정리된 같은 출금의 최신 기록
  ArkExitSession? filedExit(ArkExitSession session) =>
      _exitHistory.where((exit) => exit.startedAt == session.startedAt).firstOrNull;

  /// 출금 거래(bark movement)의 VTXO로 찾은 출금 기록. 기록 전에 한 출금은 없음
  ArkExitSession? exitOf(ArkMovement movement) {
    final ids = movement.inputVtxoIds.toSet();
    for (final exit in [if (_exit != null) _exit!, ..._exitHistory]) {
      if (exit.vtxoIds.any(ids.contains)) return exit;
    }
    return null;
  }

  /// 아크 지갑 화면의 금액 단위. 잔액을 누르면 sats와 ₿ 사이를 오감
  BitcoinUnit get unit => _unit;

  Future<void> toggleUnit() async {
    _unit = _unit == BitcoinUnit.sats ? BitcoinUnit.bip177 : BitcoinUnit.sats;
    notifyListeners();
    await _store.setUnit(_unit);
  }

  bool get hasWallet => _info != null;

  /// 잠금 화면에서도 앎. 저장된 지갑 정보만 봄
  bool get hasStoredWallet => _info != null || _store.read() != null;
  ArkWalletState get state => _state;
  ArkCreateStep? get step => _step;
  ArkBalance get balance => _balance;

  bool get needsBackup => _info != null && !_info!.backupVerified;
  bool get isRecoveryPending => _isRecoveryPending;

  /// 같은 12단어를 쓰는 다른 지갑이 잔액을 써서 보이는 잔액이 최신이 아님. 업데이트할 때까지 남음
  bool get isBalanceOutdated => _info != null && _balanceOutdated;

  /// 서버에 닿은 동기화가 이만큼 이어져도 갱신할 잔액이 남으면 갱신되지 않는 것으로 봄
  static const renewalStuckAfterSyncs = 2;
  int _unrenewedSyncs = 0;
  int _checkedUnrenewedSats = 0;

  bool get _isUnrenewedChecked => _checkedUnrenewedSats > 0 && _balance.needsRefresh <= _checkedUnrenewedSats;

  /// 만료됐거나 횟수 한도에 닿은 잔액이 갱신되지 않고 남아 있음. 업데이트로 확인한 잔액은 다시 묻지 않음
  bool get isRenewalStuck => _info != null && !_isUnrenewedChecked && _unrenewedSyncs >= renewalStuckAfterSyncs;

  void _countUnrenewed() {
    final wasStuck = isRenewalStuck;
    final isLeft = _balance.needsRefresh >= ArkVtxo.minRenewSats && _renewingIds.isEmpty;
    _unrenewedSyncs = isLeft ? _unrenewedSyncs + 1 : 0;
    if (_balance.needsRefresh == 0) _checkedUnrenewedSats = 0;
    if (wasStuck != isRenewalStuck) notifyListeners();
  }

  Future<void> _setBalanceOutdated(bool outdated) async {
    if (_balanceOutdated == outdated) return;
    _balanceOutdated = outdated;
    notifyListeners();
    await _store.setBalanceOutdated(outdated);
  }

  /// 끝나지 않은 거래가 있으면 다시 복원할 때 잃을 수 있어 막음
  bool get _hasUnfinishedWork =>
      _balance.pending > 0 ||
      _renewingIds.isNotEmpty ||
      _awaitedInvoices.isNotEmpty ||
      _exit?.isSettled == false ||
      hasActiveExit;

  /// 저장된 12단어로 다시 복원해 최신 잔액으로 바꿈. 거래 내역과 메모는 남기고, 실패하면 그대로 둠
  Future<ArkBalanceUpdate> updateOutdatedBalance() => _serial(() async {
    final info = _info;
    if (info == null || _state != ArkWalletState.open) return ArkBalanceUpdate.failed;
    final fingerprint = info.fingerprint;
    try {
      _balance = await _backend.balance(fingerprint);
      _renewingIds = await _backend.renewingVtxoIds(fingerprint);
      if (_hasUnfinishedWork) return ArkBalanceUpdate.busy;
      final history = await _backend.history(fingerprint);
      final mnemonic = await _store.readMnemonic(info);
      try {
        await _backend.rebuild(
          fingerprint,
          mnemonic,
          beforeCommit: () => _store.keepPastMovements([...history.where((movement) => movement.isVisibleInHistory)]),
        );
      } finally {
        mnemonic.fillRange(0, mnemonic.length, 0);
      }
    } catch (error) {
      Logger.error('ArkWalletProvider: updating the outdated balance failed: $error');
      _memos = null;
      if (!_backend.isOpen(fingerprint)) _state = ArkWalletState.failed;
      notifyListeners();
      return ArkBalanceUpdate.failed;
    }
    _memos = null;
    _arkAddress = null;
    _boardFunding = null;
    _settledIncomingIds = null;
    await _setBalanceOutdated(false);
    _unrenewedSyncs = 0;
    await _refreshAfterSend(fingerprint);
    _checkedUnrenewedSats = _balance.needsRefresh;
    await _loadVtxos(fingerprint);
    unawaited(syncNow());
    return ArkBalanceUpdate.done;
  });

  /// 지갑을 연 뒤 새로 들어와 끝난 입금
  Stream<ArkMovement> get received => _received.stream;

  /// 보여 줄 거래, 최신순
  List<ArkMovement> get movements {
    final exit = _exit;
    if (exit == null || !exit.isActive) return _movements;
    final since = exit.startedAt.subtract(const Duration(minutes: 1));
    if (_movements.any((movement) => movement.kind == ArkMovementKind.exit && !movement.createdAt.isBefore(since))) {
      return _movements;
    }
    final starting = ArkMovement.exitStarting(
      amountSats: exit.amountSats,
      destination: exit.destination,
      at: exit.startedAt,
    );
    return [starting, ..._movements]..sort((a, b) => b.timestamp.compareTo(a.timestamp));
  }

  /// 내역에서 숨긴 거래(잔액 변화 없이 실패한 결제)까지 포함한 상태
  ArkMovementStatus? statusOf(int? movementId) => movementId == null ? null : _statuses[movementId];
  String? get arkAddress => _arkAddress;
  bool get isSyncing => _syncTimer != null;

  /// 만료가 이른 순
  List<ArkVtxo> get vtxos => _vtxos;
  int? get tipHeight => _tipHeight;
  bool isRenewing(String vtxoId) => _renewingIds.contains(vtxoId);

  /// 서버가 예약된 갱신을 하지 않아 서버 없이 출금해야 하는 VTXO 중 가장 먼저 만료되는 것까지 남은 블록.
  /// 혼자 갱신할 수 없는 더스트는 뺌
  int? get renewMissedBlocksLeft {
    for (final vtxo in _vtxos) {
      final left = vtxo.blocksLeft(_tipHeight);
      if (left == null || left > renewMissedBlocks) return null;
      if (left <= 0 || vtxo.isLocked || vtxo.amountSats < ArkVtxo.minRenewSats) continue;
      if (isRenewing(vtxo.id) || isExiting(vtxo.id)) continue;
      return left;
    }
    return null;
  }

  /// 진행 중인 서버 없이 출금에 들어간 VTXO. 갱신하면 출금이 깨짐
  bool isExiting(String vtxoId) => (_exit?.isActive ?? false) && _exit!.vtxoIds.contains(vtxoId);

  /// 서버가 새 VTXO에 주는 수명(블록), 수명 막대에 씀
  int? get vtxoLifetime => _vtxoLifetime;

  /// bark의 로컬 조회에서 서버 정보가 없다고 확인했는지
  bool get isServerInfoMissing => _serverInfoMissing;

  /// 인보이스를 보여 주는 동안은 받은 결제를 빨리 수령하도록 짧게
  Duration get syncInterval => _awaitedInvoices.isEmpty && !_hasPendingLightningSend ? _normalSync : _invoiceSync;

  bool get _hasPendingLightningSend =>
      _movements.any((movement) => movement.kind == ArkMovementKind.lightningSend && movement.isPending);

  Duration? _syncPace;

  void _keepSyncPace() {
    if (_syncTimer != null && _syncPace != syncInterval) _startSync();
  }

  /// 지갑이 열려 잔액을 읽은 상태
  bool get isBalanceKnown => _state == ArkWalletState.open;

  Future<void> _tail = Future.value();

  /// 만들기·열기·지우기를 하나씩 차례로
  Future<T> _serial<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// [holdForBackup]이면 [finishCreateBackup]까지 만드는 중으로 둠
  Future<void> createNew({bool holdForBackup = false}) => _serial(() async {
    _setStep(ArkCreateStep.creating);
    final mnemonic = await _generateMnemonic();
    await _create(mnemonic, ArkSeedSource.created, holdForBackup: holdForBackup);
  });

  /// 만든 직후 백업 화면을 마침
  void finishCreateBackup() {
    if (_step == ArkCreateStep.backingUp) _setStep(ArkCreateStep.ready);
  }

  Future<void> restore(Uint8List mnemonic) => _serial(() => _create(mnemonic, ArkSeedSource.restored));

  Future<void> _create(Uint8List mnemonic, ArkSeedSource source, {bool holdForBackup = false}) async {
    final restore = source == ArkSeedSource.restored;
    try {
      if (restore) _setStep(ArkCreateStep.restoring);
      final fingerprint = await _backend.fingerprintOf(mnemonic);
      await _backend.create(fingerprint, mnemonic, restore: restore);
      if (restore) {
        await _syncRecovered(fingerprint);
      }
      if (restore) _setStep(ArkCreateStep.findingFunds);
      _balance = await _backend.balance(fingerprint);
      _isRecoveryPending = await _backend.isRecoveryPending(fingerprint);
      _info = await _store.save(mnemonic: mnemonic, fingerprint: fingerprint, source: source);
      await _readServerInfo(fingerprint);
      _state = ArkWalletState.open;
      _setStep(holdForBackup ? ArkCreateStep.backingUp : ArkCreateStep.ready);
      await _loadActivity(fingerprint);
      await _readRemindersAllowed();
      _startSync();
      unawaited(_backgroundSync?.schedule());
      unawaited(syncNow());
    } catch (_) {
      await _backend.wipeAll();
      await _store.clear();
      _info = null;
      _state = ArkWalletState.none;
      _setStep(null);
      rethrow;
    } finally {
      mnemonic.fillRange(0, mnemonic.length, 0);
    }
  }

  Future<void> openAfterAppEntrance() => _serial(_openAfterAppEntrance);

  Future<void> _openAfterAppEntrance() async {
    final info = _info = _store.read() ?? await _recoverLostSettings();
    if (info == null) {
      _state = ArkWalletState.none;
      notifyListeners();
      return;
    }
    if (_backend.isOpen(info.fingerprint)) {
      try {
        await _readServerInfo(info.fingerprint);
        await refreshBalance();
      } catch (error) {
        Logger.error('ArkWalletProvider: failed to refresh the Ark balance: $error');
      }
      return;
    }
    _state = ArkWalletState.opening;
    notifyListeners();
    try {
      final mnemonic = await _store.readMnemonic(info);
      try {
        await _backend.open(info.fingerprint, mnemonic);
      } finally {
        mnemonic.fillRange(0, mnemonic.length, 0);
      }
    } catch (error) {
      Logger.error('ArkWalletProvider: failed to open the Ark wallet: $error');
      _state = ArkWalletState.failed;
      notifyListeners();
      return;
    }
    await _readServerInfo(info.fingerprint);
    _state = ArkWalletState.open;
    for (final read in [refreshBalance, () => _loadActivity(info.fingerprint), _readRemindersAllowed]) {
      try {
        await read();
      } catch (error) {
        Logger.error('ArkWalletProvider: failed to read the opened Ark wallet: $error');
      }
    }
    notifyListeners();
    if (!await _checkServer()) await _checkServer();
    _startSync();
    unawaited(_backgroundSync?.schedule());
    final opened = _info;
    if (opened != null) unawaited(_prepareAddress(opened.fingerprint).catchError((Object _) {}));
    unawaited(syncNow());
  }

  /// 설정이 사라져도 bark 데이터와 니모닉은 지우지 않음. 되돌릴 수 없어서
  Future<ArkWalletInfo?> _recoverLostSettings() async {
    final fingerprints = await _backend.listFingerprints();
    if (fingerprints.isEmpty) {
      await _store.clear();
      return null;
    }
    try {
      return await _store.recover(fingerprints, _backend.fingerprintOf);
    } catch (error) {
      Logger.error('ArkWalletProvider: failed to recover the lost Ark wallet settings: $error');
      return null;
    }
  }

  Future<void> refreshBalance() async {
    final info = _info;
    if (info == null || !_backend.isOpen(info.fingerprint)) return;
    _balance = await _backend.balance(info.fingerprint);
    _isRecoveryPending = await _backend.isRecoveryPending(info.fingerprint);
    notifyListeners();
  }

  /// 우편함·라운드·라이트닝 수령을 맞춘 뒤 잔액과 내역을 다시 읽음
  Future<void>? _queuedSync;

  /// 아직 시작하지 않은 동기화가 있으면 그것을 기다림
  Future<void> syncNow() =>
      _queuedSync ??= _serial(() async {
        _queuedSync = null;
        final info = _info;
        if (info == null || !_backend.isOpen(info.fingerprint)) return;
        final recovering = _serverStatus == ArkServerStatus.down;
        var synced = false;
        var reached = false;
        if (await _serverUsable()) {
          try {
            await _server(() => _backend.sync(info.fingerprint), recovering: recovering);
            _serverAnswered();
            synced = reached = true;
          } catch (error) {
            reached = error is! ArkServerTimeoutException && error is! ArkServerDownException && _serverReached;
            Logger.error('ArkWalletProvider: sync failed: $error');
          }
        }
        try {
          _balance = await _backend.balance(info.fingerprint);
          _isRecoveryPending = await _backend.isRecoveryPending(info.fingerprint);
          await _loadActivity(info.fingerprint, afterSync: true);
        } catch (error) {
          Logger.error('ArkWalletProvider: reading after sync failed: $error');
        }
        await _loadVtxos(info.fingerprint);
        if (reached) _countUnrenewed();
        await _advanceExit(info.fingerprint);
        await _updateExitReminder();
        if (synced) await _updateOpenReminder();
        if (synced) await _scanExitFeeWallet(info.fingerprint);
      });

  bool _exitFeeScanTried = false;

  /// 오래 걸릴 수 있어 화면을 갱신한 뒤, 앱을 켤 때마다 최대 한 번만 시도
  Future<void> _scanExitFeeWallet(String fingerprint) async {
    if (_exitFeeScanTried || hasActiveExit) return;
    _exitFeeScanTried = true;
    try {
      await _backend.scanExitFeeWallet(fingerprint);
    } catch (error) {
      Logger.error('ArkWalletProvider: exit fee wallet scan failed, retrying on the next launch: $error');
    }
  }

  Future<void> _loadVtxos(String fingerprint) async {
    try {
      _vtxos = [...await _backend.vtxos(fingerprint)]..sort((a, b) => a.expiryHeight.compareTo(b.expiryHeight));
      _tipHeight = await _backend.tipHeight();
      _renewingIds = await _backend.renewingVtxoIds(fingerprint);
    } catch (error) {
      Logger.error('ArkWalletProvider: failed to read VTXOs: $error');
    }
    if (_vtxoLifetime == null) await _readServerInfo(fingerprint);
    notifyListeners();
    await _readRemindersAllowed();
  }

  Future<void> _readServerInfo(String fingerprint) async {
    try {
      // bark는 연결할 때 받은 ArkInfo를 로컬에서 읽으므로 서버 장애 중에도 확인할 수 있다.
      _vtxoLifetime = await _backend.vtxoLifetime(fingerprint);
      _serverInfoMissing = _vtxoLifetime == null;
    } catch (error) {
      _vtxoLifetime = null;
      _serverInfoMissing = false;
      Logger.error('ArkWalletProvider: failed to read cached server info: $error');
    }
  }

  /// 서버 없이 출금 알림을 띄울 수 없음
  bool get remindersOff => _notificationAccess != null && _notificationAccess != ArkNotificationAccess.allowed;
  bool get remindersOn => _notificationAccess == ArkNotificationAccess.allowed;

  /// 시스템 권한 창을 다시 띄울 수 없어 앱 설정에서 켜야 함
  bool get remindersBlocked => _notificationAccess == ArkNotificationAccess.blocked;
  ArkNotificationAccess? _notificationAccess;

  /// 알림 허용을 물음. 시스템 창을 다시 띄울 수 없으면 앱 설정을 염
  Future<void> allowReminders() async {
    final reminder = _reminder;
    if (reminder == null) return;
    if (_notificationAccess == ArkNotificationAccess.blocked) {
      await reminder.openSettings();
    } else {
      await reminder.askToAllow();
    }
    await _readRemindersAllowed();
  }

  Future<void> _readRemindersAllowed() async {
    final access = await _reminder?.access();
    if (access == _notificationAccess) return;
    _notificationAccess = access;
    notifyListeners();
  }

  /// 복구가 다시 찾은 출금은 동기화를 거쳐야 끝난 것으로 바뀌고, 한 번으로는 다 바뀌지 않음. 부풀려진 잔액이 머무는 시간을 줄이려고 출금 중 금액이 그대로일 때까지 되풀이
  Future<void> _syncRecovered(String fingerprint) async {
    int? pendingExit;
    for (var round = 0; round < 3; round++) {
      try {
        await _server(() => _backend.sync(fingerprint));
        _serverAnswered();
        final now = (await _backend.balance(fingerprint)).pendingExit;
        if (now == 0 || now == pendingExit) return;
        pendingExit = now;
      } catch (error) {
        Logger.error('ArkWalletProvider: sync after restore failed: $error');
        return;
      }
    }
  }

  /// 주소는 서버와 동기화한 뒤에만 받음. 서버 없이 만든 직후의 주소는 다른 지갑이 해석하지 못함
  Future<void> _loadActivity(String fingerprint, {bool afterSync = false}) async {
    final history = await _backend.history(fingerprint);
    _statuses = {for (final movement in history) movement.id: movement.status};
    final past = _store.readPastMovements();
    final rejected = _store.readRejectedSends().where(
      (sent) =>
          ![...history, ...past].any(
            (movement) =>
                movement.sentTo.contains(sent.sentTo.first) &&
                movement.createdAt.difference(sent.createdAt).abs() < const Duration(minutes: 2),
          ),
    );
    _movements = mergeArkExits(
      [
        ...history.where((movement) => movement.isVisibleInHistory && !past.any(movement.isSameAsPast)),
        ...past,
        ...rejected,
      ]..sort((a, b) => b.timestamp.compareTo(a.timestamp)),
    );
    _announceReceived();
    await _pruneAwaitedInvoices(fingerprint, history);
    if (afterSync) await _prepareAddress(fingerprint, afterSync: true);
    _keepSyncPace();
    notifyListeners();
  }

  /// 받기 화면을 열자마자 보이도록 서버에 닿으면 동기화를 기다리지 않고 미리 만듦. 서버 정보 없이 만든 주소는 다른 지갑이 해석하지 못하고, 복구가 남은 지갑은 쓴 주소를 다시 줄 수 있어 동기화 뒤에
  Future<void> _prepareAddress(String fingerprint, {bool afterSync = false}) {
    if (_arkAddress != null || _serverStatus == ArkServerStatus.down) return Future.value();
    if (!afterSync && (_isRecoveryPending || !(_serverReached || _serverStatus == ArkServerStatus.online))) {
      return Future.value();
    }
    return _addressRequest ??= _server(() => _backend.newArkAddress(fingerprint))
        .then((address) {
          _arkAddress = address;
          notifyListeners();
        })
        .whenComplete(() => _addressRequest = null);
  }

  Future<void>? _addressRequest;

  void _announceReceived() {
    final settled = [
      for (final movement in _movements)
        if (!movement.isSend && !movement.isPending && !movement.isFailed && movement.effectiveBalanceSats > 0)
          movement,
    ];
    final known = _settledIncomingIds;
    _settledIncomingIds = {for (final movement in settled) movement.id};
    if (known == null) return;
    for (final movement in settled.reversed) {
      if (!known.contains(movement.id)) _received.add(movement);
    }
  }

  void _startSync() {
    if (!_autoSync) return;
    _syncTimer?.cancel();
    _syncPace = syncInterval;
    _syncTimer = Timer.periodic(_syncPace!, (_) => syncNow());
    _lifecycle ??= AppLifecycleListener(
      onPause: () {
        _syncTimer?.cancel();
        _syncTimer = null;
        unawaited(_updateOpenReminder());
        if (_releaseInBackground) unawaited(releaseForBackground());
      },
      onResume: () {
        if (_state != ArkWalletState.open) return;
        unawaited(_resumeFromBackground());
      },
    );
  }

  Future<void> releaseForBackground() => _serial(() async {
    final info = _info;
    if (_state != ArkWalletState.open || info == null || !_backend.isOpen(info.fingerprint)) return;
    try {
      await _backend.close(info.fingerprint);
    } catch (error) {
      Logger.error('ArkWalletProvider: failed to release the Ark wallet: $error');
    }
  });

  Future<void> _resumeFromBackground() async {
    await _serial(() async {
      final info = _info;
      if (info == null || _backend.isOpen(info.fingerprint)) return;
      final mnemonic = await _store.readMnemonic(info);
      try {
        await _backend.open(info.fingerprint, mnemonic);
      } catch (error) {
        Logger.error('ArkWalletProvider: failed to reopen the Ark wallet: $error');
      } finally {
        mnemonic.fillRange(0, mnemonic.length, 0);
      }
    });
    _startSync();
    await syncNow();
  }

  void _stopSync() {
    _syncTimer?.cancel();
    _syncTimer = null;
  }

  Future<ArkLightningInvoice> createInvoice(int amountSats, {String? description}) => _serial(() async {
    final invoice = await _server(
      () => _backend.createLightningInvoice(_info!.fingerprint, amountSats, description: description),
    );
    _awaitedInvoices[invoice.paymentHash] = _now().add(_invoiceWait);
    if (_syncTimer != null) _startSync();
    notifyListeners();
    return invoice;
  });

  static const _invoiceWait = Duration(hours: 1);

  Future<void> _pruneAwaitedInvoices(String fingerprint, List<ArkMovement> history) async {
    if (_awaitedInvoices.isEmpty) return;
    final now = _now();
    final finished = {
      for (final movement in history)
        if (movement.paymentHash != null && movement.status != ArkMovementStatus.pending) movement.paymentHash!,
    };
    // bark는 성공 거래보다 정산 기록을 먼저 씀. 화면에서 기다리는 건만 로컬 기록을 확인함.
    for (final hash in _invoicesOnScreen.keys.toList()) {
      if (!_awaitedInvoices.containsKey(hash) || finished.contains(hash)) continue;
      try {
        if (await _backend.isLightningReceiveSettled(fingerprint, hash)) {
          finished.add(hash);
          if (isInvoiceOnScreen(hash)) _invoicesOnScreen[hash] = true;
        }
      } catch (error) {
        Logger.error('ArkWalletProvider: reading invoice settlement failed: $error');
      }
    }
    _awaitedInvoices.removeWhere((hash, until) => now.isAfter(until) || finished.contains(hash));
    if (_awaitedInvoices.isEmpty && _syncTimer != null) _startSync();
  }

  ArkMovement? _paidInvoiceMovement(String paymentHash) =>
      _movements
          .where(
            (movement) =>
                movement.paymentHash == paymentHash &&
                movement.kind == ArkMovementKind.lightningReceive &&
                movement.status == ArkMovementStatus.successful,
          )
          .firstOrNull;

  bool isInvoicePaid(String paymentHash) =>
      _invoicesOnScreen[paymentHash] == true || _paidInvoiceMovement(paymentHash) != null;

  int? receivedInvoiceSats(ArkLightningInvoice invoice) =>
      _paidInvoiceMovement(invoice.paymentHash)?.effectiveBalanceSats ??
      (_invoicesOnScreen[invoice.paymentHash] == true ? invoice.netAmountSats : null);

  Future<int> estimateFee(ArkPaymentRail rail, int amountSats) =>
      _serial(() => _server(() => _backend.estimateSendFee(_info!.fingerprint, rail, amountSats)));

  Future<ArkSendResult> send(
    ArkPaymentRail rail,
    String destination,
    int amountSats, {
    bool invoiceHasAmount = false,
    String? memo,
  }) => _serial(() async {
    final fingerprint = _info!.fingerprint;
    int? movementId;
    ArkSendResult? exceptionResult;
    try {
      movementId = await _server(
        () => _backend.send(fingerprint, rail, destination, amountSats, invoiceHasAmount: invoiceHasAmount),
      );
    } on ArkServerTimeoutException {
      // 늦은 응답일 뿐 bark는 계속 보낼 수 있음
      Logger.error('ArkWalletProvider: send timed out, bark may still finish it');
      exceptionResult = const ArkSendResult(ArkSendOutcome.pending);
    } on ArkPaymentException catch (error) {
      Logger.error('ArkWalletProvider: send failed: ${error.cause}');
      movementId = error.movementId;
      exceptionResult = ArkSendResult(ArkSendOutcome.failed, movementId: movementId, error: error.cause);
    } catch (error) {
      // 결제 오류는 위에서 처리하므로 여기는 보내기 전에 멈춘 경우
      Logger.error('ArkWalletProvider: send did not start: $error');
      exceptionResult = ArkSendResult(ArkSendOutcome.failed, error: error);
    }
    if (isArkBalanceOutdatedError(exceptionResult?.error)) await _setBalanceOutdated(true);
    if (exceptionResult?.outcome == ArkSendOutcome.failed && movementId == null) {
      movementId = await _recordRejectedSend(rail, destination, amountSats);
    }
    if (movementId != null && memo != null) {
      try {
        await _setMemo(movementId, memo);
      } catch (error) {
        Logger.error('ArkWalletProvider: could not save send memo (${error.runtimeType})');
      }
    }
    await _refreshAfterSend(fingerprint);
    if (exceptionResult != null) return exceptionResult;
    final outcome = switch (statusOf(movementId)) {
      ArkMovementStatus.pending => ArkSendOutcome.pending,
      ArkMovementStatus.failed || ArkMovementStatus.canceled => ArkSendOutcome.failed,
      _ => ArkSendOutcome.sent,
    };
    return ArkSendResult(outcome, movementId: movementId);
  });

  /// 사용자가 보냈지만 bark가 기록 없이 거절한 보내기를 내역에 남김
  Future<int?> _recordRejectedSend(ArkPaymentRail rail, String destination, int amountSats) async {
    final now = _now();
    final movement = ArkMovement.rejectedSend(
      id: -now.microsecondsSinceEpoch,
      lightning: rail == ArkPaymentRail.lightningInvoice || rail == ArkPaymentRail.lightningAddress,
      destination: destination,
      amountSats: amountSats,
      at: now,
    );
    try {
      await _store.addRejectedSend(movement);
      return movement.id;
    } catch (error) {
      Logger.error('ArkWalletProvider: could not record a rejected send (${error.runtimeType})');
      return null;
    }
  }

  Future<void> _refreshAfterSend(String fingerprint) async {
    try {
      _balance = await _backend.balance(fingerprint);
      await _loadActivity(fingerprint);
    } catch (error) {
      Logger.error('ArkWalletProvider: refresh after send failed: $error');
    }
  }

  String? memoOf(int movementId) => (_memos ??= _store.readMemos())[movementId];

  Future<void> setMemo(int movementId, String memo) async {
    await _setMemo(movementId, memo);
    notifyListeners();
  }

  Future<void> _setMemo(int movementId, String memo) async {
    await _store.setMemo(movementId, memo);
    _memos = _store.readMemos();
  }

  /// 서버 보딩 한도, 한 번 읽어 둠
  Future<ArkBoardTerms> boardTerms() async =>
      _boardTerms ??= await _server<ArkBoardTerms>(() => _backend.boardTerms(_info!.fingerprint));

  /// 보딩 주소. 보딩을 등록할 때까지 같은 주소(새로 받을 때마다 아크 키를 하나 씀)
  /// bark 0.9.2부터 주소를 받은 뒤 10분 안에 등록해야 하고 주소 하나에 등록 한 번이라, 등록 직전에는 [fresh]로 새로 받음
  Future<ArkBoardFunding> boardFunding({bool fresh = false}) => _serial(() async {
    if (fresh) _boardFunding = null;
    return _boardFunding ??= await _server<ArkBoardFunding>(() => _backend.boardFunding(_info!.fingerprint));
  });

  Future<int> estimateBoardFee(int amountSats) =>
      _serial(() => _server(() => _backend.estimateBoardFee(_info!.fingerprint, amountSats)));

  Future<void> board({required String unsignedPsbtBase64, required ArkBoardFunding funding}) => _serial(() async {
    await _server(() => _backend.board(_info!.fingerprint, unsignedPsbtBase64: unsignedPsbtBase64, funding: funding));
    _boardFunding = null;
    await _updateOpenReminder(fillPending: true);
  });

  Future<String> broadcastTx(String txHex) => _serial(() => _backend.broadcastTx(_info!.fingerprint, txHex));

  Future<int> estimateExportFee(String address, {int? amountSats}) =>
      _serial(() => _server(() => _backend.estimateExportFee(_info!.fingerprint, address, amountSats: amountSats)));

  /// 아크 잔액을 내 지갑 주소로. [amountSats]가 없으면 전부
  /// 거래 ID. 오류가 나도 bark가 내보내기를 붙잡고 있으면 null, 다음 동기화 때 bark가 이어서 함
  Future<String?> export(String address, {int? amountSats}) => _serial(() async {
    final fingerprint = _info!.fingerprint;
    final before = await _exportState(fingerprint);
    try {
      return await _server(() => _backend.export(fingerprint, address, amountSats: amountSats));
    } on ArkServerTimeoutException {
      // 늦은 응답일 뿐 bark는 계속 내보낼 수 있음
      Logger.error('ArkWalletProvider: export timed out, bark may still finish it');
      return null;
    } catch (error) {
      if (!await _exportStillRunning(fingerprint, before)) {
        if (isArkBalanceOutdatedError(error)) await _setBalanceOutdated(true);
        rethrow;
      }
      Logger.error('ArkWalletProvider: export parked, bark retries on the next sync: $error');
      return null;
    } finally {
      await _refreshAfterSend(fingerprint);
    }
  });

  /// 오류 뒤에도 bark가 내보내기를 붙잡고 있는지. 새 내보내기 항목이 생겼거나 내보내는 중인 잔액이 늘었으면 진행 중
  Future<bool> _exportStillRunning(String fingerprint, ({int? pendingOffboard, int? lastMovementId}) before) async {
    final after = await _exportState(fingerprint);
    final lastBefore = before.lastMovementId;
    try {
      final started = (await _backend.history(fingerprint)).any(
        (movement) =>
            (lastBefore == null || movement.id > lastBefore) &&
            (movement.kind == ArkMovementKind.sendOnchain || movement.kind == ArkMovementKind.offboard) &&
            !movement.isFailed,
      );
      if (started && lastBefore != null) return true;
    } catch (_) {}
    final pendingBefore = before.pendingOffboard;
    final pendingAfter = after.pendingOffboard;
    return pendingBefore != null && pendingAfter != null && pendingAfter > pendingBefore;
  }

  Future<({int? pendingOffboard, int? lastMovementId})> _exportState(String fingerprint) async {
    int? lastMovementId;
    try {
      final history = await _backend.history(fingerprint);
      lastMovementId = history.isEmpty ? 0 : history.map((movement) => movement.id).reduce((a, b) => a > b ? a : b);
    } catch (_) {}
    return (pendingOffboard: await _pendingOffboard(fingerprint), lastMovementId: lastMovementId);
  }

  Future<int?> _pendingOffboard(String fingerprint) async {
    try {
      return (await _backend.balance(fingerprint)).pendingOffboard;
    } catch (_) {
      return null;
    }
  }

  Future<ArkExitQuote> estimateExit() =>
      _serial(() async => (await _backend.estimateExit(_info!.fingerprint)).withLeftover(exitLeftoverSats));

  /// 지난 출금에서 돌려받지 못하고 수수료 지갑에 남은 금액
  int get exitLeftoverSats => (_exit ?? (_exitHistory.isEmpty ? null : _exitHistory.first))?.keptLeftoverSats ?? 0;

  Future<String> exitFeeAddress() => _serial(() => _backend.exitFeeAddress(_info!.fingerprint));

  /// 수수료 준비 거래를 보낸 뒤 부름. 그 거래가 확정되면 동기화 때 출금을 시작함
  Future<void> beginExit(ArkExitSession session) => _updateExit(session);

  /// 수수료 거래를 보내지 못해 시작 전 출금을 되돌림
  Future<void> cancelUnfundedExit() async {
    if (_exit?.phase != ArkExitPhase.funding) return;
    _exit = null;
    await _store.saveExit(null);
    await _updateExitReminder();
    notifyListeners();
  }

  /// 출금 중 모자란 수수료를 수수료 지갑으로 더 옮긴 뒤 부름
  Future<void> addExitFunding({required int sats, required int feeSats}) async {
    final session = _exit;
    if (session == null) return;
    await _updateExit(session.withExtraFunding(sats: sats, feeSats: feeSats));
  }

  /// 결과를 확인함. 정리가 끝났으면 바로, 아니면 끝나는 대로 지난 출금으로 넘어감
  Future<void> acknowledgeExit() async {
    final session = _exit;
    if (session == null || session.isActive || session.acknowledged) return;
    await _updateExit(session.copyWith(acknowledged: true));
  }

  /// 진행 중인 출금을 바꾸는 유일한 곳. 넘길 때가 되면 지난 출금으로 옮김
  Future<void> _updateExit(ArkExitSession next) async {
    await releaseArkExitAddresses(next);
    if (next.claimTxid case final txid? when !ArkExitClaimTxids().contains(txid)) await ArkExitClaimTxids().add(txid);
    if (next.isArchivable) {
      _exitHistory = [next, ..._exitHistory];
      _exit = null;
      await _store.saveExitHistory(_exitHistory);
      await _store.saveExit(null);
    } else {
      _exit = next;
      await _store.saveExit(next);
    }
    await _updateExitReminder();
    notifyListeners();
  }

  /// 서버 없이 출금이 다음 단계를 기다릴 때 알리는 때. 앱이 열려 있으면 동기화마다 다시 잡아 쓰는 중에는 울리지 않음
  static const exitReminderDelays = [Duration(minutes: 20), Duration(hours: 1), Duration(hours: 3)];

  /// 첫 채우기를 마친 뒤 앱을 열어야 할 때 알릴 수 있게 물어볼지
  bool get shouldAskOpenReminder => _remindToOpen && _notificationAccess == ArkNotificationAccess.askable;

  Future<void> askOpenReminder() async {
    await _reminder?.askToAllow();
    await _readRemindersAllowed();
    await _updateOpenReminder();
  }

  Future<void> _updateOpenReminder({bool fillPending = false}) async {
    final reminder = _reminder;
    final tip = _tipHeight;
    final lifetime = _vtxoLifetime;
    if (!_remindToOpen || reminder == null || tip == null || lifetime == null) return;
    await reminder.remindToOpenAt(
      arkOpenReminderAt(
        vtxos: _vtxos,
        tipHeight: tip,
        lifetimeBlocks: lifetime,
        windowBlocks: renewWindowBlocks,
        now: _now(),
        fillPending: fillPending || _balance.pendingBoard > 0,
      ),
    );
  }

  Future<void> _updateExitReminder() async {
    final reminder = _reminder;
    if (reminder == null) return;
    final exit = _exit;
    if (exit == null || !exit.isActive) return reminder.remindExitAt(const [], claimable: false);
    final now = _now();
    final claimable = exit.claimableHeight;
    final tip = _tipHeight;
    if (exit.phase == ArkExitPhase.waiting && claimable != null && tip != null) {
      final at = now.add(const Duration(minutes: 10) * max(1, claimable - tip));
      return reminder.remindExitAt([at], claimable: true);
    }
    return reminder.remindExitAt([for (final delay in exitReminderDelays) now.add(delay)], claimable: false);
  }

  Future<void> _advanceExit(String fingerprint) async {
    final session = _exit;
    if (session == null || _advancingExit) return;
    if (session.isSettled) {
      if (session.phase == ArkExitPhase.done && !session.acknowledged) await _updateExit(session);
      return;
    }
    _advancingExit = true;
    try {
      final next = await nextArkExitState(_backend.exitSteps(fingerprint), session, tipHeight: _tipHeight);
      if (identical(next, session) || !identical(_exit, session)) return;
      await _updateExit(next);
    } catch (error) {
      Logger.error('ArkWalletProvider: exit did not advance: $error');
    } finally {
      _advancingExit = false;
    }
  }

  Future<Uint8List> readMnemonicForBackup() => _store.readMnemonic(_info!);

  Future<void> markBackupVerified() async {
    await _store.markBackupVerified();
    _info = _store.read();
    notifyListeners();
  }

  int _feeWalletLeftoverSats = 0;

  /// 지갑과 함께 지워질 출금 수수료 지갑 잔액. 삭제 확인 전 [requestDeletion]이 채움
  int get deletionLeftoverSats => max(_feeWalletLeftoverSats, exitLeftoverSats);

  Future<void> wipe() => _serial(_wipe);

  /// 확인창을 열기 전에 동기화하고, 인증 후에는 현재 로컬 상태를 다시 확인한 뒤 같은 작업 안에서 지운다.
  /// [abandonExpiredSats]는 사용자가 포기하기로 한 만료 잔액. 이보다 늘었으면 다시 막음
  Future<ArkDeletionBlock?> requestDeletion({required bool confirmed, int abandonExpiredSats = 0}) => _serial(() async {
    if (!isBalanceKnown) return ArkDeletionBlock.notReady;
    if (hasActiveExit) return ArkDeletionBlock.activeExit;
    if (_balance.total > 0) {
      if (_balance.total != _balance.needsRefresh) return ArkDeletionBlock.balance;
      final isLeftAfterCheck = _isUnrenewedChecked && (_unrenewedSyncs > 0 || _balance.total < ArkVtxo.minRenewSats);
      if (!isLeftAfterCheck) return ArkDeletionBlock.renewalStuck;
      if (_balance.total != _balance.lightningOnly) return ArkDeletionBlock.balance;
      if (_balance.total > abandonExpiredSats) return ArkDeletionBlock.expiredLeft;
    }
    if (_exit?.isSettled == false) return ArkDeletionBlock.feeReturn;
    try {
      if (await _backend.hasUnconfirmedExitFeeTransactions(_info!.fingerprint, syncFirst: !confirmed)) {
        return ArkDeletionBlock.feeReturn;
      }
      _feeWalletLeftoverSats = await _backend.exitFeeBalanceSats(_info!.fingerprint);
    } catch (error) {
      Logger.error('ArkWalletProvider: could not read exit fee wallet history: $error');
      return ArkDeletionBlock.notReady;
    }
    if (confirmed) await _wipe();
    return null;
  });

  Future<void> _wipe() async {
    _stopSync();
    _awaitedInvoices.clear();
    _invoicesOnScreen.clear();
    _movements = const [];
    _statuses = const {};
    _arkAddress = null;
    _vtxos = const [];
    _tipHeight = null;
    _vtxoLifetime = null;
    _serverInfoMissing = false;
    _renewingIds = const {};
    _memos = null;
    _boardTerms = null;
    _boardFunding = null;
    _exit = null;
    _exitHistory = const [];
    _settledIncomingIds = null;
    _serverStatus = ArkServerStatus.unknown;
    _serverFailures = 0;
    _serverCheckedAt = null;
    await _reminder?.remindExitAt(const [], claimable: false);
    await _reminder?.remindToOpenAt(null);
    await _backgroundSync?.cancel();
    await _backend.wipeAll();
    await _store.clear();
    _info = null;
    _state = ArkWalletState.none;
    _step = null;
    _balance = ArkBalance.zero;
    _isRecoveryPending = false;
    _balanceOutdated = false;
    _unrenewedSyncs = 0;
    _checkedUnrenewedSats = 0;
    _exitFeeScanTried = false;
    notifyListeners();
  }

  void _setStep(ArkCreateStep? step) {
    _step = step;
    notifyListeners();
  }

  @override
  void dispose() {
    _received.close();
    _stopSync();
    _lifecycle?.dispose();
    super.dispose();
  }
}
