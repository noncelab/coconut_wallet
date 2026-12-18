import 'dart:math';

import 'package:coconut_wallet/utils/logger.dart';

/// 출금 거래 하나와 그 수수료 자식 거래를 합친 대략의 크기(vB)
const exitPackageVbytes = 350;

/// 수수료 지갑 주소(P2TR)로 보낼 수 있는 가장 작은 금액
const kArkExitMinFundingSats = 330;

/// bark가 출금 수수료 거래(CPFP)의 하나뿐인 잔돈 출력에 남기는 최소 금액
const kArkExitChangeReserveSats = 330;

/// 수수료 지갑이 모자란 금액. bark는 모자라면 오류 없이 자식 거래를 건너뛰어, 자식 거래를 기다리는 출금 거래가 남는지로 판단
/// 가진 돈(미확정 포함)으로 남은 거래를 감당할 수 있으면 확정을 기다리는 중이라 null
int? exitFeeShortSats({
  required int awaitingFee,
  required int remaining,
  required int feeRateSatPerVb,
  required int confirmedSats,
  required int pendingSats,
}) {
  if (awaitingFee == 0) return null;
  final need = remaining * feeRateSatPerVb * exitPackageVbytes + kArkExitChangeReserveSats;
  final short = need - confirmedSats - pendingSats;
  return short > 0 ? short : null;
}

/// 넣으면 늘어나는 출금 수수료가 금액 이상인 VTXO를 뺌. 혼자 꺼낼 때 수수료로 후보를 고르고, 함께 꺼낼 때 늘어나는 수수료로 확인.
/// 출금 경로를 공유하면 함께 꺼낼 때 덜 들기 때문
Future<({List<String> kept, List<String> dropped})> dropUneconomicVtxos({
  required Map<String, int> amounts,
  required Map<String, int> aloneFees,
  required Future<int> Function(List<String> ids) totalFee,
}) async {
  final kept = [...amounts.keys];
  final dropped = <String>[];
  final candidates = [
    for (final id in kept)
      if ((aloneFees[id] ?? 0) >= amounts[id]!) id,
  ]..sort((a, b) => amounts[a]!.compareTo(amounts[b]!));
  if (candidates.isEmpty) return (kept: kept, dropped: dropped);
  var current = await totalFee(kept);
  for (final id in candidates) {
    final without = [...kept]..remove(id);
    final withoutFee = without.isEmpty ? 0 : await totalFee(without);
    if (current - withoutFee < amounts[id]!) continue;
    kept.remove(id);
    dropped.add(id);
    current = withoutFee;
  }
  return (kept: kept, dropped: dropped);
}

/// 서버 없이 출금에서 VTXO를 뺀 이유
enum ArkExitExclusion { tooSmall, uneconomic, locked, expired }

/// 서버 없이 출금(단독 출금) 시작 전 예상
class ArkExitQuote {
  const ArkExitQuote({
    required this.vtxoIds,
    required this.amountSats,
    required this.feeSats,
    required this.txCount,
    required this.feeRateSatPerVb,
    required this.firstExpiryHeight,
    this.broadcastFeeSats = 0,
    this.claimFeeSats = 0,
    this.exitDelta,
    this.leftOutSats = 0,
    this.uneconomicSats = 0,
    this.excluded = const {},
    this.leftoverSats = 0,
  });

  /// 출금에서 뺀 VTXO와 그 이유
  final Map<String, ArkExitExclusion> excluded;

  /// 너무 작아 혼자 체인에 올릴 수 없어 빠진 금액
  final int leftOutSats;

  /// 꺼내는 수수료가 금액보다 커서 빠진 금액
  final int uneconomicSats;

  final List<String> vtxoIds;
  final int amountSats;

  /// 출금 거래와 회수 거래 수수료 합
  final int feeSats;
  final int txCount;
  final int feeRateSatPerVb;
  final int? firstExpiryHeight;

  /// 출금 거래들의 네트워크 수수료, 핫월렛에서 미리 옮겨 둔 돈으로 냄
  final int broadcastFeeSats;

  /// 받을 때 드는 수수료, 받을 금액에서 빠짐
  final int claimFeeSats;

  /// 출금 거래가 확정된 뒤 받기까지 기다리는 블록
  final int? exitDelta;

