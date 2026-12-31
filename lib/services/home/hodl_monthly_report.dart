import 'package:coconut_wallet/services/home/activity_detail_math.dart';
import 'package:coconut_wallet/services/home/hodl_history.dart';
import 'package:coconut_wallet/services/home/hodl_ledger.dart';

/// 선택한 지갑의 당월 확정 거래와 직전 세 달의 외부 입금을 비교한다.
class HodlMonthlyReport {
  final int received;
  late final int count;
  final int sent;
  final int fees;
  final int moved;
  final bool hasMoves;
  late final List<int> deposits;
  late final int average;
  late final int? flowKrw;
  late final int? marketKrw;
  late final int? totalKrw;

  HodlMonthlyReport({
    required HodlLedger ledger,
    required HodlHistory source,
    required List<ActivityEntry> history,
    required List<ActivityEntry> allEntries,
    required int? Function(DateTime) price,
    required DateTime today,
  }) : received = source.incoming,
       sent = source.outgoing,
       fees = ledger.fees,
       moved = source.moved,
       hasMoves = source.hasTransfers {
    assert(received - sent - fees + moved == ledger.net);
    count = ledger.rows.where((e) => e.kind == ActivityKind.received && source.transfer(e) == null).length;

    // 선택 밖의 내 지갑이 보낸 거래는 받는 지갑만 조회해도 외부 입금에 포함하지 않는다.
    final start = ledger.start;
    final first = DateTime(start.year, start.month - 3);
    final external = {
      for (final e in allEntries)
        if (e.kind == ActivityKind.received && !e.isPending && !e.time.isBefore(first) && e.time.isBefore(start))
          e.tx.transactionHash,
    };
    final previous = [0, 0, 0];
    for (final e in history) {
      if (e.isPending || e.kind != ActivityKind.received || !external.contains(e.tx.transactionHash)) continue;
      final date = e.time;
      final index = (date.year - first.year) * 12 + date.month - first.month;
      if (index >= 0 && index < 3) previous[index] += e.sats;
    }
    deposits = List.unmodifiable([...previous, received]);
    average = (previous[0] + previous[1] + previous[2] + 1) ~/ 3;

    // 같은 날의 시세는 공유하되 원 단위 반올림은 각 거래마다 따로 한다.
    final rates = <DateTime, int?>{};
    BigInt? won(int sats, DateTime date) {
      final day = DateTime(date.year, date.month, date.day);
      final rate = rates.putIfAbsent(day, () => price(day));
      if (rate == null || rate <= 0) return null;
      final scaled = BigInt.from(sats) * BigInt.from(rate);
      final rounded = (scaled.abs() + _halfBtc) ~/ _satsPerBtc;
      return scaled.isNegative ? -rounded : rounded;
    }

    BigInt? sumFlows() {
      var sum = BigInt.zero;
      for (final e in ledger.rows) {
        final value = won(HodlLedger.delta(e), e.time);
        if (value == null) return null;
        sum += value;
      }
      return sum;
    }

    // 기초·기말 시세와 거래일 시세는 독립적으로 누락될 수 있다.
    final opening = won(ledger.opening, DateTime(start.year, start.month, 0));
    final closing = won(ledger.closing, today);
    final total = opening == null || closing == null ? null : closing - opening;
    final flow = sumFlows();
    totalKrw = _asInt(total);
    flowKrw = _asInt(flow);
    marketKrw = total == null || flow == null ? null : _asInt(total - flow);
  }

  static final _satsPerBtc = BigInt.from(100000000);
  static final _halfBtc = BigInt.from(50000000);

  // BigInt.toInt는 표현 범위를 넘으면 최댓값 또는 최솟값으로 잘라낸다.
  static int? _asInt(BigInt? value) => value != null && value.isValidInt ? value.toInt() : null;
}
