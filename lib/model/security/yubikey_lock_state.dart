import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

enum YubikeyTransport { nfc, usb }

const _invalidRecord = FormatException('Invalid YubiKey lock record');

Uint8List _decodeBytes(Object? value, {int? length}) {
  if (value is! String || value.isEmpty) throw _invalidRecord;
  final bytes = base64Url.decode(value);
  if (base64UrlEncode(bytes) != value || (length != null && bytes.length != length)) throw _invalidRecord;
  return bytes.asUnmodifiableView();
}

DateTime _decodeDate(Object? value) {
  if (value is! String) throw _invalidRecord;
  final date = DateTime.tryParse(value);
  if (date == null || !date.isUtc || date.toIso8601String() != value) throw _invalidRecord;
  return date;
}

class YubikeyPublicKey {
  YubikeyPublicKey(Uint8List credentialId, Uint8List publicKeyCose)
    : credentialId = Uint8List.fromList(credentialId).asUnmodifiableView(),
      publicKeyCose = Uint8List.fromList(publicKeyCose).asUnmodifiableView() {
    if (!validIdLength(credentialId.length) || publicKeyCose.length != coseLength) throw _invalidRecord;
  }

  final Uint8List credentialId;
  final Uint8List publicKeyCose;

  static const coseLength = 77;
  static bool validIdLength(int length) => length >= 1 && length <= 1023;

  String get id => base64UrlEncode(credentialId);
}

class YubikeyCredential {
  YubikeyCredential({
    required this.key,
    required this.displayNumber,
    required DateTime createdAt,
    required this.transport,
    required this.signCount,
  }) : createdAt = createdAt.toUtc() {
    if (displayNumber < 1 || (signCount != null && !validSignCount(signCount))) throw _invalidRecord;
  }

  final YubikeyPublicKey key;
  final int displayNumber;
  final DateTime createdAt;
  final YubikeyTransport transport;
  final int? signCount;

  static bool validSignCount(Object? value) => value is int && value >= 0 && value <= 0xffffffff;

  YubikeyCredential withSignCount(int count) => YubikeyCredential(
    key: key,
    displayNumber: displayNumber,
    createdAt: createdAt,
    transport: transport,
    signCount: count,
  );

  Map<String, Object?> toJson() => {
    'credentialId': key.id,
    'publicKeyCose': base64UrlEncode(key.publicKeyCose),
    'displayNumber': displayNumber,
    'createdAt': createdAt.toIso8601String(),
    'transport': transport.name,
    'signCount': signCount,
  };

  factory YubikeyCredential.fromJson(Map<String, dynamic> json) => YubikeyCredential(
    key: YubikeyPublicKey(_decodeBytes(json['credentialId']), _decodeBytes(json['publicKeyCose'])),
    displayNumber: json['displayNumber'] as int,
    createdAt: _decodeDate(json['createdAt']),
    transport: YubikeyTransport.values.byName(json['transport'] as String),
    signCount: json['signCount'] as int?,
  );
}

class YubikeyRecoveryRecord {
  YubikeyRecoveryRecord({
    required Uint8List salt,
    required Digest hash,
    this.failures = 0,
    this.lastFailureAt,
    this.blockedUntil,
  }) : salt = Uint8List.fromList(salt).asUnmodifiableView(),
       hash = Digest(List<int>.unmodifiable(hash.bytes)) {
    final delay =
        blockedUntil == null || lastFailureAt == null ? Duration.zero : blockedUntil!.difference(lastFailureAt!);
    if (salt.length != 16 ||
        hash.bytes.length != 32 ||
        failures < 0 ||
        (failures == 0) != (lastFailureAt == null) ||
        (blockedUntil != null && (lastFailureAt == null || delay <= Duration.zero)) ||
        (delay != delayFor(failures) && delay != maximumWait)) {
      throw _invalidRecord;
    }
  }

  final Uint8List salt;
  final Digest hash;
  final int failures;
  final DateTime? lastFailureAt;
  final DateTime? blockedUntil;

  static const maximumWait = Duration(hours: 1);
  static Duration delayFor(int failures) =>
      failures < 5 ? Duration.zero : Duration(seconds: min(maximumWait.inSeconds, 30 << min(failures - 5, 7)));

