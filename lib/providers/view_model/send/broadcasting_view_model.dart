import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/constants/consensus_constants.dart';
import 'package:coconut_wallet/constants/network_constants.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/error/app_error.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/utxo/utxo_tag.dart';
import 'package:coconut_wallet/model/wallet/taproot_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/transaction_draft.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/screens/wallet_detail/transaction_fee_bumping_screen.dart';
import 'package:coconut_wallet/repository/realm/payjoin_session_repository.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_psbt.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_send_attempt.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_sender.dart'
    show PayjoinCheckedProposal, payjoinSenderDustLimit, payjoinSenderFeeContribution;
import 'package:coconut_wallet/services/payjoin/payjoin_signer.dart';
import 'package:coconut_wallet/services/security/hot_wallet_signing_service.dart';
import 'package:coconut_wallet/utils/balance_format_util.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:coconut_wallet/utils/transaction_intent_validator.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

class InvalidTransactionException implements Exception {
  final String message;
  InvalidTransactionException([this.message = 'Invalid transaction']);

  @override
  String toString() => 'InvalidSignedTransactionException: $message';
}

enum PayjoinFallbackReason { skipped, receiverSentOriginal }

enum PayjoinAttemptResult { joined, sendOriginal, closed }

/// The sender left the second signature without sending anything.
class PayjoinSenderLeft implements Exception {
  const PayjoinSenderLeft();
}

enum BroadcastUnavailableReason { offline, priorResultUnknown, transactionConfirmed }

class BroadcastingViewModel extends ChangeNotifier {
  /// 전송 실패 사유를 사용자 안내 문구로 변환 (모르는 사유는 원문 그대로)
  static String broadcastFailureMessage(Object error) {
    final reason = error.toString();
    if (reason.contains('min relay fee not met')) return t.alert.error_send.insufficient_fee;
    if (reason.contains('missingorspent') || reason.contains('txn-mempool-conflict')) {
      return t.alert.error_send.used_utxo_included;
    }
    if (reason.contains('premature-spend-of-coinbase')) {
      final depth = RegExp(r'spend coinbase at depth (\d+)').firstMatch(reason)?.group(1);
      final remaining = depth == null ? 0 : kCoinbaseMaturity - int.parse(depth);
      return remaining > 0
          ? t.alert.error_send.immature_coinbase_remaining(count: remaining)
          : t.alert.error_send.immature_coinbase;
    }
    return reason;
  }

  late final SendInfoProvider _sendInfoProvider;
  late final WalletProvider _walletProvider;
  late final UtxoTagProvider _tagProvider;
  late final NodeProvider _nodeProvider;
  late final TransactionProvider _txProvider;
  late final TransactionDraftRepository _txDraftRepository;
  late final UtxoRepository _utxoRepository;
  late final int? _signedDraftId;
  WalletBase? _walletBase;
  int? _walletId;
  late bool? _isNetworkOn;
  bool _isInitDone = false;
  bool _isSendingToMyAddress = false;
  final List<String> _recipientAddresses = [];
  int? _sendingAmount;
  int? _fee;
  int? _totalAmount;
  int? _sendingAmountWhenAddressIsMyChange; // 내 지갑의 change address로 보내는 경우 잔액
  int _inputCount = 0;
  int? _inputTotalAmount;
  final List<int?> _inputAmounts = [];
  final List<int> _externalOutputAmounts = [];
  final List<int> _changeOutputAmounts = [];
  final List<BroadcastingOutputDetailItem> _outputDetailItems = [];
  final List<int> _outputIndexesToMyAddress = [];
  final List<String> _tagSourceUtxoIds = [];
  List<UtxoTag>? _inheritanceTags;
  bool _tagInheritanceFailed = false;
  bool _isBroadcastDispatched = false;
  bool _isBroadcastResultUnknown = false;
  bool _isTransactionAccepted = false;
  bool _isBroadcastFinalized = false;
  bool _isDisposed = false;
  bool _isOverlayLoading;
  Map<String, int> _warnings = const {};
  Map<String, int> _approvedWarnings = const {};
  StreamSubscription<void>? _warningUpdates;
  Completer<void>? _pendingBroadcastCancel;
  ({PayjoinSessionRepository repository, String id})? _payjoinSession;
  Transaction? _signedTx;
  int? _savedDraftId;

  BroadcastingViewModel(
    this._sendInfoProvider,
    this._walletProvider,
    this._tagProvider,
    this._isNetworkOn,
    this._nodeProvider,
    this._txProvider,
    this._txDraftRepository,
    this._utxoRepository,
    this._signedDraftId,
  ) : _isOverlayLoading = _signedDraftId != null;

  List<String> get recipientAddresses => UnmodifiableListView(_recipientAddresses);

  int? get amount => _sendingAmountWhenAddressIsMyChange ?? _sendingAmount;
  int? get fee => _fee;
  bool get isInitDone => _isInitDone;
  bool get isNetworkOn => _isNetworkOn == true;
  bool get isSendingToMyAddress => _isSendingToMyAddress;
  int? get sendingAmountWhenAddressIsMyChange => _sendingAmountWhenAddressIsMyChange;
  int? get totalAmount => _totalAmount;
  int get inputCount => _inputCount;
  int? get inputTotalAmount => _inputTotalAmount;
  List<int?> get inputAmounts => UnmodifiableListView(_inputAmounts);
  List<int> get externalOutputAmounts => UnmodifiableListView(_externalOutputAmounts);
  List<int> get changeOutputAmounts => UnmodifiableListView(_changeOutputAmounts);
  List<BroadcastingOutputDetailItem> get outputDetailItems => UnmodifiableListView(_outputDetailItems);
  AddressType? get walletAddressType => _walletBase?.addressType;
  WalletBase get _wallet => _walletBase!;
  int? get walletId => _walletId;
  SendEntryPoint? get sendEntryPoint => _sendInfoProvider.sendEntryPoint;
  FeeBumpingType? get feeBumpingType => _sendInfoProvider.feeBumpingType;

