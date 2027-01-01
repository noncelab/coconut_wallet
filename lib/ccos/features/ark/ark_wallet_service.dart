import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bark_bitcoin/bark_bitcoin.dart' as bark;
import 'package:crypto/crypto.dart';
import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_balance.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_board.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_server_config.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_vtxo.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_backend.dart';
import 'package:coconut_wallet/services/fee_service.dart';
import 'package:coconut_wallet/services/model/response/recommended_fee.dart';
import 'package:coconut_wallet/services/security/hot_wallet_lifecycle_lock.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

String _masterFingerprint(({Uint8List mnemonic, String networkType}) input) {
  Seed? seed;
  try {
    NetworkType.setNetworkType(NetworkType.getNetworkType(input.networkType));
    seed = Seed.fromMnemonic(input.mnemonic, passphrase: Uint8List(0));
    final vault = SingleSignatureVault.fromSeed(seed);
    try {
      return vault.keyStore.masterFingerprint.toLowerCase();
    } finally {
      vault.keyStore.wipeSeed();
    }
  } finally {
    seed?.wipe();
    input.mnemonic.fillRange(0, input.mnemonic.length, 0);
  }
}

/// 출금 수수료 지갑의 12단어. 아크 12단어에서 HMAC으로 따로 뽑아 아크 키와 섞이지 않게
String deriveExitFeeMnemonic(Uint8List mnemonic) {
  final digest = Hmac(sha256, utf8.encode('coconut-ark-exit-fee-wallet')).convert(mnemonic).bytes;
  final seed = Seed.fromEntropy(Uint8List.fromList(digest.sublist(0, 16)));
  try {
    return utf8.decode(seed.mnemonic);
  } finally {
    seed.wipe();
  }
}

/// bark가 알려 준 거래 ID를 쓰고, ID가 없으면 호출 중 새로 생긴 송신 내역을 결제와 대조한다.
Future<int?> sendArkPayment(
  bark.WalletInterface wallet,
  ArkPaymentRail rail,
  String destination,
  int amountSats, {
  bool invoiceHasAmount = false,
}) async {
  final before = (await wallet.history()).map((movement) => movement.id).toSet();
  String? paymentHash =
      rail == ArkPaymentRail.lightningInvoice ? ArkPaymentRequest.bolt11PaymentHash(destination) : null;
  Object? error;
  try {
    final bark.LightningSendStatus status;
    switch (rail) {
      case ArkPaymentRail.ark:
        final id = await wallet.sendArkoorPayment(arkAddress: destination, amountSats: amountSats);
        return before.contains(id) ? null : id;
      case ArkPaymentRail.lightningInvoice:
        status = await wallet.payLightningInvoice(
          invoice: destination,
          amountSats: invoiceHasAmount ? null : amountSats,
          wait: false,
          retryForSecs: null,
        );
      case ArkPaymentRail.lightningAddress:
        status = await wallet.payLightningAddress(
          lightningAddress: destination,
          amountSats: amountSats,
          comment: null,
          wait: false,
          retryForSecs: null,
        );
      case ArkPaymentRail.onchain:
        throw UnsupportedError('on-chain sends come in step 4');
    }
    if (status is bark.InProgressLightningSendStatus) {
      final id = status.send.movementId;
      if (id != null) return before.contains(id) ? null : id;
      paymentHash = status.send.paymentHash;
    } else if (status is bark.PaidLightningSendStatus) {
      paymentHash = status.paymentHash;
    }
  } catch (e) {
    error = e;
  }
  int? movementId;
  try {
    final history = await wallet.history();
    movementId =
        history
            .where((m) => !before.contains(m.id) && _matchesPayment(m, rail, destination, amountSats, paymentHash))
            .singleOrNull
            ?.id;
  } catch (historyError) {
    Logger.error('ArkWalletService: could not read movements after sending: $historyError');
  }
  if (error != null) throw ArkPaymentException(error, movementId: movementId);
  return movementId;
}

bool _matchesPayment(
  bark.Movement movement,
  ArkPaymentRail rail,
  String destination,
  int amountSats,
  String? paymentHash,
) {
  if (rail == ArkPaymentRail.onchain || movement.subsystemKind != 'send') return false;
  final subsystem = rail == ArkPaymentRail.ark ? 'bark.arkoor' : 'bark.lightning_send';
  if (movement.subsystemName != subsystem) return false;

  // 진행 중이거나 실패한 결제의 실제 잔액 변화는 0일 수 있다.
  if (movement.intendedBalanceSats != 0) {
    if (movement.intendedBalanceSats != -amountSats) return false;
  } else if (movement.effectiveBalanceSats != 0 &&
      movement.effectiveBalanceSats + movement.offchainFeeSats != -amountSats) {
    return false;
  }
  final invoice = movement.lightningInvoice;
  final hash = movement.paymentHash ?? (invoice == null ? null : ArkPaymentRequest.bolt11PaymentHash(invoice));
  if (paymentHash != null && hash != null && hash.toLowerCase() != paymentHash.toLowerCase()) return false;
  if (rail == ArkPaymentRail.lightningInvoice &&
      invoice != null &&
      invoice.toLowerCase() != destination.toLowerCase()) {
    return false;
  }
  return movement.sentToAddresses.isEmpty ||
      movement.sentToAddresses.map(ArkPaymentDestination.parse).any((sent) {
        if (sent.type == 'invoice' && rail == ArkPaymentRail.lightningAddress && paymentHash != null) {
          return ArkPaymentRequest.bolt11PaymentHash(sent.value) == paymentHash.toLowerCase();
        }
        return rail == ArkPaymentRail.lightningAddress
            ? sent.value == destination
            : sent.value.toLowerCase() == destination.toLowerCase();
      });
}

class ArkWalletLockedException implements Exception {
  ArkWalletLockedException(this.fingerprint);

  final String fingerprint;

  @override
  String toString() => 'Ark wallet $fingerprint is not open';
}

