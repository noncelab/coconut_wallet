import 'package:flutter_test/flutter_test.dart';

import 'ark_test_fakes.dart';

void main() {
  test('an export parked by a passing error is left to bark, not reported as failed', () async {
    final backend =
        FakeArkBackend()
          ..exportError = Exception(
            'offboard 3 could not complete yet (parked in Some(RegisteredWithServer)); it will be retried on the next sync',
          );
    final wallet = await fakeArkWalletProvider(backend: backend);
    await wallet.createNew();

    expect(await wallet.export('bcrt1qmine'), isNull);
  });

  test('any other export error still fails', () async {
    final backend = FakeArkBackend()..exportError = Exception('server refused the offboard');
    final wallet = await fakeArkWalletProvider(backend: backend);
    await wallet.createNew();

    expect(wallet.export('bcrt1qmine'), throwsException);
  });
}
