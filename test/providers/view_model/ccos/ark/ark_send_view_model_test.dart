import 'dart:async';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_balance.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/providers/view_model/ccos/ark/ark_send_view_model.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_backend.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../ccos/features/ark/ark_test_fakes.dart';

const _ark =
    'tark1pqma5v23zqqp5z47f6anpx0lp5vu757p3cnxzqx887t8zl3wacuvdgyeyee2puh3zqypf2680f7z8zau5ukptjaa7suxu0vadk0ncdyw4qdeazs9u29fddycffu4m9';
const _described =
    'lnbc1pvjluezsp5zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zygspp5qqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqypqdpl2pkx2ctnv5sxxmmwwd5kgetjypeh2ursdae8g6twvus8g6rfwvs8qun0dfjkxaq9qrsgq357wnc5r2ueh7ck6q93dj32dlqnls087fxdwk8qakdyafkq3yap9us6v52vjjsrvywa6rt52cm9r9zqt8r2t7mlcwspyetp5h2tztugp9lfyql';
const _invoice =
    'lnbcrt300u1p4dtlwusp5nptqcasatxvy082yctgkamwtewxfdnuh3eemk48utk2cp6zz9umspp50rc6tq4889yrpqt5tlmssthes5qxrfzh3qh93fqm8h00j3sav27sdqqxqy9gcqcqzgq9qyysgqcjnlnm5mwfsf09uvnjraxzwj04c2l9gtduntevk95pec3vvkglv9wqu57rnw3mz8t37add2fsrs44llju7ncaty67ay3d2x9kayxxcsqertrwr';

ArkBalance _spendable(int sats) => ArkBalance(
  spendable: sats,
  pendingInRound: 0,
  pendingBoard: 0,
  pendingExit: 0,
  pendingLightningSend: 0,
  claimableLightningReceive: 0,
);

class _TieredFees extends Fake implements ArkWalletProvider {
  _TieredFees(this.sats, this.feeOf);
  final int sats;
  final int Function(int amount) feeOf;

  @override
  ArkBalance get balance => _spendable(sats);

  @override
  Future<int> estimateFee(ArkPaymentRail rail, int amountSats) async => feeOf(amountSats);
}

class _DelayedFees extends Fake implements ArkWalletProvider {
  final quotes = <int, Completer<int>>{};

  @override
  ArkBalance get balance => _spendable(50000);

  @override
  Future<int> estimateFee(ArkPaymentRail rail, int amountSats) => (quotes[amountSats] = Completer<int>()).future;
}

