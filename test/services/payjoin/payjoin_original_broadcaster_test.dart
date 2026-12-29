import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/model/error/app_error.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_original_broadcaster.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:flutter_test/flutter_test.dart';

const _originalHex =
    '0100000001d06050454abde3bdd947312b9f54439acb097608a47b0b36a23d76820a3a4044000000006a4730440220360e6c5348a85270a3b14b84780ad56cd189bd12848b125c488a678f5e0d95be022011e51cfd849e5d005fc5352885a954c756f6073de633545f6045c4ad96ac9be0012102742148dd2f73733ce36202798298e8294b42b5aabf1ba87a9bb9b0167abfb8dfffffffff01277c5d000000000016001424b3e9491f3eadd9862389d98480acf89bdab07800000000';

void main() {
  final original = Transaction.parse(_originalHex);
  late List<(int, Transaction)> marked;
  late List<int> broadcastWalletIds;

  PayjoinOriginalBroadcaster broadcaster({required Result<String> broadcast, bool onNode = false}) =>
      PayjoinOriginalBroadcaster(
        broadcast: (_, walletId) async {
          broadcastWalletIds.add(walletId);
          return broadcast;
        },
        isOnNode: (_) async => onNode,
        markInputsOutgoing: (walletId, tx) async => marked.add((walletId, tx)),
      );

  setUp(() {
    marked = [];
    broadcastWalletIds = [];
  });

  // 전송 기록은 지갑별로 남아서, 지갑을 모르면 노드가 거래를 보내지 않는다(PR #797)
  test('broadcasts with the wallet it belongs to', () async {
    await broadcaster(broadcast: Result.success(original.transactionHash)).send(original, walletId: 7);

    expect(broadcastWalletIds, [7]);
  });

  test('sends the Original and marks its inputs', () async {
    final sent = await broadcaster(broadcast: Result.success(original.transactionHash)).send(original, walletId: 7);

    expect(sent, isTrue);
    expect(marked, [(7, original)]);
  });

  test('counts an Original the receiver already sent', () async {
    final sent = await broadcaster(
      broadcast: Result.failure(ErrorCodes.networkError),
      onNode: true,
    ).send(original, walletId: 7);

    expect(sent, isTrue);
    expect(marked, [(7, original)]);
  });

  test('leaves the inputs alone when the Original was not sent', () async {
    final sent = await broadcaster(broadcast: Result.failure(ErrorCodes.networkError)).send(original, walletId: 7);

    expect(sent, isFalse);
    expect(marked, isEmpty);
  });
}
