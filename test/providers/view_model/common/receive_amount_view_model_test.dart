import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/providers/view_model/common/receive_amount_view_model.dart';
import 'package:coconut_wallet/screens/common/bip21_amount_bottom_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps an edited amount with its fiat input and notifies once', () {
    final vm = ReceiveAmountViewModel();
    var notified = 0;
    vm.addListener(() => notified++);

    vm.apply(
      const Bip21AmountBottomSheetResult(
        didEdit: true,
        amountInSats: 103448,
        fiatInput: (fiat: FiatCode.KRW, text: '150,000'),
      ),
    );
    expect((vm.sats, vm.fiatInput, notified), (103448, (fiat: FiatCode.KRW, text: '150,000'), 1));

    vm.apply(const Bip21AmountBottomSheetResult(didEdit: true, amountInSats: 100000));
    expect((vm.sats, vm.fiatInput, notified), (100000, null, 2));

    vm.apply(const Bip21AmountBottomSheetResult(didEdit: true, amountInSats: null));
    expect((vm.sats, vm.fiatInput, notified), (null, null, 3));
  });

  test('a closed or unchanged sheet keeps the amount and does not notify', () {
    final vm = ReceiveAmountViewModel();
    vm.apply(
      const Bip21AmountBottomSheetResult(
        didEdit: true,
        amountInSats: 103448,
        fiatInput: (fiat: FiatCode.KRW, text: '150,000'),
      ),
    );
    var notified = 0;
    vm.addListener(() => notified++);

    vm.apply(null);
    vm.apply(const Bip21AmountBottomSheetResult(didEdit: false, amountInSats: 5));
    expect((vm.sats, vm.fiatInput, notified), (103448, (fiat: FiatCode.KRW, text: '150,000'), 0));
  });
}
