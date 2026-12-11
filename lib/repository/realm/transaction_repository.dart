import 'package:coconut_lib/coconut_lib.dart' as lib;
import 'package:coconut_wallet/model/error/app_error.dart';
import 'package:coconut_wallet/model/node/cpfp_history.dart';
import 'package:coconut_wallet/model/node/rbf_history.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/providers/node_provider/transaction/rbf_service.dart';
import 'package:coconut_wallet/repository/realm/base_repository.dart';
import 'package:coconut_wallet/repository/realm/converter/transaction.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:coconut_wallet/services/model/response/fetch_transaction_response.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:realm/realm.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:tuple/tuple.dart';

class TransactionRepository extends BaseRepository {
  TransactionRepository(super._realmManager);

  /// 거래 객체 전체를 변환하지 않고 지갑 사용 이력의 존재만 확인한다.
  bool hasTransactionHistory(int walletId) => realm.query<RealmTransaction>('walletId == $walletId').isNotEmpty;

  /// walletId 로 트랜잭션 목록 조회, rbf/cpfp 내역 미포함
  List<TransactionRecord> getTransactionRecordList(int walletId) => _transactionRecordList(walletId);

  /// 목록 전체에 블록 시각 검증 여부를 붙인다(내보내기용). 높이별 블록 시각을 한 번에 읽고,
  /// 판정은 [getTransactionRecord]와 같은 변환기가 한다.
  List<TransactionRecord> getTransactionRecordListWithBlockTimes(int walletId) =>
      _transactionRecordList(walletId, withBlockTimes: true);

  /// RBF로 대체됐다고 표시된 거래의 해시(목록 조회에서는 빠진다). 내보내기가 같은 계정의 다른 지갑에
  /// 승인 대기로 남은 같은 거래를 빼는 데 쓴다
  Set<String> getReplacedTransactionHashes(int walletId) =>
      realm
          .query<RealmTransaction>(r'walletId == $0 AND replaceByTransactionHash != null', [walletId])
          .map((tx) => tx.transactionHash)
          .toSet();

  List<TransactionRecord> _transactionRecordList(int walletId, {bool withBlockTimes = false}) {
    final transactions = realm.query<RealmTransaction>(
      'walletId == $walletId AND replaceByTransactionHash == null SORT(timestamp DESC)',
    );

    if (transactions.isEmpty) return [];
    List<TransactionRecord> result = [];

    final unconfirmed = transactions.query('blockHeight = 0 SORT(createdAt DESC)');
    final confirmed = transactions.query('blockHeight != 0 SORT(timestamp DESC, createdAt DESC)');

    // 트랜잭션 해시와 메모에 대한 매핑을 생성
    final transactionMemos = realm.query<RealmTransactionMemo>('walletId == $walletId');
    final transactionMemoMap = {for (var txMemo in transactionMemos) txMemo.transactionHash: txMemo.memo};

    final blockTimes =
        withBlockTimes
            ? {
              for (final block in realm.query<RealmBlockTimestamp>(r'blockHeight IN $0', [
                confirmed.map((t) => t.blockHeight).toSet(),
              ]))
                block.blockHeight: block.timestamp,
            }
            : const <int, DateTime>{};

    for (var t in unconfirmed) {
      result.add(mapRealmTransactionToTransaction(t, memo: transactionMemoMap[t.transactionHash]));
    }
    for (var t in confirmed) {
      result.add(
        mapRealmTransactionToTransaction(
          t,
          memo: transactionMemoMap[t.transactionHash],
          verifiedBlockTime: blockTimes[t.blockHeight],
        ),
      );
    }

    return result;
  }

  List<TransactionRecord> getUnconfirmedTransactionRecordList(int walletId, {bool excludeReplaced = false}) {
    RealmResults<RealmTransaction>? realmTxs;
    if (excludeReplaced) {
      realmTxs = realm.query<RealmTransaction>(
        'walletId == $walletId AND (blockHeight = 0 OR blockHeight = null) AND replaceByTransactionHash == null SORT(createdAt DESC)',
      );
    } else {
      realmTxs = realm.query<RealmTransaction>(
        'walletId == $walletId AND (blockHeight = 0 OR blockHeight = null) SORT(createdAt DESC)',
      );
    }

    if (realmTxs.isEmpty) return [];
    List<TransactionRecord> result = [];

    for (var t in realmTxs) {
      result.add(mapRealmTransactionToTransaction(t));
    }

    return result;
  }