  int get receiveSats => amountSats - claimFeeSats;

  /// 받을 수 있을 때까지 대략의 블록(출금 거래 하나에 블록 하나 + 기다림)
  int? get waitBlocks => exitDelta == null ? null : txCount + exitDelta!;

  /// 지난 출금에서 돌려받지 못하고 수수료 지갑에 남은 금액. 이번 수수료에 먼저 씀
  final int leftoverSats;

  /// 수수료가 오를 때를 대비한 출금 거래 수수료의 1.5배
  int get feeMarginSats => (broadcastFeeSats * 3 / 2).ceil();

  /// 수수료 지갑에 마련해 둘 금액. 1.5배와 bark가 수수료 거래에 남기는 최소 잔돈, 받는 거래 수수료는 받을 금액에서 빠져 넣지 않음
  int get fundingTargetSats => feeMarginSats + kArkExitChangeReserveSats;

  /// 수수료 지갑으로 옮길 금액. 지난 출금 잔액을 빼되 보낼 수 있는 가장 작은 금액 이상
  int get fundingSats => max(fundingTargetSats - leftoverSats, kArkExitMinFundingSats);

  ArkExitQuote withLeftover(int sats) => ArkExitQuote(
    vtxoIds: vtxoIds,
    amountSats: amountSats,
    feeSats: feeSats,
    txCount: txCount,
    feeRateSatPerVb: feeRateSatPerVb,
    firstExpiryHeight: firstExpiryHeight,
    broadcastFeeSats: broadcastFeeSats,
    claimFeeSats: claimFeeSats,
    exitDelta: exitDelta,
    leftOutSats: leftOutSats,
    uneconomicSats: uneconomicSats,
    excluded: excluded,
    leftoverSats: sats,
  );
}

/// 출금 거래 진행 상황 한 번 읽은 것
class ArkExitProgress {
  const ArkExitProgress({
    required this.spent,
    this.swept = false,
    required this.onChain,
    required this.allClaimable,
    required this.claimableHeight,
    required this.txDone,
    required this.txTotal,
    this.feeShortSats,
    this.lostVtxoIds = const [],
    this.spentVtxoIds = const [],
  });

  /// 수수료 지갑 잔액이 모자라 다음 출금 거래를 못 올림. 모자란 금액, 알 수 없으면 0
  final int? feeShortSats;

  /// 모든 VTXO가 이미 다른 데 쓰였거나 취소됨
  final bool spent;

  /// 모든 VTXO가 빠졌고 그중 서버가 회수한 것이 있음
  final bool swept;

  /// 회수됐거나 다른 데 쓰여 빠진 VTXO. 나머지는 출금을 이어 감
  final List<String> lostVtxoIds;

  /// 빠진 VTXO 중 다른 거래에 쓰인 것
  final List<String> spentVtxoIds;

  /// 모든 출금 거래가 체인에 올라 대기·회수 단계
  final bool onChain;
  final bool allClaimable;
  final int? claimableHeight;
  final int txDone;
  final int txTotal;
}

enum ArkExitPhase { funding, exiting, waiting, claiming, done, failed }

enum ArkExitFailure { expired, spent, funding }

/// 서버 없이 출금을 끝내는 데 드는 대략의 블록. 서버를 기다리는 시간을 모르면 하루로 봄
int arkExitBlocksNeeded(ArkExitQuote quote) => quote.waitBlocks ?? quote.txCount + 144;

/// 노드가 거래를 받지 않기로 한 오류. 연결 오류처럼 다시 보내면 될 수 있는 것은 false
bool isArkFundingRejected(Object error) {
  final text = error.toString().toLowerCase();
  if (text.contains('already in') || text.contains('already known') || text.contains('txn-already')) return false;
  return const [
    'missingorspent',
    'missing-inputs',
    'missing inputs',
    'mempool-conflict',
    'bad-txns',
    'insufficient fee',
    'min relay fee',
    'script-verify',
    'dust',
    'non-final',
    'decode failed',
  ].any(text.contains);
}

