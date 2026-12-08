import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/wallet/transaction_address.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/node_provider/transaction/block_timestamp_backfill.dart';
import 'package:coconut_wallet/providers/node_provider/transaction/mempool_api_service.dart';
import 'package:coconut_wallet/providers/node_provider/wallet_sync_watcher.dart';
import 'package:coconut_wallet/providers/preferences/block_explorer_provider.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/address_repository.dart';
import 'package:coconut_wallet/screens/wallet_detail/transaction_detail_screen.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:coconut_wallet/services/wallet_add_service.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/utils/transaction_util.dart';
import 'package:flutter/material.dart';

class TransactionDetailViewModel extends ChangeNotifier {
  final int _walletId;
  final String _txHash;
  final WalletProvider _walletProvider;
  final NodeProvider _nodeProvider;
  final TransactionProvider _txProvider;
  final AddressRepository _addressRepository;
  final ConnectivityProvider _connectivityProvider;
  final BlockExplorerProvider _blockExplorerProvider;
  final BlockTimestampBackfill? _blockTimes;

  bool isBlockTimePending(int height) => _blockTimes?.isPending(height) ?? false;

  late final WalletType _walletType;
  WalletType get walletType => _walletType;

  BlockTimestamp? _currentBlock;

  final ValueNotifier<bool> _showDialogNotifier = ValueNotifier(false);

  Utxo? _currentUtxo;
  List<TransactionRecord>? _transactionList;
  List<FeeHistory> _feeBumpingHistoryList = [];
  bool _isFetchingFromMempool = false;
  bool _isCoinbase = false;
  bool _isCheckingCoinbase = false;
  bool _coinbaseChecked = false;

  int _selectedTransactionIndex = 0; // RBF history chip 선택 인덱스
  int _previousTransactionIndex = 0; // 이전 인덱스 (애니메이션 방향 결정용)

  TransactionStatus? _transactionStatus = TransactionStatus.receiving;
  bool _isSendType = false;

  bool? _needsMfp;
  bool get needsMfp => _needsMfp == true;

  bool _disposed = false;
  bool get isDisposed => _disposed;
  bool get isCoinbase => _isCoinbase;

  String explorerUrlFor(BlockExplorerPathType pathType, String value) =>
      _blockExplorerProvider.explorerUrlFor(pathType, value);

  bool get isSuspiciousDustTransaction =>
      _walletProvider.isTransactionSuspicious(_transactionList![_selectedTransactionIndex]);

  late final WalletSyncWatcher _walletSyncWatcher;

  /// 이 지갑이 업데이트 중이면 빨리 받기·빨리 보내기를 막음 (다른 지갑의 업데이트와는 무관)
  bool get isWalletSyncing => _walletSyncWatcher.isSyncing;

  /// 입력을 모르는 기록(이전 거래 조회 실패)은 수수료·유형이 틀릴 수 있어 멤풀 보정 전까지 막음
  bool isFeeBumpingBlocked(TransactionRecord tx) => isWalletSyncing || (tx.inputAddressList.isEmpty && !_isCoinbase);

  @override
  void dispose() {
    _disposed = true;
    _blockTimes?.removeListener(_onBlockTimesChanged);
    _walletSyncWatcher.dispose();
    super.dispose();
  }

  TransactionDetailViewModel(
    this._walletId,
    this._txHash,
    this._walletProvider,
    this._txProvider,
    this._nodeProvider,
    this._addressRepository,
    this._connectivityProvider,
    this._blockExplorerProvider, {
    BlockTimestampBackfill? blockTimes,
  }) : _blockTimes = blockTimes {
    setNeedsMfp();
    _blockTimes?.addListener(_onBlockTimesChanged);
    _walletSyncWatcher = WalletSyncWatcher(_nodeProvider, (_) => safeNotifyListeners())..watch(_walletId);
    _initTransactionList();
  }