  List<RealmTransaction> getRealmTransactionListByHashes(int walletId, Set<String> transactionHashes) {
    return realm.query<RealmTransaction>(r'walletId == $0 AND transactionHash IN $1', [
      walletId,
      transactionHashes,
    ]).toList();
  }

  /// [transactionHashes] 중 기록된 거래를 해시별로 돌려준다
  Map<String, TransactionRecord> getTransactionRecordMapByHashes(int walletId, Set<String> transactionHashes) => {
    for (final tx in getRealmTransactionListByHashes(walletId, transactionHashes))
      tx.transactionHash: mapRealmTransactionToTransaction(tx),
  };

  List<TransactionRecord> getTransactionRecordListAfterBlockHeight(int walletId, int blockHeight) {
    final realmTxs = realm.query<RealmTransaction>(
      'walletId == $walletId AND blockHeight >= $blockHeight SORT(createdAt DESC)',
    );
    if (realmTxs.isEmpty) return [];
    List<TransactionRecord> result = [];

    for (var t in realmTxs) {
      result.add(mapRealmTransactionToTransaction(t));
    }

    return result;
  }

  List<TransactionRecord> getTransactionRecordListWithDateRange(int walletId, Tuple2<DateTime, DateTime> dateRange) {
    final rawStart = dateRange.item1.isBefore(dateRange.item2) ? dateRange.item1 : dateRange.item2;
    final rawEnd = dateRange.item2.isAfter(dateRange.item1) ? dateRange.item2 : dateRange.item1;

    final realmTxs = realm.query<RealmTransaction>(
      r'walletId == $0 AND timestamp >= $1 AND timestamp <= $2 AND replaceByTransactionHash == null SORT(createdAt DESC)',
      [walletId, rawStart, rawEnd],
    );
    if (realmTxs.isEmpty) return [];
    List<TransactionRecord> result = [];

    for (var t in realmTxs) {
      result.add(mapRealmTransactionToTransaction(t));
    }

    return result;
  }

  /// walletId, transactionHash 로 조회된 transaction 의 메모 변경
  Result<TransactionRecord> updateTransactionMemo(int walletId, String txHash, String memo) {
    final realmMemo = realm.find<RealmTransactionMemo>(getTransactionMemoId(txHash, walletId));
    return handleRealm<TransactionRecord>(() {
      // 메모 업데이트 또는 생성
      if (realmMemo == null) {
        realm.write(() {
          realm.add(generateRealmTransactionMemo(txHash, walletId, memo));
        });
      } else {
        realm.write(() {
          realmMemo.memo = memo;
        });
      }

      // 트랜잭션 레코드 조회 및 반환
      final txRecord = getTransactionRecord(walletId, txHash);
      if (txRecord == null) {
        throw ErrorCodes.realmNotFound;
      }

      return txRecord;
    });
  }

  /// walletId 로 모든 트랜잭션 메모 조회
  List<RealmTransactionMemo> getAllTransactionMemos(int walletId) {
    return realm.query<RealmTransactionMemo>('walletId == $walletId').toList();
  }

  Result<void> addAllTransactionMemos(int walletId, Map<String, String> txMemos) {
    if (txMemos.isEmpty) return Result.success(null);
    return handleRealm<void>(() {
      final existingMemos = realm.query<RealmTransactionMemo>('walletId == $walletId');
      final existingMemoMap = {for (var m in existingMemos) m.transactionHash: m};

      realm.write(() {
        for (final entry in txMemos.entries) {
          final txHash = entry.key;
          final memo = entry.value;
          final existing = existingMemoMap[txHash];
          if (existing == null) {
            realm.add(generateRealmTransactionMemo(txHash, walletId, memo));
          } else {
            existing.memo = memo;
          }
        }
      });
    });
  }

