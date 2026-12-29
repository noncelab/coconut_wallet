import 'package:coconut_wallet/localization/strings.g.dart';
import 'dart:ui';

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/view_model/utility/p2p_calculator_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:flutter_test/flutter_test.dart';

class FakePreferenceProvider extends Fake implements PreferenceProvider {
  @override
  final FiatCode selectedFiat;
  @override
  final bool isBtcUnit;

  FakePreferenceProvider({
    this.selectedFiat = FiatCode.KRW,
    this.isBtcUnit = false,
    this.currentUnit = BitcoinUnit.btc,
  });

  @override
  final BitcoinUnit currentUnit;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

class FakeConnectivityProvider extends Fake implements ConnectivityProvider {
  @override
  bool isInternetOn;

  FakeConnectivityProvider({this.isInternetOn = true});

  @override
  bool get isInternetOff => !isInternetOn;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

class FakePriceProvider extends Fake implements PriceProvider {
  final Map<FiatCode, int?> _prices;
  final BitcoinUnit _currentUnit = BitcoinUnit.btc;

  FakePriceProvider({int? defaultPrice}) : _prices = {for (final currency in FiatCode.values) currency: defaultPrice};

  FakePriceProvider.withPrices(this._prices);

  @override
  int? getBitcoinPriceForFiat(FiatCode fiatCode) => _prices[fiatCode];

  @override
  void setCalculatorFiat(Object owner, FiatCode? fiat) {}

  final DateTime _receivedAt = DateTime.now();

  @override
  DateTime? priceReceivedAt(FiatCode fiatCode) => _prices[fiatCode] == null ? null : _receivedAt;

  @override
  bool isPriceStale(FiatCode fiatCode) => _prices[fiatCode] == null;

  @override
  void refreshCoinGeckoNow() {}