  void setNeedsMfp() {
    final wallet = _walletProvider.getWalletById(_walletId);
    _walletType = wallet.walletType;
    if (wallet.walletType == WalletType.multiSignature || wallet.walletType == WalletType.taproot) {
      _needsMfp = false;
      return;
    }

    final masterFingerprint = (wallet.walletBase as SingleSignatureWallet).keyStore.masterFingerprint;
    _needsMfp = masterFingerprint == WalletAddService.masterFingerprintPlaceholder;
  }

  BlockTimestamp? get currentBlock => _currentBlock;

  Utxo? get currentUtxo => _currentUtxo;
  bool get isNetworkOn => _connectivityProvider.isInternetOn == true;
  bool? get isSendType => _isSendType;

  int get previousTransactionIndex => _previousTransactionIndex;
  int get selectedTransactionIndex => _selectedTransactionIndex;

  ValueNotifier<bool> get showDialogNotifier => _showDialogNotifier;

  DateTime? get timestamp {
    final blockHeight = _txProvider.transaction?.blockHeight;
    return (blockHeight != null && blockHeight > 0) ? _txProvider.transaction!.timestamp : null;
  }

  List<TransactionRecord>? get transactionList => _transactionList;
  List<FeeHistory>? get feeBumpingHistoryList => _feeBumpingHistoryList;

  TransactionStatus? get transactionStatus => _transactionStatus;

  // inputAddressList가 비어 있어 멤풀에서 트랜잭션을 페칭 중인지 여부
  bool get isFetchingFromMempool => _isFetchingFromMempool;

  void safeNotifyListeners() {
    if (!_disposed) notifyListeners();
  }

  /// 트랜잭션 내용이 변경될 때마다 다른 키를 반환하여 위젯이 강제로 재생성되도록 합니다.
  String getTransactionKey(int index) {
    if (_transactionList == null || index >= _transactionList!.length) {
      return 'empty_$index';
    }

    final tx = _transactionList![index];
    return tx.contentKey;
  }

  void clearTransationList() {
    _transactionList?.clear();
  }

  String getDerivationPath(String address) {
    return _addressRepository.getDerivationPath(_walletId, address);
  }

  String getInputAddress(int index) =>
      TransactionUtil.getInputAddress(_transactionList![_selectedTransactionIndex], index);

  int getInputAmount(int index) => TransactionUtil.getInputAmount(_transactionList![_selectedTransactionIndex], index);

  String getOutputAddress(int index) =>
      TransactionUtil.getOutputAddress(_transactionList![_selectedTransactionIndex], index);

  int getOutputAmount(int index) =>
      TransactionUtil.getOutputAmount(_transactionList![_selectedTransactionIndex], index);

  String getWalletName() => _walletProvider.getWalletById(_walletId).name;

  bool isSameAddress(String address, int index) {
    bool isContainAddress = _walletProvider.containsAddress(_walletId, address);

    if (isContainAddress) {
      var amount = getInputAmount(index);
      var derivationPath = _addressRepository.getDerivationPath(_walletId, address);
      _currentUtxo = Utxo(_txHash, index, amount, derivationPath);
      return true;
    }
    return false;
  }

  void updateTransactionIndex(int newIndex) {
    _previousTransactionIndex = _selectedTransactionIndex;
    _selectedTransactionIndex = newIndex;
    safeNotifyListeners();
  }

  void setTransactionStatus(TransactionStatus? status) {
    _transactionStatus = status;
    _setSendType(status);
    safeNotifyListeners();
  }

  void _onBlockTimesChanged() {
    final shown = _transactionList;
    if (shown == null) return;
    var checking = false;
    for (final (index, tx) in shown.indexed) {
      if (tx.blockHeight <= 0 || tx.hasVerifiedBlockTime) continue;
      checking = true;
      final saved = _txProvider.getTransactionRecord(_walletId, tx.transactionHash);
      if (saved != null && saved.blockHeight == tx.blockHeight && saved.hasVerifiedBlockTime) shown[index] = saved;
    }
    if (checking) safeNotifyListeners();
  }

