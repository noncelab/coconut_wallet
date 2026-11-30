import 'package:coconut_wallet/providers/view_model/home/utxo_summary_fee_view_model.dart';
import 'package:coconut_wallet/services/home/utxo_summary_detail_math.dart';
import 'package:coconut_wallet/services/model/response/recommended_fee.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a failed lookup gives no rate (cost is unavailable) and a retry recovers', () async {
    var calls = 0;
    final viewModel = UtxoSummaryFeeViewModel(
      loader: () async {
        calls++;
        return calls == 1 ? null : RecommendedFee(30, 20, 10, 5, 1);
      },
    );
    addTearDown(viewModel.dispose);

    expect(viewModel.isLoading, isTrue);
    expect(viewModel.rateOf(UtxoFeeLevel.normal), isNull);

    expect(await viewModel.load(), isFalse);
    expect(viewModel.hasFailed, isTrue);
    expect(viewModel.rateOf(UtxoFeeLevel.normal), isNull);

    expect(await viewModel.load(), isTrue);
    expect(viewModel.hasFailed, isFalse);
    expect(viewModel.rateOf(UtxoFeeLevel.high), 30);
    expect(viewModel.rateOf(UtxoFeeLevel.normal), 20);
    expect(viewModel.rateOf(UtxoFeeLevel.low), 10);
  });
}
