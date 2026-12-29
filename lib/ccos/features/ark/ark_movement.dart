import 'dart:convert';

import 'package:bark_bitcoin/bark_bitcoin.dart' as bark;
import 'package:coconut_lib/coconut_lib.dart' show Transaction;

enum ArkMovementKind {
  arkSend,
  arkReceive,
  lightningSend,
  lightningReceive,
  board,
  offboard,
  sendOnchain,
  refresh,
  exit,
  other,
}

enum ArkMovementStatus {
  pending,
  successful,
  failed,
  canceled;

  static ArkMovementStatus fromName(String name) =>
      ArkMovementStatus.values.firstWhere((status) => status.name == name, orElse: () => ArkMovementStatus.pending);
}

/// bark가 `{"type":"ark","value":"tark1…"}` 같은 JSON 문자열로 주는 보낸 곳·받은 곳
class ArkPaymentDestination {
  const ArkPaymentDestination(this.type, this.value);

  factory ArkPaymentDestination.parse(String encoded) {
    try {
      final json = jsonDecode(encoded);
      if (json is Map<String, dynamic>) {
        return ArkPaymentDestination(json['type']?.toString() ?? 'unknown', json['value']?.toString() ?? encoded);
      }
    } on FormatException {
      // JSON이 아니면 bark의 Debug 형식
    }
    return ArkPaymentDestination('unknown', encoded);
  }

  final String type;
  final String value;
}

/// 아크 지갑 거래 하나(bark의 movement). 금액은 수수료를 포함한 아크 잔액 변화량
class ArkMovement {
  const ArkMovement({
    required this.id,
    required this.status,
    required this.subsystemName,
    required this.subsystemKind,
    required this.metadataJson,
    required this.effectiveBalanceSats,
    this.intendedBalanceSats = 0,
    required this.offchainFeeSats,
    required this.sentTo,
    required this.receivedOn,
    required this.inputVtxoIds,
    required this.outputVtxoIds,
    required this.createdAt,
    this.completedAt,
    this.paymentHash,
    this.lightningInvoice,
    this.claimTxid,
  });

  /// bark가 기록을 남기지 않고 거절한 보내기. 앱이 직접 남김, ID는 음수
  factory ArkMovement.rejectedSend({
    required int id,
    required bool lightning,
    required String destination,
    required int amountSats,
    required DateTime at,
  }) => ArkMovement(
    id: id,
    status: ArkMovementStatus.failed,
    subsystemName: lightning ? 'bark.lightning_send' : 'bark.arkoor',
    subsystemKind: 'send',
    metadataJson: '{}',
    effectiveBalanceSats: 0,
    intendedBalanceSats: -amountSats,
    offchainFeeSats: 0,
    sentTo: [destination],
    receivedOn: const [],
    inputVtxoIds: const [],
    outputVtxoIds: const [],
    createdAt: at,
    completedAt: at,
    lightningInvoice: destination.toLowerCase().startsWith('ln') ? destination : null,
  );

  /// bark가 출금을 시작하기 전(수수료를 옮기는 동안) 내역에 보이는 출금 중
  factory ArkMovement.exitStarting({required int amountSats, required String destination, required DateTime at}) =>
      ArkMovement(
        id: -at.millisecondsSinceEpoch,
        status: ArkMovementStatus.pending,
        subsystemName: 'bark.exit',
        subsystemKind: 'start',
        metadataJson: '{}',
        effectiveBalanceSats: -amountSats,
        offchainFeeSats: 0,
        sentTo: [destination],
        receivedOn: const [],
        inputVtxoIds: const [],
        outputVtxoIds: const [],
        createdAt: at,
      );

  Map<String, Object> toRejectedJson() => {
    'id': id,
    'lightning': kind == ArkMovementKind.lightningSend,
    'destination': sentTo.isEmpty ? '' : sentTo.first,
    'sats': -intendedBalanceSats,
    'at': createdAt.toIso8601String(),
  };

  static ArkMovement fromRejectedJson(Map<String, dynamic> json) => ArkMovement.rejectedSend(
    id: json['id'] as int,
    lightning: json['lightning'] as bool,
    destination: json['destination'] as String,
    amountSats: json['sats'] as int,
    at: DateTime.parse(json['at'] as String),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'status': status.name,
    'subsystemName': subsystemName,
    'subsystemKind': subsystemKind,
    'metadataJson': metadataJson,
    'effectiveBalanceSats': effectiveBalanceSats,
    'intendedBalanceSats': intendedBalanceSats,
    'offchainFeeSats': offchainFeeSats,
    'sentTo': sentTo,
    'receivedOn': receivedOn,
    'inputVtxoIds': inputVtxoIds,
    'outputVtxoIds': outputVtxoIds,
    'createdAt': createdAt.toIso8601String(),
    'completedAt': completedAt?.toIso8601String(),
    'paymentHash': paymentHash,
    'lightningInvoice': lightningInvoice,
    'claimTxid': claimTxid,
  };