/// 시작한 출금 하나. 앱을 다시 켜도 이어 가도록 기기에 저장
/// 이 주소로 보낼 수 있는 가장 작은 금액. 이보다 작은 출력은 노드가 전달하지 않음
int arkDustLimit(String address) {
  final lower = address.toLowerCase();
  final segwit = RegExp(r'^(bc|tb|bcrt)1').firstMatch(lower);
  if (segwit != null) {
    final program = lower.substring(segwit.end);
    if (program.startsWith('q') && program.length < 50) return 294;
    return 330;
  }
  if (lower.startsWith('3') || lower.startsWith('2')) return 540;
  return 546;
}

class ArkExitSession {
  const ArkExitSession({
    required this.vtxoIds,
    required this.amountSats,
    required this.destination,
    required this.fundingSats,
    required this.feeRateSatPerVb,
    required this.firstExpiryHeight,
    required this.startedAt,
    this.phase = ArkExitPhase.funding,
    this.txDone = 0,
    this.txTotal = 0,
    this.claimableHeight,
    this.claimTxid,
    this.receivedSats,
    this.failure,
    this.feeReturned = false,
    this.claimFeeSats = 0,
    this.finishedAt,
    this.fundingFeeSats = 0,
    this.fundingTxid,
    this.fundingTxHex,
    this.returnedSats,
    this.feeReturnAttempts = const {},
    this.feeReturnTxid,
    this.destinationPath,
    this.feeWalletId,
    this.feeReturnAddress,
    this.feeShortSats,
    this.feeReturnDelayed = false,
    this.feeLeftSats,
    this.feeReturnPath,
    this.acknowledged = false,
    this.vtxoSats = const {},
    this.lostVtxoIds = const [],
    this.spentVtxoIds = const [],
  });

  /// 수수료 지갑 잔액이 모자라 출금이 멈춤. 모자란 금액, 알 수 없으면 0
  final int? feeShortSats;

  final List<String> vtxoIds;
  final int amountSats;

  /// 받을 코코넛 지갑 주소, 시작할 때 정함
  final String destination;

  /// 받을 주소의 파생 경로, 이 정보를 넣기 전에 시작한 출금은 없음
  final String? destinationPath;

  /// 수수료를 가져온 지갑
  final int? feeWalletId;

  /// 남은 수수료를 돌려줄 수수료 낸 지갑 주소. 없으면 받는 주소
  final String? feeReturnAddress;
  final int fundingSats;
  final int feeRateSatPerVb;

  /// 이 높이 전에 출금 거래가 확정되지 않으면 서버가 회수해 실패
  final int? firstExpiryHeight;
  final DateTime startedAt;
  final ArkExitPhase phase;
  final int txDone;
  final int txTotal;
  final int? claimableHeight;
  final String? claimTxid;
  final int? receivedSats;
  final ArkExitFailure? failure;

  /// 남은 수수료 반환이 확정됐거나 최저 수수료율로도 돌려줄 금액이 없음
  final bool feeReturned;

  /// 시작할 때 예상한 받는 쪽 수수료
  final int claimFeeSats;
  final DateTime? finishedAt;

  /// 수수료 지갑으로 옮긴 거래의 수수료, 고른 지갑에서 냄
  final int fundingFeeSats;

  /// 수수료 지갑으로 옮기는 서명된 거래. 전송 전에 앱이 꺼져도 다시 보냄
  final String? fundingTxid;
  final String? fundingTxHex;

  /// 반환을 기다리는 동안은 시도한 금액, 정산 뒤에는 확정된 금액
  final int? returnedSats;

  /// 이 출금에서 시도한 반환 거래 ID와 수신 출력 금액. 충돌한 시도 중 확정된 것만 정산한다.
  final Map<String, int> feeReturnAttempts;

  /// 남은 수수료를 돌려준 거래, 정산 뒤에는 확정된 것
  final String? feeReturnTxid;

  /// 네트워크 수수료가 높아 반환을 미룸
  final bool feeReturnDelayed;

  /// 반환을 미룬 동안 수수료 지갑에 남은 확정 잔액
  final int? feeLeftSats;

  /// 반환 주소의 파생 경로
  final String? feeReturnPath;

  /// 사용자가 결과를 확인함. 반환이 끝나면 지난 출금으로 넘김
  final bool acknowledged;

  /// 출금을 시작할 때 VTXO별 금액
  final Map<String, int> vtxoSats;