  int? get unsignedDraftId => _sendInfoProvider.unsignedDraftId;
  Transaction? get signedTx => _signedTx;
  bool get isOverlayLoading => _isOverlayLoading;
  bool get isLoadingTransaction => _isOverlayLoading && _signedTx == null;
  Map<String, int> get warnings => _warnings;
  bool get warningsAccepted => mapEquals(_approvedWarnings, _warnings);
  bool get canSend => _isInitDone && warningsAccepted && (isNetworkOn || showsDraftActions);
  bool get isFromSignedDraft => _signedDraftId != null;
  bool get isAlreadySaved => isFromSignedDraft || _savedDraftId != null;
  bool get canUseTransactionDrafts {
    final walletId = _walletId ?? _sendInfoProvider.walletId;
    return walletId != null && !_walletProvider.getWalletById(walletId).hasLocalKey;
  }

  bool get showsDraftActions => canUseTransactionDrafts && feeBumpingType == null && !isFromSignedDraft;

  bool get tagInheritanceFailed => _tagInheritanceFailed;

  /// 노드에 거래를 넘긴 뒤 (결과를 기다리는 중이거나 성공)
  bool get isBroadcastDispatched => _isBroadcastDispatched;

  /// 마지막 송금이 노드에 들어갔는지 끝내 확인하지 못함
  bool get isBroadcastResultUnknown => _isBroadcastResultUnknown;

  /// 노드가 받은 것으로 확인된 거래 (결과 확인 필요 안내 뒤 늦게 확인된 경우 포함)
  bool get isTransactionAccepted => _isTransactionAccepted;
  bool get isBroadcastFinalized => _isBroadcastFinalized;

  void setOverlayLoading(bool value) {
    if (_isDisposed || _isOverlayLoading == value) return;
    _isOverlayLoading = value;
    notifyListeners();
  }

  Map<String, int> _readWarnings() => {
    for (final row in _utxoRepository.unresolvedSends(_walletId!, _signedTx!.transactionHash)) row.key: row.value,
  };

  void _refreshWarnings() {
    if (_isDisposed) return;
    final current = _readWarnings();
    if (mapEquals(current, _warnings)) return;
    _warnings = Map.unmodifiable(current);
    _approvedWarnings = const {};
    notifyListeners();
  }

  bool _matchesCurrentWarnings(Map<String, int> snapshot) {
    if (_isDisposed) return false;
    _refreshWarnings();
    return mapEquals(snapshot, _warnings);
  }

  void setWarningConsent(bool selected, Map<String, int> rendered) {
    if (!_isInitDone || _isDisposed) return;
    final approved = selected && _matchesCurrentWarnings(rendered) ? _warnings : const <String, int>{};
    if (mapEquals(approved, _approvedWarnings)) return;
    _approvedWarnings = approved;
    notifyListeners();
  }

  void _resetWarningConsent() {
    if (_approvedWarnings.isEmpty) return;
    _approvedWarnings = const {};
    if (!_isDisposed) notifyListeners();
  }

  Future<void> onSendPressed({
    required Future<void> Function(BroadcastUnavailableReason) onUnavailable,
    required Future<List<String>?> Function(List<UtxoTag>) selectTags,
    required Future<void> Function(Future<Result<String>?> Function() send) onReady,
  }) async {
    if (!_isInitDone || _isOverlayLoading) return;
    try {
      if (!isNetworkOn) {
        final prior = _utxoRepository.priorBroadcastState(_walletId!, _signedTx!.transactionHash);
        await onUnavailable(
          prior.needsConfirmation ? BroadcastUnavailableReason.priorResultUnknown : BroadcastUnavailableReason.offline,
        );
        return;
      }
      if (feeBumpingType != null && hasTransactionConfirmed()) {
        await onUnavailable(BroadcastUnavailableReason.transactionConfirmed);
        return;
      }
      if (!_matchesCurrentWarnings(_approvedWarnings)) return;
      final candidates = prepareTagInheritance();
      final inherited = candidates.isEmpty ? <String>[] : await selectTags(candidates);
      if (_isDisposed || inherited == null) return;
      // 애니메이션이나 재연결 중 화면의 동의가 바뀌어도 이 시도는 확인한 세대만 사용한다.
      final approved = _approvedWarnings;
      if (!_matchesCurrentWarnings(approved)) return;
      await onReady(() => _broadcastWithTags(inherited, approved));
    } finally {
      _resetWarningConsent();
    }
  }

  /// 노드에 넘기기 전인 송금 취소 (이미 넘긴 거래는 되돌릴 수 없음)
  void cancelPendingBroadcast() {
    if (_isBroadcastDispatched) return;
    final cancel = _pendingBroadcastCancel ??= Completer<void>();
    if (!cancel.isCompleted) cancel.complete();
  }

  /// The receiver's BIP 21 URI when this send tries a payjoin first.
  String? get payjoinUri => _isPayjoinTurnedOff ? null : _offeredPayjoinUri;

  String? get _offeredPayjoinUri =>
      feeBumpingType == null && !isFromSignedDraft && _changeCoversPayjoinFee ? _sendInfoProvider.payjoinUri : null;

  bool get _changeCoversPayjoinFee {
    final cap = payjoinSenderFeeContribution(feeRate ?? 1);
    return _changeOutputAmounts.any((amount) => amount >= cap + payjoinSenderDustLimit);
  }

  bool _isPayjoinTurnedOff = false;

  bool get offersPayjoin => _offeredPayjoinUri != null;

  /// 받는 사람 입력 하나(P2WPKH 68 vB)만큼, 보내는 쪽이 더 낼 수 있는 수수료 상한
  int get payjoinFeeCap {
    if (payjoinUri == null) return 0;
    return payjoinSenderFeeContribution(feeRate ?? 1);
  }

  /// 사용자가 한 번 더 서명하는 지갑, 지갑을 아직 모르면 false
  bool get payjoinSignsTwice {
    final walletId = _walletId ?? _sendInfoProvider.walletId;
    if (walletId == null) return false;
    return payjoinWaitsForUserSignature(_walletProvider.getWalletById(walletId));
  }

  void setPayjoinOn(bool on) {
    _isPayjoinTurnedOff = !on;
    notifyListeners();
  }

