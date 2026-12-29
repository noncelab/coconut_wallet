import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'ark_test_fakes.dart';

void main() {
  test('syncs asked for while one is running wait as one, not one each', () async {
    final backend = FakeArkBackend();
    final wallet = await fakeArkWalletProvider(backend: backend);
    await wallet.createNew();
    backend
      ..syncCount = 0
      ..syncGate = Completer<void>();

    final running = wallet.syncNow();
    await pumpEventQueue();
    final waiting = [for (var i = 0; i < 5; i++) wallet.syncNow()];
    backend.syncGate!.complete();
    await Future.wait([running, ...waiting]);

    expect(backend.syncCount, 2);
  });
}
