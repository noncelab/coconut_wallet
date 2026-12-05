import 'dart:async';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/payjoin_session_repository.dart';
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
/// in the foreground: receive sessions poll the directory every few seconds
/// and pick up where their event log left off after a restart. A send session
/// still open when the app starts lost the screen that was driving it; it is
/// closed without sending, and the receiver may still send its Original.
class PayjoinSessionManager extends ChangeNotifier {
  PayjoinSessionManager({
    required PayjoinSessionRepository sessions,
    required WalletProvider wallets,
    required NodeProvider node,
    DateTime Function()? now,
  }) : _sessions = sessions,
       _wallets = wallets,
       _node = node,
       _now = now ?? DateTime.now,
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

  /// 열린 받기 세션이 예약해 둔 내 코인
  Set<String> reservedUtxoIds(int walletId) => {
    for (final session in _sessions.openSessions(role: PayjoinRole.receive, walletId: walletId))
      if (_sessions.readValue(session.id, PayjoinReceiveValues.reservedUtxoId) case final utxoId?) utxoId,
  };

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

  /// Stops the receive session that reserved [utxoId] of [walletId].
  Future<void> stopReceiveReserving(int walletId, String utxoId) async {
    for (final session in _sessions.openSessions(role: PayjoinRole.receive, walletId: walletId)) {
      if (_sessions.readValue(session.id, PayjoinReceiveValues.reservedUtxoId) == utxoId) {
        await stopReceive(session.id);
      }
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

  void _onSynced() {
    if (!_synced) {
      _synced = true;
      closeOrphanedPayjoinSends(
        _sessions,
        PayjoinSender(store: _sessions, relays: _relays),
        now: _now(),
        only: _orphanedSendIds,
      );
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
    if (open.isEmpty) {
      _stopPolling();
      return;
    }
    final walletIds = {for (final wallet in _wallets.walletItemList) wallet.id};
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
