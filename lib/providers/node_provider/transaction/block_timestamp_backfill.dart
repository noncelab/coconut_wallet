import 'dart:async';

import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/repository/realm/transaction_repository.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:flutter/foundation.dart';

/// Wallet sync supplies missing header times. Opening a transaction only observes progress.
class BlockTimestampBackfill extends ChangeNotifier {
  BlockTimestampBackfill(
    this._transactions,
    this._node,
    this._entitlement, {
    required bool mainnet,
    required Set<int> Function() walletIds,
  }) : _mainnet = mainnet,
       _walletIds = walletIds {
    _sync = _node.syncStateStream.listen((_) => _schedule());
    _entitlement.state.addListener(_schedule);
    _schedule();
  }

  final TransactionRepository _transactions;
  final NodeProvider _node;
  final EntitlementService _entitlement;
  final bool _mainnet;
  final Set<int> Function() _walletIds;
  late final StreamSubscription<NodeSyncState> _sync;
  Set<int> _pending = {};
  bool _running = false;
  bool _disposed = false;

  bool get _active => !_disposed && _mainnet && _entitlement.showsPremium && _entitlement.state.value.isActive;
  bool isPending(int height) => _pending.contains(height);

  Future<void> _schedule() async {
    if (_disposed) return;
    if (!_active || (!_node.isConnected && !_node.isInitializing)) {
      _clearPending();
      return;
    }
    try {
      final count = _pending.length;
      _pending.addAll(_transactions.missingBlockTimestampHeights(_walletIds()));
      if (_pending.length != count) notifyListeners();
      if (!_running && _pending.isNotEmpty && _node.isConnected) await _fetch();
    } catch (error) {
      _clearPending();
      Logger.warning('Block timestamp backfill failed (${error.runtimeType})');
    }
  }

  void _clearPending() {
    if (_pending.isEmpty) return;
    _pending = {};
    if (!_disposed) notifyListeners();
  }

  Future<void> _fetch() async {
    _running = true;
    try {
      while (_active && _node.isConnected && _pending.isNotEmpty) {
        final pending = _pending;
        final batch = pending.take(50).toSet();
        final missing = _transactions.missingBlockTimestampHeights(_walletIds(), heights: batch);
        if (missing.isNotEmpty) {
          final result = await _node.fetchBlocksByHeight(missing);
          // The connection or entitlement may have been lost and restored during this request.
          if (!identical(pending, _pending)) continue;
          if (!_active || !_node.isConnected || result.isFailure) break;
          await _transactions.backfillBlockTimestamps(result.value, _walletIds());
          // The write can wait for Realm's lock; a reconnect meanwhile re-queued what this batch did not write.
          if (!identical(pending, _pending)) continue;
        }
        _pending.removeAll(batch);
        notifyListeners();
      }
    } finally {
      _running = false;
      _clearPending();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _sync.cancel();
    _entitlement.state.removeListener(_schedule);
    super.dispose();
  }
}
