import 'dart:io';
import 'package:bark_bitcoin/bark_bitcoin.dart' as bark;
import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _BarkExits extends Fake implements bark.WalletInterface {
  _BarkExits(this.state, {required this.archived});
  final bark.ExitState state;
  final bool archived;

  @override
  Future<List<bark.ExitVtxo>> getExitVtxos() async => [
    if (!archived) bark.ExitVtxo(vtxoId: 'a', amountSats: 1000, state: state, isClaimable: false),
  ];

  @override
  Future<bark.ExitTransactionStatus?> getExitStatus({
    required String vtxoId,
    required bool includeHistory,
    required bool includeTransactions,
  }) async =>
      vtxoId == 'a'
          ? bark.ExitTransactionStatus(vtxoId: vtxoId, state: state, transactionCount: 0, transactions: [])
          : null;

  @override
  Future<int?> allExitsClaimableAtHeight() async => null;
}

/// VTXO마다 다른 상태를 가진 bark 출금
class _BarkExitsByVtxo extends Fake implements bark.WalletInterface {
  _BarkExitsByVtxo(this.states);
  final Map<String, (bark.ExitState, int)> states;

  @override
  Future<List<bark.ExitVtxo>> getExitVtxos() async => [
    for (final MapEntry(key: id, value: (state, sats)) in states.entries)
      bark.ExitVtxo(vtxoId: id, amountSats: sats, state: state, isClaimable: false),
  ];

  @override
  Future<bark.ExitTransactionStatus?> getExitStatus({
    required String vtxoId,
    required bool includeHistory,
    required bool includeTransactions,
  }) async => null;

  @override
  Future<int?> allExitsClaimableAtHeight() async => 1150;
}

class _Steps implements ArkExitSteps {
  final fundingBroadcasts = <String>[];
  Set<String> seenFunding = {};
  Object? fundingBroadcastError;

  @override
  Future<bool> fundingSeen(String txid) async => seenFunding.contains(txid);

  @override
  Future<void> broadcastFunding(String txHex) async {
    fundingBroadcasts.add(txHex);
    if (fundingBroadcastError case final error?) throw error;
  }

  int confirmed = 0;
  bool hasUnconfirmedTransaction = false;
  ArkExitProgress progress = const ArkExitProgress(
    spent: false,
    onChain: false,
    allClaimable: false,
    claimableHeight: null,
    txDone: 1,
    txTotal: 3,
  );
  final List<String> calls = [];

  @override
  Future<int> exitFeeConfirmedSats() async => confirmed;

  @override
  Future<void> startExit(List<String> vtxoIds) async => calls.add('start ${vtxoIds.join(',')}');

  @override
  Future<ArkExitProgress> progressExit(List<String> vtxoIds, int feeRateSatPerVb) async {
    calls.add('progress');
    return progress;
  }

  @override
  Future<({String txid, int feeSats})> claimExit(String address, int feeRateSatPerVb) async {
    calls.add('claim $address');
    return (txid: 'claimtx', feeSats: 300);
  }

  bool claimConfirmed = true;

  @override
  Future<bool> exitClaimed(List<String> vtxoIds) async => claimConfirmed;

  int returned = 0;
  bool returnFails = false;
  bool? swept = false;

  @override
  Future<bool?> exitSwept(List<String> vtxoIds) async {
    calls.add('swept?');
    return swept;
  }

  @override
  Future<ArkExitSession> returnExitFee(ArkExitSession session) async {
    if (returnFails) throw StateError('fee wallet sync failed');
    if (hasUnconfirmedTransaction) return session;
    calls.add('return ${session.feeReturnAddress ?? session.destination}');
    return returned > 0 ? session.copyWith(returnedSats: returned) : session.copyWith(feeReturned: true);
  }
}

ArkExitSession _session({ArkExitPhase phase = ArkExitPhase.funding}) => ArkExitSession(
  vtxoIds: const ['a', 'b'],
  amountSats: 50000,
  destination: 'bcrt1qmine',
  fundingSats: 3000,
  feeRateSatPerVb: 2,
  firstExpiryHeight: 2000,
  startedAt: DateTime(2026, 11, 18),
  phase: phase,
  fundingFeeSats: 200,
  feeWalletId: 5,
  destinationPath: "m/84'/1'/0'/0/7",
);

