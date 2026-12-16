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
  Future clearSharedPref() async {
    await _sharedPrefs.clear();
  }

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
    for (final key in keys) {
      await _sharedPrefs.remove(key);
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

  /// 모으기 계획을 읽지 못해도 기존 목표 수량 설정 및 지갑 삭제는 가능해야 한다.
  Map<String, dynamic> _savingPlans() {
    if (!isInitialized) return {};
    final raw = _sharedPrefs.get(SharedPrefKeys.kWalletSavingPlans);
    if (raw is! String || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : {};
    } on FormatException {
      return {};
    }
  }

  Map<int, SavingPlan> walletSavingPlans() {
    final result = <int, SavingPlan>{};
    for (final entry in _savingPlans().entries) {
      try {
        result[int.parse(entry.key)] = SavingPlan.fromJson(entry.value as Map<String, dynamic>);
      } catch (_) {
        // 일부 지갑의 저장값이 잘못되어도 유효한 계획들은 계속 표시한다.
        continue;
      }
    }
    return result;
  }

  Future<void> saveWalletPlan(int id, SavingPlan? plan) async {
    final values = _savingPlans();
    if (plan == null) {
      if (values.remove('$id') == null) return;
    } else {
      values['$id'] = plan.toJson();
    }
    await _persistTargetPreference(() => _sharedPrefs.setString(SharedPrefKeys.kWalletSavingPlans, jsonEncode(values)));
  }

  /// 지갑별 목표 수량 (sats)
  int? getWalletTargetSats(int walletId) {
    final String? encodedData = _sharedPrefs.getString(SharedPrefKeys.kWalletTargetSatsMap);
    if (encodedData == null || encodedData.isEmpty) return null;
    try {
      final Map<String, dynamic> decoded = json.decode(encodedData);
      final value = decoded[walletId.toString()];
      return value is int ? value : (value != null ? int.tryParse(value.toString()) : null);
    } catch (_) {
      return null;
    }
  }

  Future<void> setWalletTargetSats(int walletId, int targetSats) async {
    final String? encodedData = _sharedPrefs.getString(SharedPrefKeys.kWalletTargetSatsMap);
    final Map<String, int> map =
        encodedData != null && encodedData.isNotEmpty
            ? (json.decode(encodedData) as Map<String, dynamic>).map(
              (k, v) => MapEntry(k, v is int ? v : int.parse(v.toString())),
            )
            : {};
    final changed = map[walletId.toString()] != targetSats;
    map[walletId.toString()] = targetSats;
    await _persistTargetPreference(() => _sharedPrefs.setString(SharedPrefKeys.kWalletTargetSatsMap, json.encode(map)));
    if (changed) await saveWalletPlan(walletId, null);
  }

  Future<void> removeWalletTargetSats(int walletId) async {
    await saveWalletPlan(walletId, null);
    final String? encodedData = _sharedPrefs.getString(SharedPrefKeys.kWalletTargetSatsMap);
    if (encodedData == null || encodedData.isEmpty) return;
    final Map<String, int> map = (json.decode(encodedData) as Map<String, dynamic>).map(
      (k, v) => MapEntry(k, v is int ? v : int.parse(v.toString())),
    );
    map.remove(walletId.toString());
    await _persistTargetPreference(() => _sharedPrefs.setString(SharedPrefKeys.kWalletTargetSatsMap, json.encode(map)));
  }

  /// 지갑 목표 수량을 바꾼다. null이면 목표를 지우고 꺼 둔다(지갑 정보 화면과 같은 규칙).
  Future<void> updateWalletTarget(int walletId, int? targetSats) async {
    if (targetSats == null) {
      await removeWalletTargetSats(walletId);
    } else {
      await setWalletTargetSats(walletId, targetSats);
    }
    await setWalletTargetDisabled(walletId, targetSats == null);
  }

  bool isWalletTargetDisabled(int walletId) => getBool(SharedPrefKeys.walletTargetDisabled(walletId));

  Future<void> setWalletTargetDisabled(int walletId, bool disabled) async {
    await _persistTargetPreference(() => _sharedPrefs.setBool(SharedPrefKeys.walletTargetDisabled(walletId), disabled));
  }

  Future<void> _persistTargetPreference(Future<bool> Function() write) async {
    try {
      if (!await write()) throw StateError('Failed to save wallet target');
    } catch (_) {
      // SharedPreferences updates its cache before the platform confirms persistence.
      await _sharedPrefs.reload();
      rethrow;
    }
  }

  Future<void> removeWalletTargetDisabled(int walletId) async {
    await deleteSharedPrefsWithKey(SharedPrefKeys.walletTargetDisabled(walletId));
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
