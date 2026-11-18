import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:crypto/crypto.dart';

enum YubikeyRecoveryFailure { invalidFormat, incorrect, throttled }

class YubikeyRecoveryException implements Exception {
  const YubikeyRecoveryException(this.reason, {this.retryAfter = Duration.zero});
  final YubikeyRecoveryFailure reason;
  final Duration retryAfter;
}

/// The enrollment UI owns the displayed string. Only the salted verifier leaves this draft.
class YubikeyRecoveryCode {
  YubikeyRecoveryCode() {
    reroll();
  }

  static final _random = Random.secure();
  static final _domain = utf8.encode('onl.coconut.wallet/yubikey/recovery/v1\u0000');
  static final _validInput = RegExp(r'^[0-9a-fA-FoOiIlL\s-]+$');
  static final _separators = RegExp(r'[\s-]');

  final _bytes = Uint8List(16);
  bool _disposed = false;

  String get display {
    _checkLive();
    final hex = _bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
    return [for (var i = 0; i < hex.length; i += 4) hex.substring(i, i + 4)].join('-');
  }

  void reroll() {
    _checkLive();
    for (var i = 0; i < _bytes.length; i++) {
      _bytes[i] = _random.nextInt(256);
    }
  }

  YubikeyRecoveryRecord? confirm(String input) {
    _checkLive();
    final salt = Uint8List.fromList(List.generate(16, (_) => _random.nextInt(256)));
    final record = YubikeyRecoveryRecord(salt: salt, hash: _hash(salt, _bytes));
    return matches(record, input) ? record : null;
  }

  /// Malformed input is distinct from a wrong, well-formed recovery attempt.
  static bool matches(YubikeyRecoveryRecord record, String input) => _matchesHex(record, _normalize(input));

  /// No guess is compared until its penalty has survived a storage acknowledgement.
  static Future<bool> matchesAfterRecording(
    YubikeyRecoveryRecord record,
    String input,
    Future<void> Function() recordAttempt,
  ) async {
    final hex = _normalize(input);
    await recordAttempt();
    return _matchesHex(record, hex);
  }

  static String _normalize(String input) {
    if (!_validInput.hasMatch(input)) throw const YubikeyRecoveryException(YubikeyRecoveryFailure.invalidFormat);
    final hex = input.replaceAll(_separators, '').toUpperCase().replaceAll('O', '0').replaceAll(RegExp('[IL]'), '1');
    if (hex.length != 32) throw const YubikeyRecoveryException(YubikeyRecoveryFailure.invalidFormat);
    return hex;
  }

  static bool _matchesHex(YubikeyRecoveryRecord record, String hex) {
    final bytes = Uint8List(16);
    try {
      for (var i = 0; i < bytes.length; i++) {
        bytes[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
      }
      return _hash(record.salt, bytes) == record.hash;
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  static Digest _hash(Uint8List salt, Uint8List bytes) {
    final input =
        Uint8List(_domain.length + salt.length + bytes.length)
          ..setAll(0, _domain)
          ..setAll(_domain.length, salt)
          ..setAll(_domain.length + salt.length, bytes);
    try {
      return sha256.convert(input);
    } finally {
      input.fillRange(0, input.length, 0);
    }
  }

  void dispose() {
    _disposed = true;
    _bytes.fillRange(0, _bytes.length, 0);
  }

  void _checkLive() {
    if (_disposed) throw StateError('Recovery code has been discarded');
  }
}
