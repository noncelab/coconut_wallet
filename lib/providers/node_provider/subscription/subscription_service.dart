import 'dart:async';
import 'dart:math';

import 'package:coconut_wallet/constants/address.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/error/app_error.dart';
import 'package:coconut_wallet/model/node/script_status.dart';
import 'package:coconut_wallet/model/node/subscribe_stream_dto.dart';
import 'package:coconut_wallet/model/wallet/wallet_address.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/node_provider/state/state_manager_interface.dart';
import 'package:coconut_wallet/providers/node_provider/subscription/script_sync_service.dart';
import 'package:coconut_wallet/repository/realm/address_repository.dart';
import 'package:coconut_wallet/repository/realm/subscription_repository.dart';
import 'package:coconut_wallet/services/electrum_service.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/utils/result.dart';

import '../../../utils/electrum_utils.dart';

/// 스크립트 구독 처리를 담당하는 클래스
class SubscriptionService {
  final ElectrumService _electrumService;
  final StateManagerInterface _stateManager;
  final AddressRepository _addressRepository;
  final SubscriptionRepository _subscriptionRepository;
  final ScriptSyncService _scriptSyncService;

  final StreamController<SubscribeScriptStreamDto> _scriptStatusController;

  // 중복 구독 방지를 위한 상태 관리
  final Set<int> _subscribingWallets = {};
  final Map<int, Completer<Result<bool>>> _subscriptionCompleters = {};

  /// (지갑 id, 스크립트)별 마지막 구독 시도. 해제하거나 같은 지갑이 다시 구독하면 바뀌어, 늦게 온 응답이 목록을 되살리지 않는다
  final Map<(int, String), Object> _subscribeGenerations = {};

  SubscriptionService(
    this._electrumService,
    this._stateManager,
    this._addressRepository,
    this._subscriptionRepository,
    this._scriptSyncService,
  ) : _scriptStatusController = StreamController<SubscribeScriptStreamDto>.broadcast() {
    _scriptStatusController.stream.listen(_scriptSyncService.syncScriptStatus);
    // ScriptSyncService 내부(_processScriptStatus)에서 gap-limit 확장을 위해 호출하는 경로
    // 이미 그 지갑의 큐 슬롯을 점유한 상태에서 호출되므로, 큐를 타는 subscribeWallet이 아니라
    // 큐를 거치지 않는 _subscribeWalletGuarded를 직접 연결해야 데드락이 나지 않는다.
    _scriptSyncService.subscribeWallet = _subscribeWalletGuarded;
    _scriptSyncService.unsubscribeAddress = unsubscribeAddress;
    _scriptSyncService.subscribeAddress = subscribeAddress;
  }

  /// 지갑의 스크립트 구독 (외부 진입점)
  /// 라이브 구독 이벤트(syncScriptStatus)와 같은 지갑에 대해 동시에 잔액/UTXO를 쓰지 않도록
  /// ScriptSyncService의 지갑별 큐를 거쳐서 실행한다.
  /// [onProgress]는 재동기화 화면 진행률 표시 등 선택적 용도로만 사용한다(기본 null, 일반 흐름에는 영향 없음).
  /// [minReceiveUsedIndex], [minChangeUsedIndex]는 재동기화처럼 usedIndex가 초기화된 직후에도
  /// 이전에 이미 사용 이력이 확인됐던 인덱스 밖으로 스캔 범위가 좁아지지 않도록 하한선을 지정할 때 사용한다.
  Future<Result<bool>> subscribeWallet(
    WalletItemBase walletItem, {
    void Function(int completed, int total)? onProgress,
    int? minReceiveUsedIndex,
    int? minChangeUsedIndex,
  }) {
    return _scriptSyncService.runQueued(
      walletItem.id,
      () => _subscribeWalletGuarded(
        walletItem,
        onProgress: onProgress,
        minReceiveUsedIndex: minReceiveUsedIndex,
        minChangeUsedIndex: minChangeUsedIndex,
      ),
    );
  }