  YubikeyRecoveryRecord withAttempts({int failures = 0, DateTime? lastFailureAt, DateTime? blockedUntil}) =>
      YubikeyRecoveryRecord(
        salt: salt,
        hash: hash,
        failures: failures,
        lastFailureAt: lastFailureAt,
        blockedUntil: blockedUntil,
      );

  Map<String, Object?> toJson() => {
    'version': 1,
    'salt': base64UrlEncode(salt),
    'hash': base64UrlEncode(hash.bytes),
    'failures': failures,
    'lastFailureAt': lastFailureAt?.toUtc().toIso8601String(),
    'blockedUntil': blockedUntil?.toUtc().toIso8601String(),
  };

  factory YubikeyRecoveryRecord.fromJson(Map<String, dynamic> json) {
    if (json['version'] is! int || json['version'] != 1) throw _invalidRecord;
    return YubikeyRecoveryRecord(
      salt: _decodeBytes(json['salt'], length: 16),
      hash: Digest(_decodeBytes(json['hash'], length: 32)),
      failures: json['failures'] as int,
      lastFailureAt: json['lastFailureAt'] == null ? null : _decodeDate(json['lastFailureAt']),
      blockedUntil: json['blockedUntil'] == null ? null : _decodeDate(json['blockedUntil']),
    );
  }
}

/// A missing record is a fresh installation. An explicit disable retains only its revision.
class YubikeyLockState {
  const YubikeyLockState.disabled({this.revision = 0})
    : credentials = const [],
      recovery = null,
      pausedForExpiry = false;

  YubikeyLockState.enrolled({
    required this.revision,
    required List<YubikeyCredential> credentials,
    required YubikeyRecoveryRecord this.recovery,
    this.pausedForExpiry = false,
  }) : credentials = List.unmodifiable(credentials) {
    if (revision < 1 ||
        credentials.isEmpty ||
        credentials.map((c) => c.key.id).toSet().length != credentials.length ||
        credentials.map((c) => c.displayNumber).toSet().length != credentials.length) {
      throw _invalidRecord;
    }
  }

  final int revision;
  final List<YubikeyCredential> credentials;
  final YubikeyRecoveryRecord? recovery;
  final bool pausedForExpiry;

  bool get enabledIntent => recovery != null;
  bool get isEnabled => enabledIntent && !pausedForExpiry;

  int get nextDisplayNumber {
    final used = credentials.map((c) => c.displayNumber).toSet();
    var number = 1;
    while (used.contains(number)) {
      number++;
    }
    return number;
  }

  YubikeyLockState updated({
    List<YubikeyCredential>? credentials,
    YubikeyRecoveryRecord? recovery,
    bool? pausedForExpiry,
  }) => YubikeyLockState.enrolled(
    revision: revision + 1,
    credentials: credentials ?? this.credentials,
    recovery: recovery ?? this.recovery!,
    pausedForExpiry: pausedForExpiry ?? this.pausedForExpiry,
  );

  Map<String, Object?> toJson() => {
    'schemaVersion': 1,
    'revision': revision,
    'enabledIntent': enabledIntent,
    'pausedForExpiry': pausedForExpiry,
    'credentials': credentials.map((c) => c.toJson()).toList(),
    'recovery': recovery?.toJson(),
  };

  factory YubikeyLockState.decode(String value) {
    // Do not propagate parser exceptions that can include the contents of the secure record.
    try {
      final json = jsonDecode(value) as Map<String, dynamic>;
      final revision = json['revision'] as int;
      if (json['schemaVersion'] is! int ||
          json['schemaVersion'] != 1 ||
          revision < 1 ||
          !json.containsKey('recovery')) {
        throw _invalidRecord;
      }
      final enabledIntent = json['enabledIntent'] as bool;
      final paused = json['pausedForExpiry'] as bool;
      final credentials = json['credentials'] as List;
      if (!enabledIntent) {
        if (paused || credentials.isNotEmpty || json['recovery'] != null) throw _invalidRecord;
        return YubikeyLockState.disabled(revision: revision);
      }
      return YubikeyLockState.enrolled(
        revision: revision,
        pausedForExpiry: paused,
        credentials: credentials.map((item) => YubikeyCredential.fromJson(item as Map<String, dynamic>)).toList(),
        recovery: YubikeyRecoveryRecord.fromJson(json['recovery'] as Map<String, dynamic>),
      );
    } catch (_) {
      throw _invalidRecord;
    }
  }
}
