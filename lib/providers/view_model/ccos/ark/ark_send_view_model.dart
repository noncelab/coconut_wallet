import 'dart:async';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_backend.dart';
import 'package:flutter/foundation.dart';

enum ArkSendProblem { unknown, onchainNotYet, wrongNetwork, expiredInvoice, unsupported, notEnoughBalance, feeFailed }

/// 아크 지갑 보내기. 받는 곳 → (필요하면) 금액 → 최종 확인
enum ArkSendFailure { alreadyPaid, expired, insufficientFunds, noRoute, serverDown, outdatedBalance }

class ArkSendViewModel extends ChangeNotifier {
  /// bark·서버 오류에서 사용자에게 알릴 실패 이유, 알 수 없으면 null
  static ArkSendFailure? failureOf(Object? error) {
    if (error == null) return null;
    if (error is ArkServerDownException || error is ArkServerTimeoutException) return ArkSendFailure.serverDown;
    if (isArkBalanceOutdatedError(error)) return ArkSendFailure.outdatedBalance;
    final text = error.toString().toLowerCase();
    if (text.contains('already been paid') || text.contains('already paid')) return ArkSendFailure.alreadyPaid;
    if (text.contains('invoice expired') || text.contains('invoice has expired')) return ArkSendFailure.expired;
    if (text.contains('insufficient money') || text.contains('insufficient funds')) {
      return ArkSendFailure.insufficientFunds;
    }
    if (text.contains('no route')) return ArkSendFailure.noRoute;
    return null;
  }

  /// 보류되거나 오류가 난 보내기도 bark가 거래를 남겼으면 그 상태를 따라감
  static ArkSendOutcome? settledOutcome(ArkSendOutcome? outcome, ArkMovementStatus? status) {
    if (outcome == null || outcome == ArkSendOutcome.sent || status == null) return outcome;
    return switch (status) {
      ArkMovementStatus.pending => ArkSendOutcome.pending,
      ArkMovementStatus.failed || ArkMovementStatus.canceled => ArkSendOutcome.failed,
      ArkMovementStatus.successful => ArkSendOutcome.sent,
    };
  }

  ArkSendViewModel(this._wallet, {required NetworkType network, Duration feeDelay = const Duration(milliseconds: 300)})
    : _network = network,
      _feeDelay = feeDelay;

  final ArkWalletProvider _wallet;
  final NetworkType _network;
  final Duration _feeDelay;

  String _input = '';
  ArkPaymentRequest? _request;
  int? _enteredAmount;
  int? _fee;
  bool _isEstimating = false;
  bool _feeFailed = false;
  Timer? _feeTimer;
  Completer<void>? _scheduledFee;
  int _feeSeq = 0;
  Timer? _expiryTimer;
  String? _memo;

  /// 만료가 이만큼 남으면 남은 시간을 알림
  static const expiryWarningWindow = Duration(minutes: 10);

  String get input => _input;

  /// 나만 보는 메모. 직접 고치기 전에는 결제 요청(BIP21)이나 인보이스에 받는 쪽이 담은 메모
  String get memo => _memo ?? _request?.message ?? lightningMemo ?? '';

  /// 받는 쪽이 인보이스에 담은 라이트닝 메모
  String? get lightningMemo => rail == ArkPaymentRail.lightningInvoice ? _request?.invoiceDescription : null;

  void setMemo(String memo) {
    _memo = memo;
    notifyListeners();
  }

  ArkPaymentRequest? get request => _request;
  int? get fee => _fee;
  bool get isEstimating => _isEstimating;

  ArkPaymentOption? get _option {
    final request = _request;
    if (request == null || !request.isPayable) return null;
    return request.arkOptions.where((option) => option.rail != ArkPaymentRail.onchain).firstOrNull;
  }

  ArkPaymentRail? get rail => _option?.rail;
  String? get destination => _option?.destination;

  /// 인보이스에 금액이 있으면 그 금액
  bool get invoiceHasAmount => rail == ArkPaymentRail.lightningInvoice && _request?.invoiceAmountSats != null;
  bool get needsAmount => _option != null && !invoiceHasAmount && _enteredAmount == null;

  int? get amountSats => invoiceHasAmount ? _request!.invoiceAmountSats : _enteredAmount;
  bool get _isLightning => rail == ArkPaymentRail.lightningInvoice || rail == ArkPaymentRail.lightningAddress;

  /// 입력한 주소로 지금 보낼 수 있는 금액
  int get availableSats => _isLightning ? _wallet.balance.lightningSpendable : _wallet.balance.spendable;

  /// 갱신이 끝나야 입력한 주소로 보낼 수 있는 금액
  int get renewalPendingSats => _wallet.balance.needsRefresh - (_isLightning ? _wallet.balance.lightningOnly : 0);

  int? get total => amountSats == null || _fee == null ? null : amountSats! + _fee!;

  DateTime? get _invoiceExpiresAt => rail == ArkPaymentRail.lightningInvoice ? _request?.invoiceExpiresAt : null;

  /// 인보이스 만료까지 남은 분(올림). 만료가 [expiryWarningWindow] 안으로 다가왔고 다른 문제가 없을 때만
  int? get invoiceMinutesLeft {
    final expiresAt = _invoiceExpiresAt;
    if (expiresAt == null || problem != null) return null;
    final left = expiresAt.difference(ArkPaymentRequest.now());
    if (left > expiryWarningWindow) return null;
    return (left.inSeconds / 60).ceil();
  }

