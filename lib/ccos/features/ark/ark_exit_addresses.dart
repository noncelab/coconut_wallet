import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/model/wallet/wallet_address.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/shared_preference/pending_receive_addresses.dart';

/// 출금 받는 주소와 수수료 반환 주소를 받을 예정으로 남김. 같은 지갑이면 서로 다른 주소
Future<({WalletAddress receive, WalletAddress feeReturn})> reserveArkExitAddresses(
  WalletProvider wallets, {
  required int destinationId,
  required int feeWalletId,
  PendingReceiveAddresses? pending,
}) async {
  final store = pending ?? PendingReceiveAddresses();
  final receive = wallets.getReceiveAddress(destinationId);
  await store.add(
    PendingReceiveAddress(
      walletId: destinationId,
      address: receive.address,
      index: receive.index,
      reason: PendingReceiveReason.arkExit,
    ),
  );
  final feeReturn = wallets.getReceiveAddress(feeWalletId);
  await store.add(
    PendingReceiveAddress(
      walletId: feeWalletId,
      address: feeReturn.address,
      index: feeReturn.index,
      reason: PendingReceiveReason.arkExitFeeReturn,
    ),
  );
  return (receive: receive, feeReturn: feeReturn);
}

/// 출금이 더 받을 거래가 없는 주소를 받을 예정 목록에서 뺌
Future<void> releaseArkExitAddresses(ArkExitSession session, {PendingReceiveAddresses? pending}) async {
  final store = pending ?? PendingReceiveAddresses();
  final released = {
    if (session.phase == ArkExitPhase.failed || session.isSettled) session.destination,
    if (session.isSettled && session.feeReturnAddress != null) session.feeReturnAddress!,
  };
  if (released.isEmpty) return;
  await store.removeWhere((entry) => released.contains(entry.address));
}

/// 시작하지 못한 출금이 남긴 주소를 되돌림
Future<void> releaseUnstartedArkExitAddresses(List<String> addresses, {PendingReceiveAddresses? pending}) =>
    (pending ?? PendingReceiveAddresses()).removeWhere((entry) => addresses.contains(entry.address));
