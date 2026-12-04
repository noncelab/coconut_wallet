import 'package:coconut_design_system/coconut_design_system.dart' show CoconutCheckbox;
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
import 'package:coconut_wallet/model/error/app_error.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/transaction_draft.dart';
import 'package:coconut_wallet/widgets/common/overlays/coconut_loading_overlay.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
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
import 'package:coconut_wallet/screens/send/broadcasting_screen.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_tween_button.dart';
import 'package:coconut_wallet/widgets/features/send/tag_inheritance_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:provider/provider.dart';

import '../../../mock/utxo_mock.dart';
import '../../../fixtures/cjk_test_font.dart';
import '../../../fixtures/thai_test_font.dart';
import '../../../repository/realm/test_realm_manager.dart';

const _hash = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
final _source = getUtxoId(_hash, 0);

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
  @override
  bool get isInternetOn => true;
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  String getFiatPrice(int satoshiAmount, {FiatCode? fiatCode, bool showCurrencySymbol = true}) => '';
}

class _Transactions extends Fake with ChangeNotifier implements TransactionProvider {}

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
    bool animated = false,
    Completer<void>? draftRead,
    void Function()? beforeOpen,
    void Function()? firstFrame,
  }) async {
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
    target = getUtxoId(transactionHash, 0);
    final send =
        SendInfoProvider()
          ..setWalletId(1)
          ..setTxWaitingForSign(psbt.serialize())
          ..setSignedResult(signed.serialize());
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
    beforeOpen?.call();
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
          ChangeNotifierProvider<ConnectivityProvider>(create: (_) => _Connectivity()),
          ChangeNotifierProvider<PriceProvider>(create: (_) => _Prices()),
          ChangeNotifierProvider<NodeProvider>.value(value: node),
          ChangeNotifierProvider<TransactionProvider>(create: (_) => _Transactions()),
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

  Finder getConsent() => find.byType(CoconutCheckbox);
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
    });
  }

  for (final outcome in ['prep', 'back', 'connection failure', 'rejection', 'success', 'unknown']) {
    testWidgets('unresolved gate keeps cancellations and acknowledges $outcome', (tester) async {
      final preparing = outcome == 'prep';
      final waiting = preparing || outcome == 'back' || outcome == 'connection failure';
      node.connected = !waiting;
      if (waiting) node.reconnecting = Completer<bool>();
      final preserved = ['Unresolved:11:old', 'Attempt:1:$_source:old', 'Broadcast:1:old'];
      final keys = ['Unresolved:1:old', 'Unresolved:1:older', 'Reservation:1', ...preserved];
      await open(
        tester,
        pushed: true,
        beforeOpen: () => manager.realm.write(() => manager.realm.addAll(keys.map((key) => RealmIntegerId(key, 7)))),
      );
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
          expect(find.byType(TagInheritanceDialog), findsNothing);
        }
        expect(keys.map((key) => manager.realm.find<RealmIntegerId>(key)?.value), everyElement(7));
        expect(node.broadcasts, 0);
      }
      await tester.tap(find.text(t.alert.tag_apply.btn_apply));
      await tester.pump();
      for (var frame = 0; !preparing && node.broadcasts == 0 && frame < 30; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      }
      expect(node.broadcasts, waiting ? 0 : 1);
      if (preparing || outcome == 'back') {
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(BroadcastingScreen), findsNothing);
      }
      if (waiting) {
        node.reconnecting!.complete(false);
      } else {
        node.pending.complete(
          outcome == 'success'
              ? Result.success(transactionHash)
              : Result.failure(outcome == 'unknown' ? ErrorCodes.nodeIsolateError : ErrorCodes.broadcastError),
        );
      }
      final cancelled = preparing || outcome == 'back';
      // Result UI follows Realm writes; unchanged markers alone cannot signal completion.
      bool broadcastFinished() {
        if (cancelled) return find.byType(BroadcastingScreen).evaluate().isEmpty;
        if (outcome == 'success') return navigated.contains(AppRouteNames.broadcastingComplete);
        final title =
            outcome == 'unknown'
                ? t.broadcasting_screen.dialog.result_unknown_title
                : t.broadcasting_screen.error_popup_title;
        return choice(TextUtils.preventLineBreakInsideWords(title)).evaluate().isNotEmpty;
      }

      // The screen is already gone before reconnect completes for cancellations; keep their original settle period.
      final minSettleFrames = cancelled ? 60 : 0;
      for (var frame = 0; frame < 300 && (frame < minSettleFrames || !broadcastFinished()); frame++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      }
      expect(broadcastFinished(), isTrue, reason: 'Broadcast flow for $outcome did not finish within 300 frames');
      final acknowledged = outcome == 'success' || outcome == 'unknown';
      expect(repository.hasUnresolvedSend(1, exceptTxid: transactionHash), !acknowledged);
      expect(manager.realm.find<RealmIntegerId>('Unresolved:1:$transactionHash') != null, outcome == 'unknown');
      expect(preserved.map((key) => manager.realm.find<RealmIntegerId>(key)?.value), everyElement(7));
      expect(manager.realm.find<RealmIntegerId>('Reservation:1')?.value, acknowledged ? 8 : 7);
      expect(node.broadcasts, waiting ? 0 : (outcome == 'unknown' ? 2 : 1));
      expect(navigated.contains(AppRouteNames.broadcastingComplete), outcome == 'success');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 20));
    });
  }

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
    await tester.tap(getConsent());
    await tester.pump();
    expect(sendEnabled(tester), isFalse);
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
          final warning = find.byType(CoconutToolTip);
          final checkRow = find.ancestor(of: getConsent(), matching: find.byType(ListTile));
          final box = tester.widget<CoconutToolTip>(warning);
          expect(box.tooltipState, CoconutTooltipState.warning);
          expect(box.tooltipType, CoconutTooltipType.fixed);
          expect(box.showIcon, isTrue);
          expect(find.descendant(of: warning, matching: checkRow), findsOneWidget);
          final scroll = find.ancestor(of: warning, matching: find.byType(SingleChildScrollView));
          final position =
              tester
                  .state<ScrollableState>(find.ancestor(of: warning, matching: find.byType(Scrollable)).first)
                  .position;
          expect(getWarning(), findsOneWidget);
          expect(sendEnabled(tester), isFalse);
          final viewport = tester.getRect(scroll);
          expect(tester.getTopLeft(warning).dy, inInclusiveRange(viewport.top, viewport.top + 24));
          expect(tester.getTopLeft(getWarning()).dy, lessThan(viewport.center.dy));
          expect(tester.getBottomLeft(getWarning()).dy, lessThanOrEqualTo(tester.getTopLeft(checkRow).dy));
          await tester.tapAt(tester.getTopLeft(getWarning()) + const Offset(4, 8));
          await tester.pump();
          expect(sendEnabled(tester), isFalse);
          for (final paragraph in tester.renderObjectList<RenderParagraph>(
            find.descendant(of: warning, matching: find.byType(RichText)),
          )) {
            final boxes = [
              for (final match in RegExp(
                r'[^\s\u2060]',
              ).allMatches(paragraph.text.toPlainText(includeSemanticsLabels: false)))
                ...paragraph.getBoxesForSelection(TextSelection(baseOffset: match.start, extentOffset: match.end)),
            ];
            expect(paragraph.didExceedMaxLines, isFalse);
            expect(boxes.every((box) => box.left >= -0.75 && box.right <= paragraph.size.width + 0.75), isTrue);
          }
          if (locale == AppLocale.th) expectThaiGlyphs(tester, warning);
          final sendLabel = find.text(t.broadcasting_screen.btn_submit);
          final sendButton = find.ancestor(of: sendLabel, matching: find.byType(ShrinkAnimationButton));
          final bottomLimit = tester.getTopLeft(sendButton).dy - 48;
          final end = tester.getBottomLeft(checkRow).dy;
          expect(end, greaterThan(tester.getTopLeft(sendButton).dy));
          await tester.drag(scroll, Offset(0, -(end - bottomLimit + 24)));
          await tester.pump();
          expect(position.pixels, greaterThan(0));
          expect(tester.getTopLeft(checkRow).dy, greaterThanOrEqualTo(viewport.top));
          expect(tester.getBottomLeft(checkRow).dy, lessThanOrEqualTo(bottomLimit + 1));
          await tester.tap(checkRow.hitTestable());
          await tester.pump();
          expect(sendEnabled(tester), isTrue);
          await tester.tap(getConsent().hitTestable());
          await tester.pump();
          expect(sendEnabled(tester), isFalse);
          expect(node.broadcasts, 0);
          await tester.tap(getConsent().hitTestable());
          await tester.pump();
          expect(sendEnabled(tester), isTrue);
          await tapSend(tester);
          await finish(tester, success: false);
          expect(tester.takeException(), isNull);
        },
        skip: (locale == AppLocale.ja && !hasCjkTestFont) || (locale == AppLocale.th && !hasThaiTestFont),
      );
    }
  });
}
