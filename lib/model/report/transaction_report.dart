import 'dart:math' as math;

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/wallet/transaction_address.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/utils/fiat_util.dart';
import 'package:decimal/decimal.dart';

/// 과거 시세 조회(통화, UTC 날 번호 → 그날 종가 또는 없음). 리포트는 이 조회만 쓰고 시세를 직접 받지 않는다.
/// 앱에서는 거래 상세의 당시 가치와 같은 시세 저장소(`PriceHistoryQuotes.closeOn`)를 읽는다.
typedef HistoricalCloseLookup = double? Function(FiatCode fiat, int utcDay);

DateTime _dayOnly(DateTime time) => DateTime(time.year, time.month, time.day);

enum ReportPeriodKind { all, thisYear, lastYear, custom }

/// 현지 날짜 기준, 양 끝 포함. [start]가 null이면 처음부터
class ReportPeriod {
  const ReportPeriod(this.kind, this.start, this.end);

  /// 끝은 오늘을 넘지 않는다(아직 오지 않은 날은 리포트에 없다)
  factory ReportPeriod.of(ReportPeriodKind kind, DateTime now, {DateTime? customStart, DateTime? customEnd}) {
    final today = _dayOnly(now);
    DateTime clamp(DateTime day) => day.isAfter(today) ? today : day;
    return switch (kind) {
      ReportPeriodKind.all => ReportPeriod(kind, null, today),
      ReportPeriodKind.thisYear => ReportPeriod(kind, DateTime(now.year), today),
      ReportPeriodKind.lastYear => ReportPeriod(kind, DateTime(now.year - 1), DateTime(now.year - 1, 12, 31)),
      ReportPeriodKind.custom => () {
        final end = clamp(_dayOnly(customEnd ?? today));
        final start = _dayOnly(customStart ?? DateTime(today.year, today.month - 11));
        return ReportPeriod(kind, start.isAfter(end) ? end : start, end);
      }(),
    };
  }

  final ReportPeriodKind kind;
  final DateTime? start;
  final DateTime end;

  DateTime get _endExclusive => DateTime(end.year, end.month, end.day + 1);

  bool contains(DateTime time) {
    final local = time.toLocal();
    return (start == null || !local.isBefore(start!)) && local.isBefore(_endExclusive);
  }
}

enum ReportRowType { received, sent, internal }

/// 리포트와 CSV의 거래 한 줄
class ReportRow {
  const ReportRow({
    required this.time,
    required this.walletIds,
    required this.walletLabel,
    required this.type,
    required this.amount,
    required this.net,
    required this.fee,
    required this.memo,
    required this.tags,
    required this.address,
    required this.txid,
    required this.blockHeight,
    required this.valueAtTime,
    required this.closeAtTime,
    this.feeVSize,
    this.hasVerifiedBlockTime = true,
  });

  final DateTime time;
  final List<int> walletIds;
  final String walletLabel;
  final ReportRowType type;

  /// 받기 +, 보내기 −(수수료 포함, 앱의 거래 금액과 같다). 지갑 사이 이동은 옮긴 양(부호 없음)
  final int amount;

  /// 고른 지갑 전체의 증감. 지갑 사이 이동은 −수수료
  final int net;

  /// 받기는 내가 낸 수수료가 아니라서 null
  final int? fee;
  final String memo;
  final List<String> tags;
  final String address;
  final String txid;
  final int blockHeight;

  /// 그날 종가로 본 거래 금액(통화의 정수 단위). 없으면 null(칸에는 `–`)
  final int? valueAtTime;
  final double? closeAtTime;

  /// 수수료를 낸 거래의 크기(vB). 받기는 null
  final double? feeVSize;

  /// sat/vB(거래 상세처럼 0.01 단위로 올림). 받기이거나 크기를 모르면(0이거나 유한하지 않으면) null.
  /// Premium CSV만 읽는다
  double? get feeRate {
    final size = feeVSize;
    return fee == null || size == null || !size.isFinite || size <= 0 ? null : (fee! / size * 100).ceil() / 100;
  }

  final bool hasVerifiedBlockTime;

  bool get isPending => blockHeight <= 0;
}

class ReportBucket {
  const ReportBucket({
    required this.end,
    required this.inflow,
    required this.outflow,
    required this.holdings,
    required this.value,
  });

  /// 구간의 마지막 날(현지)
  final DateTime end;
  final int inflow;
  final int outflow;

  /// 구간 끝의 보유량(sats)
  final int holdings;

  /// 구간 끝 보유량을 그날 시세로 본 가치. 시세가 없으면 null
  final int? value;
}

class ReportUtxoGroup {
  const ReportUtxoGroup(this.label, this.count);
  final String label;
  final int count;
}

