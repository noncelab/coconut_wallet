import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/repository/realm/address_repository.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/transaction_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../mock/transaction_mock.dart';
import '../../mock/wallet_mock.dart';
import 'test_realm_manager.dart';

/// 거래 기록 내보내기가 쓰는 일괄 조회(실제 Realm)
void main() {
  late TestRealmManager realmManager;
  late TransactionRepository transactions;

  setUp(() async {
    realmManager = await setupTestRealmManager();
    transactions = TransactionRepository(realmManager);
    final wallet = WalletMock.createSingleSigWalletItem();
    realmManager.realm.write(() {
      realmManager.realm.add(
        RealmWalletBase(
          wallet.id,
          wallet.colorIndex,
          wallet.iconIndex,
          wallet.descriptor,
          wallet.name,
          WalletType.singleSignature.name,
        ),
      );
    });
  });

  tearDown(() {
    realmManager.reset();
    realmManager.dispose();
  });

  test('목록의 블록 시각 검증 여부는 거래 하나씩 읽을 때와 같다', () async {
    const wallet = 1;
    final verified = TransactionMock.createMockTransactionRecord(
      transactionHash: 'verified',
      blockHeight: 810000,
      timestamp: DateTime.utc(2024, 1, 8),
    );
    final firstSeen = TransactionMock.createMockTransactionRecord(
      transactionHash: 'first-seen',
      blockHeight: 810001,
      timestamp: DateTime.utc(2024, 1, 9),
    );
    final conflicting = TransactionMock.createMockTransactionRecord(
      transactionHash: 'conflicting',
      blockHeight: 810002,
      timestamp: DateTime.utc(2024, 1, 10),
    );
    final pending = TransactionMock.createMockTransactionRecord(transactionHash: 'pending', blockHeight: 0);
    await transactions.addAllTransactions(wallet, [verified, firstSeen, conflicting, pending]);
    realmManager.realm.write(() {
      realmManager.realm.add(RealmBlockTimestamp(verified.blockHeight, verified.timestamp), update: true);
      // 같은 높이에 다른 시각이 적혀 있으면 증거가 아니다
      realmManager.realm.add(RealmBlockTimestamp(conflicting.blockHeight, DateTime.utc(2024, 1, 11)), update: true);
    });

    final list = transactions.getTransactionRecordListWithBlockTimes(wallet);
    expect(list.length, 4);
    for (final tx in list) {
      expect(
        tx.hasVerifiedBlockTime,
        transactions.getTransactionRecord(wallet, tx.transactionHash)!.hasVerifiedBlockTime,
        reason: tx.transactionHash,
      );
    }
    expect(
      {for (final tx in list) tx.transactionHash: tx.hasVerifiedBlockTime},
      {'verified': true, 'first-seen': false, 'conflicting': false, 'pending': false},
    );
    // 화면용 목록은 그대로다
    expect(
      transactions.getTransactionRecordList(wallet).map((tx) => tx.transactionHash),
      list.map((tx) => tx.transactionHash),
    );
  });

  test('주소 묶음에서 이 지갑의 주소만 한 번에 고른다', () {
    final addresses = AddressRepository(realmManager);
    realmManager.realm.write(() {
      realmManager.realm.add(RealmWalletAddress(1, 1, 'mine-receive', 0, false, "m/84'/0'/0'/0/0", true, 0, 0, 0));
      realmManager.realm.add(RealmWalletAddress(2, 1, 'mine-change', 0, true, "m/84'/0'/0'/1/0", true, 0, 0, 0));
      realmManager.realm.add(RealmWalletAddress(3, 2, 'other-wallet', 0, false, "m/84'/0'/0'/0/0", true, 0, 0, 0));
    });
    expect(addresses.filterOwnedAddresses(1, {'mine-receive', 'mine-change', 'other-wallet', 'outside'}), {
      'mine-receive',
      'mine-change',
    });
    expect(addresses.filterOwnedAddresses(1, {}), isEmpty);
  });
}