  /// 지갑별 큐를 공유해서 [task] (subscribeWallet/스크립트 상태 처리)를 실행한다.
  /// 재동기화처럼 subscribeWallet을 거치지 않고 직접 Realm을 쓰는 작업이, 백그라운드에서 도는
  /// 지갑의 일반 구독과 순서 없이 경합하지 않도록 도착 순서대로 직렬화한다.
  Future<T> runExclusive<T>(int walletId, Future<T> Function() task) {
    return _scriptSyncService.runQueued(walletId, task);
  }

  void clearDormantHistory(int walletId) => _scriptSyncService.clearDormantHistory(walletId);

  /// dormant 주소들의 잔액을 재검증한다 (외부 진입점, 지갑별 큐를 거쳐서 실행한다)
  Future<Result<bool>> syncDormantAddresses(WalletItemBase walletItem) {
    return _scriptSyncService.runQueued(walletItem.id, () async {
      await _scriptSyncService.syncDormantAddresses(walletItem);
      return Result.success(true);
    });
  }

  /// 화면에서 실제로 보고 있는 주소들의 잔액을 온디맨드로 확인한다 (외부 진입점, 지갑별 큐를 거쳐서 실행한다)
  /// 반환값은 이번 호출로 새로 사용됨이 발견된 주소 목록이다.
  Future<Result<List<WalletAddress>>> syncViewedAddresses(WalletItemBase walletItem, List<WalletAddress> addresses) {
    return _scriptSyncService.runQueued(walletItem.id, () async {
      final discovered = await _scriptSyncService.syncViewedAddresses(walletItem, addresses);
      return Result.success(discovered);
    });
  }

  /// 지갑의 스크립트 구독 (중복 방지 가드 포함). 큐를 거치지 않으므로,
  /// 이미 그 지갑의 큐 안에서 실행 중인 코드에서만 직접 호출해야 한다.
  Future<Result<bool>> _subscribeWalletGuarded(
    WalletItemBase walletItem, {
    void Function(int completed, int total)? onProgress,
    int? minReceiveUsedIndex,
    int? minChangeUsedIndex,
  }) async {
    final walletId = walletItem.id;

    // 이미 구독 중이면 기존 작업 완료 대기
    if (_subscribingWallets.contains(walletId)) {
      Logger.log('SubscribeWallet: ${walletItem.name} - 이미 구독 중, 기존 작업 대기');
      return await _subscriptionCompleters[walletId]?.future ?? Result.success(true);
    }

    // 새로운 구독 시작
    _subscribingWallets.add(walletId);
    final completer = Completer<Result<bool>>();
    _subscriptionCompleters[walletId] = completer;

    try {
      Logger.log('SubscribeWallet: ${walletItem.name} - 구독 시작');
      final result = await _performSubscribeWallet(
        walletItem,
        onProgress: onProgress,
        minReceiveUsedIndex: minReceiveUsedIndex,
        minChangeUsedIndex: minChangeUsedIndex,
      );
      // 구독 범위 밖이거나 캐시만 재사용한 주소 목록 실패도 실제 조회로 다시 확인한다.
      if (result.isSuccess) await _scriptSyncService.recheckViewedFailures(walletItem);
      completer.complete(result);
      return result;
    } catch (e, stackTrace) {
      Logger.error('SubscribeWallet: ${walletItem.name} - 구독 중 에러 발생: $e');
      Logger.error('Stack trace: $stackTrace');
      final errorResult = Result<bool>.failure(ErrorCodes.nodeUnknown);
      completer.complete(errorResult);
      return errorResult;
    } finally {
      // 상태 정리
      _subscribingWallets.remove(walletId);
      _subscriptionCompleters.remove(walletId);
    }
  }