/// UTXO 개요에 쓰는 값만(주소는 받지 않는다)
class ReportUtxo {
  const ReportUtxo({required this.amount, required this.time, this.tags = const [], this.spending = false});
  final int amount;
  final DateTime time;
  final List<String> tags;

  /// 승인 대기 거래가 쓰고 있는 출력(`UtxoStatus.outgoing`). 그 지출은 거래 기록의 잔액에서 이미 빠져 있다
  final bool spending;
}

class ReportWalletInput {
  const ReportWalletInput({
    required this.id,
    required this.name,
    required this.kind,
    required this.transactions,
    String? accountKey,
    this.utxos = const [],
    this.tagsByTxid = const {},
    this.memosByTxid,
    this.mergedIds,
  }) : accountKey = accountKey ?? 'wallet:$id';

  final int id;
  final String name;

  /// 같은 계정을 가리는 키(`WalletItemBase.accountKey`). 같은 키의 지갑은 한 번만 센다
  final String accountKey;

  /// 지갑 종류 문구(휴대폰 지갑 등)
  final String kind;
  final List<TransactionRecord> transactions;
  final List<ReportUtxo> utxos;
  final Map<String, List<String>> tagsByTxid;

  /// 같은 계정의 지갑을 합쳤을 때만: 거래마다 (지갑 이름 → 메모), 그리고 합친 지갑들의 id
  final Map<String, List<(String label, String memo)>>? memosByTxid;
  final List<int>? mergedIds;
  List<int> get memberIds => mergedIds ?? [id];
}

class ReportWalletSection {
  const ReportWalletSection({
    required this.name,
    required this.kind,
    required this.startHoldings,
    required this.endHoldings,
    required this.value,
    required this.trend,
    required this.utxoCount,
    required this.bySize,
    required this.byAge,
    required this.byTag,
    required this.untaggedCount,
  });

  final String name;
  final String kind;
  final int startHoldings;
  final int endHoldings;
  final int? value;

  /// 구간 끝마다의 보유량
  final List<int> trend;
  final int utxoCount;

  /// 0.001 미만, 0.001–0.01, 0.01–0.1, 0.1 이상 (BTC)
  final List<int> bySize;

  /// 1개월 미만, 1–6개월, 6–12개월, 1년 이상
  final List<int> byAge;
  final List<ReportUtxoGroup> byTag;
  final int untaggedCount;
}

/// 거래 줄의 합계(리포트 1쪽과 Premium CSV의 연도 줄이 같은 규칙을 쓴다).
/// 내 지갑끼리 옮긴 양은 받은 양과 보낸 양에서 빼고 수수료만 넣는다. 당시 가치를 모르는 거래는 가치 합계에서 빠진다
class ReportTotals {
  ReportTotals(Iterable<ReportRow> rows) {
    for (final r in rows) {
      final fee = r.fee ?? 0;
      switch (r.type) {
        case ReportRowType.received:
          received += r.amount;
          if (r.valueAtTime != null) receivedValue = (receivedValue ?? 0) + r.valueAtTime!;
        case ReportRowType.sent:
          sent += -r.net - fee;
          final value = TransactionReport.fiatValue(-r.net - fee, r.closeAtTime);
          if (value != null) sentValue = (sentValue ?? 0) + value;
          fees += fee;
        case ReportRowType.internal:
          fees += fee;
      }
      if (r.type != ReportRowType.received) {
        final value = TransactionReport.fiatValue(fee, r.closeAtTime);
        if (value != null) feeValue = (feeValue ?? 0) + value;
      }
      if (r.closeAtTime == null) missing++;
    }
  }

  int received = 0, sent = 0, fees = 0, missing = 0;
  int? receivedValue, sentValue, feeValue;
}

/// 리포트의 연도 줄 하나(PDF의 연도별 표와 Premium CSV의 연도별 요약이 같은 값을 쓴다).
/// 기간에 걸친 해마다 기간 안의 거래만 더한다
class ReportYear {
  const ReportYear({
    required this.year,
    required this.partial,
    required this.totals,
    required this.holdings,
    required this.close,
  });

  final int year;

  /// 기간이 이 해 중간에서 끝난다(마지막 해만). 연말 값 자리에는 기간 끝 날의 값을 쓴다
  final bool partial;
  final ReportTotals totals;

  /// 연말(또는 기간 끝)의 보유량
  final int holdings;

  /// 12월 31일(UTC) 종가, [partial]이면 기간 끝 날의 종가. 그날이 오늘(UTC)이거나 그 뒤면 아직 없다(null)
  final double? close;

  int? get value => TransactionReport.fiatValue(holdings, close);

