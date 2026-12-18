/// 'UTXO 요약' 상세 화면의 계산. 화면·Provider에 기대지 않는 순수 함수만 둔다.
library;

import 'package:coconut_wallet/enums/wallet_enums.dart' show WalletImportSource;
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart' show UtxoStatus;
import 'package:coconut_wallet/services/home/home_widget_math.dart';

/// 확정되지 않은 정의. 바꿔야 하면 이 클래스의 값만 고친다.
class UtxoSummaryAssumptions {
  /// 보유 기간 근사에 쓰는 평균 블록 시간(분)
  static const minutesPerBlock = 10;

  /// 보유 기간 구간 경계(일): [0,30) · [30,180) · [180,365) · 365 이상. 한 달은 30일로 본다.
  static const holdingBoundaryDays = [30, 180, 365];

  /// '작은 UTXO' 기준(sats). 0.001 BTC '미만'이라 같은 값은 포함하지 않는다.
  static const smallUtxoSats = 100000;

  /// 태그 카드에 따로 보여 주는 최대 태그 수. 나머지는 '기타'로 묶는다.
  static const topTagCount = 5;

  /// 합치려면 필요한 최소 UTXO 개수
  static const minMergeCount = 2;
}

/// 수수료율 선택. 보내기와 같은 추천값에 대응한다: 낮음=hourFee, 보통=halfHourFee, 높음=fastestFee.
enum UtxoFeeLevel {
  low,
  normal,
  high;

  /// FeeRateMixin.feeInfos의 순서(fastest, halfHour, hour)에서의 위치
  int get feeInfoIndex => switch (this) {
    UtxoFeeLevel.high => 0,
    UtxoFeeLevel.normal => 1,
    UtxoFeeLevel.low => 2,
  };
}

/// 보유 기간 구간
enum UtxoHoldingPeriod { underMonth, oneToSixMonths, sixMonthsToYear, overYear, unknown }

/// 합치기 서명 방법. 합치기 버튼의 문구와 안내가 달라진다.
enum UtxoMergeSigner {
  /// 앱에 키가 있는 지갑
  app,

  /// 연결된 코코넛 금고의 서명 흐름(QR)
  vault,

  /// 하드웨어 기기(BitBox02·Trezor)를 연결해 서명
  device,

  /// 그 밖의 외부 기기에 QR로 서명
  external,

  /// 서명할 수단이 없다고 확인된 지갑. 버튼 대신 안내를 보여 준다.
  unavailable,
}

/// 태그 행 종류
enum UtxoTagRowKind { tag, others, untagged }

/// 화면이 UTXO 하나에 대해 모아 온 원자료
class UtxoInput {
  final int walletId;
  final String id;
  final int amount;

  /// 0이면 아직 블록에 들어가지 않은 것
  final int blockHeight;
  final UtxoStatus status;
  final List<String> tags;

  /// 이 UTXO를 쓸 때 입력 하나가 차지하는 가상 크기(vB). 주소 유형·서명 구성별 추정기 값이다.
  final double inputVBytes;

  const UtxoInput({
    required this.walletId,
    required this.id,
    required this.amount,
    required this.blockHeight,
    required this.status,
    this.tags = const [],
    required this.inputVBytes,
  });
}

/// 비용 계산에서 빠진 UTXO
class UtxoExclusion {
  final int incomingCount;
  final int incomingAmount;
  final int lockedCount;
  final int lockedAmount;
  final int outgoingCount;
  final int outgoingAmount;

  const UtxoExclusion({
    this.incomingCount = 0,
    this.incomingAmount = 0,
    this.lockedCount = 0,
    this.lockedAmount = 0,
    this.outgoingCount = 0,
    this.outgoingAmount = 0,
  });

  int get count => incomingCount + lockedCount + outgoingCount;
  int get amount => incomingAmount + lockedAmount + outgoingAmount;
}

/// 금액 구간 하나의 비용
class UtxoCostBucket {
  final int count;
  final int amount;