  /// The signed, finalized Original: the transaction a payjoin replaces, and
  /// the one to send if it does not happen. Coconut Vault returns its
  /// signatures unfinalized, so they are finalized here; Coldcard returns
  /// the signed transaction, which is turned back into a PSBT.
  String? get signedOriginalPsbt {
    final signed = _sendInfoProvider.signedResult;
    if (signed == null) return null;
    if (!isPsbt(signed)) {
      return originalPsbtFromSignedTransaction(signed, unsignedPsbtBase64: _sendInfoProvider.txWaitingForSign!);
    }
    return finalizeOriginalForPayjoin(signed, unsignedPsbtBase64: _sendInfoProvider.txWaitingForSign);
  }

  String get walletName => _walletProvider.getWalletById(_walletId!).name;

  WalletImportSource get walletImportSource => _walletProvider.getWalletById(_walletId!).walletImportSource;

  PayjoinSigner? get payjoinSigner => payjoinSignerOf(_walletProvider.getWalletById(_walletId!));

  /// The receiver's proposal as Coconut Vault gets it for the second
  /// signature: the receiver's input final, ours with their key origins.
  String payjoinProposalForVault(PayjoinCheckedProposal proposal) {
    final wallet = _walletProvider.getWalletById(_walletId!).walletBase as SingleSignatureWallet;
    return addOwnDerivations(
      proposal.psbtBase64,
      wallet: wallet,
      derivationPathOf: (address) => _walletProvider.derivationPathOf(_walletId!, address),
    );
  }

  double? get feeRate => _sendInfoProvider.feeRate;

  bool _isPayjoinProposalApplied = false;
  bool get isPayjoinProposalApplied => _isPayjoinProposalApplied;

  PayjoinFallbackReason? _payjoinFallbackReason;
  PayjoinFallbackReason? get payjoinFallbackReason => _payjoinFallbackReason;

  ({Transaction tx, List<int> ownOutputIndexes, int? totalAmount, int? fee})? _original;

  /// Signs our inputs of the receiver's payjoin proposal with the hot wallet.
  /// [passphrase] is the one the user typed, for a wallet that keeps none.
  Future<String> signPayjoinProposal(PayjoinCheckedProposal proposal, {Uint8List? passphrase}) {
    final walletItem = _walletProvider.getWalletById(_walletId!);
    final metadata = walletItem.hotWalletMetadata;
    final wallet = walletItem.walletBase;
    if (metadata == null || wallet is! SingleSignatureWallet) {
      throw StateError('Only a hot single-signature wallet signs payjoin proposals');
    }
    final unsignedPsbt = addOwnDerivations(
      proposal.psbtBase64,
      wallet: wallet,
      derivationPathOf: (address) => _walletProvider.derivationPathOf(_walletId!, address),
    );
    return HotWalletSigningService().signAndFinalize(
      (
        storageKey: metadata.secureStorageKey,
        passphrase: passphrase,
        addressTypeName: wallet.addressType.name,
        accountIndex: metadata.accountIndex,
        expectedExtendedPublicKey: wallet.keyStore.extendedPublicKey.serialize(),
        unsignedPsbt: unsignedPsbt,
      ),
      allowFinalizedForeignInputs: true,
      keepDerivations: false,
    );
  }

  Future<bool> validateHotWalletPassphrase(Uint8List passphrase) {
    final walletItem = _walletProvider.getWalletById(_walletId!);
    final metadata = walletItem.hotWalletMetadata;
    final wallet = walletItem.walletBase;
    if (metadata == null || wallet is! SingleSignatureWallet) return Future.value(false);
    return HotWalletSigningService().validatePassphrase(
      storageKey: metadata.secureStorageKey,
      passphrase: passphrase,
      addressTypeName: wallet.addressType.name,
      accountIndex: metadata.accountIndex,
      expectedExtendedPublicKey: wallet.keyStore.extendedPublicKey.serialize(),
    );
  }

  /// Makes the signed payjoin proposal the transaction this screen sends.
  ///
  /// The receiver's input changes the totals: we now pay the transfer, our
  /// part of the original fee and the fee contribution payjoin allowed the
  /// receiver to take from our change.
  void applyPayjoinProposal(String signedProposalPsbt, PayjoinCheckedProposal checked) {
    final original = Psbt.parse(_sendInfoProvider.txWaitingForSign!);
    final proposal = Psbt.parse(
      signedProposalPsbt,
    ).getSignedTransaction(walletAddressType!, allowFinalizedInputs: true);
    bool isOurs(TransactionOutput output) => _walletProvider.containsAddress(_walletId!, output.getAddress());
    TransactionIntentValidator.ensurePayjoinProposalMatches(
      original.unsignedTransaction,
      proposal,
      checked,
      isOwnOutput: isOurs,
    );

    final ourInputs = original.inputs.fold<int>(0, (sum, input) => sum + input.witnessUtxo!.amount);
    final ourOutputs = proposal.outputs.where(isOurs).fold<int>(0, (sum, output) => sum + output.amount);
    _original = (
      tx: _signedTx!,
      ownOutputIndexes: List.of(_outputIndexesToMyAddress),
      totalAmount: _totalAmount,
      fee: _fee,
    );
    _signedTx = proposal;
    _outputIndexesToMyAddress
      ..clear()
      ..addAll([
        for (var i = 0; i < proposal.outputs.length; i++)
          if (isOurs(proposal.outputs[i])) i,
      ]);
    _totalAmount = ourInputs - ourOutputs;
    _fee = _totalAmount! - (_sendingAmount ?? 0);
    _isPayjoinProposalApplied = true;
    notifyListeners();
  }

  List<UtxoTag> prepareTagInheritance() {
    if (!_isInitDone) throw StateError('Transaction is not ready');
    if (_inheritanceTags != null) return _inheritanceTags!;

    final sourceIds = _signedTx!.inputs.map((input) => getUtxoId(input.transactionHash, input.index)).toSet();
    final replacedHashes = <String>{};
    for (final sourceId in sourceIds) {
      final input = _utxoRepository.getUtxoState(_walletId!, sourceId);
      final spentBy = input?.spentByTransactionHash;
      if (input?.status != UtxoStatus.outgoing || spentBy == null || spentBy == _signedTx!.transactionHash) continue;
      final previous = _txProvider.getTransactionRecord(_walletId!, spentBy);
      if (previous != null && previous.blockHeight < 1) replacedHashes.add(spentBy);
    }

    final result = _utxoRepository.getUtxoTags(_walletId!);
    if (result.isFailure) throw result.error;
    final tags = result.value;
    // A broadcast can have tag links before sync creates the predecessor's output rows.
    for (final tag in tags) {
      for (final id in tag.utxoIdList ?? <String>[]) {
        if (id.length > 64 &&
            replacedHashes.contains(id.substring(0, 64)) &&
            RegExp(r'^\d+$').hasMatch(id.substring(64))) {
          sourceIds.add(id);
        }
      }
    }
    _tagSourceUtxoIds.addAll(sourceIds);
    _inheritanceTags = List.unmodifiable(
      _outputIndexesToMyAddress.isEmpty
          ? <UtxoTag>[]
          : tags.where((tag) => tag.utxoIdList?.any(sourceIds.contains) == true),
    );
    return _inheritanceTags!;
  }