const _spent = ArkExitProgress(
  spent: true,
  onChain: false,
  allClaimable: false,
  claimableHeight: null,
  txDone: 0,
  txTotal: 0,
);

void main() {
  test('the dust limit follows the return address type', () {
    expect(arkDustLimit('bcrt1qh22yl57ys0vaaln9nfp4zczj2fshjnl6gnsh66'), 294);
    expect(arkDustLimit('bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq'), 294);
    expect(arkDustLimit('bc1p5d7rjq7g6rdk2yhzks9smlaqtedr4dekq08ge8ztwac72sfr9rusxg3297'), 330);
    expect(arkDustLimit('bc1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3qccfmv3'), 330);
    expect(arkDustLimit('3J98t1WpEZ73CNmQviecrnyiWrnqRhWNLy'), 540);
    expect(arkDustLimit('1BvBMSEYstWetqTFn5Au4m4GFg7xJaNVN2'), 546);
  });

  test('a leftover from the last exit is taken off what is moved for the next one', () {
    const quote = ArkExitQuote(
      vtxoIds: ['a'],
      amountSats: 30000,
      feeSats: 2300,
      broadcastFeeSats: 2000,
      claimFeeSats: 300,
      txCount: 1,
      feeRateSatPerVb: 2,
      firstExpiryHeight: 5000,
    );
    expect(quote.feeMarginSats, 3000);
    expect(quote.fundingTargetSats, 3330, reason: 'bark keeps a minimum change in the fee transaction');
    expect(quote.fundingSats, 3330);
    expect(quote.withLeftover(280).fundingSats, 3050);
    expect(quote.withLeftover(280).leftoverSats, 280);
    expect(quote.withLeftover(3200).fundingSats, kArkExitMinFundingSats);
  });

  group('exit fee', () {
    final base = _session(phase: ArkExitPhase.done).copyWith(receivedSats: 49700);

    test('is unknown while the exit runs, and before the leftover is known', () {
      expect(_session(phase: ArkExitPhase.waiting).copyWith(feeLeftSats: 2710).exitFeeSats, isNull);
      expect(base.exitFeeSats, isNull);
    });

    test('counts the funding fee, what the exit used and the claim fee, not the return fee', () {
      final returning = base.copyWith(feeLeftSats: 2710, returnedSats: 2690);
      expect(returning.exitFeeSats, 200 + (3000 - 2710) + 300);
      expect(returning.copyWith(feeReturned: true).exitFeeSats, 200 + (3000 - 2710) + 300);
    });

    test('a failed exit has no claim fee', () {
      final failed = _session(phase: ArkExitPhase.failed).copyWith(feeLeftSats: 2710);
      expect(failed.exitFeeSats, 200 + (3000 - 2710));
    });

    test('an older settled exit without a stored leftover falls back to what came back', () {
      final settled = base.copyWith(feeReturned: true, returnedSats: 2690);
      expect(settled.exitFeeSats, 200 + (3000 - 2690) + 300);
    });

    test('reclaimed VTXOs are not counted as a fee', () {
      final partial = ArkExitSession.fromJson({
        ...base.copyWith(feeLeftSats: 2710).toJson(),
        'amountSats': 70000,
        'receivedSats': 49700,
        'vtxoSats': {'a': 50000, 'b': 20000},
        'lostVtxoIds': ['b'],
      });
      expect(partial.exitFeeSats, 200 + (3000 - 2710) + 300);
    });
  });

  test('the time an exit takes counts each transaction and the wait, a day when the wait is unknown', () {
    const quote = ArkExitQuote(
      vtxoIds: ['a'],
      amountSats: 1,
      feeSats: 0,
      txCount: 3,
      feeRateSatPerVb: 1,
      firstExpiryHeight: 1,
    );
    expect(arkExitBlocksNeeded(quote), 3 + 144);
    expect(
      arkExitBlocksNeeded(
        const ArkExitQuote(
          vtxoIds: ['a'],
          amountSats: 1,
          feeSats: 0,
          txCount: 3,
          feeRateSatPerVb: 1,
          firstExpiryHeight: 1,
          exitDelta: 12,
        ),
      ),
      15,
    );
  });

  late _Steps steps;
  setUp(() => steps = _Steps());

  group('fee transaction left unsent', () {
    final unsent = ArkExitSession.fromJson({..._session().toJson(), 'fundingTxid': 'f1', 'fundingTxHex': 'hex'});

    test('is sent again until the fee wallet sees it', () async {
      steps.confirmed = 0;
      expect((await nextArkExitState(steps, unsent, tipHeight: 1000)).phase, ArkExitPhase.funding);
      expect(steps.fundingBroadcasts, ['hex']);

      steps.seenFunding = {'f1'};
      await nextArkExitState(steps, unsent, tipHeight: 1000);
      expect(steps.fundingBroadcasts, ['hex']);
    });

    test('a connection error keeps waiting, a rejection ends the exit', () async {
      steps.confirmed = 0;
      steps.fundingBroadcastError = StateError('connection reset');
      expect((await nextArkExitState(steps, unsent, tipHeight: 1000)).phase, ArkExitPhase.funding);

      steps.fundingBroadcastError = StateError('bad-txns-inputs-missingorspent');
      final rejected = await nextArkExitState(steps, unsent, tipHeight: 1000);
      expect(rejected.phase, ArkExitPhase.failed);
      expect(rejected.failure, ArkExitFailure.funding);
      expect(rejected.isSettled, isTrue);
      expect(rejected.exitFeeSats, 0);
      expect(rejected.paidFeeSats, 0);
    });

    test('is dropped once the exit moves on', () {
      final next = unsent.copyWith(phase: ArkExitPhase.exiting);
      expect(next.fundingTxHex, isNull);
      expect(next.fundingTxid, 'f1');
      expect(ArkExitSession.fromJson(unsent.toJson()).fundingTxHex, 'hex');
    });
  });

  test('only node refusals count as a rejected fee transaction', () {
    expect(isArkFundingRejected(StateError('txn-mempool-conflict')), isTrue);
    expect(isArkFundingRejected(StateError('min relay fee not met')), isTrue);
    expect(isArkFundingRejected(StateError('txn-already-in-mempool')), isFalse);
    expect(isArkFundingRejected(const SocketException('timed out')), isFalse);
  });

  for (final archived in [false, true]) {
    test('a bark sweep ends the session and returns fees (archived: $archived)', () async {
      final wallet = _BarkExits(bark.VtxoSweptExitState(tipHeight: 1000, spentInputs: []), archived: archived);
      steps.progress = await readArkExitProgress(wallet, ['a'], feeRate: 2, confirmedSats: 0, pendingSats: 0);
      final session = await nextArkExitState(steps, _session(phase: ArkExitPhase.exiting), tipHeight: null);
      expect(session.failure, ArkExitFailure.expired);
      expect(session.isSettled, isTrue);
      expect(steps.calls, ['progress', 'return bcrt1qmine']);
    });
  }

  test('a sweep of one VTXO drops it and the rest of the exit carries on', () async {
    final wallet = _BarkExitsByVtxo({
      'a': (bark.VtxoSweptExitState(tipHeight: 1000, spentInputs: []), 20000),
      'b': (
        bark.AwaitingDeltaExitState(
          tipHeight: 1000,
          confirmedBlock: bark.BlockRef(height: 990, hash: '00'),
          claimableHeight: 1150,
        ),
        30000,
      ),
    });
    steps.progress = await readArkExitProgress(wallet, ['a', 'b'], feeRate: 2, confirmedSats: 0, pendingSats: 0);
    final start = ArkExitSession.fromJson({
      ..._session(phase: ArkExitPhase.exiting).toJson(),
      'vtxoSats': {'a': 20000, 'b': 30000},
    });
    final session = await nextArkExitState(steps, start, tipHeight: 1000);
    expect(session.phase, ArkExitPhase.waiting);
    expect(session.failure, isNull);
    expect(session.vtxoIds, ['b']);
    expect(session.lostVtxoIds, ['a']);
    expect(session.lostSats, 20000);
    expect(session.amountSats, 50000);
    expect(session.receiveSats, 30000);
    expect(steps.calls, ['progress']);
  });

  test('a VTXO spent elsewhere is told apart from one the server reclaimed', () async {
    final wallet = _BarkExitsByVtxo({
      'a': (bark.VtxoSweptExitState(tipHeight: 1000, spentInputs: []), 20000),
      'b': (bark.VtxoAlreadySpentExitState(1000), 10000),
      'c': (
        bark.AwaitingDeltaExitState(
          tipHeight: 1000,
          confirmedBlock: bark.BlockRef(height: 990, hash: '00'),
          claimableHeight: 1150,
        ),
        30000,
      ),
    });
    steps.progress = await readArkExitProgress(wallet, ['a', 'b', 'c'], feeRate: 2, confirmedSats: 0, pendingSats: 0);
    final start = ArkExitSession.fromJson({
      ..._session(phase: ArkExitPhase.exiting).toJson(),
      'vtxoIds': ['a', 'b', 'c'],
      'amountSats': 60000,
      'vtxoSats': {'a': 20000, 'b': 10000, 'c': 30000},
    });
    final session = await nextArkExitState(steps, start, tipHeight: 1000);
    expect(session.vtxoIds, ['c']);
    expect(session.reclaimedSats, 20000);
    expect(session.spentSats, 10000);
    expect(session.receiveSats, 30000);
  });

  test('the exit fails only when every VTXO is lost', () async {
    final wallet = _BarkExitsByVtxo({
      'a': (bark.VtxoSweptExitState(tipHeight: 1000, spentInputs: []), 20000),
      'b': (bark.VtxoSweptExitState(tipHeight: 1000, spentInputs: []), 30000),
    });
    steps.progress = await readArkExitProgress(wallet, ['a', 'b'], feeRate: 2, confirmedSats: 0, pendingSats: 0);
    expect(steps.progress.swept, isTrue);
    expect(steps.progress.lostVtxoIds, isEmpty);
    final session = await nextArkExitState(steps, _session(phase: ArkExitPhase.exiting), tipHeight: 1000);
    expect(session.failure, ArkExitFailure.expired);
  });

  test('waits for the fee funding to confirm, then starts the exit', () async {
    var session = await nextArkExitState(steps, _session(), tipHeight: 1000);
    expect(session.phase, ArkExitPhase.funding);
    expect(steps.calls, isEmpty);

    steps.confirmed = 3000;
    session = await nextArkExitState(steps, session, tipHeight: 1000);
    expect(steps.calls, ['start a,b', 'progress']);
    expect(session.phase, ArkExitPhase.exiting);
    expect((session.txDone, session.txTotal), (0, 2), reason: 'one path tx was already on chain before the exit');

    steps.progress = const ArkExitProgress(
      spent: false,
      onChain: false,
      allClaimable: false,
      claimableHeight: null,
      txDone: 2,
      txTotal: 3,
    );
    session = await nextArkExitState(steps, session, tipHeight: 1000);
    expect((session.txDone, session.txTotal), (1, 2));

    steps.progress = const ArkExitProgress(
      spent: false,
      onChain: false,
      allClaimable: false,
      claimableHeight: null,
      txDone: 1,
      txTotal: 1,
    );
    session = await nextArkExitState(steps, session, tipHeight: 1000);
    expect((session.txDone, session.txTotal), (2, 2), reason: 'a finished VTXO drops out of the list bark gives');
  });

  test(
    'once on chain it waits for the delay, then claims to the chosen address and returns the leftover fee',
    () async {
      steps.progress = const ArkExitProgress(
        spent: false,
        onChain: true,
        allClaimable: false,
        claimableHeight: 1144,
        txDone: 3,
        txTotal: 3,
      );
      var session = await nextArkExitState(steps, _session(phase: ArkExitPhase.exiting), tipHeight: 1000);
      expect(session.phase, ArkExitPhase.waiting);
      expect(session.claimableHeight, 1144);

      steps.progress = const ArkExitProgress(
        spent: false,
        onChain: true,
        allClaimable: true,
        claimableHeight: 1144,
        txDone: 3,
        txTotal: 3,
      );
      session = await nextArkExitState(steps, session, tipHeight: 1144);
      expect(session.phase, ArkExitPhase.claiming);
      expect(session.isClaimSubmitted, isTrue);
      expect(session.receivedSats, 49700);
      expect(session.finishedAt, isNull);
      expect(session.feeReturned, isFalse);
      expect(steps.calls.last, 'claim bcrt1qmine');

      steps.claimConfirmed = false;
      session = await nextArkExitState(steps, session, tipHeight: 1145);
      expect(session.phase, ArkExitPhase.claiming, reason: 'the claim is not in a block yet');
      expect(steps.calls.last, 'claim bcrt1qmine');

      steps.claimConfirmed = true;
      session = await nextArkExitState(steps, session, tipHeight: 1146);
      expect(session.phase, ArkExitPhase.done);
      expect(session.finishedAt, isNotNull);
      expect(session.feeReturned, isTrue);
      expect(steps.calls.where((call) => call.startsWith('claim')), hasLength(1));
      expect(steps.calls.last, 'return bcrt1qmine');
    },
  );

  test('the leftover fee goes back to the wallet that paid it, and old sessions keep the receiving address', () async {
    steps.progress = const ArkExitProgress(
      spent: false,
      onChain: true,
      allClaimable: true,
      claimableHeight: 1144,
      txDone: 3,
      txTotal: 3,
    );
    final paidFrom = ArkExitSession.fromJson({
      ..._session(phase: ArkExitPhase.exiting).toJson(),
      'feeReturnAddress': 'bcrt1qfeewallet',
    });
    await nextArkExitState(steps, await nextArkExitState(steps, paidFrom, tipHeight: 1144), tipHeight: 1145);
    expect(steps.calls.sublist(steps.calls.length - 2), ['claim bcrt1qmine', 'return bcrt1qfeewallet']);

    steps.calls.clear();
    final old = ArkExitSession.fromJson(_session(phase: ArkExitPhase.exiting).toJson()..remove('feeReturnAddress'));
    await nextArkExitState(steps, await nextArkExitState(steps, old, tipHeight: 1144), tipHeight: 1145);
    expect(steps.calls.sublist(steps.calls.length - 2), ['claim bcrt1qmine', 'return bcrt1qmine']);
  });

  test('the fee paid counts the funding fee, what the fee wallet kept and the claim fee, not what came back', () async {
    steps.returned = 1800;
    steps.progress = const ArkExitProgress(
      spent: false,
      onChain: true,
      allClaimable: true,
      claimableHeight: 1144,
      txDone: 3,
      txTotal: 3,
    );
    final exiting = _session(phase: ArkExitPhase.exiting);
    expect(exiting.paidFeeSats, isNull);

    final submitted = await nextArkExitState(steps, exiting, tipHeight: 1144);
    final pending = await nextArkExitState(steps, submitted, tipHeight: 1145);
    expect(pending.paidFeeSats, isNull);
    steps.returned = 0;
    final session = await nextArkExitState(steps, pending, tipHeight: 1144);
    expect(session.returnedSats, 1800);
    expect(session.claimTxid, 'claimtx');
    expect(session.paidFeeSats, 200 + (3000 - 1800) + 300);
  });

  test('the transaction count survives bark dropping the list once they are all on chain', () async {
    var session = _session(phase: ArkExitPhase.funding).copyWith(txTotal: 4);
    steps.confirmed = 3000;
    steps.progress = const ArkExitProgress(
      spent: false,
      onChain: false,
      allClaimable: false,
      claimableHeight: null,
      txDone: 0,
      txTotal: 0,
    );
    session = await nextArkExitState(steps, session, tipHeight: 1000);
    expect((session.txDone, session.txTotal), (0, 4));

    steps.progress = const ArkExitProgress(
      spent: false,
      onChain: true,
      allClaimable: false,
      claimableHeight: 1144,
      txDone: 0,
      txTotal: 0,
    );
    session = await nextArkExitState(steps, session, tipHeight: 1010);
    expect((session.txDone, session.txTotal), (4, 4));
  });

  test('a failed exit pays only the fee funding it did not get back', () async {
    steps.returned = 2500;
    steps.progress = _spent;
    final pending = await nextArkExitState(steps, _session(phase: ArkExitPhase.exiting), tipHeight: 2000);
    expect(pending.paidFeeSats, isNull);
    steps.returned = 0;
    final session = await nextArkExitState(steps, pending, tipHeight: 2000);
    expect(session.paidFeeSats, 200 + 500);
  });

  test('past expiry the exit keeps going and keeps its fee while bark still has it in progress', () async {
    final session = await nextArkExitState(steps, _session(phase: ArkExitPhase.exiting), tipHeight: 2000);

    expect(session.phase, ArkExitPhase.exiting);
    expect(session.feeReturned, isFalse);
  });

  test('an already spent VTXO fails as spent and returns the fee', () async {
    steps.progress = _spent;
    final session = await nextArkExitState(steps, _session(phase: ArkExitPhase.exiting), tipHeight: 2000);

    expect(session.phase, ArkExitPhase.failed);
    expect(session.failure, ArkExitFailure.spent);
    expect(session.feeReturned, isTrue);
  });

  test('the fee return transaction is kept after it settles', () {
    final session = _session(phase: ArkExitPhase.done).copyWith(feeReturnTxid: 'returntx', feeReturned: true);
    final restored = ArkExitSession.fromJson(session.toJson());
    expect(restored.feeReturnTxid, 'returntx');
    expect(restored.copyWith(feeReturnAttempts: const {}).feeReturnTxid, 'returntx');
  });

  test('a failed fee wallet sync after claiming preserves the claim and only retries settlement', () async {
    steps.returnFails = true;
    final submitted = await nextArkExitState(steps, _session(phase: ArkExitPhase.claiming), tipHeight: 1200);
    final claimed = await nextArkExitState(steps, submitted, tipHeight: 1201);
    expect(claimed.phase, ArkExitPhase.done);
    expect(claimed.claimTxid, 'claimtx');
    expect(claimed.feeReturned, isFalse);
    steps.returnFails = false;
    final settled = await nextArkExitState(steps, claimed, tipHeight: 1200);
    expect(settled.isSettled, isTrue);
    expect(steps.calls, ['claim bcrt1qmine', 'return bcrt1qmine']);
  });

  test('the leftover fee waits while the fee wallet has unconfirmed funds', () async {
    steps.hasUnconfirmedTransaction = true;
    steps.swept = true;
    final session = await nextArkExitState(steps, _session(phase: ArkExitPhase.funding), tipHeight: 2000);

    expect(session.phase, ArkExitPhase.failed);
    expect(session.feeReturned, isFalse);
    expect(steps.calls, ['swept?']);
  });

  test('past expiry while funding, the exit still starts if the server has not swept it', () async {
    steps.confirmed = 3000;
    final session = await nextArkExitState(steps, _session(), tipHeight: 2000);

    expect(steps.calls, ['swept?', 'start a,b', 'progress']);
    expect(session.phase, ArkExitPhase.exiting);
  });

  test('past expiry while funding, a swept exit fails before spending on exit fees and returns the fee', () async {
    steps.confirmed = 3000;
    steps.swept = true;
    final session = await nextArkExitState(steps, _session(), tipHeight: 2000);

    expect(session.phase, ArkExitPhase.failed);
    expect(session.failure, ArkExitFailure.expired);
    expect(steps.calls, ['swept?', 'return bcrt1qmine']);
  });

  test('past expiry while funding, it waits when the sweep check fails', () async {
    steps.confirmed = 3000;
    steps.swept = null;
    final session = await nextArkExitState(steps, _session(), tipHeight: 2000);

    expect(session.phase, ArkExitPhase.funding);
    expect(steps.calls, ['swept?']);
  });

  for (final phase in [ArkExitPhase.exiting, ArkExitPhase.waiting]) {
    test('past expiry a swept exit stops in $phase and returns the fee', () async {
      steps.swept = true;
      final session = await nextArkExitState(steps, _session(phase: phase), tipHeight: 2000);

      expect(session.phase, ArkExitPhase.failed);
      expect(session.failure, ArkExitFailure.expired);
      expect(steps.calls, ['swept?', 'return bcrt1qmine']);
    });
  }

  test('before expiry nothing is checked', () async {
    await nextArkExitState(steps, _session(phase: ArkExitPhase.exiting), tipHeight: 1000);

    expect(steps.calls, ['progress']);
  });

  test('a session survives a round trip through storage', () {
    final session = _session(
      phase: ArkExitPhase.waiting,
    ).copyWith(claimableHeight: 1144, txDone: 2, txTotal: 3, returnedSats: 1800);
    final restored = ArkExitSession.fromJson(session.toJson());

    expect(restored.phase, ArkExitPhase.waiting);
    expect(restored.claimableHeight, 1144);
    expect(restored.vtxoIds, ['a', 'b']);
    expect(restored.failure, isNull);
    expect(restored.finishedAt, isNull);
    expect(restored.fundingFeeSats, 200);
    expect(restored.returnedSats, 1800);
    expect(restored.feeWalletId, 5);
    expect(restored.destinationPath, "m/84'/1'/0'/0/7");
  });

  group('uneconomic VTXOs', () {
    test('a VTXO whose own exit costs more than it holds is left out', () async {
      final result = await dropUneconomicVtxos(
        amounts: {'big': 50000, 'deep': 1000},
        aloneFees: {'big': 800, 'deep': 4000},
        totalFee: (ids) async => (ids.contains('big') ? 800 : 0) + (ids.contains('deep') ? 4000 : 0),
      );

      expect(result.kept, ['big']);
      expect(result.dropped, ['deep']);
    });

    test('a VTXO that shares its exit path stays when adding it costs less than it holds', () async {
      final result = await dropUneconomicVtxos(
        amounts: {'big': 50000, 'sibling': 1000},
        aloneFees: {'big': 3000, 'sibling': 3000},
        totalFee: (ids) async => ids.length == 2 ? 3400 : 3000,
      );

      expect(result.kept, ['big', 'sibling']);
      expect(result.dropped, isEmpty);
    });

    test('nothing is estimated again when every VTXO pays for itself', () async {
      var calls = 0;
      final result = await dropUneconomicVtxos(
        amounts: {'a': 50000, 'b': 30000},
        aloneFees: {'a': 800, 'b': 800},
        totalFee: (ids) async {
          calls++;
          return 1000;
        },
      );

      expect(result.dropped, isEmpty);
      expect(calls, 0);
    });
  });

  group('fee shortfall', () {
    test('the fee wallet is short only while exit transactions wait for a fee it cannot cover', () {
      int? short({int awaiting = 1, int remaining = 4, int confirmed = 0, int pending = 0}) => exitFeeShortSats(
        awaitingFee: awaiting,
        remaining: remaining,
        feeRateSatPerVb: 2,
        confirmedSats: confirmed,
        pendingSats: pending,
      );

      expect(short(), 4 * 2 * exitPackageVbytes + kArkExitChangeReserveSats);
      expect(short(confirmed: 1000), 4 * 2 * exitPackageVbytes + kArkExitChangeReserveSats - 1000);
      expect(short(confirmed: 1000, pending: 5000), isNull);
      expect(short(confirmed: 0, pending: 0), 4 * 2 * exitPackageVbytes + kArkExitChangeReserveSats);
      expect(short(awaiting: 0), isNull);
    });

    test('a short fee wallet is recorded on the exit and cleared once progress moves on', () async {
      steps.progress = const ArkExitProgress(
        spent: false,
        onChain: false,
        allClaimable: false,
        claimableHeight: null,
        txDone: 1,
        txTotal: 3,
        feeShortSats: 1500,
      );
      var session = await nextArkExitState(steps, _session(phase: ArkExitPhase.exiting), tipHeight: 1000);
      expect(session.feeShortSats, 1500);

      steps.progress = const ArkExitProgress(
        spent: false,
        onChain: false,
        allClaimable: false,
        claimableHeight: null,
        txDone: 2,
        txTotal: 3,
      );
      session = await nextArkExitState(steps, session, tipHeight: 1000);
      expect(session.feeShortSats, isNull);
    });

    test('adding fee raises what was moved and clears the shortfall, and survives storage', () {
      final session = _session(
        phase: ArkExitPhase.exiting,
      ).copyWith(feeShortSats: 1500).withExtraFunding(sats: 2250, feeSats: 140);

      expect(session.fundingSats, 3000 + 2250);
      expect(session.fundingFeeSats, 200 + 140);
      expect(session.feeShortSats, isNull);
      expect(ArkExitSession.fromJson(_session().copyWith(feeShortSats: 700).toJson()).feeShortSats, 700);
    });
  });
}
