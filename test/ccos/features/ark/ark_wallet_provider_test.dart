import 'package:coconut_lib/coconut_lib.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bark_bitcoin/bark_bitcoin.dart' as bark;
import 'package:coconut_wallet/ccos/features/ark/ark_balance.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_board.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_feature.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_vtxo.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_backend.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_background_sync.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_expiry_reminder.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_store.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_secret.dart';
import 'package:coconut_wallet/repository/secure_storage/hot_wallet_secret_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ark_test_fakes.dart';

class _Secrets extends Fake implements HotWalletSecretRepository {
  final Map<String, Uint8List> stored = {};
  var _next = 0;

  @override
  String newSecretStorageKey() => 'hot_wallet_secret_${_next++}';

  @override
  Future<void> create({required String storageKey, required Uint8List mnemonic, required Uint8List passphrase}) async =>
      stored[storageKey] = Uint8List.fromList(mnemonic);

  @override
  Future<HotWalletPlaintext> unlockAfterAuthentication(String storageKey) async =>
      HotWalletPlaintext(mnemonic: Uint8List.fromList(stored[storageKey]!), passphrase: Uint8List(0));

  @override
  Future<void> delete(String storageKey) async => stored.remove(storageKey);

  @override
  Future<List<String>> getSecretStorageKeys() async => stored.keys.toList();
}

class _UnavailableMemoStore extends ArkWalletStore {
  _UnavailableMemoStore(super.prefs, super.secrets);

  int? attemptedMovementId;

  @override
  Future<void> setMemo(int movementId, String memo) async {
    attemptedMovementId = movementId;
    throw StateError('memo storage unavailable');
  }
}

class _Backend with FakeArkVtxos, FakeArkMoves, FakeArkExit implements ArkWalletBackend {
  List<ArkMovement> movements = [];
  String address = 'tark1fakeaddress';
  int sendFee = 0;
  ArkPaymentException? sendError;
  bool sendTimesOut = false;
  Object? sendStartError;
  int syncCount = 0;
  Object? syncError;
  final List<(ArkPaymentRail, String, int)> sent = [];
  final List<int> invoiceAmounts = [];

  Completer<void>? syncGate;
  bool recoveryPending = false;

  @override
  Future<void> rebuild(String fingerprint, Uint8List mnemonic, {required Future<void> Function() beforeCommit}) =>
      beforeCommit();

  @override
  Future<void> sync(String fingerprint) async {
    syncCount++;
    await syncGate?.future;
    throwIfServerTimesOut();
    if (syncError case final error?) throw error;
  }

  @override
  Future<List<ArkMovement>> history(String fingerprint) async => movements;

  int addressCalls = 0;

  @override
  Future<String> newArkAddress(String fingerprint) async {
    addressCalls++;
    throwIfServerTimesOut();
    return address;
  }

  @override
  Future<ArkLightningInvoice> createLightningInvoice(String fingerprint, int amountSats, {String? description}) async {
    invoiceAmounts.add(amountSats);
    return ArkLightningInvoice(
      invoice: 'lnbcrt${amountSats}n1fake',
      paymentHash: 'hash-$amountSats',
      amountSats: amountSats,
      feeSats: 0,
    );
  }

  @override
  Future<int> estimateSendFee(String fingerprint, ArkPaymentRail rail, int amountSats) async => sendFee;

  @override
  Future<int?> send(
    String fingerprint,
    ArkPaymentRail rail,
    String destination,
    int amountSats, {
    bool invoiceHasAmount = false,
  }) async {
    if (sendTimesOut) throw const ArkServerTimeoutException();
    if (sendStartError case final error?) throw error;
    if (sendError case final error?) throw error;
    sent.add((rail, destination, amountSats));
    return 99;
  }

  final Set<String> wallets = {};
  final Set<String> opened = {};
  final List<String> openedWith = [];
  bool failCreate = false;
  bool failOpen = false;
  bool failBalance = false;
  Completer<void>? openGate;

  @override
  Future<String> fingerprintOf(Uint8List mnemonic) async => 'fp-${utf8.decode(mnemonic).split(' ').first}';

  @override
  Future<void> create(String fingerprint, Uint8List mnemonic, {required bool restore}) async {
    if (failCreate) throw StateError('bark failed');
    wallets.add(fingerprint);
    opened.add(fingerprint);
  }

  @override
  Future<void> open(String fingerprint, Uint8List mnemonic) async {
    await openGate?.future;
    if (failOpen) throw StateError('open failed');
    openedWith.add(utf8.decode(mnemonic));
    opened.add(fingerprint);
  }

  @override
  bool isOpen(String fingerprint) => opened.contains(fingerprint);

  @override
  Future<void> close(String fingerprint) async => opened.remove(fingerprint);

  void Function()? onBalance;
  ArkBalance balanceValue = ArkBalance.zero;

  @override
  Future<ArkBalance> balance(String fingerprint) async {
    onBalance?.call();
    if (failBalance) throw StateError('balance failed');
    return balanceValue;
  }

  @override
  Future<bool> isRecoveryPending(String fingerprint) async => recoveryPending;

  @override
  Future<List<String>> listFingerprints() async => wallets.toList();