  /// [closeOn]은 [today](UTC 날 번호)보다 앞선 날만 묻는다
  static List<ReportYear> list({
    required List<ReportRow> rows,
    required DateTime start,
    required DateTime end,
    required int startHoldings,
    required int today,
    required double? Function(int utcDay) closeOn,
  }) {
    var holdings = startHoldings;
    return [
      for (var year = start.year; year <= end.year; year++)
        () {
          final inYear = rows.where((r) => r.time.year == year).toList();
          holdings += inYear.fold(0, (sum, r) => sum + r.net);
          final partial = year == end.year && !(end.month == 12 && end.day == 31);
          final day = utcDay(partial ? DateTime.utc(year, end.month, end.day) : DateTime.utc(year, 12, 31));
          return ReportYear(
            year: year,
            partial: partial,
            totals: ReportTotals(inYear),
            holdings: holdings,
            close: day >= today ? null : closeOn(day),
          );
        }(),
    ];
  }
}

class TransactionReport {
  const TransactionReport({
    required this.start,
    required this.end,
    required this.fiat,
    required this.currentPrice,
    required this.rows,
    required this.walletNames,
    required this.received,
    required this.sent,
    required this.fees,
    required this.receivedValue,
    required this.sentValue,
    required this.feeValue,
    required this.missingValueCount,
    required this.startHoldings,
    required this.endHoldings,
    required this.buckets,
    required this.bucketMonths,
    required this.wallets,
    required this.years,
    required this.endsToday,
    required this.endCloseStatus,
  });

  /// 받은 양 − 보낸 양 − 수수료. 모든 거래 금액의 합과 같다
  int get net => received - sent - fees;
  int? get currentValue => fiatValue(endHoldings, currentPrice);

  final DateTime start;
  final DateTime end;
  final FiatCode fiat;
  final int? currentPrice;

  /// 시간순(오래된 것 먼저)
  final List<ReportRow> rows;
  final List<String> walletNames;

  /// 보낸 양은 수수료를 뺀 값. 수수료는 거래마다 한 번만 따로 센다
  final int received, sent, fees;
  final int? receivedValue, sentValue, feeValue;

  /// 당시 가치를 알 수 없어 합계에서 빠진 거래 수
  final int missingValueCount;
  final int startHoldings, endHoldings;
  final List<ReportBucket> buckets;

  /// 한 구간의 달 수(기간이 12달을 넘으면 묶는다)
  final int bucketMonths;
  final List<ReportWalletSection> wallets;

  /// 기간에 걸친 해마다 한 줄(적어도 하나). 마지막 줄의 값이 기간 마지막 날 종가로 본 가치다
  final List<ReportYear> years;

  /// 기간이 오늘(현지 날짜) 끝난다. 그날은 아직 끝나지 않아서 요약 쪽에 기준일 가치 줄을 두지 않는다
  final bool endsToday;

  /// 기간 마지막 날 종가의 상태. 값이 없을 때 이유(내일 표시, 불러오지 못함, 기록 없음)를 가른다
  final CloseStatus endCloseStatus;

  /// 거래 상세의 당시 가치·현재 가치와 같은 환산 함수
  static int? fiatValue(int sats, num? price) =>
      price == null || price <= 0 ? null : FiatUtil.calculateFiatAmount(sats, price);

  /// 거래 상세와 같은 등락률: 단가끼리 계산하고 0에서 먼 쪽으로 정수 반올림한다
  static BigInt? changePercent(double? closeAtTime, int? currentPrice) {
    if (closeAtTime == null || closeAtTime <= 0 || currentPrice == null || currentPrice <= 0) return null;
    final historical = Decimal.parse(closeAtTime.toString());
    return ((Decimal.fromInt(currentPrice) - historical) * Decimal.fromInt(100) / historical).round();
  }

