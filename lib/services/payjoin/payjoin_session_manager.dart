import 'dart:async';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/payjoin_session_repository.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/services/payjoin/ohttp_relay_pool.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_config.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_receiver.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_send_attempt.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_sender.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_wallet_adapter.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:flutter/widgets.dart';
import 'package:uuid/uuid.dart';

/// Keeps the app's payjoin sessions moving.
///
/// The app has no background execution, so sessions advance only while it is
/// in the foreground: receive sessions, and send sessions whose screen was
/// closed, poll the directory every few seconds and pick up where their event
/// log left off after a restart. A send session still open when the app
/// starts lost the screen that was driving it; it keeps waiting here.
class PayjoinSessionManager extends ChangeNotifier {
  PayjoinSessionManager({
    required PayjoinSessionRepository sessions,
    required WalletProvider wallets,
    required NodeProvider node,
    DateTime Function()? now,
    PayjoinSender? sender,
    Future<bool> Function(String txHash)? isOnNode,
  }) : _sessions = sessions,
       _wallets = wallets,
       _node = node,
       _now = now ?? DateTime.now,
       _senderOverride = sender,
       _isOnNodeOverride = isOnNode,
       _orphanedSendIds = {for (final session in sessions.openSessions(role: PayjoinRole.send)) session.id} {
    _syncSubscription = node.syncStateStream.listen((state) {
      if (state == NodeSyncState.completed) _onSynced();
    });
    _lifecycle = AppLifecycleListener(onResume: _startPolling, onPause: _stopPolling);
  }

  final PayjoinSessionRepository _sessions;
  final WalletProvider _wallets;
  final NodeProvider _node;
  final DateTime Function() _now;

  /// 앱이 시작될 때 이미 열려 있던 보내기 세션
  final Set<String> _orphanedSendIds;
  late final StreamSubscription<NodeSyncState> _syncSubscription;
  late final AppLifecycleListener _lifecycle;
  late final OhttpRelayPool _relays = OhttpRelayPool(PayjoinConfig.current.ohttpRelayUrls);
  final PayjoinSender? _senderOverride;
  late final PayjoinSender _sender = _senderOverride ?? PayjoinSender(store: _sessions, relays: _relays);
  final Future<bool> Function(String txHash)? _isOnNodeOverride;

  /// 보내기 화면이 진행하고 있는 보내기 세션, 여기서는 진행하지 않는다
  final Set<String> _attachedSends = {};

  /// 사용자가 그만둔 보내기 세션, 늦게 온 응답을 버린다
  final Set<String> _stoppedSends = {};

  final Map<String, PayjoinReceiveProgress> _progress = {};
  final Map<String, Object> _errors = {};
  final Set<String> _stepping = {};
  Timer? _timer;
  bool _synced = false;

  PayjoinReceiver get _receiver => PayjoinReceiver(
    store: _sessions,
    relays: _relays,
    directoryUrls: PayjoinConfig.current.directoryUrls,
    directoryCertificate: PayjoinConfig.current.directoryCertificate,
  )..onTransitionError = (sessionId, error) => Logger.error('Payjoin receive $sessionId refused: $error');

  PayjoinReceiveProgress? receiveProgress(String sessionId) => _progress[sessionId];

  Object? receiveError(String sessionId) => _errors[sessionId];

  /// 보낸 사람의 거래가 와서 서명을 기다리기 시작한 때
  DateTime? signatureRequestedAt(String sessionId) =>
      DateTime.tryParse(_sessions.readValue(sessionId, _signatureRequestedAtKey) ?? '');

