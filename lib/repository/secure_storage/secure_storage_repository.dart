import 'dart:async';
import 'dart:io';

import 'package:coconut_wallet/utils/logger.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SecureStorageRepository {
  SecureStorageRepository._internal();

  static final SecureStorageRepository _instance = SecureStorageRepository._internal();
  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  factory SecureStorageRepository() {
    return _instance;
  }

  Future<void> write({required String key, required String value}) async {
    await _storage.write(key: key, value: value);
  }

  Future<String?> read({required String key}) async {
    return await _storage.read(key: key);
  }

  Future<void> delete({required String key}) async {
    await _storage.delete(key: key);
  }

  Future<List<String>> getAllKeys() async {
    final Map<String, String> allValues = await _storage.readAll();
    return allValues.keys.toList();
  }

  Future<bool> isProtectedDataAvailable() async {
    if (!Platform.isIOS) return true;
    return await _storage.isCupertinoProtectedDataAvailable() ?? false;
  }

  Future<void> waitForProtectedData() async {
    if (!Platform.isIOS) return;
    await waitUntilProtectedDataAvailable(
      isAvailable: isProtectedDataAvailable,
      changes: _storage.onCupertinoProtectedDataAvailabilityChanged,
    );
  }

  Future<void> deleteAll() async {
    await _storage.deleteAll();
  }
}

/// 확인과 구독 사이의 잠금 해제 알림을 놓치지 않도록 구독 후 현재 상태 확인
@visibleForTesting
Future<void> waitUntilProtectedDataAvailable({
  required Future<bool> Function() isAvailable,
  required Stream<bool>? changes,
}) async {
  // 잠금 해제 이벤트 스트림이 없는 플랫폼은 기다릴 수단이 없어 바로 진행
  if (changes == null) return;
  final becameAvailable = Completer<void>();
  void stopWaiting() {
    if (!becameAvailable.isCompleted) becameAvailable.complete();
  }

  final subscription = changes.listen(
    (available) {
      if (available) stopWaiting();
    },
    onError: (Object error) {
      Logger.error('Protected data availability stream failed: $error');
      stopWaiting();
    },
    onDone: stopWaiting,
  );
  try {
    if (await isAvailable()) return;
    await becameAvailable.future;
  } finally {
    await subscription.cancel();
  }
}
