import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_exit_addresses.dart';
import 'package:coconut_wallet/repository/shared_preference/pending_receive_addresses.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late PendingReceiveAddresses pending;

  ArkExitSession exit(ArkExitPhase phase, {bool settled = false}) => ArkExitSession(
    vtxoIds: const ['v'],
    amountSats: 30000,
    destination: 'receive',
    feeReturnAddress: 'return',
    fundingSats: 3000,
    feeRateSatPerVb: 2,
    firstExpiryHeight: 1200,
    startedAt: DateTime(2026),
    phase: phase,
    feeReturned: settled,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    pending = PendingReceiveAddresses(
      SharedPrefsRepository()..setSharedPreferencesForTest(await SharedPreferences.getInstance()),
    );
    for (final (index, address, reason) in [
      (0, 'receive', PendingReceiveReason.arkExit),
      (1, 'return', PendingReceiveReason.arkExitFeeReturn),
    ]) {
      await pending.add(PendingReceiveAddress(walletId: 1, address: address, index: index, reason: reason));
    }
  });

  Future<List<String>> left(ArkExitSession session) async {
    await releaseArkExitAddresses(session, pending: pending);
    return [for (final entry in pending.read()) entry.address];
  }

  test('a running exit keeps both addresses reserved', () async {
    expect(await left(exit(ArkExitPhase.waiting)), ['receive', 'return']);
  });

  test('a finished exit still waiting for the return keeps both until the return confirms', () async {
    expect(await left(exit(ArkExitPhase.done)), ['receive', 'return']);
  });

  test('a failed exit frees the receive address but keeps the return address until settled', () async {
    expect(await left(exit(ArkExitPhase.failed)), ['return']);
  });

  test('a settled exit frees both addresses', () async {
    expect(await left(exit(ArkExitPhase.done, settled: true)), isEmpty);
  });

  test('an exit that never started frees what it reserved', () async {
    await releaseUnstartedArkExitAddresses(['receive', 'return'], pending: pending);
    expect(pending.read(), isEmpty);
  });
}
