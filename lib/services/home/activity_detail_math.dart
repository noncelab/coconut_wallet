import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';

/// 평균 수수료율 계산 방식
enum AverageFeeRateMode {
  /// 수수료 합 ÷ 총 vSize
  totalFeeOverTotalVSize,

  /// 거래별 수수료율의 단순 평균
  meanOfRates,
}

/// 거래 활동 상세의 집계 정책. 기획안 §7 미정 항목의 PM 임시 기본값이다.
/// 유저가 확정하면 [ActivityDetailPolicy.current] 한 곳만 바꾼다.
class ActivityDetailPolicy {
  /// §7-1 내 지갑끼리 보낸 거래를 한 번만 센다. 보내기·받기에서 빼고 '내 지갑 간 이동'으로 따로 둔다.
  /// false면 한쪽은 보내기, 다른 쪽은 받기로 두 번 센다.
  final bool countInternalTransferOnce;

  /// §7-2 미확인 거래를 합계에 넣는지. 목록에는 항상 '대기 중'으로 보인다.
  final bool includePendingInTotals;

  /// §7-3 평균 수수료율 계산 방식
  final AverageFeeRateMode averageFeeRate;

  const ActivityDetailPolicy({
    this.countInternalTransferOnce = true,
    this.includePendingInTotals = false,
    this.averageFeeRate = AverageFeeRateMode.totalFeeOverTotalVSize,
  });

  static const current = ActivityDetailPolicy();
}

enum ActivityKind { received, sent, organized, internalTransfer }

/// 목록의 거래 한 줄
class ActivityEntry {
  final int walletId;
  final String walletName;
  final TransactionRecord tx;
  final ActivityKind kind;

  const ActivityEntry({required this.walletId, required this.walletName, required this.tx, required this.kind});

  /// 아직 블록에 들어가지 않은 거래
  bool get isPending => tx.blockHeight <= 0;

  DateTime get time => tx.timestamp;
  int get sats => tx.amount.abs();

  /// 낸 수수료가 있는 거래인지. 받기는 내가 내지 않았다.
  bool get paysFee => kind != ActivityKind.received;

  /// 수수료가 0으로 기록된 거래는 이전 거래 정보가 없는 것으로 보고 확인 불가로 둔다.
  bool get isFeeUnknown => paysFee && tx.fee <= 0;
}

class ActivityDetailTotals {
  final int receivedCount;
  final int receivedSats;
  final int sentCount;
  final int sentSats;
  final int organizedCount;
  final int organizedSats;
  final int internalCount;
  final int internalSats;
  final int feeSats;
  final int unknownFeeCount;
  final double? averageFeeRate;
  final ActivityEntry? largestReceived;
  final ActivityEntry? largestSent;

  const ActivityDetailTotals({
    this.receivedCount = 0,
    this.receivedSats = 0,
    this.sentCount = 0,
    this.sentSats = 0,
    this.organizedCount = 0,
    this.organizedSats = 0,
    this.internalCount = 0,
    this.internalSats = 0,
    this.feeSats = 0,
    this.unknownFeeCount = 0,
    this.averageFeeRate,
    this.largestReceived,
    this.largestSent,
  });
}

class ActivityDetailMath {
  const ActivityDetailMath._();

  /// 범위 안 지갑들의 거래를 한 줄씩의 항목으로 바꾼다. 가장 최근이 앞이고 대기 중인 거래가 먼저 온다.
  /// [records]는 지갑별 전체 거래(RBF로 대체된 거래는 이미 빠져 있다), [start]~[end] 밖의 확인된 거래는 뺀다.
  static List<ActivityEntry> entries({
    required List<({int id, String name})> wallets,
    required Map<int, List<TransactionRecord>> records,
    required DateTime start,
    required DateTime end,
    ActivityDetailPolicy policy = ActivityDetailPolicy.current,
  }) {
    // 같은 거래가 범위 안 다른 지갑에서 보내기·받기로 함께 잡히면 내 지갑 간 이동이다.
    final sentWallets = <String, Set<int>>{};
    final receivedWallets = <String, Set<int>>{};
    for (final wallet in wallets) {
      for (final tx in records[wallet.id] ?? const <TransactionRecord>[]) {
        if (tx.transactionType == TransactionType.sent) {
          (sentWallets[tx.transactionHash] ??= {}).add(wallet.id);
        } else if (tx.transactionType == TransactionType.received) {
          (receivedWallets[tx.transactionHash] ??= {}).add(wallet.id);
        }
      }
    }

    bool isInternal(String hash, int walletId, TransactionType type) {
      final senders = sentWallets[hash] ?? const <int>{};
      final receivers = receivedWallets[hash] ?? const <int>{};
      return switch (type) {
        TransactionType.sent => receivers.any((id) => id != walletId),
        TransactionType.received => senders.any((id) => id != walletId),
        _ => false,
      };
    }

    final result = <ActivityEntry>[];
    for (final wallet in wallets) {
      for (final tx in records[wallet.id] ?? const <TransactionRecord>[]) {
        if (tx.transactionType == TransactionType.unknown) continue;
        final pending = tx.blockHeight <= 0;
        if (!pending && (tx.timestamp.isBefore(start) || tx.timestamp.isAfter(end))) continue;

        var kind = switch (tx.transactionType) {
          TransactionType.received => ActivityKind.received,
          TransactionType.sent => ActivityKind.sent,
          _ => ActivityKind.organized,
        };
        if (policy.countInternalTransferOnce && isInternal(tx.transactionHash, wallet.id, tx.transactionType)) {
          // 보낸 쪽 한 줄만 남긴다. 받은 쪽 사본은 버린다.
          if (tx.transactionType == TransactionType.received) continue;
          kind = ActivityKind.internalTransfer;
        }
        result.add(ActivityEntry(walletId: wallet.id, walletName: wallet.name, tx: tx, kind: kind));
      }
    }
    result.sort((a, b) {
      if (a.isPending != b.isPending) return a.isPending ? -1 : 1;
      return b.time.compareTo(a.time);
    });
    return result;
  }

