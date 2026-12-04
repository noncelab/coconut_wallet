import 'dart:async';

import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/payjoin_receive_signing.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/payjoin_receive_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_receiver.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_config.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:coconut_wallet/services/security/hot_wallet_signing_service.dart';
import 'package:flutter/foundation.dart';

/// 지갑 상세에 보이는 이 지갑의 페이조인 상태
class PayjoinWalletStatusViewModel extends ChangeNotifier with PayjoinReceiveSigning {
  PayjoinWalletStatusViewModel({
    required int walletId,
    required PayjoinSessionManager sessions,
    required WalletProvider wallets,
    Listenable? walletUpdates,
    HotWalletSigningService? signer,
  }) : _walletId = walletId,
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

  String? _receiveSessionId;
  String? _interruptedSendId;
  Timer? _ticker;
  bool _disposed = false;

  /// 받는 중이면 그 단계, 아니면 null
  PayjoinReceivePhase? get receivePhase => switch (_receiveSessionId) {
    final id? => switch (_sessions.receiveProgress(id)) {
      PayjoinReceiveNeedsSignature() => PayjoinReceivePhase.needsSignature,
      PayjoinReceiveProposalSent() => PayjoinReceivePhase.processing,
      _ => null,
    },
    null => null,
  };

  Duration get signRemaining {
    final id = _receiveSessionId;
    final requestedAt = id == null ? null : _sessions.signatureRequestedAt(id);
    return requestedAt == null
        ? PayjoinConfig.proposalTimeout
        : payjoinWaitRemaining(since: requestedAt, now: DateTime.now());
  }

  @override
  WalletItemBase? get signingWallet {
    for (final wallet in _wallets.walletItemList) {
      if (wallet.id == _walletId) return wallet;
    }
    return null;
  }

  @override
  String? get psbtToSign => switch (_receiveSessionId) {
    final id? => switch (_sessions.receiveProgress(id)) {
      PayjoinReceiveNeedsSignature(:final psbtToSign) => psbtToSign,
      _ => null,
    },
    null => null,
  };

  @override
  HotWalletSigningService get signingService => _signer;

  @override
  Future<void> submitSigned(String signedPsbt) async {
    final id = _receiveSessionId;
    if (id != null) await _sessions.submitSignedProposal(id, signedPsbt);
  }

  @override
  void notifySigningChanged() => _notify();

  /// 카드를 넘겨 다른 지갑을 볼 때
  void focus(int walletId) {
    if (_walletId == walletId) return;
    _walletId = walletId;
    _refresh();
  }

  bool get hasInterruptedSend => _interruptedSendId != null;

  Future<void> stopReceive() async {
    final id = _receiveSessionId;
    if (id != null) await _sessions.stopReceive(id);
  }

  void _refresh() {
    if (_disposed) return;
    _receiveSessionId = _sessions.receiveInProgress(_walletId);
    _interruptedSendId = _sessions.interruptedSend(_walletId);
    if (receivePhase == PayjoinReceivePhase.needsSignature) {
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
