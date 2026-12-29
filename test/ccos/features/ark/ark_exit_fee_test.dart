import 'dart:convert';
import 'dart:typed_data';

import 'package:bark_bitcoin/bark_bitcoin.dart' as bark;
import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_service.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/model/response/recommended_fee.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ark_test_fakes.dart';

class _BackendWithExitSteps extends FakeArkBackend {
  _BackendWithExitSteps(this.nativeSteps);
  final ArkExitSteps nativeSteps;
  @override
  ArkExitSteps exitSteps(String fingerprint) => nativeSteps;
}

class _ExitWallet extends Fake implements bark.Wallet {
  final estimates = <int>[];
  int? cpfpRate;

  @override
  Future<List<bark.Vtxo>> vtxos() async => [
    bark.Vtxo(
      id: 'v',
      amountSats: 100000,
      expiryHeight: 5000,
      kind: 'arkoor',
      state: bark.SpendableVtxoState(),
      exitDepth: 1,
      exitTxWeightWu: 400,
      registered: true,
    ),
  ];

  @override
  Future<bark.ArkInfo?> arkInfo() async => null;

  @override
  Future<bark.EmergencyExitFeeEstimate> estimateEmergencyExitFee({
    required List<String> vtxoIds,
    required int? feeRateSatPerVb,
    required String? destination,
    required double? feeMargin,
  }) async {
    estimates.add(feeRateSatPerVb!);
    return bark.EmergencyExitFeeEstimate(
      exitBroadcastFeeSats: feeRateSatPerVb * 100,
      claimFeeSats: 0,
      totalFeeSats: feeRateSatPerVb * 100,
      feeRateSatPerVb: feeRateSatPerVb,
      txsToBroadcast: 1,
      fundable: true,
    );
  }

  @override
  Future<void> syncExits() async {}

  @override
  Future<List<bark.ExitProgressStatus>> progressExits({required int? feeRateSatPerVb}) async {
    cpfpRate = feeRateSatPerVb;
    return [];
  }

  int? claimRate;

  @override
  Future<bark.ExitClaimTransaction> drainExits({
    required List<String> vtxoIds,
    required bool drainAll,
    required String address,
    required int? feeRateSatPerVb,
  }) async {
    claimRate = feeRateSatPerVb;
    throw StateError('claim recorded');
  }

  @override
  Future<List<bark.ExitVtxo>> getExitVtxos() async => [
    bark.ExitVtxo(
      vtxoId: 'v',
      amountSats: 100000,
      isClaimable: false,
      state: bark.ProcessingExitState(
        tipHeight: 1000,
        transactions: [bark.ExitTx(txid: 'child', status: bark.AwaitingCpfpBroadcastExitTxStatus())],
      ),
    ),
  ];

  @override
  Future<int?> allExitsClaimableAtHeight() async => null;
}

class _FeeWallet extends Fake implements bark.OnchainWallet {
  final sends = <(int, int)>[];
  final recipients = <String>[];
  final history = <bark.WalletTransaction>[];
  int inputSats = 20000;
  bool syncFails = false;
  @override
  Future<List<bark.WalletTransaction>> transactions() async => history;

