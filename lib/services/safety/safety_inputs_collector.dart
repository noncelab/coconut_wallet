import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/safety/safety_incident.dart';
import 'package:coconut_wallet/model/safety/safety_inputs.dart';
import 'package:coconut_wallet/model/safety/safety_state.dart';
import 'package:coconut_wallet/model/safety/wallet_health_report.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/multisig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/converter/transaction.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/realm_manager.dart';
import 'package:coconut_wallet/services/safety/wallet_verification.dart';
import 'package:coconut_wallet/utils/wallet_util.dart';

class SafetyInputsCollector {
  SafetyInputsCollector({
    required WalletProvider walletProvider,
    required NodeProvider nodeProvider,
    required AuthProvider authProvider,
    required ConnectivityProvider connectivityProvider,
    required RealmManager realmManager,
  }) : _wallets = walletProvider,
       _node = nodeProvider,
       _auth = authProvider,
       _connectivity = connectivityProvider,
       _realm = realmManager;

  final WalletProvider _wallets;
  final NodeProvider _node;
  final AuthProvider _auth;
  final ConnectivityProvider _connectivity;
  final RealmManager _realm;

  SafetyInputs collect({
    required SafetyState state,
    required DateTime now,
    AppUpdateStatus appUpdate = AppUpdateStatus.unknown,
    ServerCertObservation? serverCert,
    bool yubikeyLockOn = false,
    bool yubikeySubscriptionExpired = false,
  }) {
    _realm.realm.refresh();
    final connected = _node.isConnected && _connectivity.isInternetOn;
    var tagCount = 0;
    var memoCount = 0;
    final snapshots = <SafetyWalletSnapshot>[];
    // 주소 → 그 주소를 가진 앱 지갑(없으면 null). 어느 지갑의 거래에서 찾든 같으므로 지갑을 넘어 결과를 모은다
    final otherWalletOwner = <String, int?>{};
    for (final wallet in _wallets.walletItemList) {
      final id = wallet.id;
      final listed = _wallets.getTransactionRecordList(id);
      final listedTxids = {for (final tx in listed) tx.transactionHash};
      // 대체 표시가 남은 채로 실제 확정된 원거래도 본다. 확정돼도 replaceByTransactionHash가 지워지지 않아(transaction_repository.dart:256)
      // 목록 조회(:24)에서 빠지기 때문(리뷰 R3)
      final records = [
        ...listed,
        for (final row in _realm.realm.query<RealmTransaction>(
          r'walletId == $0 AND replaceByTransactionHash != null AND blockHeight > 0',
          [id],
        ))
          if (!listedTxids.contains(row.transactionHash)) mapRealmTransactionToTransaction(row),
      ];
      final replacedTxids = {
        for (final row in _realm.realm.query<RealmTransaction>(
          r'walletId == $0 AND replaceByTransactionHash != null AND (blockHeight = 0 OR blockHeight = null)',
          [id],
        ))
          row.transactionHash,
      };
      final utxos = _wallets.getUtxoList(id);
      final pendingSpentBy = {
        for (final utxo in utxos)
          if (utxo.status == UtxoStatus.outgoing && utxo.spentByTransactionHash != null) utxo.spentByTransactionHash!,
      };
      final baseline = state.baselines[id];
      final ownReceive = <String, bool>{};
      final receivedByAddress = <String, Set<String>>{};
      final txs = <SafetyTx>[];
      for (final tx in records) {
        final receiveOutputs = <String>{};
        for (final output in tx.outputAddressList) {
          if (output.amount > 0 &&
              ownReceive.putIfAbsent(
                output.address,
                () => _wallets.containsAddress(id, output.address, isChange: false),
              )) {
            receiveOutputs.add(output.address);
            receivedByAddress.putIfAbsent(output.address, () => {}).add(tx.transactionHash);
          }
        }
        // 출금 감지 후보만 본다(기준점이 이미 아는 옛 거래는 다시 판정하지 않는다). 주소마다 모든 지갑을 찾으므로 결과를 모은다
        final outgoing = tx.transactionType == TransactionType.sent || pendingSpentBy.contains(tx.transactionHash);
        // 첫 기준점을 잡을 때는 주소 없는 출력을 금액과 관계없이 외부로 센다. 1.1 이하가 P2PK 등을 ('', 0)으로 저장했기 때문이다.
        // 그래야 최근 출금이 검토 목록에서 빠지지 않는다(R2-B1). 기준점 뒤 새 사건은 결정 #1대로 0원 출력을 무시한다
        final paid = tx.outputAddressList.where(
          (output) => output.amount > 0 || (baseline == null && output.address.isEmpty),
        );
        final paysOwnWallet =
            outgoing &&
            !(baseline?.knows(tx.transactionHash, tx.blockHeight) ?? false) &&
            paid.isNotEmpty &&
            paid.every((output) {
              final owner = otherWalletOwner.putIfAbsent(
                output.address,
                () => _wallets.findWalletIdContainingAddress(output.address),
              );
              return owner != null;
            });
        txs.add((
          txid: tx.transactionHash,
          type: tx.transactionType,
          blockHeight: tx.blockHeight,
          amount: tx.amount,
          timestamp: tx.timestamp,
          createdAt: tx.createdAt,
          ownReceiveOutputs: receiveOutputs,
          paysOwnWallet: paysOwnWallet,
        ));
      }
      final currentTxids = txs.map((tx) => tx.txid).toSet();
      final trackedTxStates = <String, IncidentTxState>{};
      for (final incident in state.incidents.where((incident) => incident.walletId == id)) {
        if (!currentTxids.contains(incident.txid)) {
          final row = _wallets.getTransactionRecord(id, incident.txid);
          trackedTxStates[incident.txid] =
              row == null
                  ? IncidentTxState.dropped
                  : row.blockHeight > 0
                  ? IncidentTxState.confirmed
                  : IncidentTxState.replaced;
        }
      }
      final unspentAddresses = utxos.where((utxo) => utxo.status != UtxoStatus.outgoing).map((u) => u.to).toSet();
      final byHash = {for (final tx in records) tx.transactionHash: tx};
      final update = _node.state.registeredWallets[id];
      snapshots.add(
        SafetyWalletSnapshot(
          id: id,
          kind: _kind(wallet),
          balanceSats: _wallets.getWalletBalance(id).total,
          isSettled:
              connected &&
              _node.currentBlockHeight > 0 &&
              update != null &&
              update.subscription == WalletSyncState.completed &&
              update.balance == WalletSyncState.completed &&
              update.transaction == WalletSyncState.completed &&
              update.utxo == WalletSyncState.completed,
          lastResyncAt: _node.getLastResyncTimestamp(id),
          txs: txs,
          replacedTxids: replacedTxids,
          pendingSpentByTxids: pendingSpentBy,
          trackedTxStates: trackedTxStates,
          backupVerified: wallet.hotWalletMetadata?.backupVerified ?? false,
          passphraseOnSigning: wallet.hotWalletMetadata?.enterPassphraseWhenSigning ?? false,
          hasMfp: !isWalletWithoutMfp(wallet),
          descriptorHash: WalletVerification.descriptorHash(wallet.descriptor),
          multisigConfig: wallet is MultisigWalletItem ? _multisigConfig(wallet) : null,
          reusedAddressesWithUtxo: [
            for (final entry in receivedByAddress.entries)
              if (entry.value.length >= 2 && unspentAddresses.contains(entry.key)) entry.key,
          ]..sort(),
          unlockedDustUtxoIds: [
            for (final utxo in utxos)
              if (utxo.status != UtxoStatus.locked &&
                  utxo.status != UtxoStatus.outgoing &&
                  _wallets.isUtxoSuspicious(utxo, byHash[utxo.transactionHash]))
                utxo.utxoId,
          ]..sort(),
          hasReceiveHistory: txs.any((tx) => tx.type == TransactionType.received),
          hasUtxoHistory: utxos.isNotEmpty || receivedByAddress.isNotEmpty,
        ),
      );
      tagCount += _wallets.getUtxoTags(id).fold<int>(0, (sum, tag) => sum + tag.utxoIdList.length);
      memoCount += _wallets.getAllTransactionMemos(id).where((memo) => memo.memo.isNotEmpty).length;
    }
    return SafetyInputs(
      now: now,
      wallets: snapshots,
      state: state,
      appLockEnabled: _auth.isAuthEnabled,
      yubikeyLockOn: yubikeyLockOn,
      yubikeySubscriptionExpired: yubikeySubscriptionExpired,
      appUpdate: appUpdate,
      serverCert: serverCert,
      isConnected: connected,
      currentBlockHeight: _node.currentBlockHeight,
      labelTagCount: tagCount,
      labelMemoCount: memoCount,
    );
  }