  /// 지갑의 스크립트 구독 실제 구현부
  Future<Result<bool>> _performSubscribeWallet(
    WalletItemBase walletItem, {
    void Function(int completed, int total)? onProgress,
    int? minReceiveUsedIndex,
    int? minChangeUsedIndex,
  }) async {
    _stateManager.addWalletSyncState(walletItem.id, UpdateElement.subscription);
    final previouslySubscribed = walletItem.subscribedScriptMap.keys.toSet();
    final [receiveResult, changeResult] = await Future.wait([
      _subscribeWallet(walletItem, false, _scriptStatusController, minKnownUsedIndex: minReceiveUsedIndex),
      _subscribeWallet(walletItem, true, _scriptStatusController, minKnownUsedIndex: minChangeUsedIndex),
    ]);

    List<ScriptStatus> fetchedScriptStatuses = [...receiveResult.scriptStatuses, ...changeResult.scriptStatuses];

    // 묶인 입력의 주소는 이력이 그대로여도 다시 확인한다. 60초 규칙으로 해제를 미룬 코인에는 서버 알림이 오지 않는다.
    final reservedAddresses = _scriptSyncService.getReservedAddresses(walletItem.id);
    final fetchedAddresses = fetchedScriptStatuses.map((s) => s.address).toSet();
    for (final address in reservedAddresses.difference(fetchedAddresses)) {
      final info = _addressRepository.getIndexAndIsChange(walletItem.id, address);
      if (info == null) continue;
      final result = await _subscribeAddress(walletItem, info.index, address, info.isChange, _scriptStatusController);
      fetchedScriptStatuses.add(result.scriptStatus);
    }

    // 지갑 최신화
    await _addressRepository.syncWalletWithSubscriptionData(
      walletItem,
      fetchedScriptStatuses,
      receiveResult.lastUsedIndex,
      changeResult.lastUsedIndex,
    );

    Logger.log(
      'SubscribeWallet: ${walletItem.name} - finished / subscribedScriptMap.length: ${walletItem.subscribedScriptMap.length}',
    );

    // 사용 이력이 없는 지갑
    if (fetchedScriptStatuses.isEmpty) {
      await _scriptSyncService.restorePendingUtxoLocks(walletItem.id);
      _stateManager.addWalletCompletedAllStates(walletItem.id);
      return Result.success(true);
    }

    final updatedScriptStatuses = _subscriptionRepository.getUpdatedScriptStatuses(
      fetchedScriptStatuses,
      walletItem.id,
    );
    final retryAddresses = {
      ..._scriptSyncService.getFailedScripts(walletItem.id).map((s) => s.address),
      ...reservedAddresses,
    };
    final updatedKeys = updatedScriptStatuses.map((s) => s.scriptPubKey).toSet();
    for (final script in fetchedScriptStatuses) {
      final mismatched = _addressRepository.balanceDisagreesWithCoins(walletItem.id, script.address);
      if (mismatched) {
        Logger.error('Address balance disagrees with its coins, resyncing ${script.derivationPath}');
      }
      if ((retryAddresses.contains(script.address) || mismatched) && updatedKeys.add(script.scriptPubKey)) {
        updatedScriptStatuses.add(script);
      }
    }

    _scriptSyncService.markSubscribedAddressesChecked(walletItem.id, [
      for (final script in fetchedScriptStatuses)
        if (!previouslySubscribed.contains(script.scriptPubKey) && !updatedKeys.contains(script.scriptPubKey))
          script.address,
    ]);

    if (updatedScriptStatuses.isEmpty) {
      await _scriptSyncService.restorePendingUtxoLocks(walletItem.id);
      _stateManager.addWalletCompletedAllStates(walletItem.id);
      return Result.success(true);
    }

    _stateManager.addWalletCompletedState(walletItem.id, UpdateElement.subscription);

    // 변경 이력이 있는 지갑에 대해서만 balance, transaction, utxo 업데이트
    await _scriptSyncService.syncBatchScriptStatusList(
      walletItem: walletItem,
      scriptStatuses: updatedScriptStatuses,
      onProgress: onProgress,
    );

    // 변경된 ScriptStatus DB에 저장
    final saved = await _subscriptionRepository.updateScriptStatusList(walletItem.id, updatedScriptStatuses);
    if (saved.isFailure) return Result.failure(saved.error);
    return Result.success(true);
  }

