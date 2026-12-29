import 'dart:async';

import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/payjoin_receive_signing.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/payjoin_receive_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_receiver.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_config.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_original_broadcaster.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_signer.dart';
import 'package:coconut_wallet/services/security/hot_wallet_signing_service.dart';
import 'package:flutter/foundation.dart';

/// 지갑 상세에 보이는 이 지갑의 페이조인 상태
class PayjoinWalletStatusViewModel extends ChangeNotifier {
  PayjoinWalletStatusViewModel({
    required int walletId,
    required PayjoinSessionManager sessions,
    required WalletProvider wallets,
    Listenable? walletUpdates,
    PayjoinOriginalBroadcaster? originalBroadcaster,
    HotWalletSigningService? signer,
  }) : _walletId = walletId,
       _originalBroadcaster = originalBroadcaster,
       _sessions = sessions,
       _wallets = wallets,
       _walletUpdates = walletUpdates,
       _signer = signer ?? HotWalletSigningService() {
    _sessions.addListener(_refresh);
    _wallets.addListener(_refresh);
    _walletUpdates?.addListener(_refresh);
    _refresh();
  }

  int _walletId;
  final PayjoinSessionManager _sessions;
  final WalletProvider _wallets;

  /// 동기화로 코인이 바뀔 때
  final Listenable? _walletUpdates;
  final HotWalletSigningService _signer;
  final PayjoinOriginalBroadcaster? _originalBroadcaster;

  final Map<String, PayjoinReceiveEntry> _receives = {};
  List<String> _receiveIds = const [];
  List<String> _interruptedSendIds = const [];
  final Map<String, PayjoinSendEntry> _sends = {};
  List<String> _sendIds = const [];
  final Set<String> _sendingOriginals = {};
  Timer? _ticker;
  bool _disposed = false;

  /// 서명이나 전송을 기다리는 받기, 서명 기한이 먼저 끝나는 순
  List<PayjoinReceiveEntry> get receives => [for (final id in _receiveIds) _receives[id]!];

  /// 받는 사람이 아직 보낼 수 있는 중단된 보내기
  List<String> get interruptedSends => _interruptedSendIds;

  /// 화면을 닫아 받는 사람을 기다리는 보내기, 서명이 필요한 것부터
  List<PayjoinSendEntry> get sends => [for (final id in _sendIds) _sends[id]!];

  bool get hasAny => _receiveIds.isNotEmpty || _interruptedSendIds.isNotEmpty || _sendIds.isNotEmpty;

  WalletItemBase? get _wallet {
    for (final wallet in _wallets.walletItemList) {
      if (wallet.id == _walletId) return wallet;
    }
    return null;
  }

  /// 카드를 넘겨 다른 지갑을 볼 때
  void focus(int walletId) {
    if (_walletId == walletId) return;
    _walletId = walletId;
    _receives.clear();
    _sends.clear();
    _refresh();
  }

  bool isSendingOriginal(String sessionId) => _sendingOriginals.contains(sessionId);

  /// 중단된 보내기 [sessionId]의 처음 서명한 거래를 지금 보낸다, 보내지 못하면 false
  Future<bool> sendInterruptedOriginal(String sessionId) async {
    final broadcaster = _originalBroadcaster;
    if (broadcaster == null || _sendingOriginals.contains(sessionId)) return false;
    final original = _sessions.interruptedOriginal(sessionId);
    if (original == null) return false;
    final walletId = _walletId;
    _sendingOriginals.add(sessionId);
    _notify();
    try {
      return await broadcaster.send(original, walletId: walletId);
    } finally {
      _sendingOriginals.remove(sessionId);
      _refresh();
    }
  }

  void _refresh() {
    if (_disposed) return;
    _receiveIds = _sessions.receivesInProgress(_walletId);
    _receives.removeWhere((id, _) => !_receiveIds.contains(id));
    for (final id in _receiveIds) {
      _receives.putIfAbsent(id, () => PayjoinReceiveEntry._(id, this));
    }
    _interruptedSendIds = _sessions.interruptedSends(_walletId);
    _sendIds = _sessions.pendingSends(_walletId);
    _sends.removeWhere((id, _) => !_sendIds.contains(id));
    for (final id in _sendIds) {
      _sends.putIfAbsent(id, () => PayjoinSendEntry._(id, this));
    }
    if (_receives.values.any((entry) => entry.phase == PayjoinReceivePhase.needsSignature) ||
        _sends.values.any((entry) => entry.needsSignature)) {
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => _notify());
    } else {
      _ticker?.cancel();
      _ticker = null;
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    _sessions.removeListener(_refresh);
    _wallets.removeListener(_refresh);
    _walletUpdates?.removeListener(_refresh);
    super.dispose();
  }
}

/// 지갑 상세에 보이는 받기 한 건
class PayjoinReceiveEntry with PayjoinReceiveSigning {
  PayjoinReceiveEntry._(this.sessionId, this._owner);

  final String sessionId;
  final PayjoinWalletStatusViewModel _owner;

  PayjoinReceivePhase? get phase => switch (_owner._sessions.receiveProgress(sessionId)) {
    PayjoinReceiveNeedsSignature() => PayjoinReceivePhase.needsSignature,
    PayjoinReceiveProposalSent() => PayjoinReceivePhase.processing,
    _ => null,
  };

  Duration get signRemaining {
    final requestedAt = _owner._sessions.signatureRequestedAt(sessionId);
    return requestedAt == null
        ? PayjoinConfig.proposalTimeout
        : payjoinWaitRemaining(since: requestedAt, now: DateTime.now());
  }

  @override
  WalletItemBase? get signingWallet => _owner._wallet;

  @override
  String? get psbtToSign => switch (_owner._sessions.receiveProgress(sessionId)) {
    PayjoinReceiveNeedsSignature(:final psbtToSign) => psbtToSign,
    _ => null,
  };

  @override
  HotWalletSigningService get signingService => _owner._signer;

  @override
  Future<void> submitSigned(String signedPsbt) => _owner._sessions.submitSignedProposal(sessionId, signedPsbt);

  @override
  void notifySigningChanged() => _owner._notify();

  Future<void> stop() => _owner._sessions.stopReceive(sessionId);
}

/// 지갑 상세에 보이는, 화면을 닫아 받는 사람을 기다리는 보내기 한 건
class PayjoinSendEntry {
  PayjoinSendEntry._(this.sessionId, this._owner);

  final String sessionId;
  final PayjoinWalletStatusViewModel _owner;

  /// 받는 사람이 코인을 더해 내 서명을 기다린다
  bool get needsSignature => _owner._sessions.sendNeedsSignature(sessionId);

  /// 받는 사람이 처음 서명한 거래를 보내기까지 남은 시간
  Duration get signRemaining {
    final proposalAt = _owner._sessions.sendProposalAt(sessionId);
    return proposalAt == null
        ? PayjoinConfig.proposalTimeout
        : payjoinWaitRemaining(since: proposalAt, now: DateTime.now());
  }

  bool get canSign => needsSignature && signRemaining > Duration.zero;

  /// 비밀번호를 저장한 핫월렛이라 서명을 묻지 않고 보내기만 누른다
  bool get sendsWithoutAsking {
    final wallet = _owner._wallet;
    return wallet != null && payjoinSignerOf(wallet) == PayjoinSigner.hotWallet;
  }

  Future<void> stop() => _owner._sessions.stopSend(sessionId);
}