  bool get isTaprootScriptPathWallet {
    final walletId = _sendInfoProvider.walletId;
    if (walletId == null) return false;
    try {
      final wallet = _walletProvider.getWalletById(walletId);
      return wallet is TaprootWalletItem && wallet.defaultSpendType == TaprootSpendType.scriptPath;
    } catch (_) {
      return false;
    }
  }

  /// 포트 전달 전 실패(1305)는 미전송이다. 전달 후 응답이 없으면(1300·1301) 같은 거래를 확인한다.
  /// 노드의 명확한 거절(1302)은 해당 시도의 실패다.
  /// 노드에 넘기기 전에 [cancelPendingBroadcast]로 취소되면 `null`
  Future<Result<String>?> broadcast({required List<String> inheritedTagIds}) async {
    try {
      return await _broadcastWithTags(inheritedTagIds, _approvedWarnings);
    } finally {
      _resetWarningConsent();
    }
  }

  Future<Result<String>?> _broadcastWithTags(List<String> inheritedTagIds, Map<String, int> approvedWarnings) async {
    final candidates = prepareTagInheritance().map((tag) => tag.id).toSet();
    final selectedIds = inheritedTagIds.toSet();
    if (selectedIds.length > 5 || !candidates.containsAll(selectedIds)) {
      throw ArgumentError('Invalid inherited tag selection');
    }
    final cancel = _pendingBroadcastCancel ??= Completer<void>();
    try {
      return await _broadcast(selectedIds, cancel, approvedWarnings);
    } finally {
      if (identical(_pendingBroadcastCancel, cancel)) _pendingBroadcastCancel = null;
    }
  }

  Future<Result<String>?> _broadcast(
    Set<String> selectedIds,
    Completer<void> cancel,
    Map<String, int> approvedWarnings,
  ) async {
    Future<T?> unlessCancelled<T>(Future<T> work) => Future.any<T?>([work, cancel.future.then<T?>((_) => null)]);

    _tagInheritanceFailed = false;
    _isBroadcastResultUnknown = false;
    final unsignedDraftId = _sendInfoProvider.unsignedDraftId;
    final txid = _signedTx!.transactionHash;
    final prior = _utxoRepository.priorBroadcastState(_walletId!, txid);
    final unknown = AppError(ErrorCodes.nodeIsolateError.code, t.broadcasting_screen.dialog.result_unknown);
    Result<String> failure(AppError reason) {
      if (prior.needsConfirmation) {
        _isBroadcastResultUnknown = true;
        return Result.failure(unknown);
      }
      return Result.failure(reason);
    }

    Logger.log('BroadcastingViewModel: signedTx = ${_signedTx!.serialize()}');
    final connectionWaitLimit =
        _nodeProvider.host.contains('.onion')
            ? kBroadcastConnectionWaitTimeoutForOnion
            : kBroadcastConnectionWaitTimeout;
    final isConnected = await unlessCancelled(
      _waitForConnection().timeout(connectionWaitLimit, onTimeout: () => false),
    );
    if (cancel.isCompleted) return null;
    if (isConnected != true) {
      return failure(
        AppError(ErrorCodes.nodeConnectionError.code, t.broadcasting_screen.dialog.not_sent_no_connection),
      );
    }

    if (!_matchesCurrentWarnings(approvedWarnings)) return null;
    _isBroadcastDispatched = true;
    notifyListeners();
    var rpcUnknown = false;
    var mayHaveSent = false;
    var awaitingReply = false;
    Future<Result<String>> submit() async {
      awaitingReply = true;
      final reply = await _nodeProvider.broadcast(_signedTx!, walletId: _walletId!);
      awaitingReply = false;
      if (reply.isSuccess && reply.value.toLowerCase() != txid) {
        mayHaveSent = true;
        return Result.failure(UnansweredBroadcast(unknown, fromRpc: false));
      }
      if (reply.isFailure && _isUnknownOutcome(reply.error)) {
        mayHaveSent |= reply.error is UnansweredBroadcast || _utxoRepository.hasInflight(_walletId!, txid);
        if (reply.error case UnansweredBroadcast(fromRpc: true)) rpcUnknown = true;
      }
      return reply;
    }

    var result = await submit();
    if (result.isFailure && _isUnknownOutcome(result.error)) {
      var expired = false;
      final uncertain = Result<String>.failure(unknown);
      Future<Result<String>?> confirm() async {
        if (!await _waitForConnection() || expired) return uncertain;
        final found = await _nodeProvider.getTransaction(txid);
        if (found.isSuccess) {
          return Transaction.parse(found.value).transactionHash == txid ? Result.success(txid) : uncertain;
        }
        if (expired || _isDisposed) return uncertain;
        if (!_matchesCurrentWarnings(approvedWarnings)) return mayHaveSent ? uncertain : null;
        final retry = await submit();
        return retry.isFailure && (mayHaveSent || _isUnknownOutcome(retry.error)) ? uncertain : retry;
      }

      final confirmation = confirm().onError((_, __) => uncertain);
      final confirmed = await confirmation.timeout(
        connectionWaitLimit,
        onTimeout: () {
          expired = true;
          return uncertain;
        },
      );
      if (confirmed == null) {
        _isBroadcastDispatched = false;
        if (!_isDisposed) notifyListeners();
        return prior.needsConfirmation ? failure(unknown) : null;
      }
      result = confirmed;
      _isBroadcastResultUnknown = result.isFailure && _isUnknownOutcome(result.error);
      if (_isBroadcastResultUnknown) {
        final hadNote =
            mayHaveSent || awaitingReply || !prior.needsConfirmation
                ? await _markInputsAsOutgoing(rpcUnknown ? approvedWarnings : const {}, unresolved: true)
                : null;
        if (expired) {
          confirmation.then((late) async {
            if (late?.isSuccess == true) {
              await _finalizeAcceptedTransaction(
                selectedIds,
                unsignedDraftId,
                approvedWarnings,
                dispatchNoteConsumed: hadNote == true,
              );
            } else if (hadNote != null) {
              await _clearInflight(onlyIfMarked: true);
            }
          }).ignore();
        }
      }
    }
    if (result.isFailure && !_isUnknownOutcome(result.error) && await _isOriginalOnNode()) {
      Logger.log('Payjoin rejected (${result.error.message}), the Original is already on the node');
      await _clearInflight();
      _restoreOriginal();
      result = Result.success(_signedTx!.transactionHash);
    } else if (result.isFailure &&
        _payjoinFallbackReason == PayjoinFallbackReason.receiverSentOriginal &&
        await _isSignedTxOnNode()) {
      result = Result.success(_signedTx!.transactionHash);
    }
    if (result.isFailure) {
      if (!_isBroadcastResultUnknown && !prior.hasInflight && result.error.code != ErrorCodes.broadcastNotSent.code) {
        await _clearInflight();
      }
      _isBroadcastDispatched = false;
      if (!_isDisposed) notifyListeners();
      return _isBroadcastResultUnknown ? result : failure(result.error);
    }

    await _finalizeAcceptedTransaction(selectedIds, unsignedDraftId, approvedWarnings);
    return result;
  }