  /// 서버가 회수했거나 다른 곳에 쓰여 이 출금에서 빠진 VTXO
  final List<String> lostVtxoIds;

  int get lostSats => lostVtxoIds.fold(0, (sum, id) => sum + (vtxoSats[id] ?? 0));

  /// 빠진 VTXO 중 다른 거래에 쓰인 것. 나머지는 서버가 회수함
  final List<String> spentVtxoIds;

  int get spentSats => spentVtxoIds.fold(0, (sum, id) => sum + (vtxoSats[id] ?? 0));

  int get reclaimedSats => lostSats - spentSats;

  /// 실제로 낸 수수료. 남은 수수료 정리까지 끝나야 알 수 있음
  int? get paidFeeSats {
    if (!isSettled) return null;
    if (failure == ArkExitFailure.funding) return 0;
    final claimFee = receivedSats == null ? 0 : amountSats - lostSats - receivedSats!;
    return fundingFeeSats + fundingSats - (returnedSats ?? 0) + claimFee;
  }

  /// 출금에 쓴 수수료. 반환 거래의 수수료는 반환 수수료로 따로 보여 줌
  int? get exitFeeSats {
    if (isActive) return null;
    if (failure == ArkExitFailure.funding) return 0;
    final left = feeLeftSats ?? (feeReturned ? returnedSats ?? 0 : null);
    if (left == null) return null;
    final claimFee = receivedSats == null ? 0 : amountSats - lostSats - receivedSats!;
    return fundingFeeSats + fundingSats - left + claimFee;
  }

  /// 받은 금액, 아직 못 받았으면 예상
  int get receiveSats => receivedSats ?? amountSats - lostSats - claimFeeSats;

  bool get isActive => phase != ArkExitPhase.done && phase != ArkExitPhase.failed;

  /// 받는 거래를 보냈고 블록 확정을 기다림
  bool get isClaimSubmitted => phase == ArkExitPhase.claiming && claimTxid != null;

  /// 끝났고 남은 수수료 정리도 마침
  bool get isSettled => !isActive && feeReturned;

  /// 너무 적어 돌려받지 않고 수수료 지갑에 남긴 금액
  int? get keptLeftoverSats {
    final left = feeLeftSats;
    if (!feeReturned || (returnedSats ?? 0) > 0 || left == null || left <= 0) return null;
    return left;
  }

  /// 지난 출금으로 넘길 때. 정리가 끝났고 사용자가 결과를 확인함
  /// 받은 출금은 수수료까지 정산되면 바로, 실패한 출금은 확인한 뒤
  bool get isArchivable => isSettled && (acknowledged || phase == ArkExitPhase.done);

  ArkExitSession copyWith({
    ArkExitPhase? phase,
    int? txDone,
    int? txTotal,
    int? claimableHeight,
    String? claimTxid,
    int? receivedSats,
    ArkExitFailure? failure,
    bool? feeReturned,
    DateTime? finishedAt,
    Object? returnedSats = _keep,
    Map<String, int>? feeReturnAttempts,
    String? feeReturnTxid,
    Object? feeShortSats = _keep,
    bool? feeReturnDelayed,
    Object? feeLeftSats = _keep,
    bool? acknowledged,
    List<String>? vtxoIds,
    int? amountSats,
    List<String>? lostVtxoIds,
    List<String>? spentVtxoIds,
    int? fundingSats,
    int? fundingFeeSats,
  }) => ArkExitSession(
    vtxoIds: vtxoIds ?? this.vtxoIds,
    amountSats: amountSats ?? this.amountSats,
    destination: destination,
    fundingSats: fundingSats ?? this.fundingSats,
    feeRateSatPerVb: feeRateSatPerVb,
    firstExpiryHeight: firstExpiryHeight,
    startedAt: startedAt,
    phase: phase ?? this.phase,
    txDone: txDone ?? this.txDone,
    txTotal: txTotal ?? this.txTotal,
    claimableHeight: claimableHeight ?? this.claimableHeight,
    claimTxid: claimTxid ?? this.claimTxid,
    receivedSats: receivedSats ?? this.receivedSats,
    failure: failure ?? this.failure,
    feeReturned: feeReturned ?? this.feeReturned,
    claimFeeSats: claimFeeSats,
    finishedAt: finishedAt ?? this.finishedAt,
    fundingFeeSats: fundingFeeSats ?? this.fundingFeeSats,
    fundingTxid: fundingTxid,
    fundingTxHex: phase == null || phase == ArkExitPhase.funding ? fundingTxHex : null,
    returnedSats: identical(returnedSats, _keep) ? this.returnedSats : returnedSats as int?,
    feeReturnAttempts: feeReturnAttempts ?? this.feeReturnAttempts,
    feeReturnTxid: feeReturnTxid ?? this.feeReturnTxid,
    destinationPath: destinationPath,
    feeWalletId: feeWalletId,
    feeReturnAddress: feeReturnAddress,
    feeShortSats: identical(feeShortSats, _keep) ? this.feeShortSats : feeShortSats as int?,
    feeReturnDelayed: feeReturnDelayed ?? this.feeReturnDelayed,
    feeLeftSats: identical(feeLeftSats, _keep) ? this.feeLeftSats : feeLeftSats as int?,
    feeReturnPath: feeReturnPath,
    acknowledged: acknowledged ?? this.acknowledged,
    vtxoSats: vtxoSats,
    lostVtxoIds: lostVtxoIds ?? this.lostVtxoIds,
    spentVtxoIds: spentVtxoIds ?? this.spentVtxoIds,
  );

