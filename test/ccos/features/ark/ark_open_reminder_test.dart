import 'package:coconut_wallet/ccos/features/ark/ark_open_reminder.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_vtxo.dart';
import 'package:flutter_test/flutter_test.dart';

ArkVtxo _vtxo(int expiry, {bool locked = false}) =>
    ArkVtxo(id: '$expiry', amountSats: 5000, expiryHeight: expiry, kind: 'Pubkey', isLocked: locked);

void main() {
  final now = DateTime(2026, 12, 17);
  DateTime? at(List<ArkVtxo> vtxos) =>
      arkOpenReminderAt(vtxos: vtxos, tipHeight: 1000, lifetimeBlocks: 4320, windowBlocks: 144, now: now);
  DateTime after(int blocks) => now.add(const Duration(minutes: 10) * blocks);

  test('with no VTXOs there is nothing to remind', () {
    expect(at([]), isNull);
  });

  test('a renewal-scheduled VTXO leaves its renewed lifetime minus two windows after the server renews it', () {
    expect(at([_vtxo(5000)]), after(4000 - 144 + 4320 - 288));
  });

  test('the soonest VTXO decides', () {
    expect(at([_vtxo(5000), _vtxo(1200)]), after(200 - 144 + 4320 - 288));
  });

  test('a VTXO the server is renewing now counts from now', () {
    expect(at([_vtxo(1100)]), after(4320 - 288));
  });

  test('a held VTXO may not be scheduled yet, so it counts from its own expiry', () {
    expect(at([_vtxo(1432, locked: true)]), after(432 - 288));
  });

  test('never earlier than an hour', () {
    expect(at([_vtxo(1100, locked: true)]), after(6));
  });

  test('a fill still waiting for confirmations has no VTXO yet, so the app must open within one window', () {
    expect(
      arkOpenReminderAt(
        vtxos: const [],
        tipHeight: 1000,
        lifetimeBlocks: 4320,
        windowBlocks: 144,
        now: now,
        fillPending: true,
      ),
      after(144),
    );
  });
}