  SafetyWalletKind _kind(WalletItemBase wallet) {
    if (wallet.hasLocalKey) return SafetyWalletKind.hot;
    return switch (wallet.walletType) {
      WalletType.singleSignature => SafetyWalletKind.watchOnly,
      WalletType.multiSignature => SafetyWalletKind.multisig,
      WalletType.taproot => SafetyWalletKind.taproot,
    };
  }

  MultisigConfigStatus _multisigConfig(MultisigWalletItem wallet) {
    final signers = wallet.signerBsmsList;
    if (signers.length < 2 ||
        wallet.requiredSignatureCount < 1 ||
        wallet.requiredSignatureCount > signers.length ||
        wallet.signers.length != signers.length ||
        signers.any((s) => s.fingerprint.isEmpty || s.derivationPath.isEmpty || s.extendedKey.isEmpty)) {
      return MultisigConfigStatus.incomplete;
    }
    try {
      final rebuilt = MultisignatureVault.fromKeyStoreList(
        signers.map((signer) => KeyStore.fromSignerBsms(signer.getSignerBsms())).toList(),
        wallet.requiredSignatureCount,
      );
      return rebuilt.getAddress(0) == wallet.walletBase.getAddress(0)
          ? MultisigConfigStatus.complete
          : MultisigConfigStatus.mismatch;
    } catch (_) {
      return MultisigConfigStatus.incomplete;
    }
  }
}
