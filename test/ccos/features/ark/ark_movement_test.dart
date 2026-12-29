import 'package:bark_bitcoin/bark_bitcoin.dart' as bark;
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:flutter_test/flutter_test.dart';

bark.Movement _movement({
  int id = 1,
  String status = 'successful',
  String subsystem = 'bark.arkoor',
  String kind = 'receive',
  int effective = 1000,
  int fee = 0,
  List<String> sentTo = const [],
  List<String> receivedOn = const [],
  String createdAt = '2026-11-18T10:00:00Z',
  String metadata = '{}',
}) => bark.Movement(
  id: id,
  status: status,
  subsystemName: subsystem,
  subsystemKind: kind,
  metadataJson: metadata,
  intendedBalanceSats: effective,
  effectiveBalanceSats: effective,
  offchainFeeSats: fee,
  sentToAddresses: sentTo,
  receivedOnAddresses: receivedOn,
  inputVtxoIds: const [],
  outputVtxoIds: const [],
  exitedVtxoIds: const [],
  createdAt: createdAt,
  updatedAt: '2026-11-18T10:00:00Z',
  completedAt: '2026-11-18T10:00:05Z',
);

/// regtest에서 bark 0.9.0이 남긴 내보내기 거래. txid는 bitcoind decoderawtransaction으로 확인
const _offboardTx =
    '02000000000101124553023aabd2cc519bfcf86b4cf56051a60061a56743d7fb162845d5d031350200000000fdffffff03204e0000000000001600146fe964d4aa382682ad47c4d6e87efd2842e337184a0100000000000022512012ec9c81ce77b103728d8e6e8be0d67a7cd53bb9bc587ced28add8c8fa3e5126cb2e6d3b00000000225120b3965a7852c6adb1ee5d383d10da44af3fb306f22f79f1aedb716344474bfd9b0140aa3d6d2cc5f33e7abe99c9b4f6799b5eb46a03209a9638199d6a49ae5a29f173afd7bce94ac561885362ac7b7e2bd38bbd95d8d49bcc7aa8ff8ac59c3a327370cd1d0000';

void main() {
  test('fill and withdrawal movements expose their on-chain transaction ID', () {
    final board = ArkMovement.fromBark(
      _movement(
        subsystem: 'bark.board',
        kind: 'board',
        metadata:
            '{"chain_anchor":"2ab8f0983a3a482e0a69b88a3520b1c8754f83d2a0592f6dc47d1d12b65c71de:0","onchain_fee_sat":153}',
      ),
    );
    expect(board.onchainTxid, '2ab8f0983a3a482e0a69b88a3520b1c8754f83d2a0592f6dc47d1d12b65c71de');

    final withdrawal = ArkMovement.fromBark(
      _movement(
        subsystem: 'bark.offboard',
        kind: 'send_onchain',
        effective: -22530,
        metadata: '{"offboard_tx":"$_offboardTx"}',
      ),
    );
    expect(withdrawal.onchainTxid, '27445048622c642073159f1266258d821dea4d51c172d704e5031de459156faf');

    expect(ArkMovement.fromBark(_movement()).onchainTxid, isNull);
    expect(ArkMovement.fromBark(_movement(subsystem: 'bark.board', metadata: 'not json')).onchainTxid, isNull);
  });

  test('kinds follow the bark subsystem', () {
    expect(ArkMovement.fromBark(_movement()).kind, ArkMovementKind.arkReceive);
    expect(ArkMovement.fromBark(_movement(kind: 'send', effective: -500)).kind, ArkMovementKind.arkSend);
    expect(ArkMovement.fromBark(_movement(subsystem: 'bark.lightning_send')).kind, ArkMovementKind.lightningSend);
    expect(ArkMovement.fromBark(_movement(subsystem: 'bark.lightning_receive')).kind, ArkMovementKind.lightningReceive);
    expect(ArkMovement.fromBark(_movement(subsystem: 'bark.round')).kind, ArkMovementKind.refresh);
  });

  test('a send shows where it went, a receive where it arrived', () {
    final send = ArkMovement.fromBark(
      _movement(kind: 'send', effective: -500, sentTo: const ['{"type":"ark","value":"tark1abc"}']),
    );
    final receive = ArkMovement.fromBark(_movement(receivedOn: const ['{"type":"ark","value":"tark1me"}']));

    expect(send.isSend, isTrue);
    expect(send.counterparty, 'tark1abc');
    expect(receive.isSend, isFalse);
    expect(receive.counterparty, 'tark1me');
  });

  test('failed movements that changed nothing are hidden', () {
    expect(ArkMovement.fromBark(_movement(status: 'failed', effective: 0)).isVisibleInHistory, isFalse);
    expect(ArkMovement.fromBark(_movement(status: 'failed', effective: -10)).isVisibleInHistory, isTrue);
    expect(ArkMovement.fromBark(_movement(status: 'pending')).isPending, isTrue);
  });

  test('exits started together read as one movement', () {
    ArkMovement exit(int id, int sats, String at) =>
        ArkMovement.fromBark(_movement(id: id, subsystem: 'bark.exit', kind: 'start', effective: sats, createdAt: at));
    final board = ArkMovement.fromBark(_movement(id: 7, subsystem: 'bark.board', kind: 'board', effective: 50000));

    final merged = mergeArkExits([
      exit(11, -50000, '2026-11-18T12:35:12.255Z'),
      exit(10, -6255, '2026-11-18T12:35:12.248Z'),
      exit(9, -6255, '2026-11-18T12:35:12.244Z'),
      exit(8, -24680, '2026-11-18T12:35:12.235Z'),
      board,
      exit(3, -1000, '2026-11-18T09:00:00Z'),
    ]);

    expect(merged.map((movement) => movement.id), [11, 7, 3]);
    expect(merged.first.effectiveBalanceSats, -87190);
    expect(merged.first.kind, ArkMovementKind.exit);
  });

  test('exits found again on restore take the time of their claim block and stop reading as one', () {
    ArkMovement exit(int id, int sats) => ArkMovement.fromBark(
      _movement(id: id, subsystem: 'bark.exit', kind: 'start', effective: sats, createdAt: '2026-12-15T09:11:00Z'),
    );
    final first = exit(3, -82808).withClaim('claim-a', DateTime.utc(2026, 12, 15, 5, 52));
    final second = exit(2, -40000).withClaim('claim-b', DateTime.utc(2026, 12, 15, 7, 42));
    final merged = mergeArkExits([second, first]);

    expect(merged.map((movement) => movement.id), [2, 3]);
    expect(first.timestamp, DateTime.utc(2026, 12, 15, 5, 52));
    expect(first.claimTxid, 'claim-a');
  });

  test('an exit made in the app keeps its start time and gains the claim', () {
    final started = ArkMovement.fromBark(
      _movement(subsystem: 'bark.exit', kind: 'start', effective: -20000, createdAt: '2026-12-15T08:00:00Z'),
    ).withClaim('claim-c', DateTime.utc(2026, 12, 15, 8, 19));

    expect(started.createdAt, DateTime.utc(2026, 12, 15, 8));
    expect(started.claimTxid, 'claim-c');
  });
}