  BitcoinUnit get currentUnit => _currentUnit;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

class FakeWalletProvider extends Fake implements WalletProvider {
  FakeWalletProvider();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

void main() {
  const int defaultBtcPriceKrw = 140000000;

  P2PCalculatorViewModel createViewModel({
    FiatCode fiatCode = FiatCode.KRW,
    bool isBtcUnit = false,
    int? btcPrice = defaultBtcPriceKrw,
    bool isNetworkOn = true,
  }) {
    final prefProvider = FakePreferenceProvider(selectedFiat: fiatCode, isBtcUnit: isBtcUnit);
    final connectivityProvider = FakeConnectivityProvider(isInternetOn: isNetworkOn);
    final priceProvider = FakePriceProvider(defaultPrice: btcPrice);
    final walletProvider = FakeWalletProvider();

    return P2PCalculatorViewModel(prefProvider, connectivityProvider, priceProvider, walletProvider);
  }

  group('transaction bill price source', () {
    test('names the exchange or CoinGecko that the reference price comes from', () {
      expect(createViewModel(fiatCode: FiatCode.KRW).priceSourceName, t.utility.p2p_calculator.source_upbit);
      expect(createViewModel(fiatCode: FiatCode.USD).priceSourceName, t.utility.p2p_calculator.source_binance);
      expect(createViewModel(fiatCode: FiatCode.EUR).priceSourceName, t.utility.p2p_calculator.source_binance);
      expect(createViewModel(fiatCode: FiatCode.JPY).priceSourceName, t.utility.p2p_calculator.source_bitflyer);
      expect(createViewModel(fiatCode: FiatCode.CHF).priceSourceName, t.utility.p2p_calculator.source_coingecko);
    });

    test('the copied bill lists creation time, reference price with its source and time, then premium', () {
      final bill = createViewModel().generateTransactionBill(
        '100,000,000',
        '업비트 · 26-10-29 15:58:09',
        '10,000',
        '10,000',
        '26-10-29 16:00:00',
        '1%',
        '100',
        '100',
      );
      final createdAt = bill.indexOf('26-10-29 16:00:00');
      final price = bill.indexOf('100,000,000 / BTC (업비트 · 26-10-29 15:58:09)');
      final premium = bill.indexOf('1% /');
      expect(createdAt, isNonNegative);
      expect(price, greaterThan(createdAt));
      expect(premium, greaterThan(price));
    });
  });

  test('BTC 입력 시 계산서 프리미엄은 할증 전 시세를 기준으로 계산한다', () {
    final model = createViewModel(btcPrice: 61314000)
      ..setInputAssetType(InputAssetType.btc)
      ..setPremiumRate(5);
    const input = 100 * 100000000;
    expect(model.calculate(input), 6437970000);
    expect(model.calculateBillPremium(input), (306570000.0, 500000000));
    model.setResultAmount(6437970000);
    expect(model.calculateBillPremium(model.inputAmount!), (306570000.0, 500000000));
  });

  test('USD 입력 시 센트를 달러로 환산해 프리미엄을 계산한다', () {
    final model = createViewModel(fiatCode: FiatCode.USD, btcPrice: 50000)..setPremiumRate(5);
    expect(model.calculateBillPremium(12500), (6.25, 12500));
  });

  group('editing the result preserves the selected premium equation', () {
    test('fiat input inverse divides by the discount instead of adding a premium', () {
      final model = createViewModel(btcPrice: 100000000);
      model.setPremiumRate(5);
      model.setInputAmount(100000);
      expect(model.inputAssetType, InputAssetType.fiat);
      expect(model.inputAmount, 100000);
      expect(model.calculate(100000), 95000);
      model.setResultAmount(95000);
      expect(model.inputAmount, 100000);
      expect(model.resultAmount, 95000);
      model.setPremiumRate(0);
      expect(model.inputAmount, 95000);
      expect(model.resultAmount, 95000);
      model.setInputAmount(200000);
      expect(model.resultAmount, 200000);
    });

    test('BTC input inverse divides by the premium and preserves fiat cents', () {
      final model = createViewModel(fiatCode: FiatCode.USD, btcPrice: 50000);
      model.setInputAssetType(InputAssetType.btc);
      model.setPremiumRate(5);
      model.setInputAmount(100000);
      expect(model.inputAssetType, InputAssetType.btc);
      expect(model.inputAmount, 100000);
      expect(model.calculate(100000), 5250);
      model.setResultAmount(5250);
      expect(model.inputAmount, 100000);
      expect(model.resultAmount, 5250);
      model.setResultAmount(null);
      expect(model.inputAmount, isNull);
      expect(model.resultAmount, isNull);
    });

    test('unavailable price and full discount produce zero without division faults', () {
      final unavailable = createViewModel(btcPrice: 0);
      expect(unavailable.calculate(100), 0);
      expect(unavailable.calculateInputFromResult(100), isNull);
      final model = createViewModel();
      model.setPremiumRate(100);
      expect(model.calculate(100), 0);
      expect(model.calculateInputFromResult(100), isNull);
      model.setPremiumRate(double.nan);
      expect(model.calculateInputFromResult(100), isNull);
    });

    test('inverse result retains minor units for all supported currencies without accumulating roundoff', () {
      for (final currency in FiatCode.values) {
        final model = createViewModel(fiatCode: currency, btcPrice: 50000);
        model.setPremiumRate(5);
        model.setResultAmount(190000);
        expect(model.inputAmount, 100 * currency.minorUnitsPerWhole);
        for (var i = 0; i < 10; i++) {
          model.setPremiumRate(0);
          model.setPremiumRate(5);
        }
        expect(model.resultAmount, 190000);
        expect(model.inputAmount, 100 * currency.minorUnitsPerWhole);
        model.setInputAssetType(InputAssetType.btc);
        model.setResultAmount(105 * currency.minorUnitsPerWhole);
        expect(model.inputAmount, 200000);
      }
    });
  });

  group('calculateSatsFromFiat - Fiat → Sats 변환', () {
    test('[Fiat -> Sats] 기본 변환: 1,000,000원을 수수료 1%로 Sats 변환', () {
      final viewModel = createViewModel();
      // (1,000,000 × 0.99) / 140,000,000 × 100,000,000 = 707,142.857... → 707,143
      expect(viewModel.calculateSatsFromFiat(1000000), 707143);
    });

    test('[Fiat -> Sats] 수수료 0%: 수수료 없이 변환', () {
      final viewModel = createViewModel();
      viewModel.setPremiumRate(0.0);
      // 1,000,000 / 140,000,000 × 100,000,000 = 714,285.714... → 714,286
      expect(viewModel.calculateSatsFromFiat(1000000), 714286);
    });

    test('[Fiat -> Sats] 수수료 5%: 높은 수수료로 변환', () {
      final viewModel = createViewModel();
      viewModel.setPremiumRate(5.0);
      // (1,000,000 × 0.95) / 140,000,000 × 100,000,000 = 678,571.428... → 678,571
      expect(viewModel.calculateSatsFromFiat(1000000), 678571);
    });

    test('[Fiat -> Sats] 수수료 10%: 매우 높은 수수료로 변환', () {
      final viewModel = createViewModel();
      viewModel.setPremiumRate(10.0);
      // (1,000,000 × 0.90) / 140,000,000 × 100,000,000 = 642,857.142... → 642,857
      expect(viewModel.calculateSatsFromFiat(1000000), 642857);
    });

    test('[Fiat -> Sats] 소액 입력: 1,000원 변환', () {
      final viewModel = createViewModel();
      // (1,000 × 0.99) / 140,000,000 × 100,000,000 = 707.142... → 707
      expect(viewModel.calculateSatsFromFiat(1000), 707);
    });

    test('[Fiat -> Sats] 고액 입력: 1억원 변환', () {
      final viewModel = createViewModel();
      // (100,000,000 × 0.99) / 140,000,000 × 100,000,000 = 70,714,285.714... → 70,714,286
      expect(viewModel.calculateSatsFromFiat(100000000), 70714286);
    });

    test('[Fiat -> Sats] 0원 입력 시 0 sats 반환', () {
      final viewModel = createViewModel();
      expect(viewModel.calculateSatsFromFiat(0), 0);
    });

    test('[Fiat -> Sats] 최소 금액: 1원 입력 시 0보다 큰 결과 반환', () {
      final viewModel = createViewModel();
      // (1 × 0.99) / 140,000,000 × 100,000,000 = 0.7071... → 1
      expect(viewModel.calculateSatsFromFiat(1), 1);
    });

    test('[Fiat -> Sats] 오프라인 시 가격 조회 불가로 0 sats 반환', () {
      final viewModel = createViewModel(isNetworkOn: false);
      // _getBtcPrice()는 오프라인일 때 폴백 가격 없이 0을 반환하므로 변환 결과도 0
      expect(viewModel.calculateSatsFromFiat(1000000), 0);
    });

    test('[Fiat -> Sats] 수수료율 변경 후 동일 금액 재계산 시 결과 변경 확인', () {
      final viewModel = createViewModel();

      final satsWithFee1 = viewModel.calculateSatsFromFiat(1000000);
      expect(satsWithFee1, 707143);

      viewModel.setPremiumRate(3.0);
      final satsWithFee3 = viewModel.calculateSatsFromFiat(1000000);
      // (1,000,000 × 0.97) / 140,000,000 × 100,000,000 = 692,857.142... → 692,857
      expect(satsWithFee3, 692857);

      expect(satsWithFee1, greaterThan(satsWithFee3));
    });

    test('[Fiat -> Sats] 수수료가 높을수록 받는 Sats가 줄어드는지 확인', () {
      final viewModel = createViewModel();
      const fiatAmount = 1000000;

      viewModel.setPremiumRate(0.0);
      final satsNoFee = viewModel.calculateSatsFromFiat(fiatAmount);

      viewModel.setPremiumRate(1.0);
      final satsFee1 = viewModel.calculateSatsFromFiat(fiatAmount);

      viewModel.setPremiumRate(5.0);
      final satsFee5 = viewModel.calculateSatsFromFiat(fiatAmount);

      viewModel.setPremiumRate(10.0);
      final satsFee10 = viewModel.calculateSatsFromFiat(fiatAmount);

      expect(satsNoFee, greaterThan(satsFee1));
      expect(satsFee1, greaterThan(satsFee5));
      expect(satsFee5, greaterThan(satsFee10));
    });

    test('[Fiat -> Sats] 소수점 수수료율(0.5%) 적용', () {
      final viewModel = createViewModel();
      viewModel.setPremiumRate(0.5);
      // discountMultiplier = 0.995
      // (1,000,000 × 0.995) / 140,000,000 × 100,000,000 = 710,714.285... → 710,714
      expect(viewModel.calculateSatsFromFiat(1000000), 710714);
    });
  });

  group('calculateFiatFromSats - Sats → Fiat 변환', () {
    test('[Sats -> Fiat] 기본 변환: 1,000,000Sats를 수수료 1%로 Fiat 변환', () {
      final viewModel = createViewModel();
      // (1,000,000 /100,000,000) * 140,000,000 × 1.01 = 1,414,000
      expect(viewModel.calculateFiatFromSats(1000000), 1414000);
    });

    test('[Sats -> Fiat] 수수료 0%: 수수료 없이 변환', () {
      final viewModel = createViewModel();
      viewModel.setPremiumRate(0);
      // (1,000,000 / 100,000,000) * 140,000,000 = 1,400,000
      expect(viewModel.calculateFiatFromSats(1000000), 1400000);
    });

    test('[Sats -> Fiat] 수수료 5%: 높은 수수료로 변환', () {
      final viewModel = createViewModel();
      viewModel.setPremiumRate(5);
      // (1,000,000 / 100,000,000) * 140,000,000 * 1.05 = 1,470,000
      expect(viewModel.calculateFiatFromSats(1000000), 1470000);
    });

    test('[Sats -> Fiat] 수수료 10%: 매우 높은 수수료로 변환', () {
      final viewModel = createViewModel();
      viewModel.setPremiumRate(10);
      // (1,000,000 / 100,000,000) * 140,000,000 * 1.1 = 1,540,000
      expect(viewModel.calculateFiatFromSats(1000000), 1540000);
    });

    test('[Sats -> Fiat] 소액 입력: 1,000 sats 변환', () {
      final viewModel = createViewModel();
      // (1,000 / 100,000,000) * 140,000,000 * 1.01= 1,414
      expect(viewModel.calculateFiatFromSats(1000), 1414);
    });

    test('[Sats -> Fiat] 고액 입력: 1억 Sats 변환', () {
      final viewModel = createViewModel();
      // (100,000,000 / 100,000,000) * 140,000,000 * 1.01 = 141,400,000
      expect(viewModel.calculateFiatFromSats(100000000), 141400000);
    });

    test('[Sats -> Fiat] 0 Sats 입력 시 0원 반환', () {
      final viewModel = createViewModel();
      expect(viewModel.calculateFiatFromSats(0), 0);
    });

    test('[Sats -> Fiat] 최소 금액: 1 Sats 입력 시 결과 반환', () {
      final viewModel = createViewModel();
      // (1 / 100,000,000) × 140,000,000 × 1.01 = 1.414 → round → 1
      expect(viewModel.calculateFiatFromSats(1), 1);
    });

    test('[Sats -> Fiat] 오프라인 시 가격 조회 불가로 0원 반환', () {
      final viewModel = createViewModel(isNetworkOn: false);
      // _getBtcPrice()는 오프라인일 때 폴백 가격 없이 0을 반환하므로 변환 결과도 0
      expect(viewModel.calculateFiatFromSats(1000000), 0);
    });

    test('[Sats -> Fiat] 수수료율 변경 후 동일 금액 재계산 시 결과 변경 확인', () {
      final viewModel = createViewModel();

      final fiatWithFee1 = viewModel.calculateFiatFromSats(1000000);
      expect(fiatWithFee1, 1414000);

      viewModel.setPremiumRate(3.0);
      final fiatWithFee3 = viewModel.calculateFiatFromSats(1000000);
      // (1,000,000 / 100,000,000) * 140,000,000 * 1.03 = 1,442,000
      expect(fiatWithFee3, 1442000);

      expect(fiatWithFee3, greaterThan(fiatWithFee1));
    });

    test('[Sats -> Fiat] 수수료가 높을수록 받는 Fiat가 줄어드는지 확인', () {
      final viewModel = createViewModel();
      const satsAmount = 1000000;

      viewModel.setPremiumRate(0.0);
      final fiatNoFee = viewModel.calculateFiatFromSats(satsAmount);

      viewModel.setPremiumRate(1.0);
      final fiatFee1 = viewModel.calculateFiatFromSats(satsAmount);

      viewModel.setPremiumRate(5.0);
      final fiatFee5 = viewModel.calculateFiatFromSats(satsAmount);

      viewModel.setPremiumRate(10.0);
      final fiatFee10 = viewModel.calculateFiatFromSats(satsAmount);

      expect(fiatFee10, greaterThan(fiatFee5));
      expect(fiatFee5, greaterThan(fiatFee1));
      expect(fiatFee1, greaterThan(fiatNoFee));
    });
  });

  group('수수료 계산 정확성', () {
    group('Fiat 입력 모드: 수수료 금액 검증', () {
      test('수수료 금액(원화) = 입력금액 × 수수료율', () {
        const fiatAmount = 1000000;
        const feeRate = 1.0;

        final expectedFeeInFiat = (fiatAmount * feeRate / 100).round();
        expect(expectedFeeInFiat, 10000);
      });

      test('수수료 1%: 수수료로 차감된 Sats 차이 검증', () {
        final viewModel = createViewModel();
        const fiatAmount = 1000000;

        viewModel.setPremiumRate(0.0);
        final satsNoFee = viewModel.calculateSatsFromFiat(fiatAmount);

        viewModel.setPremiumRate(1.0);
        final satsWithFee = viewModel.calculateSatsFromFiat(fiatAmount);

        final feeSats = satsNoFee - satsWithFee;
        // 수수료 10,000원의 Sats 환산: 10,000 / 140,000,000 × 100,000,000 = 7,142.857... → 7,143
        expect(feeSats, 7143);
      });

      test('수수료 5%: 수수료로 차감된 Sats 차이 검증', () {
        final viewModel = createViewModel();
        const fiatAmount = 1000000;

        viewModel.setPremiumRate(0.0);
        final satsNoFee = viewModel.calculateSatsFromFiat(fiatAmount);

        viewModel.setPremiumRate(5.0);
        final satsWithFee = viewModel.calculateSatsFromFiat(fiatAmount);

        final feeSats = satsNoFee - satsWithFee;
        // 수수료 50,000원의 Sats 환산: 50,000 / 140,000,000 × 100,000,000 = 35,714.285... → 35,715
        expect(feeSats, 35715);
      });

      test('수수료 0.5%: 소수점 수수료의 Sats 차이 검증', () {
        final viewModel = createViewModel();
        const fiatAmount = 1000000;

        viewModel.setPremiumRate(0.0);
        final satsNoFee = viewModel.calculateSatsFromFiat(fiatAmount);

        viewModel.setPremiumRate(0.5);
        final satsWithFee = viewModel.calculateSatsFromFiat(fiatAmount);

        final feeSats = satsNoFee - satsWithFee;
        // 수수료 5,000원의 Sats 환산: 5,000 / 140,000,000 × 100,000,000 = 3,571.428... → 3,572
        expect(feeSats, 3572);
      });
    });

    group('BTC 입력 모드: 수수료 금액 검증', () {
      test('수수료 1%: 프리미엄으로 추가된 Fiat 차이 검증', () {
        final viewModel = createViewModel();
        const satsAmount = 1000000;

        viewModel.setPremiumRate(0.0);
        final fiatNoFee = viewModel.calculateFiatFromSats(satsAmount);

        viewModel.setPremiumRate(1.0);
        final fiatWithFee = viewModel.calculateFiatFromSats(satsAmount);

        final feeInFiat = fiatWithFee - fiatNoFee;
        // 기본 Fiat = 1,400,000원, 수수료 = 1,400,000 × 1% = 14,000원
        expect(fiatNoFee, 1400000);
        expect(feeInFiat, 14000);
      });

      test('수수료 5%: 프리미엄으로 추가된 Fiat 차이 검증', () {
        final viewModel = createViewModel();
        const satsAmount = 1000000;

        viewModel.setPremiumRate(0.0);
        final fiatNoFee = viewModel.calculateFiatFromSats(satsAmount);

        viewModel.setPremiumRate(5.0);
        final fiatWithFee = viewModel.calculateFiatFromSats(satsAmount);

        final feeInFiat = fiatWithFee - fiatNoFee;
        // 수수료 = 1,400,000 × 5% = 70,000원
        expect(feeInFiat, 70000);
      });

      test('수수료 0.5%: 소수점 수수료의 Fiat 차이 검증', () {
        final viewModel = createViewModel();
        const satsAmount = 1000000;

        viewModel.setPremiumRate(0.0);
        final fiatNoFee = viewModel.calculateFiatFromSats(satsAmount);

        viewModel.setPremiumRate(0.5);
        final fiatWithFee = viewModel.calculateFiatFromSats(satsAmount);

        final feeInFiat = fiatWithFee - fiatNoFee;
        // 수수료 = 1,400,000 × 0.5% = 7,000원
        expect(feeInFiat, 7000);
      });

      test('수수료의 Sats 환산 검증', () {
        final viewModel = createViewModel();
        const satsAmount = 1000000;

        viewModel.setPremiumRate(0.0);
        final fiatNoFee = viewModel.calculateFiatFromSats(satsAmount);

        viewModel.setPremiumRate(1.0);
        final fiatWithFee = viewModel.calculateFiatFromSats(satsAmount);

        final feeInFiat = fiatWithFee - fiatNoFee;
        // feeInFiat(14,000)을 다시 Sats로 환산
        viewModel.setPremiumRate(0.0);
        final feeSats = viewModel.calculateSatsFromFiat(feeInFiat);
        // 14,000 / 140,000,000 × 100,000,000 = 10,000
        expect(feeSats, 10000);
      });
    });

    group('수수료 방향성 검증', () {
      test('Fiat→BTC는 차감(discount), BTC→Fiat는 추가(premium)', () {
        final viewModel = createViewModel();

        viewModel.setPremiumRate(0.0);
        final satsNoFee = viewModel.calculateSatsFromFiat(1000000);
        final fiatNoFee = viewModel.calculateFiatFromSats(1000000);

        viewModel.setPremiumRate(5.0);
        final satsWithFee = viewModel.calculateSatsFromFiat(1000000);
        final fiatWithFee = viewModel.calculateFiatFromSats(1000000);

        // Fiat→BTC: 수수료가 있으면 받는 Sats가 줄어듦 (차감)
        expect(satsWithFee, lessThan(satsNoFee));
        // BTC→Fiat: 수수료가 있으면 지불할 Fiat이 늘어남 (추가)
        expect(fiatWithFee, greaterThan(fiatNoFee));
      });

      test('동일 금액 왕복 변환 시 수수료만큼 손실 발생', () {
        final viewModel = createViewModel();
        viewModel.setPremiumRate(1.0);

        // 1,000,000원 → Sats 변환
        final sats = viewModel.calculateSatsFromFiat(1000000);
        // 변환된 Sats → 원화 재변환
        final fiatBack = viewModel.calculateFiatFromSats(sats);

        // 왕복 시 양쪽 수수료로 인해 원금보다 적어야 함
        expect(fiatBack, lessThan(1000000));
      });

      test('수수료율이 같아도 방향에 따라 수수료 금액(원화)이 다름', () {
        final viewModel = createViewModel();
        const feeRate = 5.0;
        viewModel.setPremiumRate(feeRate);

        // Fiat→Sats: 수수료 = 입력 fiat × rate = 1,000,000 × 5% = 50,000원
        viewModel.setPremiumRate(0.0);
        final satsNoFee = viewModel.calculateSatsFromFiat(1000000);
        viewModel.setPremiumRate(feeRate);
        final satsWithFee = viewModel.calculateSatsFromFiat(1000000);
        final fiatToSatsFeeSats = satsNoFee - satsWithFee;

        // Sats→Fiat: 수수료 = 기본 fiat × rate = 1,400,000 × 5% = 70,000원
        viewModel.setPremiumRate(0.0);
        final fiatNoFee = viewModel.calculateFiatFromSats(1000000);
        viewModel.setPremiumRate(feeRate);
        final fiatWithFee = viewModel.calculateFiatFromSats(1000000);
        final satsToFiatFeeFiat = fiatWithFee - fiatNoFee;

        // 입력 금액이 달라서 수수료 금액도 다름
        // Fiat→Sats 수수료: 50,000원 → 35,715 sats
        // Sats→Fiat 수수료: 70,000원
        expect(fiatToSatsFeeSats, 35715);
        expect(satsToFiatFeeFiat, 70000);
      });
    });

    group('다양한 입력 금액에서 수수료 비례 검증', () {
      test('입력 금액이 2배이면 수수료 Sats도 2배', () {
        final viewModel = createViewModel();
        viewModel.setPremiumRate(0.0);
        final satsNoFee1M = viewModel.calculateSatsFromFiat(1000000);
        final satsNoFee2M = viewModel.calculateSatsFromFiat(2000000);

        viewModel.setPremiumRate(1.0);
        final satsWithFee1M = viewModel.calculateSatsFromFiat(1000000);
        final satsWithFee2M = viewModel.calculateSatsFromFiat(2000000);

        final feeSats1M = satsNoFee1M - satsWithFee1M;
        final feeSats2M = satsNoFee2M - satsWithFee2M;

        // 반올림 오차 허용 범위 내에서 2배 관계 검증
        expect((feeSats2M - feeSats1M * 2).abs(), lessThanOrEqualTo(1));
      });

      test('입력 금액이 10배이면 수수료 Fiat도 10배', () {
        final viewModel = createViewModel();

        viewModel.setPremiumRate(0.0);
        final fiatNoFee100K = viewModel.calculateFiatFromSats(100000);
        final fiatNoFee1M = viewModel.calculateFiatFromSats(1000000);

        viewModel.setPremiumRate(1.0);
        final fiatWithFee100K = viewModel.calculateFiatFromSats(100000);
        final fiatWithFee1M = viewModel.calculateFiatFromSats(1000000);

        final feeFiat100K = fiatWithFee100K - fiatNoFee100K;
        final feeFiat1M = fiatWithFee1M - fiatNoFee1M;

        // 10배 입력 → 10배 수수료
        expect(feeFiat1M, feeFiat100K * 10);
      });
    });

    group('다양한 엣지케이스 테스트', () {
      test('수수료 99.9%: 거의 전부 수수료, 극소량 Sats만 반환', () {
        final viewModel = createViewModel();
        viewModel.setPremiumRate(99.9);
        // (100 × 0.001) / 140,000,000 × 100,000,000 = 0.07142857... → 0
        expect(viewModel.calculateSatsFromFiat(100), 0);
        // (1,000 × 0.001) / 140,000,000 × 100,000,000 = 0.7142857... → 1
        expect(viewModel.calculateSatsFromFiat(1000), 1);
        // (10,000 × 0.001) / 140,000,000 × 100,000,000 = 7.142857... → 7
        expect(viewModel.calculateSatsFromFiat(10000), 7);
      });

      test('수수료 0.01%: 매우 작은 수수료', () {
        final viewModel = createViewModel();
        viewModel.setPremiumRate(0.01);
        // (100 × 0.9999) / 140,000,000 × 100,000,000 = 71.42142857... → 71
        expect(viewModel.calculateSatsFromFiat(100), 71);
        // (1,000 × 0.9999) / 140,000,000 × 100,000,000 = 714.2142857... → 714
        expect(viewModel.calculateSatsFromFiat(1000), 714);
        // (10,000 × 0.9999) / 140,000,000 × 100,000,000 = 7142.142857... → 7,142
        expect(viewModel.calculateSatsFromFiat(10000), 7142);
      });
    });
  });

  group('통화별 소수 자리수(decimalDigits) 처리', () {
    test('KRW(decimalDigits=0)는 minorUnitsPerWhole=1', () {
      expect(FiatCode.KRW.minorUnitsPerWhole, 1);
      expect(FiatCode.JPY.minorUnitsPerWhole, 1);
    });

    test('USD/EUR(decimalDigits=2)는 minorUnitsPerWhole=100', () {
      expect(FiatCode.USD.minorUnitsPerWhole, 100);
      expect(FiatCode.EUR.minorUnitsPerWhole, 100);
    });

    test('[USD] \$50.25 입력(센트 단위 5025)이 소수점 없이 처리되던 KRW와 달리 센트 단위까지 반영되어 Sats로 변환된다', () {
      // btcPrice는 1 BTC당 whole unit(달러) 기준: $50,000/BTC
      final viewModel = createViewModel(fiatCode: FiatCode.USD, btcPrice: 50000);
      viewModel.setPremiumRate(0.0);

      // $50.25 = 5025 cents
      final satsFromCents = viewModel.calculateSatsFromFiat(5025);
      // $50.00 = 5000 cents
      final satsFromWholeDollars = viewModel.calculateSatsFromFiat(5000);

      // 25센트 차이가 결과 sats에도 반영되어야 한다 (반올림 오차 허용)
      expect(satsFromCents, greaterThan(satsFromWholeDollars));
    });

    test('[USD] Sats → Fiat 변환 결과가 센트 단위(minor unit) 정수로 반환된다', () {
      final viewModel = createViewModel(fiatCode: FiatCode.USD, btcPrice: 50000);
      viewModel.setPremiumRate(0.0);

      // 100,000 sats = 0.001 BTC → $50.00 = 5000 cents
      expect(viewModel.calculateFiatFromSats(100000), 5000);
    });

    test('[USD] formatFiatResult가 센트 단위 정수를 "50.25" 형태로 포맷한다', () {
      final viewModel = createViewModel(fiatCode: FiatCode.USD, btcPrice: 50000);
      expect(viewModel.formatFiatResult(5025), '50.25');
      expect(viewModel.formatFiatResult(5000), '50.00');
    });

    test('[KRW] formatFiatResult는 기존과 동일하게 소수점 없이 포맷한다', () {
      final viewModel = createViewModel();
      expect(viewModel.formatFiatResult(50000), '50,000');
    });
  });

  group('BTC 가격 극단값 테스트', () {
    group('가격 = 1 (극단적 저가, 1원/BTC)', () {
      test('[Fiat→Sats] 1원 입력 시 거의 1 BTC에 해당하는 Sats 반환(수수료율: 1%)', () {
        final viewModel = createViewModel(btcPrice: 1);
        viewModel.setPremiumRate(1.0);
        // (1 × 0.99) / 1 × 100,000,000 = 99,000,000 sats (≈ 0.99 BTC)
        expect(viewModel.calculateSatsFromFiat(1), 99000000);
      });

      test('[Fiat→Sats] 100만원 입력 시 천문학적 Sats 반환(수수료율: 1%)', () {
        final viewModel = createViewModel(btcPrice: 1);
        viewModel.setPremiumRate(1.0);
        // (1,000,000 × 0.99) / 1 × 100,000,000 = 99,000,000,000,000,000
        final sats = viewModel.calculateSatsFromFiat(1000000);
        expect(sats, 99000000000000);
      });

      test('[Sats→Fiat] 1,000,000 sats 입력 시 0원 반환 (소수점 이하 반올림)(수수료율: 1%)', () {
        final viewModel = createViewModel(btcPrice: 1);
        viewModel.setPremiumRate(1.0);
        // (1,000,000 / 100,000,000) × 1 × 1.01 = 0.0101 → round → 0
        expect(viewModel.calculateFiatFromSats(1000000), 0);
      });

      test('[Sats→Fiat] 1 BTC(100,000,000 sats) 입력 시 1원 반환(수수료율: 1%)', () {
        final viewModel = createViewModel(btcPrice: 1);
        viewModel.setPremiumRate(1.0);
        // (100,000,000 / 100,000,000) × 1 × 1.01 = 1.01 → round → 1
        expect(viewModel.calculateFiatFromSats(100000000), 1);
      });

      test('[Sats→Fiat] Fiat 결과가 0이 아니려면 최소 약 0.5 BTC 필요(수수료율: 0%)', () {
        final viewModel = createViewModel(btcPrice: 1);
        viewModel.setPremiumRate(0.0);
        // (49,999,999 / 1e8) × 1 = 0.49999999 → round → 0
        expect(viewModel.calculateFiatFromSats(49999999), 0);
        // (50,000,000 / 1e8) × 1 = 0.5 → round → 1
        expect(viewModel.calculateFiatFromSats(50000000), 1);
      });

      test('[Fiat→Sats] 수수료 0%에서 정확히 입력금액 × 1억 sats(수수료율: 0%)', () {
        final viewModel = createViewModel(btcPrice: 1);
        viewModel.setPremiumRate(0.0);
        // 1 / 1 × 100,000,000 = 100,000,000 (정확히 1 BTC)
        expect(viewModel.calculateSatsFromFiat(1), 100000000);
      });
    });
  });
}