  /// 지갑의 스크립트 구독 해제
  Future<Result<bool>> unsubscribeWallet(WalletItemBase walletItem) async {
    // 응답을 기다리는 이 지갑의 구독 시도는 모두 무효: 늦게 온 응답이 지운 지갑의 목록을 되살리지 않게
    _subscribeGenerations.removeWhere((key, _) => key.$1 == walletItem.id);
    try {
      await Future.wait([_unsubscribeScript(walletItem, false), _unsubscribeScript(walletItem, true)]);
    } finally {
      // 콜백은 이미 지워졌으므로 서버 해제가 실패해도 목록을 비워야 다음 구독이 다시 붙는다.
      walletItem.subscribedScriptMap.clear();
    }
    Logger.log('UnsubscribeWallet: ${walletItem.name} - finished');
    return Result.success(true);
  }

  /// 단일 주소의 스크립트 구독을 해제합니다.
  /// 잔액이 소진되어 더 이상 감시할 필요가 없어진(dormant) 주소를 구독에서 제외할 때 사용
  Future<void> unsubscribeAddress(WalletItemBase walletItem, String address) async {
    final script = ElectrumUtil.getScriptForAddress(walletItem.walletBase.addressType, address);
    if (!walletItem.subscribedScriptMap.containsKey(script)) {
      return;
    }

    try {
      await _unsubscribeForWallet(walletItem, address);
    } finally {
      // 콜백은 이미 지워졌으므로 서버 해제가 실패해도 목록에서 빼야 다음 subscribeAddress가 실제로 다시 구독한다.
      walletItem.subscribedScriptMap.remove(script);
    }
    Logger.log('UnsubscribeAddress: ${walletItem.name} - $address dormant, unsubscribed');
  }

  /// 단일 주소를 실시간 구독합니다. dormant였던 주소가 재검증으로 다시 활성화됐을 때 사용
  Future<void> subscribeAddress(WalletItemBase walletItem, int index, String address, bool isChange) async {
    await _subscribeAddress(walletItem, index, address, isChange, _scriptStatusController);
  }

  /// 특정 유형(receive/change)의 주소에 대한 구독 처리
  /// 이미 사용 이력이 알려진 지갑(lastUsedIndex >= 0)이면, DB에 남아있는 잔액/미확정 트랜잭션이 있는
  /// 주소만 재구독하고, gap limit 트레일링 윈도우만 새로 스캔한다(0부터 재스캔하지 않음).
  /// 사용 이력이 전혀 없는 지갑(최초 구독)은 0부터 전체를 스캔해서 사용 여부를 새로 발견해야 한다.
  /// [minKnownUsedIndex]는 재동기화 등으로 usedIndex가 -1로 초기화된 직후에도, 이전에 이미
  /// 사용 이력이 확인됐던 인덱스를 하한선으로 남겨서 gap limit 스캔 범위가 그 밖으로 좁아지지
  /// 않도록 한다. gap limit 스캔은 연속된 미사용 구간을 만나면 멈추므로, 하한선 없이 -1부터
  /// 시작하면 gap limit보다 먼 인덱스에서 이미 발견됐던 사용 이력을 다시 찾지 못할 수 있다.
  Future<({List<ScriptStatus> scriptStatuses, int lastUsedIndex})> _subscribeWallet(
    WalletItemBase walletItem,
    bool isChange,
    StreamController<SubscribeScriptStreamDto> scriptStatusController, {
    int? minKnownUsedIndex,
  }) async {
    final lastUsedIndex = isChange ? walletItem.changeUsedIndex : walletItem.receiveUsedIndex;

    if (lastUsedIndex < 0) {
      return _scanAndSubscribeRange(walletItem, isChange, 0, minKnownUsedIndex ?? -1, scriptStatusController);
    }

    final activeAddresses = _addressRepository.getActiveUsedAddresses(walletItem.id, isChange);
    final activeAddressSet = activeAddresses.map((address) => address.address).toSet();
    final activeResults = await Future.wait([
      ...activeAddresses.map(
        (address) => _subscribeAddress(walletItem, address.index, address.address, isChange, scriptStatusController),
      ),
      // 잔액이 먼저 0으로 갱신된 뒤 실패한 주소도 거래내역까지 다시 처리한다.
      for (final script in _scriptSyncService.getFailedScripts(walletItem.id))
        if (script.isChange == isChange && !activeAddressSet.contains(script.address))
          _subscribeAddress(walletItem, script.index, script.address, isChange, scriptStatusController),
    ]);

    List<ScriptStatus> scriptStatuses = [for (final result in activeResults) result.scriptStatus];

    final scanResult = await _scanAndSubscribeRange(
      walletItem,
      isChange,
      lastUsedIndex + 1,
      lastUsedIndex,
      scriptStatusController,
    );
    scriptStatuses.addAll(scanResult.scriptStatuses);

    return (scriptStatuses: scriptStatuses, lastUsedIndex: scanResult.lastUsedIndex);
  }

