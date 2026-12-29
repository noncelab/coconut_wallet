import 'dart:async';
import 'dart:ui';

import 'package:coconut_lib/coconut_lib.dart';

import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/constants/consensus_constants.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/model/node/wallet_update_info.dart';
import 'package:coconut_wallet/model/node/node_provider_state.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/providers/view_model/send/send_view_model.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/repository/realm/wallet_preferences_repository.dart';
import 'package:coconut_wallet/services/model/response/recommended_fee.dart';
import 'package:coconut_wallet/utils/fiat_input_quote.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/fiat_quote_providers.dart';

class FakeWalletListItemBase extends Fake implements WalletItemBase {
  @override
  final int id;
  FakeWalletListItemBase(this.id);
}

class FakeWalletProvider extends Fake implements WalletProvider {
  final List<WalletItemBase> _walletItems;
  final Map<int, Set<String>> _addressesByWalletId;

  FakeWalletProvider({List<WalletItemBase>? walletItems, Map<int, Set<String>>? addressesByWalletId})
    : _walletItems = walletItems ?? [],
      _addressesByWalletId = addressesByWalletId ?? {};

  @override
  List<WalletItemBase> get walletItemList => _walletItems;

  @override
  bool containsAddress(int walletId, String address, {bool? isChange}) {
    return _addressesByWalletId[walletId]?.contains(address) ?? false;
  }

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

class FakeSendInfoProvider extends Fake implements SendInfoProvider {
  @override
  void clear() {}

  @override
  void setSendEntryPoint(SendEntryPoint sendEntryPoint) {}
}

class FakePreferenceProvider extends Fake implements PreferenceProvider {
  final BitcoinUnit unit;
  @override
  final TransactionFeeLevel defaultFeeLevel;

  FakePreferenceProvider({this.unit = BitcoinUnit.sats, this.defaultFeeLevel = TransactionFeeLevel.halfhour});

  @override
  BitcoinUnit get currentUnit => unit;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

class _SendNode extends Fake implements NodeProvider {
  @override
  NodeProviderState get state => const NodeProviderState(nodeSyncState: NodeSyncState.completed, registeredWallets: {});
  @override
  Stream<NodeSyncState> get syncStateStream => const Stream.empty();
  @override
  Stream<WalletUpdateInfo> getWalletStateStream(int walletId) => const Stream.empty();
}

class FakeTransactionDraftRepository extends Fake implements TransactionDraftRepository {}

class FakeUtxoRepository extends Fake implements UtxoRepository {}

class FakeWalletPreferencesRepository extends Fake implements WalletPreferencesRepository {}

class _TestSendViewModel extends SendViewModel {
  final response = Completer<RecommendedFee?>();
  final int? testBalance;

  @override
  int get balance => testBalance ?? super.balance;

  _TestSendViewModel({
    this.testBalance,
    required FakeWalletProvider walletProvider,
    BitcoinUnit unit = BitcoinUnit.sats,
    TransactionFeeLevel defaultFeeLevel = TransactionFeeLevel.halfhour,
    void Function(String)? onRate,
    int? walletId,
    int? draftId,
    QuotePrices? prices,
    QuoteConnectivity? connectivity,
  }) : super(
         walletProvider,
         FakeSendInfoProvider(),
         FakePreferenceProvider(unit: unit, defaultFeeLevel: defaultFeeLevel),
         FakeTransactionDraftRepository(),
         FakeUtxoRepository(),
         _SendNode(),
         true,
         (_) {},
         onRate ?? (_) {},
         (_) {},
         walletId,
         SendEntryPoint.home,
         draftId,
         null,
         FiatInputQuoteNotifier(
           fiat: FiatCode.KRW,
           prices: prices ?? QuotePrices(),
           connectivity: connectivity ?? QuoteConnectivity(),
         ),
       );

  @override
  Future<RecommendedFee?> loadRecommendedFees() => response.future;
}

class _OwnWalletSendViewModel extends _TestSendViewModel {
  _OwnWalletSendViewModel(this.wallet, {required super.walletProvider});

  final WalletItemBase wallet;

