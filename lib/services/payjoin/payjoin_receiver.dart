import 'dart:math';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart' show Psbt;
import 'package:coconut_wallet/services/payjoin/ohttp_relay_pool.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_http.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_psbt.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_sender.dart' show PayjoinSessionExpired;
import 'package:coconut_wallet/services/payjoin/payjoin_session_persister.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:payjoin/http.dart' show fetchOhttpKeys;
import 'package:payjoin/payjoin.dart' as pj;

/// A spendable output the receiver may add to the sender's transaction.
class PayjoinCandidateInput {
  const PayjoinCandidateInput({
    required this.txid,
    required this.vout,
    required this.amountSats,
    required this.scriptPubKey,
  });

  final String txid;
  final int vout;
  final int amountSats;
  final Uint8List scriptPubKey;
}

/// A transaction from the wallet's history.
class PayjoinWalletTransaction {
  const PayjoinWalletTransaction({required this.txid, required this.rawTx, required this.isConfirmed});

  final String txid;
  final Uint8List rawTx;
  final bool isConfirmed;
}

/// What the receiver needs from the wallet that owns the session.
abstract class PayjoinReceiverWallet {
  bool isOwnedOutpoint(String txid, int vout);

  bool isOwnedScript(Uint8List scriptPubKey);

  /// Records the outpoint and returns whether another session's sender had
  /// offered it before. Asked again by the same session, it gives the same
  /// answer, since a session resumed after a restart repeats the check.
  bool markInputSeen(String txid, int vout);

  List<PayjoinCandidateInput> candidateInputs();

  /// Keeps the contributed input out of other spends while the session runs.
  Future<void> reserveInput(String txid, int vout);

  /// [psbt] with the wallet's key origins on its own inputs and outputs, so
  /// a signer can recognise them; see [addOwnDerivations].
  String withOwnDerivations(String psbt);

  /// Signs and finalizes the receiver's inputs of [psbt], where the sender's
  /// inputs appear finalized with their scripts from the Original and must be
  /// left alone. Returns null when the signature has to come from elsewhere
  /// (an air-gapped signer); the session then waits in its current state
  /// until [PayjoinReceiver.step] is called with the signed PSBT.
  Future<String?> signProposal(String psbt);

  /// Transactions in the wallet's own history that pay [address], limited to
  /// those the wallet first saw after the session started.
  Future<List<PayjoinWalletTransaction>> transactionsPayingTo(String address);

  Future<void> broadcast(Uint8List rawTx);
}

sealed class PayjoinReceiveProgress {
  const PayjoinReceiveProgress();
}

/// No Original from a sender yet.
class PayjoinReceiveWaiting extends PayjoinReceiveProgress {
  const PayjoinReceiveWaiting();
}

/// The proposal is ready and waits for the receiver's signature.
///
/// [psbtToSign] is what a signing device gets: the sender's inputs read as
/// final, ours carry their key origins, as do our outputs. The device signs
/// our input; the wallet finalizes it before passing it to
/// [PayjoinReceiver.step].
class PayjoinReceiveNeedsSignature extends PayjoinReceiveProgress {
  const PayjoinReceiveNeedsSignature(this.psbtToSign);

  final String psbtToSign;
}

/// The proposal is with the sender; the session watches the network for the
/// payjoin or the Original.
class PayjoinReceiveProposalSent extends PayjoinReceiveProgress {
  const PayjoinReceiveProposalSent(this.proposalTxid);

  final String? proposalTxid;
}

/// The payjoin, the Original or another spend of the sender's inputs is in
/// the mempool. The session stays open until it confirms, since until then
/// another of them can replace it.
class PayjoinReceiveSettling extends PayjoinReceiveProgress {
  const PayjoinReceiveSettling({required this.txid, required this.isPayjoin});

  final String txid;
  final bool isPayjoin;
}

/// The session is over. [txid] is the transaction that settled it, if any.
class PayjoinReceiveClosed extends PayjoinReceiveProgress {
  const PayjoinReceiveClosed({this.payjoinTxid, this.fallbackBroadcast = false});

