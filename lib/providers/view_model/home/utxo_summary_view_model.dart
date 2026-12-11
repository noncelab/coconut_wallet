import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/utxo_summary_fee_view_model.dart';
import 'package:coconut_wallet/services/home/utxo_spend_estimator.dart';
import 'package:coconut_wallet/services/home/utxo_summary_detail_math.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;

/// 한 지갑의 UTXO 묶음과 그 지갑의 입력 비용 추정기
class UtxoWalletGroup {
  final WalletItemBase wallet;
  final UtxoSpendEstimator estimator;
  final List<UtxoInput> utxos;

  const UtxoWalletGroup(this.wallet, this.estimator, this.utxos);
}

/// 한 번 그릴 때 쓰는 계산 결과 묶음
class UtxoSummaryState {
  final List<UtxoWalletGroup> groups;

  /// 모든 지갑의 UTXO
  final List<UtxoInput> all;

  /// 선택한 수준의 추천 수수료율. 못 받았으면 null
  final double? rate;
  final int blockHeight;
  final UtxoCostSummary cost;

  const UtxoSummaryState({
    required this.groups,
    required this.all,
    required this.rate,
    required this.blockHeight,
    required this.cost,
  });
}

/// 'UTXO 요약' 상세의 상태·집계. 인사이트 범위의 지갑·UTXO·태그를 모으고, 선택한 수수료 수준으로 비용을 계산한다.
/// 추천 수수료([UtxoSummaryFeeViewModel])와 최신 블록(노드)이 바뀌어도 알린다.
class UtxoSummaryViewModel extends ChangeNotifier {
  final HodlInsightsViewModel _insights;
  final UtxoSummaryFeeViewModel fees;
  final bool _ownsFees;
  final Map<int, (WalletItemBase, UtxoSpendEstimator)> _estimators = {};
  UtxoFeeLevel _level = UtxoFeeLevel.normal;
  NodeProvider? _node;

  /// [fees]가 없으면 직접 만들고 닫는다(테스트에서는 조회를 바꾼 것을 넘긴다).
  UtxoSummaryViewModel({required HodlInsightsViewModel insights, UtxoSummaryFeeViewModel? fees})
    : _insights = insights,
      fees = fees ?? UtxoSummaryFeeViewModel(),
      _ownsFees = fees == null {
    _insights.addListener(notifyListeners);
    this.fees.addListener(notifyListeners);
  }

  UtxoFeeLevel get level => _level;

  void selectLevel(UtxoFeeLevel level) {
    if (_level == level) return;
    _level = level;
    notifyListeners();
  }

  /// 처음 열 때와 '다시 시도'에서 부른다.
  Future<bool> loadFees() => fees.load();

  /// 최신 블록 높이를 받을 노드. 바뀌면 이전 구독을 풀고 새로 건다.
  void attachNode(NodeProvider? node) {
    if (identical(_node, node)) return;
    _node?.currentBlockNotifier.removeListener(notifyListeners);
    _node = node;
    _node?.currentBlockNotifier.addListener(notifyListeners);
  }

  String amountText(int sats) => _insights.data.unit.displayBitcoinAmount(sats, withUnit: true);

  List<Color> get bucketColors => _insights.data.utxoBucketColors;

  UtxoSpendEstimator _estimatorOf(WalletItemBase wallet) {
    final cached = _estimators[wallet.id];
    if (cached != null && identical(cached.$1, wallet)) return cached.$2;
    final estimator = UtxoSpendEstimator(wallet);
    _estimators[wallet.id] = (wallet, estimator);
    return estimator;
  }

  /// 인사이트 범위 안에서 지금 있는 지갑들의 UTXO. 삭제된 지갑은 들어오지 않는다.
  List<UtxoWalletGroup> collectGroups() {
    final data = _insights.data;
    final wallets = {for (final wallet in data.wallets) wallet.id: wallet};
    final ids = UtxoSummaryDetailMath.walletsInScope(data.wallets.map((wallet) => wallet.id), _insights.walletIds);
    return [
      for (final id in ids)
        () {
          final wallet = wallets[id]!;
          final estimator = _estimatorOf(wallet);
          final inputVBytes = estimator.inputVBytes;
          final tagNames = data.utxoTagNamesOf(id);
          return UtxoWalletGroup(wallet, estimator, [
            for (final utxo in data.utxosOf(id))
              UtxoInput(
                walletId: id,
                id: utxo.utxoId,
                amount: utxo.amount,
                blockHeight: utxo.blockHeight,
                status: utxo.status,
                tags: tagNames[utxo.utxoId] ?? const [],
                inputVBytes: inputVBytes,
              ),
          ]);
        }(),
    ];
  }

  /// 지금 상태로 계산한 결과. 그릴 때마다 한 번 부른다.
  UtxoSummaryState compute() {
    final groups = collectGroups();
    final all = [for (final group in groups) ...group.utxos];
    final rate = fees.rateOf(_level);
    return UtxoSummaryState(
      groups: groups,
      all: all,
      rate: rate,
      blockHeight: _node?.currentBlockHeight ?? 0,
      cost: UtxoSummaryDetailMath.costSummary(all, rate),
    );
  }

  @override
  void dispose() {
    _insights.removeListener(notifyListeners);
    fees.removeListener(notifyListeners);
    _node?.currentBlockNotifier.removeListener(notifyListeners);
    if (_ownsFees) fees.dispose();
    super.dispose();
  }
}