  /// 노드가 받은 거래의 후처리: 입력 표시, 태그 상속, 관련 임시저장 삭제
  Future<void> _finalizeAcceptedTransaction(
    Set<String> selectedIds,
    int? unsignedDraftId,
    Map<String, int> approvedWarnings, {
    bool dispatchNoteConsumed = false,
  }) async {
    _isTransactionAccepted = true;
    _closePayjoinSession();
    await _markInputsAsOutgoing(approvedWarnings, dispatchNoteConsumed: dispatchNoteConsumed);

    try {
      final applied = await _utxoRepository.applyInheritedTags(
        _walletId!,
        sourceUtxoIds: _tagSourceUtxoIds,
        targetUtxoIds: _outputIndexesToMyAddress.map((index) => getUtxoId(_signedTx!.transactionHash, index)).toList(),
        tagIds: selectedIds.toList(),
      );
      if (applied.isFailure) throw applied.error;
      _tagProvider.notifyTagsChanged();
    } catch (e) {
      // The node already accepted this transaction; a local tag error must not invite a resend.
      _tagInheritanceFailed = true;
      Logger.error('Transaction sent, but tag inheritance failed: $e');
    }

    await _deleteDrafts(unsignedDraftId, _signedDraftId ?? _savedDraftId);
    _isBroadcastFinalized = true;
    if (!_isDisposed) notifyListeners();
  }

  /// 노드가 거절한 실패와 달리 응답을 받지 못해 전송 여부를 모르는 실패
  static bool _isUnknownOutcome(AppError error) =>
      error.code == ErrorCodes.nodeIsolateError.code || error.code == ErrorCodes.nodeUnknown.code;

  Future<bool> _isSignedTxOnNode() async => (await _nodeProvider.getTransaction(_signedTx!.transactionHash)).isSuccess;

  Future<bool> _isOriginalOnNode() async {
    final original = _original;
    if (!_isPayjoinProposalApplied || original == null) return false;
    return (await _nodeProvider.getTransaction(original.tx.transactionHash)).isSuccess;
  }

  void _restoreOriginal() {
    final original = _original!;
    _signedTx = original.tx;
    _outputIndexesToMyAddress
      ..clear()
      ..addAll(original.ownOutputIndexes);
    _totalAmount = original.totalAmount;
    _fee = original.fee;
    _isPayjoinProposalApplied = false;
    _payjoinFallbackReason = PayjoinFallbackReason.receiverSentOriginal;
    notifyListeners();
  }

  /// Offers the receiver of [payjoinUri] a payjoin and returns whether its
  /// proposal, signed by [signProposal], replaced the Original as the
  /// transaction to send. On a fallback, an error, or a [signProposal] that
  /// returns null, the Original stays, and the receiver accepts it as well.
  Future<PayjoinAttemptResult> attemptPayjoin(
    PayjoinSessionRepository sessions,
    PayjoinSendAttempt attempt, {
    required Future<String?> Function(PayjoinCheckedProposal proposal) signProposal,
  }) async {
    PayjoinSendOutcome? outcome;
    try {
      outcome = await attempt.run(
        walletId: _walletId!,
        bip21: payjoinUri!,
        signedOriginalPsbt: signedOriginalPsbt!,
        originalTxHex: _signedTx!.serialize(),
        feeRateSatPerVb: feeRate ?? 1,
        isOriginalOnNode: _isSignedTxOnNode,
      );
      switch (outcome) {
        case PayjoinSendProposal(:final proposal):
          final signed = await signProposal(proposal);
          if (signed == null) {
            Logger.log('Payjoin proposal not signed, sending the Original');
            _payjoinFallbackReason = PayjoinFallbackReason.skipped;
            return PayjoinAttemptResult.sendOriginal;
          }
          applyPayjoinProposal(signed, proposal);
          return PayjoinAttemptResult.joined;
        case PayjoinSendFallsBack(:final reason):
          Logger.log('Payjoin not used: $reason');
          _payjoinFallbackReason = PayjoinFallbackReason.skipped;
          return PayjoinAttemptResult.sendOriginal;
        case PayjoinSendOriginalSent():
          Logger.log('Payjoin refused; the receiver sent the Original');
          _payjoinFallbackReason = PayjoinFallbackReason.receiverSentOriginal;
          return PayjoinAttemptResult.sendOriginal;
        case PayjoinSendClosed():
          Logger.log('Payjoin attempt closed without sending');
          return PayjoinAttemptResult.closed;
      }
    } on PayjoinSenderLeft {
      Logger.log('Payjoin second signature left without sending');
      final sessionId = outcome?.sessionId;
      if (sessionId != null) {
        sessions
          ..writeValue(sessionId, PayjoinSendValues.interruptedAt, DateTime.now().toIso8601String())
          ..markClosed(sessionId);
      }
      return PayjoinAttemptResult.closed;
    } catch (e) {
      Logger.error('Payjoin attempt failed, sending the Original: $e');
      _payjoinFallbackReason = PayjoinFallbackReason.skipped;
      return PayjoinAttemptResult.sendOriginal;
    } finally {
      final sessionId = outcome?.sessionId ?? attempt.sessionId;
      if (sessionId != null) settlePayjoinSessionOnAccept(sessions, sessionId);
    }
  }