  /// 합계에 넣을 항목만
  static Iterable<ActivityEntry> _counted(Iterable<ActivityEntry> entries, ActivityDetailPolicy policy) =>
      policy.includePendingInTotals ? entries : entries.where((entry) => !entry.isPending);

  static ActivityDetailTotals totals(
    Iterable<ActivityEntry> entries, {
    ActivityDetailPolicy policy = ActivityDetailPolicy.current,
  }) {
    var receivedCount = 0, receivedSats = 0, sentCount = 0, sentSats = 0;
    var organizedCount = 0, organizedSats = 0, internalCount = 0, internalSats = 0;
    var feeSats = 0, unknownFee = 0, feeCount = 0;
    var vSizeSum = 0.0, rateSum = 0.0;
    ActivityEntry? largestReceived, largestSent;

    for (final entry in _counted(entries, policy)) {
      switch (entry.kind) {
        case ActivityKind.received:
          receivedCount++;
          receivedSats += entry.sats;
          if (largestReceived == null || entry.sats > largestReceived.sats) largestReceived = entry;
        case ActivityKind.sent:
          sentCount++;
          sentSats += entry.sats;
          if (largestSent == null || entry.sats > largestSent.sats) largestSent = entry;
        case ActivityKind.organized:
          organizedCount++;
          organizedSats += entry.sats;
        case ActivityKind.internalTransfer:
          internalCount++;
          internalSats += entry.sats;
      }
      if (!entry.paysFee) continue;
      if (entry.isFeeUnknown) {
        unknownFee++;
        continue;
      }
      feeSats += entry.tx.fee;
      if (entry.tx.vSize > 0) {
        feeCount++;
        vSizeSum += entry.tx.vSize;
        rateSum += entry.tx.fee / entry.tx.vSize;
      }
    }

    final averageRate = switch (policy.averageFeeRate) {
      AverageFeeRateMode.totalFeeOverTotalVSize => vSizeSum > 0 ? feeSats / vSizeSum : null,
      AverageFeeRateMode.meanOfRates => feeCount > 0 ? rateSum / feeCount : null,
    };
    return ActivityDetailTotals(
      receivedCount: receivedCount,
      receivedSats: receivedSats,
      sentCount: sentCount,
      sentSats: sentSats,
      organizedCount: organizedCount,
      organizedSats: organizedSats,
      internalCount: internalCount,
      internalSats: internalSats,
      feeSats: feeSats,
      unknownFeeCount: unknownFee,
      averageFeeRate: averageRate,
      largestReceived: largestReceived,
      largestSent: largestSent,
    );
  }

  /// 막대 칸 [structure]의 횟수를 [entries]로 다시 센다. 칸은 각 날짜부터 다음 칸 직전까지다.
  /// 내 지갑 간 이동을 한 번만 세는 정책이 합계와 차트에 같이 적용되게 한다.
  static List<HomeDailyActivity> bars(
    List<HomeDailyActivity> structure,
    Iterable<ActivityEntry> entries, {
    ActivityDetailPolicy policy = ActivityDetailPolicy.current,
  }) {
    final received = List.filled(structure.length, 0);
    final sent = List.filled(structure.length, 0);
    final organized = List.filled(structure.length, 0);
    for (final entry in _counted(entries, policy)) {
      final index = barIndexOf(structure, entry.time);
      if (index == null) continue;
      switch (entry.kind) {
        case ActivityKind.received:
          received[index]++;
        case ActivityKind.sent:
          sent[index]++;
        case ActivityKind.organized:
          organized[index]++;
        case ActivityKind.internalTransfer:
          break;
      }
    }
    return [
      for (final (i, bar) in structure.indexed)
        HomeDailyActivity(day: bar.day, received: received[i], sent: sent[i], organized: organized[i]),
    ];
  }

  /// [time]이 들어가는 막대 칸. 첫 칸보다 앞이면 null.
  static int? barIndexOf(List<HomeDailyActivity> structure, DateTime time) {
    for (var i = structure.length - 1; i >= 0; i--) {
      if (!time.isBefore(structure[i].day)) return i;
    }
    return null;
  }

  static DateTime dayOf(DateTime time) => DateTime(time.year, time.month, time.day);

  /// 날짜별 묶음. 입력 순서를 지킨다.
  static List<({DateTime day, List<ActivityEntry> entries})> groupByDay(Iterable<ActivityEntry> entries) {
    final groups = <DateTime, List<ActivityEntry>>{};
    for (final entry in entries) {
      (groups[dayOf(entry.time)] ??= []).add(entry);
    }
    return [for (final group in groups.entries) (day: group.key, entries: group.value)];
  }
}