  void updateProvider() {
    if (_walletProvider.walletItemList.isNotEmpty) {
      _setCurrentBlockHeight();
      _txProvider.initTransaction(_walletId, _txHash);
      TransactionRecord? updatedTx = _txProvider.transaction;

      if (updatedTx == null) return;

      // 연 거래로 묶음을 지금 기록에서 다시 만들어 보이는 목록과 비교한다(다시 만들어도 고른 거래는 유지). 0번(가장 최근 대체)과
      // 비교하면 대체된 거래로 연 화면은 갱신될 때마다 0번으로 돌아갔고, 연 거래만 보면 새 대체·이력 삭제·관련 거래 확정을 놓친다
      final shown = _transactionList;
      if (shown == null || !_sameRecords(_chainOf(updatedTx), shown)) _initTransactionList();
    }
    safeNotifyListeners();
  }

  bool updateTransactionMemo(String memo) {
    final result = _txProvider.updateTransactionMemo(_walletId, _txHash, memo);
    if (result) {
      final updatedTx = _txProvider.getTransactionRecord(_walletId, _txHash);
      if (updatedTx == null) return false;
      // 메모는 연 거래에 저장하므로 목록에서도 그 거래 자리만 바꾼다(0번은 연 거래가 아닐 수 있다)
      final index = _transactionList!.indexWhere((tx) => tx.transactionHash == _txHash);
      if (index >= 0) _transactionList![index] = updatedTx;
      safeNotifyListeners();
    }
    return result;
  }

  /// 연 거래의 메모(저장도 연 거래에 한다). 없으면 묶음에서 가장 최근 거래의 메모
  String? fetchTransactionMemo() {
    final list = _transactionList!;
    return list.where((tx) => tx.transactionHash == _txHash).firstOrNull?.memo ??
        list.map((tx) => tx.memo).nonNulls.firstOrNull;
  }

  void _initTransactionList() {
    final currentTransaction = _txProvider.getTransactionRecord(_walletId, _txHash);
    if (currentTransaction == null) {
      debugPrint('❌ currentTransaction IS NULL');
      return;
    }

    // DB에 저장된 트랜잭션에 input 주소 정보가 없는 경우
    // 멤풀 API를 통해 트랜잭션 조회
    if (currentTransaction.inputAddressList.isEmpty && !_isFetchingFromMempool) {
      _checkCoinbase();
      _fetchTransactionFromMempoolAndUpdate();
      _setTransactionList([currentTransaction]);
      _syncFeeHistoryList();
      _syncTransactionStatus();
      safeNotifyListeners();
      return;
    }

    debugPrint('🚀 [Transaction Initialization] 🚀');
    debugPrint('----------------------------------------');
    debugPrint('🔹 Transaction Hash: $_txHash');
    debugPrint('🔹 currentTransaction transactionType: ${currentTransaction.transactionType}');
    debugPrint('🔹 Current Transaction FeeRate: ${currentTransaction.feeRate}');
    debugPrint(
      '🔹 Input Addresses: ${currentTransaction.inputAddressList.map((e) => e.address.toString()).join(", ")}',
    );

    _setTransactionList(_chainOf(currentTransaction));

    debugPrint('📌 Updated Transaction List Length: ${_transactionList!.length}');
    debugPrint('----------------------------------------');

    for (var transaction in _transactionList!) {
      debugPrint('📍 Transaction Details:');
      debugPrint('  - Fee Rate: ${transaction.feeRate}');
      debugPrint('  - Fee: ${transaction.fee}');
      debugPrint('  - Block Height: ${transaction.blockHeight}');
      debugPrint('  - Amount: ${transaction.amount}');
      debugPrint('  - Created At: ${transaction.createdAt}');
      debugPrint('  - Hash: ${transaction.transactionHash}');
      debugPrint('  - Type: ${transaction.transactionType.name}');
      debugPrint('  - vSize: ${transaction.vSize}');
      debugPrint('  - RBF History Count: ${transaction.rbfHistoryList?.length}');
      debugPrint('----------------------------------------');

      if (transaction.rbfHistoryList != null) {
        for (var a in transaction.rbfHistoryList!) {
          debugPrint('🔄 RBF History Entry:');
          debugPrint('  - Fee Rate: ${a.feeRate}');
          debugPrint('  - Timestamp: ${a.timestamp}');
          debugPrint('  - Transaction Hash: ${a.transactionHash}');
          debugPrint('----------------------------------------');
        }
      }
    }

    debugPrint('✅ Transaction Initialization Complete');
    debugPrint('====================================================================');
    _syncFeeHistoryList();
    _syncTransactionStatus();
    safeNotifyListeners();
  }

