import 'dart:math' as math;
import 'package:coconut_wallet/services/home/activity_detail_math.dart';

/// Signed changes within the selected wallet boundary. Sent records already include fees.
class HodlLedger {
  final List<ActivityEntry> rows;
  final int closing;
  final DateTime start;
  int received = 0, sent = 0, fees = 0, count = 0, transfers = 0;
  bool unknownFee = false;
  int get net => received - sent - fees;
  int get opening => closing - net;

  HodlLedger(Iterable<ActivityEntry> history, this.start, DateTime end, int current)
    : rows = history.where((e) => !e.isPending && !e.time.isBefore(start) && e.time.isBefore(end)).toList(),
      closing =
          current - history.where((e) => !e.isPending && !e.time.isBefore(end)).fold<int>(0, (v, e) => v + delta(e)) {
    for (final e in rows) {
      final d = delta(e);
      if (e.kind == ActivityKind.received) {
        received += d;
        count++;
        continue;
      }
      if (e.isFeeUnknown) unknownFee = true;
      final fee = e.kind == ActivityKind.sent ? math.min(math.max(0, e.tx.fee), math.max(0, -d)) : -d;
      fees += fee;
      sent += -d - fee;
      if (e.kind == ActivityKind.internalTransfer) transfers++;
    }
  }
  static int delta(ActivityEntry e) => switch (e.kind) {
    ActivityKind.received => e.sats,
    ActivityKind.sent => -e.sats,
    ActivityKind.internalTransfer => -math.max(0, e.tx.fee),
    ActivityKind.organized => e.tx.amount,
  };
  List<int> series(int days) {
    final changes = List.filled(days, 0);
    for (final e in rows) {
      final i =
          DateTime.utc(
            e.time.year,
            e.time.month,
            e.time.day,
          ).difference(DateTime.utc(start.year, start.month, start.day)).inDays;
      if (i >= 0 && i < days) changes[i] += delta(e);
    }
    var balance = opening;
    return [for (final d in changes) balance += d];
  }
}
