import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/node/script_status.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/node_provider/subscription/subscription_service.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/subscription_repository.dart';
import 'package:coconut_wallet/services/model/response/electrum_response_types.dart';
import 'package:coconut_wallet/utils/electrum_utils.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../../../mock/script_sync_service_mock.dart';
import '../../../mock/wallet_mock.dart';

/// 새 주소로 들어온 미확정 거래가 멤풀에서 사라지면 Electrum은 그 주소의 상태를 null로 알린다.
/// 이때도 주소 잔액을 다시 조회해 지갑 잔액에서 사라진 미확정 금액을 빼야 한다.
void main() {
  const walletId = 903;

  setUp(ScriptSyncServiceMock.init);
  tearDown(() {
    ScriptSyncServiceMock.realmManager?.reset();
    ScriptSyncServiceMock.realmManager?.dispose();
  });

  Future<_DroppedDeposit> setUpDroppedDeposit() async {
    final wallet = WalletMock.createSingleSigWalletItem(id: walletId);
    final realm = ScriptSyncServiceMock.realmManager!.realm;
    realm.write(() {
      realm.add(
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
    final addresses = ScriptSyncServiceMock.addressRepository;
    await addresses.ensureAddressesInit(walletItemBase: wallet);
    await addresses.updateWalletUsedIndex(wallet, 0, isChange: false);
    await addresses.setWalletAddressUsed(wallet, 0, false);
    addresses.updateAddressBalance(walletId: wallet.id, index: 0, isChange: false, balance: Balance(546078, 0));
    ScriptSyncServiceMock.walletRepository.updateWalletBalance(wallet.id, Balance(546078, 0));

    final used = wallet.walletBase.getAddress(0);
    final fresh = wallet.walletBase.getAddress(1);
    final funding = Transaction.withInputsAndOutputs(
      [TransactionInput.forPayment(List.filled(64, 'b').join(), 0)],
      [TransactionOutput.forPayment(60000, 'bcrt1qq6hag67dl53wl99vzg42z8eyzfz2xlkvwk6f7m')],
      AddressType.p2wpkh,
    );
    final incoming = Transaction.withInputsAndOutputs(
      [TransactionInput.forPayment(funding.transactionHash, 0)],
      [TransactionOutput.forPayment(49848, fresh)],
      AddressType.p2wpkh,
    );

    var inMempool = false;
    final callbacks = <String, Function(String, String?)>{};
    final electrum = ScriptSyncServiceMock.electrumService;
    when(electrum.getBalance(any, any)).thenAnswer((call) async {
      final address = call.positionalArguments[1] as String;
      if (address == used) return GetBalanceRes(confirmed: 546078, unconfirmed: 0);
      return GetBalanceRes(confirmed: 0, unconfirmed: inMempool && address == fresh ? 49848 : 0);
    });
    when(electrum.unsubscribeScriptForWallet(any, any, walletId: anyNamed('walletId'))).thenAnswer((_) async => true);
    when(electrum.getTransaction(incoming.transactionHash)).thenAnswer((_) async => incoming.serialize());
    when(electrum.getTransaction(funding.transactionHash)).thenAnswer((_) async => funding.serialize());
    when(
      electrum.getPreviousTransactions(any, existingTxList: anyNamed('existingTxList')),
    ).thenAnswer((_) async => [funding]);
    when(electrum.getHistory(any, any)).thenAnswer(
      (call) async =>
          inMempool && call.positionalArguments[1] == fresh
              ? [GetTxHistoryRes(height: 0, txHash: incoming.transactionHash)]
              : <GetTxHistoryRes>[],
    );
    when(electrum.getUnspentList(any, any)).thenAnswer(
      (call) async =>
          inMempool && call.positionalArguments[1] == fresh
              ? [ListUnspentRes(height: 0, txHash: incoming.transactionHash, txPos: 0, value: 49848)]
              : <ListUnspentRes>[],
    );
    when(electrum.subscribeScriptForWallet(any, any, walletId: wallet.id, onUpdate: anyNamed('onUpdate'))).thenAnswer((
      call,
    ) async {
      final address = call.positionalArguments[1] as String;
      callbacks[address] = call.namedArguments[#onUpdate] as Function(String, String?);
      return address == used ? 'used_status' : null;
    });

    final subscriptions = SubscriptionService(
      electrum,
      ScriptSyncServiceMock.stateManager,
      addresses,
      SubscriptionRepository(ScriptSyncServiceMock.realmManager!),
      ScriptSyncServiceMock.createMockScriptSyncService(),
    );
    expect((await subscriptions.subscribeWallet(wallet)).isSuccess, isTrue);

    Future<void> notify(String? status) async {
      callbacks[fresh]!('scriptHash', status);
      await Future<void>.delayed(Duration.zero);
      await subscriptions.runExclusive(wallet.id, () async {});
    }

    return _DroppedDeposit(
      walletId: wallet.id,
      wallet: wallet,
      fresh: fresh,
      incomingTxHash: incoming.transactionHash,
      setInMempool: (value) => inMempool = value,
      notify: notify,
    );
  }

  Balance balance() {
    final b = ScriptSyncServiceMock.walletRepository.getWalletBalance(walletId)!;
    return Balance(b.confirmed, b.unconfirmed);
  }

  test('멤풀에서 사라진 입금의 미확정 잔액이 지갑 잔액에 남지 않는다', () async {
    final h = await setUpDroppedDeposit();
    h.setInMempool(true);
    await h.notify('incoming_status');
    expect((balance().confirmed, balance().unconfirmed), (546078, 49848));

    // 입금 거래가 대체되거나 밀려나 멤풀에서 사라짐: 이 주소의 이력이 없어져 상태가 null이 된다
    h.setInMempool(false);
    await h.notify(null);
    expect((balance().confirmed, balance().unconfirmed), (546078, 0));
  });

  test('사라진 입금이 다시 들어오면 실시간으로 다시 반영된다(거래 기록이 지워졌어도 구독 유지)', () async {
    final h = await setUpDroppedDeposit();
    h.setInMempool(true);
    await h.notify('incoming_status');
    ScriptSyncServiceMock.transactionRepository.deleteTransaction(walletId, [h.incomingTxHash]);
    h.setInMempool(false);
    await h.notify(null);
    verifyNever(
      ScriptSyncServiceMock.electrumService.unsubscribeScriptForWallet(any, h.fresh, walletId: anyNamed('walletId')),
    );

    h.setInMempool(true);
    await h.notify('incoming_again');
    expect((balance().confirmed, balance().unconfirmed), (546078, 49848));
  });

  test('이력이 없던 주소의 null 알림은 아무것도 다시 조회하지 않는다', () async {
    final h = await setUpDroppedDeposit();
    clearInteractions(ScriptSyncServiceMock.electrumService);
    await h.notify(null);
    verifyNever(ScriptSyncServiceMock.electrumService.getBalance(any, h.fresh));
    verifyNever(ScriptSyncServiceMock.electrumService.getHistory(any, h.fresh));
    expect((balance().confirmed, balance().unconfirmed), (546078, 0));
  });

  test('앱을 다시 켜면 이전 빌드가 남긴 사라진 입금의 미확정 잔액도 정리된다', () async {
    final wallet = WalletMock.createSingleSigWalletItem(id: walletId);
    final realm = ScriptSyncServiceMock.realmManager!.realm;
    realm.write(() {
      realm.add(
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
    final addresses = ScriptSyncServiceMock.addressRepository;
    await addresses.ensureAddressesInit(walletItemBase: wallet);
    await addresses.updateWalletUsedIndex(wallet, 1, isChange: false);
    await addresses.setWalletAddressUsed(wallet, 0, false);
    await addresses.setWalletAddressUsed(wallet, 1, false);
    addresses.updateAddressBalance(walletId: wallet.id, index: 0, isChange: false, balance: Balance(546078, 0));
    addresses.updateAddressBalance(walletId: wallet.id, index: 1, isChange: false, balance: Balance(0, 49848));
    ScriptSyncServiceMock.walletRepository.updateWalletBalance(wallet.id, Balance(546078, 49848));
    expect((balance().confirmed, balance().unconfirmed), (546078, 49848));

    final used = wallet.walletBase.getAddress(0);
    final electrum = ScriptSyncServiceMock.electrumService;
    when(electrum.getBalance(any, any)).thenAnswer(
      (call) async =>
          call.positionalArguments[1] == used
              ? GetBalanceRes(confirmed: 546078, unconfirmed: 0)
              : GetBalanceRes(confirmed: 0, unconfirmed: 0),
    );
    when(electrum.getHistory(any, any)).thenAnswer((_) async => <GetTxHistoryRes>[]);
    when(electrum.getUnspentList(any, any)).thenAnswer((_) async => <ListUnspentRes>[]);
    when(electrum.unsubscribeScriptForWallet(any, any, walletId: anyNamed('walletId'))).thenAnswer((_) async => true);
    when(
      electrum.subscribeScriptForWallet(any, any, walletId: wallet.id, onUpdate: anyNamed('onUpdate')),
    ).thenAnswer((call) async => call.positionalArguments[1] == used ? 'used_status' : null);

    final subscriptions = SubscriptionService(
      electrum,
      ScriptSyncServiceMock.stateManager,
      addresses,
      SubscriptionRepository(ScriptSyncServiceMock.realmManager!),
      ScriptSyncServiceMock.createMockScriptSyncService(),
    );
    expect((await subscriptions.subscribeWallet(wallet)).isSuccess, isTrue);

    expect((balance().confirmed, balance().unconfirmed), (546078, 0));
  });

  test('주소 잔액과 코인 합이 다르면 앱을 켤 때 그 주소의 코인을 다시 받는다', () async {
    final wallet = WalletMock.createSingleSigWalletItem(id: walletId);
    final realm = ScriptSyncServiceMock.realmManager!.realm;
    realm.write(() {
      realm.add(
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
    final addresses = ScriptSyncServiceMock.addressRepository;
    await addresses.ensureAddressesInit(walletItemBase: wallet);
    await addresses.updateWalletUsedIndex(wallet, 0, isChange: false);
    await addresses.setWalletAddressUsed(wallet, 0, false);
    addresses.updateAddressBalance(walletId: wallet.id, index: 0, isChange: false, balance: Balance(546078, 0));
    ScriptSyncServiceMock.walletRepository.updateWalletBalance(wallet.id, Balance(546078, 0));

    final used = wallet.walletBase.getAddress(0);
    final kept = List.filled(64, 'c').join();
    final dropped = List.filled(64, 'd').join();
    UtxoState coin(String hash, int amount) => UtxoState(
      transactionHash: hash,
      index: 0,
      amount: amount,
      derivationPath: "m/84'/1'/0'/0/0",
      blockHeight: 100,
      to: used,
      timestamp: DateTime(2026, 10, 30),
    );
    final utxos = ScriptSyncServiceMock.utxoRepository;
    await utxos.addAllUtxos(wallet.id, [coin(kept, 500304), coin(dropped, 45774)]);
    await utxos.deleteUtxoList(wallet.id, [getUtxoId(dropped, 0)]);

    final script = ElectrumUtil.getScriptForAddress(wallet.walletBase.addressType, used);
    await SubscriptionRepository(ScriptSyncServiceMock.realmManager!).updateScriptStatusList(wallet.id, [
      ScriptStatus(
        derivationPath: "m/84'/1'/0'/0/0",
        address: used,
        index: 0,
        isChange: false,
        scriptPubKey: script,
        status: 'used_status',
        timestamp: DateTime(2026, 10, 30),
      ),
    ]);

    final electrum = ScriptSyncServiceMock.electrumService;
    when(electrum.getBalance(any, any)).thenAnswer(
      (call) async =>
          call.positionalArguments[1] == used
              ? GetBalanceRes(confirmed: 546078, unconfirmed: 0)
              : GetBalanceRes(confirmed: 0, unconfirmed: 0),
    );
    when(electrum.getHistory(any, any)).thenAnswer((_) async => <GetTxHistoryRes>[]);
    when(electrum.getUnspentList(any, any)).thenAnswer(
      (call) async =>
          call.positionalArguments[1] == used
              ? [
                ListUnspentRes(height: 100, txHash: kept, txPos: 0, value: 500304),
                ListUnspentRes(height: 100, txHash: dropped, txPos: 0, value: 45774),
              ]
              : <ListUnspentRes>[],
    );
    when(electrum.unsubscribeScriptForWallet(any, any, walletId: anyNamed('walletId'))).thenAnswer((_) async => true);
    when(
      electrum.subscribeScriptForWallet(any, any, walletId: wallet.id, onUpdate: anyNamed('onUpdate')),
    ).thenAnswer((call) async => call.positionalArguments[1] == used ? 'used_status' : null);

    final subscriptions = SubscriptionService(
      electrum,
      ScriptSyncServiceMock.stateManager,
      addresses,
      SubscriptionRepository(ScriptSyncServiceMock.realmManager!),
      ScriptSyncServiceMock.createMockScriptSyncService(),
    );
    expect((await subscriptions.subscribeWallet(wallet)).isSuccess, isTrue);

    final spendable = utxos.getUtxosByStatus(wallet.id, UtxoStatus.unspent).fold<int>(0, (sum, u) => sum + u.amount);
    expect(spendable, 546078);
  });

  test('null 알림은 사용 인덱스를 되돌리거나 늘리지 않는다', () async {
    final h = await setUpDroppedDeposit();
    h.setInMempool(true);
    await h.notify('incoming_status');
    final usedIndex = h.wallet.receiveUsedIndex;
    h.setInMempool(false);
    await h.notify(null);
    expect(h.wallet.receiveUsedIndex, usedIndex);
  });
}

class _DroppedDeposit {
  _DroppedDeposit({
    required this.walletId,
    required this.wallet,
    required this.fresh,
    required this.incomingTxHash,
    required this.setInMempool,
    required this.notify,
  });

  final int walletId;
  final WalletItemBase wallet;
  final String fresh;
  final String incomingTxHash;
  final void Function(bool) setInMempool;
  final Future<void> Function(String?) notify;
}
