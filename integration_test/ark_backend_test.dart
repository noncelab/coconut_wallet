// Real bark against the local regtest stack, through ArkWalletService. Guards bark upgrades.
//
// 1. ./contrib/regtest/regtest.sh up -d, and fund the bark CLI counterparty once (contrib/regtest/README.md)
// 2. ./contrib/regtest/ark_test_helper.py
// 3. flutter test integration_test/ark_backend_test.dart -d <cloned simulator> --flavor regtest \
//      --dart-define-from-file=regtest.local.json
//
// Uninstalls the app at the end: run it on a simulator made for tests only.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_service.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _helper = 'http://127.0.0.1:18999';

Future<Map<String, dynamic>> _call(String path, {Map<String, Object>? query, Map<String, Object>? post}) async {
  final client = HttpClient();
  try {
    final uri = Uri.parse('$_helper$path').replace(queryParameters: query?.map((k, v) => MapEntry(k, '$v')));
    final request = post == null ? await client.getUrl(uri) : await client.postUrl(uri);
    if (post != null) {
      final bytes = utf8.encode(jsonEncode(post));
      request.headers.contentType = ContentType.json;
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    final response = await request.close();
    final body = jsonDecode(await response.transform(utf8.decoder).join()) as Map<String, dynamic>;
    if (response.statusCode != 200) throw StateError('helper $path: ${body['error']}');
    return body;
  } finally {
    client.close();
  }
}

Future<void> _mine([int blocks = 1]) => _call('/mine', query: {'n': blocks});

Uint8List _randomMnemonic() {
  final seed = Seed.random(mnemonicLength: 12, passphrase: Uint8List(0));
  try {
    return Uint8List.fromList(seed.mnemonic);
  } finally {
    seed.wipe();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final service = ArkWalletService();
  final mnemonic = _randomMnemonic();
  late String fp;

  Future<ArkMovement?> movement(bool Function(ArkMovement movement) test) async =>
      (await service.history(fp)).where(test).firstOrNull;

  /// [check]가 참이 될 때까지 동기화, [mineEvery]번마다 블록 하나
  Future<void> waitFor(
    String what,
    Future<bool> Function() check, {
    Duration timeout = const Duration(minutes: 3),
    int mineEvery = 0,
  }) async {
    final deadline = DateTime.now().add(timeout);
    for (var round = 1; DateTime.now().isBefore(deadline); round++) {
      await service.sync(fp);
      if (await check()) return;
      if (mineEvery > 0 && round % mineEvery == 0) await _mine();
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    fail('timed out waiting for $what');
  }

  setUpAll(() async {
    NetworkType.setNetworkType(NetworkType.regtest);
    await SharedPrefsRepository().init();
    await service.wipeAll();
    await _call('/height');
  });

  testWidgets('creates a wallet and reads the server terms', (tester) async {
    fp = await service.fingerprintOf(mnemonic);
    await service.create(fp, mnemonic, restore: false);

    expect(service.isOpen(fp), isTrue);
    expect(await service.listFingerprints(), contains(fp.toLowerCase()));
    expect(await service.newArkAddress(fp), startsWith('tark1'));
    expect((await service.balance(fp)).spendable, 0);
    final terms = await service.boardTerms(fp);
    expect(terms.minAmountSats, greaterThan(0));
    expect(await service.vtxoLifetime(fp), greaterThan(0));
    expect(await service.tipHeight(), greaterThan(0));
  });

  testWidgets('boards from an unsigned PSBT that another wallet signs', (tester) async {
    final funding = await service.boardFunding(fp);
    expect(funding.address, startsWith('bcrt1'));
    expect(await service.estimateBoardFee(fp, 100000), greaterThanOrEqualTo(0));

    final psbt = (await _call('/psbt', query: {'address': funding.address, 'sats': 100000}))['psbt'] as String;
    await service.board(fp, unsignedPsbtBase64: psbt, funding: funding);
    await _call('/signsend', post: {'psbt': psbt});
    await waitFor('the pending board', () async => (await service.balance(fp)).pendingBoard > 0);

    final terms = await service.boardTerms(fp);
    await _mine(terms.requiredConfirmations);
    await waitFor('the board to settle', () async => (await service.balance(fp)).spendable > 0, mineEvery: 3);
    final board = await movement((m) => m.kind == ArkMovementKind.board);
    expect(board?.status, ArkMovementStatus.successful);
  });

  testWidgets('receives an Ark payment', (tester) async {
    final before = (await service.balance(fp)).spendable;
    await _call('/bark/send', query: {'to': await service.newArkAddress(fp), 'sats': 5000});

    await waitFor('the Ark payment', () async => (await service.balance(fp)).spendable >= before + 5000);
    expect((await movement((m) => m.kind == ArkMovementKind.arkReceive))?.status, ArkMovementStatus.successful);
  });

  testWidgets('receives a Lightning payment while syncing', (tester) async {
    final invoice = await service.createLightningInvoice(fp, 3000, description: 'regression');
    expect(invoice.invoice, startsWith('lnbcrt'));
    expect(invoice.amountSats, 3000);

    final paying = _call('/bark/send', query: {'to': invoice.invoice});
    await waitFor(
      'the Lightning receive',
      () async =>
          (await movement((m) => m.kind == ArkMovementKind.lightningReceive))?.status == ArkMovementStatus.successful,
    );
    await paying;
  });

  testWidgets('sends an Ark payment', (tester) async {
    final before = (await service.balance(fp)).spendable;
    final address = (await _call('/bark/address'))['address'] as String;
    expect(await service.estimateSendFee(fp, ArkPaymentRail.ark, 4000), greaterThanOrEqualTo(0));

    final id = await service.send(fp, ArkPaymentRail.ark, address, 4000);
    expect(id, isNotNull);
    await waitFor(
      'the Ark send',
      () async => (await movement((m) => m.id == id))?.status == ArkMovementStatus.successful,
    );
    expect((await service.balance(fp)).spendable, lessThanOrEqualTo(before - 4000));
  });

  testWidgets('pays a Lightning invoice and settles once the payee claims', (tester) async {
    final invoice = (await _call('/bark/invoice', query: {'sats': 2500}))['invoice'] as String;
    expect(await service.estimateSendFee(fp, ArkPaymentRail.lightningInvoice, 2500), greaterThanOrEqualTo(0));

    final id = await service.send(fp, ArkPaymentRail.lightningInvoice, invoice, 2500, invoiceHasAmount: true);
    expect(id, isNotNull);
    await _call('/bark/claim');
    await waitFor(
      'the Lightning send',
      () async => (await movement((m) => m.id == id))?.status == ArkMovementStatus.successful,
    );
  });

  testWidgets('lists VTXOs with expiry and renews one through the server', (tester) async {
    final tip = (await service.tipHeight())!;
    final vtxos = await service.vtxos(fp);
    expect(vtxos, isNotEmpty);
    expect(vtxos.every((vtxo) => vtxo.expiryHeight > tip), isTrue);

    final lifetime = (await service.vtxoLifetime(fp))!;
    final expiring = await service.expiringVtxoIds(fp, lifetime + 10);
    expect(expiring, isNotEmpty);
    expect(await service.estimateRenewFee(fp, [expiring.first]), greaterThanOrEqualTo(0));

    await _mine(3);
    await service.renew(fp, [expiring.first]);
    await waitFor(
      'the renewal round',
      () async => !(await service.vtxos(fp)).any((vtxo) => vtxo.id == expiring.first),
      mineEvery: 3,
      timeout: const Duration(minutes: 5),
    );
    expect(await movement((m) => m.kind == ArkMovementKind.refresh), isNotNull);
  });

  testWidgets('exports part of the balance on-chain', (tester) async {
    final address = (await _call('/newaddress'))['address'] as String;
    expect(await service.estimateExportFee(fp, address, amountSats: 20000), greaterThan(0));

    final txid = await service.export(fp, address, amountSats: 20000);
    expect(txid, hasLength(64));
    await _mine();
    await waitFor(
      'the export',
      () async =>
          (await movement((m) => m.kind == ArkMovementKind.sendOnchain))?.status == ArkMovementStatus.successful,
      mineEvery: 2,
    );
  });

  testWidgets('restores the balance from the 12 words after the local data is gone', (tester) async {
    final before = (await service.balance(fp)).spendable;
    expect(before, greaterThan(0));

    await service.wipeAll();
    expect(await service.listFingerprints(), isEmpty);
    await service.create(fp, mnemonic, restore: true);
    await waitFor('the restore', () async {
      final pending = await service.isRecoveryPending(fp);
      final balance = await service.balance(fp);
      debugPrint(
        'RESTORE pending=$pending spendable=${balance.spendable}/$before refresh=${balance.needsRefresh} '
        'total=${balance.total} vtxos=${(await service.vtxos(fp)).length}',
      );
      return !pending && balance.spendable == before;
    });
  });

  testWidgets('exits without the server and returns the leftover fee to the paying wallet', (tester) async {
    final quote = await service.estimateExit(fp);
    expect(quote.vtxoIds, isNotEmpty);
    expect(quote.feeSats, greaterThan(0));

    // 1,000 sats 미만은 돌려주지 않으므로 반환 경로까지 보려고 여유를 더 넣음
    await _call(
      '/fund',
      query: {
        'address': await service.exitFeeAddress(fp),
        'btc': ((quote.fundingSats + 3000) / 1e8).toStringAsFixed(8),
      },
    );
    await _mine();
    final destination = (await _call('/newaddress'))['address'] as String;
    final feeWallet = (await _call('/newaddress'))['address'] as String;
    var session = ArkExitSession(
      vtxoIds: quote.vtxoIds,
      amountSats: quote.amountSats,
      destination: destination,
      fundingSats: quote.fundingSats,
      feeRateSatPerVb: quote.feeRateSatPerVb,
      firstExpiryHeight: quote.firstExpiryHeight,
      startedAt: DateTime.now(),
      claimFeeSats: quote.claimFeeSats,
      txTotal: quote.txCount,
      feeReturnAddress: feeWallet,
    );
    final steps = service.exitSteps(fp);
    final deadline = DateTime.now().add(const Duration(minutes: 10));
    while (!(session.phase == ArkExitPhase.done && session.feeReturned) && DateTime.now().isBefore(deadline)) {
      expect(session.phase, isNot(ArkExitPhase.failed), reason: '${session.failure}');
      final tip = await service.tipHeight();
      session = await nextArkExitState(steps, session, tipHeight: tip);
      final claimable = session.claimableHeight;
      if (session.phase == ArkExitPhase.waiting && claimable != null && tip != null && claimable > tip) {
        await _mine(claimable - tip + 1);
      } else {
        await _mine();
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    expect(session.phase, ArkExitPhase.done);
    expect(session.feeReturned, isTrue);
    expect(session.receivedSats, greaterThan(0));
    expect(session.returnedSats, greaterThan(0));
    expect(session.claimTxid, hasLength(64));
  });

  tearDownAll(() async {
    await service.wipeAll();
  });
}