  /// 구간을 모두 쓸 때의 입력 비용. 수수료율을 모르면 null.
  final int? feeSats;

  const UtxoCostBucket({required this.count, required this.amount, required this.feeSats});

  /// 금액 대비 비용(%). 금액이 0이거나 비용을 모르면 null.
  double? get ratioPercent => feeSats == null || amount <= 0 ? null : feeSats! * 100 / amount;
}

/// 쓰면 손해인 UTXO(입력 비용이 금액보다 큰 것)
class UtxoLoss {
  final int count;
  final int amount;

  const UtxoLoss({required this.count, required this.amount});
}

/// '쓰는 데 드는 비용'
class UtxoCostSummary {
  /// 금액 구간 순서(≥0.1, ≥0.01, ≥0.001, <0.001)
  final List<UtxoCostBucket> buckets;

  /// 쓸 수 있는 UTXO(확정·잠기지 않음·보내는 중 아님)만 센 개수와 금액
  final int spendableCount;
  final int spendableAmount;
  final int totalCount;
  final UtxoExclusion excluded;

  /// 적용한 수수료율(sat/vB). 모르면 null이고, 비용·손해는 계산하지 않는다.
  final double? feeRate;

  /// 구간별 비용의 합. [feeRate]를 모르면 null.
  final int? totalFeeSats;

  /// 손해 UTXO. [feeRate]를 모르면 null(0개와 구분한다).
  final UtxoLoss? loss;

  const UtxoCostSummary({
    required this.buckets,
    required this.spendableCount,
    required this.spendableAmount,
    required this.totalCount,
    required this.excluded,
    required this.feeRate,
    required this.totalFeeSats,
    required this.loss,
  });

  bool get isAvailable => feeRate != null;
}

class UtxoHoldingBucket {
  final UtxoHoldingPeriod period;
  final int count;
  final int amount;

  const UtxoHoldingBucket({required this.period, required this.count, required this.amount});
}

/// '보유 기간'
class UtxoHoldingSummary {
  /// [UtxoHoldingPeriod] 순서 그대로 5개
  final List<UtxoHoldingBucket> buckets;

  /// 보유 기간을 알 수 있는(미확인이 아닌) UTXO 수
  final int confirmedCount;

  /// 확인된 UTXO 중 1년 이상 보유한 개수 비중(0~100). 확인된 UTXO가 없으면 null.
  final double? overYearPercent;

  /// 미확인 중 '받는 중'인 것(안내 문구용)
  final int unknownIncomingCount;
  final int unknownIncomingAmount;

  const UtxoHoldingSummary({
    required this.buckets,
    required this.confirmedCount,
    required this.overYearPercent,
    required this.unknownIncomingCount,
    required this.unknownIncomingAmount,
  });

  UtxoHoldingBucket bucketOf(UtxoHoldingPeriod period) => buckets[period.index];
}

class UtxoTagRow {
  final UtxoTagRowKind kind;

  /// [UtxoTagRowKind.tag]일 때만 이름이 있다.
  final String? name;
  final int count;
  final int amount;

  const UtxoTagRow({required this.kind, this.name, required this.count, required this.amount});
}

/// 한 지갑의 '작은 UTXO 합치기' 대상
class UtxoMergeTarget {
  final int walletId;

  /// 미리 선택해 합치기 화면에 넘길 UTXO id
  final List<String> ids;
  final int amount;

  /// 합치기 거래(입력 [count]개, 출력 1개)의 가상 크기. 추정기로 구한 값.
  final double? txVBytes;

  /// 지금 수수료로 합칠 때 드는 비용. 수수료율을 모르면 null.
  final int? feeSats;

  const UtxoMergeTarget({
    required this.walletId,
    required this.ids,
    required this.amount,
    required this.txVBytes,
    required this.feeSats,
  });

  int get count => ids.length;

  /// 2개 이상일 때만 합칠 수 있다. 1개뿐이면 합치기를 제공하지 않는다.
  bool get canMerge => count >= UtxoSummaryAssumptions.minMergeCount;
}