  /// Records which payjoin send session this screen's transaction settles,
  /// whether that transaction is the receiver's proposal or the Original.
  /// The session is closed once the node accepts the transaction, so the
  /// Original is not broadcast again when the app next starts.
  void settlePayjoinSessionOnAccept(PayjoinSessionRepository sessions, String sessionId) {
    _payjoinSession = (repository: sessions, id: sessionId);
  }

  void _closePayjoinSession() {
    final session = _payjoinSession;
    if (session == null) return;
    try {
      session.repository
        ..writeValue(session.id, PayjoinSendValues.broadcastTxid, _signedTx!.transactionHash)
        ..markClosed(session.id);
    } catch (e) {
      Logger.error('Transaction sent, but closing the payjoin session failed: $e');
    }
  }

  Future<void> _clearInflight({bool onlyIfMarked = false}) => _utxoRepository
      .clearInflight(_walletId!, _signedTx!.transactionHash, onlyIfMarked: onlyIfMarked)
      .catchError((Object e) => Logger.error('Clearing the in-flight broadcast failed: $e'));

  /// 커밋이 소비한 전송 메모의 존재 여부를 반환한다. 쓰기 실패 시에는 메모를 보존한다.
  Future<bool?> _markInputsAsOutgoing(
    Map<String, int> approvedWarnings, {
    bool unresolved = false,
    bool dispatchNoteConsumed = false,
  }) async {
    try {
      return await _utxoRepository.markUnspentInputsAsOutgoing(
        _walletId!,
        _signedTx!,
        unresolved: unresolved,
        approvedWarnings: approvedWarnings,
        dispatchNoteConsumed: dispatchNoteConsumed,
      );
    } catch (e) {
      Logger.error('Transaction sent, but marking inputs as outgoing failed: $e');
      return null;
    }
  }

  Future<bool> _waitForConnection() async =>
      await isElectrumServerConnected() || await _nodeProvider.reconnectWithoutWaitingForSync();

  Future<bool> isElectrumServerConnected() async {
    try {
      // getLatestBlock 호출하여 실제 네트워크 연결 상태 확인
      final result = await _nodeProvider.getLatestBlock();

      if (result.isSuccess) {
        return true;
      } else {
        return false;
      }
    } catch (e) {
      return false;
    }
  }

  void setIsNetworkOn(bool? isNetworkOn) {
    _isNetworkOn = isNetworkOn;
    notifyListeners();
  }

  /// 전달된 문자열이 Base64로 인코딩된 PSBT인지 확인하는 함수
  bool isPsbt(String signedTransaction) {
    try {
      List<int> decoded;
      // 이미 Base64인지 확인
      if (RegExp(r'^[A-Za-z0-9+/]*={0,2}$').hasMatch(signedTransaction)) {
        decoded = base64Decode(signedTransaction);
      } else {
        // Base64가 아닌 경우 UTF-8 바이트로 변환
        decoded = utf8.encode(signedTransaction);
      }

      bool isPsbtResult =
          decoded.length >= 5 &&
          decoded[0] == 0x70 &&
          decoded[1] == 0x73 &&
          decoded[2] == 0x62 &&
          decoded[3] == 0x74 &&
          decoded[4] == 0xff;

      return isPsbtResult;
    } catch (_) {
      return false;
    }
  }