  /// [startIndex]부터 시작해서, 사용된 주소가 발견될 때마다 gap limit만큼 범위를 확장하며 구독한다.
  Future<({List<ScriptStatus> scriptStatuses, int lastUsedIndex})> _scanAndSubscribeRange(
    WalletItemBase walletItem,
    bool isChange,
    int startIndex,
    int knownLastUsedIndex,
    StreamController<SubscribeScriptStreamDto> scriptStatusController,
  ) async {
    int currentAddressIndex = startIndex;
    int lastUsedIndex = knownLastUsedIndex;
    int addressScanLimit = lastUsedIndex + kSubscriptionGapLimit + 1;
    List<ScriptStatus> scriptStatuses = [];

    while (currentAddressIndex < addressScanLimit) {
      final result = await _subscribeAddressRange(
        walletItem,
        currentAddressIndex,
        addressScanLimit,
        isChange,
        scriptStatusController,
      );

      scriptStatuses.addAll(result.newScriptStatuses);

      if (result.maxUsedIndex > lastUsedIndex) {
        lastUsedIndex = result.maxUsedIndex;

        if (isChange) {
          walletItem.changeUsedIndex = lastUsedIndex;
        } else {
          walletItem.receiveUsedIndex = lastUsedIndex;
        }
      }

      if (lastUsedIndex >= currentAddressIndex) {
        addressScanLimit = lastUsedIndex + kSubscriptionGapLimit + 1;
      }

      currentAddressIndex = result.nextIndex;
    }

    return (scriptStatuses: scriptStatuses, lastUsedIndex: lastUsedIndex);
  }

  /// 주소 범위에 대한 구독 처리를 수행하는 공통 메서드
  Future<({List<ScriptStatus> newScriptStatuses, int maxUsedIndex, int nextIndex})> _subscribeAddressRange(
    WalletItemBase walletItem,
    int startIndex,
    int endIndex,
    bool isChange,
    StreamController<SubscribeScriptStreamDto> scriptStatusController,
  ) async {
    Map<int, String> addresses = ElectrumUtil.prepareAddressesMap(
      walletItem.walletBase,
      startIndex,
      endIndex,
      isChange,
    );

    if (addresses.isEmpty) {
      return (newScriptStatuses: <ScriptStatus>[], maxUsedIndex: -1, nextIndex: startIndex);
    }

    List<ScriptStatus> newScriptStatuses = <ScriptStatus>[];
    int maxUsedIndex = -1;

    final results = await Future.wait(
      addresses.entries.map(
        (entry) => _subscribeAddress(walletItem, entry.key, entry.value, isChange, scriptStatusController),
      ),
    );

    for (var result in results) {
      final scriptStatus = result.scriptStatus;

      if (scriptStatus.status != null) {
        maxUsedIndex = max(maxUsedIndex, scriptStatus.index);

        // 즉시 walletItem의 인덱스 업데이트
        if (isChange && scriptStatus.index > walletItem.changeUsedIndex) {
          walletItem.changeUsedIndex = scriptStatus.index;
        } else if (!isChange && scriptStatus.index > walletItem.receiveUsedIndex) {
          walletItem.receiveUsedIndex = scriptStatus.index;
        }
      }

      // 구독 중이어도 이전 동기화가 실패했을 수 있어 저장된 상태와 다시 비교한다.
      newScriptStatuses.add(scriptStatus);
    }

    return (newScriptStatuses: newScriptStatuses, maxUsedIndex: maxUsedIndex, nextIndex: startIndex + addresses.length);
  }