  factory ArkMovement.fromJson(Map<String, dynamic> json) => ArkMovement(
    id: json['id'] as int,
    status: ArkMovementStatus.values.byName(json['status'] as String),
    subsystemName: json['subsystemName'] as String,
    subsystemKind: json['subsystemKind'] as String,
    metadataJson: json['metadataJson'] as String,
    effectiveBalanceSats: json['effectiveBalanceSats'] as int,
    intendedBalanceSats: json['intendedBalanceSats'] as int,
    offchainFeeSats: json['offchainFeeSats'] as int,
    sentTo: (json['sentTo'] as List).cast<String>(),
    receivedOn: (json['receivedOn'] as List).cast<String>(),
    inputVtxoIds: (json['inputVtxoIds'] as List).cast<String>(),
    outputVtxoIds: (json['outputVtxoIds'] as List).cast<String>(),
    createdAt: DateTime.parse(json['createdAt'] as String),
    completedAt: json['completedAt'] == null ? null : DateTime.parse(json['completedAt'] as String),
    paymentHash: json['paymentHash'] as String?,
    lightningInvoice: json['lightningInvoice'] as String?,
    claimTxid: json['claimTxid'] as String?,
  );

  ArkMovement withId(int id) => ArkMovement.fromJson({...toJson(), 'id': id});

  /// 다시 복원하기 전에 남긴 [past]와 같은 거래인지. 출금은 복원하면 새 기록으로 다시 생겨 VTXO로 봄
  bool isSameAsPast(ArkMovement past) {
    if (subsystemName != past.subsystemName) return false;
    if (createdAt.isAtSameMomentAs(past.createdAt)) return true;
    return kind == ArkMovementKind.exit && inputVtxoIds.any(past.inputVtxoIds.contains);
  }

  factory ArkMovement.fromBark(bark.Movement movement) => ArkMovement(
    id: movement.id,
    status: ArkMovementStatus.fromName(movement.status),
    subsystemName: movement.subsystemName,
    subsystemKind: movement.subsystemKind,
    metadataJson: movement.metadataJson,
    effectiveBalanceSats: movement.effectiveBalanceSats,
    intendedBalanceSats: movement.intendedBalanceSats,
    offchainFeeSats: movement.offchainFeeSats,
    sentTo: movement.sentToAddresses,
    receivedOn: movement.receivedOnAddresses,
    inputVtxoIds: movement.inputVtxoIds,
    outputVtxoIds: movement.outputVtxoIds,
    createdAt: DateTime.parse(movement.createdAt),
    completedAt: movement.completedAt == null ? null : DateTime.parse(movement.completedAt!),
    paymentHash: movement.paymentHash,
    lightningInvoice: movement.lightningInvoice,
  );

  final int id;
  final ArkMovementStatus status;

  /// bark의 하위 시스템(`bark.arkoor`)과 그 안의 종류(`send`)
  final String subsystemName;
  final String subsystemKind;
  final String metadataJson;
  final int effectiveBalanceSats;

  /// 보내려던 금액. 실패하면 [effectiveBalanceSats]는 0
  final int intendedBalanceSats;
  final int offchainFeeSats;
  final List<String> sentTo;
  final List<String> receivedOn;
  final List<String> inputVtxoIds;
  final List<String> outputVtxoIds;
  final DateTime createdAt;
  final DateTime? completedAt;
  final String? paymentHash;
  final String? lightningInvoice;

  /// 끝난 서버 없이 출금의 받기 거래
  final String? claimTxid;

  /// 받기 거래와 그 블록 시각을 붙임. 복원으로 나중에 다시 만들어진 기록이면 시각도 블록 시각으로
  ArkMovement withClaim(String txid, DateTime? at) {
    final recordedLater = at != null && createdAt.isAfter(at);
    return ArkMovement(
      id: id,
      status: status,
      subsystemName: subsystemName,
      subsystemKind: subsystemKind,
      metadataJson: metadataJson,
      effectiveBalanceSats: effectiveBalanceSats,
      intendedBalanceSats: intendedBalanceSats,
      offchainFeeSats: offchainFeeSats,
      sentTo: sentTo,
      receivedOn: receivedOn,
      inputVtxoIds: inputVtxoIds,
      outputVtxoIds: outputVtxoIds,
      createdAt: recordedLater ? at : createdAt,
      completedAt: recordedLater ? at : completedAt,
      paymentHash: paymentHash,
      lightningInvoice: lightningInvoice,
      claimTxid: txid,
    );
  }

