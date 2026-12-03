import 'dart:typed_data';

import 'package:coconut_wallet/services/payjoin/payjoin_receiver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payjoin/payjoin.dart' as pj;

void main() {
  PayjoinCandidateInput coin(List<int> scriptPubKey) => PayjoinCandidateInput(
    txid: List.filled(32, '11').join(),
    vout: 0,
    amountSats: 30000,
    scriptPubKey: Uint8List.fromList(scriptPubKey),
  );

  test('a P2WPKH coin becomes an input payjoin can weigh', () {
    expect(() => payjoinInputPair(coin([0x00, 0x14, ...List.filled(20, 0x22)])), returnsNormally);
  });

  test('a coin of another script type is refused', () {
    expect(() => payjoinInputPair(coin([0x51, 0x20, ...List.filled(32, 0x22)])), throwsA(isA<pj.InputPairException>()));
  });
}
