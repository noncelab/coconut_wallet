import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:coconut_design_system/coconut_design_system.dart' show CoconutColors, CoconutLayout;
import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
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
import 'package:coconut_wallet/model/wallet/transaction_draft.dart';
import 'package:coconut_wallet/widgets/common/overlays/coconut_loading_overlay.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/view_model/send/broadcasting_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/send/broadcasting_screen.dart';
import 'package:coconut_wallet/screens/send/broadcasting_complete_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/transaction_fee_bumping_screen.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_tween_button.dart';
import 'package:coconut_wallet/widgets/features/send/tag_inheritance_dialog.dart';
import 'package:coconut_wallet/widgets/features/transaction/card/transaction_warning_card.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_sheet.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader, PlatformException, SystemChannels, SystemSoundType, rootBundle;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:provider/provider.dart';

import '../../../fixtures/yubikey/yubikey_fakes.dart';
import '../../../mock/utxo_mock.dart';
import '../../../fixtures/cjk_test_font.dart';
import '../../../fixtures/thai_test_font.dart';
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
  String get language => LocaleSettings.currentLocale.languageCode;
}

class _Connectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  _Connectivity(this.isInternetOn);
  @override
  final bool isInternetOn;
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
  Future<void> Function()? beforeProbeReturns;
  final reconnectEntered = Completer<void>();
  final reconnectReturned = Completer<void>();
  Future<void> Function()? beforeReconnectReturns;
  @override
  String get host => 'localhost';
  @override
  Future<Result<BlockTimestamp>> getLatestBlock() async {
    await beforeProbeReturns?.call();
    return connected
        ? Result.success(BlockTimestamp(100, DateTime(2026)))
        : Result.failure(ErrorCodes.nodeConnectionError);
  }

  @override
  Future<bool> reconnectWithoutWaitingForSync() async {
    if (!reconnectEntered.isCompleted) reconnectEntered.complete();
    final connected = await (reconnecting?.future ?? Future.value(true));
    await beforeReconnectReturns?.call();
    if (!reconnectReturned.isCompleted) reconnectReturned.complete();
    return connected;
  }

  Completer<Result<String>>? lookup;
  @override
  Future<Result<String>> getTransaction(String txHash) =>
      lookup?.future ?? Future.value(Result.failure(ErrorCodes.nodeUnknown));
  @override
  Future<Result<String>> broadcast(Transaction transaction, {int? walletId}) {
    broadcasts++;
    return pending.future;
  }
}

class _DelayedDrafts extends Fake implements TransactionDraftRepository {
  final TransactionDraft draft;
  final Future<void> ready;
  _DelayedDrafts(this.draft, this.ready);

  @override
  Future<Result<TransactionDraft>> getSignedDraft(int draftId) async {
    await ready;
    return Result.success(draft);
  }
}

class _DelayedTagWrite extends UtxoRepository {
  final started = Completer<void>();
  final release = Completer<void>();

  _DelayedTagWrite(super.manager);