  /// 트랜잭션 상태 업데이트
  Future<void> updateTransactionStates(
    int walletId,
    List<String> txsToUpdate,
    List<String> txsToDelete,
    Map<String, FetchTransactionResponse> fetchedTxMap,
    Map<int, BlockTimestamp> blockTimestampMap,
  ) async {
    final realmWalletBase = realm.find<RealmWalletBase>(walletId);
    if (realmWalletBase == null) {
      throw StateError('[updateTransactionStates] Wallet not found');
    }

    RealmResults<RealmTransaction>? txsToDeleteRealm;
    RealmResults<RealmTransaction>? txsToUpdateRealm;

    if (txsToDelete.isNotEmpty) {
      txsToDeleteRealm = realm.query<RealmTransaction>('walletId == $walletId AND transactionHash IN \$0', [
        txsToDelete,
      ]);
    }

    if (txsToUpdate.isNotEmpty) {
      txsToUpdateRealm = realm.query<RealmTransaction>('walletId == $walletId AND transactionHash IN \$0', [
        txsToUpdate,
      ]);
    }

    await realm.writeAsync(() {
      // 1. 삭제할 트랜잭션 처리
      if (txsToDeleteRealm != null && txsToDeleteRealm.isNotEmpty) {
        realm.deleteMany(txsToDeleteRealm);
      }

      // 2. 업데이트할 트랜잭션 처리
      if (txsToUpdateRealm != null && txsToUpdateRealm.isNotEmpty) {
        for (final tx in txsToUpdateRealm) {
          final fetchedTx = fetchedTxMap[tx.transactionHash]!;
          tx.blockHeight = fetchedTx.height;
          tx.timestamp = blockTimestampMap[fetchedTx.height]!.timestamp;
          if (fetchedTx.height > 0) realm.add(RealmBlockTimestamp(fetchedTx.height, tx.timestamp), update: true);
        }
      }
    });
  }

  /// 확인된 트랜잭션 해시 목록 가져오기
  Set<String> getExistingConfirmedTxHashes(int walletId) {
    final realmTxs = realm.query<RealmTransaction>('walletId == $walletId AND blockHeight > 0');
    return realmTxs.map((tx) => tx.transactionHash).toSet();
  }

  /// 모든 트랜잭션 추가
  Future<void> addAllTransactions(int walletId, List<TransactionRecord> txList) async {
    final realmWalletBase = realm.find<RealmWalletBase>(walletId);
    if (realmWalletBase == null) {
      throw StateError('[addAllTransactions] Wallet not found');
    }

    // 기존 트랜잭션 정보 맵 조회
    // final existingTxs = realm.query<RealmTransaction>('walletId == $walletId');
    // final existingTxMap = {for (var tx in existingTxs) tx.transactionHash: tx};
    final existingTxHashes = txList.map((tx) => tx.transactionHash).toSet();
    final existingTxs = realm.query<RealmTransaction>(r'walletId == $0 AND transactionHash IN $1', [
      walletId,
      existingTxHashes,
    ]);
    final existingTxMap = {for (var tx in existingTxs) tx.transactionHash: tx};

    // 새 트랜잭션과 업데이트할 트랜잭션을 분리
    List<RealmTransaction> newTxsToAdd = [];
    List<MapEntry<RealmTransaction, TransactionRecord>> txsToUpdate = [];

    for (var tx in txList) {
      final existingTx = existingTxMap[tx.transactionHash];

      if (existingTx == null) {
        newTxsToAdd.add(
          mapTransactionToRealmTransaction(tx, walletId, getRealmTransactionId(walletId, tx.transactionHash)),
        );
      } else if (existingTx.blockHeight == 0 && tx.blockHeight > 0) {
        // 미확인 -> 확인 상태로 변경된 트랜잭션 - 업데이트
        txsToUpdate.add(MapEntry(existingTx, tx));
      }
      // 이미 확인된 트랜잭션이거나 여전히 미확인 상태인 트랜잭션은 무시
    }

    await realm.writeAsync(() {
      for (final tx in txList) {
        _rememberBlockTime(tx);
      }
      // 새 트랜잭션 추가
      if (newTxsToAdd.isNotEmpty) {
        realm.addAll<RealmTransaction>(newTxsToAdd);
      }
      for (final tx in txList) {
        UtxoRepository.clearTxSendStateInWrite(realm, walletId, tx.transactionHash, finalSpend: tx.blockHeight > 0);
      }
      final confirmed = txList.where((tx) => tx.blockHeight > 0).map((tx) => tx.transactionHash);
      UtxoRepository.clearUnusedBroadcasts(realm, walletId, confirmed);

      // 기존 미확인 트랜잭션 업데이트
      for (var entry in txsToUpdate) {
        final existingTx = entry.key;
        final newTx = entry.value;

        existingTx.blockHeight = newTx.blockHeight;
        existingTx.timestamp = newTx.timestamp;
      }
    });
  }

  /// 해당 지갑에 존재하는 트랜잭션 해시 set 조회
  Set<String> getConfirmedTransactionHashSet(int walletId) {
    return realm
        .query<RealmTransaction>('walletId == $walletId AND blockHeight > 0')
        .map((tx) => tx.transactionHash)
        .toSet();
  }

