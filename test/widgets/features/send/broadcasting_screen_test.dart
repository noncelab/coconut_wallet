import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/constants/lottie_path.dart';
import 'package:lottie/lottie.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/error/app_error.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/send/broadcasting_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/transaction_fee_bumping_screen.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_tween_button.dart';
import 'package:coconut_wallet/widgets/features/send/tag_inheritance_dialog.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_sheet.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:provider/provider.dart';

import '../../../fixtures/yubikey/yubikey_fakes.dart';
import '../../../mock/utxo_mock.dart';
import '../../../repository/realm/test_realm_manager.dart';

const _hash = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
final _source = getUtxoId(_hash, 0);

class _Auth extends Fake with ChangeNotifier implements AuthProvider {
  @override
  bool get isAuthEnabled => false;
}

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  final WalletItemBase wallet;
  _Wallets(this.wallet);
  @override
  WalletItemBase getWalletById(int id) => wallet;
  @override
  bool containsAddress(int id, String address, {bool? isChange}) => false;
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  BitcoinUnit get currentUnit => BitcoinUnit.sats;
  @override
  String get language => 'ko';
}

class _Connectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  @override
  bool get isInternetOn => true;
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  String getFiatPrice(int satoshiAmount, {FiatCode? fiatCode, bool showCurrencySymbol = true}) => '';
}

class _Transactions extends Fake with ChangeNotifier implements TransactionProvider {
  /// 수수료 올리기로 보낼 때 올리는 원래 거래(아직 대기 중)
  @override
  TransactionRecord? transaction;

  /// 올리던 원래 거래가 그사이 블록에 들어갔는지
  bool confirmed = false;
  @override
  bool hasTransactionConfirmed(int walletId, String txHash) => confirmed;
}

class _Node extends Fake with ChangeNotifier implements NodeProvider {
  int broadcasts = 0;
  final pending = Completer<Result<String>>();
  bool connected = true;
  Completer<bool>? reconnecting;
  @override
  String get host => 'localhost';
  @override
  Future<Result<BlockTimestamp>> getLatestBlock() async =>
      connected ? Result.success(BlockTimestamp(100, DateTime(2026))) : Result.failure(ErrorCodes.nodeConnectionError);
  @override
  Future<bool> reconnectWithoutWaitingForSync() => reconnecting?.future ?? Future.value(true);
  Completer<Result<String>>? lookup;
  @override
  Future<Result<String>> getTransaction(String txHash) =>
      lookup?.future ?? Future.value(Result.failure(ErrorCodes.nodeUnknown));
  @override
  Future<Result<String>> broadcast(Transaction transaction) {
    broadcasts++;
    return pending.future;
  }
}

class _NavigationObserver extends NavigatorObserver {
  final List<String?> navigated;
  _NavigationObserver(this.navigated);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null && route is PageRoute) navigated.add(route.settings.name);
  }
}