class UtxoSummaryDetailMath {
  /// 비용 계산·합치기 대상이 될 수 있는 UTXO: 확정되어 있고 잠기지 않았고 보내는 중이 아닌 것.
  static bool isSpendable(UtxoInput utxo) => utxo.status == UtxoStatus.unspent;

  /// 수수료 낮음/보통/높음에 해당하는 추천 수수료율. 모르면 null.
  /// [recommended]는 FeeRateMixin.feeInfos와 같은 순서(fastest, halfHour, hour)다.
  static double? feeRateOf(UtxoFeeLevel level, List<double?> recommended) {
    final index = level.feeInfoIndex;
    if (index >= recommended.length) return null;
    final rate = recommended[index];
    return rate == null || rate <= 0 ? null : rate;
  }

  /// 금액 구간 번호(0=가장 큼). [HomeWidgetMath.utxoBucketLowerBounds]와 같다.
  static int bucketIndexOf(int amount) => HomeWidgetMath.utxoBucketLowerBounds.indexWhere((lower) => amount >= lower);

  /// 요약 구간(모든 상태 포함). 인사이트 카드와 같은 기준이다.
  static HomeUtxoBuckets summaryBuckets(Iterable<UtxoInput> utxos) =>
      HomeWidgetMath.utxoBuckets(utxos.map((utxo) => utxo.amount));

  static UtxoExclusion exclusionOf(Iterable<UtxoInput> utxos) {
    var incoming = 0, incomingAmount = 0;
    var locked = 0, lockedAmount = 0;
    var outgoing = 0, outgoingAmount = 0;
    for (final utxo in utxos) {
      switch (utxo.status) {
        case UtxoStatus.incoming:
          incoming++;
          incomingAmount += utxo.amount;
        case UtxoStatus.locked:
          locked++;
          lockedAmount += utxo.amount;
        case UtxoStatus.outgoing:
          outgoing++;
          outgoingAmount += utxo.amount;
        case UtxoStatus.unspent:
          break;
      }
    }
    return UtxoExclusion(
      incomingCount: incoming,
      incomingAmount: incomingAmount,
      lockedCount: locked,
      lockedAmount: lockedAmount,
      outgoingCount: outgoing,
      outgoingAmount: outgoingAmount,
    );
  }

  /// 입력 하나를 쓰는 비용(sats, 소수). 수수료율을 모르면 null.
  static double? inputCostOf(UtxoInput utxo, double? feeRate) => feeRate == null ? null : utxo.inputVBytes * feeRate;

  /// 쓰는 데 드는 비용. 쓸 수 있는 UTXO만 센다. [feeRate]가 null이면 비용·손해는 '계산 불가'로 둔다.
  static UtxoCostSummary costSummary(Iterable<UtxoInput> utxos, double? feeRate) {
    final all = utxos.toList();
    final spendable = all.where(isSpendable).toList();
    final counts = List.filled(HomeWidgetMath.utxoBucketLowerBounds.length, 0);
    final amounts = List.filled(counts.length, 0);
    final costs = List.filled(counts.length, 0.0);
    var lossCount = 0;
    var lossAmount = 0;
    for (final utxo in spendable) {
      final bucket = bucketIndexOf(utxo.amount);
      counts[bucket]++;
      amounts[bucket] += utxo.amount;
      final cost = inputCostOf(utxo, feeRate);
      if (cost != null) {
        costs[bucket] += cost;
        // 같으면 손해로 보지 않는다.
        if (cost > utxo.amount) {
          lossCount++;
          lossAmount += utxo.amount;
        }
      }
    }
    final buckets = [
      for (var i = 0; i < counts.length; i++)
        UtxoCostBucket(count: counts[i], amount: amounts[i], feeSats: feeRate == null ? null : costs[i].ceil()),
    ];
    return UtxoCostSummary(
      buckets: buckets,
      spendableCount: spendable.length,
      spendableAmount: spendable.fold(0, (sum, utxo) => sum + utxo.amount),
      totalCount: all.length,
      excluded: exclusionOf(all),
      feeRate: feeRate,
      totalFeeSats: feeRate == null ? null : buckets.fold<int>(0, (sum, bucket) => sum + bucket.feeSats!),
      loss: feeRate == null ? null : UtxoLoss(count: lossCount, amount: lossAmount),
    );
  }

