import 'dart:async';
import 'dart:io';

import 'package:coconut_wallet/constants/realm_constants.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/realm_manager.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:realm/realm.dart';

import '../../mock/transaction_mock.dart';
import '../../mock/utxo_mock.dart';
import '../../mock/wallet_mock.dart';

class _CountedAttempts extends Fake implements RealmResults<RealmIntegerId> {
  _CountedAttempts(this.rows, this.onRead);
  final RealmResults<RealmIntegerId> rows;
  final void Function() onRead;
  @override
  int get length => rows.length;
  @override
  Iterable<RealmIntegerId> where(bool Function(RealmIntegerId) test) => rows.where((row) {
    onRead();
    return test(row);
  });
}

// Pause before acquiring the write lock; a second Realm can commit a reservation.
class _QueuedRealm extends Realm {
  _QueuedRealm(super.config);
  Completer<void>? queued;
  Completer<void>? release;
  int attemptLookups = 0;
  int writeQueryRows = 0;
  bool failNoteDeletion = false;
  @override
  void deleteMany<T extends RealmObject>(Iterable<T> items) {
    if (failNoteDeletion && items.whereType<RealmIntegerId>().any((row) => row.key.startsWith('Inflight:'))) {
      throw StateError('interrupted marking write');
    }
    super.deleteMany(items);
  }

  @override
  RealmResults<T> query<T extends RealmObject>(String query, [List<Object?> args = const []]) {
    final result = super.query<T>(query, args);
    // Count materialized rows, not a native length probe.
    if (isInTransaction && T == RealmIntegerId && query == r'key BEGINSWITH $0' && args.single == 'Attempt:1:') {
      return _CountedAttempts(result as RealmResults<RealmIntegerId>, () => writeQueryRows++) as RealmResults<T>;
    }
    if (isInTransaction && (T == RealmUtxo || T == RealmIntegerId)) writeQueryRows += result.length;
    return result;
  }

  @override
  T? find<T extends RealmObject>(Object? primaryKey) {
    if (primaryKey is String && primaryKey.startsWith('Attempt:')) attemptLookups++;
    return super.find<T>(primaryKey);
  }

  @override
  Future<T> writeAsync<T>(T Function() callback, [CancellationToken? cancellationToken]) async {
    final pending = release;
    if (pending != null) {
      release = null;
      queued!.complete();
      await pending.future;
    }
    return super.writeAsync(callback, cancellationToken);
  }
}