  final String? payjoinTxid;
  final bool fallbackBroadcast;
}

/// A new receive session's URI and identity.
class PayjoinReceiveStart {
  const PayjoinReceiveStart({required this.pjUri});

  final String pjUri;
}

typedef OhttpKeysFetcher =
    Future<pj.OhttpKeys> Function({
      required String ohttpRelayUrl,
      required String directoryUrl,
      Uint8List? certificate,
    });

/// Drives the receiver side of a BIP 77 session.
///
/// The checks run in the order of payjoin-cli's receiver. Where a mobile
/// Electrum wallet cannot do what payjoin-cli does with bitcoind, it deviates:
/// it cannot `testmempoolaccept` the Original, so it assumes an interactive
/// receiver (the sender is waiting and will broadcast); ownership comes from
/// the wallet's own address and UTXO sets; seen inputs live in the app's DB.
class PayjoinReceiver {
  PayjoinReceiver({
    required PayjoinEventStore store,
    required OhttpRelayPool relays,
    required List<String> directoryUrls,
    Uint8List? directoryCertificate,
    PayjoinHttpPost? post,
    OhttpKeysFetcher? fetchKeys,
    Random? random,
  }) : _store = store,
       _relays = relays,
       _directoryUrls = List.unmodifiable(directoryUrls),
       _directoryCertificate = directoryCertificate,
       _post = post ?? postPayjoinRequest,
       _fetchKeys = fetchKeys ?? fetchOhttpKeys,
       _random = random ?? Random.secure() {
    if (_directoryUrls.isEmpty) {
      throw ArgumentError.value(directoryUrls, 'directoryUrls', 'at least one directory is required');
    }
  }

  final PayjoinEventStore _store;
  final OhttpRelayPool _relays;
  final List<String> _directoryUrls;
  final Uint8List? _directoryCertificate;
  final PayjoinHttpPost _post;
  final OhttpKeysFetcher _fetchKeys;
  final Random _random;

  /// Told about each transition payjoin refused, such as a failed check on
  /// the sender's Original, before the session replies with the error.
  void Function(String sessionId, Object error)? onTransitionError;

  /// Opens a session that receives to [address] on a directory picked at
  /// random, fetching the directory's OHTTP keys through a relay so the
  /// directory never sees this device's IP.
  Future<PayjoinReceiveStart> begin({
    required String sessionId,
    required String address,
    int? amountSats,
    required Duration expiry,
  }) async {
    final directory = _directoryUrls[_random.nextInt(_directoryUrls.length)];
    final keys = await _fetchOhttpKeys(directory);
    var builder = pj.ReceiverBuilder(
      address: address,
      directory: directory,
      ohttpKeys: keys,
    ).withExpiration(expirationSecs: expiry.inSeconds);
    if (amountSats != null) builder = builder.withAmount(amountSats: amountSats);
    final initialized = builder.build().save(persister: _persister(sessionId));
    return PayjoinReceiveStart(pjUri: initialized.pjUri().asString());
  }

  /// The session's URI, replayed from its event log.
  String pjUri(String sessionId) =>
      pj.replayReceiverEventLog(persister: _persister(sessionId)).sessionHistory().pjUri().asString();

  /// The sender's Original, once the session has one: the transaction to
  /// broadcast if the payjoin does not happen.
  Uint8List? fallbackTx(String sessionId) {
    try {
      return pj.replayReceiverEventLog(persister: _persister(sessionId)).sessionHistory().fallbackTx();
    } on pj.ReceiverReplayException {
      return null;
    }
  }