  Future<SelectedUtxoExcludedStatus?> setTxInfo() async {
    if (isFromSignedDraft) {
      await _setSendProviderFromSignedDraft(_signedDraftId!);
      if (_isDisposed) return null;
    }

    _walletBase = _walletProvider.getWalletById(_sendInfoProvider.walletId!).walletBase;
    _walletId = _sendInfoProvider.walletId!;

    final originalPsbt = Psbt.parse(_sendInfoProvider.txWaitingForSign!);
    final expectedTransaction = originalPsbt.unsignedTransaction;
    late final Psbt signedPsbt;
    if (isPsbt(_sendInfoProvider.signedResult!)) {
      signedPsbt = Psbt.parse(_sendInfoProvider.signedResult!);
      TransactionIntentValidator.ensureMatches(expectedTransaction, signedPsbt.unsignedTransaction);

      final finalizedTransaction = signedPsbt.getSignedTransaction(walletAddressType!, allowFinalizedInputs: true);
      TransactionIntentValidator.ensureMatches(expectedTransaction, finalizedTransaction);
      _signedTx = finalizedTransaction;
    } else {
      try {
        signedPsbt = originalPsbt;

        // raw transaction 데이터 처리 (hex 또는 base64)
        final hexTransaction = decodeTransactionToHex(_sendInfoProvider.signedResult!);
        final signedTx = Transaction.parse(hexTransaction);
        TransactionIntentValidator.ensureMatches(expectedTransaction, signedTx);

        _signedTx = signedTx;
      } catch (e) {
        Logger.log('--> BroadcastingViewModel.setTxInfo: raw transaction processing error: $e');
        rethrow;
      }
    }
    _outputIndexesToMyAddress.clear();
    for (var i = 0; i < _signedTx!.outputs.length; i++) {
      if (originalPsbt.outputs[i].isOwnedBy(_wallet) ||
          _walletProvider.containsAddress(_walletId!, _signedTx!.outputs[i].getAddress())) {
        _outputIndexesToMyAddress.add(i);
      }
    }
    // input UTXO 유효성 검증 (단, feeBumping일 때는 제외)
    final inputUtxoIds = _signedTx!.inputs.map((input) => getUtxoId(input.transactionHash, input.index)).toList();
    final (_, excludedUtxoStatus) =
        isFromSignedDraft || feeBumpingType == null
            ? _utxoRepository.getValidatedSelectedUtxoList(
              _walletId!,
              inputUtxoIds,
              spendingTxid: _signedTx!.transactionHash,
            )
            : (inputUtxoIds, null);

    //_debugPrintSendInfoProvider();

    Psbt psbt;
    if (_hasAllInputsBip32Derivation(signedPsbt)) {
      psbt = signedPsbt;
    } else {
      psbt = Psbt.parse(_sendInfoProvider.txWaitingForSign!);
    }

    List<PsbtOutput> outputs = psbt.outputs;
    _inputCount = _signedTx?.inputs.length ?? 0;
    _inputTotalAmount = _signedTx?.totalInputAmount;
    _inputAmounts
      ..clear()
      ..addAll(psbt.inputs.map((input) => input.witnessUtxo?.amount));
    _externalOutputAmounts.clear();
    _changeOutputAmounts.clear();
    _outputDetailItems.clear();
    for (final (outputIndex, output) in outputs.indexed) {
      final amount = output.outAmount;
      if (amount == null) {
        continue;
      }
      _outputDetailItems.add(
        BroadcastingOutputDetailItem(
          outputIndex: outputIndex,
          address: output.outAddress,
          amount: amount,
          isChange: output.isChange(_wallet),
        ),
      );
      if (output.isChange(_wallet)) {
        _changeOutputAmounts.add(amount);
      } else {
        _externalOutputAmounts.add(amount);
      }
    }

    // case1. 다른 사람에게 보내고(B1) 잔액이 있는 경우(A2)
    // case2. 다른 사람에게 보내고(B1) 잔액이 없는 경우
    // case3. 내 지갑의 다른 주소로 보내고(A2) 잔액이 있는 경우(A3)
    // case4. 내 지갑의 다른 주소로 보내고(A2) 잔액이 없는 경우
    // 만약 실수로 내 지갑의 change address로 보내는 경우에는 sendingAmount가 0
    List<PsbtOutput> outputToMyReceivingAddress = [];
    List<PsbtOutput> outputToMyChangeAddress = [];
    List<PsbtOutput> outputsToOther = [];
    for (int i = 0; i < outputs.length; i++) {
      if (!outputs[i].isOwnedBy(_wallet)) {
        outputsToOther.add(outputs[i]);
      } else if (outputs[i].isChange(_wallet)) {
        outputToMyChangeAddress.add(outputs[i]);
      } else {
        outputToMyReceivingAddress.add(outputs[i]);
      }
    }

    if (_isBatchTransaction(outputToMyReceivingAddress, outputToMyChangeAddress, outputsToOther)) {
      Map<String, double> recipientAmounts = {};
      if (outputsToOther.isNotEmpty) {
        for (var output in outputsToOther) {
          recipientAmounts[output.outAddress] = UnitUtil.convertSatoshiToBitcoin(output.outAmount!);
        }
      }
      if (outputToMyReceivingAddress.isNotEmpty) {
        for (var output in outputToMyReceivingAddress) {
          recipientAmounts[output.outAddress] = UnitUtil.convertSatoshiToBitcoin(output.outAmount!);
        }
        _isSendingToMyAddress = true;
      }
      if (outputToMyChangeAddress.length > 1) {
        for (int i = outputToMyChangeAddress.length - 1; i > 0; i--) {
          var output = outputToMyChangeAddress[i];
          recipientAmounts[output.outAddress] = UnitUtil.convertSatoshiToBitcoin(output.outAmount!);
        }
      }
      _sendingAmount = psbt.sendingAmount(_wallet);
      _recipientAddresses.addAll(recipientAmounts.entries.map((e) => '${e.key} (${e.value} ${t.btc})'));
    } else {
      PsbtOutput? output;
      if (outputsToOther.isNotEmpty) {
        output = outputsToOther[0];
      } else if (outputToMyReceivingAddress.isNotEmpty) {
        /// DEPRECATED:2025.07.01 받는 주소가 내 지갑의 receive adress여도 outputs[i].bip32Derivation == null로 설정되고 있어 항상 첫번째 if문을 거침
        output = outputToMyReceivingAddress[0];
        _isSendingToMyAddress = true;
      } else if (outputToMyChangeAddress.isNotEmpty) {
        /// DEPRECATED: 2025.07.01 받는 주소가 내 지갑의 change address여도 outputs[i].bip32Derivation == null로 설정되고 있어 항상 첫번째 if문을 거침

        // 받는 주소에 내 지갑의 change address를 입력한 경우
        // 원래 이 경우 output.sendingAmount = 0, 보낼 주소가 표기되지 않았었지만, 버그처럼 보이는 문제 때문에 대응합니다.
        // (주의!!) coconut_lib에서 output 배열에 sendingOutput을 먼저 담으므로 항상 첫번째 것을 사용하면 전액 보내기일 때와 아닐 때 모두 커버 됨
        // 하지만 coconut_lib에 종속적이므로 coconut_lib에 변경 발생 시 대응 필요

        output = outputToMyChangeAddress[0];
        _sendingAmountWhenAddressIsMyChange = output.outAmount;
        _isSendingToMyAddress = true;
      }

      _sendingAmount = psbt.sendingAmount(_wallet);
      if (output != null) {
        _recipientAddresses.add(output.outAddress);
      }
    }
    _fee = psbt.fee;
    _totalAmount = psbt.sendingAmount(_wallet) + psbt.fee;

    if (excludedUtxoStatus == null) {
      _isInitDone = true;
      _warnings = Map.unmodifiable(_readWarnings());
      _warningUpdates ??= _utxoRepository
          .unresolvedSends(_walletId!, _signedTx!.transactionHash)
          .changes
          .listen((_) => _refreshWarnings());
    }
    notifyListeners();
    return excludedUtxoStatus;
  }

  void clearSendInfo() {
    _sendInfoProvider.clear();
  }

