import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/repository/realm/address_repository.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/repository/shared_preference/pending_receive_addresses.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../mock/wallet_mock.dart';
import 'test_realm_manager.dart';

void main() {
  late TestRealmManager realmManager;
  late AddressRepository addressRepository;
  late PendingReceiveAddresses pending;
  final SinglesigWalletItem wallet = WalletMock.createSingleSigWalletItem();
  final walletId = wallet.id;

  String addressAt(int index) => wallet.walletBase.getAddress(index, isChange: false);

  PendingReceiveAddress entry(int index, PendingReceiveReason reason) =>
      PendingReceiveAddress(walletId: walletId, address: addressAt(index), index: index, reason: reason);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = SharedPrefsRepository()..setSharedPreferencesForTest(await SharedPreferences.getInstance());
    pending = PendingReceiveAddresses(prefs);
    realmManager = await setupTestRealmManager();
    addressRepository = AddressRepository(realmManager, pendingReceiveAddresses: pending);
    realmManager.realm.write(() {
      realmManager.realm.add(
        RealmWalletBase(
          walletId,
          wallet.colorIndex,
          wallet.iconIndex,
          wallet.descriptor,
          wallet.name,
          WalletType.singleSignature.name,
          generatedReceiveIndex: 19,
        ),
      );
      for (var index = 0; index < 20; index++) {
        realmManager.realm.add(
          RealmWalletAddress(
            getWalletAddressId(walletId, index, addressAt(index)),
            walletId,
            addressAt(index),
            index,
            false,
            '${wallet.walletBase.derivationPath}/0/$index',
            false,
            0,
            0,
            0,
          ),
        );
      }
    });
  });

  tearDown(() {
    realmManager.reset();
    realmManager.dispose();
  });

  test('without pending addresses the next unused address is unchanged', () {
    expect(addressRepository.getReceiveAddress(walletId).index, 0);
    expect(addressRepository.getReceiveAddressMap()[walletId]!.index, 0);
  });

  test('pending addresses in a row are skipped without being marked used', () async {
    await pending.add(entry(0, PendingReceiveReason.arkExit));
    await pending.add(entry(1, PendingReceiveReason.arkExitFeeReturn));
    expect(addressRepository.getReceiveAddress(walletId).index, 2);
    expect(addressRepository.getReceiveAddressMap()[walletId]!.index, 2);
    expect(addressRepository.getUsedIndexes(walletId).$1, -1);
  });

  test('releasing a pending address makes it the receive address again', () async {
    await pending.add(entry(0, PendingReceiveReason.arkExit));
    expect(addressRepository.getReceiveAddress(walletId).index, 1);
    await pending.remove(addressAt(0));
    expect(addressRepository.getReceiveAddress(walletId).index, 0);
  });

  test('a pending address for another wallet does not affect this wallet', () async {
    await pending.add(
      PendingReceiveAddress(walletId: walletId + 1, address: 'other', index: 0, reason: PendingReceiveReason.arkExit),
    );
    expect(addressRepository.getReceiveAddress(walletId).index, 0);
  });

  test('entries survive a round trip and keep their reason', () async {
    await pending.add(entry(3, PendingReceiveReason.arkExitFeeReturn));
    await pending.add(entry(3, PendingReceiveReason.arkExit));
    expect(pending.read().length, 1);
    expect(pending.reasonOf(walletId, addressAt(3)), PendingReceiveReason.arkExit);
    expect(pending.indexesOf(walletId), {3: PendingReceiveReason.arkExit});
  });
}