  /// Runs the session as far as it can go without waiting on anyone.
  ///
  /// [signedProposal] is the receiver-signed PSBT for a session that stopped
  /// at [PayjoinReceiveNeedsSignature].
  Future<PayjoinReceiveProgress> step(String sessionId, PayjoinReceiverWallet wallet, {String? signedProposal}) async {
    final persister = _persister(sessionId);
    // Each transition is saved before the next one runs, so a failure part
    // way leaves a session that resumes from the last saved state. A
    // replyable error is itself a state, handled on the next pass.
    for (var guard = 0; guard < 32; guard++) {
      final pj.ReceiveSession state;
      final pj.PjUri uri;
      try {
        final replay = pj.replayReceiverEventLog(persister: persister);
        state = replay.state();
        // The directory is part of the session's URI, so a session resumed
        // after a restart stays on it even if the configured list changed.
        uri = replay.sessionHistory().pjUri();
      } on pj.ReceiverReplayException catch (e) {
        persister.close();
        if (e.isExpired()) return const PayjoinReceiveClosed();
        rethrow;
      }
      try {
        final next = await _advance(state, uri, persister, wallet, signedProposal);
        if (next != null) return next;
      } on PayjoinSessionExpired {
        final fallback = _cancel(state, persister);
        if (fallback == null) return const PayjoinReceiveClosed();
        try {
          await wallet.broadcast(fallback);
          return const PayjoinReceiveClosed(fallbackBroadcast: true);
        } catch (e) {
          Logger.error('Payjoin receive $sessionId expired, but sending the Original failed: $e');
          return const PayjoinReceiveClosed();
        }
      } on pj.ReceiverPersistedException catch (e) {
        // The transition recorded its failure; replaying picks up the
        // resulting state (an error to reply with, or a closed session).
        onTransitionError?.call(sessionId, e);
        continue;
      }
    }
    throw StateError('payjoin receive session $sessionId did not settle');
  }

  /// Ends the session; returns the sender's Original if it should be
  /// broadcast instead of the payjoin.
  Uint8List? cancel(String sessionId) {
    final persister = _persister(sessionId);
    try {
      final state = pj.replayReceiverEventLog(persister: persister).state();
      return _cancel(state, persister);
    } on pj.ReceiverReplayException {
      persister.close();
      return null;
    }
  }

