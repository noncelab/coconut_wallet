import 'dart:async';

import 'package:coconut_wallet/repository/realm/payjoin_session_repository.dart';
import 'package:coconut_wallet/services/payjoin/ohttp_relay_pool.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_config.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_sender.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

enum PayjoinSendStage {
  contactingReceiver,
  waitingForReceiver,
  receiverAddedInput,

  /// 기다린 시간 안에 받는 사람이 응답하지 않았지만 계속 기다린다
  receiverSilent,

  /// 페이조인 서버에 닿지 못해 사용자의 선택을 기다린다
  serverUnreachable,

  /// 이 세션으로는 페이조인을 이어 갈 수 없어 사용자가 보내기를 누르길 기다린다
  cannotJoin,
}

sealed class PayjoinSendOutcome {
  const PayjoinSendOutcome(this.sessionId);

  final String? sessionId;
}

/// The receiver's proposal, checked by payjoin, ready for the wallet to sign.
class PayjoinSendProposal extends PayjoinSendOutcome {
  const PayjoinSendProposal(String super.sessionId, this.proposal);

  final PayjoinCheckedProposal proposal;
}

/// The sender closed the attempt; nothing is broadcast and the session is closed.
class PayjoinSendClosed extends PayjoinSendOutcome {
  const PayjoinSendClosed(super.sessionId);
}

/// The receiver broadcast the Original while the sender was waiting or deciding.
class PayjoinSendOriginalSent extends PayjoinSendOutcome {
  const PayjoinSendOriginalSent(super.sessionId);
}

/// The sender left the screen; the session stays open for the app to keep
/// waiting on in the background.
class PayjoinSendDetached extends PayjoinSendOutcome {
  const PayjoinSendDetached(String super.sessionId);
}

/// No payjoin this time; the wallet broadcasts the Original.
class PayjoinSendFallsBack extends PayjoinSendOutcome {
  const PayjoinSendFallsBack(super.sessionId, this.reason);

  final Object reason;
}

/// Session value keys the wallet keeps beside a send session.
abstract final class PayjoinSendValues {
  /// The signed Original, hex.
  static const originalTx = 'originalTx';

  /// The txid the wallet broadcast to settle the session.
  static const broadcastTxid = 'broadcastTxid';

  /// 받는 사람에게 처음 서명한 거래를 넘긴 뒤 보내지 않고 닫은 때
  static const interruptedAt = 'interruptedAt';

  /// 화면을 닫아 앱이 뒤에서 이어 가기 시작한 때
  static const detachedAt = 'detachedAt';

  /// 받는 사람이 처음 서명한 거래를 받은 때
  static const delivered = 'delivered';

  /// 받는 사람의 제안이 온 때
  static const proposalAt = 'proposalAt';

  /// 화면을 닫아 이 세션이 잠근 코인, 쉼표로 구분
  static const lockedUtxoIds = 'lockedUtxoIds';

  // 보내기 화면을 다시 열 때 쓰는 값
  static const unsignedPsbt = 'unsignedPsbt';
  static const signedResult = 'signedResult';
  static const feeRate = 'feeRate';
  static const payjoinUri = 'payjoinUri';
  static const isMaxMode = 'isMaxMode';

  /// 처음 보낼 때 고른 태그, 쉼표로 구분
  static const inheritedTagIds = 'inheritedTagIds';

  /// 처음 보낼 때 동의한 경고, JSON
  static const approvedWarnings = 'approvedWarnings';
}

/// One foreground payjoin attempt by a sender that is watching the screen.
///
/// Past [patience] the attempt keeps waiting for the receiver and only says
/// so; when no server can be reached it stops and lets the sender retry.
/// It never sends the Original on its own.
class PayjoinSendAttempt {
  PayjoinSendAttempt({
    required PayjoinSessionRepository repository,
    PayjoinSender? sender,
    this.patience = const Duration(minutes: 2),
    this.pollInterval = PayjoinConfig.pollInterval,
  }) : _repository = repository,
       _sender =
           sender ?? PayjoinSender(store: repository, relays: OhttpRelayPool(PayjoinConfig.current.ohttpRelayUrls));

  final PayjoinSessionRepository _repository;
  final PayjoinSender _sender;
  final Duration patience;
  final Duration pollInterval;

  final ValueNotifier<PayjoinSendStage> stage = ValueNotifier(PayjoinSendStage.contactingReceiver);

  /// 이 시각이 지나면 원래 트랜잭션을 보낸다
  final ValueNotifier<DateTime?> deadline = ValueNotifier(null);
  final Completer<void> _abandoned = Completer<void>();
  final Completer<void> _closed = Completer<void>();
  final Completer<void> _detached = Completer<void>();
  final Completer<void> _originalSent = Completer<void>();
  Completer<_Choice>? _choice;
  bool _originalDelivered = false;

