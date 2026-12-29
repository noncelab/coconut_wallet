import 'package:bark_bitcoin/bark_bitcoin.dart' as bark;

/// 아크 지갑 잔액(sats)
class ArkBalance {
  const ArkBalance({
    required this.spendable,
    required this.pendingInRound,
    required this.pendingBoard,
    required this.pendingExit,
    required this.pendingLightningSend,
    required this.claimableLightningReceive,
    this.needsRefresh = 0,
    this.pendingArkoorSend = 0,
    this.pendingOffboard = 0,
  });

  static const zero = ArkBalance(
    spendable: 0,
    pendingInRound: 0,
    pendingBoard: 0,
    pendingExit: 0,
    pendingLightningSend: 0,
    claimableLightningReceive: 0,
  );

  factory ArkBalance.fromBark(bark.Balance balance) => ArkBalance(
    spendable: balance.spendableSats,
    pendingInRound: balance.pendingInRoundSats,
    pendingBoard: balance.pendingBoardSats,
    pendingExit: balance.pendingExitSats,
    pendingLightningSend: balance.pendingLightningSendSats,
    claimableLightningReceive: balance.claimableLightningReceiveSats,
    needsRefresh: balance.needsRefreshSats,
    pendingArkoorSend: balance.pendingArkoorSendSats,
    pendingOffboard: balance.pendingOffboardSats,
  );

  final int spendable;
  final int pendingInRound;
  final int pendingBoard;
  final int pendingExit;
  final int pendingLightningSend;
  final int claimableLightningReceive;

  /// 만료되어 보낼 수 없고 갱신해야 쓸 수 있는 금액
  final int needsRefresh;
  final int pendingArkoorSend;
  final int pendingOffboard;

  /// Sats held by operations in progress.
  int get pending =>
      pendingInRound +
      pendingBoard +
      pendingExit +
      pendingLightningSend +
      claimableLightningReceive +
      pendingArkoorSend +
      pendingOffboard;

  /// Ark 지갑에 속한 전부, bark `Balance::total()`과 같음
  int get total => spendable + needsRefresh + pending;
}