  /// [wallets]는 고른 지갑만. 보유량은 기간 밖 거래까지 모두 더해 구한다.
  /// [closeStatusOn]은 기간 마지막 날의 종가가 없을 때 그 이유를 묻는다. 없으면 불러오지 못한 것으로 친다.
  /// [ownedAddresses]를 주면 기간 안 거래의 주소 칸을 채우고(지갑마다 한 번만 묻는다), 같은 계정의 지갑들이
  /// 다르게 적은 거래를 다시 계산한다. [addressColumn]이 false면 주소 칸은 비운다.
  factory TransactionReport.build({
    required List<ReportWalletInput> wallets,
    required ReportPeriod period,
    required FiatCode fiat,
    required DateTime now,
    required int? currentPrice,
    required HistoricalCloseLookup closeOn,
    CloseStatus Function(FiatCode fiat, int utcDay)? closeStatusOn,
    Set<String> Function(int walletId, Set<String> addresses)? ownedAddresses,
    bool addressColumn = true,
  }) {
    final today = utcDay(now);
    final todayLocal = _dayOnly(now);

    wallets = _mergeSameAccounts(wallets, ownedAddresses);
    final addressLookup = addressColumn ? ownedAddresses : null;

    /// 거래 상세와 같은 규칙: 승인 대기, 블록 시각이 확실하지 않은 거래, 오늘(UTC) 거래,
    /// 그날 종가가 없는 날은 당시 가치를 내지 않는다
    double? closeFor(TransactionRecord tx) {
      if (tx.blockHeight <= 0 || !tx.hasVerifiedBlockTime) return null;
      final day = utcDay(tx.timestamp);
      return day >= today ? null : closeOn(fiat, day);
    }

    ReportRowType typeOf(TransactionRecord tx) => switch (tx.transactionType) {
      TransactionType.received => ReportRowType.received,
      TransactionType.sent => ReportRowType.sent,
      TransactionType.self => ReportRowType.internal,
      TransactionType.unknown => tx.amount < 0 ? ReportRowType.sent : ReportRowType.received,
    };

    final byTxid = <String, List<_Leg>>{};
    for (final wallet in wallets) {
      for (final tx in wallet.transactions) {
        byTxid.putIfAbsent(tx.transactionHash, () => []).add((wallet: wallet, tx: tx));
      }
    }

    // 거래 하나가 한 줄. 고른 지갑 여럿이 한 거래에 끼어 있으면 지갑들의 증감을 합쳐 바깥과 오간 양만 남기고,
    // 수수료는 한 번만 센다. 줄의 시각은 하나로 맞춰 표, 기간, 보유량이 같은 시각을 쓴다.
    final entries = <_Entry>[];
    for (final legs in byTxid.values) {
      // 한쪽이라도 블록 시각이 확인됐으면 그 시각이 이 거래의 시각이다. 아니면 가장 먼저 본 시각
      final confirmed = legs.where((l) => l.tx.hasVerifiedBlockTime).firstOrNull;
      final time =
          confirmed?.tx.timestamp.toLocal() ??
          legs.map((l) => l.tx.timestamp.toLocal()).reduce((a, b) => a.isBefore(b) ? a : b);
      final senders = legs.where((l) => typeOf(l.tx) != ReportRowType.received).toList();
      if (legs.length == 1 || senders.isEmpty) {
        // 지갑 하나의 거래, 또는 바깥에서 여러 지갑이 각각 받은 거래
        for (final leg in legs) {
          final type = typeOf(leg.tx);
          entries.add(
            _Entry(
              time: time,
              legs: [leg],
              type: type,
              amount: leg.tx.amount,
              net: leg.tx.amount,
              fee: type == ReportRowType.received ? null : leg.tx.fee,
              feeSource: leg.tx,
              label: leg.wallet.name,
              receivers: [leg],
            ),
          );
        }
        continue;
      }
      final receivers = legs.where((l) => typeOf(l.tx) == ReportRowType.received).toList();
      final net = legs.fold<int>(0, (sum, l) => sum + l.tx.amount);
      final fee = senders.first.tx.fee;
      final names = senders.map((l) => l.wallet.name).join(', ');
      if (receivers.isNotEmpty && net == -fee) {
        entries.add(
          _Entry(
            time: time,
            legs: legs,
            type: ReportRowType.internal,
            amount: receivers.fold<int>(0, (sum, l) => sum + l.tx.amount),
            net: net,
            fee: fee,
            feeSource: senders.first.tx,
            label: '$names → ${receivers.map((l) => l.wallet.name).join(', ')}',
            receivers: receivers,
          ),
        );
      } else {
        // 일부는 바깥으로 나갔다(또는 드물게 바깥에서 더 들어왔다). 내 지갑끼리 오간 몫은 상쇄된다
        entries.add(
          _Entry(
            time: time,
            legs: legs,
            type: net < 0 ? ReportRowType.sent : ReportRowType.received,
            amount: net,
            net: net,
            fee: net < 0 ? fee : null,
            feeSource: senders.first.tx,
            label: names,
            receivers: legs,
          ),
        );
      }
    }
    entries.sort((a, b) {
      final byTime = a.time.compareTo(b.time);
      return byTime != 0 ? byTime : a.legs.first.tx.transactionHash.compareTo(b.legs.first.tx.transactionHash);
    });

    final end = period.end;
    final start =
        period.start ?? (entries.isEmpty ? end : _dayOnly(entries.first.time.isAfter(end) ? end : entries.first.time));
    final inPeriod = entries.where((e) => period.contains(e.time)).toList();

    // 주소 칸: 기간 안 거래의 출력 주소만 모아 지갑마다 한 번에 묻는다
    final owned = <int, Set<String>>{};
    if (addressLookup != null) {
      final asked = <int, Set<String>>{};
      for (final entry in inPeriod) {
        for (final leg in entry.legs) {
          asked.putIfAbsent(leg.wallet.id, () => {}).addAll(leg.tx.outputAddressList.map((o) => o.address));
        }
      }
      // 같은 계정의 지갑을 합친 경우 합친 지갑 모두에게 묻는다(한쪽만 그 주소까지 동기화했을 수 있다)
      final members = {for (final wallet in wallets) wallet.id: wallet.memberIds};
      asked.forEach(
        (walletId, addresses) =>
            owned[walletId] = {for (final id in members[walletId]!) ...addressLookup(id, addresses)},
      );
    }

    final rows = <ReportRow>[];
    for (final entry in inPeriod) {
      final tx = entry.legs.firstWhere((l) => l.tx.hasVerifiedBlockTime, orElse: () => entry.legs.first).tx;
      final close = closeFor(tx);
      // 메모는 지갑마다 따로 모은다(이름이 같은 지갑의 메모가 서로 덮이지 않게)
      final memos = <(String label, String memo)>[
        for (final leg in entry.legs)
          ...leg.wallet.memosByTxid?[tx.transactionHash] ??
              [if ((leg.tx.memo ?? '').isNotEmpty) (leg.wallet.name, leg.tx.memo!)],
      ];
      final memoTexts = memos.map((m) => m.$2).toSet();
      final outputs = tx.outputAddressList.map((o) => o.address).toSet();
      final mine = <String>{for (final leg in entry.legs) ...?owned[leg.wallet.id]};
      final received = <String>{for (final leg in entry.receivers) ...?owned[leg.wallet.id]};
      rows.add(
        ReportRow(
          time: entry.time,
          walletIds: [for (final leg in entry.legs) ...leg.wallet.memberIds],
          walletLabel: entry.label,
          type: entry.type,
          amount: entry.amount,
          net: entry.net,
          fee: entry.fee,
          // 지갑마다 메모가 다르면 어느 지갑의 메모인지 붙여 모두 남긴다
          memo:
              memoTexts.length <= 1 ? (memoTexts.firstOrNull ?? '') : memos.map((m) => '${m.$1}: ${m.$2}').join(' / '),
          tags: {for (final leg in entry.legs) ...?leg.wallet.tagsByTxid[tx.transactionHash]}.toList(),
          address:
              addressLookup == null
                  ? ''
                  : (entry.type == ReportRowType.sent ? outputs.difference(mine) : outputs.intersection(received)).join(
                    ' ',
                  ),
          txid: tx.transactionHash,
          blockHeight: tx.blockHeight,
          valueAtTime: fiatValue(entry.amount.abs(), close),
          closeAtTime: close,
          feeVSize: entry.fee == null ? null : entry.feeSource.vSize,
          hasVerifiedBlockTime: tx.hasVerifiedBlockTime,
        ),
      );
    }

    final totals = ReportTotals(rows);

    // 달 구간: 12개를 넘지 않게 여러 달을 묶는다
    final monthCount = (end.year - start.year) * 12 + end.month - start.month + 1;
    final step = math.max(1, (monthCount / 12).ceil());
    final bucketEnds = <DateTime>[];
    for (var m = DateTime(end.year, end.month); bucketEnds.length < 12; m = DateTime(m.year, m.month - step)) {
      final last = DateTime(m.year, m.month + 1, 0);
      bucketEnds.insert(0, last.isAfter(end) ? end : last);
      if (!DateTime(m.year, m.month - step + 1).isAfter(start)) break;
    }

    /// 오늘(현지)이 든 구간은 현재가, 지난 구간은 그 날짜의 종가
    int? valueAt(DateTime day, int holdings) => fiatValue(
      holdings,
      !day.isBefore(todayLocal) ? currentPrice : closeOn(fiat, utcDay(DateTime.utc(day.year, day.month, day.day))),
    );

    /// [records]의 증감을 날짜순으로 더해 [days]의 끝마다 보유량을 구한다
    List<int> holdingsAt(Iterable<(DateTime, int)> records, List<DateTime> days) {
      final sorted = records.toList()..sort((a, b) => a.$1.compareTo(b.$1));
      final result = <int>[];
      var sum = 0, index = 0;
      for (final day in days) {
        final limit = DateTime(day.year, day.month, day.day + 1);
        while (index < sorted.length && sorted[index].$1.isBefore(limit)) {
          sum += sorted[index++].$2;
        }
        result.add(sum);
      }
      return result;
    }

    final dayBeforeStart = DateTime(start.year, start.month, start.day - 1);
    final points = [dayBeforeStart, ...bucketEnds];
    // 표와 같은 줄(같은 시각, 같은 순변화)로 보유량을 구한다
    final total = holdingsAt(entries.map((e) => (e.time, e.net)), points);
    // 지갑 전체로 보면 처음부터일 때 시작 보유량은 0
    final startHoldings = period.start == null ? 0 : total.first;

    final buckets = <ReportBucket>[];
    for (var i = 0; i < bucketEnds.length; i++) {
      final from =
          i == 0 ? start : DateTime(bucketEnds[i - 1].year, bucketEnds[i - 1].month, bucketEnds[i - 1].day + 1);
      final to = DateTime(bucketEnds[i].year, bucketEnds[i].month, bucketEnds[i].day + 1);
      var inflow = 0, outflow = 0;
      for (final r in rows) {
        if (r.time.isBefore(from) || !r.time.isBefore(to)) continue;
        // 나간 양에는 수수료가 들어간다. 내 지갑끼리 옮긴 거래는 수수료만 나갔다
        r.net >= 0 ? inflow += r.net : outflow -= r.net;
      }
      buckets.add(
        ReportBucket(
          end: bucketEnds[i],
          inflow: inflow,
          outflow: outflow,
          holdings: total[i + 1],
          value: valueAt(bucketEnds[i], total[i + 1]),
        ),
      );
    }

    final sections = <ReportWalletSection>[];
    for (final wallet in wallets) {
      final trend = holdingsAt(
        entries.expand((e) => e.legs.where((l) => l.wallet == wallet).map((l) => (e.time, l.tx.amount))),
        points,
      );
      final bySize = List.filled(4, 0), byAge = List.filled(4, 0);
      final tagCounts = <String, int>{};
      var untagged = 0;
      for (final utxo in wallet.utxos) {
        bySize[utxo.amount < 100000
            ? 0
            : utxo.amount < 1000000
            ? 1
            : utxo.amount < 10000000
            ? 2
            : 3]++;
        final days = now.difference(utxo.time).inDays;
        byAge[days < 30
            ? 0
            : days < 182
            ? 1
            : days < 365
            ? 2
            : 3]++;
        if (utxo.tags.isEmpty) untagged++;
        for (final tag in utxo.tags) {
          tagCounts[tag] = (tagCounts[tag] ?? 0) + 1;
        }
      }
      final byTag =
          tagCounts.entries.map((e) => ReportUtxoGroup(e.key, e.value)).toList()
            ..sort((a, b) => b.count != a.count ? b.count.compareTo(a.count) : a.label.compareTo(b.label));
      sections.add(
        ReportWalletSection(
          name: wallet.name,
          kind: wallet.kind,
          startHoldings: period.start == null ? 0 : trend.first,
          endHoldings: trend.last,
          value: fiatValue(trend.last, currentPrice),
          trend: trend.sublist(1),
          utxoCount: wallet.utxos.length,
          bySize: bySize,
          byAge: byAge,
          byTag: byTag,
          untaggedCount: untagged,
        ),
      );
    }

    final years = ReportYear.list(
      rows: rows,
      start: start,
      end: end,
      startHoldings: startHoldings,
      today: today,
      closeOn: (day) => closeOn(fiat, day),
    );
    // 기간 마지막 날의 종가는 UTC 날짜로 찾는다(연도 줄과 같다)
    final endDay = utcDay(DateTime.utc(end.year, end.month, end.day));
    final missing = endDay >= today ? CloseStatus.awaitingClose : closeStatusOn?.call(fiat, endDay);

    return TransactionReport(
      start: start,
      end: end,
      fiat: fiat,
      currentPrice: currentPrice,
      rows: rows,
      walletNames: wallets.map((w) => w.name).toList(),
      received: totals.received,
      sent: totals.sent,
      fees: totals.fees,
      receivedValue: totals.receivedValue,
      sentValue: totals.sentValue,
      feeValue: totals.feeValue,
      missingValueCount: totals.missing,
      startHoldings: startHoldings,
      endHoldings: total.last,
      buckets: buckets,
      bucketMonths: step,
      wallets: sections,
      years: years,
      endsToday: !end.isBefore(todayLocal),
      endCloseStatus:
          years.last.close != null
              ? CloseStatus.available
              : missing == null || missing == CloseStatus.available
              ? CloseStatus.unavailable
              : missing,
    );
  }
}