  Set<int> missingBlockTimestampHeights(Set<int> walletIds, {Set<int>? heights}) {
    if (walletIds.isEmpty) return {};
    realm.refresh();
    final confirmed = realm.query<RealmTransaction>(
      heights == null
          ? r'walletId IN $0 AND blockHeight > 0 DISTINCT(blockHeight)'
          : r'walletId IN $0 AND blockHeight > 0 AND blockHeight IN $1 DISTINCT(blockHeight)',
      [walletIds, if (heights != null) heights],
    );
    final missing = confirmed.map((tx) => tx.blockHeight).toSet();
    if (missing.isNotEmpty) {
      final cached = realm.query<RealmBlockTimestamp>(r'blockHeight IN $0', [missing]);
      missing.removeAll(cached.map((block) => block.blockHeight));
    }
    return missing;
  }

  /// Apply a fetched header only to transactions still confirmed at that height.
  /// A newer header saved by regular sync while the request was in flight wins.
  Future<void> backfillBlockTimestamps(Map<int, BlockTimestamp> blocks, Set<int> walletIds) async {
    if (blocks.isEmpty || walletIds.isEmpty) return;
    await realm.writeAsync(() {
      final rows = realm.query<RealmTransaction>(r'walletId IN $0 AND blockHeight IN $1', [
        walletIds,
        blocks.keys.toSet(),
      ]);
      for (final tx in rows) {
        final block = blocks[tx.blockHeight]!;
        if (block.height != tx.blockHeight || block.height <= 0) continue;
        final known = realm.find<RealmBlockTimestamp>(tx.blockHeight);
        if (known != null && !known.timestamp.isAtSameMomentAs(block.timestamp)) continue;
        if (known == null) realm.add(RealmBlockTimestamp(block.height, block.timestamp));
        if (!tx.timestamp.isAtSameMomentAs(block.timestamp)) tx.timestamp = block.timestamp;
      }
    });
  }

  /// 특정 트랜잭션 조회
  TransactionRecord? getTransactionRecord(int walletId, String transactionHash) {
    final realmTransaction =
        realm.query<RealmTransaction>(r'walletId == $0 AND transactionHash == $1', [
          walletId,
          transactionHash,
        ]).firstOrNull;

    if (realmTransaction == null) {
      return null;
    }

    final realmTransactionMemo = realm.find<RealmTransactionMemo>(getTransactionMemoId(transactionHash, walletId));

    if (realmTransaction.blockHeight == 0) {
      final realmRbfHistoryList = getRbfHistoryList(walletId, transactionHash);
      final realmCpfpHistory = getCpfpHistory(walletId, transactionHash);

      return mapRealmTransactionToTransaction(
        realmTransaction,
        realmRbfHistoryList: realmRbfHistoryList,
        realmCpfpHistory: realmCpfpHistory,
        memo: realmTransactionMemo?.memo,
      );
    }

    return mapRealmTransactionToTransaction(
      realmTransaction,
      memo: realmTransactionMemo?.memo,
      verifiedBlockTime: realm.find<RealmBlockTimestamp>(realmTransaction.blockHeight)?.timestamp,
    );
  }

  bool hasTransactionConfirmed(int walletId, String transactionHash) {
    final realmTransaction =
        realm.query<RealmTransaction>(r'walletId == $0 AND transactionHash == $1', [
          walletId,
          transactionHash,
        ]).firstOrNull;

    if (realmTransaction == null) {
      return false;
    }

    return realmTransaction.blockHeight > 0;
  }

  /// RBF 내역을 일괄 저장합니다.
  ///
  /// 중복 체크를 수행하여 이미 저장된 내역은 다시 저장하지 않습니다.
  void addAllRbfHistory(List<RbfHistory> rbfHistoryList) {
    if (rbfHistoryList.isEmpty) return;

    try {
      // 중복 체크를 위한 기존 ID 목록 생성
      final existingIds = <int>{};
      final idsToAdd = rbfHistoryList.map((dto) => dto.id).toList();
      final existingRbfHistory = realm.query<RealmRbfHistory>(r'id IN $0', [idsToAdd]);

      if (existingRbfHistory.isNotEmpty) {
        existingIds.addAll(existingRbfHistory.map((rbf) => rbf.id));
      }

      // 새로 추가할 RBF 내역 생성
      final newRbfHistories =
          rbfHistoryList
              .where((dto) => !existingIds.contains(dto.id))
              .map((dto) => mapRbfHistoryToRealmRbfHistory(dto))
              .toList();

      // 일괄 저장
      if (newRbfHistories.isNotEmpty) {
        realm.write(() {
          realm.addAll<RealmRbfHistory>(newRbfHistories);
        });
      }
    } catch (e, stackTrace) {
      Logger.error('addAllRbfHistory error: $e');
      Logger.error('stackTrace: $stackTrace');
    }
  }