/// bark 아크 지갑. 지갑은 12단어(패스프레이즈 없음)의 마스터 지문으로 구분
class ArkWalletService implements ArkWalletBackend {
  static final ArkWalletService _instance = ArkWalletService._();
  factory ArkWalletService() => _instance;
  ArkWalletService._() : _readFees = (() => FeeService().getRecommendedFees());

  @visibleForTesting
  ArkWalletService.withExitWallets(
    String fingerprint,
    bark.Wallet wallet,
    bark.OnchainWallet feeWallet, {
    required Future<RecommendedFee?> Function() readFees,
  }) : _readFees = readFees {
    _openWallets[_key(fingerprint)] = wallet;
    _exitFeeWallets[_key(fingerprint)] = feeWallet;
  }

  final Future<RecommendedFee?> Function() _readFees;

  final Map<String, bark.Wallet> _openWallets = {};

  /// 서버 없이 출금할 때 출금 거래 수수료(CPFP)를 내는 bark 온체인 지갑, 아크 지갑과 함께 열림
  final Map<String, bark.OnchainWallet> _exitFeeWallets = {};
  final Map<String, HotWalletLifecycleLock> _locks = {};
  Directory? _baseDir;

  @override
  bool isOpen(String fingerprint) => _openWallets.containsKey(_key(fingerprint));

  /// 사본으로 계산하므로 [mnemonic]은 그대로 둠
  @override
  Future<String> fingerprintOf(Uint8List mnemonic) => compute(_masterFingerprint, (
    mnemonic: Uint8List.fromList(mnemonic),
    networkType: NetworkType.currentNetworkType.toString(),
  ));

  Future<bool> exists(String fingerprint) async => (await _datadir(fingerprint)).exists();

  Future<T> withWallet<T>(String fingerprint, Future<T> Function(bark.Wallet wallet) action) {
    return _lock(fingerprint).synchronized(() async {
      final wallet = _openWallets[_key(fingerprint)];
      if (wallet == null) throw ArkWalletLockedException(fingerprint);
      return action(wallet);
    });
  }

  /// 아크 서버를 거치는 bark 호출. 서버가 응답 없이 멈춰도 [serverTimeout] 뒤에는 잠금을 풀고 [ArkServerTimeoutException]
  static const serverTimeout = Duration(seconds: 30);

  Future<T> withServer<T>(String fingerprint, Future<T> Function(bark.Wallet wallet) action) =>
      withWallet(fingerprint, (wallet) => _limited(action(wallet)));

  static Future<T> _limited<T>(Future<T> call) =>
      call.timeout(serverTimeout, onTimeout: () => throw const ArkServerTimeoutException());

  /// 서버 없이 만들 수 있음. [restore]면 서버에 닿을 때 bark 복구를 함께 돌리고, 못 돌렸으면 복구 대기로 표시
  @override
  Future<void> create(String fingerprint, Uint8List mnemonic, {required bool restore}) {
    return _lock(fingerprint).synchronized(() async {
      final datadir = await _datadir(fingerprint);
      if (await datadir.exists()) await _deleteLocked(fingerprint);
      await _deletePrevious(fingerprint);
      if (!restore) {
        await _open(fingerprint, mnemonic, create: true, runRecovery: false);
        await File(_feeWalletScannedPath(datadir)).create();
        return;
      }
      await _createRestored(fingerprint, mnemonic, runRecovery: await _probeServer());
    });
  }

  Future<void> _createRestored(String fingerprint, Uint8List mnemonic, {required bool runRecovery}) async {
    await _open(fingerprint, mnemonic, create: true, runRecovery: runRecovery);
    final status = _openWallets[_key(fingerprint)]!.recoveryStatus();
    Logger.log('ArkWalletService: seed recovery of $fingerprint: ${status.runtimeType}');
    if (status is! bark.CompletedRecoveryStatus) {
      await File(_recoveryPendingPath(await _datadir(fingerprint))).create();
    }
  }

  static const _rebuildSyncs = 10;
  static const _rebuildSyncWait = Duration(seconds: 3);

  @override
  Future<void> rebuild(String fingerprint, Uint8List mnemonic, {required Future<void> Function() beforeCommit}) {
    return _lock(fingerprint).synchronized(() async {
      if (!await _probeServer()) throw const ArkServerDownException();
      final datadir = await _datadir(fingerprint);
      final previous = await _previousDatadir(fingerprint);
      await _closeLocked(fingerprint);
      try {
        await previous.parent.create(recursive: true);
        await datadir.rename(previous.path);
        await _open(fingerprint, mnemonic, create: true, runRecovery: true);
        await _settleRebuilt(_openWallets[_key(fingerprint)]!);
        await _scanExitFeeWallet(fingerprint);
        await beforeCommit();
      } catch (error) {
        Logger.error('ArkWalletService: rebuilding $fingerprint failed, going back: $error');
        await _closeLocked(fingerprint);
        await _restorePrevious(fingerprint);
        await _open(fingerprint, mnemonic, create: false, runRecovery: false);
        rethrow;
      }
      try {
        await _deletePrevious(fingerprint);
      } catch (error) {
        Logger.error('ArkWalletService: deleting the previous data of $fingerprint failed: $error');
      }
    });
  }

  /// 복구가 끝나고 찾은 VTXO가 잔액에 잡힐 때까지 동기화
  Future<void> _settleRebuilt(bark.Wallet wallet) async {
    var report = switch (wallet.recoveryStatus()) {
      bark.CompletedRecoveryStatus(:final report) || bark.InProgressRecoveryStatus(:final report) => report,
      _ => throw StateError('seed recovery did not run'),
    };
    for (var round = 1; ; round++) {
      await _limited(wallet.maintenance());
      final pending = await wallet.pendingRecovery();
      report = pending ?? report;
      if (report.foreign.vtxoIds.isNotEmpty || report.abandoned.vtxoIds.isNotEmpty) {
        throw StateError('seed recovery left some VTXOs out');
      }
      if (pending == null) {
        final balance = ArkBalance.fromBark(await wallet.balance());
        if (balance.total > 0 || (await wallet.vtxos()).isEmpty) return;
      }
      if (round >= _rebuildSyncs) throw StateError('seed recovery did not settle');
      await Future<void>.delayed(_rebuildSyncWait);
    }
  }

