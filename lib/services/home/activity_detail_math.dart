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

  /// 같은 거래를 범위 안 다른 내 지갑이 받은 금액. 외부 지급과 섞인 보내기에서 내 지갑으로 간 몫을 뺀다.
  final int internalShare;

  const ActivityEntry({
    required this.walletId,
    required this.walletName,
    required this.tx,
    required this.kind,
    this.internalShare = 0,
  });

  /// 정리 금액을 복원할 수 없는 과거 거래(출력 정보가 비어 있다). 0으로 확정해 보이지 않고 확인 불가로 둔다.
  bool get isAmountUnknown => kind == ActivityKind.organized && tx.outputAddressList.isEmpty;

  /// 아직 블록에 들어가지 않은 거래
  bool get isPending => tx.blockHeight <= 0;

  /// 날짜 묶음·행 시간·막대 분류가 모두 같은 현지 시간 기준이 되도록 항상 현지 시간으로 읽는다.
  /// 저장된 timestamp는 UTC일 수 있다.
  DateTime get time => tx.timestamp.toLocal();

  /// 거래 금액. 정리는 거래 자체의 amount가 -수수료라서 그 값을 쓰지 않고,
  /// 정리한 금액(전부 내 지갑으로 돌아온 출력의 합)을 쓴다. 낸 수수료는 [ActivityEntry.tx]의 fee로 따로 센다.
  int get sats {
    if (kind == ActivityKind.organized) return tx.outputAddressList.fold(0, (sum, output) => sum + output.amount);
    // 외부 지급과 내 지갑 간 이동이 섞인 보내기는 내 지갑으로 간 몫만 뺀다. 보낸 거래의 amount는 수수료가 이미 들어 있어
    // 일반 보내기(tx.amount.abs())와 같은 기준이다(수수료를 한 번 더 빼지 않는다). 수수료는 [ActivityEntry.tx]의 fee로 따로 센다.
    if (kind == ActivityKind.sent && internalShare > 0) return tx.amount.abs() - internalShare;
    return tx.amount.abs();
  }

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

  /// 정리 금액을 알 수 없는 정리 거래 수. 횟수에는 들어가고 금액 합계에서는 빠진다.
  final int organizedUnknownCount;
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
    this.organizedUnknownCount = 0,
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
    // 같은 거래(hash)가 범위 안 여러 지갑에서 잡히는 경우를 hash 단위로 정리한다.
    // 보낸 사본은 지갑 순서상 첫 지갑을 대표로 하고, 범위 안 다른 지갑이 받았으면 내 지갑 간 이동이다.
    final sentWallets = <String, List<int>>{};
    final receivedWallets = <String, List<int>>{};
    // 거래(hash)별로 지갑마다 받은 금액
    final receivedAmounts = <String, Map<int, int>>{};
    for (final wallet in wallets) {
      for (final tx in records[wallet.id] ?? const <TransactionRecord>[]) {
        if (tx.transactionType == TransactionType.sent) {
          (sentWallets[tx.transactionHash] ??= []).add(wallet.id);
        } else if (tx.transactionType == TransactionType.received) {
          (receivedWallets[tx.transactionHash] ??= []).add(wallet.id);
          (receivedAmounts[tx.transactionHash] ??= {})[wallet.id] = tx.amount.abs();
        }
      }
    }

    final result = <ActivityEntry>[];
    for (final wallet in wallets) {
      for (final tx in records[wallet.id] ?? const <TransactionRecord>[]) {
        if (tx.transactionType == TransactionType.unknown) continue;
        final pending = tx.blockHeight <= 0;
        if (!pending && (tx.timestamp.isBefore(start) || tx.timestamp.isAfter(end))) continue;

        var internalShare = 0;
        var kind = switch (tx.transactionType) {
          TransactionType.received => ActivityKind.received,
          TransactionType.sent => ActivityKind.sent,
          _ => ActivityKind.organized,
        };
        if (policy.countInternalTransferOnce) {
          final hash = tx.transactionHash;
          final senders = sentWallets[hash] ?? const <int>[];
          final receivers = receivedWallets[hash] ?? const <int>[];
          if (tx.transactionType == TransactionType.received && senders.any((id) => id != wallet.id)) {
            // 보낸 쪽이 범위 안에 있으면 받은 쪽 사본은 센 것으로 본다.
            continue;
          }
          if (tx.transactionType == TransactionType.sent) {
            // 같은 거래의 보낸 사본은 하나만 센다. 금액·수수료도 대표 사본에서만 가져온다.
            if (senders.first != wallet.id) continue;
            if (receivers.any((id) => id != wallet.id)) {
              // 보낸 금액에서 내 지갑이 받은 몫과 수수료를 빼고도 남으면 외부 지급이 섞인 보내기다.
              // 남지 않으면(외부 지급 없음) 순수한 내 지갑 간 이동이다.
              final received = receivedAmounts[hash]!;
              final mine = received.entries.where((e) => e.key != wallet.id).fold(0, (sum, e) => sum + e.value);
              if (tx.amount.abs() - mine - tx.fee > 0) {
                internalShare = mine;
              } else {
                kind = ActivityKind.internalTransfer;
              }
            }
          }
        }
        result.add(
          ActivityEntry(walletId: wallet.id, walletName: wallet.name, tx: tx, kind: kind, internalShare: internalShare),
        );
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
    var organizedCount = 0, organizedSats = 0, organizedUnknown = 0, internalCount = 0, internalSats = 0;
    var feeSats = 0, unknownFee = 0, feeCount = 0;
    var feeSatsWithSize = 0;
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
          if (entry.isAmountUnknown) {
            organizedUnknown++;
          } else {
            organizedSats += entry.sats;
          }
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
        // 가중 평균의 분자와 분모에는 크기를 알 수 있는 동일한 거래만 포함한다.
        feeSatsWithSize += entry.tx.fee;
        feeCount++;
        vSizeSum += entry.tx.vSize;
        rateSum += entry.tx.fee / entry.tx.vSize;
      }
    }

    final averageRate = switch (policy.averageFeeRate) {
      AverageFeeRateMode.totalFeeOverTotalVSize => vSizeSum > 0 ? feeSatsWithSize / vSizeSum : null,
      AverageFeeRateMode.meanOfRates => feeCount > 0 ? rateSum / feeCount : null,
    };
    return ActivityDetailTotals(
      receivedCount: receivedCount,
      receivedSats: receivedSats,
      sentCount: sentCount,
      sentSats: sentSats,
      organizedCount: organizedCount,
      organizedSats: organizedSats,
      organizedUnknownCount: organizedUnknown,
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

  /// 현지 달력의 날짜. UTC로 저장된 시각도 현지 날짜로 묶는다.
  static DateTime dayOf(DateTime time) {
    final local = time.toLocal();
    return DateTime(local.year, local.month, local.day);
  }

  /// 날짜별 묶음. 입력 순서를 지킨다.
  static List<({DateTime day, List<ActivityEntry> entries})> groupByDay(Iterable<ActivityEntry> entries) {
    final groups = <DateTime, List<ActivityEntry>>{};
    for (final entry in entries) {
      (groups[dayOf(entry.time)] ??= []).add(entry);
    }
    return [for (final group in groups.entries) (day: group.key, entries: group.value)];
  }
}