  /// Returns the next progress to report, or null to keep advancing.
  Future<PayjoinReceiveProgress?> _advance(
    pj.ReceiveSession state,
    pj.PjUri uri,
    StoredReceiverSessionPersister persister,
    PayjoinReceiverWallet wallet,
    String? signedProposal,
  ) async {
    final directory = uri.pjEndpoint();
    switch (state) {
      case pj.InitializedReceiveSession(:final inner):
        final (body, ctx) = await postViaRelay<pj.ClientResponse>(
          _relays,
          directory,
          (relay) => _relayRequest(() => inner.createPollRequest(ohttpRelay: relay)),
          _post,
        );
        final outcome = inner.processResponse(body: body, ctx: ctx).save(persister: persister);
        return outcome is pj.StasisInitializedTransitionOutcome ? const PayjoinReceiveWaiting() : null;

      case pj.UncheckedOriginalPayloadReceiveSession(:final inner):
        inner.assumeInteractiveReceiver().save(persister: persister);
        return null;

      case pj.MaybeInputsOwnedReceiveSession(:final inner):
        final marked = [
          for (final item in inner.inputsOwnedChecklist())
            item.mark(result: wallet.isOwnedOutpoint(item.value().txid, item.value().vout)),
        ];
        inner.applyInputsOwnedChecklist(markedChecklist: marked).save(persister: persister);
        return null;

      case pj.MaybeInputsSeenReceiveSession(:final inner):
        final marked = [
          for (final item in inner.inputsSeenChecklist())
            item.mark(result: wallet.markInputSeen(item.value().txid, item.value().vout)),
        ];
        inner.applyInputsSeenChecklist(markedChecklist: marked).save(persister: persister);
        return null;

      case pj.OutputsUnknownReceiveSession(:final inner):
        final marked = [
          for (final item in inner.outputsOwnedChecklist()) item.mark(result: wallet.isOwnedScript(item.value())),
        ];
        inner.applyOutputsOwnedChecklist(markedChecklist: marked).save(persister: persister);
        return null;

      case pj.WantsOutputsReceiveSession(:final inner):
        inner.commitOutputs().save(persister: persister);
        return null;

      case pj.WantsInputsReceiveSession(:final inner):
        final candidates = wallet.candidateInputs();
        if (candidates.isEmpty) throw const PayjoinNoInputToContribute();
        final selected = inner.tryPreservingPrivacy(candidateInputs: candidates.map(payjoinInputPair).toList());
        final outpoint = selected.outpoint();
        inner.contributeInputs(replacementInputs: [selected]).commitInputs().save(persister: persister);
        await wallet.reserveInput(outpoint.txid, outpoint.vout);
        return null;

      case pj.WantsFeeRangeReceiveSession(:final inner):
        // 내 입력 수수료율은 보낸 사람의 minfeerate 기준
        inner.applyFeeRange(minFeeRateSatPerVb: 0, maxEffectiveFeeRateSatPerVb: null).save(persister: persister);
        return null;

      case pj.ProvisionalProposalReceiveSession(:final inner):
        final original = fallbackTx(persister.sessionId)!;
        final toSign = wallet.withOwnDerivations(withCounterpartyInputsFinal(inner.psbtToSign(), original));
        final signed = signedProposal ?? await wallet.signProposal(toSign);
        if (signed == null) return PayjoinReceiveNeedsSignature(toSign);
        inner
            .finalizeSignedProposal(signedPsbt: withoutCounterpartyFinals(signed, original))
            .save(persister: persister);
        return null;

      case pj.PayjoinProposalReceiveSession(:final inner):
        _store.writeValue(
          persister.sessionId,
          _proposalTxidKey,
          Psbt.parse(inner.psbt()).unsignedTransaction!.transactionHash,
        );
        final (body, ctx) = await postViaRelay<pj.ClientResponse>(
          _relays,
          directory,
          (relay) => _relayRequest(() => inner.createPostRequest(ohttpRelay: relay)),
          _post,
        );
        inner.processResponse(body: body, ohttpContext: ctx).save(persister: persister);
        return null;

      case pj.HasReplyableExceptionReceiveSession(:final inner):
        final (body, ctx) = await postViaRelay<pj.ClientResponse>(
          _relays,
          directory,
          (relay) => _relayRequest(() => inner.createErrorRequest(ohttpRelay: relay)),
          _post,
        );
        inner.processErrorResponse(body: body, ohttpContext: ctx).save(persister: persister);
        return null;

      case pj.MonitorReceiveSession(:final inner):
        return _monitor(inner, uri.address(), persister, wallet);

      case pj.ReceiverPendingFallbackReceiveSession(:final inner):
        // The sender's Original is a valid transaction to us. Broadcasting it
        // settles the transfer the sender already committed to.
        await wallet.broadcast(inner.fallbackTx());
        inner.close().save(persister: persister);
        return const PayjoinReceiveClosed(fallbackBroadcast: true);

      case pj.ClosedReceiveSession():
        persister.close();
        return const PayjoinReceiveClosed();

      default:
        throw StateError('unexpected receive state $state');
    }
  }

  Future<PayjoinReceiveProgress?> _monitor(
    pj.Monitor monitor,
    String address,
    StoredReceiverSessionPersister persister,
    PayjoinReceiverWallet wallet,
  ) async {
    // The payjoin and the Original both pay this session's address, so
    // whichever one settles shows up in the wallet's own history. Asking a
    // server for either txid before then would tell it which transaction
    // this wallet expects.
    PayjoinReceiveSettling? inMempool;
    for (final tx in await wallet.transactionsPayingTo(address)) {
      final resolution = monitor.classifyTx(tx: tx.rawTx);
      if (resolution == null) continue;
      final isPayjoin = resolution.resolvedBy() == pj.ResolvedBy.payjoin;
      // Closing is final, and an unconfirmed transaction can still be
      // replaced by the other one, so only a confirmed one closes.
      if (!tx.isConfirmed) {
        inMempool ??= PayjoinReceiveSettling(txid: tx.txid, isPayjoin: isPayjoin);
        continue;
      }
      monitor.closeSession(resolution: resolution).save(persister: persister);
      persister.close();
      return PayjoinReceiveClosed(payjoinTxid: isPayjoin ? tx.txid : null);
    }
    return inMempool ?? PayjoinReceiveProposalSent(_proposalTxid(persister));
  }