  static const _keep = Object();

  /// 수수료를 더 옮김. 모자람 표시는 지움
  ArkExitSession withExtraFunding({required int sats, required int feeSats}) =>
      copyWith(fundingSats: fundingSats + sats, fundingFeeSats: fundingFeeSats + feeSats, feeShortSats: null);

  Map<String, dynamic> toJson() => {
    'vtxoIds': vtxoIds,
    'amountSats': amountSats,
    'destination': destination,
    'fundingSats': fundingSats,
    'feeRate': feeRateSatPerVb,
    'firstExpiryHeight': firstExpiryHeight,
    'startedAt': startedAt.toIso8601String(),
    'phase': phase.name,
    'txDone': txDone,
    'txTotal': txTotal,
    'claimableHeight': claimableHeight,
    'claimTxid': claimTxid,
    'receivedSats': receivedSats,
    'failure': failure?.name,
    'feeReturned': feeReturned,
    'claimFeeSats': claimFeeSats,
    'finishedAt': finishedAt?.toIso8601String(),
    'fundingFeeSats': fundingFeeSats,
    if (fundingTxid != null) 'fundingTxid': fundingTxid,
    if (fundingTxHex != null) 'fundingTxHex': fundingTxHex,
    'returnedSats': returnedSats,
    if (feeReturnAttempts.isNotEmpty) 'feeReturnAttempts': feeReturnAttempts,
    if (feeReturnTxid != null) 'feeReturnTxid': feeReturnTxid,
    if (feeReturnDelayed) 'feeReturnDelayed': true,
    if (feeLeftSats != null) 'feeLeftSats': feeLeftSats,
    if (feeReturnPath != null) 'feeReturnPath': feeReturnPath,
    if (acknowledged) 'acknowledged': true,
    if (vtxoSats.isNotEmpty) 'vtxoSats': vtxoSats,
    if (lostVtxoIds.isNotEmpty) 'lostVtxoIds': lostVtxoIds,
    if (spentVtxoIds.isNotEmpty) 'spentVtxoIds': spentVtxoIds,
    'destinationPath': destinationPath,
    'feeWalletId': feeWalletId,
    'feeReturnAddress': feeReturnAddress,
    'feeShortSats': feeShortSats,
  };

