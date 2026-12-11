import 'package:bark_bitcoin/bark_bitcoin.dart' as bark;
import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_service.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/model/response/recommended_fee.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  @override
  Future<int> tipHeight() async => 1000;
  @override
  Future<int> sync_() async => 1000;
  @override
  Future<bark.FeeRates> feeRates() async =>
      bark.FeeRates(fastSatPerKwu: 250, regularSatPerKwu: 250, slowSatPerKwu: 250);
  @override
  Future<bark.OnchainBalance> balance() async =>
      bark.OnchainBalance(confirmedSats: 1000, pendingSats: 0, totalSats: 1000);
  @override
  Future<List<bark.OnchainUtxo>> utxos() async => [
    bark.LocalOnchainUtxo(outpoint: bark.OutPoint(txid: 'fund', vout: 0), amountSats: 20000, confirmationHeight: 900),
  ];
  @override
  Future<String> send({required String address, required int amountSats, required int feeRateSatPerVb}) async {
    sends.add((amountSats, feeRateSatPerVb));
    return 'return-${sends.length}';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _ExitWallet wallet;
  late _FeeWallet feeWallet;
  late ArkWalletService service;
  RecommendedFee? fees;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    // ignore: deprecated_member_use_from_same_package
    SharedPrefsRepository().setSharedPreferencesForTest(await SharedPreferences.getInstance());
    wallet = _ExitWallet();
    feeWallet = _FeeWallet();
    fees = null;
    service = ArkWalletService.withExitWallets('abc', wallet, feeWallet, readFees: () async => fees);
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
      expect(progress.feeShortSats, expected * exitPackageVbytes * 2 - 1000);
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
}