void main() {
  test('a send that bark kept follows its movement status; a sent result stays sent', () {
    const settle = ArkSendViewModel.settledOutcome;
    expect(settle(null, ArkMovementStatus.successful), isNull);
    expect(settle(ArkSendOutcome.sent, ArkMovementStatus.failed), ArkSendOutcome.sent);
    expect(settle(ArkSendOutcome.failed, null), ArkSendOutcome.failed);
    expect(settle(ArkSendOutcome.failed, ArkMovementStatus.pending), ArkSendOutcome.pending);
    expect(settle(ArkSendOutcome.pending, ArkMovementStatus.successful), ArkSendOutcome.sent);
    expect(settle(ArkSendOutcome.pending, ArkMovementStatus.canceled), ArkSendOutcome.failed);
    expect(settle(ArkSendOutcome.pending, ArkMovementStatus.failed), ArkSendOutcome.failed);
  });

  setUp(() => ArkPaymentRequest.clock = () => DateTime.utc(2026, 10, 19, 12));
  tearDown(() => ArkPaymentRequest.clock = DateTime.now);
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeArkBackend backend;
  late ArkWalletProvider wallet;
  late ArkSendViewModel viewModel;

  setUpAll(() => NetworkType.setNetworkType(NetworkType.regtest));

  setUp(() async {
    backend = FakeArkBackend()..currentBalance = _spendable(50000);
    wallet = await fakeArkWalletProvider(backend: backend);
    await wallet.restore(
      Uint8List.fromList(
        'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about'.codeUnits,
      ),
    );
    viewModel = ArkSendViewModel(wallet, network: NetworkType.regtest, feeDelay: Duration.zero);
  });

  tearDown(() => viewModel.dispose());

  test('an Ark address needs an amount, then estimates the fee', () async {
    viewModel.setInput(_ark);
    expect(viewModel.rail, ArkPaymentRail.ark);
    expect(viewModel.needsAmount, isTrue);
    expect(viewModel.canContinue, isFalse);

    backend.sendFee = 0;
    await viewModel.setAmount(1000);

    expect(viewModel.fee, 0);
    expect(viewModel.canContinue, isTrue);
    expect(viewModel.total, 1000);
  });

  test('an expired balance can go out over Lightning but waits for renewal on Ark', () async {
    backend
      ..sendFee = 20
      ..currentBalance = const ArkBalance(
        spendable: 0,
        pendingInRound: 0,
        pendingBoard: 0,
        pendingExit: 0,
        pendingLightningSend: 0,
        claimableLightningReceive: 0,
        needsRefresh: 40000,
        lightningOnly: 40000,
      );
    await wallet.syncNow();

    viewModel.setInput(_ark);
    await viewModel.setAmount(1000);
    expect(viewModel.availableSats, 0);
    expect(viewModel.renewalPendingSats, 40000);
    expect(viewModel.problem, ArkSendProblem.notEnoughBalance);

    viewModel.setInput('alice@example.com');
    await viewModel.setAmount(39980);
    expect(viewModel.rail, ArkPaymentRail.lightningAddress);
    expect(viewModel.availableSats, 40000);
    expect(viewModel.renewalPendingSats, 0);
    expect(viewModel.canContinue, isTrue);

    await viewModel.setAmount(39981);
    expect(viewModel.problem, ArkSendProblem.notEnoughBalance);
  });

  for (final (name, balance, feeOf, amount) in <(String, int, int Function(int), int)>[
    ('a flat fee', 1000, (_) => 20, 980),
    ('no fee', 1000, (_) => 0, 1000),
    ('a fee that drops once the amount fits', 100000, (sats) => sats > 99500 ? 500 : 200, 99500),
    ('a fee that grows with the amount', 100000, (sats) => (sats * 0.005).ceil(), 99502),
  ]) {
    test('max leaves room for the Lightning fee: $name', () async {
      final model = ArkSendViewModel(_TieredFees(balance, feeOf), network: NetworkType.regtest, feeDelay: Duration.zero)
        ..setInput('alice@example.com');
      addTearDown(model.dispose);
      await model.setMaxAmount();
      expect(model.amountSats, amount);
      expect(model.fee, feeOf(amount));
      expect(model.canContinue, isTrue);
    });
  }

  test('max falls back to the whole balance when the fee eats it or cannot be read, and on Ark', () async {
    backend.sendFee = 60000;
    viewModel.setInput('alice@example.com');
    await viewModel.setMaxAmount();
    expect(viewModel.amountSats, 50000);
    expect(viewModel.problem, ArkSendProblem.notEnoughBalance);

    backend.sendFeeError = StateError('no server');
    await viewModel.setMaxAmount();
    expect(viewModel.amountSats, 50000);
    expect(viewModel.problem, ArkSendProblem.feeFailed);

    backend
      ..sendFeeError = null
      ..sendFee = 0;
    viewModel.setInput(_ark);
    await viewModel.setMaxAmount();
    expect(viewModel.total, 50000);
    expect(viewModel.canContinue, isTrue);
  });

  test('typing an amount while max is being worked out wins', () async {
    final fees = _DelayedFees();
    final model = ArkSendViewModel(fees, network: NetworkType.regtest, feeDelay: Duration.zero)
      ..setInput('alice@example.com');
    addTearDown(model.dispose);
    final max = model.setMaxAmount();
    expect(model.canContinue, isFalse);
    final typed = model.setAmount(1000);
    await Future<void>.delayed(Duration.zero);
    fees.quotes[50000]!.complete(20);
    await max;
    fees.quotes[1000]!.complete(20);
    await typed;
    expect(model.amountSats, 1000);
    expect(model.fee, 20);
  });

  for (final oldFails in [false, true]) {
    test('a late fee response leaves the newer quote in place (old request fails: $oldFails)', () async {
      final fees = _DelayedFees();
      final model = ArkSendViewModel(fees, network: NetworkType.regtest, feeDelay: Duration.zero)..setInput(_ark);
      addTearDown(model.dispose);
      final first = model.setAmount(1000);
      await Future<void>.delayed(Duration.zero);
      final second = model.setAmount(2000);
      await Future<void>.delayed(Duration.zero);
      fees.quotes[2000]!.complete(20);
      await second;
      if (oldFails) {
        fees.quotes[1000]!.completeError(StateError('old quote failed'));
      } else {
        fees.quotes[1000]!.complete(10);
      }
      await first;
      expect(model.fee, 20);
      expect(model.total, 2020);
      expect(model.canContinue, isTrue);
    });
  }

  test('a queued fee cannot enable the new amount while its estimate is pending', () async {
    await wallet.syncNow();
    backend.syncGate = Completer<void>();
    final sync = wallet.syncNow();
    viewModel.setInput(_ark);
    final first = viewModel.setAmount(1000);
    await Future<void>.delayed(Duration.zero);
    final second = viewModel.setAmount(2000);
    backend.syncGate!.complete();
    await sync;
    await first;
    expect(viewModel.fee, isNull);
    expect(viewModel.isEstimating, isTrue);
    expect(viewModel.canContinue, isFalse);
    await second;
    expect(viewModel.canContinue, isTrue);
  });

  test('changing to a destination with no amount invalidates a fee that is in flight', () async {
    final fees = _DelayedFees();
    final model = ArkSendViewModel(fees, network: NetworkType.regtest, feeDelay: Duration.zero)..setInput(_ark);
    addTearDown(model.dispose);
    final first = model.setAmount(1000);
    await Future<void>.delayed(Duration.zero);
    model.setInput('alice@example.com');
    fees.quotes[1000]!.complete(10);
    await first;
    expect(model.fee, isNull);
    expect(model.isEstimating, isFalse);
  });

  test('replacing an amount before the debounce completes both requests', () async {
    viewModel.setInput(_ark);
    var firstDone = false;
    unawaited(viewModel.setAmount(1000).then((_) => firstDone = true));
    await viewModel.setAmount(2000);
    expect(firstDone, isTrue);
    expect(viewModel.total, 2000);
  });

  test('an invoice brings its own amount', () async {
    viewModel.setInput(_invoice);
    await Future<void>.delayed(Duration.zero);

    expect(viewModel.rail, ArkPaymentRail.lightningInvoice);
    expect(viewModel.needsAmount, isFalse);
    expect(viewModel.amountSats, 30000);
  });

  test('more than the balance cannot continue', () async {
    viewModel.setInput(_ark);
    await viewModel.setAmount(60000);

    expect(viewModel.problem, ArkSendProblem.notEnoughBalance);
    expect(viewModel.hasInputProblem, isFalse);
    expect(viewModel.canContinue, isFalse);
  });

  test('clearing the amount after a failed fee estimate clears the failure', () async {
    backend.sendFeeError = StateError('server down');
    viewModel.setInput(_ark);
    await viewModel.setAmount(1000);
    expect(viewModel.problem, ArkSendProblem.feeFailed);

    await viewModel.setAmount(null);

    expect(viewModel.problem, isNull);
  });

  test('an on-chain address alone is refused for now', () {
    viewModel.setInput('bcrt1q7kcrvjzszlxme7fgs2euvv6lkgf99jdu8zjnus');

    expect(viewModel.problem, ArkSendProblem.onchainNotYet);
    expect(viewModel.hasInputProblem, isTrue);
    expect(viewModel.canContinue, isFalse);
  });

  test('a valid destination is not an input problem', () {
    viewModel.setInput(_ark);

    expect(viewModel.hasInputProblem, isFalse);
  });

  test('sending passes the destination and amount', () async {
    viewModel.setInput(_ark);
    await viewModel.setAmount(1000);

    final result = await viewModel.send();

    expect(result.outcome, ArkSendOutcome.sent);
    expect(backend.sent.single, (ArkPaymentRail.ark, _ark, 1000));
  });

  test('a request that carries an amount fills it in, and a new request clears it', () {
    viewModel.setInput('bitcoin:?ark=$_ark&amount=0.00002');
    expect(viewModel.amountSats, 2000);
    expect(viewModel.invoiceHasAmount, isFalse);

    viewModel.setAmount(1500);
    expect(viewModel.amountSats, 1500);

    viewModel.setInput(_ark);
    expect(viewModel.amountSats, isNull);
  });

  group('memo', () {
    test('starts with the memo the request carries and resets with a new request', () {
      viewModel.setInput('bitcoin:?ark=$_ark&message=Lunch');
      expect(viewModel.memo, 'Lunch');

      viewModel.setMemo('Lunch with Mina');
      expect(viewModel.memo, 'Lunch with Mina');

      viewModel.setInput(_ark);
      expect(viewModel.memo, '');
    });

    test('an invoice description fills the memo until I edit it', () {
      ArkPaymentRequest.clock = () => DateTime.utc(2017, 6, 1, 11);
      final mainnet = ArkSendViewModel(wallet, network: NetworkType.mainnet, feeDelay: Duration.zero)
        ..setInput(_described);
      addTearDown(mainnet.dispose);

      expect(mainnet.memo, 'Please consider supporting this project');
      mainnet.setMemo('커피');
      expect(mainnet.memo, '커피');
    });

    test('is saved on the movement the send made', () async {
      viewModel.setInput(_ark);
      await viewModel.setAmount(1000);
      viewModel.setMemo('Rent');

      final result = await viewModel.send();

      expect(wallet.memoOf(result.movementId!), 'Rent');
    });
  });

  group('invoice expiry', () {
    final expiresAt = DateTime.utc(2026, 10, 21, 11, 24, 12);
    void at(Duration beforeExpiry) => ArkPaymentRequest.clock = () => expiresAt.subtract(beforeExpiry);

    test('says how many minutes are left once expiry is near', () {
      at(const Duration(minutes: 3, seconds: 30));
      viewModel.setInput(_invoice);

      expect(viewModel.problem, isNull);
      expect(viewModel.invoiceMinutesLeft, 4);
    });

    test('stays quiet while expiry is far away', () {
      at(const Duration(minutes: 30));
      viewModel.setInput(_invoice);

      expect(viewModel.invoiceMinutesLeft, isNull);
    });

    test('an invoice that expires while the screen is open becomes expired', () async {
      at(const Duration(seconds: 1));
      viewModel.setInput(_invoice);
      var notified = 0;
      void listener() => notified++;
      viewModel.addListener(listener);
      addTearDown(() => viewModel.removeListener(listener));
      at(Duration.zero);

      await Future<void>.delayed(const Duration(milliseconds: 1500));

      expect(notified, greaterThan(0));
      expect(viewModel.problem, ArkSendProblem.expiredInvoice);
      expect(viewModel.invoiceMinutesLeft, isNull);
      expect(viewModel.canContinue, isFalse);
    });
  });

  test('known bark and server errors become reasons the user can read, the rest none', () {
    expect(ArkSendViewModel.failureOf(StateError('Invoice has already been paid')), ArkSendFailure.alreadyPaid);
    expect(ArkSendViewModel.failureOf('bad user input: invoice expired'), ArkSendFailure.expired);
    expect(
      ArkSendViewModel.failureOf('Insufficient money available. Needed 0.00002 BTC but 0 BTC is available'),
      ArkSendFailure.insufficientFunds,
    );
    expect(ArkSendViewModel.failureOf('payment failed: no route'), ArkSendFailure.noRoute);
    expect(ArkSendViewModel.failureOf(const ArkServerDownException()), ArkSendFailure.serverDown);
    expect(ArkSendViewModel.failureOf('boom'), isNull);
    expect(ArkSendViewModel.failureOf(null), isNull);
  });
}
