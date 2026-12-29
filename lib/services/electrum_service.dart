import 'dart:async';
import 'dart:convert';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/constants/network_constants.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/providers/node_provider/transaction/mempool_api_service.dart';
import 'package:coconut_wallet/services/model/response/block_header.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:coconut_wallet/services/model/response/electrum_response_types.dart';
import 'package:coconut_wallet/services/network/socket/socket_manager.dart';
import 'package:coconut_wallet/utils/electrum_utils.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/utils/transaction_util.dart';

part 'model/request/electrum_request_types.dart';

class ElectrumService {
  // static final ElectrumClient _instance = ElectrumClient._();
  int _idCounter = 0;
  final broadcastsByTxid = <String, int>{};
  int get broadcastsInFlight => broadcastsByTxid.values.fold(0, (total, count) => total + count);
  int observationEpoch = 0;
  SocketManager _socketManager;
  Timer? _pingTimer;

  int get reqId => _idCounter;

  ElectrumService._() : _socketManager = SocketManager();

  factory ElectrumService({SocketManager? socketManager}) {
    ElectrumService instance = ElectrumService._();
    instance._socketManager = socketManager ?? SocketManager();

    return instance;
  }

  /// 연결 시도 후 성공/실패를 bool로 반환
  Future<bool> connect(String host, int port, {bool ssl = true, String? pinnedCertFingerprint}) async {
    observationEpoch++;
    // // 이전 타이머 정리
    // _pingTimer?.cancel();

    // 연결 실패/손실 콜백 설정
    _socketManager.onConnectionLost = () {
      observationEpoch++;
      Logger.log('ElectrumService: $host:$port Connection lost callback triggered');
      // // 연결 손실 시 타이머 정리
      // _pingTimer?.cancel();
    };

    try {
      final isConnected = await _socketManager.connect(
        host,
        port,
        ssl: ssl,
        pinnedCertFingerprint: pinnedCertFingerprint,
      );

      if (!isConnected || _socketManager.connectionStatus != SocketConnectionStatus.connected) {
        return false;
      }

      /// 1분 이내 요청이 없으면 소켓 연결 중단됨
      /// 소켓 연결 유지를 위해 ping 요청 필요
      if (isConnected) {
        _pingTimer = Timer.periodic(kElectrumPingInterval, (timer) async {
          try {
            await ping();
          } catch (e) {
            // 소켓 자체는 에러/종료 이벤트 없이 응답만 안 올 수 있음
            // ping 실패로 직접 감지해서 연결 끊김으로 확정
            Logger.error('ElectrumService: $host:$port ping 실패, 연결 끊김으로 처리: $e');
            _socketManager.markConnectionLost();
          }
        });
      }

      return isConnected;
    } catch (e) {
      Logger.error('ElectrumService: $host:$port Connection failed: $e');
      return false;
    }
  }

  Future<ElectrumResponse<T>> _call<T>(
    _ElectrumRequest request,
    ElectrumResponse<T> Function(dynamic json, {int? id}) fromJson, {
    Duration? timeout,
  }) async {
    if (connectionStatus != SocketConnectionStatus.connected) {
      throw 'Can not connect to the server. Please connect and try again.';
    }
    final requestId = ++_idCounter;
    Map jsonRpcRequest = {'id': requestId, 'jsonrpc': '2.0', 'method': request.method, 'params': request.params};
    // Logger.log('[${DateTime.now()}]REQ - $jsonRpcRequest');
    await _socketManager.send(json.encode(jsonRpcRequest));

    final completer = Completer<Map>();
    _socketManager.setCompleter(requestId, completer);

    Map res = await completer.future.timeout(timeout ?? kElectrumResponseTimeout);

    if (res['error'] != null) {
      throw res['error'];
    }
    // Logger.log('[${DateTime.now()}]RES - $res');
    return fromJson(res['result'], id: requestId);
  }

  Future<String> ping() async {
    await _call(_PingReq(), (json, {int? id}) => ElectrumResponse(result: null, id: id));

    return 'pong';
  }

  Future<ServerFeaturesRes> serverFeatures() async {
    var response = await _call(
      _FeatureReq(),
      (json, {int? id}) => ElectrumResponse(result: ServerFeaturesRes.fromJson(json), id: id),
    );

    return response.result;
  }

  Future<List<String>> serverVersion() async {
    var response = await _call(
      _VersionReq(),
      (json, {int? id}) => ElectrumResponse(result: List.castFrom<dynamic, String>(json)),
    );

    return response.result;
  }

  Future<String> getBlockHeader(int height) async {
    var response = await _call(_BlockchainBlockHeaderReq(height), (json, {int? id}) => ElectrumResponse(result: json));

    return response.result;
  }

  Future<BlockTimestamp> getBlockTimestamp(int height) async {
    final blockHeaderHex = await getBlockHeader(height);
    final blockHeader = BlockHeader.parse(height, blockHeaderHex);
    return BlockTimestamp(height, DateTime.fromMillisecondsSinceEpoch(blockHeader.timestamp * 1000, isUtc: true));
  }

