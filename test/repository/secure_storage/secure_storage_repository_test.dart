import 'dart:async';

import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('waitUntilProtectedDataAvailable', () {
    test('현재 상태를 확인하는 사이 온 잠금 해제 알림도 받는다', () async {
      final changes = StreamController<bool>.broadcast();
      var completed = false;

      final waiting = waitUntilProtectedDataAvailable(
        isAvailable: () async {
          changes.add(true);
          return false;
        },
        changes: changes.stream,
      ).then((_) => completed = true);

      await waiting.timeout(const Duration(seconds: 1));
      expect(completed, isTrue);
      expect(changes.hasListener, isFalse);
      await changes.close();
    });

    test('이미 사용 가능하면 알림 없이 끝나고 구독을 해제한다', () async {
      final changes = StreamController<bool>.broadcast();

      await waitUntilProtectedDataAvailable(isAvailable: () async => true, changes: changes.stream);

      expect(changes.hasListener, isFalse);
      await changes.close();
    });

    test('잠금 알림은 무시하고 해제 알림을 기다린다', () async {
      final changes = StreamController<bool>.broadcast();
      var completed = false;

      final waiting = waitUntilProtectedDataAvailable(
        isAvailable: () async => false,
        changes: changes.stream,
      ).then((_) => completed = true);
      await Future<void>.delayed(Duration.zero);
      changes.add(false);
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);

      changes.add(true);
      await waiting.timeout(const Duration(seconds: 1));
      expect(completed, isTrue);
      await changes.close();
    });

    test('알림 스트림이 오류를 내거나 닫히면 기다림을 멈춘다', () async {
      final failing = StreamController<bool>.broadcast();
      final waitingOnError = waitUntilProtectedDataAvailable(isAvailable: () async => false, changes: failing.stream);
      await Future<void>.delayed(Duration.zero);
      failing.addError(StateError('channel failed'));
      await waitingOnError.timeout(const Duration(seconds: 1));
      await failing.close();

      final closing = StreamController<bool>.broadcast();
      final waitingOnDone = waitUntilProtectedDataAvailable(isAvailable: () async => false, changes: closing.stream);
      await Future<void>.delayed(Duration.zero);
      await closing.close();
      await waitingOnDone.timeout(const Duration(seconds: 1));
    });
  });
}
