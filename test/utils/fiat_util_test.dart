import 'package:coconut_wallet/utils/fiat_util.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FiatUtil.calculateFiatAmount', () {
    test('곱이 정수로 딱 떨어지면 1 작게 자르지 않는다', () {
      // double 곱셈으로는 3,833,899.99…, 1,836,279.99…, 12,214.99…, 6.99…가 된다
      expect(FiatUtil.calculateFiatAmount(70000000, 5477000), 3833900);
      expect(FiatUtil.calculateFiatAmount(29000000, 6332000), 1836280);
      expect(FiatUtil.calculateFiatAmount(12215, 100000000), 12215);
      expect(FiatUtil.calculateFiatAmount(14000, 50000), 7);
      expect(FiatUtil.calculateFiatAmount(70000000, 5477000.0), 3833900);
    });

    test('정수 단위 아래는 지금처럼 0 쪽으로 자른다', () {
      expect(FiatUtil.calculateFiatAmount(19999, 50000), 9);
      expect(FiatUtil.calculateFiatAmount(-19999, 50000), -9);
      expect(FiatUtil.calculateFiatAmount(200000000, 50000.75), 100001);
      expect(FiatUtil.calculateFiatAmount(0, 50000), 0);
      expect(FiatUtil.calculateFiatAmount(1, 50000), 0);
    });

    test('큰 값과 지수 표기 시세도 계산한다', () {
      expect(FiatUtil.calculateFiatAmount(2100000000000000, 150000000), 3150000000000000);
      expect(FiatUtil.calculateFiatAmount(100000000, 1e21 / 1e9), 1000000000000);
      expect(FiatUtil.calculateFiatAmount(100000000, 1.5e-7), 0);
    });
  });
}
