import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/repository/secure_storage/hot_wallet_secret_repository.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';

enum ArkSeedSource { created, restored }

class ArkWalletInfo {
  const ArkWalletInfo({
    required this.secretStorageKey,
    required this.fingerprint,
    required this.source,
    required this.backupVerified,
    required this.createdAt,
  });

  final String secretStorageKey;
  final String fingerprint;
  final ArkSeedSource source;
  final bool backupVerified;
  final DateTime createdAt;

  ArkWalletInfo copyWith({bool? backupVerified}) => ArkWalletInfo(
    secretStorageKey: secretStorageKey,
    fingerprint: fingerprint,
    source: source,
    backupVerified: backupVerified ?? this.backupVerified,
    createdAt: createdAt,
  );

  Map<String, dynamic> toJson() => {
    'secretStorageKey': secretStorageKey,
    'fingerprint': fingerprint,
    'source': source.name,
    'backupVerified': backupVerified,
    'createdAt': createdAt.toIso8601String(),
  };

  factory ArkWalletInfo.fromJson(Map<String, dynamic> json) => ArkWalletInfo(
    secretStorageKey: json['secretStorageKey'] as String,
    fingerprint: json['fingerprint'] as String,
    source: ArkSeedSource.values.byName(json['source'] as String),
    backupVerified: json['backupVerified'] as bool,
    createdAt: DateTime.parse(json['createdAt'] as String),
  );
}

/// 아크 지갑 시드는 핫월렛과 같은 암호화 저장소에, 정보는 SharedPreferences에 둠
class ArkWalletStore {
  ArkWalletStore(this._prefs, this._secrets);

  static const secretNamespace = 'ark_wallet';

  final SharedPrefsRepository _prefs;
  final HotWalletSecretRepository _secrets;

  ArkWalletInfo? read() {
    final encoded = _prefs.getStringOrNull(SharedPrefKeys.kArkWallet);
    if (encoded == null || encoded.isEmpty) return null;
    return ArkWalletInfo.fromJson(jsonDecode(encoded) as Map<String, dynamic>);
  }

  Future<ArkWalletInfo> save({
    required Uint8List mnemonic,
    required String fingerprint,
    required ArkSeedSource source,
  }) async {
    final storageKey = _secrets.newSecretStorageKey();
    await _secrets.create(storageKey: storageKey, mnemonic: mnemonic, passphrase: Uint8List(0));
    final info = ArkWalletInfo(
      secretStorageKey: storageKey,
      fingerprint: fingerprint,
      source: source,
      backupVerified: source != ArkSeedSource.created,
      createdAt: DateTime.now(),
    );
    await _write(info);
    return info;
  }

  Future<Uint8List> readMnemonic(ArkWalletInfo info) => _readMnemonic(info.secretStorageKey);

  Future<Uint8List> _readMnemonic(String storageKey) async {
    final plaintext = await _secrets.unlockAfterAuthentication(storageKey);
    plaintext.passphrase.fillRange(0, plaintext.passphrase.length, 0);
    return plaintext.mnemonic;
  }

  /// 설정만 사라진 지갑을 남은 니모닉으로 다시 기록. 백업 확인 여부는 알 수 없어 다시 묻게 함
  Future<ArkWalletInfo?> recover(
    Iterable<String> fingerprints,
    Future<String> Function(Uint8List mnemonic) fingerprintOf,
  ) async {
    for (final storageKey in await _secrets.getSecretStorageKeys()) {
      final mnemonic = await _readMnemonic(storageKey);
      final String fingerprint;
      try {
        fingerprint = await fingerprintOf(mnemonic);
      } finally {
        mnemonic.fillRange(0, mnemonic.length, 0);
      }
      if (!fingerprints.contains(fingerprint)) continue;
      final info = ArkWalletInfo(
        secretStorageKey: storageKey,
        fingerprint: fingerprint,
        source: ArkSeedSource.created,
        backupVerified: false,
        createdAt: DateTime.now(),
      );
      await _write(info);
      return info;
    }
    return null;
  }

  Future<void> markBackupVerified() async {
    final info = read();
    if (info == null) return;
    await _write(info.copyWith(backupVerified: true));
  }

  /// 아크 지갑은 sats가 기본
  BitcoinUnit readUnit() =>
      _prefs.getStringOrNull(SharedPrefKeys.kArkWalletUnit) == BitcoinUnit.bip177.name
          ? BitcoinUnit.bip177
          : BitcoinUnit.sats;

  Future<void> setUnit(BitcoinUnit unit) => _prefs.setStringAndConfirm(SharedPrefKeys.kArkWalletUnit, unit.name);

  ArkExitSession? readExit() {
    final encoded = _prefs.getStringOrNull(SharedPrefKeys.kArkWalletExit);
    if (encoded == null || encoded.isEmpty) return null;
    return ArkExitSession.fromJson(jsonDecode(encoded) as Map<String, dynamic>);
  }

  Future<void> saveExit(ArkExitSession? session) =>
      session == null
          ? _prefs.deleteSharedPrefsWithKey(SharedPrefKeys.kArkWalletExit)
          : _prefs.setStringAndConfirm(SharedPrefKeys.kArkWalletExit, jsonEncode(session.toJson()));