  ArkMovementKind get kind {
    final isSend = subsystemKind == 'send';
    switch (subsystemName) {
      case 'bark.arkoor':
        return isSend ? ArkMovementKind.arkSend : ArkMovementKind.arkReceive;
      case 'bark.lightning_send':
        return ArkMovementKind.lightningSend;
      case 'bark.lightning_receive':
        return ArkMovementKind.lightningReceive;
      case 'bark.board':
        return ArkMovementKind.board;
      case 'bark.offboard':
        return subsystemKind == 'send_onchain' ? ArkMovementKind.sendOnchain : ArkMovementKind.offboard;
      case 'bark.round':
        return ArkMovementKind.refresh;
      case 'bark.exit':
        return ArkMovementKind.exit;
      default:
        return ArkMovementKind.other;
    }
  }

  bool get isPending => status == ArkMovementStatus.pending;

  bool get isFailed => status == ArkMovementStatus.failed || status == ArkMovementStatus.canceled;

  /// 아크·라이트닝으로 보내다 실패함. 잔액은 그대로
  bool get isFailedSend =>
      isFailed && (kind == ArkMovementKind.arkSend || kind == ArkMovementKind.lightningSend) && intendedBalanceSats < 0;

  bool get isSend => effectiveBalanceSats < 0 || isFailedSend;

  /// 목록·상세에 보일 금액. 실패한 보내기는 보내려던 금액
  int get displaySats => isFailedSend ? intendedBalanceSats : effectiveBalanceSats;

  bool get isLightning => kind == ArkMovementKind.lightningSend || kind == ArkMovementKind.lightningReceive;

  DateTime get timestamp => completedAt ?? createdAt;

  /// 채우기·내보내기의 온체인 거래 ID. 채우기는 보딩 출력(`txid:vout`), 내보내기는 서명된 거래에서 구함
  String? get onchainTxid {
    try {
      final metadata = jsonDecode(metadataJson);
      if (metadata is! Map) return null;
      if (kind == ArkMovementKind.board && metadata['chain_anchor'] is String) {
        return (metadata['chain_anchor'] as String).split(':').first;
      }
      if ((kind == ArkMovementKind.offboard || kind == ArkMovementKind.sendOnchain) &&
          metadata['offboard_tx'] is String) {
        return Transaction.parse(metadata['offboard_tx'] as String).transactionHash;
      }
    } catch (_) {}
    return null;
  }

  /// 보낸 거래는 보낸 곳, 받은 거래는 받은 곳의 첫 항목
  String? get counterparty {
    final destinations = isSend ? sentTo : receivedOn;
    return destinations.isEmpty ? null : ArkPaymentDestination.parse(destinations.first).value;
  }

  /// 바뀐 것이 없는 실패·취소, 서버가 시작조차 하지 않은 라이트닝 보내기(bark 0.7.1은 계속 대기로 둠)는 숨김
  bool get isVisibleInHistory {
    if (effectiveBalanceSats != 0 || isFailedSend) return true;
    if (isFailed) return false;
    return !(kind == ArkMovementKind.lightningSend && isPending);
  }
}

/// 함께 시작한 서버 없이 출금은 VTXO마다 따로 기록되므로, 바로 이어진 출금(1분 안)을 한 거래로 합침. [movements]는 최신순
List<ArkMovement> mergeArkExits(List<ArkMovement> movements) {
  final merged = <ArkMovement>[];
  for (final movement in movements) {
    final last = merged.isEmpty ? null : merged.last;
    if (last != null &&
        last.kind == ArkMovementKind.exit &&
        movement.kind == ArkMovementKind.exit &&
        last.createdAt.difference(movement.createdAt).abs() < const Duration(minutes: 1)) {
      merged[merged.length - 1] = ArkMovement(
        id: last.id,
        status: last.isPending || movement.isPending ? ArkMovementStatus.pending : last.status,
        subsystemName: last.subsystemName,
        subsystemKind: last.subsystemKind,
        metadataJson: last.metadataJson,
        effectiveBalanceSats: last.effectiveBalanceSats + movement.effectiveBalanceSats,
        offchainFeeSats: last.offchainFeeSats + movement.offchainFeeSats,
        sentTo: [...last.sentTo, ...movement.sentTo],
        receivedOn: [...last.receivedOn, ...movement.receivedOn],
        inputVtxoIds: [...last.inputVtxoIds, ...movement.inputVtxoIds],
        outputVtxoIds: [...last.outputVtxoIds, ...movement.outputVtxoIds],
        createdAt: last.createdAt,
        completedAt: last.completedAt,
        paymentHash: last.paymentHash,
        lightningInvoice: last.lightningInvoice,
        claimTxid: last.claimTxid ?? movement.claimTxid,
      );
    } else {
      merged.add(movement);
    }
  }
  return merged;
}
