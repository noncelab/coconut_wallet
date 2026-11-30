import 'package:coconut_wallet/services/home/utxo_summary_detail_math.dart';
import 'package:coconut_wallet/services/model/response/recommended_fee.dart';
import 'package:coconut_wallet/utils/fee_rate_mixin.dart';
import 'package:flutter/foundation.dart';

/// 'UTXO 요약' 상세의 추천 수수료. 합치기·수수료 올리기와 같은 [FeeRateMixin] 조회를 재사용한다.
class UtxoSummaryFeeViewModel extends ChangeNotifier with FeeRateMixin {
  final Future<RecommendedFee?> Function()? _loader;

  UtxoSummaryFeeViewModel({Future<RecommendedFee?> Function()? loader}) : _loader = loader;

  @override
  @protected
  Future<RecommendedFee?> loadRecommendedFees() => _loader != null ? _loader() : super.loadRecommendedFees();

  /// 처음 열 때와 '다시 시도'에서 부른다. 이미 받아 둔 값이 있으면 다시 받지 않는다.
  Future<bool> load() => fetchRecommendedFees(currentFeeRateText: '-', onDefaultFeeRateSet: (_) {});

  bool get isLoading => recommendedFeeFetchStatus == RecommendedFeeFetchStatus.fetching;
  bool get hasFailed => recommendedFeeFetchStatus == RecommendedFeeFetchStatus.failed;

  /// 선택한 수준의 추천 수수료율. 아직 못 받았거나 실패했으면 null이라 비용은 '계산 불가'로 둔다.
  double? rateOf(UtxoFeeLevel level) {
    if (recommendedFeeFetchStatus != RecommendedFeeFetchStatus.succeed) return null;
    return UtxoSummaryDetailMath.feeRateOf(level, [for (final info in feeInfos) info.satsPerVb]);
  }
}
