import 'package:coconut_wallet/screens/ccos/ark/ark_vtxo_groups.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../ccos/features/ark/ark_test_fakes.dart';

void main() {
  test('VTXOs group as expiring, spendable and locked, leaving out empty groups', () {
    final due = fakeVtxo('due', expiry: 1100);
    final fine = fakeVtxo('fine', expiry: 5000);
    final locked = fakeVtxo('locked', locked: true);
    final renewing = fakeVtxo('renewing', expiry: 1050);

    final groups = groupArkVtxos(
      [due, fine, locked, renewing],
      expiringWithin: 144,
      isRenewing: (id) => id == 'renewing',
      tipHeight: 1000,
    );

    expect(groups.map((group) => group.kind), [
      ArkVtxoGroupKind.expiring,
      ArkVtxoGroupKind.spendable,
      ArkVtxoGroupKind.locked,
    ]);
    expect(groups[0].vtxos, [due]);
    expect(groups[1].vtxos, [fine]);
    expect(groups[2].vtxos, [locked, renewing]);
    expect(
      groupArkVtxos([fine], expiringWithin: 144, isRenewing: (_) => false, tipHeight: 1000).single.kind,
      ArkVtxoGroupKind.spendable,
    );
  });

  test('already expired VTXOs get their own group first, apart from the ones about to expire', () {
    final expired = fakeVtxo('expired', expiry: 1000);
    final due = fakeVtxo('due', expiry: 1100);

    final groups = groupArkVtxos([due, expired], expiringWithin: 144, isRenewing: (_) => false, tipHeight: 1000);

    expect(groups.map((group) => group.kind), [ArkVtxoGroupKind.expired, ArkVtxoGroupKind.expiring]);
    expect(groups[0].vtxos, [expired]);
    expect(groups[1].vtxos, [due]);
  });

  test('VTXOs at the exit depth limit need renewal unless they are expired or in use', () {
    final limited = fakeVtxo('limited', expiry: 5000, depthLimited: true);
    final limitedDue = fakeVtxo('limitedDue', expiry: 1100, depthLimited: true);
    final limitedExpired = fakeVtxo('limitedExpired', expiry: 900, depthLimited: true);
    final limitedLocked = fakeVtxo('limitedLocked', expiry: 5000, locked: true, depthLimited: true);
    final fine = fakeVtxo('fine', expiry: 5000);

    final groups = groupArkVtxos(
      [limited, limitedDue, limitedExpired, limitedLocked, fine],
      expiringWithin: 144,
      isRenewing: (_) => false,
      tipHeight: 1000,
    );

    expect(
      {for (final group in groups) group.kind: group.vtxos},
      {
        ArkVtxoGroupKind.expired: [limitedExpired],
        ArkVtxoGroupKind.needsRenewal: [limited, limitedDue],
        ArkVtxoGroupKind.spendable: [fine],
        ArkVtxoGroupKind.locked: [limitedLocked],
      },
    );
  });

  test('the lifetime used so far runs from expiry minus the server lifetime to expiry', () {
    expect(arkVtxoLifetimeUsed(fakeVtxo('a', expiry: 2000), tipHeight: 1500, lifetime: 1000), 0.5);
    expect(arkVtxoLifetimeUsed(fakeVtxo('a', expiry: 2000), tipHeight: 2500, lifetime: 1000), 1);
    expect(arkVtxoLifetimeUsed(fakeVtxo('a', expiry: 2000), tipHeight: 500, lifetime: 1000), 0);
    expect(arkVtxoLifetimeUsed(fakeVtxo('a', expiry: 2000), tipHeight: null, lifetime: 1000), isNull);
    expect(arkVtxoLifetimeUsed(fakeVtxo('a', expiry: 2000), tipHeight: 1500, lifetime: null), isNull);
  });
}