  factory ArkExitSession.fromJson(Map<String, dynamic> json) => ArkExitSession(
    vtxoIds: [for (final id in json['vtxoIds'] as List) id as String],
    amountSats: json['amountSats'] as int,
    destination: json['destination'] as String,
    fundingSats: json['fundingSats'] as int,
    feeRateSatPerVb: json['feeRate'] as int,
    firstExpiryHeight: json['firstExpiryHeight'] as int?,
    startedAt: DateTime.parse(json['startedAt'] as String),
    phase: ArkExitPhase.values.byName(json['phase'] as String),
    txDone: json['txDone'] as int? ?? 0,
    txTotal: json['txTotal'] as int? ?? 0,
    claimableHeight: json['claimableHeight'] as int?,
    claimTxid: json['claimTxid'] as String?,
    receivedSats: json['receivedSats'] as int?,
    failure: switch (json['failure']) {
      final String name => ArkExitFailure.values.byName(name),
      _ => null,
    },
    feeReturned: json['feeReturned'] as bool? ?? false,
    claimFeeSats: json['claimFeeSats'] as int? ?? 0,
    finishedAt: switch (json['finishedAt']) {
      final String at => DateTime.parse(at),
      _ => null,
    },
    fundingFeeSats: json['fundingFeeSats'] as int? ?? 0,
    fundingTxid: json['fundingTxid'] as String?,
    fundingTxHex: json['fundingTxHex'] as String?,
    returnedSats: json['returnedSats'] as int?,
    feeReturnAttempts: (json['feeReturnAttempts'] as Map?)?.cast<String, int>() ?? const {},
    feeReturnTxid: json['feeReturnTxid'] as String?,
    destinationPath: json['destinationPath'] as String?,
    feeWalletId: json['feeWalletId'] as int?,
    feeReturnAddress: json['feeReturnAddress'] as String?,
    feeShortSats: json['feeShortSats'] as int?,
    feeReturnDelayed: json['feeReturnDelayed'] as bool? ?? false,
    feeLeftSats: json['feeLeftSats'] as int?,
    feeReturnPath: json['feeReturnPath'] as String?,
    acknowledged: json['acknowledged'] as bool? ?? false,
    vtxoSats: (json['vtxoSats'] as Map?)?.cast<String, int>() ?? const {},
    lostVtxoIds: (json['lostVtxoIds'] as List?)?.cast<String>() ?? const [],
    spentVtxoIds: (json['spentVtxoIds'] as List?)?.cast<String>() ?? const [],
  );
}

/// 출금 단계를 넘기는 데 쓰는 bark 쪽 일
abstract interface class ArkExitSteps {
  Future<int> exitFeeConfirmedSats();

  /// 수수료 지갑이 이 거래를 봤는지
  Future<bool> fundingSeen(String txid);
  Future<void> broadcastFunding(String txHex);
  Future<void> startExit(List<String> vtxoIds);
  Future<ArkExitProgress> progressExit(List<String> vtxoIds, int feeRateSatPerVb);
  Future<({String txid, int feeSats})> claimExit(String address, int feeRateSatPerVb);

  /// 받는 거래가 블록에 들어가 bark가 출금을 끝냈는지
  Future<bool> exitClaimed(List<String> vtxoIds);

  /// 서버가 이미 회수했는지. 다음에 올릴 출금 거래가 쓰려는 출력을 다른 거래가 썼으면 true, 조회 실패면 null
  Future<bool?> exitSwept(List<String> vtxoIds);

  /// 수수료 지갑을 동기화한 뒤 남은 수수료를 반환하거나 이 세션의 확정된 반환을 정산한다.
  Future<ArkExitSession> returnExitFee(ArkExitSession session);
}

/// 지금 단계에서 할 수 있는 일을 하고 다음 상태를 돌려줌. 할 일이 없으면 같은 [session]
Future<ArkExitSession> nextArkExitState(ArkExitSteps steps, ArkExitSession session, {required int? tipHeight}) async {
  final expiry = session.firstExpiryHeight;
  final expired = tipHeight != null && expiry != null && tipHeight >= expiry;
  switch (session.phase) {
    case ArkExitPhase.funding:
      // 만료가 지나도 서버가 회수하기 전이면 출금할 수 있어 회수됐을 때만 끝냄
      if (expired) {
        final swept = await steps.exitSwept(session.vtxoIds);
        if (swept == null) return session;
        if (swept) {
          return _settle(
            steps,
            session.copyWith(phase: ArkExitPhase.failed, failure: ArkExitFailure.expired, finishedAt: DateTime.now()),
          );
        }
      }
      if (session.fundingTxHex case final hex? when !await steps.fundingSeen(session.fundingTxid!)) {
        try {
          await steps.broadcastFunding(hex);
        } catch (error) {
          if (!isArkFundingRejected(error)) return session;
          return session.copyWith(
            phase: ArkExitPhase.failed,
            failure: ArkExitFailure.funding,
            finishedAt: DateTime.now(),
            feeReturned: true,
            feeLeftSats: await steps.exitFeeConfirmedSats(),
          );
        }
      }
      if (await steps.exitFeeConfirmedSats() < session.fundingSats) return session;
      await steps.startExit(session.vtxoIds);
      return _progress(steps, session.copyWith(phase: ArkExitPhase.exiting), starting: true);
    case ArkExitPhase.exiting:
    case ArkExitPhase.waiting:
      // 회수된 뒤에는 남은 출금 거래에 수수료를 쓰지 않게 멈춤
      if (expired && await steps.exitSwept(session.vtxoIds) == true) {
        return _settle(
          steps,
          session.copyWith(phase: ArkExitPhase.failed, failure: ArkExitFailure.expired, finishedAt: DateTime.now()),
        );
      }
      return _progress(steps, session);
    case ArkExitPhase.claiming:
      if (session.claimTxid == null) return _claim(steps, session);
      if (!await steps.exitClaimed(session.vtxoIds)) return session;
      return _settle(steps, session.copyWith(phase: ArkExitPhase.done, finishedAt: DateTime.now()));
    case ArkExitPhase.done:
    case ArkExitPhase.failed:
      return _settle(steps, session);
  }
}