  /// 단일 주소에 대한 구독 처리를 수행하는 메서드
  Future<({ScriptStatus scriptStatus, bool isSubscribed})> _subscribeAddress(
    WalletItemBase walletItem,
    int derivationIndex,
    String address,
    bool isChange,
    StreamController<SubscribeScriptStreamDto> scriptStatusController,
  ) async {
    final script = ElectrumUtil.getScriptForAddress(walletItem.walletBase.addressType, address);
    final derivationPath = '${walletItem.walletBase.derivationPath}/${isChange ? 1 : 0}/$derivationIndex';

    // 이미 구독 중인 스크립트인지 확인
    final existingStatus = walletItem.subscribedScriptMap[script];

    ScriptStatus scriptStatus = ScriptStatus(
      derivationPath: derivationPath,
      address: address,
      index: derivationIndex,
      isChange: isChange,
      scriptPubKey: script,
      status: null,
      timestamp: DateTime.now(),
    );

    if (existingStatus != null) {
      // 이미 구독 중인 스크립트는 기존 상태를 재사용하고 새 구독 요청을 보내지 않음
      scriptStatus.status = existingStatus.status;
      return (scriptStatus: scriptStatus, isSubscribed: true);
    }

    var awaitingReply = true;
    var notifiedBeforeReply = false;

    /// 구독중인 스크립트의 상태 변경 이벤트 처리
    void onUpdate(String reversedScriptHash, String? newStatus) {
      if (awaitingReply) notifiedBeforeReply = true;
      // 새 상태 업데이트
      scriptStatus.status = newStatus;
      scriptStatus.timestamp = DateTime.now();
      _handleScriptUpdate(reversedScriptHash, scriptStatus, walletItem, scriptStatusController);
    }

    final key = (walletItem.id, script);
    final generation = _subscribeGenerations[key] = Object();
    final String? status;
    try {
      status = await _electrumService.subscribeScriptForWallet(
        walletItem.walletBase.addressType,
        address,
        walletId: walletItem.id,
        onUpdate: onUpdate,
      );
    } catch (_) {
      // 이 구독이 마지막 시도였으면, 응답 전에 온 알림이 목록에 넣었을 수 있는 항목도 지워 다음 구독이 다시 붙게 한다
      if (identical(_subscribeGenerations[key], generation)) {
        _subscribeGenerations.remove(key);
        walletItem.subscribedScriptMap.remove(script);
      }
      rethrow;
    }

    awaitingReply = false;
    // 응답보다 먼저 온 알림이 더 새 상태를 이미 반영했으면, 응답에 담긴 지난 상태로 덮지 않는다
    if (!notifiedBeforeReply) {
      scriptStatus.status = status;
      scriptStatus.timestamp = DateTime.now();
    }

    // 응답을 기다리는 사이 이 지갑이 해제했거나 다시 구독했으면 이 응답으로 목록을 되살리지 않는다
    if (identical(_subscribeGenerations[key], generation)) {
      _subscribeGenerations.remove(key);
      walletItem.subscribedScriptMap[script] = scriptStatus.toUnaddressedScriptStatus();
    }

    return (scriptStatus: scriptStatus, isSubscribed: false);
  }