  /// 연 거래와 같은 묶음의 기록. 수수료 대체 묶음은 수수료율 높은 순(0번 = 가장 최근 대체, 수수료 올리기가 쓰는 거래)이라
  /// 연 거래가 0번이 아닐 수 있다. 받은 거래의 CPFP는 부모·자식 순. 입력을 모르는 동안은 연 거래만(멤풀 보정 뒤 다시 만든다)
  List<TransactionRecord> _chainOf(TransactionRecord current) {
    if (current.inputAddressList.isEmpty) return [current];
    final type = current.transactionType;
    final rbfHistory = current.rbfHistoryList;
    if ((type == TransactionType.sent || type == TransactionType.self) && rbfHistory != null && rbfHistory.isNotEmpty) {
      return [
        current,
        for (final rbf in rbfHistory)
          if (rbf.transactionHash != current.transactionHash)
            if (_txProvider.getTransactionRecord(_walletId, rbf.transactionHash) case final tx?) tx,
      ]..sort((a, b) => b.feeRate.compareTo(a.feeRate));
    }
    final cpfp = current.cpfpHistory;
    if (type == TransactionType.received && cpfp != null) {
      final parent = _txProvider.getTransactionRecord(_walletId, cpfp.parentTransactionHash);
      final child = _txProvider.getTransactionRecord(_walletId, cpfp.childTransactionHash);
      // 갱신 때마다 다시 읽으므로 한쪽 기록이 없어도 멈추지 않고 연 거래만 보여 준다
      if (parent != null && child != null) return [parent, child];
    }
    return [current];
  }