  /// 다시 복원하다 끝내지 못해 예전 데이터가 남아 있는지
  Future<bool> hasInterruptedRebuild(String fingerprint) async => (await _previousDatadir(fingerprint)).exists();

  Future<void> _restorePrevious(String fingerprint) async {
    final previous = await _previousDatadir(fingerprint);
    if (!await previous.exists()) return;
    final datadir = await _datadir(fingerprint);
    if (await datadir.exists()) await datadir.delete(recursive: true);
    await previous.rename(datadir.path);
  }

  Future<void> _deletePrevious(String fingerprint) async {
    final discarded = await _discardedBase();
    if (await discarded.exists()) await discarded.delete(recursive: true);
    final previous = await _previousDatadir(fingerprint);
    if (!await previous.exists()) return;
    await discarded.create(recursive: true);
    await previous.rename('${discarded.path}/${_key(fingerprint)}');
    await discarded.delete(recursive: true);
  }

  @override
  Future<void> open(String fingerprint, Uint8List mnemonic) {
    return _lock(fingerprint).synchronized(() async {
      if (isOpen(fingerprint)) return;
      await _restorePrevious(fingerprint);
      await _open(fingerprint, mnemonic, create: false, runRecovery: false);
      await _retryRecovery(fingerprint, mnemonic);
    });
  }

  /// bark는 지갑을 만들 때만 복구함. 서버 없이 복원해 복구를 못 했고 아직 쓴 적 없으면, 서버에 닿을 때 다시 만들어 복구
  Future<void> _retryRecovery(String fingerprint, Uint8List mnemonic) async {
    if (!await File(_recoveryPendingPath(await _datadir(fingerprint))).exists()) return;
    final wallet = _openWallets[_key(fingerprint)]!;
    if (wallet.recoveryStatus() is bark.InProgressRecoveryStatus) return;
    if ((await wallet.vtxos()).isNotEmpty || (await wallet.history()).isNotEmpty) return;
    if (!await _probeServer()) return;
    Logger.log('ArkWalletService: retrying seed recovery of $fingerprint');
    await _deleteLocked(fingerprint);
    try {
      await _createRestored(fingerprint, mnemonic, runRecovery: true);
    } catch (error) {
      Logger.error('ArkWalletService: seed recovery retry failed: $error');
      await _deleteLocked(fingerprint);
      await _createRestored(fingerprint, mnemonic, runRecovery: false);
    }
  }

  @override
  Future<bool> isRecoveryPending(String fingerprint) async =>
      File(_recoveryPendingPath(await _datadir(fingerprint))).exists();

  @override
  Future<ArkBalance> balance(String fingerprint) => withWallet(fingerprint, readArkBalance);

  @override
  Future<void> sync(String fingerprint) => withWallet(fingerprint, (wallet) async {
    try {
      await _limited(wallet.maintenance());
    } finally {
      await wallet.syncExits();
      await _closeClaimedExits(wallet);
      await _clearFinishedRecovery(fingerprint, wallet);
    }
  });

  @override
  Future<void> scanExitFeeWallet(String fingerprint) => withWallet(fingerprint, (_) => _scanExitFeeWallet(fingerprint));

  /// bark 동기화는 이 기기가 만든 주소만 보므로, 복원 전 주소에 남은 출금 수수료를 한 번 전체 검색해 찾음
  Future<void> _scanExitFeeWallet(String fingerprint) async {
    final scanned = File(_feeWalletScannedPath(await _datadir(fingerprint)));
    if (await scanned.exists()) return;
    await _limited(_exitFeeWallet(fingerprint).initialScan(birthdayHeight: null));
    await scanned.create();
  }

  /// 백그라운드 작업용. 서버가 갱신한 VTXO를 받아 오고 다음 갱신을 예약하는 가벼운 동기화
  Future<void> syncInBackground(String fingerprint) => withServer(fingerprint, (wallet) => wallet.sync_());

  @override
  Future<void> close(String fingerprint) => _lock(fingerprint).synchronized(() => _closeLocked(fingerprint));

  /// bark 0.9.0부터 복구가 지갑을 연 뒤에도 이어짐. 끝나면 복구 대기 표시를 지움
  Future<void> _clearFinishedRecovery(String fingerprint, bark.Wallet wallet) async {
    if (wallet.recoveryStatus() is! bark.CompletedRecoveryStatus) return;
    final pending = File(_recoveryPendingPath(await _datadir(fingerprint)));
    if (await pending.exists()) await pending.delete();
  }

  /// 모두 받은 출금의 bark 거래 내역 완료 처리
  Future<void> _closeClaimedExits(bark.Wallet wallet) async {
    final exits = await wallet.getExitVtxos();
    if (exits.isEmpty || !exits.every((exit) => exit.state is bark.ClaimedExitState)) return;
    await wallet.progressExits(feeRateSatPerVb: 1);
  }

  @override
  Future<List<ArkVtxo>> vtxos(String fingerprint) => withWallet(fingerprint, readArkVtxos);

  @override
  Future<int?> tipHeight() async {
    final response = await http
        .get(Uri.parse('${ArkServerConfig.esploraUrl.replaceFirst(RegExp(r'/+$'), '')}/blocks/tip/height'))
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return null;
    return int.tryParse(response.body.trim());
  }

  @override
  Future<Set<String>> renewingVtxoIds(String fingerprint) =>
      withWallet(fingerprint, (wallet) async => (await wallet.pendingRoundInputVtxos()).map((vtxo) => vtxo.id).toSet());

  @override
  Future<ArkBoardTerms> boardTerms(String fingerprint) => withServer(fingerprint, (wallet) async {
    final info = await wallet.arkInfo();
    if (info == null) throw StateError('The Ark server is not reachable');
    return ArkBoardTerms(
      minAmountSats: info.minBoardAmountSats,
      maxAmountSats: info.maxVtxoAmountSats,
      requiredConfirmations: info.requiredBoardConfirmations,
      vtxoLifetimeBlocks: info.vtxoLifetime,
    );
  });

