import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/payjoin_session_repository.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_psbt.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_receiver.dart';
import 'package:coconut_wallet/services/security/hot_wallet_signing_service.dart';
import 'package:convert/convert.dart';

/// Session value keys the wallet keeps beside a receive session.
abstract final class PayjoinReceiveValues {
  /// The coin the receiver added to the proposal, locked until the session
  /// settles.
  static const reservedUtxoId = 'reservedUtxoId';
}

/// Answers a receive session's questions from one wallet's own data.
///
/// Only single-signature P2WPKH wallets take part. A hot wallet that keeps
/// its passphrase signs its input at once while the app has no lock; a
/// watch-only wallet, a hot wallet that asks for its passphrase, or any hot
/// wallet behind the app lock returns no signature and leaves the session
/// waiting for the user.
class WalletPayjoinReceiver implements PayjoinReceiverWallet {
  WalletPayjoinReceiver({
    required this.walletId,
    required this.sessionId,
    required WalletProvider wallets,
    required NodeProvider node,
    required PayjoinSessionRepository sessions,
    HotWalletSigningService? signer,
    bool Function()? isAppLocked,
  }) : _wallets = wallets,
       _node = node,
       _sessions = sessions,
       _signer = signer ?? HotWalletSigningService(),
       _isAppLocked = isAppLocked ?? _appLockFromPrefs;

  final int walletId;
  final String sessionId;
  final WalletProvider _wallets;
  final NodeProvider _node;
  final PayjoinSessionRepository _sessions;
  final HotWalletSigningService _signer;
  final bool Function() _isAppLocked;

  static bool _appLockFromPrefs() => SharedPrefsRepository().getBool(SharedPrefKeys.kIsSetPin);

  @override
  bool isOwnedOutpoint(String txid, int vout) => _wallets.getUtxoState(walletId, getUtxoId(txid, vout)) != null;

  @override
  bool isOwnedScript(Uint8List scriptPubKey) {
    // ScriptPublicKey.parse reads a length-prefixed script, as in a
    // serialized output; payjoin hands over the bare script.
    final address = ScriptPublicKey.parse(_lengthPrefixed(scriptPubKey)).getAddress();
    return _wallets.containsAddress(walletId, address);
  }

  @override
  bool markInputSeen(String txid, int vout) => _sessions.markInputSeen('$txid:$vout', sessionId: sessionId);

  @override
  List<PayjoinCandidateInput> candidateInputs() => [
    for (final utxo in _wallets.getUtxoListByStatus(walletId, UtxoStatus.unspent))
      if (utxo.blockHeight > 0)
        PayjoinCandidateInput(
          txid: utxo.transactionHash,
          vout: utxo.index,
          amountSats: utxo.amount,
          scriptPubKey: Uint8List.fromList(
            hex.decode(TransactionOutput.forPayment(utxo.amount, utxo.to).scriptPubKey.rawSerialize()),
          ),
        ),
  ];

  @override
  Future<void> reserveInput(String txid, int vout) async {
    final utxoId = getUtxoId(txid, vout);
    _sessions.writeValue(sessionId, PayjoinReceiveValues.reservedUtxoId, utxoId);
    await _wallets.lockUtxo(walletId, utxoId);
  }

  @override
  String withOwnDerivations(String psbt) {
    final wallet = _wallets.getWalletById(walletId).walletBase;
    if (wallet is! SingleSignatureWallet) return psbt;
    return addOwnDerivations(
      psbt,
      wallet: wallet,
      derivationPathOf: (address) => _wallets.derivationPathOf(walletId, address),
    );
  }

  @override
  Future<String?> signProposal(String psbt) async {
    final walletItem = _wallets.getWalletById(walletId);
    final metadata = walletItem.hotWalletMetadata;
    if (metadata == null ||
        metadata.enterPassphraseWhenSigning ||
        walletItem.walletBase is! SingleSignatureWallet ||
        _isAppLocked()) {
      return null;
    }
    return signReceiverProposal(walletItem, psbt, signer: _signer);
  }

  @override
  Future<List<PayjoinWalletTransaction>> transactionsPayingTo(String address) async {
    final startedAt = _sessions.find(sessionId)?.createdAt;
    final found = <PayjoinWalletTransaction>[];
    for (final record in _wallets.getTransactionRecordList(walletId)) {
      if (startedAt != null && record.createdAt.isBefore(startedAt)) continue;
      if (!record.outputAddressList.any((output) => output.address == address)) continue;
      final result = await _node.getTransaction(record.transactionHash);
      if (result.isFailure || result.value.isEmpty) continue;
      found.add(
        PayjoinWalletTransaction(
          txid: record.transactionHash,
          rawTx: Uint8List.fromList(hex.decode(result.value)),
          isConfirmed: record.blockHeight > 0,
        ),
      );
    }
    return found;
  }

  @override
  Future<void> broadcast(Uint8List rawTx) async {
    final result = await _node.broadcast(Transaction.parse(hex.encode(rawTx)), walletId: walletId);
    if (result.isFailure) throw result.error;
  }

  /// Unlocks the coin this session reserved, when the session ended without
  /// spending it.
  Future<void> releaseReservedInput() async {
    final utxoId = _sessions.readValue(sessionId, PayjoinReceiveValues.reservedUtxoId);
    if (utxoId == null) return;
    final utxo = _wallets.getUtxoState(walletId, utxoId);
    if (utxo != null && utxo.status == UtxoStatus.locked) {
      await _wallets.toggleUtxoLockStatus(walletId, utxoId);
    }
  }
}

/// Signs and finalizes the receiver's inputs of a proposal with [walletItem]'s
/// own key, the way a receive session expects them. [passphrase] is the one
/// the user typed, for a wallet that keeps none.
Future<String> signReceiverProposal(
  WalletItemBase walletItem,
  String psbt, {
  Uint8List? passphrase,
  HotWalletSigningService? signer,
}) {
  final metadata = walletItem.hotWalletMetadata;
  final wallet = walletItem.walletBase;
  if (metadata == null || wallet is! SingleSignatureWallet) {
    throw StateError('Only a hot single-signature wallet signs a payjoin proposal');
  }
  return (signer ?? HotWalletSigningService()).signAndFinalize(
    (
      storageKey: metadata.secureStorageKey,
      passphrase: passphrase,
      addressTypeName: wallet.addressType.name,
      accountIndex: metadata.accountIndex,
      expectedExtendedPublicKey: wallet.keyStore.extendedPublicKey.serialize(),
      unsignedPsbt: psbt,
    ),
    allowFinalizedForeignInputs: true,
    keepDerivations: false,
    verifyForeignInputs: false,
  );
}

String _lengthPrefixed(Uint8List script) {
  if (script.length >= 0xfd) throw ArgumentError.value(script.length, 'script', 'too long for an output script');
  return hex.encode([script.length, ...script]);
}