  @override
  Future<void> wipeAll() async {
    wallets.clear();
    opened.clear();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPrefsRepository prefs;
  late _Secrets secrets;
  late _Backend backend;
  late FakeArkReminder reminder;
  final created = '${'zoo ' * 11}wrong';
  final restored = '${'abandon ' * 11}about';

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    SharedPreferences.setMockInitialValues({});
    // ignore: deprecated_member_use_from_same_package
    prefs = SharedPrefsRepository()..setSharedPreferencesForTest(await SharedPreferences.getInstance());
    secrets = _Secrets();
    backend = _Backend();
    reminder = FakeArkReminder();
  });

  ArkWalletProvider create({
    DateTime Function()? now,
    ArkWalletStore? store,
    ArkBackgroundSync? backgroundSync,
    bool remindToOpen = false,
    bool releaseInBackground = false,
  }) {
    final provider = ArkWalletProvider(
      store: store ?? ArkWalletStore(prefs, secrets),
      backend: backend,
      reminder: reminder,
      backgroundSync: backgroundSync,
      remindToOpen: remindToOpen,
      releaseInBackground: releaseInBackground,
      generateMnemonic: () async => Uint8List.fromList(utf8.encode(created)),
      now: now,
    );
    addTearDown(provider.dispose);
    return provider;
  }

  List<ArkCreateStep> recordSteps(ArkWalletProvider provider) {
    final steps = <ArkCreateStep>[];
    provider.addListener(() {
      final step = provider.step;
      if (step != null && (steps.isEmpty || steps.last != step)) steps.add(step);
    });
    return steps;
  }

  test('there is no wallet at first', () async {
    final provider = create();
    await provider.openAfterAppEntrance();

    expect(provider.state, ArkWalletState.none);
    expect(provider.hasWallet, isFalse);
  });

  test('a new wallet opens and still needs a backup', () async {
    final provider = create();
    final steps = recordSteps(provider);

    await provider.createNew();

    expect(provider.state, ArkWalletState.open);
    expect(provider.needsBackup, isTrue);
    expect(steps, [ArkCreateStep.creating, ArkCreateStep.ready]);
  });

  test('a wallet created from the start view stays in progress until its first backup screen closes', () async {
    final provider = create();
    final steps = <ArkCreateStep?>[];
    provider.addListener(() => steps.add(provider.step));

    await provider.createNew(holdForBackup: true);
    expect(provider.step, ArkCreateStep.backingUp);
    expect(provider.hasWallet, isTrue);

    provider.finishCreateBackup();
    expect(provider.step, ArkCreateStep.ready);
  });

  test('a restore syncs before the first balance so exits found again settle sooner', () async {
    final provider = create();
    final balances = <int>[];
    backend.onBalance = () => balances.add(backend.syncCount);
    await provider.restore(Uint8List.fromList(utf8.encode(restored)));
    expect(balances.first, greaterThan(0));
  });

  test('a restored wallet needs no backup', () async {
    final provider = create();
    final steps = recordSteps(provider);

    await provider.restore(Uint8List.fromList(utf8.encode(restored)));

    expect(provider.needsBackup, isFalse);
    expect(provider.info!.source, ArkSeedSource.restored);
    expect(steps, [ArkCreateStep.restoring, ArkCreateStep.findingFunds, ArkCreateStep.ready]);
  });

  test('a failed bark create stores nothing', () async {
    backend.failCreate = true;
    final provider = create();

    await expectLater(provider.createNew(), throwsStateError);

    expect(provider.state, ArkWalletState.none);
    expect(ArkWalletStore(prefs, secrets).read(), isNull);
    expect(secrets.stored, isEmpty);
  });

  test('bark data without stored info is kept at start, since deleting it cannot be undone', () async {
    backend.wallets.add('fp-leftover');
    final provider = create();

    await provider.openAfterAppEntrance();

    expect(backend.wallets, ['fp-leftover']);
    expect(provider.state, ArkWalletState.none);
  });

  test('a stored wallet opens with its words after app entrance', () async {
    final first = create();
    await first.createNew();
    await first.syncNow();
    backend.opened.clear();
    final provider = create();

    await provider.openAfterAppEntrance();

    expect(provider.state, ArkWalletState.open);
    expect(backend.openedWith, [created]);
  });

  group('server status', () {
    for (final (scenario, tip, vtxos, expectedLeft) in [
      ('already expired', 1000, [fakeVtxo('old', expiry: 999)], null),
      ('expires at the tip', 1000, [fakeVtxo('old', expiry: 1000)], null),
      ('locked', 1000, [fakeVtxo('busy', expiry: 1003, locked: true)], null),
      ('outside the window', 1000, [fakeVtxo('later', expiry: 1289)], null),
      ('unknown tip', null, [fakeVtxo('soon', expiry: 1001)], null),
      (
        'individually below dust',
        1000,
        [fakeVtxo('dust1', expiry: 1001, sats: 329), fakeVtxo('dust2', expiry: 1002, sats: 329)],
        null,
      ),
      ('one block and exactly the dust threshold', 1000, [fakeVtxo('soon', expiry: 1001, sats: 330)], 1),
      ('last block of the window', 1000, [fakeVtxo('later', expiry: 1288)], 288),
      (
        'mixed eligibility',
        1000,
        [
          fakeVtxo('later', expiry: 1100),
          fakeVtxo('old', expiry: 999),
          fakeVtxo('dust', expiry: 1001, sats: 329),
          fakeVtxo('busy', expiry: 1003, locked: true),
          fakeVtxo('soon', expiry: 1012),
        ],
        12,
      ),
    ]) {
      test('exit suggestion during an outage: $scenario', () async {
        final provider = create();
        await provider.createNew();
        backend
          ..tip = tip
          ..vtxoList = vtxos
          ..serverTimesOut = true
          ..serverReachable = false;
        await provider.syncNow();

        expect(provider.serverStatus, ArkServerStatus.down);
        expect(provider.exitSuggestionBlocksLeft, expectedLeft);
      });
    }

    test(
      'a server that stops answering is down once a call times out and the check fails too, and server work stops',
      () async {
        var now = DateTime(2026, 12, 10, 9);
        final provider = create(now: () => now);
        await provider.createNew();
        backend.serverTimesOut = true;
        backend.serverReachable = false;

        await provider.syncNow();
        expect(provider.serverStatus, ArkServerStatus.down);

        final syncs = backend.syncCount;
        now = now.add(const Duration(seconds: 10));
        await provider.syncNow();
        expect(backend.syncCount, syncs);
        await expectLater(provider.estimateFee(ArkPaymentRail.ark, 1000), throwsA(isA<ArkServerDownException>()));
      },
    );

    test('a slow call on a server that still answers the check is not an outage', () async {
      final provider = create();
      await provider.createNew();
      backend.serverTimesOut = true;

      await provider.syncNow();

      expect(provider.serverStatus, isNot(ArkServerStatus.down));
    });

    test('an error on a server that still answers is not an outage', () async {
      final provider = create();
      await provider.createNew();
      backend.syncError = StateError('vtxo amount too small');

      await provider.syncNow();
      await provider.syncNow();

      expect(provider.serverStatus, isNot(ArkServerStatus.down));
    });

    test('while down it checks again after the interval and syncs once the server is back', () async {
      var now = DateTime(2026, 12, 10, 9);
      final provider = create(now: () => now);
      await provider.createNew();
      backend.serverTimesOut = true;
      backend.serverReachable = false;
      await provider.syncNow();
      expect(provider.serverStatus, ArkServerStatus.down);

      backend.serverTimesOut = false;
      backend.serverReachable = true;
      final syncs = backend.syncCount;
      now = now.add(ArkWalletProvider.serverCheckInterval);
      await provider.syncNow();

      expect(provider.serverStatus, ArkServerStatus.online);
      expect(backend.syncCount, syncs + 1);
    });

    test('a server that answers the check but still times out on Ark calls stays down', () async {
      var now = DateTime(2026, 12, 10, 9);
      final provider = create(now: () => now);
      await provider.createNew();
      backend.serverTimesOut = true;
      backend.serverReachable = false;
      await provider.syncNow();
      expect(provider.serverStatus, ArkServerStatus.down);

      backend.serverReachable = true;
      now = now.add(ArkWalletProvider.serverCheckInterval);
      await provider.syncNow();

      expect(provider.serverStatus, ArkServerStatus.down);
    });

    test('retry checks right away instead of waiting for the interval', () async {
      final now = DateTime(2026, 12, 10, 9);
      final provider = create(now: () => now);
      await provider.createNew();
      backend.serverTimesOut = true;
      backend.serverReachable = false;
      await provider.syncNow();
      expect(provider.serverStatus, ArkServerStatus.down);

      backend.serverTimesOut = false;
      backend.serverReachable = true;
      await provider.retryServer();

      expect(provider.serverStatus, ArkServerStatus.online);
    });

    test('opening the wallet checks the server and marks it down when it does not answer', () async {
      await create().createNew();
      backend.opened.clear();
      backend.serverReachable = false;
      final provider = create();

      await provider.openAfterAppEntrance();

      expect(provider.state, ArkWalletState.open);
      expect(provider.serverStatus, ArkServerStatus.down);
    });

    test('a send that times out is shown as in progress, not failed', () async {
      final provider = create();
      await provider.createNew();
      backend.sendTimesOut = true;

      final result = await provider.send(ArkPaymentRail.ark, 'tark1someone', 1000);

      expect(result.outcome, ArkSendOutcome.pending);
    });

    test('a send that stops before paying ends as failed instead of staying in progress', () async {
      final provider = create();
      await provider.createNew();
      backend.sendStartError = const ArkServerDownException();

      final result = await provider.send(ArkPaymentRail.ark, 'tark1someone', 1000);

      expect(result.outcome, ArkSendOutcome.failed);
      expect(result.error, isA<ArkServerDownException>());
    });
  });

  test('an exit whose fee could not be sent is undone, a funded one is kept', () async {
    final provider = create();
    await provider.createNew();
    ArkExitSession session(ArkExitPhase phase) => ArkExitSession(
      vtxoIds: const ['a'],
      amountSats: 30000,
      destination: 'bcrt1qmine',
      fundingSats: 3000,
      feeRateSatPerVb: 2,
      firstExpiryHeight: 5000,
      startedAt: DateTime(2026, 12, 14),
      phase: phase,
    );

    await provider.beginExit(session(ArkExitPhase.funding));
    await provider.cancelUnfundedExit();
    expect(provider.exit, isNull);

    await provider.beginExit(session(ArkExitPhase.exiting));
    await provider.cancelUnfundedExit();
    expect(provider.exit?.phase, ArkExitPhase.exiting);
  });

  test('while the exit fee is still moving, the history already shows the exit in progress', () async {
    final provider = create();
    await provider.createNew();
    final startedAt = DateTime.utc(2026, 11, 19);
    await provider.beginExit(
      ArkExitSession(
        vtxoIds: const ['a'],
        amountSats: 30000,
        destination: 'bcrt1qmine',
        fundingSats: 3000,
        feeRateSatPerVb: 2,
        firstExpiryHeight: 5000,
        startedAt: startedAt,
        phase: ArkExitPhase.funding,
      ),
    );

    final starting = provider.movements.single;
    expect(starting.kind, ArkMovementKind.exit);
    expect(starting.isPending, isTrue);
    expect(starting.effectiveBalanceSats, -30000);

    backend.movements = [
      ArkMovement.fromBark(fakePaymentMovement(1, subsystem: 'bark.exit', kind: 'exit', effectiveSats: -30000)),
    ];
    await provider.syncNow();
    expect(provider.movements.map((movement) => movement.id), [1], reason: 'bark recorded the exit');
  });

  test('wiping removes the wallet everywhere', () async {
    final provider = create();
    await provider.createNew();

    await provider.wipe();

    expect(provider.state, ArkWalletState.none);
    expect(backend.wallets, isEmpty);
    expect(secrets.stored, isEmpty);
    expect(ArkWalletStore(prefs, secrets).read(), isNull);
  });

  test('the store cannot remove ark while a wallet exists', () async {
    final provider = create();
    expect(ArkFeature.status(provider, isActivated: true).canRemove, isTrue);

    await provider.createNew();

    final status = ArkFeature.status(provider, isActivated: true);
    expect(status.inUse, isTrue);
    expect(status.removeBlockedReason, t.ark_wallet.remove_blocked);
  });

  test('wiping while the wallet is still opening ends with no wallet', () async {
    await create().createNew();
    backend.opened.clear();
    final gate = Completer<void>();
    backend.openGate = gate;
    final provider = create();

    final opening = provider.openAfterAppEntrance();
    await Future<void>.delayed(Duration.zero);
    final wiping = provider.wipe();
    gate.complete();
    await opening;
    await wiping;

    expect(provider.state, ArkWalletState.none);
    expect(provider.hasWallet, isFalse);
    expect(backend.wallets, isEmpty);
    expect(backend.opened, isEmpty);
  });

  test('a seed left without wallet info is removed at start', () async {
    secrets.stored['hot_wallet_secret_orphan'] = Uint8List.fromList(utf8.encode(created));
    final provider = create();

    await provider.openAfterAppEntrance();

    expect(secrets.stored, isEmpty);
  });

  test('an opened wallet stays open when reading its balance fails', () async {
    await create().createNew();
    backend.opened.clear();
    backend.failBalance = true;
    final provider = create();

    await provider.openAfterAppEntrance();

    expect(provider.state, ArkWalletState.open);
  });

  test('balance counts as known only after a successful open', () async {
    await create().createNew();
    backend.opened.clear();
    backend.failOpen = true;
    final provider = create();

    await provider.openAfterAppEntrance();

    expect(provider.state, ArkWalletState.failed);
    expect(provider.isBalanceKnown, isFalse);
  });

  ArkMovement movement(
    int id, {
    String subsystem = 'bark.arkoor',
    String kind = 'receive',
    String status = 'successful',
    int sats = 1000,
    String? hash,
  }) => ArkMovement.fromBark(
    bark.Movement(
      id: id,
      status: status,
      subsystemName: subsystem,
      subsystemKind: kind,
      metadataJson: '{}',
      intendedBalanceSats: sats,
      effectiveBalanceSats: sats,
      offchainFeeSats: 0,
      sentToAddresses: const [],
      receivedOnAddresses: const [],
      inputVtxoIds: const [],
      outputVtxoIds: const [],
      exitedVtxoIds: const [],
      createdAt: '2026-11-18T10:00:0${id % 10}Z',
      updatedAt: '2026-11-18T10:00:00Z',
      paymentHash: hash,
    ),
  );

  group('activity', () {
    test('an open wallet syncs its history newest first and hides empty failures', () async {
      backend.movements = [movement(1), movement(2, status: 'failed', sats: 0), movement(3)];
      final provider = create();
      await provider.createNew();

      await provider.syncNow();

      expect(backend.syncCount, greaterThan(0));
      expect(provider.movements.map((m) => m.id), [3, 1]);
      expect(provider.arkAddress, backend.address);
    });

    test('an invoice keeps syncing fast until it is paid, even with the receive screen closed', () async {
      final provider = create();
      await provider.createNew();
      expect(provider.syncInterval, const Duration(seconds: 30));

      final invoice = await provider.createInvoice(1000);
      expect(provider.syncInterval, const Duration(seconds: 3));
      expect(provider.isInvoicePaid(invoice.paymentHash), isFalse);
      await provider.syncNow();
      expect(provider.syncInterval, const Duration(seconds: 3));

      backend.movements = [movement(5, subsystem: 'bark.lightning_receive', hash: invoice.paymentHash)];
      await provider.syncNow();
      expect(provider.isInvoicePaid(invoice.paymentHash), isTrue);
      expect(provider.syncInterval, const Duration(seconds: 30));
    });

    test('a Lightning send that is still on its way keeps syncing fast until it settles', () async {
      final provider = create();
      await provider.createNew();

      backend.movements = [movement(7, subsystem: 'bark.lightning_send', kind: 'send', status: 'pending', sats: -2000)];
      await provider.syncNow();
      expect(provider.syncInterval, const Duration(seconds: 3));

      backend.movements = [
        movement(7, subsystem: 'bark.lightning_send', kind: 'send', status: 'successful', sats: -2000),
      ];
      await provider.syncNow();
      expect(provider.syncInterval, const Duration(seconds: 30));
    });

    test('a failed invoice stops the fast sync, though failed receives are hidden from history', () async {
      final provider = create();
      await provider.createNew();
      final invoice = await provider.createInvoice(1000);

      backend.movements = [
        movement(5, subsystem: 'bark.lightning_receive', hash: invoice.paymentHash, status: 'failed', sats: 0),
      ];
      await provider.syncNow();

      expect(provider.syncInterval, const Duration(seconds: 30));
    });

    test('an unpaid invoice stops the fast sync after an hour, and every open invoice is waited for', () async {
      var now = DateTime(2026, 11, 19, 12);
      final provider = create(now: () => now);
      await provider.createNew();
      await provider.createInvoice(1000);
      now = now.add(const Duration(minutes: 30));
      await provider.createInvoice(2000);

      now = now.add(const Duration(minutes: 31));
      await provider.syncNow();
      expect(provider.syncInterval, const Duration(seconds: 3));

      now = now.add(const Duration(minutes: 30));
      await provider.syncNow();
      expect(provider.syncInterval, const Duration(seconds: 30));
    });

    test('a send reports the state bark recorded', () async {
      final provider = create();
      await provider.createNew();
      backend.movements = [movement(99, kind: 'send', sats: -500)];

      final sent = await provider.send(ArkPaymentRail.ark, 'tark1to', 500);
      expect(sent.outcome, ArkSendOutcome.sent);
      expect(backend.sent.single, (ArkPaymentRail.ark, 'tark1to', 500));

      backend.movements = [movement(99, subsystem: 'bark.lightning_send', kind: 'send', status: 'pending', sats: -500)];
      expect((await provider.send(ArkPaymentRail.lightningInvoice, 'lnbcrt1', 500)).outcome, ArkSendOutcome.pending);

      backend.sendError = ArkPaymentException(StateError('refused'));
      expect((await provider.send(ArkPaymentRail.ark, 'tark1to', 500)).outcome, ArkSendOutcome.failed);
    });

    test('wiping stops syncing', () async {
      final provider = create();
      await provider.createNew();

      await provider.wipe();

      expect(provider.isSyncing, isFalse);
      expect(provider.movements, isEmpty);
    });
  });

  test('a failed server sync still reloads the history, as a dust VTXO fails every refresh', () async {
    final provider = create();
    await provider.createNew();
    await provider.syncNow();
    backend.syncError = StateError('vtxo amount must be at least 0.00000330 BTC to participate in a round');
    backend.movements = [
      ArkMovement(
        id: 17,
        status: ArkMovementStatus.successful,
        subsystemName: 'bark.exit',
        subsystemKind: 'start',
        metadataJson: '{}',
        effectiveBalanceSats: -20000,
        offchainFeeSats: 0,
        sentTo: const [],
        receivedOn: const [],
        inputVtxoIds: const ['a'],
        outputVtxoIds: const [],
        createdAt: DateTime(2026, 11, 19),
      ),
    ];

    await provider.syncNow();

    expect(provider.movements.single.status, ArkMovementStatus.successful);
  });

  test('a new wallet takes its receive address only after the first sync', () async {
    backend.syncGate = Completer<void>();
    final provider = create();
    await provider.createNew();
    await Future<void>.delayed(Duration.zero);
    expect(provider.arkAddress, isNull);

    backend.syncGate!.complete();
    await provider.syncNow();
    expect(provider.arkAddress, backend.address);
  });

  test('reopening with the server reachable takes the receive address once, without waiting for a sync', () async {
    final first = create();
    await first.createNew();
    await first.syncNow();
    backend.opened.clear();
    backend.syncGate = Completer<void>();
    final calls = backend.addressCalls;
    final provider = create();
    await provider.openAfterAppEntrance();
    await Future<void>.delayed(Duration.zero);

    expect(provider.arkAddress, backend.address);
    backend.syncGate!.complete();
    await provider.syncNow();
    expect(backend.addressCalls, calls + 1);
  });

  test('while recovery is pending, the receive address waits for a sync', () async {
    backend
      ..recoveryPending = true
      ..syncGate = Completer<void>();
    final provider = create();
    await provider.createNew();
    await Future<void>.delayed(Duration.zero);
    expect(provider.arkAddress, isNull);

    backend.syncGate!.complete();
    await provider.syncNow();
    expect(provider.arkAddress, backend.address);
  });

  group('VTXOs', () {
    setUp(() => NetworkType.setNetworkType(NetworkType.mainnet));
    tearDown(() => NetworkType.setNetworkType(NetworkType.regtest));

    test('a sync reads the VTXOs soonest expiry first', () async {
      backend.vtxoList = [
        fakeVtxo('a', expiry: 1100),
        fakeVtxo('b', expiry: 5000),
        fakeVtxo('c', expiry: 1050, locked: true),
      ];
      backend.tip = 1000;
      final provider = create();
      await provider.createNew();

      await provider.syncNow();

      expect(provider.vtxos.map((vtxo) => vtxo.id), ['c', 'a', 'b']);
      expect(provider.tipHeight, 1000);
    });

    test('a VTXO the server should have renewed by now asks for an exit', () async {
      backend.vtxoList = [fakeVtxo('late', expiry: 1100), fakeVtxo('fine', expiry: 2000)];
      backend.tip = 1000;
      final provider = create();
      await provider.createNew();

      await provider.syncNow();

      expect(provider.renewMissedBlocksLeft, 100);
    });

    test(
      'before the missed window, or for dust, locked, renewing or expired VTXOs, nothing asks for an exit',
      () async {
        backend.vtxoList = [
          fakeVtxo('expired', expiry: 990),
          fakeVtxo('dust', sats: 120, expiry: 1010),
          fakeVtxo('locked', expiry: 1020, locked: true),
          fakeVtxo('renewing', expiry: 1030),
          fakeVtxo('scheduled', expiry: 1000 + ArkWalletProvider.renewMissedBlocks + 1),
        ];
        backend.renewing = {'renewing'};
        backend.tip = 1000;
        final provider = create();
        await provider.createNew();

        await provider.syncNow();

        expect(provider.renewMissedBlocksLeft, isNull);
      },
    );

    test('the server VTXO lifetime is read after a sync', () async {
      backend.lifetime = 4320;
      final provider = create();
      await provider.createNew();

      await provider.syncNow();

      expect(provider.vtxoLifetime, 4320);
    });

    test('a failed VTXO read keeps the wallet usable', () async {
      final provider = create();
      await provider.createNew();
      backend.tip = null;

      await provider.syncNow();

      expect(provider.tipHeight, isNull);
      expect(provider.renewMissedBlocksLeft, isNull);
    });
  });

  group('memo', () {
    test('a send keeps its memo on the movement it made', () async {
      final provider = create();
      await provider.createNew();

      await provider.send(ArkPaymentRail.ark, 'tark1to', 500, memo: ' Coffee ');

      expect(provider.memoOf(99), 'Coffee');
    });

    test(
      'a payment refused without a movement keeps its memo on the recorded attempt, no memo writes nothing',
      () async {
        final store = _UnavailableMemoStore(prefs, secrets);
        final provider = create(store: store);
        await provider.createNew();
        final cause = StateError('interrupted');
        backend.sendError = ArkPaymentException(cause);
        final result = await provider.send(ArkPaymentRail.ark, 'tark1to', 500, memo: 'Coffee');
        expect(result.movementId, isNull);
        expect(result.outcome, ArkSendOutcome.failed);
        expect(store.attemptedMovementId, isNegative);
        store.attemptedMovementId = null;

        backend.sendError = ArkPaymentException(cause, movementId: 5);
        await provider.send(ArkPaymentRail.ark, 'tark1to', 500);
        expect(store.attemptedMovementId, isNull);
      },
    );

    for (final paymentFailed in [false, true]) {
      test('a memo write failure preserves the send result when paymentFailed is $paymentFailed', () async {
        final store = _UnavailableMemoStore(prefs, secrets);
        final provider = create(store: store);
        await provider.createNew();
        final cause = paymentFailed ? StateError('interrupted') : null;
        if (cause != null) backend.sendError = ArkPaymentException(cause, movementId: 99);
        final result = await provider.send(ArkPaymentRail.ark, 'tark1to', 500, memo: 'Coffee');
        expect(store.attemptedMovementId, 99);
        expect(result.movementId, 99);
        expect(result.outcome, paymentFailed ? ArkSendOutcome.failed : ArkSendOutcome.sent);
        expect(result.error, cause);
      });
    }

    test('a memo can be edited, cleared and survives a restart', () async {
      final provider = create();
      await provider.createNew();

      await provider.setMemo(7, 'Rent');
      expect(create().memoOf(7), 'Rent');

      await provider.setMemo(7, '  ');
      expect(provider.memoOf(7), isNull);
    });

    test('wiping removes the memos', () async {
      final provider = create();
      await provider.createNew();
      await provider.setMemo(7, 'Rent');

      await provider.wipe();

      expect(create().memoOf(7), isNull);
    });
  });

  test('a payment that arrives after opening is announced once', () async {
    backend.movements = [movement(1)];
    final provider = create();
    final announced = <int>[];
    provider.received.listen((movement) => announced.add(movement.id));
    await provider.createNew();
    await provider.syncNow();

    backend.movements = [
      movement(1),
      movement(2, sats: 500),
      movement(3, kind: 'send', sats: -100),
      movement(4, subsystem: 'bark.lightning_receive', status: 'pending'),
    ];
    await provider.syncNow();
    await provider.syncNow();
    backend.movements = [...backend.movements.take(3), movement(4, subsystem: 'bark.lightning_receive')];
    await provider.syncNow();
    await Future<void>.delayed(Duration.zero);

    expect(announced, [2, 4]);
  });

  group('exit notifications', () {
    test('tells when notifications are off and turning them on asks the system', () async {
      reminder.access_ = ArkNotificationAccess.askable;
      final provider = create();
      await provider.createNew();
      await provider.syncNow();

      expect(provider.remindersOff, isTrue);
      expect(provider.remindersBlocked, isFalse);

      reminder.grantOnAsk = true;
      await provider.allowReminders();

      expect(reminder.asked, 1);
      expect(provider.remindersOff, isFalse);
    });

    test('once the system no longer asks, turning them on opens the app settings', () async {
      reminder.access_ = ArkNotificationAccess.blocked;
      final provider = create();
      await provider.createNew();
      await provider.syncNow();

      expect(provider.remindersBlocked, isTrue);
      await provider.allowReminders();

      expect(reminder.asked, 0);
      expect(reminder.settingsOpened, 1);
    });

    test(
      'a wallet schedules the daily background sync and wiping it cancels both the sync and the open reminder',
      () async {
        final background = FakeArkBackgroundSync();
        final provider = create(backgroundSync: background);
        await provider.createNew();

        expect(background.scheduled, 1);

        await provider.wipe();

        expect(background.cancelled, 1);
        expect(reminder.openCalls.last, isNull);
      },
    );

    test('where background sync is not relied on, each sync moves the open reminder', () async {
      NetworkType.setNetworkType(NetworkType.mainnet);
      final now = DateTime(2026, 12, 17);
      backend
        ..lifetime = 4320
        ..tip = 1000
        ..vtxoList = [const ArkVtxo(id: 'a', amountSats: 5000, expiryHeight: 5000, kind: 'Pubkey', isLocked: false)];
      final provider = create(now: () => now, remindToOpen: true);
      await provider.createNew();
      await provider.syncNow();

      expect(reminder.openCalls.last, now.add(const Duration(minutes: 10) * (4000 - 144 + 4320 - 288)));
    });

    test('right after the first fill there is no VTXO yet, so the open reminder comes within a day', () async {
      NetworkType.setNetworkType(NetworkType.mainnet);
      final now = DateTime(2026, 12, 17);
      backend
        ..lifetime = 4320
        ..balanceValue = const ArkBalance(
          spendable: 0,
          pendingInRound: 0,
          pendingBoard: 100000,
          pendingExit: 0,
          pendingLightningSend: 0,
          claimableLightningReceive: 0,
          needsRefresh: 0,
          pendingArkoorSend: 0,
          pendingOffboard: 0,
        );
      final provider = create(now: () => now, remindToOpen: true);
      await provider.createNew();
      await provider.syncNow();

      expect(reminder.openCalls.last, now.add(const Duration(minutes: 10) * 144));
    });

    test('the open reminder is set as soon as a fill is registered, before any sync', () async {
      NetworkType.setNetworkType(NetworkType.mainnet);
      final now = DateTime(2026, 12, 17);
      backend.lifetime = 4320;
      final provider = create(now: () => now, remindToOpen: true);
      await provider.createNew();
      await provider.syncNow();
      reminder.openCalls.clear();

      await provider.board(unsignedPsbtBase64: 'psbt', funding: await provider.boardFunding());

      expect(reminder.openCalls.last, now.add(const Duration(minutes: 10) * 144));
    });

    test('without it, syncing leaves the open reminder alone', () async {
      backend
        ..lifetime = 4320
        ..vtxoList = [const ArkVtxo(id: 'a', amountSats: 5000, expiryHeight: 5000, kind: 'Pubkey', isLocked: false)];
      final provider = create();
      await provider.createNew();
      await provider.syncNow();

      expect(reminder.openCalls, isEmpty);
    });

    test('the open reminder is not asked for where background sync is relied on', () async {
      reminder.access_ = ArkNotificationAccess.askable;
      final provider = create();
      await provider.createNew();
      await provider.syncNow();

      expect(provider.shouldAskOpenReminder, isFalse);
    });

    test('where it is used, it is asked for once', () async {
      reminder.access_ = ArkNotificationAccess.askable;
      final provider = create(remindToOpen: true);
      await provider.createNew();
      await provider.syncNow();
      expect(provider.shouldAskOpenReminder, isTrue);

      await provider.askOpenReminder();

      expect(reminder.asked, 1);
      expect(provider.shouldAskOpenReminder, isFalse);
    });

    test('releasing for the background closes the bark wallet so the background sync can open it', () async {
      final provider = create(releaseInBackground: true);
      await provider.createNew();
      final fingerprint = backend.opened.single;

      await provider.releaseForBackground();

      expect(backend.isOpen(fingerprint), isFalse);
    });

    test('wiping clears the exit reminders', () async {
      final provider = create();
      await provider.createNew();

      await provider.wipe();

      expect(reminder.exitCalls.last.$1, isEmpty);
    });
  });

  test('the Ark wallet shows sats by default and keeps a switch to ₿', () async {
    final provider = create();
    await provider.createNew();
    expect(provider.unit, BitcoinUnit.sats);

    await provider.toggleUnit();
    expect(provider.unit, BitcoinUnit.bip177);
    expect(create().unit, BitcoinUnit.bip177);

    await provider.toggleUnit();
    expect(provider.unit, BitcoinUnit.sats);
  });

  group('fill and export', () {
    test('the board funding address is reused until a board is registered', () async {
      final provider = create();
      await provider.createNew();

      final first = await provider.boardFunding();
      expect((await provider.boardFunding()).address, first.address);

      await provider.board(unsignedPsbtBase64: 'psbt', funding: first);
      expect(backend.boarded.single.$1, 'psbt');
      expect((await provider.boardFunding()).address, isNot(first.address));
    });

    test('a fresh board funding address replaces the one kept for estimates', () async {
      final provider = create();
      await provider.createNew();

      final estimate = await provider.boardFunding();
      final fresh = await provider.boardFunding(fresh: true);

      expect(fresh.address, isNot(estimate.address));
      expect((await provider.boardFunding()).address, fresh.address);
    });

    test('board terms are read once', () async {
      final provider = create();
      await provider.createNew();

      expect((await provider.boardTerms()).minimumSats, 1000);
      expect((await provider.boardTerms()).requiredConfirmations, 2);
    });

    test('exporting sends the chosen amount, or everything when none is given', () async {
      final provider = create();
      await provider.createNew();

      expect(await provider.estimateExportFee('bcrt1qmine', amountSats: 5000), 50);
      await provider.export('bcrt1qmine', amountSats: 5000);
      await provider.export('bcrt1qmine');

      expect(backend.exported, [('bcrt1qmine', 5000), ('bcrt1qmine', null)]);
    });
  });

  group('exit without the server', () {
    ArkExitSession session() => ArkExitSession(
      vtxoIds: const ['a'],
      amountSats: 30000,
      destination: 'bcrt1qmine',
      fundingSats: 3000,
      feeRateSatPerVb: 2,
      firstExpiryHeight: 5000,
      startedAt: DateTime(2026, 11, 18),
    );

    test('a started exit is kept across restarts and moves on with each sync', () async {
      final provider = create();
      await provider.createNew();

      await provider.beginExit(session());
      expect(create().exit?.phase, ArkExitPhase.funding);

      backend.steps.confirmed = 3000;
      await provider.syncNow();
      expect(provider.exit?.phase, ArkExitPhase.exiting);
      expect(backend.steps.calls, containsAllInOrder(['start', 'progress']));
    });

    test('while an exit waits on the next step it reminds to open the app, again on every sync', () async {
      var now = DateTime(2026, 12, 10, 9);
      final provider = create(now: () => now);
      await provider.createNew();

      await provider.beginExit(session());
      var (times, claimable) = reminder.exitCalls.last;
      expect(claimable, isFalse);
      expect(times, [for (final delay in ArkWalletProvider.exitReminderDelays) now.add(delay)]);

      now = now.add(const Duration(minutes: 5));
      await provider.syncNow();
      (times, claimable) = reminder.exitCalls.last;
      expect(times.first, now.add(ArkWalletProvider.exitReminderDelays.first));
    });

    test('once only the claim is left it reminds once, when the exit becomes claimable', () async {
      final now = DateTime(2026, 12, 10, 9);
      backend.tip = 1000;
      final provider = create(now: () => now);
      await provider.createNew();
      backend.steps.progress = const ArkExitProgress(
        spent: false,
        onChain: true,
        allClaimable: false,
        claimableHeight: 1144,
        txDone: 2,
        txTotal: 2,
      );

      await provider.beginExit(session().copyWith(phase: ArkExitPhase.exiting));
      await provider.syncNow();

      final (times, claimable) = reminder.exitCalls.last;
      expect(provider.exit?.phase, ArkExitPhase.waiting);
      expect(claimable, isTrue);
      expect(times, [now.add(const Duration(minutes: 10) * 144)]);
    });

    test('exit reminders are cleared once the exit is over', () async {
      final provider = create();
      await provider.createNew();
      await provider.beginExit(session().copyWith(phase: ArkExitPhase.done, feeReturned: true));

      expect(reminder.exitCalls.last.$1, isEmpty);
    });

    test('a finished exit can be cleared, an active one cannot, and the wallet cannot be deleted meanwhile', () async {
      final provider = create();
      await provider.createNew();
      await provider.beginExit(session());

      expect(provider.hasActiveExit, isTrue);
      await provider.acknowledgeExit();
      expect(provider.exit, isNotNull);

      await provider.beginExit(session().copyWith(phase: ArkExitPhase.done, feeReturned: true));
      await provider.acknowledgeExit();
      expect(provider.exit, isNull);
      expect(create().exit, isNull);
    });

    test('confirming before the return settles keeps the exit until the return settles, then files it', () async {
      final provider = create();
      await provider.createNew();
      backend.steps.hasUnconfirmedTransaction = true;
      await provider.beginExit(session().copyWith(phase: ArkExitPhase.failed, failure: ArkExitFailure.expired));

      await provider.acknowledgeExit();
      expect(provider.exit?.acknowledged, isTrue);
      expect(create().exit?.acknowledged, isTrue);

      await provider.syncNow();
      expect(provider.exit, isNotNull);

      backend.steps.hasUnconfirmedTransaction = false;
      await provider.syncNow();
      expect(provider.exit, isNull);
      expect(create().exit, isNull);
    });

    test('the claim transaction is remembered for the hot wallet note card', () async {
      final provider = create();
      await provider.createNew();
      await provider.beginExit(session().copyWith(phase: ArkExitPhase.done, claimTxid: 'claimtx', receivedSats: 29700));
      expect(ArkExitClaimTxids(prefs).contains('claimtx'), isTrue);
    });

    test(
      'a received exit files itself once its fee is settled, a failed one waits for the result to be confirmed',
      () async {
        final provider = create();
        await provider.createNew();
        await provider.beginExit(session().copyWith(phase: ArkExitPhase.done));
        expect(provider.exit, isNotNull, reason: 'the fee is not back yet');
        await provider.beginExit(session().copyWith(phase: ArkExitPhase.done, feeReturned: true));
        expect(provider.exit, isNull);

        await provider.beginExit(session().copyWith(phase: ArkExitPhase.failed, feeReturned: true));
        await provider.syncNow();
        expect(provider.exit, isNotNull);
        await provider.acknowledgeExit();
        expect(provider.exit, isNull);
      },
    );

    test('VTXOs in a running exit are left out of renewal', () async {
      final provider = create();
      await provider.createNew();
      await provider.beginExit(session().copyWith(phase: ArkExitPhase.exiting));
      expect(provider.isExiting('a'), isTrue);
      await provider.beginExit(session().copyWith(phase: ArkExitPhase.done, feeReturned: true));
      expect(provider.isExiting('a'), isFalse);
    });

    test('a finished exit stays findable by its VTXOs after it is cleared', () async {
      final provider = create();
      await provider.createNew();
      ArkMovement exitOf(List<String> vtxoIds) => ArkMovement(
        id: 15,
        status: ArkMovementStatus.successful,
        subsystemName: 'bark.exit',
        subsystemKind: 'start',
        metadataJson: '{}',
        effectiveBalanceSats: -30000,
        offchainFeeSats: 0,
        sentTo: const [],
        receivedOn: const [],
        inputVtxoIds: vtxoIds,
        outputVtxoIds: const [],
        createdAt: DateTime(2026, 11, 18),
      );
      await provider.beginExit(
        session().copyWith(phase: ArkExitPhase.done, feeReturned: true, claimTxid: 'claimtx', receivedSats: 29700),
      );
      await provider.acknowledgeExit();

      expect(provider.exitOf(exitOf(const ['a']))?.claimTxid, 'claimtx');
      expect(create().exitOf(exitOf(const ['a']))?.receivedSats, 29700);
      expect(provider.exitOf(exitOf(const ['z'])), isNull);
    });

    test('wiping forgets the exit', () async {
      final provider = create();
      await provider.createNew();
      await provider.beginExit(session().copyWith(phase: ArkExitPhase.done, feeReturned: true));

      await provider.wipe();

      expect(create().exit, isNull);
      expect(
        create().exitOf(
          ArkMovement(
            id: 1,
            status: ArkMovementStatus.successful,
            subsystemName: 'bark.exit',
            subsystemKind: 'start',
            metadataJson: '{}',
            effectiveBalanceSats: -30000,
            offchainFeeSats: 0,
            sentTo: const [],
            receivedOn: const [],
            inputVtxoIds: const ['a'],
            outputVtxoIds: const [],
            createdAt: DateTime(2026, 11, 18),
          ),
        ),
        isNull,
      );
    });
  });
}