  /// 받는 사람이 처음 서명한 거래를 받았는지
  bool get originalDelivered => _originalDelivered;

  String? _sessionId;

  /// [run]이 연 보내기 세션
  String? get sessionId => _sessionId;

  /// Stops waiting for the receiver; [run] then returns a fallback.
  void abandon() {
    if (!_abandoned.isCompleted) _abandoned.complete();
    _choose(_Choice.send);
  }

  /// Tries the payjoin server again after [run] stopped on it.
  void retry() => _choose(_Choice.retry);

  /// Leaves the screen and lets the app keep waiting for the receiver.
  void detach() {
    if (!_detached.isCompleted) _detached.complete();
    _choose(_Choice.detach);
  }

  /// Leaves without sending.
  void close() {
    if (_choice == null) {
      if (!_closed.isCompleted) _closed.complete();
      return;
    }
    _choose(_Choice.close);
  }

  bool get _isInterrupted =>
      _abandoned.isCompleted || _closed.isCompleted || _detached.isCompleted || _originalSent.isCompleted;

  void _choose(_Choice choice) {
    _choice?.complete(choice);
    _choice = null;
  }

  Future<_Choice> _ask(PayjoinSendStage reason) {
    if (_detached.isCompleted) return Future.value(_Choice.detach);
    if (_abandoned.isCompleted) return Future.value(_Choice.send);
    deadline.value = null;
    stage.value = reason;
    return (_choice = Completer<_Choice>()).future;
  }

  /// [originalShared]이면 받는 사람이 처음 서명한 거래를 보낼 수 있어 지갑 상세에 남긴다
  void _closeSession(String sessionId, {bool originalShared = true}) {
    _sender.cancel(sessionId);
    if (originalShared) {
      _repository.writeValue(sessionId, PayjoinSendValues.interruptedAt, DateTime.now().toIso8601String());
    }
    _repository.markClosed(sessionId);
  }

  PayjoinSendDetached _leave(String sessionId) {
    _repository.writeValue(sessionId, PayjoinSendValues.detachedAt, DateTime.now().toIso8601String());
    return PayjoinSendDetached(sessionId);
  }

  void _markDelivered(String sessionId) {
    if (_originalDelivered) return;
    _originalDelivered = true;
    _repository.writeValue(sessionId, PayjoinSendValues.delivered, DateTime.now().toIso8601String());
  }

  /// [isOriginalInWallet]은 받는 사람이 처음 서명한 거래를 보내 이 지갑에 나타났는지
  Future<PayjoinSendOutcome> run({
    required int walletId,
    required String bip21,
    required String signedOriginalPsbt,
    required String originalTxHex,
    required double feeRateSatPerVb,
    bool Function()? isOriginalInWallet,
    Future<bool> Function()? isOriginalOnNode,
    Map<String, String> resumeValues = const {},
  }) async {
    final watch = Timer.periodic(pollInterval, (_) {
      if (_originalDelivered && !_originalSent.isCompleted && isOriginalInWallet?.call() == true) {
        _originalSent.complete();
      }
    });
    try {
      return await _run(
        walletId: walletId,
        bip21: bip21,
        signedOriginalPsbt: signedOriginalPsbt,
        originalTxHex: originalTxHex,
        feeRateSatPerVb: feeRateSatPerVb,
        isOriginalOnNode: isOriginalOnNode,
        resumeValues: resumeValues,
      );
    } finally {
      watch.cancel();
    }
  }