  String? _proposalTxid(StoredReceiverSessionPersister persister) =>
      _store.readValue(persister.sessionId, _proposalTxidKey);

  /// The txid of the payjoin this session proposed, once it has posted one.
  String? proposalTxid(String sessionId) => _store.readValue(sessionId, _proposalTxidKey);

  Uint8List? _cancel(pj.ReceiveSession state, StoredReceiverSessionPersister persister) {
    final pj.CancelTransition? transition = switch (state) {
      pj.InitializedReceiveSession(:final inner) => inner.cancel(),
      pj.UncheckedOriginalPayloadReceiveSession(:final inner) => inner.cancel(),
      pj.MaybeInputsOwnedReceiveSession(:final inner) => inner.cancel(),
      pj.MaybeInputsSeenReceiveSession(:final inner) => inner.cancel(),
      pj.OutputsUnknownReceiveSession(:final inner) => inner.cancel(),
      pj.WantsOutputsReceiveSession(:final inner) => inner.cancel(),
      pj.WantsInputsReceiveSession(:final inner) => inner.cancel(),
      pj.WantsFeeRangeReceiveSession(:final inner) => inner.cancel(),
      pj.ProvisionalProposalReceiveSession(:final inner) => inner.cancel(),
      pj.PayjoinProposalReceiveSession(:final inner) => inner.cancel(),
      pj.MonitorReceiveSession(:final inner) => inner.cancel(),
      pj.HasReplyableExceptionReceiveSession(:final inner) => inner.cancel(),
      _ => null,
    };
    final pending = switch (state) {
      pj.ReceiverPendingFallbackReceiveSession(:final inner) => inner,
      _ => transition?.save(persister: persister),
    };
    if (pending == null) {
      persister.close();
      return null;
    }
    final tx = pending.fallbackTx();
    pending.close().save(persister: persister);
    return tx;
  }

  Future<pj.OhttpKeys> _fetchOhttpKeys(String directory) async {
    Object? lastError;
    for (var relay = _relays.choose(directory); relay != null; relay = _relays.choose(directory)) {
      try {
        return await _fetchKeys(ohttpRelayUrl: relay, directoryUrl: directory, certificate: _directoryCertificate);
      } catch (e) {
        lastError = e;
        _relays.markFailed(relay);
      }
    }
    _relays.clearFailed();
    throw NoOhttpRelayAvailableException(lastError);
  }

  StoredReceiverSessionPersister _persister(String sessionId) => StoredReceiverSessionPersister(_store, sessionId);
}

/// [pjUri] with [amountSats] set, for a receiver who enters an amount after
/// the session started.
String payjoinUriWithAmount(String pjUri, int? amountSats) {
  if (amountSats == null) return pjUri;
  return pj.Uri.parse(uri: pjUri).checkPjSupported().setAmountSats(amountSats: amountSats).asString();
}

const _proposalTxidKey = 'proposalTxid';

class PayjoinNoInputToContribute implements Exception {
  const PayjoinNoInputToContribute();

  @override
  String toString() => 'No confirmed P2WPKH coin to add to the payjoin';
}

RelayRequest<pj.ClientResponse> _relayRequest(pj.RequestResponse Function() build) {
  final pj.RequestResponse request;
  try {
    request = build();
  } on pj.ReceiverCreateRequestException catch (e) {
    if (e.isExpired()) throw PayjoinSessionExpired(e);
    rethrow;
  }
  return RelayRequest(
    url: request.request.url,
    body: request.request.body,
    contentType: request.request.contentType,
    context: request.clientResponse,
  );
}

/// [input] as payjoin takes it. Throws [pj.InputPairException] for a coin
/// that is not P2WPKH, the only kind a payjoin wallet here holds.
@visibleForTesting
pj.InputPair payjoinInputPair(PayjoinCandidateInput input) => pj.InputPair.newP2wpkh(
  txout: pj.TxOut(valueSat: input.amountSats, scriptPubkey: input.scriptPubKey),
  outpoint: pj.OutPoint(txid: input.txid, vout: input.vout),
);
