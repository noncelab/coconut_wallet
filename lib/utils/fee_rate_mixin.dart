import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/model/send/fee_info.dart';
import 'package:coconut_wallet/services/fee_service.dart';
import 'package:coconut_wallet/services/model/response/recommended_fee.dart';
import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/utils/numeric_input_formatters.dart';
import 'package:flutter/foundation.dart';

enum RecommendedFeeFetchStatus { fetching, succeed, failed }

mixin FeeRateMixin on ChangeNotifier {
  bool _feeRateDisposed = false;

  @override
  void dispose() {
    _feeRateDisposed = true;
    super.dispose();
  }

  @protected
  Future<RecommendedFee?> loadRecommendedFees() => FeeService().getRecommendedFees();

  RecommendedFeeFetchStatus _recommendedFeeFetchStatus = RecommendedFeeFetchStatus.fetching;
  RecommendedFeeFetchStatus get recommendedFeeFetchStatus => _recommendedFeeFetchStatus;

  List<FeeInfoWithLevel> feeInfos = [
    FeeInfoWithLevel(level: TransactionFeeLevel.fastest),
    FeeInfoWithLevel(level: TransactionFeeLevel.halfhour),
    FeeInfoWithLevel(level: TransactionFeeLevel.hour),
  ];

  double? _minimumFeeRate;
  double? get minimumFeeRate => _minimumFeeRate;

  Future<bool> fetchRecommendedFees({
    required String currentFeeRateText,
    TransactionFeeLevel defaultLevel = TransactionFeeLevel.halfhour,
    required void Function(String) onDefaultFeeRateSet,
  }) async {
    if (_feeRateDisposed) return false;
    if (_recommendedFeeFetchStatus == RecommendedFeeFetchStatus.fetching && feeInfos[0].satsPerVb != null) return true;

    _recommendedFeeFetchStatus = RecommendedFeeFetchStatus.fetching;
    notifyListeners();

    final recommendedFees = await loadRecommendedFees();
    // 화면이 닫힌 뒤 도착한 응답은 컨트롤러와 상태에 반영하지 않습니다.
    if (_feeRateDisposed) return false;

    if (recommendedFees == null) {
      _recommendedFeeFetchStatus = RecommendedFeeFetchStatus.failed;
      notifyListeners();
      return false;
    }

    feeInfos[0].satsPerVb = recommendedFees.fastestFee;
    feeInfos[1].satsPerVb = recommendedFees.halfHourFee;
    feeInfos[2].satsPerVb = recommendedFees.hourFee;
    _minimumFeeRate = recommendedFees.hourFee;

    final defaultRate = feeInfos.firstWhere((info) => info.level == defaultLevel).satsPerVb;
    if (currentFeeRateText.isEmpty && defaultRate != null && defaultRate.isFinite && defaultRate >= 0.1) {
      onDefaultFeeRateSet(defaultRate.toString());
    }

    if (_feeRateDisposed) return false;
    _recommendedFeeFetchStatus = RecommendedFeeFetchStatus.succeed;
    notifyListeners();
    return true;
  }

  // 숫자 입력값인데 0 또는 0.1 미만이어서 보정을 했는지를 반환, '-'일 때는 false
  bool handleFeeRateChanged(String text, void Function(String) updateText) {
    if (text == "-") return false;
    String formattedText = filterNumericInput(text, integerPlaces: 8, decimalPlaces: 2);
    double? parsedFeeRate = double.tryParse(formattedText);

    if ((formattedText != '0' && formattedText != '0.' && formattedText != '0.0') &&
        (parsedFeeRate != null && parsedFeeRate < 0.1)) {
      updateText('0.');
      return true;
    }
    updateText(formattedText);
    return false;
  }

  String removeTrailingDotInFeeRateText(String text) {
    final decSep = NumberFormatConfig.instance.decimalSeparator;
    if (text.endsWith(decSep)) {
      // decSep은 항상 1글자이지만, 길이에 무관하게 정확히 제거하기 위해 decSep.length 사용
      return text.substring(0, text.length - decSep.length);
    }
    return text;
  }
}
