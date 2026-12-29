import 'dart:convert';

import 'package:coconut_wallet/utils/hex_util.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/scan_data_handler/i_qr_scan_data_handler.dart';
import 'package:convert/convert.dart';

/// A PSBT in one QR as hex, as Coldcard Q shows a small one. The result is
/// the PSBT in base64.
class HexPsbtDataHandler implements IQrScanDataHandler<String> {
  static const String _magic = '70736274ff';
  String? _psbtBase64;

  @override
  bool isCompleted() => _psbtBase64 != null;

  @override
  bool joinData(String data) {
    if (!validateFormat(data)) return false;
    _psbtBase64 = base64Encode(hex.decode(data.trim().toLowerCase()));
    return true;
  }

  @override
  double get progress => _psbtBase64 != null ? 1.0 : 0.0;

  @override
  void reset() {
    _psbtBase64 = null;
  }

  @override
  String? get result => _psbtBase64;

  @override
  bool validateFormat(String data) {
    final value = data.trim().toLowerCase();
    return value.startsWith(_magic) && isHexString(value);
  }
}