  @override
  Future<Result<void>> applyInheritedTags(
    int walletId, {
    required List<String> sourceUtxoIds,
    required List<String> targetUtxoIds,
    required List<String> tagIds,
  }) async {
    started.complete();
    await release.future;
    return super.applyInheritedTags(
      walletId,
      sourceUtxoIds: sourceUtxoIds,
      targetUtxoIds: targetUtxoIds,
      tagIds: tagIds,
    );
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
  late String signedRaw;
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
    bool animated = false,
    bool online = true,
    Completer<void>? draftRead,
    FutureOr<void> Function()? beforeOpen,
    void Function()? firstFrame,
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
    final signedPsbt = vault.addSignatureToPsbt(psbt.serialize());
    final signed = Psbt.parse(signedPsbt).getSignedTransaction(AddressType.p2wpkh);
    transactionHash = signed.transactionHash;
    signedRaw = signed.serialize();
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
      manager.realm.add(RealmWalletBase(1, 0, 0, vault.descriptor, 'QA', 'singleSignature'));
      if (seedInput) {
        manager.realm.add(
          UtxoMock.createUnspentRealmUtxo(walletId: 1, address: vault.getAddress(0), transactionHash: _hash),
        );
      }
      for (var i = 0; i < count; i++) {
        manager.realm.add(RealmUtxoTag('tag-$i', 1, 'tag-$i', i, DateTime(2026), utxoIdList: [_source]));
      }
    });
    final screen = LoaderOverlay(
      child: BroadcastingScreen(
        animateHotWalletEntry: animated,
        signedTransactionDraftId: draftRead == null ? null : 7,
      ),
    );
    final drafts =
        draftRead == null
            ? TransactionDraftRepository(manager)
            : _DelayedDrafts(
              TransactionDraft(
                id: 7,
                walletId: 1,
                createdAt: DateTime(2026),
                recipients: const [],
                feeRate: 1,
                isMaxMode: false,
                txWaitingForSign: psbt.serialize(),
                signedPsbtBase64Encoded: signedPsbt,
              ),
              draftRead.future,
            );
    await beforeOpen?.call();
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
          ChangeNotifierProvider<ConnectivityProvider>(create: (_) => _Connectivity(online)),
          ChangeNotifierProvider<PriceProvider>(create: (_) => _Prices()),
          ChangeNotifierProvider<NodeProvider>.value(value: node),
          ChangeNotifierProvider<TransactionProvider>.value(value: transactions),
          ChangeNotifierProvider<UtxoTagProvider>.value(value: tags),
          Provider<UtxoRepository>.value(value: repository),
          Provider<TransactionDraftRepository>.value(value: drafts),
        ],
        child: MaterialApp(
          theme: withThaiFontFallback(
            buildCoconutThemeData(variant: CoconutThemeVariant.dark),
            before: const ['Pretendard', cjkTestFontFamily],
          ),
          navigatorKey: navigator,
          navigatorObservers: [_NavigationObserver(navigated)],
          home: pushed ? const SizedBox() : screen,
          onGenerateRoute: (settings) {
            return MaterialPageRoute<void>(settings: settings, builder: (_) => const SizedBox());
          },
        ),
      ),
    );
    if (pushed) {
      navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => screen));
    }
    if (pushed) await tester.pump();
    firstFrame?.call();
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
    String popupText(String text) =>
        LocaleSettings.currentLocale == AppLocale.ko ? TextUtils.preventLineBreakInsideWords(text) : text;
    bool completed() =>
        navigated.isNotEmpty ||
        find.text(popupText(t.broadcasting_screen.dialog.tag_apply_failed)).evaluate().isNotEmpty ||
        find.text(popupText(t.broadcasting_screen.dialog.result_unknown_title)).evaluate().isNotEmpty ||
        find.text(popupText(t.broadcasting_screen.error_popup_title)).evaluate().isNotEmpty;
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

  Finder getConsent() => find.bySemanticsLabel(t.broadcasting_screen.unresolved_send_consent);
  Finder getReview() => find.bySemanticsLabel(t.broadcasting_screen.review_warning);
  Finder getStatus() => find.bySemanticsLabel(t.broadcasting_screen.unresolved_send_acknowledged);

  void expectWarningState(WidgetTester tester, {required bool accepted}) {
    final copy = t.broadcasting_screen;
    expect(find.semantics.byLabel(accepted ? copy.unresolved_send_consent : copy.review_warning), findsNothing);
    expect(find.semantics.byLabel(copy.unresolved_send_acknowledged), accepted ? findsOneWidget : findsNothing);
    expect(
      tester.getSemantics(accepted ? getReview() : getConsent()),
      containsSemantics(
        label: accepted ? t.broadcasting_screen.review_warning : t.broadcasting_screen.unresolved_send_consent,
        isButton: true,
        isFocusable: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
  }

  Finder getWarning() => find.text(
    LocaleSettings.currentLocale == AppLocale.ko
        ? TextUtils.preventLineBreakInsideWords(t.broadcasting_screen.dialog.unresolved_send)
        : t.broadcasting_screen.dialog.unresolved_send,
    findRichText: true,
  );
  bool sendEnabled(WidgetTester tester) =>
      tester
          .widget<ShrinkAnimationButton>(
            find.ancestor(
              of: find.text(t.broadcasting_screen.btn_submit),
              matching: find.byType(ShrinkAnimationButton),
            ),
          )
          .isActive;

  for (final walletId in [null, 1, 11]) {
    testWidgets('unresolved gate skips absent, same txid or other wallet markers (wallet=$walletId)', (tester) async {
      await open(
        tester,
        count: 0,
        beforeOpen: () {
          if (walletId != null) {
            manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:$walletId:$transactionHash', 7)));
          }
        },
      );
      final key = 'Unresolved:$walletId:$transactionHash';
      expect(getWarning(), findsNothing);
      expect(getConsent(), findsNothing);
      expect(sendEnabled(tester), isTrue);
      await tapSend(tester);
      expect(find.byType(CoconutPopup), findsNothing);
      if (walletId != null) expect(manager.realm.find<RealmIntegerId>(key)?.value, 7);
      await finish(tester, success: false);
      final title =
          walletId == 1 ? t.broadcasting_screen.dialog.result_unknown_title : t.broadcasting_screen.error_popup_title;
      expect(find.text(TextUtils.preventLineBreakInsideWords(title)), findsOneWidget);
    });
  }

  Future<void> waitFor(
    WidgetTester tester,
    bool Function() ready,
    String signal, {
    Duration step = const Duration(milliseconds: 50),
  }) async {
    for (var frame = 0; !ready() && frame < 150; frame++) {
      await tester.pump(step);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(ready(), isTrue, reason: signal);
  }

  for (final outcome in [
    'prep',
    'back',
    'connection failure',
    'port error',
    'lost replies',
    'rejection',
    'success',
    'unknown',
  ]) {
    testWidgets('unresolved gate keeps cancellations and acknowledges $outcome', (tester) async {
      final preparing = outcome == 'prep';
      final waiting = preparing || outcome == 'back' || outcome == 'connection failure';
      node.connected = !waiting;
      if (waiting) node.reconnecting = Completer<bool>();
      if (waiting && !preparing) {
        node.beforeProbeReturns = () async {
          await Future.wait([manager.realm.writeAsync(() {}), Future<void>.delayed(const Duration(seconds: 10))]);
        };
      }
      final reconnectWrite = Completer<void>();
      if (outcome == 'back') {
        node.beforeReconnectReturns = () async {
          await manager.realm.writeAsync(() {});
          reconnectWrite.complete();
          await Future<void>.delayed(const Duration(seconds: 3));
        };
      }
      final preserved = ['Unresolved:11:old', 'Attempt:1:$_source:old', 'Broadcast:1:old'];
      final keys = ['Unresolved:1:old', 'Unresolved:1:older', 'Reservation:1', ...preserved];
      await open(
        tester,
        pushed: true,
        beforeOpen: () => manager.realm.write(() => manager.realm.addAll(keys.map((key) => RealmIntegerId(key, 7)))),
      );
      final route = ModalRoute.of(tester.element(find.byType(BroadcastingScreen)))!;
      var routeCompleted = false;
      route.completed.then((_) => routeCompleted = true);
      Finder choice(String label) => find.descendant(of: find.byType(CoconutPopup), matching: find.text(label));
      expect(getWarning(), findsOneWidget);
      expect(sendEnabled(tester), isFalse);
      await tapSend(tester);
      expect(find.byType(CoconutPopup), findsNothing);
      expect(find.byType(TagInheritanceDialog), findsNothing);
      expect(node.broadcasts, 0);
      for (final cancelTags in [true, false]) {
        await tester.tap(getConsent());
        await tester.pump();
        expect(sendEnabled(tester), isTrue);
        expect(node.broadcasts, 0);
        await tapSend(tester);
        for (var frame = 0; find.byType(TagInheritanceDialog).evaluate().isEmpty && frame < 30; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        }
        expect(find.byType(TagInheritanceDialog), findsOneWidget);
        if (cancelTags) {
          await tester.binding.handlePopRoute();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.byType(TagInheritanceDialog), findsNothing);
        }
        expect(keys.map((key) => manager.realm.find<RealmIntegerId>(key)?.value), everyElement(7));
        expect(node.broadcasts, 0);
      }
      if (waiting && !preparing) await tester.runAsync(manager.holdWriteLock);
      await tester.tap(find.text(t.alert.tag_apply.btn_apply));
      await tester.pump();
      if (!preparing) {
        await waitFor(
          tester,
          () => waiting ? node.reconnectEntered.isCompleted : node.broadcasts == 1,
          waiting ? 'reconnect entry' : 'broadcast submitted',
          step: const Duration(milliseconds: 100),
        );
      }
      expect(node.broadcasts, waiting ? 0 : 1);
      final enteredAt = tester.binding.clock.now();
      if (preparing || outcome == 'back') {
        await tester.runAsync(manager.holdWriteLock);
        await tester.binding.handlePopRoute();
        await tester.pump();
      }
      if (waiting) {
        node.reconnecting!.complete(outcome == 'back');
      } else {
        manager.realm.write(() {
          if (outcome != 'port error') {
            manager.realm.add(RealmIntegerId('Broadcast:1:$transactionHash', 9));
            manager.realm.add(RealmIntegerId('Inflight:1:$transactionHash:$_source', 8));
          }
          manager.realm.add(RealmIntegerId('Unresolved:1:after-consent', 10));
          if (outcome == 'success') manager.realm.find<RealmIntegerId>('Unresolved:1:older')!.value = 11;
        });
        if (['unknown', 'port error', 'lost replies'].contains(outcome)) await tester.runAsync(manager.holdWriteLock);
        node.pending.complete(
          outcome == 'success'
              ? Result.success(transactionHash)
              : Result.failure(
                outcome == 'unknown'
                    ? UnansweredBroadcast(ErrorCodes.nodeUnknown, fromRpc: true)
                    : outcome == 'port error'
                    ? UnansweredBroadcast(ErrorCodes.nodeIsolateError, fromRpc: false)
                    : outcome == 'lost replies'
                    ? ErrorCodes.nodeIsolateError
                    : ErrorCodes.broadcastError,
              ),
        );
      }
      final cancelled = preparing || outcome == 'back';
      final uncertain = ['unknown', 'port error', 'lost replies'].contains(outcome);
      if (cancelled) {
        if (!preparing) {
          // Keep the connection deadline open while waiting for the native write.
          await waitFor(tester, () => reconnectWrite.isCompleted, 'reconnect write released', step: Duration.zero);
        }
        await waitFor(
          tester,
          () => routeCompleted && (preparing || node.reconnectReturned.isCompleted),
          'cancelled route and pending reconnect completed',
          step: const Duration(milliseconds: 100),
        );
        expect(find.byType(BroadcastingScreen), findsNothing);
        expect(node.reconnectEntered.isCompleted, !preparing);
        if (!preparing) expect(tester.binding.clock.now().difference(enteredAt), lessThan(const Duration(seconds: 5)));
        if (preparing) await tester.runAsync(() => manager.realm.writeAsync(() {}).timeout(const Duration(seconds: 4)));
      } else if (outcome == 'success') {
        await waitFor(tester, () => navigated.contains(AppRouteNames.broadcastingComplete), 'completion route');
      } else {
        if (uncertain) {
          await waitFor(
            tester,
            () =>
                manager.realm.find<RealmIntegerId>('Unresolved:1:$transactionHash') != null &&
                repository.getUtxoState(1, _source)!.spentByTransactionHash == transactionHash,
            'unknown result and its inputs committed',
            step: const Duration(milliseconds: 200),
          );
        }
        final title =
            uncertain ? t.broadcasting_screen.dialog.result_unknown_title : t.broadcasting_screen.error_popup_title;
        await waitFor(
          tester,
          () => choice(TextUtils.preventLineBreakInsideWords(title)).evaluate().isNotEmpty,
          'result dialog',
        );
      }
      final acknowledged = outcome == 'success' || outcome == 'unknown';
      expect(manager.realm.find<RealmIntegerId>('Unresolved:1:old')?.value, acknowledged ? isNull : 7);
      expect(
        manager.realm.find<RealmIntegerId>('Unresolved:1:older')?.value,
        outcome == 'success'
            ? 11
            : acknowledged
            ? isNull
            : 7,
      );
      if (!waiting) expect(manager.realm.find<RealmIntegerId>('Unresolved:1:after-consent')?.value, 10);
      expect(manager.realm.find<RealmIntegerId>('Unresolved:1:$transactionHash') != null, uncertain);
      expect(preserved.map((key) => manager.realm.find<RealmIntegerId>(key)?.value), everyElement(7));
      expect(manager.realm.find<RealmIntegerId>('Reservation:1')?.value, acknowledged || uncertain ? 8 : 7);
      expect(node.broadcasts, waiting ? 0 : 1);
      expect(navigated.contains(AppRouteNames.broadcastingComplete), outcome == 'success');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 20));
    });
  }

  Future<void> waitForUnknown(WidgetTester tester) => waitFor(
    tester,
    () =>
        find
            .text(TextUtils.preventLineBreakInsideWords(t.broadcasting_screen.dialog.result_unknown_title))
            .evaluate()
            .isNotEmpty,
    'unknown result dialog',
    step: const Duration(milliseconds: 500),
  );

  testWidgets('B8 offline same-transaction retry shows its existing unknown result without sending', (tester) async {
    await open(
      tester,
      count: 0,
      online: false,
      beforeOpen:
          () => manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:$transactionHash', 7))),
    );
    await tapSend(tester);
    await waitForUnknown(tester);
    expect(manager.realm.find<RealmIntegerId>('Unresolved:1:$transactionHash')!.value, 7);
    expect(node.broadcasts, 0);
  });

  testWidgets('consent dims while pressed, then the warning collapses and can be reviewed', (tester) async {
    await open(
      tester,
      count: 0,
      beforeOpen: () => manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:old', 7))),
    );
    final card = find.byType(TransactionWarningCard);
    final expanded = tester.getSize(card);
    final consent = getConsent();
    final label = find.descendant(of: consent, matching: find.byType(RichText));
    final foreground = tester.element(card).coconutColors.appLockWarningForeground;
    TextStyle labelStyle() => tester.renderObject<RenderParagraph>(label).text.style!;
    expectWarningState(tester, accepted: false);
    expect(labelStyle().color, foreground);
    expect(labelStyle().decorationColor, foreground);
    expect(labelStyle().decoration, TextDecoration.underline);

    final bounds = tester.getRect(consent);
    final touch = bounds.topRight + const Offset(-4, 3);
    final topPadding = Rect.fromLTRB(bounds.left, bounds.top, bounds.right, tester.getTopLeft(label).dy).deflate(1);
    expect(topPadding.contains(touch), isTrue);
    final gesture = await tester.startGesture(touch);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 16));
    expect(labelStyle().color, foreground.withValues(alpha: 0.5));
    expect(labelStyle().decorationColor, foreground.withValues(alpha: 0.5));
    expect(labelStyle().decoration, TextDecoration.underline);
    expect(find.ancestor(of: label, matching: find.byType(CoconutUnderlinedButton)), findsOneWidget);
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.ancestor(of: consent, matching: find.byType(RepaintBoundary)).first,
      );
      final image = await (boundary.debugLayer! as OffsetLayer).toImage(
        boundary.globalToLocal(topPadding.topLeft) & topPadding.size,
      );
      addTearDown(image.dispose);
      final rgba = (await image.toByteData())!.buffer.asUint8List();
      final colors = {
        for (var i = 0; i < rgba.length; i += 4) Color.fromARGB(rgba[i + 3], rgba[i], rgba[i + 1], rgba[i + 2]),
      };
      expect(colors, {CoconutColors.warningAmber});
    });

    final body = tester.getSize(getWarning());
    await gesture.up();
    await tester.pump();
    expect(sendEnabled(tester), isTrue);
    await tester.pump(const Duration(milliseconds: 90));
    final mid = tester.getSize(card);
    final outgoing = find.ancestor(of: getWarning(), matching: find.byType(FadeTransition)).first;
    expect(tester.widget<FadeTransition>(outgoing).opacity.value, inExclusiveRange(0, 1));
    expect(tester.getSize(getWarning()), body);
    await tester.pump(const Duration(milliseconds: 210));
    expect(mid.height, inExclusiveRange(tester.getSize(card).height, expanded.height));
    expect(mid.width, expanded.width);
    expectWarningState(tester, accepted: true);

    await tester.tap(getReview());
    await tester.pump();
    expect(sendEnabled(tester), isFalse);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getSize(card), expanded);
    expectWarningState(tester, accepted: false);
    expect(node.broadcasts, 0);
  });

  testWidgets(
    'each warning action sends one Android click sound and one tap semantics event',
    (tester) async {
      await open(
        tester,
        count: 0,
        beforeOpen: () => manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:old', 7))),
      );
      final sounds = <String>[];
      var semanticTaps = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemSound.play') sounds.add(call.arguments as String);
        return null;
      });
      messenger.setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, (event) async {
        if (event is Map && event['type'] == 'tap') semanticTaps++;
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        messenger.setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, null);
      });

      for (final action in [getConsent(), getReview()]) {
        sounds.clear();
        semanticTaps = 0;
        await tester.tap(action);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(sounds, [SystemSoundType.click.toString()]);
        expect(semanticTaps, 1);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('reduced motion switches between warning states immediately', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open(
      tester,
      count: 0,
      beforeOpen: () => manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:old', 7))),
    );
    final card = find.byType(TransactionWarningCard);
    final height = tester.getSize(card).height;
    await tester.tap(getConsent());
    await tester.pump();
    expect(tester.getSize(card).height, lessThan(height));
    expectWarningState(tester, accepted: true);
    await tester.tap(getReview());
    await tester.pump();
    expect(tester.getSize(card).height, height);
    expectWarningState(tester, accepted: false);
  });

  testWidgets('R5d sync removes the warning and enables send on the open screen', (tester) async {
    const key = 'Unresolved:1:old';
    await open(
      tester,
      count: 0,
      beforeOpen: () => manager.realm.write(() => manager.realm.add(RealmIntegerId(key, 1))),
    );
    expect(sendEnabled(tester), isFalse);
    manager.realm.write(() => manager.realm.delete(manager.realm.find<RealmIntegerId>(key)!));
    await waitFor(tester, () => getConsent().evaluate().isEmpty, 'sync cleared the warning');
    expect(sendEnabled(tester), isTrue);
  });

  testWidgets('R5d a new warning re-expands the card and clears consent on the open screen', (tester) async {
    const key = 'Unresolved:1:old';
    await open(
      tester,
      count: 0,
      beforeOpen: () => manager.realm.write(() => manager.realm.add(RealmIntegerId(key, 1))),
    );
    final card = find.byType(TransactionWarningCard);
    final expanded = tester.getSize(card);
    await tester.tap(getConsent());
    await tester.pump();
    expect(sendEnabled(tester), isTrue);
    await tester.pump(const Duration(milliseconds: 300));
    expectWarningState(tester, accepted: true);
    expect(tester.getSize(card).height, lessThan(expanded.height));
    manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:new', 2)));
    await waitFor(tester, () => !sendEnabled(tester), 'new warning requires fresh consent');
    await tester.pump(const Duration(milliseconds: 300));
    expectWarningState(tester, accepted: false);
    expect(tester.getSize(card), expanded);
  });

  for (final change in ['added', 'recreated', 'removed']) {
    testWidgets('F2 consent excludes a warning $change between render and tap-up', (tester) async {
      const old = 'Unresolved:1:old';
      const other = 'Unresolved:1:other';
      await open(
        tester,
        count: 0,
        beforeOpen:
            () => manager.realm.write(() {
              manager.realm.add(RealmIntegerId(old, 7));
              if (change == 'removed') manager.realm.add(RealmIntegerId(other, 8));
            }),
      );
      final gesture = await tester.startGesture(tester.getCenter(getConsent()));
      manager.realm.write(() {
        if (change == 'added') manager.realm.add(RealmIntegerId(other, 8));
        if (change == 'recreated') {
          manager.realm.delete(manager.realm.find<RealmIntegerId>(old)!);
          manager.realm.add(RealmIntegerId(old, 9));
        }
        if (change == 'removed') manager.realm.delete(manager.realm.find<RealmIntegerId>(other)!);
      });
      await gesture.up();
      await tester.pump();
      expectWarningState(tester, accepted: false);
      expect(sendEnabled(tester), isFalse);
      await tapSend(tester);
      expect(node.broadcasts, 0);
      expect(manager.realm.find<RealmIntegerId>(old)!.value, change == 'recreated' ? 9 : 7);
      expect(manager.realm.find<RealmIntegerId>(other)?.value, change == 'added' ? 8 : null);
      await tester.tap(getConsent());
      await tester.pump();
      expect(sendEnabled(tester), isTrue);
      await tapSend(tester);
      await waitFor(tester, () => node.broadcasts == 1, 'fresh consent permits one broadcast');
      manager.realm.write(() => manager.realm.add(RealmIntegerId('Inflight:1:$transactionHash:$_source', 1)));
      await finish(tester);
      expect(manager.realm.find<RealmIntegerId>(old), isNull);
      expect(manager.realm.find<RealmIntegerId>(other), isNull);
    });
  }

  testWidgets('F2 lifting a finger after a new warning is rendered requires another tap', (tester) async {
    const key = 'Unresolved:1:old';
    await open(
      tester,
      count: 0,
      beforeOpen: () => manager.realm.write(() => manager.realm.add(RealmIntegerId(key, 7))),
    );
    final vm = tester.element(getConsent()).read<BroadcastingViewModel>();
    final gesture = await tester.startGesture(tester.getCenter(getConsent()));
    manager.realm.write(() => manager.realm.find<RealmIntegerId>(key)!.value = 8);
    await waitFor(tester, () => vm.warnings[key] == 8, 'updated warning generation');
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(sendEnabled(tester), isFalse);
    expect(node.broadcasts, 0);
    await tester.tap(getConsent());
    await tester.pump();
    expect(sendEnabled(tester), isTrue);
  });

  testWidgets('F2 the last connection check rejects a rendered set that lost a warning', (tester) async {
    const keep = 'Unresolved:1:keep';
    const removed = 'Unresolved:1:removed';
    node.connected = false;
    node.reconnecting = Completer<bool>();
    await open(
      tester,
      count: 0,
      beforeOpen:
          () => manager.realm.write(() {
            manager.realm.addAll([RealmIntegerId(keep, 1), RealmIntegerId(removed, 2)]);
          }),
    );
    await tester.tap(getConsent());
    await tester.pump();
    await tapSend(tester);
    await waitFor(tester, () => node.reconnectEntered.isCompleted, 'entered reconnect');
    manager.realm.write(() => manager.realm.delete(manager.realm.find<RealmIntegerId>(removed)!));
    node.reconnecting!.complete(true);
    await waitFor(
      tester,
      () => node.broadcasts > 0 || (getConsent().evaluate().isNotEmpty && !sendEnabled(tester)),
      'send or renewed consent',
    );
    expect(node.broadcasts, 0);
    expectWarningState(tester, accepted: false);
    expect(manager.realm.find<RealmIntegerId>(keep)!.value, 1);
  });

  testWidgets('B7 a new generation while reconnecting cancels the send and asks again', (tester) async {
    const key = 'Unresolved:1:old';
    node.connected = false;
    node.reconnecting = Completer<bool>();
    await open(
      tester,
      count: 0,
      beforeOpen: () => manager.realm.write(() => manager.realm.add(RealmIntegerId(key, 7))),
    );
    await tester.tap(getConsent());
    await tester.pump();
    await tapSend(tester);
    await tester.pump(const Duration(seconds: 1));
    manager.realm.write(() => manager.realm.find<RealmIntegerId>(key)!.value = 8);
    node.reconnecting!.complete(true);
    await waitFor(tester, () => getConsent().evaluate().isNotEmpty && !sendEnabled(tester), 'returned to consent');
    expect(sendEnabled(tester), isFalse);
    expectWarningState(tester, accepted: false);
    expect(node.broadcasts, 0);
    expect(manager.realm.find<RealmIntegerId>(key)!.value, 8);
  });

  for (final duringDialog in [false, true]) {
    testWidgets('A8 a checked screen reads new keys directly, during tag selection=$duringDialog', (tester) async {
      await open(
        tester,
        beforeOpen: () => manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:old', 7))),
      );
      await tester.tap(getConsent());
      await tester.pump();
      final send = tester.widget<FixedBottomTweenButton>(find.byType(FixedBottomTweenButton)).rightButtonClicked;
      if (duringDialog) await tapSend(tester);
      manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:new', 8)));
      if (duringDialog) {
        await tester.tap(find.text(t.alert.tag_apply.btn_apply));
      } else {
        send();
      }
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(TagInheritanceDialog), findsNothing);
      expect(getConsent(), findsOneWidget);
      expect(sendEnabled(tester), isFalse);
      expect(node.broadcasts, 0);
    });
  }

  testWidgets('restart warns in-screen before sending a different coin', (tester) async {
    await open(
      tester,
      count: 0,
      beforeOpen: () async {
        final spent = UtxoMock.createUnspentRealmUtxo(walletId: 1, address: 'other', transactionHash: 'b' * 64);
        manager.realm.write(() {
          manager.realm.add(spent);
          manager.realm.add(RealmIntegerId('Broadcast:1:lost', -1));
          manager.realm.add(RealmIntegerId('Inflight:1:lost:${getUtxoId(spent.transactionHash, spent.index)}', 7));
        });
        await tester.runAsync(repository.recoverInterruptedBroadcasts);
      },
    );
    expect(getWarning(), findsOneWidget);
    expect(getConsent(), findsOneWidget);
    expect(sendEnabled(tester), isFalse);
    expect(repository.getUtxoState(1, _source)!.status, UtxoStatus.unspent);
    expect(node.broadcasts, 0);
  });

  testWidgets('the animated entry includes the warning and disabled send on its first frame', (tester) async {
    late Rect firstBounds;
    await open(
      tester,
      animated: true,
      beforeOpen: () => manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:old', 7))),
      firstFrame: () {
        expect(getWarning(), findsOneWidget);
        firstBounds = tester.getRect(getWarning());
        expect(sendEnabled(tester), isFalse);
      },
    );
    expect(tester.getRect(getWarning()), firstBounds);
  });

  testWidgets('a signed draft waits for its transaction ID before showing the single send button', (tester) async {
    final ready = Completer<void>();
    await open(
      tester,
      count: 0,
      draftRead: ready,
      beforeOpen: () => manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:old', 7))),
      firstFrame: () {
        expect(find.byType(CoconutLoadingOverlay), findsOneWidget);
        expect(find.text(t.broadcasting_screen.btn_submit), findsNothing);
        ready.complete();
      },
    );
    expect(getWarning(), findsOneWidget);
    expect(sendEnabled(tester), isFalse);
    await tapSend(tester);
    expect(node.broadcasts, 0);
    await tester.tap(getConsent());
    await tester.pump();
    expect(sendEnabled(tester), isTrue);
    expect(node.broadcasts, 0);
  });

  testWidgets('a marker arriving during tag selection returns to the warning before sending', (tester) async {
    await open(tester);
    await tapSend(tester);
    expect(find.byType(TagInheritanceDialog), findsOneWidget);
    manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:old', 7)));
    await tester.tap(find.text(t.alert.tag_apply.btn_apply));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(getWarning(), findsOneWidget);
    expect(sendEnabled(tester), isFalse);
    expect(node.broadcasts, 0);
  });

  for (final consent in [false, true]) {
    testWidgets('leaving with consent=$consent never sends', (tester) async {
      await open(
        tester,
        pushed: true,
        beforeOpen: () => manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:old', 7))),
      );
      if (consent) {
        await tester.tap(getConsent());
        await tester.pump();
        expect(sendEnabled(tester), isTrue);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(BroadcastingScreen), findsNothing);
      expect(node.broadcasts, 0);
      expect(repository.hasUnresolvedSend(1), isTrue);
      navigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const LoaderOverlay(child: BroadcastingScreen())),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(getWarning(), findsOneWidget);
      expectWarningState(tester, accepted: false);
      expect(sendEnabled(tester), isFalse);
      expect(node.broadcasts, 0);
    });
  }

  testWidgets('a marker arriving after entry blocks the pending send and shows the step', (tester) async {
    await open(tester, count: 0);
    expect(getConsent(), findsNothing);
    manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:old', 7)));
    await tapSend(tester);
    expect(getConsent(), findsOneWidget);
    expect(sendEnabled(tester), isFalse);
    expect(node.broadcasts, 0);
    await tester.tap(getConsent());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expectWarningState(tester, accepted: true);
    expect(sendEnabled(tester), isTrue);
    await tester.tap(getReview());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expectWarningState(tester, accepted: false);
    expect(sendEnabled(tester), isFalse);
    expect(node.broadcasts, 0);
  });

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

  testWidgets('a double tap on Send after accepting the warning broadcasts once', (tester) async {
    await open(
      tester,
      count: 0,
      beforeOpen: () => manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:old', 7))),
    );
    await tester.tap(getConsent());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expectWarningState(tester, accepted: true);
    expect(sendEnabled(tester), isTrue);
    final send = find.text(t.broadcasting_screen.btn_submit);
    await tester.tap(send);
    await tester.tap(send);
    await finish(tester, success: false);
    expect(node.broadcasts, 1);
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
    final tags = _DelayedTagWrite(manager);
    repository = tags;
    node.lookup = Completer<Result<String>>();
    await open(tester, count: 0);
    await tapSend(tester);
    for (var frame = 0; frame < 20 && node.broadcasts == 0; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // A slow first reply and the subsequent lookup timeout have independent clocks.
    Future<void>.delayed(
      const Duration(seconds: 8),
      () => node.pending.complete(Result.failure(ErrorCodes.nodeIsolateError)),
    );
    await waitForUnknown(tester);
    expect(
      find.text(TextUtils.preventLineBreakInsideWords(t.broadcasting_screen.dialog.result_unknown_title)),
      findsOneWidget,
    );
    expect(navigated, isEmpty);

    node.lookup!.complete(Result.success(signedRaw));
    await waitFor(tester, () => tags.started.isCompleted, 'accepted transaction is applying its tags');
    manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:other', 7)));
    await waitFor(tester, () => getConsent().evaluate().isNotEmpty || navigated.isNotEmpty, 'warning update');
    expect(navigated, isEmpty, reason: 'A warning notification cannot finish the route while tags are pending');
    tags.release.complete();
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
    await waitForUnknown(tester);
    await tester.tap(find.text(t.OK));
    await tester.pump(const Duration(milliseconds: 300));

    node.lookup!.complete(Result.success(signedRaw));
    await tester.pump();
    await tester.tap(find.text(t.transaction_draft.save));
    await waitFor(
      tester,
      () => find.byType(BroadcastingCompleteScreen).evaluate().isNotEmpty,
      'completion screen mounted',
    );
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
    await waitForUnknown(tester);
    await tester.tap(find.text(t.OK));
    await tester.pump(const Duration(milliseconds: 300));

    final tags = tester.element(find.byType(BroadcastingScreen)).read<UtxoTagProvider>();
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 50));
    node.lookup!.complete(Result.success(signedRaw));
    await waitFor(
      tester,
      () => tags.isUpdatedTagList && find.byType(BroadcastingScreen).evaluate().isEmpty,
      'late finalize and route exit',
    );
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

  testWidgets('a key failure on a resend of a transaction whose result is unknown keeps the check-history notice', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final hardware = FakeYubikeyNative()..install();
      final lock = await testLock(FakeLockStorage());
      // 거래 ID는 open()이 서명하면서 정하므로, 표식은 그 뒤에 부르는 beforeOpen에서 만든다.
      String key() => 'Unresolved:1:$transactionHash';
      await open(
        tester,
        count: 0,
        beforeOpen: () => manager.realm.write(() => manager.realm.add(RealmIntegerId(key(), 7))),
      );
      YubikeyGate.service = lock.service;
      hardware.error = PlatformException(code: 'TIMEOUT');
      await tapSend(tester);
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final popup = tester.widget<CoconutPopup>(find.byType(CoconutPopup));
      expect(popup.title, t.broadcasting_screen.dialog.result_unknown_title);
      expect(popup.description, '${t.yubikey_lock.errors.timeout}\n\n${t.broadcasting_screen.dialog.result_unknown}');
      expect(node.broadcasts, 0);
      expect(manager.realm.find<RealmIntegerId>(key())!.value, 7);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a late success of the first send while the key is asked again opens the completion screen on close', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final hardware = FakeYubikeyNative()..install();
      final lock = await testLock(FakeLockStorage());
      node.lookup = Completer<Result<String>>();
      await open(tester, count: 0);
      YubikeyGate.service = lock.service;
      // 첫 시도: 유비키를 지나 노드에 넘겼지만 답이 늦어 결과를 모른다.
      await tapSend(tester);
      for (var frame = 0; frame < 20 && node.broadcasts == 0; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      Future<void>.delayed(
        const Duration(seconds: 8),
        () => node.pending.complete(Result.failure(ErrorCodes.nodeIsolateError)),
      );
      await waitForUnknown(tester);
      await tester.tap(find.text(t.OK));
      await tester.pump(const Duration(milliseconds: 300));

      // 다시 보내는 유비키 창이 떠 있는 동안 첫 시도가 늦게 받아진다.
      hardware.hold = Completer<void>();
      await tapSend(tester);
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(YubikeyConnectSheet), findsOneWidget);
      final tags = tester.element(find.byType(BroadcastingScreen)).read<UtxoTagProvider>();
      expect(tags.isUpdatedTagList, isFalse);
      node.lookup!.complete(Result.success(signedRaw));
      // 시트가 떠 있는 동안 늦은 성공의 후처리를 끝낸다. 닫은 뒤에 끝나면 화면 리스너가 대신 이동해 결함을 가린다.
      await waitFor(tester, () => tags.isUpdatedTagList, 'the late success is finished while the key sheet is open');
      for (var frame = 0; frame < 10; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      }
      expect(navigated, isEmpty, reason: 'The key sheet is still open');

      await tester.tap(find.text(t.cancel));
      await waitFor(tester, () => navigated.isNotEmpty, 'completion after closing the key sheet');
      await tester.pump(const Duration(seconds: 1));
      expect(navigated, [AppRouteNames.broadcastingComplete]);
      expect(node.broadcasts, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('leaving with system back while a resend waits for the connection stays left after a late success', (
    tester,
  ) async {
    node.lookup = Completer<Result<String>>();
    await open(tester, count: 0, pushed: true);
    // 첫 시도: 노드에 넘겼지만 답을 받지 못해 결과를 모른다.
    await tapSend(tester);
    for (var frame = 0; frame < 20 && node.broadcasts == 0; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    node.pending.complete(Result.failure(ErrorCodes.nodeIsolateError));
    await waitForUnknown(tester);
    await tester.tap(find.text(t.OK));
    await tester.pump(const Duration(milliseconds: 300));

    // 다시 보내기가 연결을 기다리는 동안 첫 시도가 늦게 받아진다.
    final tags = tester.element(find.byType(BroadcastingScreen)).read<UtxoTagProvider>();
    node.connected = false;
    node.reconnecting = Completer<bool>();
    await tapSend(tester);
    node.lookup!.complete(Result.success(signedRaw));
    await waitFor(tester, () => tags.isUpdatedTagList, 'the late success is finished');
    expect(navigated, isNot(contains(AppRouteNames.broadcastingComplete)), reason: 'The resend is still waiting');

    // 보내는 애니메이션의 한 구간이 끝나기 직전에 떠나, 화면이 다 닫히기 전에 그 구간이 끝나게 한다.
    final lottie =
        tester
            .widgetList<LottieBuilder>(find.byType(LottieBuilder))
            .map((builder) => builder.controller)
            .whereType<Animation<double>>()
            .single;
    for (var frame = 0; frame < 200 && !(lottie.status == AnimationStatus.forward && lottie.value > 0.35); frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(lottie.status, AnimationStatus.forward);
    await tester.binding.handlePopRoute();
    await waitFor(tester, () => find.byType(BroadcastingScreen).evaluate().isEmpty, 'route exit');
    node.reconnecting!.complete(true);
    await tester.pump(const Duration(seconds: 1));

    expect(navigated, isNot(contains(AppRouteNames.broadcastingComplete)));
    expect(node.broadcasts, 1);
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
  group('unresolved gate with real fonts', () {
    setUpAll(() async {
      for (final family in ['Pretendard', 'SpaceGrotesk']) {
        final loader = FontLoader(family);
        for (final weight in ['Regular', 'Bold']) {
          loader.addFont(rootBundle.load('assets/fonts/$family-$weight.ttf'));
        }
        await loader.load();
      }
      await loadCjkTestFont();
      await loadThaiTestFont();
    });
    Finder svgAsset(Finder scope, String asset) => find.descendant(
      of: scope,
      matching: find.byWidgetPredicate(
        (widget) => widget is SvgPicture && (widget.bytesLoader as SvgAssetLoader).assetName == asset,
      ),
    );
    void expectIconOnFirstLine(WidgetTester tester, Finder icon, Finder text) {
      final paragraph = tester.renderObject<RenderParagraph>(text);
      final selection = TextSelection(
        baseOffset: 0,
        extentOffset: paragraph.text.toPlainText(includeSemanticsLabels: false).length,
      );
      final firstLine = paragraph.getBoxesForSelection(selection).first;
      expect(paragraph.globalToLocal(tester.getCenter(icon)).dy, closeTo((firstLine.top + firstLine.bottom) / 2, 1));
    }

    for (final locale in AppLocale.values) {
      testWidgets(
        '${locale.languageCode}: 320x568 at 2x scrolls the full warning and keeps send reachable',
        (tester) async {
          LocaleSettings.setLocaleSync(locale);
          addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(320, 568);
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await open(
            tester,
            count: 0,
            beforeOpen: () => manager.realm.write(() => manager.realm.add(RealmIntegerId('Unresolved:1:old', 7))),
          );
          final warning = find.byType(TransactionWarningCard);
          final consent = getConsent();
          final card = tester.widget<TransactionWarningCard>(warning);
          expect(card.backgroundColor, CoconutColors.warningAmber);
          expect(card.foregroundColor, tester.element(warning).coconutColors.appLockWarningForeground);
          final triangle = svgAsset(warning, CommonStateIconPath.triangleWarning);
          final labelText = find.descendant(of: consent, matching: find.byType(RichText));
          final body = tester.getRect(getWarning());
          final initial = tester.getRect(warning);
          final iconLeft = tester.getTopLeft(triangle).dx;
          expectIconOnFirstLine(tester, triangle, getWarning());
          expect(body.top - initial.top, CoconutLayout.defaultPadding);
          expect(initial.right - body.right, greaterThanOrEqualTo(CoconutLayout.defaultPadding));
          expect(tester.getTopRight(labelText).dx, body.right);
          expect(initial.bottom - tester.getBottomRight(labelText).dy, CoconutLayout.defaultPadding);
          final style = tester.renderObject<RenderParagraph>(labelText).text.style!;
          expect(style.fontSize, 14);
          expect(style.fontWeight, FontWeight.bold);
          expect(style.decoration, TextDecoration.underline);
          expectWarningState(tester, accepted: false);
          expect(sendEnabled(tester), isFalse);
          final scroll = find.ancestor(of: warning, matching: find.byType(SingleChildScrollView));
          final viewport = tester.getRect(scroll);
          expect(initial.top, inInclusiveRange(viewport.top, viewport.top + 24));
          expect(body.top, lessThan(viewport.center.dy));
          expect(body.bottom, lessThanOrEqualTo(tester.getTopLeft(consent).dy));
          await tester.tapAt(body.topLeft + const Offset(4, 8));
          await tester.pump();
          expect(sendEnabled(tester), isFalse);

          void expectTextFits(Finder scope) {
            for (final paragraph in tester.renderObjectList<RenderParagraph>(
              find.descendant(of: scope, matching: find.byType(RichText)),
            )) {
              final boxes = [
                for (final match in RegExp(
                  r'[^\s\u2060]',
                ).allMatches(paragraph.text.toPlainText(includeSemanticsLabels: false)))
                  ...paragraph.getBoxesForSelection(TextSelection(baseOffset: match.start, extentOffset: match.end)),
              ];
              expect(paragraph.textScaler.scale(12), 24);
              expect(paragraph.getTransformTo(null).getMaxScaleOnAxis(), closeTo(1, 0.001));
              expect(paragraph.didExceedMaxLines, isFalse);
              expect(boxes.every((box) => box.left >= -0.75 && box.right <= paragraph.size.width + 0.75), isTrue);
            }
            if (locale == AppLocale.th) expectThaiGlyphs(tester, scope);
          }

          expectTextFits(find.byKey(const ValueKey('expanded')));
          final sendLabel = find.text(t.broadcasting_screen.btn_submit);
          final sendButton = find.ancestor(of: sendLabel, matching: find.byType(ShrinkAnimationButton));
          final bottomLimit = tester.getTopLeft(sendButton).dy - 48;
          final end = tester.getBottomLeft(consent).dy;
          expect(end, greaterThan(bottomLimit));
          await tester.drag(scroll, Offset(0, -(end - bottomLimit + 24)));
          await tester.pump();
          final bounds = tester.getRect(consent);
          expect(bounds.top, greaterThanOrEqualTo(viewport.top));
          expect(bounds.bottom, lessThanOrEqualTo(bottomLimit + 1));
          expect(bounds.right, body.right);
          expect(bounds.height, greaterThanOrEqualTo(kMinInteractiveDimension));
          await tester.tap(consent.hitTestable());
          await tester.pump();
          expect(sendEnabled(tester), isTrue);
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump(const Duration(milliseconds: 16));
          expectWarningState(tester, accepted: true);

          final collapsed = tester.getRect(warning);
          final review = getReview();
          final reviewText = find.descendant(of: review, matching: find.byType(RichText));
          final statusText = find.descendant(of: getStatus(), matching: find.byType(RichText), matchRoot: true);
          expect(collapsed.height, lessThan(initial.height));
          expect(viewport.contains(collapsed.topLeft), isTrue);
          expect(collapsed.bottom, lessThan(bottomLimit));
          expectIconOnFirstLine(tester, triangle, statusText);
          expect(tester.getTopLeft(triangle).dx, iconLeft);
          expect(tester.getTopLeft(statusText).dx, body.left);
          expect(tester.getTopRight(reviewText).dx, body.right);
          final reviewParagraph = tester.renderObject<RenderParagraph>(reviewText);
          final labelBoxes = reviewParagraph.getBoxesForSelection(
            TextSelection(
              baseOffset: 0,
              extentOffset: reviewParagraph.text.toPlainText(includeSemanticsLabels: false).length,
            ),
            boxHeightStyle: ui.BoxHeightStyle.max,
          );
          expect(labelBoxes.map((box) => box.top).toSet(), hasLength(1));
          expect(tester.getSize(review).height, greaterThanOrEqualTo(kMinInteractiveDimension));
          expect(tester.getSize(review).width, greaterThanOrEqualTo(kMinInteractiveDimension));
          expect(review.hitTestable(), findsOneWidget);
          expectTextFits(find.byKey(const ValueKey('collapsed')));
          final content = tester.getRect(statusText).expandToInclude(tester.getRect(reviewText));
          expect(content.top - collapsed.top, CoconutLayout.defaultPadding);
          expect(collapsed.bottom - content.bottom, CoconutLayout.defaultPadding);

          final reviewSemantics = tester.getSemantics(review);
          reviewSemantics.owner!.performAction(reviewSemantics.id, SemanticsAction.tap);
          await tester.pump();
          expect(sendEnabled(tester), isFalse);
          await tester.pump(const Duration(milliseconds: 300));
          expectWarningState(tester, accepted: false);
          expect(tester.getSize(warning), initial.size);
          await tester.drag(scroll, Offset(0, -(end - bottomLimit + 24)));
          await tester.pump();
          final consentSemantics = tester.getSemantics(consent);
          consentSemantics.owner!.performAction(consentSemantics.id, SemanticsAction.tap);
          await tester.pump();
          expect(sendEnabled(tester), isTrue);
          expect(node.broadcasts, 0);
          await tapSend(tester);
          await finish(tester, success: false);
          expect(tester.takeException(), isNull);
        },
        skip: (locale == AppLocale.ja && !hasCjkTestFont) || (locale == AppLocale.th && !hasThaiTestFont),
      );
    }
  });
}