  @override
  Future<int> tipHeight() async => 1000;
  @override
  Future<int> sync_() async => syncFails ? throw StateError('sync failed') : 1000;
  @override
  Future<bark.FeeRates> feeRates() async =>
      bark.FeeRates(fastSatPerKwu: 250, regularSatPerKwu: 250, slowSatPerKwu: 250);
  @override
  Future<bark.OnchainBalance> balance() async =>
      bark.OnchainBalance(confirmedSats: 1000, pendingSats: 0, immatureSats: 0, totalSats: 1000);
  @override
  Future<List<bark.OnchainUtxo>> utxos() async => [
    if (inputSats > 0)
      bark.LocalOnchainUtxo(
        outpoint: bark.OutPoint(txid: 'fund', vout: 0),
        amountSats: inputSats,
        confirmationHeight: 900,
      ),
  ];
  @override
  Future<String> send({required String address, required int amountSats, required int feeRateSatPerVb}) async {
    sends.add((amountSats, feeRateSatPerVb));
    recipients.add(address);
    return 'return-${sends.length}';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _ExitWallet wallet;
  late _FeeWallet feeWallet;
  late ArkWalletService service;
  RecommendedFee? fees;
  late int feeReads;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    // ignore: deprecated_member_use_from_same_package
    SharedPrefsRepository().setSharedPreferencesForTest(await SharedPreferences.getInstance());
    wallet = _ExitWallet();
    feeWallet = _FeeWallet();
    fees = null;
    feeReads = 0;
    service = ArkWalletService.withExitWallets(
      'abc',
      wallet,
      feeWallet,
      readFees: () async {
        feeReads++;
        return fees;
      },
    );
  });

  test('quotes use the rounded half-hour recommendation with the network and one-sat floors', () async {
    for (final (halfHour, minimum, expected) in [(24.1, 1.0, 25), (2.0, 7.2, 8), (0.2, 0.0, 1)]) {
      fees = RecommendedFee(null, halfHour, null, null, minimum);
      wallet.estimates.clear();
      final quote = await service.estimateExit('abc');
      expect(quote.feeRateSatPerVb, expected);
      expect(quote.feeSats, expected * 100);
      expect(wallet.estimates, everyElement(expected));
    }
  });

  test('an unavailable recommendation fails the exit quote', () async {
    await expectLater(service.estimateExit('abc'), throwsStateError);
    expect(wallet.estimates, isEmpty);
  });

  test('CPFP and the shortfall use the higher of saved and recommended fees, including an outage', () async {
    const saved = 3;
    final steps = service.exitSteps('abc');
    for (final (rate, expected) in [(6.2, 7), (1.0, saved), (null, saved)]) {
      fees = rate == null ? null : RecommendedFee(null, rate, null, null, 1);
      final progress = await steps.progressExit(['v'], saved);
      expect(wallet.cpfpRate, expected);
      expect(progress.feeShortSats, expected * exitPackageVbytes + kArkExitChangeReserveSats - 1000);
    }
  });

  test('the final claim uses the higher of saved and recommended fees', () async {
    const saved = 3;
    final steps = service.exitSteps('abc');
    for (final (rate, expected) in [(6.2, 7), (1.0, saved), (null, saved)]) {
      fees = rate == null ? null : RecommendedFee(null, rate, null, null, 1);
      await expectLater(steps.claimExit('bcrt1qmine', saved), throwsStateError);
      expect(wallet.claimRate, expected);
    }
  });

  test('a return follows the current fee even when lower, with the saved rate as fallback', () async {
    final session = ArkExitSession(
      vtxoIds: const ['v'],
      amountSats: 100000,
      destination: 'destination',
      fundingSats: 20000,
      feeRateSatPerVb: 6,
      firstExpiryHeight: 5000,
      startedAt: DateTime(2026),
      phase: ArkExitPhase.done,
    );
    for (final (rate, expected) in [(1.2, 2), (null, 6)]) {
      fees = rate == null ? null : RecommendedFee(null, rate, null, null, 1);
      await nextArkExitState(service.exitSteps('abc'), session, tipHeight: 1000);
      expect(feeWallet.sends.last, (20000 - 122 * expected, expected));
    }
  });
  ArkExitSession done({int? returned}) => ArkExitSession(
    vtxoIds: const ['v'],
    amountSats: 100000,
    destination: 'destination',
    feeReturnAddress: 'payer',
    fundingSats: 20000,
    feeRateSatPerVb: 2,
    firstExpiryHeight: 5000,
    startedAt: DateTime(2026),
    phase: ArkExitPhase.done,
    claimTxid: 'claim',
    returnedSats: returned,
  );

  Future<ArkExitSession> advance(ArkExitSession session) =>
      nextArkExitState(service.exitSteps('abc'), session, tipHeight: 1000);

  bark.WalletTransaction transfer(String id, {required bool confirmed, int balance = -20000, int fee = 122}) =>
      bark.WalletTransaction(
        txid: id,
        txHex: '',
        balanceChangeSats: balance,
        onchainFeeSats: fee,
        isCpfp: false,
        confirmation: confirmed ? bark.BlockRef(height: 999, hash: 'block') : null,
      );

  for (final originalWins in [true, false]) {
    test('after eviction only the confirmed return counts (original confirms: $originalWins)', () async {
      fees = RecommendedFee(null, 1, null, null, 1);
      var session = await advance(done());
      expect(session.feeReturned, isFalse);
      expect(session.returnedSats, 19878);
      feeWallet.inputSats = 0;
      feeWallet.history.add(transfer('return-1', confirmed: false));
      session = await advance(session);
      expect(session.feeReturned, isFalse);
      expect(feeWallet.sends.length, 1);

      feeWallet.history.clear();
      feeWallet.inputSats = 20000;
      fees = RecommendedFee(null, 2, null, null, 1);
      session = await advance(session);
      expect(session.returnedSats, 19756);
      expect(session.feeReturned, isFalse);
      expect(feeWallet.sends, [(19878, 1), (19756, 2)]);
      expect(feeWallet.recipients, ['payer', 'payer']);

      feeWallet.inputSats = 0;
      feeWallet.history.addAll([
        transfer('earlier-session', confirmed: true),
        transfer(originalWins ? 'return-1' : 'return-2', confirmed: true, fee: originalWins ? 122 : 244),
      ]);
      session = await advance(ArkExitSession.fromJson(session.toJson()));
      expect(session.feeReturned, isTrue);
      expect(session.returnedSats, originalWins ? 19878 : 19756);
      expect(await advance(session), same(session));
      expect(feeWallet.sends.length, 2);
    });
  }

  test('an evicted attempt is hidden while fees are too high and restored if it confirms', () async {
    fees = RecommendedFee(null, 1, null, null, 1);
    var session = await advance(done());
    expect(session.returnedSats, 19878);
    fees = RecommendedFee(null, 160, null, null, 1);
    session = await advance(session);
    expect(session.feeReturned, isFalse);
    expect(session.returnedSats, isNull);
    expect(feeWallet.sends.length, 1);
    feeWallet.inputSats = 0;
    expect(await advance(session), same(session));
    feeWallet.history.add(transfer('return-1', confirmed: true));
    final settled = await advance(session);
    expect(settled.feeReturned, isTrue);
    expect(settled.returnedSats, 19878);
  });

  test('separate confirmed returns count only the outputs belonging to this exit', () async {
    fees = RecommendedFee(null, 1, null, null, 1);
    var session = await advance(done());
    feeWallet.history.add(transfer('return-1', confirmed: true));
    feeWallet.inputSats = 2000;
    session = await advance(session.withExtraFunding(sats: 2000, feeSats: 0));
    expect(session.feeReturned, isFalse);
    expect(feeWallet.sends, [(19878, 1), (1878, 1)]);
    feeWallet.history.addAll([
      transfer('return-2', confirmed: true, balance: -2000),
      transfer('past-refund', confirmed: true),
    ]);
    feeWallet.inputSats = 0;
    session = await advance(session);
    expect(session.feeReturned, isTrue);
    expect(session.returnedSats, 19878 + 1878);
  });

  test('pending transactions with zero pending balance and a sync error both postpone settlement', () async {
    final session = done();
    feeWallet.inputSats = 0;
    feeWallet.history.add(transfer('outgoing', confirmed: false));
    expect(await advance(session), same(session));
    feeWallet.history.clear();
    feeWallet.syncFails = true;
    expect(await advance(session), same(session));
    expect(feeWallet.sends, isEmpty);
  });

  test(
    'below the return address dust limit at one sat per vbyte the leftover is kept; exactly the limit is returned',
    () async {
      fees = RecommendedFee(null, 1, null, null, 1);
      feeWallet.inputSats = 667;
      final earlier = await advance(done(returned: 2690));
      expect(earlier.feeReturned, isTrue);
      expect(earlier.returnedSats, 2690);
      expect(earlier.keptLeftoverSats, isNull);
      final kept = await advance(done());
      expect(kept.feeReturned, isTrue);
      expect(kept.keptLeftoverSats, 667);
      expect(feeWallet.sends, isEmpty);
      feeWallet.inputSats = 668;
      final pending = await advance(done());
      expect(pending.feeReturned, isFalse);
      expect(feeWallet.sends, [(546, 1)]);
    },
  );

  test(
    'a return uses the economy rate from the same quote only if the half-hour rate leaves less than the dust limit',
    () async {
      fees = RecommendedFee(null, 2, null, 1, 1);
      feeWallet.inputSats = 789;
      var session = await advance(done());
      expect(feeWallet.sends, [(667, 1)]);
      expect(feeReads, 1);
      expect(session.isSettled, isFalse);
      expect(session.returnedSats, 667);

      feeWallet.inputSats = 0;
      feeWallet.history.add(transfer('return-1', confirmed: false, balance: -789));
      session = await advance(session);
      expect(session.isSettled, isFalse);
      feeWallet.history[0] = transfer('return-1', confirmed: true, balance: -789);
      session = await advance(session);
      expect(session.isSettled, isTrue);
      expect(session.returnedSats, 667);
      expect(feeReads, 1);

      feeWallet.inputSats = 789;
      for (final (economy, minimum) in [(1.1, 1.0), (1.0, 1.1), (null, 1.0)]) {
        fees = RecommendedFee(null, 2, null, economy, minimum);
        expect((await advance(done())).isSettled, isFalse);
        expect(feeWallet.sends, [(667, 1)]);
      }

      feeWallet.inputSats = 790;
      fees = RecommendedFee(null, 2, null, 1, 1);
      final regular = await advance(done());
      expect(feeWallet.sends, [(667, 1), (546, 2)]);
      expect(regular.returnedSats, 546);
    },
  );

  test('high fees keep the original inputs and block deletion until a return can confirm', () async {
    fees = RecommendedFee(null, 160, null, null, 1);
    final backend = _BackendWithExitSteps(service.exitSteps('abc'));
    final provider = await fakeArkWalletProvider(backend: backend);
    addTearDown(provider.dispose);
    await provider.restore(Uint8List.fromList(utf8.encode('${'abandon ' * 11}about')));
    await provider.syncNow();
    await provider.beginExit(done());
    await provider.syncNow();
    expect(provider.exit!.isSettled, isFalse);
    expect(provider.exit!.returnedSats, isNull);
    expect(provider.exit!.feeReturnDelayed, isTrue);
    expect(ArkExitSession.fromJson(provider.exit!.toJson()).feeReturnDelayed, isTrue);
    expect(await provider.requestDeletion(confirmed: false), ArkDeletionBlock.feeReturn);
    expect(feeWallet.sends, isEmpty);
    fees = RecommendedFee(null, 3, null, null, 1);
    await provider.syncNow();
    expect(feeWallet.sends, [(19634, 3)]);
    expect(provider.exit!.feeReturnDelayed, isFalse);
    expect(provider.exit!.isSettled, isFalse);
    expect(await provider.requestDeletion(confirmed: false), ArkDeletionBlock.feeReturn);
    feeWallet.inputSats = 0;
    feeWallet.history.add(transfer('return-1', confirmed: true, fee: 366));
    await provider.syncNow();
    expect(provider.exit, isNull, reason: 'a received exit files itself once its fee is settled');
    expect(await provider.requestDeletion(confirmed: false), isNull);
  });
}
