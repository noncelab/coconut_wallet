import 'package:coconut_wallet/constants/consensus_constants.dart';
import 'package:coconut_wallet/utils/fiat_util.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('calculateFiatAmount rounds half away from zero to whole units', () {
    for (final (sats, price, expected) in [
      (103448, 145000000, 150000), // 149,999.6
      (1052, 150000000, 1578), // double math gave 1,577
      (103448, 100000, 103), // 103.448
      (1550, 100000, 2), // 1.55
      (1, 50000000, 1), // 0.5
      (-1, 50000000, -1),
      (-103448, 145000000, -150000),
      (100000000, 145000000, 145000000),
      (0, 145000000, 0),
      (kMaxSupplySats, 3000000000, 63000000000000000), // sats × price exceeds 64 bits
    ]) {
      expect(FiatUtil.calculateFiatAmount(sats, price), expected, reason: '$sats sats at $price');
    }
  });
}