  /// 보유 기간 구간. 받는 중이거나 블록 높이를 모르면 미확인.
  static UtxoHoldingPeriod holdingOf(UtxoInput utxo, int currentBlockHeight) {
    if (utxo.status == UtxoStatus.incoming || utxo.blockHeight <= 0 || currentBlockHeight <= 0) {
      return UtxoHoldingPeriod.unknown;
    }
    final blocks = currentBlockHeight - utxo.blockHeight;
    final days = (blocks < 0 ? 0 : blocks) * UtxoSummaryAssumptions.minutesPerBlock / (24 * 60);
    const bounds = UtxoSummaryAssumptions.holdingBoundaryDays;
    if (days < bounds[0]) return UtxoHoldingPeriod.underMonth;
    if (days < bounds[1]) return UtxoHoldingPeriod.oneToSixMonths;
    if (days < bounds[2]) return UtxoHoldingPeriod.sixMonthsToYear;
    return UtxoHoldingPeriod.overYear;
  }

  /// 보유 기간 카드. 잠김·보내는 중 UTXO도 확인된 것이면 포함한다.
  static UtxoHoldingSummary holdingSummary(Iterable<UtxoInput> utxos, int currentBlockHeight) {
    final counts = List.filled(UtxoHoldingPeriod.values.length, 0);
    final amounts = List.filled(counts.length, 0);
    var incoming = 0, incomingAmount = 0;
    for (final utxo in utxos) {
      final period = holdingOf(utxo, currentBlockHeight);
      counts[period.index]++;
      amounts[period.index] += utxo.amount;
      if (period == UtxoHoldingPeriod.unknown && utxo.status == UtxoStatus.incoming) {
        incoming++;
        incomingAmount += utxo.amount;
      }
    }
    final confirmed = counts.fold<int>(0, (a, b) => a + b) - counts[UtxoHoldingPeriod.unknown.index];
    return UtxoHoldingSummary(
      buckets: [
        for (final period in UtxoHoldingPeriod.values)
          UtxoHoldingBucket(period: period, count: counts[period.index], amount: amounts[period.index]),
      ],
      confirmedCount: confirmed,
      overYearPercent: confirmed == 0 ? null : counts[UtxoHoldingPeriod.overYear.index] * 100 / confirmed,
      unknownIncomingCount: incoming,
      unknownIncomingAmount: incomingAmount,
    );
  }