  /// 보낸 사람의 거래가 와서 서명이나 전송을 기다리는 [walletId]의 받기 세션, 서명 기한이 먼저 끝나는 순
  List<String> receivesInProgress(int walletId) {
    final signing = <(String, DateTime)>[];
    final processing = <String>[];
    for (final session in _sessions.openSessions(role: PayjoinRole.receive, walletId: walletId)) {
      switch (_progress[session.id]) {
        case PayjoinReceiveNeedsSignature():
          signing.add((session.id, signatureRequestedAt(session.id) ?? _now()));
        case PayjoinReceiveProposalSent():
          processing.add(session.id);
        default:
      }
    }
    signing.sort((a, b) => a.$2.compareTo(b.$2));
    return [for (final (id, _) in signing) id, ...processing];
  }

  /// 보내기 화면이 세션을 닫아 지갑 상세의 상태를 다시 봐야 할 때
  void sendSessionsChanged() => notifyListeners();

  /// 받는 사람이 아직 보낼 수 있는 [walletId]의 중단된 보내기 세션들
  List<String> interruptedSends(int walletId) => interruptedPayjoinSends(
    _sessions,
    walletId,
    now: _now(),
    spendableUtxoIds: {
      for (final status in [UtxoStatus.unspent, UtxoStatus.locked])
        for (final utxo in _wallets.getUtxoListByStatus(walletId, status)) utxo.utxoId,
    },
  );

  /// 중단된 보내기 세션 [sessionId]의 처음 서명한 거래
  Transaction? interruptedOriginal(String sessionId) {
    final hex = _sessions.readValue(sessionId, PayjoinSendValues.originalTx);
    if (hex == null) return null;
    try {
      return Transaction.parse(hex);
    } catch (_) {
      return null;
    }
  }

  /// The open receive session for [address], so the receive screen reuses
  /// it instead of opening another.
  String? openReceiveSession(int walletId, String address) {
    for (final session in _sessions.openSessions(role: PayjoinRole.receive, walletId: walletId)) {
      if (_sessions.readValue(session.id, _addressKey) == address) return session.id;
    }
    return null;
  }

  String pjUri(String sessionId) => _receiver.pjUri(sessionId);

  /// 열린 받기 세션이 예약해 둔 내 코인과, 화면을 닫은 보내기 세션이 잠근 내 코인
  Set<String> reservedUtxoIds(int walletId) => {
    for (final session in _sessions.openSessions(role: PayjoinRole.receive, walletId: walletId))
      if (_sessions.readValue(session.id, PayjoinReceiveValues.reservedUtxoId) case final utxoId?) utxoId,
    for (final session in _sessions.openSessions(role: PayjoinRole.send, walletId: walletId)) ..._lockedBy(session.id),
  };

  /// [utxoIds]를 쓰고 있는 페이조인이 보내기인지 받기인지
  Set<PayjoinRole> reservingRoles(int walletId, Iterable<String> utxoIds) => {
    for (final session in _sessions.openSessions(role: PayjoinRole.receive, walletId: walletId))
      if (utxoIds.contains(_sessions.readValue(session.id, PayjoinReceiveValues.reservedUtxoId))) PayjoinRole.receive,
    for (final session in _sessions.openSessions(role: PayjoinRole.send, walletId: walletId))
      if (_lockedBy(session.id).any(utxoIds.contains)) PayjoinRole.send,
  };

  /// 화면을 닫아 앱이 받는 사람을 기다리는 [walletId]의 보내기 세션, 서명이 필요한 것부터
  List<String> pendingSends(int walletId) {
    final signing = <(String, DateTime)>[];
    final waiting = <String>[];
    for (final session in _sessions.openSessions(role: PayjoinRole.send, walletId: walletId)) {
      if (!_isDetached(session.id) || _attachedSends.contains(session.id)) continue;
      if (sendProposalAt(session.id) case final at?) {
        signing.add((session.id, at));
      } else {
        waiting.add(session.id);
      }
    }
    signing.sort((a, b) => a.$2.compareTo(b.$2));
    return [for (final (id, _) in signing) id, ...waiting];
  }

  /// 받는 사람의 제안이 온 때
  DateTime? sendProposalAt(String sessionId) =>
      DateTime.tryParse(_sessions.readValue(sessionId, PayjoinSendValues.proposalAt) ?? '');