  List<ArkExitSession> readExitHistory() {
    final encoded = _prefs.getStringOrNull(SharedPrefKeys.kArkWalletExitHistory);
    if (encoded == null || encoded.isEmpty) return const [];
    return [for (final json in jsonDecode(encoded) as List) ArkExitSession.fromJson(json as Map<String, dynamic>)];
  }

  Future<void> saveExitHistory(List<ArkExitSession> exits) => _prefs.setStringAndConfirm(
    SharedPrefKeys.kArkWalletExitHistory,
    jsonEncode([for (final exit in exits) exit.toJson()]),
  );

  Map<int, String> readMemos() {
    final encoded = _prefs.getStringOrNull(SharedPrefKeys.kArkWalletMemos);
    if (encoded == null || encoded.isEmpty) return {};
    return (jsonDecode(encoded) as Map<String, dynamic>).map((id, memo) => MapEntry(int.parse(id), memo as String));
  }

  /// 빈 메모는 지움
  Future<void> setMemo(int movementId, String memo) async {
    final memos = readMemos();
    final trimmed = memo.trim();
    if (trimmed.isEmpty) {
      memos.remove(movementId);
    } else {
      memos[movementId] = trimmed;
    }
    await _writeMemos(memos);
  }

  /// 정보와 이 저장소의 시드를 모두 지움. 정보 없이 남은 시드도 함께
  List<ArkMovement> readRejectedSends() {
    final encoded = _prefs.getStringOrNull(SharedPrefKeys.kArkWalletRejectedSends);
    if (encoded == null) return const [];
    return [for (final json in jsonDecode(encoded) as List) ArkMovement.fromRejectedJson(json as Map<String, dynamic>)];
  }

  Future<void> addRejectedSend(ArkMovement movement) => _prefs.setStringAndConfirm(
    SharedPrefKeys.kArkWalletRejectedSends,
    jsonEncode([for (final sent in readRejectedSends()) sent.toRejectedJson(), movement.toRejectedJson()]),
  );

  bool readBalanceOutdated() => _prefs.getBool(SharedPrefKeys.kArkWalletBalanceOutdated);

  Future<void> setBalanceOutdated(bool outdated) =>
      outdated
          ? _prefs.setBoolAndConfirm(SharedPrefKeys.kArkWalletBalanceOutdated, true)
          : _prefs.deleteSharedPrefsWithKey(SharedPrefKeys.kArkWalletBalanceOutdated);

  List<ArkMovement> readPastMovements() {
    final encoded = _prefs.getStringOrNull(SharedPrefKeys.kArkWalletPastMovements);
    if (encoded == null || encoded.isEmpty) return const [];
    return [for (final json in jsonDecode(encoded) as List) ArkMovement.fromJson(json as Map<String, dynamic>)];
  }

  /// 다시 복원하면 bark 거래 번호가 1부터 다시 시작하므로, 겹치지 않는 음수 번호로 바꿔 메모와 함께 남김
  Future<void> keepPastMovements(List<ArkMovement> movements) async {
    final memos = readMemos();
    final past = readPastMovements();
    final taken = {...memos.keys, for (final movement in past) movement.id};
    var next = -1;
    final kept = <ArkMovement>[];
    for (final movement in movements) {
      if (past.any(movement.isSameAsPast)) continue;
      while (taken.contains(next)) {
        next--;
      }
      kept.add(movement.withId(next));
      final memo = memos.remove(movement.id);
      if (memo != null) memos[next] = memo;
      next--;
    }
    memos.removeWhere((id, _) => id > 0);
    await _prefs.setStringAndConfirm(
      SharedPrefKeys.kArkWalletPastMovements,
      jsonEncode([
        for (final movement in [...past, ...kept]) movement.toJson(),
      ]),
    );
    await _writeMemos(memos);
  }

  Future<void> _writeMemos(Map<int, String> memos) => _prefs.setStringAndConfirm(
    SharedPrefKeys.kArkWalletMemos,
    jsonEncode(memos.map((id, memo) => MapEntry('$id', memo))),
  );

  Future<void> clear() async {
    for (final key in await _secrets.getSecretStorageKeys()) {
      await _secrets.delete(key);
    }
    await _prefs.deleteSharedPrefsWithKey(SharedPrefKeys.kArkWallet);
    await _prefs.deleteSharedPrefsWithKey(SharedPrefKeys.kArkWalletMemos);
    await _prefs.deleteSharedPrefsWithKey(SharedPrefKeys.kArkWalletRejectedSends);
    await _prefs.deleteSharedPrefsWithKey(SharedPrefKeys.kArkWalletPastMovements);
    await _prefs.deleteSharedPrefsWithKey(SharedPrefKeys.kArkWalletBalanceOutdated);
    await _prefs.deleteSharedPrefsWithKey(SharedPrefKeys.kArkWalletExit);
    await _prefs.deleteSharedPrefsWithKey(SharedPrefKeys.kArkWalletExitHistory);
  }

  Future<void> _write(ArkWalletInfo info) => _prefs.setStringAndConfirm(SharedPrefKeys.kArkWallet, jsonEncode(info));
}
