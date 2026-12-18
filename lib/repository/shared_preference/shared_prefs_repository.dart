import 'dart:async';
import 'dart:convert';

import 'package:coconut_wallet/services/home/saving_plan.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/model/faucet/faucet_history.dart';
import 'package:coconut_wallet/model/node/electrum_server.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SharedPrefsRepository {
  late SharedPreferences _sharedPrefs;
  bool _isInitialized = false;
  SharedPreferences get sharedPrefs => _sharedPrefs;
  bool get isInitialized => _isInitialized;

  @Deprecated('Test code에서만 사용합니다')
  void setSharedPreferencesForTest(SharedPreferences sp) {
    _sharedPrefs = sp;
    _isInitialized = true;
  }

  static final SharedPrefsRepository _instance = SharedPrefsRepository._internal();

  factory SharedPrefsRepository() => _instance;

  SharedPrefsRepository._internal();

  Future<void> init() async {
    // init in main.dart
    _sharedPrefs = await SharedPreferences.getInstance();
    _isInitialized = true;
  }

  ({bool saved, List<int>? ids}) _readHodlInsightsWalletSelection() {
    final encoded = getStringOrNull(SharedPrefKeys.kHodlInsightsWalletIds);
    if (encoded == null) return (saved: false, ids: null);
    try {
      final decoded = jsonDecode(encoded);
      if (decoded == null) return (saved: true, ids: null);
      if (decoded is List && decoded.every((id) => id is int)) {
        return (saved: true, ids: decoded.cast<int>());
      }
    } on FormatException {
      return (saved: false, ids: null);
    }
    return (saved: false, ids: null);
  }

  /// 저장된 null(모든 지갑)과 저장값 없음·잘못된 저장값을 구분한다.
  bool get hasSavedHodlInsightsWalletSelection => _readHodlInsightsWalletSelection().saved;

  /// 저장 전에는 진입 위젯의 범위를 사용하고, 저장된 null은 명시적인 '모든 지갑'이다.
  List<int>? getHodlInsightsWalletIds({List<int>? fallback}) {
    final selection = _readHodlInsightsWalletSelection();
    return selection.saved ? selection.ids : fallback;
  }

  Future<void> setHodlInsightsWalletIds(List<int>? walletIds) async {
    try {
      if (!await _sharedPrefs.setString(SharedPrefKeys.kHodlInsightsWalletIds, jsonEncode(walletIds))) {
        throw StateError('Failed to save insights wallet selection');
      }
    } catch (_) {
      // setString updates the in-memory cache before the platform confirms persistence.
      await _sharedPrefs.reload();
      rethrow;
    }
  }

  Future<void> setSelectWalletGridView(bool grid) async {
    try {
      if (!await _sharedPrefs.setBool(SharedPrefKeys.kSelectWalletGridView, grid)) {
        throw StateError('Failed to save wallet selection layout');
      }
    } catch (_) {
      await _sharedPrefs.reload();
      rethrow;
    }
  }

  /// Common--------------------------------------------------------------------
  Future<void> clearSharedPref() => _serializeGoalWrite(() async {
    await _sharedPrefs.clear();
  });

  bool isContainsKey(String key) {
    return _sharedPrefs.containsKey(key);
  }

  Future deleteSharedPrefsWithKey(String key) async {
    await _sharedPrefs.remove(key);
  }

  bool getBool(String key) {
    return _sharedPrefs.getBool(key) ?? false;
  }

  Future setBool(String key, bool value) async {
    await _sharedPrefs.setBool(key, value);
  }

  /// [setBool]과 같지만, 기기 저장소가 저장을 확인했는지(true) 거절했는지(false)를 돌려준다.
  Future<bool> setBoolAndConfirm(String key, bool value) => _sharedPrefs.setBool(key, value);

  int getInt(String key) {
    return _sharedPrefs.getInt(key) ?? 0;
  }

  int? getIntOrNull(String key) {
    return _sharedPrefs.getInt(key);
  }

  Future setInt(String key, int value) async {
    await _sharedPrefs.setInt(key, value);
  }

  String getString(String key) {
    return _sharedPrefs.getString(key) ?? '';
  }

  Future setString(String key, String value) async {
    await _sharedPrefs.setString(key, value);
  }

  /// [setString]과 같지만, 기기 저장소가 저장을 확인했는지(true) 거절했는지(false)를 돌려준다.
  Future<bool> setStringAndConfirm(String key, String value) => _sharedPrefs.setString(key, value);

  String? getStringOrNull(String key) {
    return _sharedPrefs.getString(key);
  }

  double? getDouble(String key) {
    return _sharedPrefs.getDouble(key);
  }

  Future setDouble(String key, double value) async {
    await _sharedPrefs.setDouble(key, value);
  }

  /// Delete multiple keys at once
  Future<void> deleteMultipleKeys(List<String> keys) async {
    Future<void> removeKeys(Iterable<String> entries) async {
      for (final key in entries) {
        await _sharedPrefs.remove(key);
      }
    }

    if (keys.contains(SharedPrefKeys.kWalletGoalsV1)) {
      // 초기화 직전의 지연된 저장이 이전 목표를 되살리지 않도록 같은 큐에서 처리한다.
      await _serializeGoalWrite(() => removeKeys({..._legacyGoalKeys, ...keys}));
    } else {
      await removeKeys(keys);
    }
  }

  /// FaucetHistory-------------------------------------------------------------
  Future<void> saveFaucetHistory(FaucetRecord faucetHistory) async {
    final Map<int, FaucetRecord> faucetHistories = _getFaucetHistories();
    faucetHistories[faucetHistory.id] = faucetHistory;
    await _saveFaucetHistories(faucetHistories);
  }

  FaucetRecord getFaucetHistoryWithId(int id) {
    final Map<int, FaucetRecord> faucetHistories = _getFaucetHistories();
    if (faucetHistories.containsKey(id)) {
      return faucetHistories[id]!;
    } else {
      return FaucetRecord(id: id, dateTime: DateTime.now().millisecondsSinceEpoch, count: 0);
    }
  }

  Future<void> removeFaucetHistory(int id) async {
    Map<int, FaucetRecord> faucetHistories = _getFaucetHistories();
    faucetHistories.remove(id);
    await _saveFaucetHistories(faucetHistories);
  }

  Future<void> _saveFaucetHistories(Map<int, FaucetRecord> histories) async {
    final String encodedData = json.encode(histories.map((key, value) => MapEntry(key.toString(), value.toJson())));
    await _sharedPrefs.setString(SharedPrefKeys.kFaucetHistories, encodedData);
  }

  Map<int, FaucetRecord> _getFaucetHistories() {
    final String? encodedData = _sharedPrefs.getString(SharedPrefKeys.kFaucetHistories);
    if (encodedData == null) {
      return {};
    }
    final Map<String, dynamic> decodedData = json.decode(encodedData);
    return decodedData.map((key, value) => MapEntry(int.parse(key), FaucetRecord.fromJson(value)));
  }

  // 기존 세 종류의 키는 첫 통합 저장이 확인될 때까지 그대로 둔다.
  Iterable<String> get _legacyGoalKeys => _sharedPrefs.getKeys().where(
    (key) =>
        key == SharedPrefKeys.kWalletTargetSatsMap ||
        key == SharedPrefKeys.kWalletSavingPlans ||
        key.startsWith(SharedPrefKeys.walletTargetDisabledPrefix),
  );

  Map<String, dynamic> _legacyGoals({Object? Function(Object?, Object?)? planReviver}) {
    final goals = <String, dynamic>{};
    Map<String, dynamic> row(String id) => goals.putIfAbsent(id, () => <String, dynamic>{});
    Map<String, dynamic> readMap(String key) {
      final raw = _sharedPrefs.get(key);
      if (raw is! String || raw.isEmpty) return {};
      try {
        final decoded = jsonDecode(raw, reviver: key == SharedPrefKeys.kWalletSavingPlans ? planReviver : null);
        if (decoded is Map<String, dynamic>) return decoded;
      } on FormatException {
        // 손상된 계획이 다른 목표의 조회·수정을 막지 않게 한다.
      }
      return {};
    }

    readMap(SharedPrefKeys.kWalletTargetSatsMap).forEach((id, value) {
      final target = int.tryParse('$value');
      if (target != null) row(id)['target'] = target;
    });
    readMap(SharedPrefKeys.kWalletSavingPlans).forEach((id, value) => row(id)['plan'] = value);
    const prefix = SharedPrefKeys.walletTargetDisabledPrefix;
    for (final key in _legacyGoalKeys) {
      if (key.startsWith(prefix) && _sharedPrefs.get(key) == true) row(key.substring(prefix.length))['disabled'] = true;
    }
    return goals;
  }

  Future<void>? _goalWrites;
  Map<String, dynamic>? _beforeGoalWrite;

  Map<String, dynamic> _goals() {
    if (!isInitialized) return {};
    // SharedPreferences는 저장 결과를 받기 전에 캐시부터 갱신한다.
    if (_beforeGoalWrite != null) return _beforeGoalWrite!;
    return _decodeGoals(_sharedPrefs.get(SharedPrefKeys.kWalletGoalsV1)) ?? {};
  }

  /// 키가 없으면 이전 형식을 읽고, 통합 레코드가 손상된 경우에만 null을 반환한다.
  Map<String, dynamic>? _decodeGoals(Object? raw, {Object? Function(Object?, Object?)? reviver}) {
    if (raw == null) return _legacyGoals(planReviver: reviver);
    if (raw is! String) return null;
    try {
      final decoded = jsonDecode(raw, reviver: reviver);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  // 손상된 값도 백업과 롤백 시에는 원래 저장 타입을 유지한다.
  Future<bool> _writeGoalRecord(String key, Object value) => switch (value) {
    String text => _sharedPrefs.setString(key, text),
    int number => _sharedPrefs.setInt(key, number),
    double number => _sharedPrefs.setDouble(key, number),
    bool flag => _sharedPrefs.setBool(key, flag),
    List values => _sharedPrefs.setStringList(key, values.cast<String>()),
    _ => throw StateError('Unsupported wallet goals type'),
  };

  Map<String, dynamic> _goalRow(Map<String, dynamic> goals, int id) {
    final row = goals['$id'];
    return row is Map<String, dynamic> ? row : {};
  }

  // 지갑별 변경이 서로 덮어쓰지 않도록 읽기부터 쓰기까지 직렬화한다.
  Future<void> _editGoals(void Function(Map<String, dynamic> goals) edit) =>
      _serializeGoalWrite(() => _writeGoals(edit));

  Future<void> _serializeGoalWrite(Future<void> Function() write) async {
    final previous = _goalWrites;
    final done = Completer<void>();
    _goalWrites = done.future;
    try {
      if (previous != null) await previous;
      await write();
    } finally {
      if (_goalWrites == done.future) _goalWrites = null;
      done.complete();
    }
  }

  Future<void> _writeGoals(void Function(Map<String, dynamic> goals) edit) async {
    const key = SharedPrefKeys.kWalletGoalsV1;
    final previous = _sharedPrefs.get(key);
    // 1e999 등은 디코딩 시 무한대가 되어 다시 인코딩할 수 없다.
    // 편집 전에 중첩된 값까지 검사해 해당 숫자만 비우고 원본은 백업한다.
    Object? backup;
    final decoded = _decodeGoals(
      previous,
      reviver: (_, value) {
        if (value is double && !value.isFinite) {
          backup ??= previous ?? _sharedPrefs.get(SharedPrefKeys.kWalletSavingPlans);
          return null;
        }
        return value;
      },
    );
    if (decoded == null) backup = previous;
    final before = decoded ?? <String, dynamic>{};
    final next = Map<String, dynamic>.of(before);
    edit(next);
    final encoded = jsonEncode(next);
    if (encoded == previous) return;
    _beforeGoalWrite = before;
    try {
      // 읽기만 할 때는 복구하지 않는다. 최근 손상 원본의 백업이 성공해야 새 레코드를 쓴다.
      if (backup != null && !await _writeGoalRecord(SharedPrefKeys.kWalletGoalsCorruptBackup, backup!)) {
        throw StateError('Failed to back up wallet goals');
      }
      if (!await _sharedPrefs.setString(key, encoded)) throw StateError('Failed to save wallet goals');
    } catch (_) {
      await _sharedPrefs.reload();
      // 플랫폼이 쓰기를 적용한 뒤 실패를 반환한 경우에만 이전 레코드를 복원한다.
      if (_sharedPrefs.get(key) == encoded) {
        try {
          final restored = previous == null ? await _sharedPrefs.remove(key) : await _writeGoalRecord(key, previous);
          if (!restored) throw StateError('Failed to restore wallet goals');
        } finally {
          await _sharedPrefs.reload();
        }
      }
      rethrow;
    } finally {
      _beforeGoalWrite = null;
    }
    if (previous == null) {
      for (final oldKey in _legacyGoalKeys.toList()) {
        try {
          await _sharedPrefs.remove(oldKey);
        } catch (_) {
          // 이미 통합 키가 저장되었으므로 정리 실패가 저장 결과를 바꾸지 않는다.
          Logger.error('Failed to clean up legacy wallet goals');
        }
      }
    }
  }

  Map<int, SavingPlan> walletSavingPlans() {
    final plans = <int, SavingPlan>{};
    for (final entry in _goals().entries) {
      final row = entry.value;
      if (row is! Map || row['plan'] == null) continue;
      try {
        plans[int.parse(entry.key)] = SavingPlan.fromJson(row['plan'] as Map<String, dynamic>);
      } catch (_) {
        // 일부 지갑의 저장값이 잘못되어도 유효한 계획들은 계속 표시한다.
      }
    }
    return plans;
  }

  Future<void> saveWalletPlan(int id, SavingPlan? plan) => _editGoals((goals) {
    final row = Map<String, dynamic>.of(_goalRow(goals, id));
    if (plan == null) {
      row.remove('plan');
    } else {
      row['plan'] = plan.toJson();
    }
    if (row.isEmpty) {
      goals.remove('$id');
    } else {
      goals['$id'] = row;
    }
  });

  int? getWalletTargetSats(int walletId) {
    final target = _goalRow(_goals(), walletId)['target'];
    return target is int ? target : null;
  }

  bool isWalletTargetDisabled(int walletId) => _goalRow(_goals(), walletId)['disabled'] == true;

  Future<void> setWalletTargetSats(int walletId, int targetSats) => updateWalletTarget(walletId, targetSats);

  /// 지갑 자체를 삭제할 때는 비활성화 표시도 남기지 않는다.
  Future<void> removeWalletTargetSats(int walletId) => _editGoals((goals) => goals.remove('$walletId'));

  Future<void> updateWalletTarget(int walletId, int? targetSats) => updateWalletTargets({walletId: targetSats});

  Future<void> updateWalletTargets(Map<int, int?> changes) {
    if (changes.isEmpty) return Future.value();
    final targets = Map<int, int?>.of(changes);
    return _editGoals((goals) {
      targets.forEach((id, target) {
        if (target != null && target <= 0) throw ArgumentError('Wallet target must be positive');
        final old = _goalRow(goals, id);
        goals['$id'] = {
          if (target == null) 'disabled': true else 'target': target,
          if (target != null && old['target'] == target && old['plan'] != null) 'plan': old['plan'],
        };
      });
    });
  }

  /// 지갑별 마지막 재동기화 완료 시각------------------------------------------------
  DateTime? getWalletLastResyncTimestamp(int walletId) {
    final String? encodedData = _sharedPrefs.getString(SharedPrefKeys.kWalletLastResyncMap);
    if (encodedData == null || encodedData.isEmpty) return null;
    try {
      final Map<String, dynamic> decoded = json.decode(encodedData);
      final value = decoded[walletId.toString()];
      if (value == null) return null;
      final epochMillis = value is int ? value : int.tryParse(value.toString());
      return epochMillis != null ? DateTime.fromMillisecondsSinceEpoch(epochMillis) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> setWalletLastResyncTimestamp(int walletId, DateTime timestamp) async {
    final String? encodedData = _sharedPrefs.getString(SharedPrefKeys.kWalletLastResyncMap);
    final Map<String, int> map =
        encodedData != null && encodedData.isNotEmpty
            ? (json.decode(encodedData) as Map<String, dynamic>).map(
              (k, v) => MapEntry(k, v is int ? v : int.parse(v.toString())),
            )
            : {};
    map[walletId.toString()] = timestamp.millisecondsSinceEpoch;
    await _sharedPrefs.setString(SharedPrefKeys.kWalletLastResyncMap, json.encode(map));
  }

  /// 사용자 서버 정보-------------------------------------------------------------
  Future<List<ElectrumServer>?> getUserServers() async {
    final prefs = await SharedPreferences.getInstance();
    final serverJson = prefs.getString(SharedPrefKeys.kUserServers);

    Logger.log('💽 getUserServers: $serverJson');

    if (serverJson != null) {
      try {
        final serverData = jsonDecode(serverJson) as Map<String, dynamic>;
        final servers = <ElectrumServer>[];
        for (final server in serverData.entries) {
          servers.add(
            ElectrumServer.custom(
              server.value['host'] as String,
              server.value['port'] as int,
              server.value['ssl'] as bool,
              pinnedCertFingerprint: server.value['pinnedCertFingerprint'] as String?,
            ),
          );
        }
        return servers;
      } catch (e) {
        Logger.error('Failed to parse user server: $e');
        return null;
      }
    }
    return null;
  }

  /// 사용자 서버 추가 (키 기반으로 중복 확인, 이미 있으면 정보 갱신 - 인증서 지문 재승인 등)
  Future<void> addUserServer(ElectrumServer server) async {
    final existingServers = await getUserServers() ?? [];
    final serverKey = '${server.host}:${server.port}';

    existingServers.removeWhere((existing) => '${existing.host}:${existing.port}' == serverKey);
    existingServers.add(server);

    await saveUserServers(existingServers);
    Logger.log('User server added/updated: $serverKey');
  }

  /// 사용자 서버 목록 저장 (host:port를 키로 사용)
  Future<void> saveUserServers(List<ElectrumServer> servers) async {
    final prefs = await SharedPreferences.getInstance();
    final serversMap = <String, Map<String, dynamic>>{};

    for (final server in servers) {
      final key = '${server.host}:${server.port}';
      serversMap[key] = {
        'host': server.host,
        'port': server.port,
        'ssl': server.ssl,
        'pinnedCertFingerprint': server.pinnedCertFingerprint,
      };
    }

    await prefs.setString(SharedPrefKeys.kUserServers, jsonEncode(serversMap));
  }

  /// 사용자 서버 정보 삭제
  Future<void> removeUserServer(ElectrumServer server) async {
    final existingServers = await getUserServers();
    final serverKey = '${server.host}:${server.port}';
    existingServers?.removeWhere((existing) => '${existing.host}:${existing.port}' == serverKey);
    await saveUserServers(existingServers ?? []);
  }

  /// 사용자 서버 정보 삭제
  Future<void> clearUserServer() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(SharedPrefKeys.kUserServers);
  }

  /// coconut_lib의 older -> after 변환으로 백업 정보가 변경된 지갑 ID 관리
  Set<int> getWalletIdsWithUnacknowledgedOlderToAfterBackupUpdate() {
    final ids =
        _sharedPrefs.getStringList(SharedPrefKeys.kWalletIdsWithUnacknowledgedOlderToAfterBackupUpdate) ??
        const <String>[];
    return ids.map(int.tryParse).whereType<int>().toSet();
  }

  Future<void> addWalletIdsWithUnacknowledgedOlderToAfterBackupUpdate(Iterable<int> walletIds) async {
    final ids = getWalletIdsWithUnacknowledgedOlderToAfterBackupUpdate()..addAll(walletIds);
    await _sharedPrefs.setStringList(
      SharedPrefKeys.kWalletIdsWithUnacknowledgedOlderToAfterBackupUpdate,
      ids.map((id) => id.toString()).toList(),
    );
  }

  Future<void> addWalletIdWithUnacknowledgedOlderToAfterBackupUpdate(int walletId) async {
    await addWalletIdsWithUnacknowledgedOlderToAfterBackupUpdate([walletId]);
  }

  Future<void> removeWalletIdWithUnacknowledgedOlderToAfterBackupUpdate(int walletId) async {
    final ids = getWalletIdsWithUnacknowledgedOlderToAfterBackupUpdate()..remove(walletId);
    await _sharedPrefs.setStringList(
      SharedPrefKeys.kWalletIdsWithUnacknowledgedOlderToAfterBackupUpdate,
      ids.map((id) => id.toString()).toList(),
    );
  }

  bool hasUnacknowledgedOlderToAfterBackupUpdate(int walletId) {
    return getWalletIdsWithUnacknowledgedOlderToAfterBackupUpdate().contains(walletId);
  }

  /// 최초 연결 시 확립되어 이후 고정되는 genesis hash 기준값
  String? getBaselineGenesisHash() {
    return getStringOrNull(SharedPrefKeys.kBaselineGenesisHash);
  }

  Future<void> setBaselineGenesisHash(String genesisHash) async {
    await setString(SharedPrefKeys.kBaselineGenesisHash, genesisHash);
  }
}
