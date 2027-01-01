import 'dart:typed_data';

import 'package:coconut_wallet/ccos/features/ark/ark_balance.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_board.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_vtxo.dart';

/// 라이트닝으로 받을 BOLT11 인보이스
class ArkLightningInvoice {
  const ArkLightningInvoice({
    required this.invoice,
    required this.paymentHash,
    required this.amountSats,
    required this.feeSats,
  });

  final String invoice;
  final String paymentHash;
  final int amountSats;

  /// 받을 때 아크 서버가 [amountSats]에서 떼는 수수료
  final int feeSats;

  int get netAmountSats => amountSats - feeSats;
}

/// 보내기 실패. bark가 그 사이에 거래를 남겼으면 [movementId]
class ArkPaymentException implements Exception {
  ArkPaymentException(this.cause, {this.movementId});

  final Object cause;
  final int? movementId;

  @override
  String toString() => 'ArkPaymentException($cause, movement $movementId)';
}

/// 아크 서버 상태. unknown은 아직 확인 전
enum ArkServerStatus { unknown, online, down }

/// 아크 서버가 [ArkWalletService.serverTimeout] 안에 응답하지 않음
class ArkServerTimeoutException implements Exception {
  const ArkServerTimeoutException();

  @override
  String toString() => 'Ark server did not answer in time';
}

/// 서버 장애로 판단해 서버가 필요한 작업을 하지 않음
class ArkServerDownException implements Exception {
  const ArkServerDownException();

  @override
  String toString() => 'Ark server is down';
}

/// 서버가 이미 쓰였다고 거절한 VTXO. 같은 12단어를 쓰는 다른 지갑이 보내거나 갱신해 이 기기의 잔액이 예전 것임
bool isArkBalanceOutdatedError(Object? error) => _spentElsewhere.hasMatch('$error');

final _spentElsewhere = RegExp(
  r'is not spendable \(state: (spent|ln-spent|round-forfeit|offboard-forfeit)\)|vtxo \S+ has exited onchain|(?<!htlc )vtxo \S+ is already spent',
  caseSensitive: false,
);

abstract interface class ArkWalletBackend {
  Future<String> fingerprintOf(Uint8List mnemonic);
  Future<void> create(String fingerprint, Uint8List mnemonic, {required bool restore});
  Future<void> open(String fingerprint, Uint8List mnemonic);
  bool isOpen(String fingerprint);

  /// 12단어로 다시 복원해 서버의 최신 상태로 바꿈. [beforeCommit]까지 성공해야 예전 데이터를 지우고, 실패하면 되돌린 뒤 오류를 던짐
  Future<void> rebuild(String fingerprint, Uint8List mnemonic, {required Future<void> Function() beforeCommit});

  /// 백그라운드 동기화가 열 수 있게 bark 지갑을 닫아 데이터 폴더 잠금을 풂
  Future<void> close(String fingerprint);
  Future<ArkBalance> balance(String fingerprint);
  Future<bool> isRecoveryPending(String fingerprint);
  Future<List<String>> listFingerprints();
  Future<void> wipeAll();

  /// 우편함·라운드·라이트닝 받기 수령에 더해 만료가 다가온 VTXO 갱신도 서버에 맡김(자동 갱신, 늘 켬)
  Future<void> sync(String fingerprint);

  /// 아크 서버가 연결을 받고 응답까지 하는지. 응답 없이 멈춘 서버도 걸러 냄
  Future<bool> canReachServer();
  Future<List<ArkMovement>> history(String fingerprint);
  Future<String> newArkAddress(String fingerprint);
  Future<ArkLightningInvoice> createLightningInvoice(String fingerprint, int amountSats, {String? description});
  Future<bool> isLightningReceiveSettled(String fingerprint, String paymentHash);
  Future<int> estimateSendFee(String fingerprint, ArkPaymentRail rail, int amountSats);

  /// 이번 결제가 만든 송신 거래 ID. 식별할 수 없으면 null, 결제 오류는 [ArkPaymentException]
  Future<int?> send(
    String fingerprint,
    ArkPaymentRail rail,
    String destination,
    int amountSats, {
    bool invoiceHasAmount,
  });

  Future<List<ArkVtxo>> vtxos(String fingerprint);

  /// 아크 서버가 보는 체인의 현재 블록 높이
  Future<int?> tipHeight();

  /// 갱신 라운드에 들어가 있는 VTXO
  Future<Set<String>> renewingVtxoIds(String fingerprint);

  /// 아크 서버가 새 VTXO에 주는 수명(블록)
  Future<int?> vtxoLifetime(String fingerprint);

  Future<ArkBoardTerms> boardTerms(String fingerprint);

  /// 보딩할 새 주소. 부를 때마다 키를 하나 쓰므로 보딩이 끝날 때까지 다시 씀
  Future<ArkBoardFunding> boardFunding(String fingerprint);
  Future<int> estimateBoardFee(String fingerprint, int amountSats);

  /// 서명 전 펀딩 PSBT로 보딩을 등록. 이후 거래 ID가 고정되므로 RBF로 바꾸면 안 됨
  Future<void> board(String fingerprint, {required String unsignedPsbtBase64, required ArkBoardFunding funding});

  /// bark 체인 소스로 거래를 전송, 코코넛 노드 전송이 실패했을 때
  Future<String> broadcastTx(String fingerprint, String txHex);

  /// [amountSats]가 없으면 아크 잔액 전부(수수료는 금액에서 빠짐), 있으면 그 금액(수수료는 더해짐)
  Future<int> estimateExportFee(String fingerprint, String address, {int? amountSats});

  /// 아크 잔액을 [address]로 온체인 전송, 거래 ID
  Future<String> export(String fingerprint, String address, {int? amountSats});

  /// 서버 없이 출금할 수 있는 VTXO(잠기지 않고 만료되지 않은 것)와 예상 수수료
  Future<ArkExitQuote> estimateExit(String fingerprint);

  /// 출금 수수료 지갑으로 수수료를 보낼 주소
  Future<String> exitFeeAddress(String fingerprint);
  Future<bool> hasUnconfirmedExitFeeTransactions(String fingerprint, {required bool syncFirst});

  /// 출금 수수료 지갑에 남은 잔액
  Future<int> exitFeeBalanceSats(String fingerprint);

  /// 복원 전 주소에 남은 출금 수수료를 찾는 전체 검색. 한 번 성공하면 다시 하지 않음
  Future<void> scanExitFeeWallet(String fingerprint);
  ArkExitSteps exitSteps(String fingerprint);
}
