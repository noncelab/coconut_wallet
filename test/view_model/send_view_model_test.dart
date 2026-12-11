import 'dart:async';
import 'dart:ui';

import 'package:coconut_lib/coconut_lib.dart';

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
import 'package:flutter_test/flutter_test.dart';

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

  _TestSendViewModel({
    required FakeWalletProvider walletProvider,
    BitcoinUnit unit = BitcoinUnit.sats,
    TransactionFeeLevel defaultFeeLevel = TransactionFeeLevel.halfhour,
    void Function(String)? onRate,
    int? walletId,
    int? draftId,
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
       );

  @override
  Future<RecommendedFee?> loadRecommendedFees() => response.future;
}

void main() {
  const createViewModel = _TestSendViewModel.new;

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
      expect(viewModel.isOwnAddress(address), true);
    });
  });

  group('onAmountTextChanged', () {
    test('replaces the whole canonical value and preserves satoshi precision', () {
      final viewModel = createViewModel(walletProvider: FakeWalletProvider(), unit: BitcoinUnit.btc);
      for (final amount in ['0.12345678', '0.25', '0.', '0', '', '20999999.99999999']) {
        viewModel.onAmountTextChanged(amount);
        expect(viewModel.recipientList.first.amount, amount);
      }
    });

    test('rejects invalid BTC updates at the view model boundary', () {
      final viewModel = createViewModel(walletProvider: FakeWalletProvider(), unit: BitcoinUnit.btc);
      viewModel.onAmountTextChanged('0.25');
      for (final amount in ['-1', '+1', '1e2', 'NaN', '1,25', '1.2.3', '0.000000001', '21000000.00000001']) {
        viewModel.onAmountTextChanged(amount);
        expect(viewModel.recipientList.first.amount, '0.25');
      }
    });

    test('satoshi updates reject fractions and values over the supply', () {
      final viewModel = createViewModel(walletProvider: FakeWalletProvider());
      viewModel.onAmountTextChanged('2100000000000000');
      expect(viewModel.recipientList.first.amount, '2100000000000000');
      for (final amount in ['1.5', '1,5', '-1', '2100000000000001', '999999999999999999999999']) {
        viewModel.onAmountTextChanged(amount);
        expect(viewModel.recipientList.first.amount, '2100000000000000');
      }
    });

    test('maximum amount mode ignores edits', () {
      final viewModel = createViewModel(walletProvider: FakeWalletProvider());
      viewModel.setMaxMode(true);
      final before = viewModel.recipientList.first.amount;
      viewModel.onAmountTextChanged('123');
      expect(viewModel.recipientList.first.amount, before);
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
      vm.setAmountText(10000, 0);
      expect(vm.showFeeBoard, isFalse);
      vm.setAddressText(address, 0);
      expect(vm.showFeeBoard, isFalse);
      vm.validateAllFieldsOnFocusLost();
      expect(vm.showFeeBoard, isTrue);
      expect(vm.recipientList.single.addressError, AddressError.none);
    });

    test('address then keypad amount waits for focus out', () {
      final vm = createViewModel(walletProvider: FakeWalletProvider());
      vm.setAddressText(address, 0);
      expect(vm.showFeeBoard, isFalse);
      for (final digit in '10000'.split('')) {
        vm.onKeyTap(digit);
      }
      expect(vm.showFeeBoard, isFalse);
      expect(vm.recipientList.single.minimumAmountError, AmountError.none);
      vm.validateAllFieldsOnFocusLost();
      expect(vm.showFeeBoard, isTrue);
    });

    test('invalid address does not reveal fee board', () {
      final vm = createViewModel(walletProvider: FakeWalletProvider());
      vm.setAmountText(10000, 0);
      vm.setAddressText('invalid', 0);
      expect(vm.recipientList.single.addressError, AddressError.none);
      vm.validateAllFieldsOnFocusLost();
      expect(vm.recipientList.single.addressError, AddressError.invalid);
      expect(vm.showFeeBoard, isFalse);
      expect(vm.isReadyToSend, isFalse);
    });
  });

  group('onKeyTap', () {
    // recipientList[0].amount는 항상 canonical 포맷('.' 소수점, 구분자 없음)으로 유지된다.
    String amount(SendViewModel vm) => vm.recipientList[0].amount;

    group('sats 단위', () {
      test('숫자 입력이 이어지고 소수점은 무시된다', () {
        final viewModel = createViewModel(walletProvider: FakeWalletProvider());
        viewModel.onKeyTap('1');
        viewModel.onKeyTap('2');
        viewModel.onKeyTap('3');
        expect(amount(viewModel), '123');
        viewModel.onKeyTap('.');
        expect(amount(viewModel), '123');
      });

      test("첫 입력이 '0'이고 그 후 숫자가 오면 0을 대체한다", () {
        final viewModel = createViewModel(walletProvider: FakeWalletProvider());
        viewModel.onKeyTap('0');
        viewModel.onKeyTap('5');
        expect(amount(viewModel), '5');
      });

      test("'<' 입력 시 마지막 문자를 삭제한다", () {
        final viewModel = createViewModel(walletProvider: FakeWalletProvider());
        viewModel.onKeyTap('1');
        viewModel.onKeyTap('2');
        viewModel.onKeyTap('<');
        expect(amount(viewModel), '1');
      });
    });

    group('btc 단위', () {
      test("빈 상태에서 '.' 입력 시 '0.'이 된다", () {
        final viewModel = createViewModel(walletProvider: FakeWalletProvider(), unit: BitcoinUnit.btc);
        viewModel.onKeyTap('.');
        expect(amount(viewModel), '0.');
      });

      test("',' 입력은 '.'으로 변환된다 (comma-decimal preset의 소수점)", () {
        final viewModel = createViewModel(walletProvider: FakeWalletProvider(), unit: BitcoinUnit.btc);
        viewModel.onKeyTap('1');
        viewModel.onKeyTap(',');
        viewModel.onKeyTap('5');
        expect(amount(viewModel), '1.5');
      });

      test('소수부는 8자리까지만 허용된다', () {
        final viewModel = createViewModel(walletProvider: FakeWalletProvider(), unit: BitcoinUnit.btc);
        for (final c in ['0', '.', '1', '2', '3', '4', '5', '6', '7', '8']) {
          viewModel.onKeyTap(c);
        }
        viewModel.onKeyTap('9');
        expect(amount(viewModel), '0.12345678');
      });

      test('소수점은 하나만 입력할 수 있다', () {
        final viewModel = createViewModel(walletProvider: FakeWalletProvider(), unit: BitcoinUnit.btc);
        for (final c in ['1', '.', '5', '.', '2']) {
          viewModel.onKeyTap(c);
        }
        expect(amount(viewModel), '1.52');
      });
    });
  });
}