  @override
  Future<ArkBoardFunding> boardFunding(String fingerprint) => withServer(fingerprint, (wallet) async {
    final info = await wallet.boardFundingAddress(expiryHeight: null);
    return ArkBoardFunding(
      address: info.address,
      expiryHeight: info.expiryHeight,
      userPubkey: info.userPubkey,
      barkInfo: info,
    );
  });

  @override
  Future<int> estimateBoardFee(String fingerprint, int amountSats) =>
      withServer(fingerprint, (wallet) async => (await wallet.estimateBoardFee(amountSats: amountSats)).feeSats);

  @override
  Future<void> board(String fingerprint, {required String unsignedPsbtBase64, required ArkBoardFunding funding}) =>
      withServer(fingerprint, (wallet) => wallet.boardPsbt(psbtBase64: unsignedPsbtBase64, funding: funding.barkInfo!));

  @override
  Future<String> broadcastTx(String fingerprint, String txHex) =>
      withWallet(fingerprint, (wallet) => wallet.broadcastTx(txHex: txHex));

  @override
  Future<int> estimateExportFee(String fingerprint, String address, {int? amountSats}) =>
      withServer(fingerprint, (wallet) async {
        final estimate =
            amountSats == null
                ? await wallet.estimateOffboardAllFee(address: address)
                : await wallet.estimateSendOnchainFee(address: address, amountSats: amountSats);
        return estimate.feeSats;
      });

  @override
  Future<String> export(String fingerprint, String address, {int? amountSats}) => withServer(
    fingerprint,
    (wallet) async =>
        amountSats == null
            ? (await wallet.offboardAll(bitcoinAddress: address)).txid
            : (await wallet.sendOnchain(address: address, amountSats: amountSats)).txid,
  );

  bark.OnchainWallet _exitFeeWallet(String fingerprint) =>
      _exitFeeWallets[_key(fingerprint)] ?? (throw StateError('No exit fee wallet for $fingerprint'));

  /// 견적은 현재 권장값이 필요하고, 이미 시작한 출금은 조회가 실패해도 저장값으로 이어 간다.
  /// 반환액을 지킬 수 있는 [maxReturnFeeRate]를 넘을 때만 같은 견적의 경제 수수료율을 확인한다.
  Future<int> _exitFeeRate({int? fallback, int? maxReturnFeeRate}) async {
    try {
      final fees = await _readFees();
      final halfHour = fees?.halfHourFee ?? (throw StateError('No recommended exit fee rate'));
      final minimum = max(1.0, fees?.minimumFee ?? 1.0);
      final regularRate = max(halfHour, minimum).ceil();
      final economy = fees?.economyFee;
      if (maxReturnFeeRate != null && regularRate > maxReturnFeeRate && economy != null) {
        final economyRate = max(economy, minimum);
        if (economyRate <= maxReturnFeeRate) return economyRate.ceil();
      }
      return regularRate;
    } catch (error) {
      if (fallback == null) rethrow;
      Logger.error('ArkWalletService: using stored exit fee rate: $error');
      return fallback;
    }
  }

  @override
  Future<ArkExitQuote> estimateExit(String fingerprint) => withWallet(fingerprint, (wallet) async {
    final feeWallet = _exitFeeWallet(fingerprint);
    final tip = await feeWallet.tipHeight();
    final all = await wallet.vtxos();
    final locked = [
      for (final vtxo in all)
        if (vtxo.state is bark.LockedVtxoState) vtxo.id,
    ];
    final expired = [
      for (final vtxo in all)
        if (vtxo.state is! bark.LockedVtxoState && vtxo.expiryHeight <= tip) vtxo.id,
    ];
    final vtxos = [
      for (final vtxo in all)
        if (vtxo.state is! bark.LockedVtxoState && vtxo.expiryHeight > tip) vtxo,
    ];
    final feeRate = await _exitFeeRate();
    // 더스트 한도보다 작은 VTXO처럼 체인에 올릴 수 없는 것은 하나씩 걸러 냄
    final exitable = <bark.Vtxo>[];
    final aloneFees = <String, int>{};
    for (final vtxo in vtxos) {
      try {
        final alone = await wallet.estimateEmergencyExitFee(
          vtxoIds: [vtxo.id],
          feeRateSatPerVb: feeRate,
          destination: null,
          feeMargin: null,
        );
        exitable.add(vtxo);
        aloneFees[vtxo.id] = alone.totalFeeSats;
      } catch (error) {
        Logger.error('ArkWalletService: VTXO ${vtxo.id} cannot exit on its own: $error');
      }
    }
    final vtxosBeforeExclusion = [...vtxos];
    final leftOut = vtxos.where((vtxo) => !exitable.contains(vtxo)).fold(0, (sum, vtxo) => sum + vtxo.amountSats);
    final economic = await dropUneconomicVtxos(
      amounts: {for (final vtxo in exitable) vtxo.id: vtxo.amountSats},
      aloneFees: aloneFees,
      totalFee:
          (ids) async =>
              (await wallet.estimateEmergencyExitFee(
                vtxoIds: ids,
                feeRateSatPerVb: feeRate,
                destination: null,
                feeMargin: null,
              )).totalFeeSats,
    );
    final uneconomic = exitable
        .where((vtxo) => economic.dropped.contains(vtxo.id))
        .fold(0, (sum, vtxo) => sum + vtxo.amountSats);
    vtxos
      ..clear()
      ..addAll(exitable.where((vtxo) => economic.kept.contains(vtxo.id)));
    final ids = [for (final vtxo in vtxos) vtxo.id];
    final estimate =
        ids.isEmpty
            ? null
            : await wallet.estimateEmergencyExitFee(
              vtxoIds: ids,
              feeRateSatPerVb: feeRate,
              destination: null,
              feeMargin: null,
            );
    return ArkExitQuote(
      vtxoIds: ids,
      amountSats: vtxos.fold(0, (sum, vtxo) => sum + vtxo.amountSats),
      feeSats: estimate?.totalFeeSats ?? 0,
      txCount: estimate?.txsToBroadcast ?? 0,
      feeRateSatPerVb: feeRate,
      firstExpiryHeight: vtxos.isEmpty ? null : vtxos.map((vtxo) => vtxo.expiryHeight).reduce(min),
      broadcastFeeSats: estimate?.exitBroadcastFeeSats ?? 0,
      claimFeeSats: estimate?.claimFeeSats ?? 0,
      exitDelta: (await wallet.arkInfo())?.vtxoExitDelta,
      leftOutSats: leftOut,
      uneconomicSats: uneconomic,
      excluded: {
        for (final vtxo in vtxosBeforeExclusion)
          if (!exitable.contains(vtxo)) vtxo.id: ArkExitExclusion.tooSmall,
        for (final id in economic.dropped) id: ArkExitExclusion.uneconomic,
        for (final id in locked) id: ArkExitExclusion.locked,
        for (final id in expired) id: ArkExitExclusion.expired,
      },
    );
  });