void main() {
  late TestRealmManager manager;
  late UtxoRepository repository;
  late _Node node;
  late String target;
  late String transactionHash;
  final navigated = <String?>[];
  final navigator = GlobalKey<NavigatorState>();

  setUpAll(() {
    NetworkType.setNetworkType(NetworkType.testnet);
    LocaleSettings.setLocaleSync(AppLocale.ko);
  });
  setUp(() {
    manager = TestRealmManager();
    repository = UtxoRepository(manager);
    node = _Node();
    addTearDown(node.dispose);
    navigated.clear();
  });
  tearDown(() => manager.dispose());

  List<String> tagIds(String utxoId) => repository.getUtxoTagsByTxHash(1, utxoId).value.map((tag) => tag.id).toList();

  Future<void> open(
    WidgetTester tester, {
    int count = 2,
    bool seedInput = true,
    bool pushed = false,
    FeeBumpingType? feeBumpingType,
  }) async {
    // 노드에 넘기기 직전에 유비키 잠금 상태를 읽는다: 꺼진 상태
    useGateWithLockOff();
    // Asset I/O must finish outside the fake clock before the send animation can start.
    await tester.runAsync(() => AssetLottie(TransactionLottiePath.checkSpinning).load());
    final vault = SingleSignatureVault.fromEntropy(Uint8List(16));
    final tx = Transaction.withInputsAndOutputs(
      [TransactionInput.forPayment(_hash, 0, sequence: 0xfffffffd)],
      [
        TransactionOutput.forPayment(
          999000,
          vault.getAddress(1, isChange: true),
          derivationPath: '${vault.derivationPath}/1/1',
          isChangeOutput: true,
        ),
      ],
      AddressType.p2wpkh,
    );
    tx.utxoList.add(Utxo(_hash, 0, 1000000, '${vault.derivationPath}/0/0'));
    tx.changeAddressDerivationPath = '${vault.derivationPath}/1/1';
    final psbt = Psbt.fromTransaction(tx, vault);
    final signed = Psbt.parse(vault.addSignatureToPsbt(psbt.serialize())).getSignedTransaction(AddressType.p2wpkh);
    transactionHash = signed.transactionHash;
    target = getUtxoId(transactionHash, 0);
    final send =
        SendInfoProvider()
          ..setWalletId(1)
          ..setTxWaitingForSign(psbt.serialize())
          ..setSignedResult(signed.serialize())
          ..setFeeBumpingType(feeBumpingType);
    final transactions =
        _Transactions()
          ..transaction =
              feeBumpingType == null
                  ? null
                  : TransactionRecord(
                    _hash,
                    DateTime(2026),
                    0,
                    TransactionType.sent,
                    null,
                    -1000,
                    100,
                    [],
                    [],
                    141,
                    DateTime(2026),
                  );
    manager.realm.write(() {
      if (seedInput) {
        manager.realm.add(
          UtxoMock.createUnspentRealmUtxo(walletId: 1, address: vault.getAddress(0), transactionHash: _hash),
        );
      }
      for (var i = 0; i < count; i++) {
        manager.realm.add(RealmUtxoTag('tag-$i', 1, 'tag-$i', i, DateTime(2026), utxoIdList: [_source]));
      }
    });
    final tags = UtxoTagProvider(repository);
    addTearDown(tags.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<SendInfoProvider>.value(value: send),
          ChangeNotifierProvider<WalletProvider>(
            create:
                (_) => _Wallets(
                  SinglesigWalletItem(id: 1, name: 'QA', colorIndex: 0, iconIndex: 0, descriptor: vault.descriptor),
                ),
          ),
          ChangeNotifierProvider<PreferenceProvider>(create: (_) => _Preferences()),
          ChangeNotifierProvider<AuthProvider>(create: (_) => _Auth()),
          ChangeNotifierProvider<ConnectivityProvider>(create: (_) => _Connectivity()),
          ChangeNotifierProvider<PriceProvider>(create: (_) => _Prices()),
          ChangeNotifierProvider<NodeProvider>.value(value: node),
          ChangeNotifierProvider<TransactionProvider>.value(value: transactions),
          ChangeNotifierProvider<UtxoTagProvider>.value(value: tags),
          Provider<UtxoRepository>.value(value: repository),
          Provider<TransactionDraftRepository>.value(value: TransactionDraftRepository(manager)),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          navigatorKey: navigator,
          navigatorObservers: [_NavigationObserver(navigated)],
          home: pushed ? const SizedBox() : const LoaderOverlay(child: BroadcastingScreen()),
          onGenerateRoute: (settings) {
            return MaterialPageRoute<void>(settings: settings, builder: (_) => const SizedBox());
          },
        ),
      ),
    );
    if (pushed) {
      navigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const LoaderOverlay(child: BroadcastingScreen())),
      );
    }
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  }

  testWidgets('an input that is no longer spendable shows send unavailable and never broadcasts', (tester) async {
    await open(tester, seedInput: false);

    expect(
      find.text(TextUtils.preventLineBreakInsideWords(t.broadcasting_screen.dialog.send_unavailable)),
      findsOneWidget,
    );
    expect(find.text(TextUtils.preventLineBreakInsideWords(t.alert.error_send.used_utxo_included)), findsOneWidget);
    expect(node.broadcasts, 0);
  });

  Future<void> tapSend(WidgetTester tester) async {
    await tester.tap(find.text(t.broadcasting_screen.btn_submit));
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> finish(WidgetTester tester, {bool success = true}) async {
    // Keep the two-second bound while advancing sequential animation timers.
    for (var frame = 0; frame < 20 && node.broadcasts == 0; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(node.broadcasts, 1);
    node.pending.complete(success ? Result.success(transactionHash) : Result.failure(ErrorCodes.broadcastError));
    bool completed() =>
        navigated.isNotEmpty ||
        find
            .text(TextUtils.preventLineBreakInsideWords(t.broadcasting_screen.dialog.tag_apply_failed))
            .evaluate()
            .isNotEmpty ||
        find.text(TextUtils.preventLineBreakInsideWords(t.broadcasting_screen.error_popup_title)).evaluate().isNotEmpty;
    // Native Realm commits need real async time as well as Flutter's fake-clock frames.
    for (var attempt = 0; !completed() && attempt < 100; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    }
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(completed(), isTrue, reason: 'Broadcast did not reach completion or a result dialog');
  }

  testWidgets('cancel consent preserves tags and allows opening consent again without broadcasting', (tester) async {
    await open(tester);
    await tapSend(tester);
    expect(find.byType(TagInheritanceDialog), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 300));
    expect(node.broadcasts, 0);
    expect(tagIds(_source), ['tag-0', 'tag-1']);
    expect(tagIds(target), isEmpty);
    await tapSend(tester);
    expect(find.byType(TagInheritanceDialog), findsOneWidget);
    expect(node.broadcasts, 0);
  });

  testWidgets('two rapid send callbacks create one consent and one pending network broadcast', (tester) async {
    await open(tester);
    // Dispatch both actual button callbacks before modal hit-testing can hide the second.
    final button = tester.widget<FixedBottomTweenButton>(find.byType(FixedBottomTweenButton));
    button.rightButtonClicked();
    button.rightButtonClicked();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TagInheritanceDialog), findsOneWidget);
    await tester.tap(find.text(t.alert.tag_apply.btn_apply));
    await finish(tester, success: false);
    expect(node.broadcasts, 1);
    expect(tagIds(_source), ['tag-0', 'tag-1']);
    expect(tagIds(target), isEmpty);
    expect(navigated, isEmpty);
    expect(find.text(TextUtils.preventLineBreakInsideWords(t.broadcasting_screen.error_popup_title)), findsOneWidget);
  });

  testWidgets('explicit decline sends once and clears consumed links without inheriting', (tester) async {
    await open(tester);
    await tapSend(tester);
    await tester.tap(find.text(t.alert.tag_apply.btn_without_tags));
    await finish(tester);
    expect(tagIds(_source), isEmpty);
    expect(tagIds(target), isEmpty);
    expect(repository.getUtxoTags(1).value, hasLength(2));
    expect(navigated, [AppRouteNames.broadcastingComplete]);
  });

  testWidgets('six candidates persist only the selected subset after real screen consent', (tester) async {
    await open(tester, count: 6);
    await tapSend(tester);
    await tester.tap(find.byKey(const ValueKey('tag-1')));
    await tester.tap(find.byKey(const ValueKey('tag-4')));
    await tester.pump();
    await tester.tap(find.text(t.alert.tag_apply.btn_apply));
    await finish(tester);
    expect(tagIds(_source), isEmpty);
    expect(tagIds(target), ['tag-1', 'tag-4']);
    expect(navigated, [AppRouteNames.broadcastingComplete]);
  });

  testWidgets('accepted send with tag storage failure warns then completes without resending', (tester) async {
    await open(tester);
    await tapSend(tester);
    await tester.tap(find.text(t.alert.tag_apply.btn_apply));
    expect(repository.deleteUtxoTag('tag-0').isSuccess, isTrue);

    await finish(tester);

    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text(TextUtils.preventLineBreakInsideWords(t.broadcasting_complete_screen.complete)),
      ),
      findsOneWidget,
    );
    expect(
      find.text(TextUtils.preventLineBreakInsideWords(t.broadcasting_screen.dialog.tag_apply_failed)),
      findsOneWidget,
    );
    expect(find.text(TextUtils.preventLineBreakInsideWords(t.broadcasting_screen.error_popup_title)), findsNothing);
    expect(navigated, isEmpty);
    expect(tagIds(_source), ['tag-1']);
    expect(tagIds(target), isEmpty);
    await tester.tap(find.text(t.OK));
    await tester.pumpAndSettle();
    expect(navigated, [AppRouteNames.broadcastingComplete]);
    expect(node.broadcasts, 1);
  });

  testWidgets('system back while waiting for the connection never sends, even if it returns during the pop', (
    tester,
  ) async {
    node.connected = false;
    node.reconnecting = Completer<bool>();
    await open(tester, count: 0, pushed: true);
    await tapSend(tester);
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(node.broadcasts, 0);

    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 50));
    node.reconnecting!.complete(true);
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byType(BroadcastingScreen), findsNothing);
    expect(node.broadcasts, 0);
  });

  testWidgets('going to the background while scrolling back up before sending cancels the send', (tester) async {
    await open(tester, count: 0);
    await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, -400));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.stateList<ScrollableState>(find.byType(Scrollable)).any((s) => s.position.pixels > 0), isTrue);

    await tapSend(tester);
    await tester.pump(const Duration(milliseconds: 100));
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(seconds: 2));
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    for (var frame = 0; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(node.broadcasts, 0);
    expect(find.text(t.broadcasting_screen.btn_submit), findsOneWidget);
  });

  testWidgets('a late confirmation after the unknown-result notice moves to the completion screen', (tester) async {
    node.lookup = Completer<Result<String>>();
    await open(tester, count: 0);
    await tapSend(tester);
    for (var frame = 0; frame < 20 && node.broadcasts == 0; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    node.pending.complete(Result.failure(ErrorCodes.nodeIsolateError));
    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(const Duration(milliseconds: 500));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(
      find.text(TextUtils.preventLineBreakInsideWords(t.broadcasting_screen.dialog.result_unknown_title)),
      findsOneWidget,
    );
    expect(navigated, isEmpty);

    node.lookup!.complete(Result.success(transactionHash));
    for (var attempt = 0; navigated.isEmpty && attempt < 100; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    }
    await tester.pump(const Duration(seconds: 1));

    expect(navigated, [AppRouteNames.broadcastingComplete]);
    expect(node.broadcasts, 1);
  });

  testWidgets('tapping save while a late confirmation is being finished opens the completion screen once', (
    tester,
  ) async {
    node.lookup = Completer<Result<String>>();
    await open(tester, count: 0);
    await tapSend(tester);
    for (var frame = 0; frame < 20 && node.broadcasts == 0; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    node.pending.complete(Result.failure(ErrorCodes.nodeIsolateError));
    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(const Duration(milliseconds: 500));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    await tester.tap(find.text(t.OK));
    await tester.pump(const Duration(milliseconds: 300));

    node.lookup!.complete(Result.success(transactionHash));
    await tester.pump();
    await tester.tap(find.text(t.transaction_draft.save));
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    }
    await tester.pump(const Duration(seconds: 1));

    expect(navigated, [AppRouteNames.broadcastingComplete]);
    expect(manager.realm.all<RealmTransactionDraft>(), isEmpty);
  });

  testWidgets('a late confirmation arriving while leaving with system back does not open the completion screen', (
    tester,
  ) async {
    node.lookup = Completer<Result<String>>();
    await open(tester, count: 0, pushed: true);
    await tapSend(tester);
    for (var frame = 0; frame < 20 && node.broadcasts == 0; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    node.pending.complete(Result.failure(ErrorCodes.nodeIsolateError));
    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(const Duration(milliseconds: 500));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    await tester.tap(find.text(t.OK));
    await tester.pump(const Duration(milliseconds: 300));

    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 50));
    node.lookup!.complete(Result.success(transactionHash));
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    }
    await tester.pump(const Duration(seconds: 1));

    expect(navigated, isNot(contains(AppRouteNames.broadcastingComplete)));
    expect(find.byType(BroadcastingScreen), findsNothing);
    expect(repository.getUtxoState(1, getUtxoId(_hash, 0))!.status, UtxoStatus.outgoing);
  });

  testWidgets('a node rejection for spent inputs shows the friendly message instead of the raw reason', (tester) async {
    await open(tester, count: 0);
    await tapSend(tester);
    for (var frame = 0; frame < 20 && node.broadcasts == 0; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    node.pending.complete(
      Result.failure(
        ErrorCodes.broadcastErrorWithMessage(
          {
            'code': 1,
            'message': 'the transaction was rejected by network rules.\n\nbad-txns-inputs-missingorspent\n[0200...]',
          }.toString(),
        ),
      ),
    );
    final friendly = find.text(TextUtils.preventLineBreakInsideWords(t.alert.error_send.used_utxo_included));
    for (var attempt = 0; friendly.evaluate().isEmpty && attempt < 40; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    }

    expect(friendly, findsOneWidget);
    expect(find.textContaining('missingorspent'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
  });

  // F1: 거래 상세에서 시작한 수수료 올리기(RBF)를 보내면 그 상세가 보낸 새 거래의 상세로 바뀌도록 새 거래를 남긴다.
  // 실패한 보내기와 일반 보내기는 남기지 않는다
  for (final (name, type, success) in [
    ('an RBF send', FeeBumpingType.rbf, true),
    ('a failed RBF send', FeeBumpingType.rbf, false),
    ('a plain send', null, true),
  ]) {
    testWidgets('$name ${type != null && success ? 'leaves' : 'leaves no'} sent txid for the transaction detail', (
      tester,
    ) async {
      RbfSentHandoff.take();
      await open(tester, count: 0, feeBumpingType: type);
      await tapSend(tester);
      await finish(tester, success: success);
      expect(RbfSentHandoff.take(), type != null && success ? transactionHash : isNull);
    });
  }

  for (final covered in [false, true]) {
    testWidgets(
      'a key failure of a watch-only send is reported ${covered ? 'never over a screen that covered it' : 'on its own screen'}',
      (tester) async {
        // 아이폰 NFC는 닫을 연결 시트가 없어서, 키 오류가 전송 애니메이션이 끝나기 전에 화면에 닿는다.
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        try {
          final hardware =
              FakeYubikeyNative()
                ..ios = true
                ..install();
          final lock = await testLock(FakeLockStorage());
          await open(tester, count: 0);
          YubikeyGate.service = lock.service;
          hardware.hold = Completer<void>();
          await tapSend(tester);
          for (var frame = 0; frame < 80 && lock.service.platform.activeRequestId == null; frame++) {
            await tester.pump(const Duration(milliseconds: 12));
          }
          expect(lock.service.platform.activeRequestId, isNotNull);
          await tester.pump(const Duration(milliseconds: 475));
          final failed = find.text(TextUtils.preventLineBreakInsideWords(t.broadcasting_screen.error_popup_title));

          hardware.error = PlatformException(code: 'TIMEOUT');
          hardware.hold!.complete();
          // 키 오류는 왔고 전송 애니메이션은 아직 끝나지 않았다. 그사이 다른 화면이 덮는다.
          for (var frame = 0; frame < 4; frame++) {
            await tester.pump(const Duration(milliseconds: 4));
          }
          expect(lock.service.platform.activeRequestId, isNull);
          expect(failed, findsNothing);
          if (covered) {
            unawaited(
              navigator.currentState!.push(
                MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('next page'))),
              ),
            );
          }
          for (var frame = 0; frame < 30; frame++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(node.broadcasts, 0);
          expect(failed, covered ? findsNothing : findsOneWidget);
          if (covered) {
            // 돌아오면 전송 화면은 다시 보낼 수 있는 상태다.
            navigator.currentState!.pop();
            navigated.clear();
            for (var frame = 0; frame < 10; frame++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
            hardware
              ..hold = null
              ..error = null;
            await tapSend(tester);
            await finish(tester);
            expect(navigated, [AppRouteNames.broadcastingComplete]);
          }
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }

  testWidgets('with the YubiKey lock on, a watch-only send asks the key before the node and reports why it stopped', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final hardware = FakeYubikeyNative()..install();
      final lock = await testLock(FakeLockStorage());
      hardware.calls.clear();
      await open(tester, count: 0);
      YubikeyGate.service = lock.service;
      int keyRequests() => hardware.calls.where((call) => call.method == 'authenticate').length;
      Future<void> send() async {
        await tapSend(tester);
        for (var frame = 0; frame < 20; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      final failed = find.text(TextUtils.preventLineBreakInsideWords(t.broadcasting_screen.error_popup_title));

      // 닫기: 안내 없이 원래 화면으로 돌아가고, 다시 보낼 수 있다.
      hardware.hold = Completer<void>();
      await send();
      expect(find.byType(YubikeyConnectSheet), findsOneWidget);
      expect(node.broadcasts, 0);
      await tester.tap(find.text(t.cancel));
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(node.broadcasts, 0);
      expect(failed, findsNothing);

      // 유비키 오류: 기존 전송 실패 안내에 사유가 한 번 보인다.
      hardware
        ..hold = null
        ..error = PlatformException(code: 'TIMEOUT');
      await send();
      expect(failed, findsOneWidget);
      expect(find.text(TextUtils.preventLineBreakInsideWords(t.yubikey_lock.errors.timeout)), findsOneWidget);
      expect(node.broadcasts, 0);
      await tester.tap(find.text(t.OK));
      await tester.pump(const Duration(milliseconds: 300));

      // 통과: 그때 노드에 한 번 넘긴다.
      hardware.error = null;
      await tapSend(tester);
      await finish(tester);
      expect(keyRequests(), 3);
      expect(navigated, [AppRouteNames.broadcastingComplete]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('M12 a watch-only send begun during resume waits for the write and requires the key', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final hardware = FakeYubikeyNative()..install();
      final storage = FakeLockStorage();
      final fixture = await testLock(storage);
      final lock = fixture.service;
      await lock.pauseForExpiry(
        YubikeyLockConfirmation.recovery(
          code: fixture.code,
          authenticateLocal: () async => true,
          isCurrent: () => true,
        ),
        isStillExpired: () => true,
      );
      await open(tester, count: 0);
      YubikeyGate.service = lock;
      final writing = storage.writeStarted = Completer<void>();
      final save = storage.writeGate = Completer<void>();
      final resuming = lock.resume(
        YubikeyLockConfirmation.key(ios: testAlerts, authenticateLocal: () async => true, isCurrent: () => true),
        mayResume: () => true,
        confirmPinStored: () async => true,
      );
      await writing.future;
      hardware.hold = Completer<void>();
      await tapSend(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(node.broadcasts, 0);
      expect(find.byType(YubikeyConnectSheet), findsNothing);
      save.complete();
      expect(await resuming, isTrue);
      for (var frame = 0; frame < 12; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(YubikeyConnectSheet), findsOneWidget);
      expect(node.broadcasts, 0);
      hardware.hold!.complete();
      await finish(tester);
      expect(node.broadcasts, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  // 수수료를 올리던 원거래가 확정되면, 보내기 전이든 유비키를 묻는 동안이든 같은 팝업(거래 자세히 보기)을 보여 준다.
  for (final during in [false, true]) {
    testWidgets('a fee bump whose original confirmed ${during ? 'while the key was asked' : 'before sending'} '
        'shows the confirmed popup with its details button', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final hardware = FakeYubikeyNative()..install();
        final lock = await testLock(FakeLockStorage());
        hardware.hold = Completer<void>();
        await open(tester, count: 0, feeBumpingType: FeeBumpingType.rbf);
        YubikeyGate.service = lock.service;
        final transactions =
            tester.element(find.byType(BroadcastingScreen)).read<TransactionProvider>() as _Transactions;
        transactions.confirmed = !during;
        Future<void> advance() async {
          for (var frame = 0; frame < 25; frame++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        await tapSend(tester);
        await advance();
        if (during) {
          expect(find.byType(YubikeyConnectSheet), findsOneWidget);
          transactions.confirmed = true;
          hardware.hold!.complete();
          await advance();
        }

        final description = t.transaction_fee_bumping_screen.dialog.confirmed_alert_description;
        expect(find.text(TextUtils.preventLineBreakInsideWords(description)), findsOneWidget);
        expect(find.text(t.view_tx_details), findsOneWidget);
        expect(find.text(TextUtils.preventLineBreakInsideWords(t.broadcasting_screen.error_popup_title)), findsNothing);
        expect(node.broadcasts, 0);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
