import 'dart:math' as math;

import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/services/home/activity_detail_math.dart';
import 'package:coconut_wallet/services/home/hodl_ledger.dart';

/// Splits the scoped ledger's principal into external payments and movements
/// across the selection. Fees remain entirely in [HodlLedger.fees].
class HodlHistory {
  final _transfers = <(String, int), ({String sender, String receiver, int sats})>{};
  late final int incoming;
  late final int outgoing;
  late final int moved;
  late final bool hasTransfers;

  HodlHistory(
    HodlLedger ledger,
    List<ActivityEntry> allEntries,
    Map<int, List<TransactionRecord>> records,
    Map<int, String> names,
  ) {
    final hashes = {for (final row in ledger.rows) row.tx.transactionHash};
    final own = {
      for (final e in allEntries)
        if ((e.kind == ActivityKind.internalTransfer || e.internalShare > 0) && hashes.contains(e.tx.transactionHash))
          e.tx.transactionHash: e,
    };
    // ActivityDetailMath collapses the receiving copies into the sender's row.
    // Recover their exact principal and names once, including multi-output sends.
    final receipts = <String, Map<int, int>>{};
    if (own.isNotEmpty) {
      for (final wallet in records.entries) {
        for (final tx in wallet.value) {
          if (tx.transactionType != TransactionType.received || !own.containsKey(tx.transactionHash)) {
            continue;
          }
          (receipts[tx.transactionHash] ??= {})[wallet.key] = tx.amount.abs();
        }
      }
    }

    int movedIn = 0, movedOut = 0;
    for (final e in ledger.rows) {
      final hash = e.tx.transactionHash;
      final whole = own[hash];
      if (whole == null || e.kind == ActivityKind.organized) continue;
      final key = (hash, e.walletId);
      if (e.kind == ActivityKind.received) {
        movedIn += e.sats;
        _transfers[key] = (sender: whole.walletName, receiver: e.walletName, sats: e.sats);
        continue;
      }

      // Keep a mixed batch classified as a send. Only the share going to
      // unselected wallets is still part of the scoped ledger's sent amount.
      if (whole.kind == ActivityKind.sent) {
        movedOut += whole.internalShare - e.internalShare;
        continue;
      }
      if (e.kind == ActivityKind.sent) {
        movedOut += math.max(0, e.sats - math.max(0, e.tx.fee));
      }
      final recipients = receipts[hash];
      if (recipients == null) continue;
      _transfers[key] = (
        sender: e.walletName,
        receiver: recipients.keys.map((id) => names[id]!).join(', '),
        sats: recipients.values.fold<int>(0, (sum, value) => sum + value),
      );
    }
    incoming = ledger.received - movedIn;
    outgoing = ledger.sent - movedOut;
    moved = movedIn - movedOut;
    hasTransfers = own.isNotEmpty;
  }

  ({String sender, String receiver, int sats})? transfer(ActivityEntry e) =>
      _transfers[(e.tx.transactionHash, e.walletId)];
}