  @override
  Future<String> exitFeeAddress(String fingerprint) =>
      withWallet(fingerprint, (_) => _exitFeeWallet(fingerprint).newAddress());

  @override
  Future<bool> hasUnconfirmedExitFeeTransactions(String fingerprint, {required bool syncFirst}) => withWallet(
    fingerprint,
    (_) => feeWalletHasUnconfirmedTransactions(_exitFeeWallet(fingerprint), syncFirst: syncFirst),
  );

  @override
  Future<int> exitFeeBalanceSats(String fingerprint) =>
      withWallet(fingerprint, (_) async => (await _exitFeeWallet(fingerprint).balance()).totalSats);

  @override
  ArkExitSteps exitSteps(String fingerprint) => _BarkExitSteps(this, fingerprint);

  @override
  Future<int?> vtxoLifetime(String fingerprint) =>
      withServer(fingerprint, (wallet) async => (await wallet.arkInfo())?.vtxoLifetime);

  @override
  Future<List<ArkMovement>> history(String fingerprint) => withWallet(fingerprint, (wallet) async {
    final history = (await wallet.history()).map(ArkMovement.fromBark).toList();
    return [
      for (final movement in history)
        movement.kind == ArkMovementKind.exit ? await _withClaim(wallet, movement) : movement,
    ];
  });

  /// bark는 복원할 때 끝난 출금도 복원 시각으로 새로 기록함. 받기 거래의 블록 시각으로 바로잡고 받기 거래를 붙임
  Future<ArkMovement> _withClaim(bark.Wallet wallet, ArkMovement movement) async {
    for (final id in movement.inputVtxoIds) {
      final state = (await wallet.getExitStatus(vtxoId: id, includeHistory: false, includeTransactions: false))?.state;
      if (state is bark.ClaimedExitState) return movement.withClaim(state.txid, await _blockTime(state.block.hash));
    }
    return movement;
  }

  final _blockTimes = <String, DateTime>{};

  Future<DateTime?> _blockTime(String hash) async {
    final known = _blockTimes[hash];
    if (known != null) return known;
    try {
      final esplora = ArkServerConfig.esploraUrl.replaceFirst(RegExp(r'/+$'), '');
      final response = await http.get(Uri.parse('$esplora/block/$hash')).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final seconds = (jsonDecode(response.body) as Map<String, dynamic>)['timestamp'] as int;
      return _blockTimes[hash] = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    } catch (error) {
      Logger.error('ArkWalletService: could not read block time: $error');
      return null;
    }
  }

  @override
  Future<String> newArkAddress(String fingerprint) => withServer(fingerprint, (wallet) => wallet.newAddress());

  @override
  Future<ArkLightningInvoice> createLightningInvoice(String fingerprint, int amountSats, {String? description}) =>
      withServer(fingerprint, (wallet) async {
        final fee = await wallet.estimateLightningReceiveFee(amountSats: amountSats);
        final invoice = await wallet.bolt11Invoice(
          amountSats: amountSats,
          description: description,
          token: null,
          expirySecs: null,
        );
        return ArkLightningInvoice(
          invoice: invoice.invoice,
          paymentHash: invoice.paymentHash,
          amountSats: invoice.amountSats,
          feeSats: fee.feeSats,
        );
      });

  @override
  Future<bool> isLightningReceiveSettled(String fingerprint, String paymentHash) => withWallet(
    fingerprint,
    (wallet) async => (await wallet.lightningReceiveState(paymentHash: paymentHash)).settledAt != null,
  );

  @override
  Future<int> estimateSendFee(String fingerprint, ArkPaymentRail rail, int amountSats) =>
      withServer(fingerprint, (wallet) async {
        final estimate = switch (rail) {
          ArkPaymentRail.ark => await wallet.estimateArkoorPaymentFee(amountSats: amountSats),
          ArkPaymentRail.lightningInvoice ||
          ArkPaymentRail.lightningAddress => await wallet.estimateLightningSendFee(amountSats: amountSats),
          ArkPaymentRail.onchain => throw UnsupportedError('on-chain sends come in step 4'),
        };
        return estimate.feeSats;
      });

  @override
  Future<int?> send(
    String fingerprint,
    ArkPaymentRail rail,
    String destination,
    int amountSats, {
    bool invoiceHasAmount = false,
  }) => withServer(
    fingerprint,
    (wallet) => sendArkPayment(wallet, rail, destination, amountSats, invoiceHasAmount: invoiceHasAmount),
  );

  @override
  Future<List<String>> listFingerprints() async =>
      {
        for (final base in [await _base(), await _previousBase()])
          if (await base.exists())
            await for (final entity in base.list())
              if (entity is Directory) entity.uri.pathSegments.where((segment) => segment.isNotEmpty).last,
      }.toList();

  Future<void> delete(String fingerprint) => _lock(fingerprint).synchronized(() async {
    await _deleteLocked(fingerprint);
    await _deletePrevious(fingerprint);
  });