  bool sendNeedsSignature(String sessionId) => sendProposalAt(sessionId) != null;

  /// 보내기 세션 [sessionId]에 온 받는 사람의 제안, payjoin이 검사한 것
  ///
  /// 세션 기록을 다시 읽어 얻으므로 서버에 묻지 않는다
  Future<PayjoinCheckedProposal?> sendProposal(String sessionId) async {
    try {
      final progress = await _sender.step(sessionId);
      return progress is PayjoinCheckedProposal ? progress : null;
    } catch (e) {
      Logger.error('Payjoin send $sessionId: reading the proposal failed: $e');
      return null;
    }
  }

  /// 보내기 화면이 세션 [sessionId]를 진행하기 시작한다. 화면을 닫아 잠근 코인을 푼다
  Future<void> attachSend(String sessionId) async {
    _attachedSends.add(sessionId);
    while (!_stepping.add(sessionId)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    try {
      await _releaseSendLocks(sessionId);
    } finally {
      _stepping.remove(sessionId);
    }
    notifyListeners();
  }

  /// 보내기 화면이 세션 [sessionId]를 닫지 않고 떠났다. 받는 사람을 계속 기다리고, 그동안 입력 코인을 잠근다
  Future<void> detachSend(String sessionId) async {
    _attachedSends.remove(sessionId);
    final session = _sessions.find(sessionId);
    if (session != null && !session.isClosed) {
      _sessions.writeValue(sessionId, PayjoinSendValues.detachedAt, _now().toIso8601String());
      await _lockSendInputs(session);
    }
    notifyListeners();
    _startPolling();
  }

  /// 기다리던 보내기 세션 [sessionId]를 그만둔다. 받는 사람이 처음 서명한 거래를 받았으면 중단으로 남긴다
  ///
  /// 거래를 전달한 뒤에는 서버 응답을 기다리지 않는다
  Future<void> stopSend(String sessionId) async {
    var stepping = _stepping.add(sessionId);
    while (!stepping && !_isDelivered(sessionId)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      stepping = _stepping.add(sessionId);
    }
    try {
      final session = _sessions.find(sessionId);
      if (session == null || session.isClosed) return;
      _stoppedSends.add(sessionId);
      _sender.cancel(sessionId);
      await _closeSend(sessionId, interrupted: _isDelivered(sessionId));
      Logger.log('Payjoin send $sessionId stopped by the sender');
    } finally {
      if (stepping) _stepping.remove(sessionId);
      notifyListeners();
    }
  }

  /// Opens a receive session paying [address] and returns its id.
  Future<String> startReceive({required int walletId, required String address, int? amountSats}) async {
    final sessionId = const Uuid().v4();
    // A poll must not step the session before its first event is saved
    _stepping.add(sessionId);
    _sessions.create(id: sessionId, walletId: walletId, role: PayjoinRole.receive);
    _sessions.writeValue(sessionId, _addressKey, address);
    try {
      await _receiver.begin(
        sessionId: sessionId,
        address: address,
        amountSats: amountSats,
        expiry: PayjoinConfig.sessionExpiry,
      );
    } catch (_) {
      _sessions.markClosed(sessionId);
      rethrow;
    } finally {
      _stepping.remove(sessionId);
    }
    _progress[sessionId] = const PayjoinReceiveWaiting();
    notifyListeners();
    _startPolling();
    return sessionId;
  }

  /// Ends a receive session. If the sender's Original already arrived it is
  /// broadcast, since it pays this wallet.
  Future<void> cancelReceive(String sessionId) async {
    final session = _sessions.find(sessionId);
    if (session == null || session.isClosed) return;
    final fallback = _receiver.cancel(sessionId);
    final adapter = _adapter(session);
    try {
      if (fallback != null) await adapter.broadcast(fallback);
    } finally {
      await adapter.releaseReservedInput();
      _progress[sessionId] = PayjoinReceiveClosed(fallbackBroadcast: fallback != null);
      notifyListeners();
    }
  }

  /// Gives up the payjoin and takes the sender's Original, which still pays
  /// this wallet. The session closes and its coin unlocks even when the
  /// Original cannot be sent.
  Future<void> stopReceive(String sessionId) async {
    // A poll may be stepping this session right now
    while (!_stepping.add(sessionId)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    try {
      await _stopReceive(sessionId);
    } finally {
      _stepping.remove(sessionId);
    }
    notifyListeners();
  }

  Future<void> _stopReceive(String sessionId) async {
    try {
      await cancelReceive(sessionId);
    } catch (e) {
      Logger.error('Payjoin receive $sessionId stopped, but sending the Original failed: $e');
    }
  }

  /// 보낸 사람의 거래가 아직 오지 않은 [walletId]의 받기 세션을 닫는다
  Future<void> closeWaitingReceives(int walletId) async {
    for (final session in _sessions.openSessions(role: PayjoinRole.receive, walletId: walletId)) {
      if (isPayjoinReceiveWaiting(_progress[session.id])) await stopReceive(session.id);
    }
  }

  /// Stops the receive session that reserved [utxoId] of [walletId], and the
  /// send session left waiting that locked it.
  Future<void> stopReceiveReserving(int walletId, String utxoId) async {
    for (final session in _sessions.openSessions(role: PayjoinRole.receive, walletId: walletId)) {
      if (_sessions.readValue(session.id, PayjoinReceiveValues.reservedUtxoId) == utxoId) {
        await stopReceive(session.id);
      }
    }
    for (final session in _sessions.openSessions(role: PayjoinRole.send, walletId: walletId)) {
      if (_lockedBy(session.id).contains(utxoId)) await stopSend(session.id);
    }
  }

  /// Runs a receive session on with the proposal its signing device signed,
  /// once `finalizeDeviceSignedPsbt` has finalized our input.
  Future<void> submitSignedProposal(String sessionId, String signedPsbt) async {
    final session = _sessions.find(sessionId);
    if (session == null || session.isClosed) throw StateError('payjoin receive session $sessionId is closed');
    // A poll may be stepping this session right now; two steps must not
    // interleave on one event log.
    while (!_stepping.add(sessionId)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    try {
      await _stepReceive(session, signedProposal: signedPsbt);
    } finally {
      _stepping.remove(sessionId);
    }
  }

  Future<void> _onSynced() async {
    if (!_synced) {
      _synced = true;
      for (final id in _orphanedSendIds) {
        if (_sessions.find(id)?.isClosed == false && !_isDetached(id)) await detachSend(id);
      }
    }
    _startPolling();
  }

  void _startPolling() {
    if (!_synced) return;
    _timer ??= Timer.periodic(PayjoinConfig.pollInterval, (_) => _tick());
    _tick();
  }

  void _stopPolling() {
    _timer?.cancel();
    _timer = null;
  }

  void _tick() {
    final open = _sessions.openSessions(role: PayjoinRole.receive);
    final sends = [
      for (final session in _sessions.openSessions(role: PayjoinRole.send))
        if (_isDetached(session.id) && !_attachedSends.contains(session.id)) session,
    ];
    if (open.isEmpty && sends.isEmpty) {
      _stopPolling();
      return;
    }
    final walletIds = {for (final wallet in _wallets.walletItemList) wallet.id};
    for (final session in sends) {
      if (!walletIds.contains(session.walletId)) {
        _sessions.markClosed(session.id);
        continue;
      }
      if (!_stepping.add(session.id)) continue;
      unawaited(_stepSend(session.id).whenComplete(() => _stepping.remove(session.id)));
    }
    for (final session in open) {
      if (!walletIds.contains(session.walletId)) {
        _sessions.markClosed(session.id);
        _progress.remove(session.id);
        continue;
      }
      if (!_stepping.add(session.id)) continue;
      unawaited(_stepReceive(session).whenComplete(() => _stepping.remove(session.id)));
    }
  }

  Future<void> _stepReceive(RealmPayjoinSession session, {String? signedProposal}) async {
    final sessionId = session.id;
    final adapter = _adapter(session);
    try {
      final progress = await _receiver.step(sessionId, adapter, signedProposal: signedProposal);
      _errors.remove(sessionId);
      if (progress is PayjoinReceiveProposalSent && _isProposalUnanswered(sessionId)) {
        Logger.log('Payjoin receive $sessionId: no transaction after the proposal, sending the Original');
        await _stopReceive(sessionId);
      } else if (progress is PayjoinReceiveNeedsSignature && _isSignatureOverdue(sessionId)) {
        Logger.log('Payjoin receive $sessionId: not signed in time, sending the Original');
        await _stopReceive(sessionId);
      } else {
        _progress[sessionId] = progress;
        if (progress is PayjoinReceiveClosed && progress.payjoinTxid == null) {
          await adapter.releaseReservedInput();
        }
      }
    } on NoOhttpRelayAvailableException catch (e) {
      // Relays come back; the next tick tries again.
      _errors[sessionId] = e;
      if (signedProposal != null) {
        notifyListeners();
        rethrow;
      }
    } on PayjoinNoInputToContribute catch (e) {
      // Nothing to add: take the sender's Original as is.
      Logger.log('Payjoin receive $sessionId: $e');
      await cancelReceive(sessionId);
    } catch (e, stack) {
      Logger.error('Payjoin receive $sessionId failed: $e\n$stack');
      _errors[sessionId] = e;
      if (signedProposal != null) {
        notifyListeners();
        rethrow;
      }
    }
    notifyListeners();
  }

  bool _isDetached(String sessionId) => _sessions.readValue(sessionId, PayjoinSendValues.detachedAt) != null;

  Set<String> _lockedBy(String sessionId) => {
    for (final id in (_sessions.readValue(sessionId, PayjoinSendValues.lockedUtxoIds) ?? '').split(','))
      if (id.isNotEmpty) id,
  };

  Transaction? _originalOf(String sessionId) {
    final hex = _sessions.readValue(sessionId, PayjoinSendValues.originalTx);
    if (hex == null) return null;
    try {
      return Transaction.parse(hex);
    } catch (_) {
      return null;
    }
  }

  static String _inputId(TransactionInput input) => getUtxoId(input.transactionHash, input.index);

  /// 처음 서명한 거래의 입력 중 쓸 수 있는 것을 잠그고, 잠근 것을 세션에 남긴다
  Future<void> _lockSendInputs(RealmPayjoinSession session) async {
    final original = _originalOf(session.id);
    if (original == null) return;
    final locked = _lockedBy(session.id);
    for (final input in original.inputs) {
      final utxoId = _inputId(input);
      if (_wallets.getUtxoState(session.walletId, utxoId)?.status != UtxoStatus.unspent) continue;
      await _wallets.lockUtxo(session.walletId, utxoId);
      locked.add(utxoId);
    }
    _sessions.writeValue(session.id, PayjoinSendValues.lockedUtxoIds, locked.join(','));
  }

  /// 이 세션이 잠근 코인 중 아직 잠긴 것만 푼다
  Future<void> _releaseSendLocks(String sessionId) async {
    final session = _sessions.find(sessionId);
    if (session == null) return;
    for (final utxoId in _lockedBy(sessionId)) {
      if (_wallets.getUtxoState(session.walletId, utxoId)?.status == UtxoStatus.locked) {
        await _wallets.toggleUtxoLockStatus(session.walletId, utxoId);
      }
    }
    _sessions.writeValue(sessionId, PayjoinSendValues.lockedUtxoIds, '');
  }

  Future<void> _closeSend(String sessionId, {required bool interrupted}) async {
    if (interrupted) _sessions.writeValue(sessionId, PayjoinSendValues.interruptedAt, _now().toIso8601String());
    _sessions.markClosed(sessionId);
    await _releaseSendLocks(sessionId);
  }

  Future<bool> _isOnNode(String txHash) async {
    try {
      final check = _isOnNodeOverride;
      if (check != null) return await check(txHash);
      return (await _node.getTransaction(txHash)).isSuccess;
    } catch (_) {
      return false;
    }
  }

  /// 화면을 닫은 보내기 세션을 한 번 진행한다
  Future<void> _stepSend(String sessionId) async {
    final session = _sessions.find(sessionId);
    if (session == null || session.isClosed || _attachedSends.contains(sessionId)) return;
    try {
      final original = _originalOf(sessionId);
      final spendable = {
        for (final status in [UtxoStatus.unspent, UtxoStatus.locked])
          for (final utxo in _wallets.getUtxoListByStatus(session.walletId, status)) utxo.utxoId,
      };
      if (original == null || !original.inputs.every((input) => spendable.contains(_inputId(input)))) {
        // 받는 사람이 처음 서명한 거래를 보냈거나 코인이 다른 거래에 쓰였다
        Logger.log('Payjoin send $sessionId: its coins were spent, closing');
        _sender.cancel(sessionId);
        await _closeSend(sessionId, interrupted: false);
        return;
      }
      if (sendProposalAt(sessionId) case final proposalAt?) {
        if (!hasPayjoinWaitTimedOut(since: proposalAt, now: _now())) return;
        final sent = await _isOnNode(original.transactionHash);
        if (_stoppedSends.contains(sessionId)) return;
        Logger.log('Payjoin send $sessionId: not signed in time${sent ? ', the receiver sent the Original' : ''}');
        await _closeSend(sessionId, interrupted: !sent);
        return;
      }
      final progress = await _sender.step(sessionId);
      if (_stoppedSends.contains(sessionId)) return;
      switch (progress) {
        case PayjoinCheckedProposal():
          _markSendDelivered(sessionId);
          _sessions.writeValue(sessionId, PayjoinSendValues.proposalAt, _now().toIso8601String());
        case PayjoinSendWaiting():
          _markSendDelivered(sessionId);
        case PayjoinSendFallback(:final reason):
          Logger.log('Payjoin send $sessionId: no payjoin ($reason)');
          _sender.cancel(sessionId);
          await _closeSend(sessionId, interrupted: _isDelivered(sessionId));
      }
    } on NoOhttpRelayAvailableException {
      // Relays come back; the next tick tries again.
    } catch (e) {
      Logger.error('Payjoin send $sessionId step failed: $e');
    } finally {
      notifyListeners();
    }
  }

  bool _isDelivered(String sessionId) => _sessions.readValue(sessionId, PayjoinSendValues.delivered) != null;

  void _markSendDelivered(String sessionId) {
    if (_isDelivered(sessionId)) return;
    _sessions.writeValue(sessionId, PayjoinSendValues.delivered, _now().toIso8601String());
  }

  WalletPayjoinReceiver _adapter(RealmPayjoinSession session) => WalletPayjoinReceiver(
    walletId: session.walletId,
    sessionId: session.id,
    wallets: _wallets,
    node: _node,
    sessions: _sessions,
  );

  static const _addressKey = 'address';
  static const _proposalSentAtKey = 'proposalSentAt';
  static const _signatureRequestedAtKey = 'signatureRequestedAt';

  /// Records when the proposal was first seen sent, and tells whether it has
  /// gone unanswered for [PayjoinConfig.proposalTimeout] since.
  bool _isProposalUnanswered(String sessionId) {
    final sentAt = DateTime.tryParse(_sessions.readValue(sessionId, _proposalSentAtKey) ?? '');
    if (sentAt == null) {
      _sessions.writeValue(sessionId, _proposalSentAtKey, _now().toIso8601String());
      return false;
    }
    return hasPayjoinWaitTimedOut(since: sentAt, now: _now());
  }

  /// 서명을 기다리기 시작한 때를 처음 한 번 남기고, [PayjoinConfig.proposalTimeout]이 지났는지
  bool _isSignatureOverdue(String sessionId) {
    final requestedAt = signatureRequestedAt(sessionId);
    if (requestedAt == null) {
      _sessions.writeValue(sessionId, _signatureRequestedAtKey, _now().toIso8601String());
      return false;
    }
    return hasPayjoinWaitTimedOut(since: requestedAt, now: _now());
  }

  @override
  void dispose() {
    _stopPolling();
    _syncSubscription.cancel();
    _lifecycle.dispose();
    super.dispose();
  }
}

/// Whether a receive session waiting since [since] has waited past
/// [PayjoinConfig.proposalTimeout] at [now].
bool hasPayjoinWaitTimedOut({required DateTime since, required DateTime now}) =>
    now.difference(since) >= PayjoinConfig.proposalTimeout;

/// 받기 세션이 [since]부터 기다릴 때 [now]에 남은 시간
Duration payjoinWaitRemaining({required DateTime since, required DateTime now}) {
  final left = PayjoinConfig.proposalTimeout - now.difference(since);
  return left.isNegative ? Duration.zero : left;
}

/// 보낸 사람의 거래가 오기 전인 받기 세션
bool isPayjoinReceiveWaiting(PayjoinReceiveProgress? progress) => progress == null || progress is PayjoinReceiveWaiting;

/// 앱이 꺼져 남은 보내기 세션은 보내지 않고 닫는다. 받는 사람은 처음 서명한 거래를 보낼 수 있다
///
/// [only]가 있으면 그 세션만 닫는다
void closeOrphanedPayjoinSends(
  PayjoinSessionRepository sessions,
  PayjoinSender sender, {
  required DateTime now,
  Set<String>? only,
}) {
  for (final session in sessions.openSessions(role: PayjoinRole.send)) {
    if (only != null && !only.contains(session.id)) continue;
    sender.cancel(session.id);
    sessions.writeValue(session.id, PayjoinSendValues.interruptedAt, now.toIso8601String());
    sessions.markClosed(session.id);
    Logger.log('Payjoin send ${session.id} closed after restart without sending');
  }
}

/// 받는 사람이 아직 보낼 수 있는 [walletId]의 중단된 보내기 세션
///
/// 처음 서명한 거래의 입력이 모두 [spendableUtxoIds]에 남아 있을 때만 해당한다
String? interruptedPayjoinSend(
  PayjoinSessionRepository sessions,
  int walletId, {
  required DateTime now,
  required Set<String> spendableUtxoIds,
}) => interruptedPayjoinSends(sessions, walletId, now: now, spendableUtxoIds: spendableUtxoIds).firstOrNull;

/// [interruptedPayjoinSend]에 해당하는 세션 모두
List<String> interruptedPayjoinSends(
  PayjoinSessionRepository sessions,
  int walletId, {
  required DateTime now,
  required Set<String> spendableUtxoIds,
}) {
  final found = <String>[];
  for (final session in sessions.closedSessions(
    role: PayjoinRole.send,
    walletId: walletId,
    since: now.subtract(PayjoinConfig.sessionExpiry),
  )) {
    if (sessions.readValue(session.id, PayjoinSendValues.interruptedAt) == null) continue;
    final originalHex = sessions.readValue(session.id, PayjoinSendValues.originalTx);
    if (originalHex == null) continue;
    final Transaction original;
    try {
      original = Transaction.parse(originalHex);
    } catch (_) {
      continue;
    }
    if (original.inputs.every((input) => spendableUtxoIds.contains('${input.transactionHash}${input.index}'))) {
      found.add(session.id);
    }
  }
  return found;
}
