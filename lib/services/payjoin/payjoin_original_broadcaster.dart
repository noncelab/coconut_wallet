import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/utils/result.dart';

/// 중단된 페이조인 보내기에서 처음 서명한 거래를 보낸다
class PayjoinOriginalBroadcaster {
  PayjoinOriginalBroadcaster({
    required Future<Result<String>> Function(Transaction tx, int walletId) broadcast,
    required Future<bool> Function(String txHash) isOnNode,
    required Future<void> Function(int walletId, Transaction tx) markInputsOutgoing,
  }) : _broadcast = broadcast,
       _isOnNode = isOnNode,
       _markInputsOutgoing = markInputsOutgoing;

  final Future<Result<String>> Function(Transaction tx, int walletId) _broadcast;
  final Future<bool> Function(String txHash) _isOnNode;
  final Future<void> Function(int walletId, Transaction tx) _markInputsOutgoing;

  /// 노드에 올라갔으면 true, 받는 사람이 먼저 보낸 경우도 포함
  Future<bool> send(Transaction original, {required int walletId}) async {
    final result = await _broadcast(original, walletId);
    final sent = result.isSuccess || await _isOnNode(original.transactionHash);
    if (!sent) {
      Logger.error('Payjoin Original ${original.transactionHash} not sent: ${result.error.message}');
      return false;
    }
    await _markInputsOutgoing(walletId, original);
    return true;
  }
}
