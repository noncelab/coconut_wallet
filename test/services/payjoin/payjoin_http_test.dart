import 'package:coconut_wallet/services/payjoin/payjoin_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a request outlasts the time a directory holds a poll open', () {
    // payjoin-mailroom's default hold.
    const directoryHold = Duration(seconds: 30);
    expect(PayjoinConfig.requestTimeout, greaterThanOrEqualTo(directoryHold * 2));
  });
}