Future<ArkExitSession> _progress(ArkExitSteps steps, ArkExitSession session, {bool starting = false}) async {
  final progress = await steps.progressExit(session.vtxoIds, session.feeRateSatPerVb);
  // 확정이 끝난 VTXO의 거래는 bark 목록에서 빠지므로 총 수는 시작 때 값을 지키고 남은 수로 셈
  final remaining = progress.txTotal - progress.txDone;
  final txTotal = progress.txTotal > 0 ? (starting ? remaining : max(session.txTotal, remaining)) : session.txTotal;
  final txDone = progress.txTotal > 0 ? txTotal - remaining : (progress.onChain ? txTotal : session.txDone);
  final newlyLost = [
    for (final id in progress.lostVtxoIds)
      if (!session.lostVtxoIds.contains(id)) id,
  ];
  final counted = session.copyWith(
    txDone: txDone,
    txTotal: txTotal,
    feeShortSats: progress.feeShortSats,
    vtxoIds:
        progress.swept || progress.spent
            ? null
            : [
              for (final id in session.vtxoIds)
                if (!newlyLost.contains(id)) id,
            ],
    lostVtxoIds: [...session.lostVtxoIds, ...newlyLost],
    spentVtxoIds: [
      ...session.spentVtxoIds,
      for (final id in newlyLost)
        if (progress.spentVtxoIds.contains(id)) id,
    ],
  );
  if (progress.swept || progress.spent) {
    return _settle(
      steps,
      counted.copyWith(
        phase: ArkExitPhase.failed,
        failure: progress.swept ? ArkExitFailure.expired : ArkExitFailure.spent,
        finishedAt: DateTime.now(),
      ),
    );
  }
  // 만료가 지나도 서버가 회수하기 전이면 출금이 성공할 수 있어 bark가 진행 중이라고 하는 동안 이어 감
  if (!progress.onChain) return counted;
  if (progress.allClaimable) return _claim(steps, counted.copyWith(phase: ArkExitPhase.claiming));
  return counted.copyWith(phase: ArkExitPhase.waiting, claimableHeight: progress.claimableHeight);
}

/// 받는 거래를 보낸 뒤에도 블록에 들어갈 때까지 받는 중
Future<ArkExitSession> _claim(ArkExitSteps steps, ArkExitSession session) async {
  final claim = await steps.claimExit(session.destination, session.feeRateSatPerVb);
  return session.copyWith(claimTxid: claim.txid, receivedSats: session.amountSats - session.lostSats - claim.feeSats);
}

/// 수수료 지갑에 미확정 거래가 있으면 다음에 다시
Future<ArkExitSession> _settle(ArkExitSteps steps, ArkExitSession session) async {
  if (session.feeReturned) return session;
  try {
    return await steps.returnExitFee(session);
  } catch (error) {
    // 받기나 실패 판정이 이미 끝났으면 그 단계를 보존하고 다음 동기화에서 반환만 재시도한다.
    Logger.error('ArkExit: fee return deferred: $error');
    return session;
  }
}
