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
    this.lightningOnly = 0,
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

  /// [vtxos]와 서버의 횟수 한도 [maxExitDepth]는 [lightningOnly]를 셀 때만 씀
  factory ArkBalance.fromBark(bark.Balance balance, {List<bark.Vtxo> vtxos = const [], int? maxExitDepth}) =>
      ArkBalance(
        spendable: balance.spendableSats,
        pendingInRound: balance.pendingInRoundSats,
        pendingBoard: balance.pendingBoardSats,
        pendingExit: balance.pendingExitSats,
        pendingLightningSend: balance.pendingLightningSendSats,
        claimableLightningReceive: balance.claimableLightningReceiveSats,
        needsRefresh: balance.needsRefreshSats,
        lightningOnly: _lightningOnlySats(balance, vtxos, maxExitDepth),
        pendingArkoorSend: balance.pendingArkoorSendSats,
        pendingOffboard: balance.pendingOffboardSats,
      );

  final int spendable;
  final int pendingInRound;
  final int pendingBoard;
  final int pendingExit;
  final int pendingLightningSend;
  final int claimableLightningReceive;

  /// 만료됐거나 횟수 한도에 닿아 갱신해야 쓸 수 있는 금액
  final int needsRefresh;

  /// [needsRefresh] 중 만료만 된 금액. bark는 만료된 VTXO를 라이트닝 결제에만 씀
  final int lightningOnly;
  final int pendingArkoorSend;
  final int pendingOffboard;

  /// 라이트닝으로 보낼 수 있는 금액
  int get lightningSpendable => spendable + lightningOnly;

  /// 온체인으로 전부 내보낼 때 나가는 금액. bark는 이때만 만료됐거나 한도에 닿은 VTXO도 함께 보냄
  int get offboardable => spendable + needsRefresh;

  static int _lightningOnlySats(bark.Balance balance, List<bark.Vtxo> vtxos, int? maxExitDepth) {
    final payable = vtxos
        .where((vtxo) => vtxo.state is bark.SpendableVtxoState)
        .where((vtxo) => maxExitDepth == null || vtxo.exitDepth < maxExitDepth)
        .fold(0, (sum, vtxo) => sum + vtxo.amountSats);
    return (payable - balance.spendableSats).clamp(0, balance.needsRefreshSats);
  }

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