  /// 화면의 거래 순서와 확인 상태·환산 근거·보정된 입력을 비교한다.
  static bool _sameRecords(List<TransactionRecord> a, List<TransactionRecord> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].transactionHash != b[i].transactionHash ||
          a[i].blockHeight != b[i].blockHeight ||
          a[i].amount != b[i].amount ||
          !a[i].timestamp.isAtSameMomentAs(b[i].timestamp) ||
          a[i].hasVerifiedBlockTime != b[i].hasVerifiedBlockTime ||
          a[i].transactionType != b[i].transactionType ||
          a[i].inputAddressList.length != b[i].inputAddressList.length) {
        return false;
      }
    }
    return true;
  }

  /// 목록을 바꾸고 고를 거래를 다시 찾는다: 고르던 거래 → 연 거래 → 0번. 대체된 거래로 열면(알림·Wallet Health의 사건 거래)
  /// 연 거래가 0번이 아니다
  void _setTransactionList(List<TransactionRecord> list) {
    final keep = _transactionList?.elementAtOrNull(_selectedTransactionIndex)?.transactionHash;
    int indexOf(String? hash) => list.indexWhere((tx) => tx.transactionHash == hash);
    final index = [indexOf(keep), indexOf(_txHash)].firstWhere((i) => i >= 0, orElse: () => 0);
    _transactionList = list;
    _selectedTransactionIndex = _previousTransactionIndex = index;
  }

  void _syncFeeHistoryList() {
    if (transactionList == null || transactionList!.isEmpty) {
      return;
    }
    _feeBumpingHistoryList =
        transactionList!.map((transactionDetail) {
          return FeeHistory(
            feeRate: transactionDetail.feeRate,
            isSelected: selectedTransactionIndex == transactionList!.indexOf(transactionDetail),
          );
        }).toList();
  }

  void _setCurrentBlockHeight() async {
    final result = await _nodeProvider.getLatestBlock();
    if (result.isSuccess) {
      _currentBlock = result.value;
      safeNotifyListeners();
    }
  }

  /// 목록을 다시 만들 때마다 선택된 기록으로 상태를 다시 정함
  void _syncTransactionStatus() {
    final transactionList = _transactionList;
    if (transactionList == null || transactionList.isEmpty) return;
    final index = _selectedTransactionIndex.clamp(0, transactionList.length - 1);
    _transactionStatus = TransactionUtil.getStatus(transactionList[index]);
    _setSendType(_transactionStatus);
  }

  void _setSendType(TransactionStatus? status) {
    _isSendType =
        status == TransactionStatus.sending ||
        status == TransactionStatus.selfsending ||
        status == TransactionStatus.self ||
        status == TransactionStatus.sent;
  }

  /// 입력이 없는 거래는 원본 거래로 coinbase 여부 판별 (조회 실패 시 다음 갱신 때 다시 시도)
  Future<void> _checkCoinbase() async {
    if (_coinbaseChecked || _isCheckingCoinbase) return;
    _isCheckingCoinbase = true;
    try {
      final result = await _nodeProvider.getTransaction(_txHash);
      if (_disposed || result.isFailure) return;
      _isCoinbase = TransactionUtil.isCoinbaseTransaction(Transaction.parse(result.value));
      _coinbaseChecked = true;
      if (_isCoinbase) safeNotifyListeners();
    } catch (e) {
      Logger.error('[_checkCoinbase] Failed to check coinbase: $_txHash, error=$e');
    } finally {
      _isCheckingCoinbase = false;
    }
  }

  Future<void> _fetchTransactionFromMempoolAndUpdate() async {
    if (_disposed) return;

    _isFetchingFromMempool = true;
    safeNotifyListeners();
    try {
      final mempoolApi = MempoolApi();
      final txJson = await mempoolApi.fetchTx(_txHash);
      mempoolApi.close();

      if (_disposed) return;

      final currentTx = _txProvider.getTransactionRecord(_walletId, _txHash);
      final txRecord = _transactionRecordFromMempoolResponse(txJson, currentTx);
      if (txRecord != null) {
        await _txProvider.updateTransaction(_walletId, _txHash, txRecord);
        _initTransactionList();
      }
    } catch (e) {
      Logger.error('[_fetchTransactionFromMempool] Failed to fetch tx from mempool: $_txHash, error=$e');
    } finally {
      _isFetchingFromMempool = false;
      if (!_disposed) safeNotifyListeners();
    }
  }

  TransactionRecord? _transactionRecordFromMempoolResponse(Map<String, dynamic> txJson, TransactionRecord? existingTx) {
    try {
      final txid = txJson['txid'] as String? ?? _txHash;
      if (txid != _txHash) return null;
      final vin = txJson['vin'] as List<dynamic>? ?? [];
      final vout = txJson['vout'] as List<dynamic>? ?? [];
      final fee = (txJson['fee'] as num?)?.toInt() ?? 0;
      final weight = (txJson['weight'] as num?)?.toDouble() ?? 0;
      final vSize = weight > 0 ? weight / 4 : 0.0;

      final confirmation = TransactionRecord.mempoolConfirmation(txJson['status'] as Map<String, dynamic>?, existingTx);

      final inputAddressList = <TransactionAddress>[];
      int selfInputCount = 0;
      int amount = 0;

      for (final input in vin) {
        final prevout = input is Map ? input['prevout'] as Map<String, dynamic>? : null;
        if (prevout == null) continue;

        final address = prevout['scriptpubkey_address'] as String? ?? '';
        final value = (prevout['value'] as num?)?.toInt() ?? 0;
        inputAddressList.add(
          TransactionAddress(address, value, outpoint: TransactionAddress.readOutpoint(input['txid'], input['vout'])),
        );

        if (_addressRepository.containsAddress(_walletId, address)) {
          selfInputCount++;
          amount -= value;
        }
      }

      final outputAddressList = <TransactionAddress>[];
      int selfOutputCount = 0;

      for (final output in vout) {
        final address = output is Map ? output['scriptpubkey_address'] as String? ?? '' : '';
        final value = output is Map ? (output['value'] as num?)?.toInt() ?? 0 : 0;
        outputAddressList.add(TransactionAddress(address, value));

        if (_addressRepository.containsAddress(_walletId, address)) {
          selfOutputCount++;
          amount += value;
        }
      }

      final txType = _determineTransactionType(
        selfInputCount,
        selfOutputCount,
        inputAddressList.length,
        outputAddressList.length,
      );

      return TransactionRecord(
        txid,
        confirmation.timestamp,
        confirmation.height,
        txType,
        existingTx?.memo,
        amount,
        fee,
        inputAddressList,
        outputAddressList,
        vSize,
        existingTx?.createdAt ?? DateTime.now(),
        hasVerifiedBlockTime: confirmation.verified,
        rbfHistoryList: existingTx?.rbfHistoryList,
        cpfpHistory: existingTx?.cpfpHistory,
      );
    } catch (e) {
      Logger.error('[_transactionRecordFromMempoolResponse] Failed to parse: $e');
      return null;
    }
  }

  TransactionType _determineTransactionType(int selfInputCount, int selfOutputCount, int inputCount, int outputCount) {
    if (selfInputCount == 0) return TransactionType.received;
    if (selfOutputCount < outputCount) return TransactionType.sent;
    if (selfOutputCount == outputCount && selfInputCount == inputCount) return TransactionType.self;
    return TransactionType.received;
  }

  Future<void> onRefresh() async {
    Logger.log('onRefresh: Transaction Detail Force Refresh (txHash: $_txHash)');
    final walletItem = _walletProvider.getWalletById(_walletId);
    Logger.log('onRefresh: Calling getTransactionRecord (txHash: $_txHash, timeout: 10s)');
    final updatedTxResult = await _nodeProvider.getTransactionRecord(
      walletItem,
      _txHash,
      timeout: const Duration(seconds: 10),
    );
    if (updatedTxResult.isSuccess) {
      Logger.log('onRefresh: getTransactionRecord success');
      await _txProvider.updateTransaction(_walletId, _txHash, updatedTxResult.value);
      _initTransactionList(); // 고른 거래는 그대로(사라졌으면 연 거래)
    } else {
      Logger.error(
        'onRefresh: getTransactionRecord failed - error: ${updatedTxResult.error}, falling back to mempool API',
      );
      await _fetchTransactionFromMempoolAndUpdate();
      safeNotifyListeners();
    }

    // try {
    //   final walletItem = _walletProvider.getWalletById(_walletId);
    //   final updatedTxResult = await _nodeProvider.getTransactionRecord(walletItem, _txHash);

    //   if (updatedTxResult.isSuccess) {
    //     await _txProvider.updateTransaction(_walletId, _txHash, updatedTxResult.value);
    //     _initTransactionList();
    //     _setPreviousTransactionIndex(0);
    //     _setSelectedTransactionIndex(0);
    //     safeNotifyListeners();
    //   } else {
    //     Logger.log('❌ updatedTxResult IS FAILED: ${updatedTxResult.error}, falling back to mempool API');
    //     await _fetchTransactionFromMempoolAndUpdate();
    //     _setPreviousTransactionIndex(0);
    //     _setSelectedTransactionIndex(0);
    //   }
    // } catch (e) {
    //   Logger.error('onRefresh: Error (${e.runtimeType}): $e, falling back to mempool API');
    //   await _fetchTransactionFromMempoolAndUpdate();
    //   _setPreviousTransactionIndex(0);
    //   _setSelectedTransactionIndex(0);
    // }
  }
}