  @override
  Future<void> wipeAll() async {
    for (final fingerprint in _openWallets.keys.toList()) {
      await _lock(fingerprint).synchronized(() async {
        final wallet = _openWallets.remove(fingerprint);
        if (wallet != null) await _close(wallet);
        _exitFeeWallets.remove(fingerprint)?.dispose();
      });
    }
    for (final base in [await _base(), await _previousBase(), await _discardedBase()]) {
      if (await base.exists()) await base.delete(recursive: true);
    }
  }

  /// 연결만 받고 멈춘 서버도 걸러 냄
  @override
  Future<bool> canReachServer() => _probeServer();

  static Future<bool> _probeServer() async {
    final uri = Uri.tryParse(ArkServerConfig.serverUrl);
    if (uri == null || uri.host.isEmpty) return true;
    Socket? socket;
    try {
      const limit = Duration(seconds: 5);
      socket =
          uri.scheme == 'https'
              ? await SecureSocket.connect(uri.host, uri.port, timeout: limit)
              : await Socket.connect(uri.host, uri.port, timeout: limit);
      socket.write('HEAD / HTTP/1.1\r\nHost: ${uri.host}\r\nConnection: close\r\n\r\n');
      await socket.first.timeout(limit);
      return true;
    } catch (error) {
      Logger.error('ArkWalletService: Ark server unreachable: $error');
      return false;
    } finally {
      socket?.destroy();
    }
  }

  /// 백그라운드 동기화가 datadir을 잡고 있으면 끝날 때까지 기다림
  static const _datadirBusyWait = Duration(seconds: 2);
  static const _datadirBusyTries = 30;

  Future<void> _open(String fingerprint, Uint8List mnemonic, {required bool create, required bool runRecovery}) async {
    for (var attempt = 1; ; attempt++) {
      try {
        return await _openOnce(fingerprint, mnemonic, create: create, runRecovery: runRecovery);
      } catch (error) {
        if (attempt >= _datadirBusyTries || !error.toString().contains('already using datadir')) rethrow;
        await Future<void>.delayed(_datadirBusyWait);
      }
    }
  }

  static Future<String?> _userAgent() async {
    try {
      final version = (await PackageInfo.fromPlatform()).version;
      return version.isEmpty ? null : 'coconut-wallet/$version';
    } catch (_) {
      return null;
    }
  }

  Future<void> _openOnce(
    String fingerprint,
    Uint8List mnemonic, {
    required bool create,
    required bool runRecovery,
  }) async {
    final datadir = await _datadir(fingerprint);
    await datadir.create(recursive: true);
    final config = bark.Config(
      serverAddress: ArkServerConfig.serverUrl,
      esploraAddress: ArkServerConfig.esploraUrl,
      daemonManualSync: true,
      autoRefreshStrategy: bark.AutoRefreshStrategy.delegated,
      userAgent: await _userAgent(),
    );
    final exitFeeWallet = await bark.OnchainWallet.default_(
      network: _network(),
      mnemonic: deriveExitFeeMnemonic(mnemonic),
      config: config,
      datadir: datadir.path,
    );
    final bark.Wallet wallet;
    try {
      wallet = await bark.Wallet.open(
        network: _network(),
        mnemonicOrSeed: utf8.decode(mnemonic),
        config: config,
        args: bark.WalletOpenArgs(
          datadir: datadir.path,
          onchain: exitFeeWallet,
          createIfNotExists: create,
          createWithoutServer: create,
          skipRecovery: !runRecovery,
        ),
      );
    } catch (_) {
      exitFeeWallet.dispose();
      rethrow;
    }
    _openWallets[_key(fingerprint)] = wallet;
    _exitFeeWallets[_key(fingerprint)] = exitFeeWallet;
    Logger.log('ArkWalletService: ${create ? 'created' : 'opened'} Ark wallet $fingerprint');
  }

  Future<void> _closeLocked(String fingerprint) async {
    final wallet = _openWallets.remove(_key(fingerprint));
    if (wallet != null) await _close(wallet);
    _exitFeeWallets.remove(_key(fingerprint))?.dispose();
  }

  Future<void> _deleteLocked(String fingerprint) async {
    await _closeLocked(fingerprint);
    final datadir = await _datadir(fingerprint);
    if (await datadir.exists()) await datadir.delete(recursive: true);
  }

  Future<void> _close(bark.Wallet wallet) async {
    try {
      await wallet.stopDaemonWait();
    } catch (error) {
      Logger.error('ArkWalletService: failed to stop daemon: $error');
    }
    wallet.dispose();
  }

  bark.Network _network() {
    final network = NetworkType.currentNetworkType;
    if (network == NetworkType.mainnet) return bark.Network.bitcoin;
    if (network == NetworkType.testnet) return bark.Network.testnet;
    return bark.Network.regtest;
  }

  String _recoveryPendingPath(Directory datadir) => '${datadir.path}/coconut_recovery_pending';

  String _feeWalletScannedPath(Directory datadir) => '${datadir.path}/coconut_fee_wallet_scanned';

  String _key(String fingerprint) => fingerprint.toLowerCase();

  HotWalletLifecycleLock _lock(String fingerprint) => _locks.putIfAbsent(_key(fingerprint), HotWalletLifecycleLock.new);

  Future<Directory> _base() async => _baseDir ??= Directory('${(await getApplicationSupportDirectory()).path}/bark');

  Future<Directory> _datadir(String fingerprint) async => Directory('${(await _base()).path}/${_key(fingerprint)}');

  /// 다시 복원하는 동안 예전 데이터를 두는 곳
  Future<Directory> _previousBase() async => Directory('${(await _base()).path}_previous');

  /// 지우다 앱이 꺼져도 예전 데이터로 되돌리지 않게, 이름을 먼저 바꿔 두는 곳
  Future<Directory> _discardedBase() async => Directory('${(await _base()).path}_discarded');

  Future<Directory> _previousDatadir(String fingerprint) async =>
      Directory('${(await _previousBase()).path}/${_key(fingerprint)}');
}

