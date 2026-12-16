import 'package:coconut_wallet/screens/common/bip21_amount_bottom_sheet.dart';
import 'package:flutter/foundation.dart';

/// 받기 QR에 정한 받을 금액. 법정 화폐로 입력했으면 그 입력값도 들고 있어서, 금액 시트를 다시 열면 같은 단위로 연다.
class ReceiveAmountViewModel extends ChangeNotifier {
  int? _sats;
  Bip21FiatInput? _fiatInput;

  int? get sats => _sats;
  Bip21FiatInput? get fiatInput => _fiatInput;

  /// 금액 시트 결과를 반영한다. 시트를 닫았거나 금액을 고치지 않았으면 그대로 둔다.
  void apply(Bip21AmountBottomSheetResult? result) {
    if (result == null || !result.didEdit) return;
    _sats = result.amountInSats;
    _fiatInput = result.fiatInput;
    notifyListeners();
  }
}