  @override
  WalletItemBase? get selectedWalletItem => wallet;
}

void main() {
  const createViewModel = _TestSendViewModel.new;

  group('payjoin to the sending wallet', () {
    const own = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';
    const other = 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh';
    String uriTo(String address) => 'bitcoin:$address?pj=https://payjo.in/ABC';

    _OwnWalletSendViewModel createFor(String address) {
      final vm = _OwnWalletSendViewModel(
        FakeWalletListItemBase(1),
        walletProvider: FakeWalletProvider(
          addressesByWalletId: {
            1: {own},
          },
        ),
      );
      vm.setAddressText(address, 0);
      vm.setPayjoinUri(uriTo(address), 0);
      return vm;
    }

    test('an address of the sending wallet drops the payjoin', () {
      final vm = createFor(own);
      addTearDown(vm.dispose);
      expect(vm.isPayjoinToSendingWallet(0), isTrue);
      expect(vm.payjoinUsableFor(0), isNull);
    });

    test('an address of another wallet keeps the payjoin check', () {
      final vm = createFor(other);
      addTearDown(vm.dispose);
      expect(vm.isPayjoinToSendingWallet(0), isFalse);
    });
  });

  for (final (level, expected) in [
    (TransactionFeeLevel.hour, '0.14'),
    (TransactionFeeLevel.halfhour, '2.0'),
    (TransactionFeeLevel.fastest, '3.0'),
  ]) {
    test('새 송금에 저장된 ${level.name} 등급의 추천값을 한 번만 적용한다', () async {
      final rates = <String>[];
      final vm = createViewModel(walletProvider: FakeWalletProvider(), defaultFeeLevel: level, onRate: rates.add);
      addTearDown(vm.dispose);
      vm.response.complete(RecommendedFee(3, 2, 0.14, null, null));
      await Future<void>.delayed(Duration.zero);
      await vm.refreshRecommendedFees();
      expect(rates, [expected]);
    });
  }

  test('열려던 지갑이 없어져도 추천 수수료를 받고 송금을 대기한다', () async {
    final rates = <String>[];
    final vm = createViewModel(walletProvider: FakeWalletProvider(), walletId: 1, onRate: rates.add);
    addTearDown(vm.dispose);
    vm.response.complete(RecommendedFee(3, 2, 1, null, null));
    await Future<void>.delayed(Duration.zero);
    expect(rates, ['2.0']);
    expect(vm.estimatedFeeInSats, isNull);
    expect(vm.isReadyToSend, isFalse);
  });

  test('저장된 등급의 추천값이 없으면 수수료 입력을 비워 둔다', () async {
    final rates = <String>[];
    final vm = createViewModel(walletProvider: FakeWalletProvider(), onRate: rates.add);
    addTearDown(vm.dispose);
    vm.response.complete(RecommendedFee(3, null, 1, null, null));
    await Future<void>.delayed(Duration.zero);
    expect(rates, isEmpty);
  });

  for (final manualText in ['0.12', '']) {
    test('추천 응답이 도착하기 전 직접 편집한 값 "$manualText"을 유지한다', () async {
      final rates = <String>[];
      final vm = createViewModel(walletProvider: FakeWalletProvider(), onRate: rates.add);
      addTearDown(vm.dispose);
      vm.setFeeRateText(manualText);
      vm.response.complete(RecommendedFee(3, 2, 1, null, null));
      await Future<void>.delayed(Duration.zero);
      expect(rates, isEmpty);
      // 유지한 값도 새로 받은 최소 추천값(1)보다 낮으면 경고한다.
      expect(vm.isFeeRateLowerThanMin, manualText.isNotEmpty);
    });
  }

  test('초안으로 시작하면 추천 수수료로 자동 입력하지 않는다', () async {
    final rates = <String>[];
    final vm = createViewModel(walletProvider: FakeWalletProvider(), onRate: rates.add, draftId: 1);
    addTearDown(vm.dispose);
    vm.response.complete(RecommendedFee(3, 2, 1, null, null));
    await Future<void>.delayed(Duration.zero);
    expect(rates, isEmpty);
  });

  testWidgets('수수료 응답 전에 보내기 화면을 닫아도 오류가 발생하지 않는다', (tester) async {
    final viewModel = createViewModel(walletProvider: FakeWalletProvider());
    viewModel.dispose();
    viewModel.response.complete(RecommendedFee(3, 2, 1, null, null));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  });

  group('isOwnAddress', () {
    test('지갑이 없으면 false 반환', () {
      final viewModel = createViewModel(walletProvider: FakeWalletProvider());
      addTearDown(viewModel.dispose);
      expect(viewModel.isOwnAddress('bc1qtest123'), false);
    });

    test('지갑에 포함된 주소면 true 반환', () {
      const address = 'bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4';
      final viewModel = createViewModel(
        walletProvider: FakeWalletProvider(
          walletItems: [FakeWalletListItemBase(1)],
          addressesByWalletId: {
            1: {address},
          },
        ),
      );
      addTearDown(viewModel.dispose);
      expect(viewModel.isOwnAddress(address), true);
    });

    test('지갑에 포함되지 않은 주소면 false 반환', () {
      final viewModel = createViewModel(
        walletProvider: FakeWalletProvider(
          walletItems: [FakeWalletListItemBase(1)],
          addressesByWalletId: {
            1: {'bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4'},
          },
        ),
      );
      addTearDown(viewModel.dispose);
      expect(viewModel.isOwnAddress('bc1qdifferentaddress'), false);
    });

    test('여러 지갑 중 두 번째 지갑에 포함된 주소면 true 반환', () {
      const address = 'bc1qsecondwalletaddress';
      final viewModel = createViewModel(
        walletProvider: FakeWalletProvider(
          walletItems: [FakeWalletListItemBase(1), FakeWalletListItemBase(2)],
          addressesByWalletId: {
            1: {'bc1qfirstwalletaddress'},
            2: {address},
          },
        ),
      );
      addTearDown(viewModel.dispose);
      expect(viewModel.isOwnAddress(address), true);
    });

    test('빈 문자열은 false 반환', () {
      final viewModel = createViewModel(
        walletProvider: FakeWalletProvider(
          walletItems: [FakeWalletListItemBase(1)],
          addressesByWalletId: {
            1: {'bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4'},
          },
        ),
      );
      addTearDown(viewModel.dispose);
      expect(viewModel.isOwnAddress(''), false);
    });

    test('유사하지만 다른 주소면 false 반환', () {
      final viewModel = createViewModel(
        walletProvider: FakeWalletProvider(
          walletItems: [FakeWalletListItemBase(1)],
          addressesByWalletId: {
            1: {'bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4'},
          },
        ),
      );
      addTearDown(viewModel.dispose);
      expect(viewModel.isOwnAddress('bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t5'), false);
    });

    test('여러 지갑 모두에 포함되지 않은 주소면 false 반환', () {
      final viewModel = createViewModel(
        walletProvider: FakeWalletProvider(
          walletItems: [FakeWalletListItemBase(1), FakeWalletListItemBase(2), FakeWalletListItemBase(3)],
          addressesByWalletId: {
            1: {'addr_wallet1_a', 'addr_wallet1_b'},
            2: {'addr_wallet2_a'},
            3: {'addr_wallet3_a', 'addr_wallet3_b', 'addr_wallet3_c'},
          },
        ),
      );
      addTearDown(viewModel.dispose);
      expect(viewModel.isOwnAddress('addr_not_owned'), false);
    });

    test('첫 번째 지갑에서 바로 발견되면 나머지 지갑은 확인하지 않아도 true 반환', () {
      const address = 'bc1qfirstwalletaddress';
      final viewModel = createViewModel(
        walletProvider: FakeWalletProvider(
          walletItems: [FakeWalletListItemBase(1), FakeWalletListItemBase(2)],
          addressesByWalletId: {
            1: {address},
            2: {},
          },
        ),
      );
      addTearDown(viewModel.dispose);
      expect(viewModel.isOwnAddress(address), true);
    });
  });

  group('fiat input', () {
    late _TestSendViewModel vm;
    late QuotePrices prices;
    late QuoteConnectivity connection;
    setUp(() {
      prices = QuotePrices(price: 100000000);
      connection = QuoteConnectivity();
      vm = createViewModel(
        walletProvider: FakeWalletProvider(),
        unit: BitcoinUnit.btc,
        testBalance: 100000,
        prices: prices,
        connectivity: connection,
      );
      addTearDown(vm.dispose);
    });

    for (final invalid in [-100000, kMaxSupplySats + 1]) {
      test('external sats $invalid clear only the affected recipient until edited', () {
        vm.setAmountText(99, 0);
        vm.addRecipient();
        vm.setCurrentPage(1);
        vm.setAmountText(10000, 1);
        expect(vm.swapAmountUnit(), isTrue);
        expect(vm.amountInputsValid, isTrue);

        vm.setAmountText(invalid, 1);
        expect(vm.isFiatMode, isFalse);
        expect(vm.recipientList.map((r) => r.amount), ['0.00000099', '']);
        expect(vm.amountInputsValid, isFalse);
        vm.editAmount('0.0002');
        expect(vm.recipientList.map((r) => r.amount), ['0.00000099', '0.0002']);
        expect(vm.amountInputsValid, isTrue);
      });
    }

    test('toggleUnit changes the bitcoin display without re-quoting fiat or leaving fiat mode', () {
      vm.setAmountText(99, 0);
      vm.addRecipient();
      vm.setCurrentPage(1);
      vm.setAmountText(103448, 1);
      prices.publish(145000000);
      expect(vm.swapAmountUnit(), isTrue);
      vm.editAmount('150,000');
      final inputs = [vm.amountInputText(0), vm.amountInputText(1)];
      prices.publish(290000000);

      vm.toggleUnit();
      expect(vm.currentUnit, BitcoinUnit.sats);
      expect(vm.isFiatMode, isTrue);
      expect([vm.amountInputText(0), vm.amountInputText(1)], inputs);
      expect(vm.recipientList.map((r) => r.amount), ['99', '103448']);
      expect(vm.amountLineText(1), '≈ 103,448 sats');

      vm.toggleUnit();
      expect(vm.currentUnit, BitcoinUnit.bip177);
      expect(vm.isFiatMode, isTrue);
      expect([vm.amountInputText(0), vm.amountInputText(1)], inputs);
      expect(vm.recipientList.map((r) => r.amount), ['99', '103448']);
      expect(vm.amountLineText(1), allOf(contains(BitcoinUnit.bip177.symbol), contains('103,448')));

      vm.toggleUnit();
      expect(vm.currentUnit, BitcoinUnit.btc);
      expect(vm.isFiatMode, isTrue);
      expect(vm.amountInputText(1), '150,000');
      expect(vm.recipientList.map((r) => r.amount), ['0.00000099', '0.00103448']);
    });

    test('ticks and lossy round trips preserve each canonical bitcoin amount', () {
      vm.setAmountText(99, 0);
      vm.addRecipient();
      vm.setCurrentPage(1);
      vm.setAmountText(103448, 1);
      prices.publish(1000000);
      expect(vm.swapAmountUnit(), isTrue);
      expect(vm.amountInputText(0), '1');
      expect(vm.amountInputText(1), '1,034');
      prices.publish(2000000);
      expect(vm.amountInputText(1), '1,034');
      for (var i = 0; i < 3; i++) {
        vm.swapAmountUnit();
        expect(vm.recipientList.map((r) => r.amount), ['0.00000099', '0.00103448']);
        vm.swapAmountUnit();
      }
    });

    test('offline edits clear sats, and only surviving pending recipients convert once', () {
      vm.swapAmountUnit();
      vm.editAmount('100');
      vm.addRecipient();
      vm.setCurrentPage(1);
      vm.editAmount('200');
      connection.setOnline(false);
      vm.editAmount('300');
      vm.setCurrentPage(0);
      vm.editAmount('400');
      expect(vm.recipientList.map((r) => r.amount), ['', '']);
      vm.addRecipient();
      vm.setCurrentPage(2);
      vm.editAmount('500');
      vm.deleteRecipient();
      connection.setOnline(true);
      expect(vm.recipientList.map((r) => r.amount), ['0.000004', '0.000003']);
      prices.publish(200000000);
      expect(vm.recipientList.map((r) => r.amount), ['0.000004', '0.000003']);
      vm.editAmount('600');
      expect(vm.recipientList.last.amount, '0.000003');
    });

    for (final pending in [true, false]) {
      test('leaving ${pending ? "pending" : "zero-sat"} fiat keeps just that card blocked until edited', () {
        prices.publish(300000000);
        vm.swapAmountUnit();
        vm.editAmount('3,000');
        if (pending) prices.publish(300000000, isStale: true);
        vm.editAmount('1');
        vm.swapAmountUnit();
        expect(vm.amountInputText(0), isEmpty);
        expect(vm.amountInputsValid, isFalse);
        prices.publish(300000000);
        vm.addRecipient();
        vm.setCurrentPage(1);
        vm.editAmount('1');
        vm.swapAmountUnit();
        vm.swapAmountUnit();
        expect(vm.amountInputsValid, isFalse);
        vm.setCurrentPage(0);
        vm.editAmount('0.001');
        expect(vm.amountInputsValid, isTrue);
      });
    }

    for (final pending in [false, true]) {
      test('deleting max releases a previously blocked ${pending ? "pending" : "zero"} recipient', () {
        vm.swapAmountUnit();
        if (pending) connection.setOnline(false);
        vm.editAmount(pending ? '500' : '0');
        vm.swapAmountUnit();
        expect(vm.amountInputsValid, isFalse);
        vm.addRecipient();
        vm.setCurrentPage(1);
        vm.setMaxMode(true);
        vm.deleteRecipient();
        expect(vm.recipientList.single.amount, '0.00100000');
        expect(vm.amountInputsValid, isTrue);
        connection.setOnline(true);
        expect(vm.recipientList.single.amount, '0.00100000');
      });
    }

    for (final deleted in [0, 1]) {
      test('deleting recipient $deleted exits fiat when only max remains', () {
        vm.setAmountText(1000, 0);
        vm.addRecipient();
        vm.setCurrentPage(1);
        vm.setMaxMode(true);
        vm.setCurrentPage(0);
        expect(vm.swapAmountUnit(), isTrue);
        prices.publish(100000000, isStale: true);
        vm.setCurrentPage(deleted);
        vm.deleteRecipient();
        expect(vm.isFiatMode, isFalse);
        expect(vm.recipientList.single.amount, '0.00100000');
        expect(vm.amountInputsValid, isTrue);
      });
    }

    test('promoting a pending recipient to max preserves other pending fiat edits', () {
      vm.addRecipient();
      vm.addRecipient();
      vm.setCurrentPage(2);
      vm.setMaxMode(true);
      vm.setCurrentPage(0);
      vm.swapAmountUnit();
      connection.setOnline(false);
      vm.editAmount('500');
      vm.setCurrentPage(1);
      vm.editAmount('2100000000000001');
      vm.setCurrentPage(2);
      vm.deleteRecipient();
      expect(vm.isFiatMode, isTrue);
      expect(vm.amountInputText(0), '500');
      expect(vm.recipientList.last.amount, '0.00100000');
      connection.setOnline(true);
      expect(vm.recipientList.first.amount, '0.000005');
      expect(vm.recipientList.last.amount, '0.00099500');
      expect(vm.amountInputsValid, isTrue);
      prices.publish(200000000);
      expect(vm.recipientList.last.amount, '0.00099500');
    });

    test('clearing the field immediately removes its contribution to the displayed total', () {
      vm.setAmountText(100000, 0);
      vm.editAmount('');
      expect(vm.amountSumText, '0 BTC');
    });

    test('a fresh over-cap edit keeps the last accepted fiat text and sats', () {
      vm.swapAmountUnit();
      vm.editAmount('20,000');
      vm.editAmount('2,100,000,000,000,001');
      expect(vm.amountInputText(0), '20,000');
      expect(vm.recipientList.single.amount, '0.0002');
    });

    test('deferred over-cap input clears the field and stays blocked after swapping', () {
      vm.swapAmountUnit();
      vm.editAmount('20,000');
      prices.publish(null);
      vm.editAmount('2100000000000001');
      prices.publish(100000000);
      expect(vm.amountInputText(0), isEmpty);
      expect(vm.recipientList.single.amount, isEmpty);
      vm.swapAmountUnit();
      expect(vm.amountInputsValid, isFalse);
      vm.editAmount('0.0001');
      expect(vm.amountInputsValid, isTrue);
    });

    test('bitcoin zero viewed in fiat becomes empty and blocked on exit', () {
      vm.editAmount('0');
      vm.swapAmountUnit();
      expect(vm.amountInputsValid, isFalse);
      vm.swapAmountUnit();
      expect(vm.amountInputText(0), isEmpty);
      expect(vm.amountInputsValid, isFalse);
    });

    test('invalid nonempty bitcoin text cannot reuse sats after a swap', () {
      vm.editAmount('0.001');
      vm.editAmount('NaN');
      expect(vm.recipientList.single.amount, isEmpty);
      vm.swapAmountUnit();
      vm.swapAmountUnit();
      expect(vm.amountInputsValid, isFalse);
      vm.editAmount('0.0001');
      expect(vm.amountInputsValid, isTrue);
    });
  });

  group('recipient input order', () {
    late NetworkType previousNetwork;
    setUp(() {
      previousNetwork = NetworkType.currentNetworkType;
      NetworkType.setNetworkType(NetworkType.mainnet);
    });
    tearDown(() => NetworkType.setNetworkType(previousNetwork));
    const address = '1BoatSLRHtKNngkdXEeobR76b53LETtpyT';

    test('amount then scanned address updates fee visibility on completion', () {
      final vm = createViewModel(walletProvider: FakeWalletProvider());
      addTearDown(vm.dispose);
      vm.setAmountText(10000, 0);
      expect(vm.showFeeBoard, isFalse);
      vm.setAddressText(address, 0);
      expect(vm.showFeeBoard, isFalse);
      vm.validateAllFieldsOnFocusLost();
      expect(vm.showFeeBoard, isTrue);
      expect(vm.recipientList.single.addressError, AddressError.none);
    });

    test('address then an amount edit waits for focus out', () {
      final vm = createViewModel(walletProvider: FakeWalletProvider());
      addTearDown(vm.dispose);
      vm.setAddressText(address, 0);
      expect(vm.showFeeBoard, isFalse);
      vm.editAmount('10000');
      expect(vm.showFeeBoard, isFalse);
      expect(vm.recipientList.single.minimumAmountError, AmountError.none);
      vm.validateAllFieldsOnFocusLost();
      expect(vm.showFeeBoard, isTrue);
    });

    test('invalid address does not reveal fee board', () {
      final vm = createViewModel(walletProvider: FakeWalletProvider());
      addTearDown(vm.dispose);
      vm.setAmountText(10000, 0);
      vm.setAddressText('invalid', 0);
      expect(vm.recipientList.single.addressError, AddressError.none);
      vm.validateAllFieldsOnFocusLost();
      expect(vm.recipientList.single.addressError, AddressError.invalid);
      expect(vm.showFeeBoard, isFalse);
      expect(vm.isReadyToSend, isFalse);
    });
  });

  group('editAmount', () {
    void checkEdits(String name, BitcoinUnit unit, List<(String, String)> edits, {bool commaDecimal = false}) {
      test(name, () {
        if (commaDecimal) {
          NumberFormatConfig.instance.applyPreset(NumberFormatPreset.commaDecimal);
          addTearDown(() => NumberFormatConfig.instance.applyPreset(NumberFormatPreset.dotDecimal));
        }
        final vm = createViewModel(walletProvider: FakeWalletProvider(), unit: unit);
        addTearDown(vm.dispose);
        for (final (input, expected) in edits) {
          vm.editAmount(input);
          expect(vm.recipientList.single.amount, expected, reason: input);
        }
      });
    }

    checkEdits('sats accepts whole-field digit edits', BitcoinUnit.sats, [('1', '1'), ('12', '12'), ('123', '123')]);
    checkEdits('sats replaces an initial zero', BitcoinUnit.sats, [('0', '0'), ('05', '5')]);
    checkEdits('sats supports backspace through empty', BitcoinUnit.sats, [('12', '12'), ('1', '1'), ('', '')]);
    checkEdits('a leading BTC separator supplies a zero', BitcoinUnit.btc, [('.', '0.')]);
    checkEdits('BTC normalizes the localized separator', BitcoinUnit.btc, [
      ('1,', '1.'),
      ('1,5', '1.5'),
    ], commaDecimal: true);
    checkEdits('BTC retains at most eight fractional digits', BitcoinUnit.btc, [
      ('0.12345678', '0.12345678'),
      ('0.123456789', '0.12345678'),
    ]);
    checkEdits('a malformed second decimal clears the BTC amount', BitcoinUnit.btc, [('1.5', '1.5'), ('1.5.2', '')]);
  });
}