/// bark는 다시 열 때 진행 중인 출금만 메모리에 올리므로, 빠진 VTXO는 저장된 최종 상태를 조회한다.
Future<ArkExitProgress> readArkExitProgress(
  bark.WalletInterface wallet,
  List<String> vtxoIds, {
  required int feeRate,
  required int confirmedSats,
  required int pendingSats,
}) async {
  final live = {for (final exit in await wallet.getExitVtxos()) exit.vtxoId: exit.state};
  final states = [
    for (final id in vtxoIds)
      live[id] ?? (await wallet.getExitStatus(vtxoId: id, includeHistory: false, includeTransactions: false))?.state,
  ];
  final txs =
      {
        for (final state in states)
          if (state case final bark.ProcessingExitState processing)
            for (final tx in processing.transactions) tx.txid: tx,
      }.values;
  bool isLost(bark.ExitState? state) =>
      state is bark.VtxoSweptExitState || state is bark.VtxoAlreadySpentExitState || state is bark.CanceledExitState;
  final lost = [
    for (final (index, id) in vtxoIds.indexed)
      if (isLost(states[index])) id,
  ];
  final allLost = vtxoIds.isNotEmpty && lost.length == vtxoIds.length;
  final alive = [
    for (final state in states)
      if (!isLost(state)) state,
  ];
  return ArkExitProgress(
    spent: allLost && !states.any((state) => state is bark.VtxoSweptExitState),
    swept: allLost && states.any((state) => state is bark.VtxoSweptExitState),
    lostVtxoIds: allLost ? const [] : lost,
    spentVtxoIds: [
      for (final (index, id) in vtxoIds.indexed)
        if (!allLost && (states[index] is bark.VtxoAlreadySpentExitState || states[index] is bark.CanceledExitState))
          id,
    ],
    onChain:
        alive.isNotEmpty &&
        alive.every(
          (state) =>
              state is bark.AwaitingDeltaExitState ||
              state is bark.ClaimableExitState ||
              state is bark.ClaimInProgressExitState ||
              state is bark.ClaimedExitState,
        ),
    allClaimable: alive.isNotEmpty && alive.every((state) => state is bark.ClaimableExitState),
    claimableHeight: await wallet.allExitsClaimableAtHeight(),
    txDone: txs.where((tx) => tx.status is bark.ConfirmedExitTxStatus).length,
    txTotal: txs.length,
    feeShortSats: exitFeeShortSats(
      awaitingFee: txs.where((tx) => tx.status is bark.AwaitingCpfpBroadcastExitTxStatus).length,
      remaining: txs.where((tx) => tx.status is! bark.ConfirmedExitTxStatus).length,
      feeRateSatPerVb: feeRate,
      confirmedSats: confirmedSats,
      pendingSats: pendingSats,
    ),
  );
}

/// 서버 정보를 읽지 못하면 횟수 한도는 확인하지 않음
Future<List<ArkVtxo>> readArkVtxos(bark.WalletInterface wallet) async {
  final vtxos = await wallet.vtxos();
  int? maxExitDepth;
  try {
    maxExitDepth = (await wallet.arkInfo())?.maxVtxoExitDepth;
  } catch (error) {
    Logger.error('readArkVtxos: could not read the server info (${error.runtimeType})');
  }
  return [for (final vtxo in vtxos) ArkVtxo.fromBark(vtxo, maxExitDepth: maxExitDepth)];
}

/// 갱신이 필요한 금액이 있을 때만 VTXO를 읽어 라이트닝으로 보낼 수 있는 몫을 셈
Future<ArkBalance> readArkBalance(bark.WalletInterface wallet) async {
  final balance = await wallet.balance();
  if (balance.needsRefreshSats == 0) return ArkBalance.fromBark(balance);
  try {
    return ArkBalance.fromBark(
      balance,
      vtxos: await wallet.vtxos(),
      maxExitDepth: (await wallet.arkInfo())?.maxVtxoExitDepth,
    );
  } catch (error) {
    Logger.error('readArkBalance: could not read the expired VTXOs (${error.runtimeType})');
    return ArkBalance.fromBark(balance);
  }
}

/// 전파가 거절돼도 bark는 서명한 반환 거래를 보관한다. 동기화가 실패해도 로컬 기록을 확인한다.
Future<bool> feeWalletHasUnconfirmedTransactions(
  bark.OnchainWalletInterface feeWallet, {
  required bool syncFirst,
}) async {
  if (syncFirst) {
    try {
      await feeWallet.sync_();
    } catch (error) {
      Logger.error('ArkWalletService: exit fee wallet sync failed before deletion: $error');
    }
  }
  return _hasUnconfirmedFeeTransactions(await feeWallet.transactions());
}

bool _hasUnconfirmedFeeTransactions(List<bark.WalletTransaction> transactions) =>
    transactions.any((tx) => tx.confirmation == null);

/// bark로 출금 단계를 넘김
class _BarkExitSteps implements ArkExitSteps {
  _BarkExitSteps(this._service, this._fingerprint);

  final ArkWalletService _service;
  final String _fingerprint;

  Future<T> _withFeeWallet<T>(Future<T> Function(bark.Wallet wallet, bark.OnchainWallet feeWallet) action) =>
      _service.withWallet(_fingerprint, (wallet) => action(wallet, _service._exitFeeWallet(_fingerprint)));

  @override
  Future<int> exitFeeConfirmedSats() => _withFeeWallet((_, feeWallet) async {
    await feeWallet.sync_();
    return (await feeWallet.balance()).confirmedSats;
  });

  @override
  Future<bool> fundingSeen(String txid) => _withFeeWallet((_, feeWallet) async {
    await feeWallet.sync_();
    return (await feeWallet.transactions()).any((tx) => tx.txid == txid);
  });

  @override
  Future<void> broadcastFunding(String txHex) => _withFeeWallet((wallet, _) => wallet.broadcastTx(txHex: txHex));