  /// 블록 높이를 통해 블록 타임스탬프를 조회합니다.
  Future<Map<int, BlockTimestamp>> fetchBlocksByHeight(Set<int> heights) async {
    final futures = heights.map((height) async {
      try {
        final blockTimestamp = await getBlockTimestamp(height);
        return MapEntry(height, blockTimestamp);
      } catch (e) {
        return null;
      }
    });

    final results = await Future.wait(futures);
    return Map.fromEntries(results.whereType<MapEntry<int, BlockTimestamp>>());
  }

  Future<num> estimateFee(int targetConfirmation) async {
    var response = await _call(
      _BlockchainEstimateFeeReq(targetConfirmation),
      (json, {int? id}) => ElectrumResponse(result: json as num),
    );

    return response.result;
  }

  Future<GetBalanceRes> getBalance(AddressType addressType, String address) async {
    var reversedScriptHash = ElectrumUtil.addressToReversedScriptHash(addressType, address);
    var response = await _call(
      _BlockchainScripthashGetBalanceReq(reversedScriptHash),
      (json, {int? id}) => ElectrumResponse(result: GetBalanceRes.fromJson(json)),
    );

    return response.result;
  }

  Future<List<GetTxHistoryRes>> getHistory(AddressType addressType, String address) async {
    var reversedScriptHash = ElectrumUtil.addressToReversedScriptHash(addressType, address);
    var response = await _call(
      _BlockchainScripthashGetHistoryReq(reversedScriptHash),
      (json, {int? id}) =>
          ElectrumResponse(result: (json as List<dynamic>).map((e) => GetTxHistoryRes.fromJson(e)).toList()),
    );

    response.result.sort((prev, curr) => prev.height.compareTo(curr.height));

    return response.result;
  }

  Future<List<ListUnspentRes>> getUnspentList(AddressType addressType, String address) async {
    var reversedScriptHash = ElectrumUtil.addressToReversedScriptHash(addressType, address);
    var response = await _call(
      _BlockchainScripthashListUnspentReq(reversedScriptHash),
      (json, {int? id}) =>
          ElectrumResponse(result: (json as List<dynamic>).map((e) => ListUnspentRes.fromJson(e)).toList()),
    );

    response.result.sort((prev, curr) => prev.height.compareTo(curr.height));

    return response.result;
  }

  /// 일렉트럼 프로토콜에 존재하지만 Electrs 구현체에서 지원하지 않는 메서드
  @Deprecated('This method is not supported by Electrs implementation.')
  Future<List<GetMempoolRes>> getMempool(AddressType addressType, String address) async {
    var reversedScriptHash = ElectrumUtil.addressToReversedScriptHash(addressType, address);
    var response = await _call(
      _BlockchainScripthashGetMempoolReq(reversedScriptHash),
      (json, {int? id}) =>
          ElectrumResponse(result: (json as List<dynamic>).map((e) => GetMempoolRes.fromJson(e)).toList()),
    );

    return response.result;
  }

  Future<String> broadcast(String rawTransaction) async {
    var response = await _call(
      _BroadcastReq(rawTransaction),
      (json, {int? id}) => ElectrumResponse(result: json as String),
    );

    return response.result;
  }

