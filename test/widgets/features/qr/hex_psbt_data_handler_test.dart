import 'dart:convert';

import 'package:coconut_wallet/widgets/features/qr/animated_qr/scan_data_handler/hex_psbt_data_handler.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/scan_data_handler/signed_psbt_scan_data_handler.dart';
import 'package:convert/convert.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final psbtBytes = [0x70, 0x73, 0x62, 0x74, 0xff, 0x01, 0x00];
  final upperHex = hex.encode(psbtBytes).toUpperCase();

  test('a PSBT shown as one QR of uppercase hex reads as base64', () {
    final handler = HexPsbtDataHandler();
    expect(handler.joinData(upperHex), isTrue);
    expect(handler.isCompleted(), isTrue);
    expect(handler.result, base64Encode(psbtBytes));
  });

  test('a raw transaction is not taken for a PSBT', () {
    expect(HexPsbtDataHandler().validateFormat('020000000001'), isFalse);
  });

  test('the signed PSBT scanner takes it as its own kind', () {
    final handler = SignedPsbtScanDataHandler();
    expect(handler.joinData(upperHex), isTrue);
    expect(handler.scanDataType, SignedPsbtScanDataType.psbtHex);
    expect(handler.result, base64Encode(psbtBytes));
  });
}