  /// 받는 주소 칸에서 생긴 문제
  bool get hasInputProblem => switch (problem) {
    ArkSendProblem.notEnoughBalance || ArkSendProblem.feeFailed || null => false,
    _ => true,
  };

  ArkSendProblem? get problem {
    final request = _request;
    if (request == null || _input.trim().isEmpty) return null;
    if (request.isOnchainOnly) return ArkSendProblem.onchainNotYet;
    switch (request.problem) {
      case ArkPaymentRequestProblem.invoiceNetwork || ArkPaymentRequestProblem.arkNetwork:
        return ArkSendProblem.wrongNetwork;
      case ArkPaymentRequestProblem.invoiceExpired:
        return ArkSendProblem.expiredInvoice;
      case ArkPaymentRequestProblem.bolt12 ||
          ArkPaymentRequestProblem.lnurl ||
          ArkPaymentRequestProblem.requiredParameter:
        return ArkSendProblem.unsupported;
      case null:
        break;
      default:
        return ArkSendProblem.unknown;
    }
    if (_option == null) return ArkSendProblem.unknown;
    if (ArkPaymentRequest.isExpired(_invoiceExpiresAt)) return ArkSendProblem.expiredInvoice;
    final amount = amountSats;
    if (amount != null && amount + (_fee ?? 0) > availableSats) return ArkSendProblem.notEnoughBalance;
    if (_feeFailed) return ArkSendProblem.feeFailed;
    return null;
  }

  bool get canContinue =>
      _option != null && amountSats != null && amountSats! > 0 && _fee != null && !_isEstimating && problem == null;

  void setInput(String input) {
    _input = input;
    _request = input.trim().isEmpty ? null : ArkPaymentRequest.parse(input, _network);
    _enteredAmount = _request?.amountSats;
    _memo = null;
    _watchExpiry();
    unawaited(_scheduleFee());
  }

  /// 화면이 지켜보는 동안만 1초마다 만료를 확인
  void _watchExpiry() {
    _expiryTimer?.cancel();
    _expiryTimer = null;
    if (!hasListeners || _invoiceExpiresAt == null || ArkPaymentRequest.isExpired(_invoiceExpiresAt)) return;
    _expiryTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final expired = ArkPaymentRequest.isExpired(_invoiceExpiresAt);
      if (expired || invoiceMinutesLeft != null) notifyListeners();
      if (expired) timer.cancel();
    });
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_expiryTimer == null) _watchExpiry();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      _expiryTimer?.cancel();
      _expiryTimer = null;
    }
  }

  Future<void> setAmount(int? amountSats) {
    _enteredAmount = amountSats == null || amountSats <= 0 ? null : amountSats;
    return _scheduleFee();
  }

  static const _maxAmountTries = 3;

  /// 수수료를 뺀, 지금 보낼 수 있는 최대 금액
  Future<void> setMaxAmount() async {
    final rail = this.rail;
    final available = availableSats;
    if (rail == null || !_isLightning || available <= 0) return setAmount(available);
    _cancelScheduledFee();
    final seq = _feeSeq;
    _fee = null;
    _feeFailed = false;
    _isEstimating = true;
    notifyListeners();
    int? amount;
    int? fee;
    try {
      var candidate = available;
      for (var i = 0; i < _maxAmountTries && candidate > 0; i++) {
        final estimated = await _wallet.estimateFee(rail, candidate);
        if (seq != _feeSeq) return;
        if (candidate + estimated <= available && (amount == null || candidate > amount)) {
          amount = candidate;
          fee = estimated;
        }
        if (candidate + estimated == available) break;
        candidate = available - estimated;
      }
    } catch (error) {
      Logger.error('ArkSendViewModel: max amount estimate failed: $error');
    }
    if (seq != _feeSeq) return;
    if (amount == null) return setAmount(available);
    _enteredAmount = amount;
    _fee = fee;
    _isEstimating = false;
    notifyListeners();
  }

  void _cancelScheduledFee() {
    _feeSeq++;
    _feeTimer?.cancel();
    _scheduledFee?.complete();
    _scheduledFee = null;
  }

  Future<void> _scheduleFee() {
    _cancelScheduledFee();
    final rail = this.rail;
    final amount = amountSats;
    _fee = null;
    _feeFailed = false;
    if (rail == null || amount == null) {
      _isEstimating = false;
      notifyListeners();
      return Future.value();
    }
    final seq = _feeSeq;
    final done = _scheduledFee = Completer<void>();
    _feeTimer = Timer(_feeDelay, () {
      _scheduledFee = null;
      _estimateFee(seq, rail, amount).whenComplete(done.complete);
    });
    _isEstimating = true;
    notifyListeners();
    return done.future;
  }

  Future<void> _estimateFee(int seq, ArkPaymentRail rail, int amount) async {
    int? fee;
    try {
      fee = await _wallet.estimateFee(rail, amount);
    } catch (error) {
      Logger.error('ArkSendViewModel: fee estimate failed: $error');
    }
    if (seq != _feeSeq) return;
    _fee = fee;
    _feeFailed = fee == null;
    _isEstimating = false;
    notifyListeners();
  }

  Future<ArkSendResult> send() =>
      _wallet.send(rail!, destination!, amountSats!, invoiceHasAmount: invoiceHasAmount, memo: memo);

  @override
  void dispose() {
    _cancelScheduledFee();
    _expiryTimer?.cancel();
    super.dispose();
  }
}