  /// CPFP 내역을 일괄 저장합니다.
  ///
  /// 중복 체크를 수행하여 이미 저장된 내역은 다시 저장하지 않습니다.
  void addAllCpfpHistory(List<CpfpHistory> cpfpHistoryList) {
    if (cpfpHistoryList.isEmpty) return;

    // 중복 체크를 위한 기존 ID 목록 생성
    final existingIds = <int>{};
    final idsToAdd = cpfpHistoryList.map((dto) => dto.id).toList();
    final existingCpfpHistory = realm.query<RealmCpfpHistory>(r'id IN $0', [idsToAdd]);

    if (existingCpfpHistory.isNotEmpty) {
      existingIds.addAll(existingCpfpHistory.map((cpfp) => cpfp.id));
    }

    // 새로 추가할 CPFP 내역 생성
    final newCpfpHistories =
        cpfpHistoryList
            .where((dto) => !existingIds.contains(dto.id))
            .map((dto) => mapCpfpHistoryToRealmCpfpHistory(dto))
            .toList();

    // 일괄 저장
    if (newCpfpHistories.isNotEmpty) {
      realm.write(() {
        realm.addAll<RealmCpfpHistory>(newCpfpHistories);
      });
    }
  }

  List<RealmRbfHistory> getRbfHistoryList(int walletId, String transactionHash) {
    final realmRbfHistory =
        realm.query<RealmRbfHistory>(r'walletId == $0 AND transactionHash == $1', [
          walletId,
          transactionHash,
        ]).firstOrNull;

    if (realmRbfHistory == null) {
      return [];
    }

    final realmRbfHistoryList =
        realm.query<RealmRbfHistory>(r'walletId == $0 AND originalTransactionHash == $1 SORT(feeRate DESC)', [
          walletId,
          realmRbfHistory.originalTransactionHash,
        ]).toList();

    // transactionHash를 기준으로 중복 제거
    final uniqueTransactionHashes = <String>{};
    final uniqueRbfHistoryList = <RealmRbfHistory>[];

    for (final rbfHistory in realmRbfHistoryList) {
      if (!uniqueTransactionHashes.contains(rbfHistory.transactionHash)) {
        uniqueTransactionHashes.add(rbfHistory.transactionHash);
        uniqueRbfHistoryList.add(rbfHistory);
      }
    }

    return uniqueRbfHistoryList;
  }

  RealmCpfpHistory? getCpfpHistory(int walletId, String transactionHash) {
    final realmCpfpHistory =
        realm.query<RealmCpfpHistory>(
          r'walletId == $0 AND (parentTransactionHash == $1 OR childTransactionHash == $1)',
          [walletId, transactionHash],
        ).firstOrNull;

    return realmCpfpHistory;
  }

  /// RBF 내역 삭제, 트랜잭션이 컨펌되면 RBF내역은 불필요하므로 연관된 내역도 함께 삭제함
  Future<void> deleteRbfHistory(int walletId, lib.Transaction fetchedTx) async {
    final realmRbfHistory =
        realm.query<RealmRbfHistory>(r'walletId == $0 AND transactionHash == $1', [
          walletId,
          fetchedTx.transactionHash,
        ]).firstOrNull;

    if (realmRbfHistory != null) {
      final relatedRbfHistoryList = realm.query<RealmRbfHistory>(r'walletId == $0 AND originalTransactionHash == $1', [
        walletId,
        realmRbfHistory.originalTransactionHash,
      ]);

      if (relatedRbfHistoryList.isNotEmpty) {
        await realm.writeAsync(() {
          realm.deleteMany(relatedRbfHistoryList);
        });
      }
    }
  }

  /// CPFP 내역 삭제, 트랜잭션이 컨펌되면 CPFP내역은 불필요하므로 연관된 내역도 함께 삭제하
  Future<void> deleteCpfpHistory(int walletId, lib.Transaction fetchedTx) async {
    final realmCpfpHistory =
        realm.query<RealmCpfpHistory>(
          r'walletId == $0 AND (parentTransactionHash == $1 OR childTransactionHash == $1)',
          [walletId, fetchedTx.transactionHash],
        ).firstOrNull;

    if (realmCpfpHistory != null) {
      await realm.writeAsync(() {
        realm.delete(realmCpfpHistory);
      });
    }
  }