void main() {
  final wallet = WalletMock.createSingleSigWalletItem();
  final payment = TransactionMock.createMockTransaction(toAddress: wallet.walletBase.getAddress(1), amount: 50000);
  final fundingHash = payment.inputs.single.transactionHash;
  final outpoint = getUtxoId(fundingHash, 0);
  late Directory directory;
  late _QueuedRealm syncRealm;
  late _QueuedRealm mainRealm;
  late UtxoRepository syncUtxos;
  late UtxoRepository mainUtxos;
  late UtxoState unspent;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('utxo_write_order_');
    final config = Configuration.local(
      realmAllSchemas,
      path: '${directory.path}/wallet.realm',
      schemaVersion: kRealmVersion,
    );
    syncRealm = _QueuedRealm(config);
    mainRealm = _QueuedRealm(config);
    syncUtxos = UtxoRepository(RealmManager.withRealm(syncRealm));
    mainUtxos = UtxoRepository(RealmManager.withRealm(mainRealm));
    final address = wallet.walletBase.getAddress(0);
    mainRealm.write(() {
      mainRealm.add(RealmWalletBase(1, 0, 0, wallet.descriptor, 'Synthetic QA', 'singleSignature'));
      mainRealm.add(UtxoMock.createUnspentRealmUtxo(walletId: 1, address: address, transactionHash: fundingHash));
    });
    unspent = mainUtxos.getUtxoState(1, outpoint)!;
  });
  tearDown(() async {
    syncRealm.close();
    mainRealm.close();
    await directory.delete(recursive: true);
  });

  for (final status in ['locked', 'incoming', 'wallet deleted']) {
    test('reservation checks $status inside its write after another Realm commits', () async {
      syncRealm.queued = Completer<void>();
      final release = syncRealm.release = Completer<void>();
      final reserving = syncUtxos.markUnspentInputsAsOutgoing(1, payment, unresolved: true);
      await syncRealm.queued!.future;
      mainRealm.write(() {
        if (status == 'wallet deleted') {
          mainRealm.delete(mainRealm.find<RealmWalletBase>(1)!);
        } else {
          mainRealm.find<RealmUtxo>('1:$outpoint')!.status = status;
        }
      });
      release.complete();
      await reserving;
      if (status == 'wallet deleted') {
        expect(mainUtxos.getReservationNumber(1), 0);
        expect(mainUtxos.hasUnresolvedSend(1), isFalse);
        expect(mainUtxos.getUtxoState(1, outpoint)!.status, UtxoStatus.unspent);
      } else {
        await mainUtxos.toggleUtxoLockStatus(1, outpoint);
        expect(mainUtxos.getUtxoState(1, outpoint)!.status, UtxoStatus.outgoing);
        expect(mainUtxos.getUtxoState(1, outpoint)!.spentByTransactionHash, payment.transactionHash);
        expect(mainUtxos.getUtxoState(1, outpoint)!.isCpfpable, isFalse);
        expect(mainUtxos.getValidatedSelectedUtxoList(1, [outpoint]).$1, isEmpty);
        expect(mainRealm.find<RealmPendingUtxoLock>('1:$outpoint') != null, status == 'locked');
      }
    });
  }

  test('B5 interruption rolls back the inputs, warning generation, consent and note deletion together', () async {
    const old = 'Unresolved:1:older';
    final txid = payment.transactionHash;
    final note = 'Inflight:1:$txid:$outpoint';
    mainRealm.write(() => mainRealm.addAll([RealmIntegerId(old, 7), RealmIntegerId(note, 9)]));
    syncRealm.failNoteDeletion = true;
    await expectLater(
      syncUtxos.markUnspentInputsAsOutgoing(1, payment, unresolved: true, approvedWarnings: {old: 7}),
      throwsStateError,
    );
    expect(mainUtxos.getUtxoState(1, outpoint)!.status, UtxoStatus.unspent);
    expect(mainRealm.find<RealmIntegerId>(old)!.value, 7);
    expect(mainRealm.find<RealmIntegerId>(note)!.value, 9);
    expect(mainRealm.find<RealmIntegerId>('Unresolved:1:$txid'), isNull);
    syncRealm.failNoteDeletion = false;
    await syncUtxos.markUnspentInputsAsOutgoing(1, payment, unresolved: true, approvedWarnings: {old: 7});
    expect(mainUtxos.getUtxoState(1, outpoint)!.spentByTransactionHash, txid);
    expect(mainRealm.find<RealmIntegerId>(old), isNull);
    expect(mainRealm.find<RealmIntegerId>(note), isNull);
    expect(mainRealm.find<RealmIntegerId>('Unresolved:1:$txid'), isNotNull);
  });
  test('release proof for T cannot release a spender changed by another sync write', () async {
    await mainUtxos.markUnspentInputsAsOutgoing(1, payment);
    final number = mainUtxos.getReservationNumber(1);
    syncRealm.queued = Completer<void>();
    final release = syncRealm.release = Completer<void>();
    final applying = syncUtxos.addAllUtxos(
      1,
      [unspent],
      release: (number: number, outpoints: {'1:$outpoint': payment.transactionHash}, current: () => true),
    );
    await syncRealm.queued!.future;
    final newer = TransactionMock.createMockTransaction(
      toAddress: unspent.to,
      amount: 49000,
      inputTransactionHash: fundingHash,
    );
    await mainUtxos.markUtxoAsOutgoing(1, newer);
    release.complete();
    await applying;
    expect(mainUtxos.getUtxoState(1, outpoint)!.spentByTransactionHash, newer.transactionHash);
  });

  for (final count in [100, 200, 500, 1000]) {
    for (final mode in ['one spender', 'distinct spenders', 'independent confirmations']) {
      test('confirmed input cleanup scales: $mode/$count', () async {
        final hashes = [for (var i = 1; i <= count; i++) i.toRadixString(16).padLeft(64, '0')];
        final payments = [
          for (final hash in hashes)
            TransactionMock.createMockTransaction(toAddress: unspent.to, amount: 50000, inputTransactionHash: hash),
        ];
        mainRealm.write(() {
          for (var i = 0; i < count; i++) {
            final spentBy = mode == 'one spender' ? payment.transactionHash : payments[i].transactionHash;
            mainRealm.add(
              UtxoMock.createOutgoingRealmUtxo(
                walletId: 1,
                address: unspent.to,
                transactionHash: hashes[i],
                spentByTransactionHash: spentBy,
              ),
            );
            mainRealm.add(RealmIntegerId('Broadcast:1:$spentBy', 100), update: true);
            mainRealm.add(RealmIntegerId('Attempt:1:${getUtxoId(hashes[i], 0)}:$spentBy', 0));
          }
        });
        mainRealm.writeQueryRows = 0;
        if (mode == 'independent confirmations') {
          for (final tx in payments) {
            await mainUtxos.deleteUtxosByTransaction(1, tx);
          }
        } else {
          await mainUtxos.deleteUtxoList(1, hashes.map((hash) => getUtxoId(hash, 0)).toList());
        }
        expect(mainUtxos.getUtxoStateList(1).map((u) => u.utxoId), [outpoint]);
        expect(mainRealm.query<RealmIntegerId>(r'key BEGINSWITH $0', ['Broadcast:1:']), isEmpty);
        expect(mainRealm.attemptLookups, 0, reason: 'no per-coin Attempt lookups');
        expect(
          mainRealm.writeQueryRows,
          lessThanOrEqualTo(count * 5),
          reason: 'cleanup query rows must scale linearly',
        );
      });
    }
  }
}
