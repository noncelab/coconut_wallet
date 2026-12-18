import 'dart:convert';

import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/utils/logger.dart';

/// 받을 예정인 주소를 남겨 둔 이유
enum PendingReceiveReason { arkExit, arkExitFeeReturn }

class PendingReceiveAddress {
  const PendingReceiveAddress({
    required this.walletId,
    required this.address,
    required this.index,
    required this.reason,
  });

  final int walletId;
  final String address;
  final int index;
  final PendingReceiveReason reason;

  Map<String, dynamic> toJson() => {'walletId': walletId, 'address': address, 'index': index, 'reason': reason.name};

  factory PendingReceiveAddress.fromJson(Map<String, dynamic> json) => PendingReceiveAddress(
    walletId: json['walletId'] as int,
    address: json['address'] as String,
    index: json['index'] as int,
    reason: PendingReceiveReason.values.byName(json['reason'] as String),
  );
}

/// 거래가 아직 들어오지 않았지만 곧 받을 주소. 사용됨으로 바꾸지 않고, 받기 주소를 고를 때 건너뜀
class PendingReceiveAddresses {
  PendingReceiveAddresses([SharedPrefsRepository? prefs]) : _prefs = prefs ?? SharedPrefsRepository();

  final SharedPrefsRepository _prefs;

  List<PendingReceiveAddress> read() {
    try {
      final encoded = _prefs.getStringOrNull(SharedPrefKeys.kPendingReceiveAddresses);
      if (encoded == null || encoded.isEmpty) return const [];
      return [
        for (final json in jsonDecode(encoded) as List) PendingReceiveAddress.fromJson(json as Map<String, dynamic>),
      ];
    } catch (error) {
      Logger.error('PendingReceiveAddresses: read failed: $error');
      return const [];
    }
  }

  Map<int, PendingReceiveReason> indexesOf(int walletId) => {
    for (final entry in read())
      if (entry.walletId == walletId) entry.index: entry.reason,
  };

  PendingReceiveReason? reasonOf(int walletId, String address) {
    for (final entry in read()) {
      if (entry.walletId == walletId && entry.address == address) return entry.reason;
    }
    return null;
  }

  Future<void> add(PendingReceiveAddress entry) =>
      _write([...read().where((known) => known.walletId != entry.walletId || known.address != entry.address), entry]);

  Future<void> remove(String address) => removeWhere((entry) => entry.address == address);

  Future<void> removeWhere(bool Function(PendingReceiveAddress entry) test) async {
    final entries = read();
    final kept = entries.where((entry) => !test(entry)).toList();
    if (kept.length != entries.length) await _write(kept);
  }

  Future<void> _write(List<PendingReceiveAddress> entries) async {
    try {
      await _prefs.setStringAndConfirm(
        SharedPrefKeys.kPendingReceiveAddresses,
        jsonEncode([for (final entry in entries) entry.toJson()]),
      );
    } catch (error) {
      Logger.error('PendingReceiveAddresses: write failed: $error');
    }
  }
}