typedef _Leg = ({ReportWalletInput wallet, TransactionRecord tx});

/// 같은 계정을 가리키는 지갑들(핫월렛과 그 보기 전용 지갑)을 한 지갑으로 합친다.
/// 거래는 txid로 맞춰 한 번만 세고(어느 지갑이 먼저 오든, 한쪽이 덜 동기화됐든 결과가 같다),
/// 메모와 태그는 양쪽 것을 모두 남긴다. 계정이 다른 지갑은 그대로 둔다.
List<ReportWalletInput> _mergeSameAccounts(
  List<ReportWalletInput> wallets,
  Set<String> Function(int walletId, Set<String> addresses)? ownedAddresses,
) {
  final byAccount = <String, List<ReportWalletInput>>{};
  for (final wallet in wallets) {
    byAccount.putIfAbsent(wallet.accountKey, () => []).add(wallet);
  }
  return [
    for (final members in byAccount.values)
      if (members.length == 1)
        members.single
      else
        () {
          final sorted = [...members]..sort((a, b) => a.id.compareTo(b.id));
          final records = <String, TransactionRecord>{};
          final memos = <String, List<(String, String)>>{};
          // 메모가 어느 지갑 것인지 알리는 이름. 이름이 같으면 지갑 종류로, 그것도 같으면 번호로 가른다
          final sameNames = sorted.map((m) => m.name).toSet().length < sorted.length;
          final sameKinds = sorted.map((m) => m.kind).toSet().length < sorted.length;
          String labelOf(ReportWalletInput m) =>
              !sameNames
                  ? m.name
                  : !sameKinds
                  ? '${m.name} (${m.kind})'
                  : '${m.name} (${sorted.indexOf(m) + 1})';
          final tags = <String, Set<String>>{};
          // 가장 최근까지 동기화한 지갑부터 센다(확정된 거래를 더 많이 아는 쪽, 같으면 확정된 블록이 더 높은 쪽,
          // 그다음 거래를 더 많이 아는 쪽, 그래도 같으면 번호 순)
          (int, int, int) freshness(ReportWalletInput m) => (
            m.transactions.where((tx) => tx.blockHeight > 0).length,
            m.transactions.fold(0, (height, tx) => math.max(height, tx.blockHeight)),
            m.transactions.length,
          );
          int byFreshness(ReportWalletInput a, ReportWalletInput b) {
            final (fa, fb) = (freshness(a), freshness(b));
            if (fa.$1 != fb.$1) return fb.$1.compareTo(fa.$1);
            if (fa.$2 != fb.$2) return fb.$2.compareTo(fa.$2);
            if (fa.$3 != fb.$3) return fb.$3.compareTo(fa.$3);
            return a.id.compareTo(b.id);
          }

          final freshest = [...sorted]..sort(byFreshness);
          // 같은 거래의 기록 가운데 블록 시각이 확인된 것, 그다음 확정된 것을 쓴다. 같으면 더 최근까지 동기화한
          // 지갑의 기록을 쓴다: 주소를 덜 훑은 지갑은 자기 잔돈을 몰라 같은 거래를 다른 금액으로 적을 수 있다
          int rank(TransactionRecord r) =>
              r.hasVerifiedBlockTime
                  ? 2
                  : r.blockHeight > 0
                  ? 1
                  : 0;
          for (final member in freshest) {
            for (final tx in member.transactions) {
              final known = records[tx.transactionHash];
              if (known == null || rank(tx) > rank(known)) records[tx.transactionHash] = tx;
            }
          }
          // 지갑마다 금액이나 유형을 다르게 적은 거래는 고르지 않고 다시 계산한다. 주소를 덜 훑은 지갑은 자기
          // 잔돈을 모르고, 이전 거래 조회에 실패한 지갑은 입력을 몰라 출금을 받기로 적는다. 입력은 입력을 가장
          // 많이 아는 기록의 것을 쓰고(같으면 위의 순서), 어느 지갑이든 소유한 주소는 우리 것으로 본다.
          // 입력을 아는 기록이 하나도 없으면 위에서 고른 기록을 그대로 쓴다
          if (ownedAddresses != null) {
            int known(TransactionRecord r) => r.inputAddressList.where((i) => i.address.isNotEmpty).length;
            final sources = <String, TransactionRecord>{};
            final differing = <String>{};
            for (final member in freshest) {
              for (final tx in member.transactions) {
                final txid = tx.transactionHash, picked = records[txid]!, source = sources[txid];
                if (tx.amount != picked.amount || tx.transactionType != picked.transactionType) differing.add(txid);
                if (source == null ||
                    known(tx) > known(source) ||
                    known(tx) == known(source) && rank(tx) > rank(source)) {
                  sources[txid] = tx;
                }
              }
            }
            sources.removeWhere((txid, source) => !differing.contains(txid) || known(source) == 0);
            final asked = {
              for (final source in sources.values)
                for (final a in [...source.inputAddressList, ...source.outputAddressList])
                  if (a.address.isNotEmpty) a.address,
            };
            final mine = {
              if (asked.isNotEmpty)
                for (final member in sorted) ...ownedAddresses(member.id, asked),
            };
            sources.forEach((txid, source) {
              int ours(List<TransactionAddress> list) =>
                  list.where((a) => mine.contains(a.address)).fold(0, (sum, a) => sum + a.amount);
              final spends = source.inputAddressList.any((a) => mine.contains(a.address));
              final picked = records[txid]!;
              records[txid] = TransactionRecord(
                txid,
                picked.timestamp,
                picked.blockHeight,
                !spends
                    ? TransactionType.received
                    : source.outputAddressList.every((a) => mine.contains(a.address))
                    ? TransactionType.self
                    : TransactionType.sent,
                picked.memo,
                ours(source.outputAddressList) - ours(source.inputAddressList),
                spends ? source.fee : 0,
                source.inputAddressList,
                source.outputAddressList,
                source.vSize,
                picked.createdAt,
                hasVerifiedBlockTime: picked.hasVerifiedBlockTime,
                rbfHistoryList: picked.rbfHistoryList,
                cpfpHistory: picked.cpfpHistory,
              );
            });
          }
          for (final member in sorted) {
            for (final tx in member.transactions) {
              final txid = tx.transactionHash;
              if ((tx.memo ?? '').isNotEmpty) memos.putIfAbsent(txid, () => []).add((labelOf(member), tx.memo!));
            }
            member.tagsByTxid.forEach((txid, names) => tags.putIfAbsent(txid, () => {}).addAll(names));
          }
          // UTXO는 목록의 합(승인 대기 지출이 쓰는 출력은 빼고)이 합친 거래 기록의 잔액과 맞는 지갑 가운데 가장
          // 최근까지 동기화한 지갑의 것을 쓴다. 조회가 실패했거나 주소를 덜 훑어 빠진 목록, 지출을 모르고 쓴 출력을
          // 들고 있는 목록은 합이 어긋난다. 맞는 지갑이 없으면 가장 최근까지 동기화한 지갑의 목록을 쓴다
          final balance = records.values.fold(0, (sum, tx) => sum + tx.amount);
          bool matches(ReportWalletInput m) =>
              m.utxos.where((u) => !u.spending).fold(0, (sum, u) => sum + u.amount) == balance;
          final latest = freshest.firstWhere(matches, orElse: () => freshest.first);
          final utxos = latest.utxos;
          return ReportWalletInput(
            id: sorted.first.id,
            name: sorted.map((m) => m.name).join(' / '),
            kind: sorted.map((m) => m.kind).toSet().join(' / '),
            accountKey: sorted.first.accountKey,
            transactions: records.values.toList(),
            utxos: utxos,
            tagsByTxid: tags.map((txid, names) => MapEntry(txid, names.toList())),
            memosByTxid: memos,
            mergedIds: [for (final m in sorted) m.id],
          );
        }(),
  ];
}