  /// rbfInfoMap - {key(fetchedTxHash): value(RbfInfo)}
  /// 기존 트랜잭션을 찾아서 rbf로 대체되었다는 표시를 하기 위한 메서드
  Future<void> markAsRbfReplaced(int walletId, Map<String, RbfInfo> rbfInfoMap) async {
    final txListToReplce = realm.query<RealmTransaction>(r'walletId == $0 AND transactionHash IN $1', [
      walletId,
      rbfInfoMap.values.map((rbf) => rbf.previousTransactionHash).toList(),
    ]);

    final prevToCurrentTxMap = <String, String>{};
    for (var rbfInfo in rbfInfoMap.entries) {
      prevToCurrentTxMap[rbfInfo.value.previousTransactionHash] = rbfInfo.key;
    }

    await realm.writeAsync(() {
      for (final realmPrevTx in txListToReplce) {
        realmPrevTx.replaceByTransactionHash = prevToCurrentTxMap[realmPrevTx.transactionHash];
      }
    });
  }

  Result<bool> deleteTransaction(int walletId, List<String> transactionHashes) {
    final realmTransactions =
        realm
            .query<RealmTransaction>(r'walletId == $0 AND transactionHash IN $1', [walletId, transactionHashes])
            .where((tx) => tx.replaceByTransactionHash == null)
            .toList();

    if (realmTransactions.isNotEmpty) {
      realm.write(() {
        realm.deleteMany(realmTransactions);
      });
      return Result.success(true);
    }

    return Result.failure(ErrorCodes.realmNotFound);
  }

  Future<void> deleteOrphanedCpfpTransaction(int walletId, Set<String> receivingRbfTxHashSet) async {
    final realmCpfpHistory = realm.query<RealmCpfpHistory>(r'walletId == $0 AND parentTransactionHash IN $1', [
      walletId,
      receivingRbfTxHashSet,
    ]);

    if (realmCpfpHistory.isEmpty) {
      return;
    }

    Logger.log('deleteOrphanedCpfpTransaction: ${realmCpfpHistory.length} orphaned cpfp transaction');

    final orphanedChildRealmTxs = realm.query<RealmTransaction>(r'walletId == $0 AND transactionHash IN $1', [
      walletId,
      realmCpfpHistory.map((cpfp) => cpfp.childTransactionHash).toList(),
    ]);

    final orphanedUtxo = realm.query<RealmUtxo>(r'walletId == $0 AND transactionHash IN $1', [
      walletId,
      orphanedChildRealmTxs.map((tx) => tx.transactionHash).toList(),
    ]);

    await realm.writeAsync(() {
      realm.deleteMany<RealmCpfpHistory>(realmCpfpHistory);
      realm.deleteMany<RealmTransaction>(orphanedChildRealmTxs);
      final spenders = <String>{};
      for (final coin in orphanedUtxo) {
        if (coin.spentByTransactionHash != null) spenders.add(coin.spentByTransactionHash!);
        final attempts = realm.query<RealmIntegerId>(r'key BEGINSWITH $0', ['Attempt:${coin.id}:']);
        spenders.addAll(attempts.map((row) => row.key.split(':').last));
        realm.deleteMany(attempts);
      }
      realm.deleteMany(realm.query<RealmPendingUtxoLock>(r'id IN $0', [orphanedUtxo.map((coin) => coin.id).toList()]));
      realm.deleteMany<RealmUtxo>(orphanedUtxo);
      UtxoRepository.clearUnusedBroadcasts(realm, walletId, spenders);
    });
  }

  void _rememberBlockTime(TransactionRecord tx) {
    if (tx.blockHeight > 0 && tx.hasVerifiedBlockTime) {
      realm.add(RealmBlockTimestamp(tx.blockHeight, tx.timestamp), update: true);
    }
  }

  Future<void> updateTransactionRecord(int walletId, String txHash, TransactionRecord updatedTx) async {
    final realmTransaction = realm.find<RealmTransaction>(getRealmTransactionId(walletId, txHash));

    if (realmTransaction == null) {
      return;
    }

    await realm.writeAsync(() {
      _rememberBlockTime(updatedTx);
      realm.delete(realmTransaction);
      realm.add(mapTransactionToRealmTransaction(updatedTx, walletId, getRealmTransactionId(walletId, txHash)));
      Logger.log('[TransactionRepository] updateTransactionRecord: $txHash');
    });
  }
}