  /// 인덱스 갱신과 구독 확장은 잔액 동기화와 같은 지갑별 큐에서 처리한다.
  void _handleScriptUpdate(
    String reversedScriptHash,
    ScriptStatus scriptStatus,
    WalletItemBase walletItem,
    StreamController<SubscribeScriptStreamDto> scriptStatusController,
  ) {
    // 이력이 모두 사라진 주소(멤풀에서 밀려난 미확정 거래뿐이던 주소)는 null로 알려진다.
    // 인덱스와 구독 범위는 건드리지 않고, 남은 미확정 잔액·거래·UTXO만 서버 기준으로 다시 맞춘다.
    if (scriptStatus.status == null) {
      final previous = walletItem.subscribedScriptMap[scriptStatus.scriptPubKey];
      if (previous == null || previous.status == null) return;
      walletItem.subscribedScriptMap[scriptStatus.scriptPubKey] = UnaddressedScriptStatus(
        scriptPubKey: scriptStatus.scriptPubKey,
        status: null,
        timestamp: scriptStatus.timestamp,
      );
      scriptStatusController.add(
        SubscribeScriptStreamDto(
          scriptStatus: scriptStatus.copy(),
          walletItem: walletItem,
          updateUsedIndex: false,
          retrySubscription: false,
          keepSubscribed: true,
        ),
      );
      return;
    }

    // 상태 변경 시 사용된 인덱스 업데이트 및 스캔 범위 확장
    final currentIndex = scriptStatus.isChange ? walletItem.changeUsedIndex : walletItem.receiveUsedIndex;
    final statusChanged = walletItem.subscribedScriptMap[scriptStatus.scriptPubKey]?.status != scriptStatus.status;

    // gap window 밖에서 발견한 이벤트는 usedIndex에 영향을 주면 안됨
    final withinGapReach = scriptStatus.index <= currentIndex + kSubscriptionGapLimit;

    // 상태 업데이트 반영
    walletItem.subscribedScriptMap[scriptStatus.scriptPubKey] = UnaddressedScriptStatus(
      scriptPubKey: scriptStatus.scriptPubKey,
      status: scriptStatus.status,
      timestamp: scriptStatus.timestamp,
    );

    // 큐로 넘기는 이벤트는 따로 떼어 낸 상태를 담는다(뒤에 오는 응답·알림이 이미 넘긴 이벤트를 바꾸지 않게)
    scriptStatusController.add(
      SubscribeScriptStreamDto(
        scriptStatus: scriptStatus.copy(),
        walletItem: walletItem,
        updateUsedIndex: withinGapReach,
        retrySubscription: statusChanged && scriptStatus.index >= currentIndex,
      ),
    );
  }

  /// 이 지갑의 구독 하나를 해제한다. 응답을 기다리는 같은 주소의 구독 시도도 무효로 해 늦은 응답이 목록을 되살리지 않게 한다
  Future<bool> _unsubscribeForWallet(WalletItemBase walletItem, String address) {
    final addressType = walletItem.walletBase.addressType;
    _subscribeGenerations.remove((walletItem.id, ElectrumUtil.getScriptForAddress(addressType, address)));
    return _electrumService.unsubscribeScriptForWallet(addressType, address, walletId: walletItem.id);
  }

  /// 특정 유형(receive/change)의 스크립트 구독 해제
  /// 실제로 구독 중일 수 있는 범위(활성 사용 주소 + gap limit 트레일링 윈도우)만 대상으로 한다.
  Future<void> _unsubscribeScript(WalletItemBase walletItem, bool isChange) async {
    final lastUsedIndex = isChange ? walletItem.changeUsedIndex : walletItem.receiveUsedIndex;

    final activeAddresses = _addressRepository.getActiveUsedAddresses(walletItem.id, isChange);
    final gapWindowAddresses =
        ElectrumUtil.prepareAddressesMap(
          walletItem.walletBase,
          lastUsedIndex + 1,
          lastUsedIndex + kSubscriptionGapLimit + 1,
          isChange,
        ).values;

    final addressesToUnsubscribe = [...activeAddresses.map((a) => a.address), ...gapWindowAddresses];

    await Future.wait(
      addressesToUnsubscribe.map((address) {
        return _unsubscribeForWallet(walletItem, address);
      }),
    );
  }
}