/// 리포트 한 줄이 될 거래(기간으로 거르기 전)
class _Entry {
  const _Entry({
    required this.time,
    required this.legs,
    required this.type,
    required this.amount,
    required this.net,
    required this.fee,
    required this.feeSource,
    required this.label,
    required this.receivers,
  });

  final DateTime time;
  final List<_Leg> legs;
  final ReportRowType type;
  final int amount, net;
  final int? fee;

  /// 수수료를 읽은 기록(보낸 쪽). 수수료율의 거래 크기도 여기서 읽는다
  final TransactionRecord feeSource;
  final String label;

  /// 받은 쪽 지갑(주소 칸에 쓴다)
  final List<_Leg> receivers;
}

/// 리포트 안전 쪽에 싣는 값. 숫자와 날짜뿐이고 키·복구 문구·주소는 받지 않는다
class ReportSafety {
  const ReportSafety({
    this.score,
    this.evaluatedAt,
    this.rescueDestinationCount = 0,
    this.rescueReadyCount = 0,
    this.yubikeyOn = false,
    this.yubikeySince,
    this.yubikeyCount = 0,
    this.checks = const [],
  });

  /// 지금 점수. 점수가 없으면 null
  final int? score;
  final DateTime? evaluatedAt;
  final int rescueDestinationCount;
  final int rescueReadyCount;
  final bool yubikeyOn;
  final DateTime? yubikeySince;
  final int yubikeyCount;
  final List<({String name, bool passed})> checks;
}