  Future<String> getTransactionFromServer(
    String txHash, {
    bool? verbose,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final response = await _call(_BlockchainTransactionGetReq(txHash, verbose: verbose), (json, {int? id}) {
      // verbose 모드일 때 서버는 Map을 반환하고, 그렇지 않을 때는 String을 반환합니다.
      if (json is Map) {
        return ElectrumResponse(result: jsonEncode(json));
      }
      return ElectrumResponse(result: json as String);
    }, timeout: timeout);
    return response.result;
  }

  Future<String> getTransaction(String txHash, {bool? verbose, Duration timeout = const Duration(seconds: 5)}) async {
    try {
      return await getTransactionFromServer(txHash, verbose: verbose, timeout: timeout);
    } catch (e) {
      try {
        final mempoolApi = MempoolApi();
        final txHex = await mempoolApi.fetchTxHex(txHash);
        mempoolApi.close();
        return txHex;
      } catch (mempoolError) {
        rethrow;
      }
    }
  }

  /// 이전 트랜잭션을 조회합니다.
  Future<List<Transaction>> getPreviousTransactions(
    Transaction transaction, {
    List<Transaction>? existingTxList,
  }) async {
    if (transaction.inputs.isEmpty) {
      return [];
    }

    if (TransactionUtil.isCoinbaseTransaction(transaction)) {
      return [];
    }

    // transactionHash는 호출마다 거래 전체를 직렬화·해시하므로 거래당 한 번만 계산
    final previousByHash = <String, Transaction>{
      for (final tx in existingTxList ?? const <Transaction>[]) tx.transactionHash: tx,
    };
    final toFetchTransactionHashes =
        transaction.inputs
            .map((input) => input.transactionHash)
            .where((hash) => !previousByHash.containsKey(hash))
            .toSet();

    await Future.wait(
      toFetchTransactionHashes.map((transactionHash) async {
        try {
          final tx = Transaction.parse(await getTransaction(transactionHash));
          if (tx.transactionHash == transactionHash) previousByHash[transactionHash] = tx;
        } catch (e) {
          Logger.error('ElectrumService: failed to fetch previous transaction $transactionHash: $e');
        }
      }),
    );

    return [
      for (final input in transaction.inputs)
        if (previousByHash[input.transactionHash] case final previousTx?) previousTx,
    ];
  }

  Future<List<List<num>>> getMempoolFeeHistogram() async {
    var response = await _call(_MempoolGetFeeHistogramReq(), (json, {int? id}) {
      if (json is List && json.isNotEmpty) {
        return ElectrumResponse(
          result:
              json.map((fee) {
                List<num> list = [];
                for (var e in fee) {
                  if (e is num) list.add(e);
                }
                return list;
              }).toList(),
        );
      }
      List<List<num>> arr = [];
      return ElectrumResponse(result: arr);
    });
    return response.result;
  }

  Future<BlockHeaderSubscribe> getCurrentBlock() async {
    var response = await _call(_BlockchainHeadersSubscribeReq(), (json, {int? id}) {
      return ElectrumResponse(result: BlockHeaderSubscribe.fromJson(json));
    });

    return response.result;
  }

  Future<String?> subscribeScript(
    AddressType addressType,
    String address, {
    required Function(String, String?) onUpdate,
  }) async {
    var reversedScriptHash = ElectrumUtil.addressToReversedScriptHash(addressType, address);
    var response = await _call(
      _BlockchainScripthashSubscribeReq(reversedScriptHash),
      (json, {int? id}) => ElectrumResponse(result: json),
    );

    _socketManager.setSubscriptionCallback(reversedScriptHash, onUpdate);

    return response.result;
  }

  Future<bool> unsubscribeScript(AddressType addressType, String address) async {
    var reversedScriptHash = ElectrumUtil.addressToReversedScriptHash(addressType, address);
    var response = await _call(
      _BlockchainScripthashUnsubscribeReq(reversedScriptHash),
      (json, {int? id}) => ElectrumResponse(result: json),
    );

    _socketManager.removeSubscriptionCallback(reversedScriptHash);

    return response.result;
  }

  /// 콜백을 요청 전에 등록한다. 응답을 기다리는 사이 같은 키의 다른 지갑이 같은 주소를 해제해도 이 구독이 남은 구독자로
  /// 세져 서버 해제가 나가지 않는다. 실패하면 이 호출이 등록한 콜백([onUpdate] 그 자체)이 아직 그대로일 때만 바로 앞
  /// 콜백(이전에 성공한 구독 등)으로 되돌리고, 응답 뒤에는 다시 등록하지 않는다(그사이 해제된 구독이 되살아나지 않게).
  /// [onUpdate]는 호출마다 새 함수여야 한다
  Future<String?> subscribeScriptForWallet(
    AddressType addressType,
    String address, {
    required int walletId,
    required Function(String, String?) onUpdate,
  }) async {
    final reversedScriptHash = ElectrumUtil.addressToReversedScriptHash(addressType, address);
    final previous = _socketManager.setWalletSubscriptionCallback(reversedScriptHash, walletId, onUpdate);
    try {
      final response = await _call(
        _BlockchainScripthashSubscribeReq(reversedScriptHash),
        (json, {int? id}) => ElectrumResponse(result: json),
      );
      return response.result;
    } catch (_) {
      _socketManager.restoreWalletSubscriptionCallback(reversedScriptHash, walletId, onUpdate, previous);
      rethrow;
    }
  }

  Future<bool> unsubscribeScriptForWallet(AddressType addressType, String address, {required int walletId}) async {
    final reversedScriptHash = ElectrumUtil.addressToReversedScriptHash(addressType, address);
    final hasNoSubscriber = _socketManager.removeWalletSubscriptionCallback(reversedScriptHash, walletId);
    if (!hasNoSubscriber) return true;

    final response = await _call(
      _BlockchainScripthashUnsubscribeReq(reversedScriptHash),
      (json, {int? id}) => ElectrumResponse(result: json),
    );
    return response.result;
  }

  Future<void> close() async {
    observationEpoch++;
    _pingTimer?.cancel();
    try {
      await _socketManager.disconnect();
    } catch (e) {
      Logger.error('ElectrumService: close failed: $e');
    }
  }

  /// 소켓 연결 종료 콜백 등록
  void setOnConnectionLostCallback(void Function() callback) {
    _socketManager.onConnectionLost = () {
      observationEpoch++;
      callback();
    };
  }

  /// connectionStatus getter 추가
  SocketConnectionStatus get connectionStatus => _socketManager.connectionStatus;

  /// 직전 connect() 시도가 신뢰할 수 없는 인증서(HandshakeException) 때문에 실패했는지 여부
  bool get lastConnectionFailedDueToUntrustedCertificate =>
      _socketManager.lastConnectionFailedDueToUntrustedCertificate;
}