  ///예외: 사용자가 배치 트랜잭션에 '남의 주소 또는 내 Receive 주소 1개'와 '본인 change 주소 1개'를 입력하고, 이 트랜잭션의 잔액이 없는 희박한 상황에서는 배치 트랜잭션임을 구분하지 못함
  bool _isBatchTransaction(
    List<PsbtOutput> outputToMyReceivingAddress,
    List<PsbtOutput> outputToMyChangeAddress,
    List<PsbtOutput> outputsToOther,
  ) {
    var countExceptToMyChangeAddress = outputToMyReceivingAddress.length + outputsToOther.length;
    if (countExceptToMyChangeAddress >= 2) {
      return true;
    }
    if (outputToMyChangeAddress.length >= 3) {
      return true;
    }
    if (outputToMyChangeAddress.length == 2 && countExceptToMyChangeAddress >= 1) {
      return true;
    }

    return false;
  }

  // pending상태였던 Tx가 confirmed 되었는지 조회
  bool hasTransactionConfirmed() {
    return _txProvider.hasTransactionConfirmed(walletId!, _txProvider.transaction!.transactionHash);
  }

  bool _hasAllInputsBip32Derivation(Psbt psbt) {
    return psbt.inputs.every((input) => input.bip32Derivation != null);
  }

  /// 트랜잭션 문자열을 hex 형식으로 디코딩하는 헬퍼 메서드
  String decodeTransactionToHex(String signedTransaction) {
    try {
      // 먼저 hex 문자열인지 확인
      if (RegExp(r'^[0-9a-fA-F]+$').hasMatch(signedTransaction)) {
        // 이미 hex 문자열인 경우
        return signedTransaction;
      } else {
        // 콜드카드의 경우 Base64로 넘겨주기 때문에 이를 Hex로 변경
        final bytes = base64.decode(signedTransaction);
        final decodedString = String.fromCharCodes(bytes);

        if (decodedString.startsWith('303230')) {
          // ASCII 문자열이 Hex로 인코딩된 경우, 실제 Hex로 변환
          final hexResult = String.fromCharCodes(
            List.generate(decodedString.length ~/ 2, (i) {
              return int.parse(decodedString.substring(i * 2, i * 2 + 2), radix: 16);
            }),
          );
          return hexResult;
        } else {
          final hexResult = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join('');

          return hexResult;
        }
      }
    } catch (e) {
      throw InvalidTransactionException('Failed to decode transaction: $e');
    }
  }

  Future<void> _setSendProviderFromSignedDraft(int draftId) async {
    final result = await _txDraftRepository.getSignedDraft(draftId);
    if (result.isFailure) {
      throw result.error.message;
    }
    assert(result.value.isSigned);
    final TransactionDraft draft = result.value;
    if (_walletProvider.getWalletById(draft.walletId).hasLocalKey) {
      throw StateError('Transaction drafts are not supported for hot wallets');
    }
    clearSendInfo();
    _sendInfoProvider.setWalletId(draft.walletId);
    _sendInfoProvider.setFeeRate(draft.feeRate);
    _sendInfoProvider.setIsMaxMode(draft.isMaxMode);
    _sendInfoProvider.setTxWaitingForSign(draft.txWaitingForSign!);
    _sendInfoProvider.setSignedResult(draft.signedPsbtBase64Encoded!);
  }

  Future<Result<TransactionDraft>> saveTransactionDraft() async {
    if (!canUseTransactionDrafts) {
      throw StateError('Transaction drafts are not supported for this wallet');
    }
    final result = await _txDraftRepository.saveSignedDraft(
      walletId: walletId!,
      recipients:
          _sendInfoProvider
              .getRecipientMap()!
              .entries
              .map((entry) => RecipientDraft(address: entry.key, amount: entry.value))
              .toList(),
      feeRate: _sendInfoProvider.feeRate!,
      isMaxMode: _sendInfoProvider.isMaxMode!,
      txWaitingForSign: _sendInfoProvider.txWaitingForSign!,
      signedPsbtBase64Encoded: _sendInfoProvider.signedResult!,
    );

    if (result.isSuccess) {
      _savedDraftId = result.value.id;
      // 저장이 끝나기 전에 노드가 받은 것으로 확인된 거래의 임시저장
      if (_isTransactionAccepted) await _deleteDrafts(null, _savedDraftId);
    }

    return result;
  }

  /// 브로드캐스트 성공 후 관련 draft 삭제
  /// - unsignedDraftId: 보내기 화면에서 불러온 서명 전 트랜잭션 (송금 시작 시점의 ID)
  /// - signedDraftId: 화면 매개변수로 받았거나(_signedDraftId) 이 화면에서 임시 저장한(_savedDraftId) 서명 완료 트랜잭션
  Future<void> _deleteDrafts(int? unsignedDraftId, int? signedDraftId) async {
    if (unsignedDraftId != null) {
      try {
        await _txDraftRepository.deleteOne(unsignedDraftId);
      } catch (e) {
        Logger.error('Failed to delete unsigned draft: $e');
      }
    }

    if (signedDraftId != null) {
      try {
        await _txDraftRepository.deleteOne(signedDraftId);
      } catch (e) {
        Logger.error('Failed to delete signed draft: $e');
      }
    }
  }

  Future<void> deleteSignedDraft() async {
    final signedDraftIdToDelete = _signedDraftId ?? _savedDraftId;
    assert(signedDraftIdToDelete != null);
    await _txDraftRepository.deleteOne(signedDraftIdToDelete!);
  }

  @override
  void dispose() {
    if (_isDisposed) return;
    cancelPendingBroadcast();
    _isDisposed = true;
    _warningUpdates?.cancel();
    super.dispose();
  }

  // ignore: unused_element
  void _debugPrintSendInfoProvider() {
    debugPrint('------- sendInfoProvider ------');
    debugPrint('walletId: $_walletId');
    debugPrint('transactionDraftId: ${_sendInfoProvider.unsignedDraftId}');
    debugPrint('signedPsbt: ${_sendInfoProvider.signedResult}');
    debugPrint('txWaitingForSign: ${_sendInfoProvider.txWaitingForSign}');
    debugPrint('walletId: ${_sendInfoProvider.walletId}');
    debugPrint('walletBase: $_walletBase');
    debugPrint('walletAddressType: ${_walletBase!.addressType}');
    debugPrint('-------------------------------');
  }
}

class BroadcastingOutputDetailItem {
  final int outputIndex;
  final String address;
  final int amount;
  final bool isChange;

  const BroadcastingOutputDetailItem({
    required this.outputIndex,
    required this.address,
    required this.amount,
    required this.isChange,
  });
}