  Future<PayjoinSendOutcome> _run({
    required int walletId,
    required String bip21,
    required String signedOriginalPsbt,
    required String originalTxHex,
    required double feeRateSatPerVb,
    required Future<bool> Function()? isOriginalOnNode,
    required Map<String, String> resumeValues,
  }) async {
    final sessionId = _sessionId = const Uuid().v4();
    _repository.create(id: sessionId, walletId: walletId, role: PayjoinRole.send);
    _repository.writeValue(sessionId, PayjoinSendValues.originalTx, originalTxHex);
    for (final MapEntry(:key, :value) in resumeValues.entries) {
      _repository.writeValue(sessionId, key, value);
    }
    while (true) {
      try {
        _sender.begin(
          sessionId: sessionId,
          bip21: bip21,
          originalPsbt: signedOriginalPsbt,
          feeRateSatPerVb: feeRateSatPerVb,
        );
        break;
      } catch (e) {
        switch (await _ask(PayjoinSendStage.serverUnreachable)) {
          case _Choice.retry:
            stage.value = PayjoinSendStage.contactingReceiver;
          case _Choice.detach:
            _repository.markClosed(sessionId);
            return PayjoinSendClosed(sessionId);
          case _Choice.close:
            _repository.markClosed(sessionId);
            return PayjoinSendClosed(sessionId);
          case _Choice.send:
            _repository.markClosed(sessionId);
            return PayjoinSendFallsBack(sessionId, e);
        }
      }
    }

    Object lastError = 'the receiver did not answer in time';
    while (true) {
      final deadline = DateTime.now().add(patience);
      this.deadline.value = deadline;
      while (!_isInterrupted) {
        if (!DateTime.now().isBefore(deadline)) {
          if (!_originalDelivered) break;
          if (stage.value != PayjoinSendStage.receiverSilent) {
            this.deadline.value = null;
            stage.value = PayjoinSendStage.receiverSilent;
          }
        }
        try {
          final step = await Future.any<PayjoinSendProgress?>([
            _sender.step(sessionId),
            _closed.future.then((_) => null),
            _abandoned.future.then((_) => null),
            _detached.future.then((_) => null),
            _originalSent.future.then((_) => null),
          ]);
          if (_isInterrupted || step == null) break;
          switch (step) {
            case PayjoinCheckedProposal proposal:
              _markDelivered(sessionId);
              _repository.writeValue(sessionId, PayjoinSendValues.proposalAt, DateTime.now().toIso8601String());
              stage.value = PayjoinSendStage.receiverAddedInput;
              return PayjoinSendProposal(sessionId, proposal);
            case PayjoinSendFallback(:final reason):
              return _afterRefusal(sessionId, reason, isOriginalOnNode);
            case PayjoinSendWaiting():
              _markDelivered(sessionId);
              if (stage.value != PayjoinSendStage.receiverSilent) stage.value = PayjoinSendStage.waitingForReceiver;
          }
        } on NoOhttpRelayAvailableException catch (e) {
          // Relays can be down for a moment; keep trying until patience runs out.
          lastError = e;
        } catch (e) {
          if (_originalDelivered) return _afterRefusal(sessionId, e, isOriginalOnNode);
          lastError = e;
          break;
        }
        await Future.any([
          Future<void>.delayed(pollInterval),
          _abandoned.future,
          _closed.future,
          _detached.future,
          _originalSent.future,
        ]);
      }
      if (_originalSent.isCompleted) {
        _closeSession(sessionId, originalShared: false);
        return PayjoinSendOriginalSent(sessionId);
      }
      if (_detached.isCompleted) return _leave(sessionId);
      if (_closed.isCompleted) {
        _closeSession(sessionId, originalShared: _originalDelivered);
        return PayjoinSendClosed(sessionId);
      }
      if (_abandoned.isCompleted) break;
      switch (await _ask(PayjoinSendStage.serverUnreachable)) {
        case _Choice.retry:
          stage.value = PayjoinSendStage.contactingReceiver;
          continue;
        case _Choice.detach:
          return _leave(sessionId);
        case _Choice.close:
          _closeSession(sessionId, originalShared: false);
          return PayjoinSendClosed(sessionId);
        case _Choice.send:
          break;
      }
      break;
    }
    _sender.cancel(sessionId);
    return PayjoinSendFallsBack(
      sessionId,
      _abandoned.isCompleted ? 'sent without waiting for the receiver' : lastError,
    );
  }

  /// The receiver has the Original and may broadcast it, so this waits for
  /// the sender's choice while watching the node for it.
  Future<PayjoinSendOutcome> _afterRefusal(
    String sessionId,
    Object reason,
    Future<bool> Function()? isOriginalOnNode,
  ) async {
    _markDelivered(sessionId);
    final choice = _ask(PayjoinSendStage.cannotJoin);
    var chosen = false;
    unawaited(choice.then((_) => chosen = true));
    while (!chosen) {
      if (isOriginalOnNode != null && await _safely(isOriginalOnNode)) {
        _choose(_Choice.close);
        _closeSession(sessionId, originalShared: false);
        return PayjoinSendOriginalSent(sessionId);
      }
      await Future.any([Future<void>.delayed(pollInterval), choice]);
    }
    switch (await choice) {
      case _Choice.close:
        _closeSession(sessionId);
        return PayjoinSendClosed(sessionId);
      case _Choice.detach:
        return _leave(sessionId);
      case _Choice.send || _Choice.retry:
    }
    return PayjoinSendFallsBack(sessionId, reason);
  }

  static Future<bool> _safely(Future<bool> Function() check) async {
    try {
      return await check();
    } catch (_) {
      return false;
    }
  }

  void dispose() {
    stage.dispose();
    deadline.dispose();
  }
}

enum _Choice { send, retry, close, detach }