  @override
  Future<void> startExit(List<String> vtxoIds) =>
      _withFeeWallet((wallet, _) => wallet.startExitForVtxos(vtxoIds: vtxoIds));

  @override
  Future<ArkExitProgress> progressExit(List<String> vtxoIds, int feeRateSatPerVb) =>
      _withFeeWallet((wallet, feeWallet) async {
        await feeWallet.sync_();
        await wallet.syncExits();
        final feeRate = max(feeRateSatPerVb, await _service._exitFeeRate(fallback: feeRateSatPerVb));
        for (final status in await wallet.progressExits(feeRateSatPerVb: feeRate)) {
          if (status.error != null) Logger.error('ArkWalletService: exit of ${status.vtxoId}: ${status.error}');
        }
        await feeWallet.sync_();
        final feeBalance = await feeWallet.balance();
        return readArkExitProgress(
          wallet,
          vtxoIds,
          feeRate: feeRate,
          confirmedSats: feeBalance.confirmedSats,
          pendingSats: feeBalance.pendingSats,
        );
      });

  @override
  Future<bool?> exitSwept(List<String> vtxoIds) async {
    try {
      final remaining = await _service.withWallet(
        _fingerprint,
        (wallet) => wallet.remainingExitTransactions(vtxoIds: vtxoIds),
      );
      final ours = {for (final tx in remaining.transactions) tx.txid};
      final esplora = ArkServerConfig.esploraUrl.replaceFirst(RegExp(r'/+$'), '');
      for (final tx in remaining.transactions) {
        for (final input in Transaction.parse(tx.txHex).inputs) {
          if (ours.contains(input.transactionHash)) continue;
          final response = await http
              .get(Uri.parse('$esplora/tx/${input.transactionHash}/outspend/${input.index}'))
              .timeout(const Duration(seconds: 10));
          if (response.statusCode != 200) return null;
          final outspend = jsonDecode(response.body) as Map<String, dynamic>;
          if (outspend['spent'] == true && !ours.contains(outspend['txid'])) return true;
        }
      }
      return false;
    } catch (error) {
      Logger.error('ArkWalletService: sweep check failed: $error');
      return null;
    }
  }

  @override
  Future<({String txid, int feeSats})> claimExit(String address, int feeRateSatPerVb) =>
      _withFeeWallet((wallet, _) async {
        final claim = await wallet.drainExits(
          vtxoIds: const [],
          drainAll: true,
          address: address,
          feeRateSatPerVb: max(feeRateSatPerVb, await _service._exitFeeRate(fallback: feeRateSatPerVb)),
        );
        final signed = await wallet.signExitClaimInputs(psbtBase64: claim.psbtBase64);
        final txid = await wallet.broadcastTx(txHex: bark.extractTxFromPsbt(psbtBase64: signed));
        return (txid: txid, feeSats: claim.feeSats);
      });

  @override
  Future<bool> exitClaimed(List<String> vtxoIds) => _withFeeWallet((wallet, _) async {
    await wallet.syncExits();
    final live = {for (final exit in await wallet.getExitVtxos()) exit.vtxoId: exit.state};
    for (final id in vtxoIds) {
      final state =
          live[id] ??
          (await wallet.getExitStatus(vtxoId: id, includeHistory: false, includeTransactions: false))?.state;
      if (state is bark.ClaimableExitState || state is bark.ClaimInProgressExitState) return false;
    }
    return true;
  });

  /// 반환 전파가 거절돼도 bark가 txid를 주므로 다음 동기화에서 확정과 입력의 재등장을 확인한다.
  @override
  Future<ArkExitSession> returnExitFee(ArkExitSession session) => _withFeeWallet((_, feeWallet) async {
    await feeWallet.sync_();
    final transactions = await feeWallet.transactions();
    if (_hasUnconfirmedFeeTransactions(transactions)) return session;
    final confirmed = [
      for (final utxo in await feeWallet.utxos())
        if (utxo is bark.LocalOnchainUtxo && utxo.confirmationHeight != null) utxo,
    ];
    final total = confirmed.fold<int>(0, (sum, utxo) => sum + utxo.amountSats);
    // 입력 하나 약 68vB, 출력과 기본 약 54vB로 넉넉히 잡음
    final vbytes = 68 * confirmed.length + 54;
    final minimumReturn = arkDustLimit(session.feeReturnAddress ?? session.destination);
    if (total - vbytes < minimumReturn) {
      final attempts = session.feeReturnAttempts;
      int? received;
      String? returnTxid;
      for (final tx in transactions) {
        final amount = attempts[tx.txid];
        if (amount != null) {
          received = (received ?? 0) + amount;
          returnTxid = tx.txid;
        }
      }
      if (attempts.isNotEmpty && received == null) return session;
      return session.copyWith(
        feeReturned: true,
        returnedSats: received ?? session.returnedSats ?? 0,
        feeReturnAttempts: const {},
        feeReturnTxid: returnTxid,
        feeLeftSats: received == null && session.returnedSats == null ? total : session.feeLeftSats,
      );
    }
    final feeRate = await _service._exitFeeRate(
      fallback: session.feeRateSatPerVb,
      maxReturnFeeRate: (total - minimumReturn) ~/ vbytes,
    );
    final amount = total - feeRate * vbytes;
    if (amount < minimumReturn) {
      return session.returnedSats == null && session.feeReturnDelayed && session.feeLeftSats == total
          ? session
          : session.copyWith(returnedSats: null, feeReturnDelayed: true, feeLeftSats: total);
    }
    final address = session.feeReturnAddress ?? session.destination;
    final txid = await feeWallet.send(address: address, amountSats: amount, feeRateSatPerVb: feeRate);
    try {
      await ArkExitFeeReturnTxids().add(txid);
    } catch (error) {
      Logger.error('ArkWalletService: could not mark fee return in transaction history: $error');
    }
    return session.copyWith(
      returnedSats: amount,
      feeReturnAttempts: {...session.feeReturnAttempts, txid: amount},
      feeReturnTxid: txid,
      feeReturnDelayed: false,
      feeLeftSats: total,
    );
  });
}