  /// 태그 카드: 개수 상위 [UtxoSummaryAssumptions.topTagCount]개 + 기타 + 태그 없음.
  /// 여러 태그가 붙은 UTXO는 각 태그에 들어가므로 행의 합이 전체보다 클 수 있다. 기타는 나머지 태그의 UTXO를 중복 없이 센다.
  static List<UtxoTagRow> tagRows(Iterable<UtxoInput> utxos) {
    final all = utxos.toList();
    final idsByTag = <String, Set<String>>{};
    final amountById = <String, int>{};
    var untaggedCount = 0, untaggedAmount = 0;
    for (final utxo in all) {
      final names = utxo.tags.where((name) => name.isNotEmpty).toSet();
      if (names.isEmpty) {
        untaggedCount++;
        untaggedAmount += utxo.amount;
        continue;
      }
      // 지갑이 달라도 id가 겹치지 않도록 지갑 번호를 붙인다.
      final key = '${utxo.walletId}:${utxo.id}';
      amountById[key] = utxo.amount;
      for (final name in names) {
        idsByTag.putIfAbsent(name, () => {}).add(key);
      }
    }
    int amountOf(Iterable<String> ids) => ids.fold(0, (sum, id) => sum + amountById[id]!);
    final tags =
        idsByTag.entries.map((entry) => (name: entry.key, ids: entry.value, amount: amountOf(entry.value))).toList()
          ..sort((a, b) {
            final byCount = b.ids.length.compareTo(a.ids.length);
            if (byCount != 0) return byCount;
            final byAmount = b.amount.compareTo(a.amount);
            return byAmount != 0 ? byAmount : a.name.compareTo(b.name);
          });
    final top = tags.take(UtxoSummaryAssumptions.topTagCount).toList();
    final rest = tags.skip(UtxoSummaryAssumptions.topTagCount).toList();
    final restIds = <String>{for (final tag in rest) ...tag.ids};
    return [
      for (final tag in top)
        UtxoTagRow(kind: UtxoTagRowKind.tag, name: tag.name, count: tag.ids.length, amount: tag.amount),
      if (rest.isNotEmpty) UtxoTagRow(kind: UtxoTagRowKind.others, count: restIds.length, amount: amountOf(restIds)),
      UtxoTagRow(kind: UtxoTagRowKind.untagged, count: untaggedCount, amount: untaggedAmount),
    ];
  }

  /// 한 지갑에서 합칠 작은 UTXO: 쓸 수 있고 [UtxoSummaryAssumptions.smallUtxoSats] 미만인 것.
  /// 받는 중·잠김·보내는 중은 넣지 않는다.
  static List<UtxoInput> mergeCandidates(Iterable<UtxoInput> utxos, int walletId) => [
    for (final utxo in utxos)
      if (utxo.walletId == walletId && isSpendable(utxo) && utxo.amount < UtxoSummaryAssumptions.smallUtxoSats) utxo,
  ];

  /// 지갑별 합치기 대상. [txVBytesOf]는 입력 개수를 받아 합치기 거래(출력 1개) 크기를 돌려주는 추정기다.
  static UtxoMergeTarget mergeTarget({
    required Iterable<UtxoInput> utxos,
    required int walletId,
    required double Function(int inputCount) txVBytesOf,
    required double? feeRate,
  }) {
    final candidates = mergeCandidates(utxos, walletId);
    final vBytes = candidates.length >= UtxoSummaryAssumptions.minMergeCount ? txVBytesOf(candidates.length) : null;
    return UtxoMergeTarget(
      walletId: walletId,
      ids: [for (final utxo in candidates) utxo.id],
      amount: candidates.fold(0, (sum, utxo) => sum + utxo.amount),
      txVBytes: vBytes,
      feeSats: vBytes == null || feeRate == null ? null : (vBytes * feeRate).ceil(),
    );
  }

  /// 합치기 서명 방법. 앱은 watch-only라는 이유만으로 막지 않는다(기존 서명 흐름이 처리한다).
  /// [knownUnavailable]은 서명 수단이 없음이 사전에 확인된 경우에만 true다. 지금 앱에는 그런 판정이 없어 화면은 false를 넘긴다.
  static UtxoMergeSigner signerOf({
    required bool hasLocalKey,
    required WalletImportSource importSource,
    bool knownUnavailable = false,
  }) {
    if (hasLocalKey) return UtxoMergeSigner.app;
    if (knownUnavailable) return UtxoMergeSigner.unavailable;
    return switch (importSource) {
      WalletImportSource.coconutVault => UtxoMergeSigner.vault,
      WalletImportSource.bitbox02 || WalletImportSource.trezor => UtxoMergeSigner.device,
      _ => UtxoMergeSigner.external,
    };
  }

  /// 인사이트 범위에 들어 있는 지갑 번호들. [existingIds] 순서를 지키고 삭제된 지갑은 빠진다.
  static List<int> walletsInScope(Iterable<int> existingIds, List<int>? scope) => [
    for (final id in existingIds)
      if (scope == null || scope.contains(id)) id,
  ];
}
