import 'package:flutter_test/flutter_test.dart';

import 'ark_test_fakes.dart';

void main() {
  test('an export bark still holds after an error is left to bark, not reported as failed', () async {
    final backend =
        FakeArkBackend()
          ..exportError = Exception('error broadcasting offboard tx a5a7: HttpResponse { status: 503 }')
          ..exportParkedSats = 17505;
    final wallet = await fakeArkWalletProvider(backend: backend);
    await wallet.createNew();

    expect(await wallet.export('bcrt1qmine', amountSats: 15000), isNull);
    expect(wallet.balance.pendingOffboard, 17505);
  });

  test(
    'an export error that leaves a new export movement is pending even if the pending balance did not grow',
    () async {
      final backend =
          FakeArkBackend()
            ..exportError = Exception('error broadcasting offboard tx a5a7: HttpResponse { status: 503 }')
            ..exportLeavesMovement = true;
      final wallet = await fakeArkWalletProvider(backend: backend);
      await wallet.createNew();

      expect(await wallet.export('bc1qsomeoneelse', amountSats: 15000), isNull);
    },
  );

  test('an export error that leaves nothing pending still fails', () async {
    final backend = FakeArkBackend()..exportError = Exception('server refused the offboard');
    final wallet = await fakeArkWalletProvider(backend: backend);
    await wallet.createNew();

    expect(wallet.export('bcrt1qmine'), throwsException);
  });
}
