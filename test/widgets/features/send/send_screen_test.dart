import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/node/wallet_update_info.dart';
import 'package:coconut_wallet/model/node/node_provider_state.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutToolTip;
import 'dart:async';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/app_routes.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/constants/lottie_path.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/enums/utxo_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/transaction_draft.dart';
import 'package:coconut_wallet/model/wallet/wallet_address.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/safety_store.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/send/hot_wallet_passphrase_input_sheet.dart';
import 'package:coconut_wallet/screens/send/send_screen.dart';
import 'package:coconut_wallet/widgets/features/send/vault_receiving_address_field.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_sheet.dart';
import 'package:coconut_wallet/providers/view_model/send/send_view_model.dart';
import 'package:coconut_wallet/utils/address_util.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:lottie/lottie.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../fixtures/yubikey/yubikey_fakes.dart';
import '../../../mock/utxo_mock.dart';
import '../../../repository/realm/test_realm_manager.dart';
import '../../../screens/safety/safety_test_harness.dart' show findText;

class _CountingWallet extends SingleSignatureWallet {
  _CountingWallet(SingleSignatureWallet wallet)
    : super(
        wallet.keyStore.masterFingerprint,
        wallet.keyStore.hdWallet,
        wallet.addressType,
        wallet.derivationPath,
        wallet.keyStore.extendedPublicKey,
      );

  int changeAddressDerivations = 0;

  @override
  String getAddressWithDerivationPath(String derivationPath) {
    changeAddressDerivations++;
    return super.getAddressWithDerivationPath(derivationPath);
  }
}

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  _Wallets(this.wallet, this.vault);
  final WalletItemBase wallet;
  final SingleSignatureVault vault;

  WalletAddress _address(int index, bool change) => WalletAddress(
    vault.getAddress(index, isChange: change),
    '${vault.derivationPath}/${change ? 1 : 0}/$index',
    index,
    change,
    false,
    0,
    0,
    0,
  );

  @override
  List<WalletItemBase> get walletItemList => [wallet];
  @override
  WalletItemBase getWalletById(int id) => wallet;
  @override
  bool containsAddress(int walletId, String address, {bool? isChange}) => false;
  @override
  Map<int, WalletAddress> getReceiveAddressMap() => {wallet.id: _address(0, false)};
  @override
  WalletAddress getReceiveAddress(int walletId) => _address(0, false);
  @override
  WalletAddress getChangeAddress(int walletId) => _address(1, true);
  @override
  Future<List<WalletAddress>> getWalletAddressList(
    WalletItemBase wallet,
    int cursor,
    int count,
    bool isChange,
    bool showOnlyUnusedAddresses,
  ) async => List.generate(3, (index) => _address(index, false));
  @override
  List<UtxoState> getUtxoList(int walletId) => const [];
  @override
  List<UtxoState> getUtxoListByStatus(int walletId, UtxoStatus utxoStatus) => const [];
}

class _Auth extends Fake with ChangeNotifier implements AuthProvider {
  bool pinSet = false;

  /// PIN이 있으면 생체 인증의 답을 시험이 정한다.
  final biometrics = Completer<bool>();
  int biometricCalls = 0;

  @override
  bool get isAuthEnabled => pinSet;

  @override
  Future<bool> isBiometricsAuthValid() {
    biometricCalls++;
    return biometrics.future;
  }
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  _Preferences(this.manual, {this.unit = BitcoinUnit.sats});
  final bool manual;
  final BitcoinUnit unit;
  @override
  TransactionFeeLevel get defaultFeeLevel => TransactionFeeLevel.halfhour;
  @override
  BitcoinUnit get currentUnit => unit;
  @override
  String get language => 'ko';
  @override
  List<int> get walletOrder => const [1];
  @override
  bool get isManualUtxoSelectionMode => manual;
  @override
  bool get hasSeenAddRecipientCard => true;
  @override
  UtxoOrder get utxoSortOrder => UtxoOrder.byAmountDesc;
}

class _Node extends Fake with ChangeNotifier implements NodeProvider {
  @override
  NodeProviderState get state => const NodeProviderState(nodeSyncState: NodeSyncState.completed, registeredWallets: {});
  @override
  Stream<NodeSyncState> get syncStateStream => const Stream.empty();
  @override
  Stream<WalletUpdateInfo> getWalletStateStream(int walletId) => const Stream.empty();
}

class _Connectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  @override
  bool get isInternetOn => true;
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  int? getBitcoinPriceForFiat(FiatCode fiatCode) => null;
  @override
  String getFiatPrice(int satoshiAmount, {FiatCode? fiatCode, bool showCurrencySymbol = true}) => '';
}

class _Pushes extends NavigatorObserver {
  final names = <String?>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => names.add(route.settings.name);
}

void main() {
  late TestRealmManager manager;

  setUpAll(() {
    NetworkType.setNetworkType(NetworkType.regtest);
    LocaleSettings.setLocaleSync(AppLocale.ko);
  });
  setUp(() => manager = TestRealmManager());
  tearDown(() {
    manager.dispose();
    NumberFormatConfig.instance.applyPreset(NumberFormatPreset.dotDecimal);
  });

  Future<bool> opensUtxoSelectionSheetOnEntry(
    WidgetTester tester, {
    required bool manualMode,
    bool withSelectedUtxos = false,
    int? transactionDraftId,
    bool vaultEntry = false,
    BitcoinUnit unit = BitcoinUnit.sats,
    Future<void> Function()? exerciseAmountInput,
    bool verifyInputCompletion = false,
    bool verifyUriCompletion = false,
    bool verifyLoadingOverlay = false,
    Future<void> Function(SendInfoProvider send)? exerciseHotWalletSigning,
    bool hotWalletPassphrase = false,
    _Auth? auth,
  }) async {
    final vault = SingleSignatureVault.fromEntropy(Uint8List(16));
    final wallet = SinglesigWalletItem(
      id: 1,
      name: 'Test',
      colorIndex: 0,
      iconIndex: 0,
      descriptor: vault.descriptor,
      hotWalletMetadata:
          exerciseHotWalletSigning == null
              ? null
              : HotWalletMetadata(
                walletId: 1,
                secureStorageKey: 'unused',
                masterFingerprint: vault.keyStore.masterFingerprint,
                derivationPath: vault.derivationPath,
                accountIndex: 0,
                backupVerified: true,
                enterPassphraseWhenSigning: hotWalletPassphrase,
                createdAt: DateTime(2026),
              ),
    );
    final countingWallet = _CountingWallet(wallet.walletBase as SingleSignatureWallet);
    wallet.walletBase = countingWallet;
    final selectedUtxos =
        withSelectedUtxos
            ? [
              UtxoState(
                transactionHash: 'a' * 64,
                index: 0,
                amount: 100000,
                derivationPath: '${vault.derivationPath}/0/0',
                blockHeight: 100,
                to: vault.getAddress(0),
                timestamp: DateTime(2026, 10, 6),
              ),
            ]
            : null;
    final repository = UtxoRepository(manager);
    final tags = UtxoTagProvider(repository);
    addTearDown(tags.dispose);
    final pushes = _Pushes();
    final sendInfo = SendInfoProvider();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<SendInfoProvider>.value(value: sendInfo),
          ChangeNotifierProvider<AuthProvider>.value(value: auth ?? _Auth()),
          ChangeNotifierProvider<WalletProvider>(create: (_) => _Wallets(wallet, vault)),
          ChangeNotifierProvider<PreferenceProvider>(create: (_) => _Preferences(manualMode, unit: unit)),
          ChangeNotifierProvider<ConnectivityProvider>(create: (_) => _Connectivity()),
          ChangeNotifierProvider<NodeProvider>(create: (_) => _Node()),
          ChangeNotifierProvider<PriceProvider>(create: (_) => _Prices()),
          ChangeNotifierProvider<UtxoTagProvider>.value(value: tags),
          Provider<UtxoRepository>.value(value: repository),
          Provider<TransactionDraftRepository>.value(value: TransactionDraftRepository(manager)),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          navigatorObservers: [pushes],
          routes: buildAppRoutes(),
          initialRoute: AppRouteNames.send,
          onGenerateInitialRoutes:
              (_) => [
                MaterialPageRoute<void>(
                  settings: RouteSettings(
                    name: AppRouteNames.send,
                    arguments: SendRouteArgs(
                      id: 1,
                      isMoveToVault: vaultEntry,
                      receivingVaultWalletId: vaultEntry ? 1 : null,
                      sendEntryPoint: SendEntryPoint.walletDetail,
                      selectedUtxoList: selectedUtxos,
                      transactionDraftId: transactionDraftId,
                    ),
                  ),
                  builder: buildAppRoutes()[AppRouteNames.send]!,
                ),
              ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800)); // the sheet opens 500 ms after entry
    await tester.pump(const Duration(milliseconds: 500));
    final opened = pushes.names.contains(AnalyticsScreenNames.sendSelectUtxoSheet);
    if (verifyLoadingOverlay) {
      final sendContext = tester.element(find.byType(SendScreen));
      expect(OverlayControllerWidget.of(sendContext), isNotNull);
      sendContext.loaderOverlay.show();
      await tester.pump();
      expect(sendContext.loaderOverlay.visible, isTrue);
      sendContext.loaderOverlay.hide();
      await tester.pump();
      expect(sendContext.loaderOverlay.visible, isFalse);
      expect(tester.takeException(), isNull);
    }
    if (vaultEntry) {
      final vaultInfo = find.text(
        TextUtils.preventLineBreakInsideWords(t.send_screen.vault_transfer_description),
        findRichText: true,
      );
      final vaultChipLabel = find.descendant(
        of: find.byKey(const Key('send-vault-info-chip')),
        matching: find.text(t.wallet_detail_screen.move_to_vault),
      );
      expect(vaultInfo, findsNothing);
      await tester.tap(vaultChipLabel);
      await tester.pump();
      expect(vaultInfo, findsOneWidget);
      final bubble = tester.getRect(find.byType(CoconutToolTip));
      expect(bubble.width, lessThanOrEqualTo(280));
      expect(bubble.right, moreOrLessEquals(tester.getRect(find.byKey(const Key('send-vault-info-chip'))).right));
      await tester.tap(vaultChipLabel);
      await tester.pump();
      expect(vaultInfo, findsNothing);
      final fieldFinder = find.byType(VaultReceivingAddressField);
      final field = tester.widget<VaultReceivingAddressField>(fieldFinder);
      expect(field.address, vault.getAddress(0));
      final viewModel = tester.element(fieldFinder).read<SendViewModel>();
      expect(viewModel.recipientList.first.address, vault.getAddress(0));
      await tester.tap(fieldFinder);
      await tester.pump();
      expect(find.text(t.send_screen.vault_addresses(name: 'Test')), findsOneWidget);
      expect(find.text(t.view_more), findsNothing);
      expect(viewModel.showAddressBoard, isTrue);
      expect(find.byKey(ValueKey('vault-address-selected-${vault.getAddress(0)}')), findsOneWidget);
      expect(find.byKey(ValueKey('vault-address-selected-${vault.getAddress(1)}')), findsNothing);
      await tester.tap(find.text(shortenAddress(vault.getAddress(1), head: 12, tail: 14)));
      await tester.pump();
      await tester.pump(); // address selection updates the view model after the frame
      expect(tester.widget<VaultReceivingAddressField>(fieldFinder).address, vault.getAddress(1));
      expect(viewModel.recipientList.first.address, vault.getAddress(1));
      expect(viewModel.showAddressBoard, isFalse);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(fieldFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(ValueKey('vault-address-selected-${vault.getAddress(1)}')), findsOneWidget);
      expect(find.byKey(ValueKey('vault-address-selected-${vault.getAddress(0)}')), findsNothing);
      viewModel.setShowAddressBoard(false);
      await tester.pump();
      tester.widget<PageView>(find.byType(PageView)).controller!.jumpToPage(1);
      await tester.pump();
      await tester.tap(find.text(t.send_screen.add_recipient));
      await tester.pump();
      await tester.pump();
      viewModel.setAmountText(10000, 1);
      viewModel.validateAllFieldsOnFocusLost();
      await tester.tap(find.byType(VaultReceivingAddressField).hitTestable());
      await tester.pump();
      expect(find.text(shortenAddress(vault.getAddress(1), head: 12, tail: 14)), findsNothing);
      expect(find.text(shortenAddress(vault.getAddress(0), head: 12, tail: 14)), findsOneWidget);
      await tester.tap(find.text(shortenAddress(vault.getAddress(0), head: 12, tail: 14)));
      await tester.pump();
      await tester.pump();
      expect(viewModel.recipientList[1].address, vault.getAddress(0));
      expect(viewModel.recipientList[1].amount, '10000');
      expect(viewModel.recipientList[1].addressError.isNotError, isTrue);
      expect(viewModel.validRecipientList, contains(viewModel.recipientList[1]));
      expect(viewModel.showFeeBoard, isTrue);
    }
    if (exerciseAmountInput != null) await exerciseAmountInput();
    if (verifyInputCompletion) {
      final vm = tester.element(find.byType(PageView).first).read<SendViewModel>();
      vm.setFeeRateText('1');
      vm.setMaxMode(true);
      vm.setAddressText(vault.getAddress(5), 0);
      expect(vm.isReadyToSend, isFalse);
      vm.validateAllFieldsOnFocusLost(); // QR result completion
      expect(vm.showFeeBoard, isTrue);
      expect(vm.isReadyToSend, isTrue);

      vm.setAddressText('invalid', 0);
      expect(vm.isReadyToSend, isFalse);
      expect(vm.recipientList.first.addressError, AddressError.none);
      vm.setFeeRateText('2'); // must not rebuild unvalidated input
      expect(vm.isReadyToSend, isFalse);
      vm.validateAllFieldsOnFocusLost();
      expect(vm.recipientList.first.addressError, AddressError.invalid);

      vm.setAddressText(vault.getAddress(5), 0);
      vm.validateAllFieldsOnFocusLost();
      expect(vm.isReadyToSend, isTrue);
      vm.setMaxMode(false);
      for (final digit in '10000'.split('')) {
        vm.onKeyTap(digit);
        expect(vm.isReadyToSend, isFalse);
      }
      vm.validateAllFieldsOnFocusLost();
      expect(vm.isReadyToSend, isTrue);

      vm.addRecipient();
      vm.setCurrentPage(1);
      vm.setAddressText('invalid', 1);
      vm.deleteRecipient();
      expect(vm.isReadyToSend, isTrue, reason: 'deleting the edited recipient must restore remaining inputs');
      await tester.pump();

      final addressInput = tester
          .widgetList<EditableText>(find.byType(EditableText))
          .firstWhere((field) => field.keyboardType == TextInputType.text);
      final address = vault.getAddress(5);
      addressInput.controller.text = address;
      vm.validateAllFieldsOnFocusLost();
      addressInput.focusNode.requestFocus();
      await tester.pump();
      addressInput.controller.text = '${address}x';
      addressInput.controller.text = address;
      expect(vm.isReadyToSend, isFalse);
      addressInput.focusNode.unfocus();
      await tester.pump();
      expect(vm.isReadyToSend, isTrue, reason: 'reverting an edit still requires validation on focus out');
    }
    if (verifyUriCompletion) {
      final vm = tester.element(find.byType(PageView).first).read<SendViewModel>();
      vm.setFeeRateText('1');
      final addressFinder = find.byWidgetPredicate(
        (widget) => widget is EditableText && widget.keyboardType == TextInputType.text,
      );
      final addressInput = tester.widget<EditableText>(addressFinder);
      addressInput.focusNode.requestFocus();
      await tester.pump();
      expect(addressInput.focusNode.hasFocus, isTrue);
      final address = vault.getAddress(5);
      await tester.enterText(addressFinder, 'bitcoin:$address?amount=0.0001');
      countingWallet.changeAddressDerivations = 0;
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(addressInput.focusNode.hasFocus, isFalse);
      expect(vm.recipientList.single.address, address);
      expect(vm.recipientList.single.amount, '10000');
      expect(vm.showFeeBoard, isTrue);
      expect(vm.isReadyToSend, isTrue);
      expect(
        countingWallet.changeAddressDerivations,
        1,
        reason: 'one input completion must build the transaction only once',
      );
    }
    if (exerciseHotWalletSigning != null) {
      final vm = tester.element(find.byType(PageView).first).read<SendViewModel>();
      vm.setFeeRateText('1');
      vm.setMaxMode(true);
      vm.setAddressText(vault.getAddress(5), 0);
      vm.validateAllFieldsOnFocusLost();
      expect(vm.isReadyToSend, isTrue);
      await tester.pump();
      await exerciseHotWalletSigning(sendInfo);
    }
    if (transactionDraftId != null) {
      final vm = tester.element(find.byType(PageView).first).read<SendViewModel>();
      vm.setAddressText('invalid', 0);
      expect(vm.isReadyToSend, isFalse);
      vm.loadTransactionDraft(transactionDraftId);
      expect(vm.isReadyToSend, isTrue, reason: 'loading a draft must discard pending manual edits');
      await tester.pump();
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    return opened;
  }

  testWidgets('send route can show signing loader on a cold entry', (tester) async {
    await opensUtxoSelectionSheetOnEntry(tester, manualMode: false, verifyLoadingOverlay: true);
  });

  testWidgets('automatic UTXO selection does not open the UTXO selection sheet on entry', (tester) async {
    expect(await opensUtxoSelectionSheetOnEntry(tester, manualMode: false), isFalse);
  });

  for (final preset in NumberFormatPreset.values) {
    testWidgets('${preset.name}: send amount reflects batched input, replacement and deletion', (tester) async {
      NumberFormatConfig.instance.applyPreset(preset);
      await opensUtxoSelectionSheetOnEntry(
        tester,
        manualMode: false,
        unit: BitcoinUnit.btc,
        exerciseAmountInput: () async {
          final field = find.byWidgetPredicate((widget) => widget is TextField && widget.showCursor == false);
          final viewModel = tester.element(field).read<SendViewModel>();
          final controller = tester.widget<TextField>(field).controller!;
          final alt = preset.decimalSeparator == '.' ? ',' : '.';
          await tester.enterText(field, '0${alt}12345678');
          expect(viewModel.recipientList.first.amount, '0.12345678');
          controller.selection = TextSelection(baseOffset: 0, extentOffset: controller.text.length);
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(text: '0.25', selection: TextSelection.collapsed(offset: 4)),
          );
          expect(viewModel.recipientList.first.amount, '0.25');
          tester.testTextInput.updateEditingValue(
            TextEditingValue(
              text: '0${preset.decimalSeparator}50',
              selection: const TextSelection.collapsed(offset: 4),
              composing: const TextRange(start: 2, end: 4),
            ),
          );
          expect(viewModel.recipientList.first.amount, '0.25');
          tester.testTextInput.updateEditingValue(controller.value.copyWith(composing: TextRange.empty));
          expect(viewModel.recipientList.first.amount, '0.50');
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(text: '0', selection: TextSelection.collapsed(offset: 1)),
          );
          expect(viewModel.recipientList.first.amount, '0');
          controller.selection = const TextSelection(baseOffset: 0, extentOffset: 1);
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(text: '-1', selection: TextSelection.collapsed(offset: 2)),
          );
          expect(viewModel.recipientList.first.amount, '0');
          await tester.enterText(field, '');
          expect(viewModel.recipientList.first.amount, '');
          expect(tester.takeException(), isNull);
        },
      );
    });
  }
  testWidgets('vault entry prefills a read-only recipient and opens the vault address board', (tester) async {
    expect(await opensUtxoSelectionSheetOnEntry(tester, manualMode: false, vaultEntry: true), isFalse);
  });

  testWidgets('manual UTXO selection entered with chosen UTXOs does not open the sheet again', (tester) async {
    expect(await opensUtxoSelectionSheetOnEntry(tester, manualMode: true, withSelectedUtxos: true), isFalse);
  });

  testWidgets('completed max-send and amount inputs rebuild, while edits invalidate the previous result', (
    tester,
  ) async {
    await opensUtxoSelectionSheetOnEntry(
      tester,
      manualMode: true,
      withSelectedUtxos: true,
      verifyInputCompletion: true,
    );
  });

  testWidgets('pasting a BIP21 URI and completing the address input builds the transaction once', (tester) async {
    await opensUtxoSelectionSheetOnEntry(tester, manualMode: true, withSelectedUtxos: true, verifyUriCompletion: true);
  });

  testWidgets('opening a draft with manually chosen UTXOs does not open the UTXO selection sheet', (tester) async {
    final vault = SingleSignatureVault.fromEntropy(Uint8List(16));
    manager.realm.write(() {
      manager.realm.add(
        UtxoMock.createUnspentRealmUtxo(walletId: 1, address: vault.getAddress(0), transactionHash: 'b' * 64),
      );
    });
    final draft =
        (await tester.runAsync(
          () => TransactionDraftRepository(manager).saveUnsignedDraft(
            walletId: 1,
            feeRate: 1,
            isMaxMode: false,
            isFeeSubtractedFromSendAmount: false,
            recipients: [RecipientDraft(address: vault.getAddress(5), amount: 10000)],
            bitcoinUnit: BitcoinUnit.sats,
            selectedUtxoIds: ['${'b' * 64}0'],
          ),
        ))!.value;
    expect(await opensUtxoSelectionSheetOnEntry(tester, manualMode: false, transactionDraftId: draft.id), isFalse);
  });

  testWidgets('manual UTXO selection without chosen UTXOs opens the UTXO selection sheet on entry', (tester) async {
    expect(await opensUtxoSelectionSheetOnEntry(tester, manualMode: true), isTrue);
  });

  // ---- 핫월렛 서명과 유비키 잠금 ----

  /// 핫월렛 서명 시험의 준비(기본은 유비키 잠금이 켜진 상태).
  /// 핫월렛 비밀은 없어서, 패스프레이즈 검증이나 서명까지 가면 실패 안내가 뜬다.
  Future<FakeYubikeyNative> useLockedGate(WidgetTester tester, {bool lockOn = true}) async {
    SharedPreferences.setMockInitialValues({});
    // ignore: deprecated_member_use_from_same_package
    SharedPrefsRepository().setSharedPreferencesForTest(await SharedPreferences.getInstance());
    addTearDown(SafetyStore.resetForTest);
    FlutterSecureStorage.setMockInitialValues({});
    final hardware = FakeYubikeyNative()..install();
    final lock = await testLock(FakeLockStorage(), enabled: lockOn);
    hardware.calls.clear();
    final original = YubikeyGate.service;
    YubikeyGate.service = lock.service;
    addTearDown(() => YubikeyGate.service = original);
    // 서명 애니메이션 파일과 isolate의 미서명 거래 준비는 가짜 시계 밖에서 끝나야 한다.
    await tester.runAsync(() => AssetLottie(ActionLottiePath.signature).load());
    return hardware;
  }

  int keyRequests(FakeYubikeyNative hardware) => hardware.calls.where((call) => call.method == 'authenticate').length;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// 보내기 화면의 [서명하기]. 서명 준비(isolate)가 끝나도록 실제 시간도 흘려보낸다.
  Future<void> tapSign(WidgetTester tester) async {
    await tester.tap(find.text(t.sign).first);
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await settle(tester);
  }

  /// 생체 인증이 성공해 게이트가 통과를 돌려준 바로 다음 프레임에 다른 화면이 덮는다.
  /// 게이트의 마지막 확인은 그 프레임 전에 끝나므로, 이 뒤를 막는 것은 화면의 확인뿐이다.
  Future<NavigatorState> passBiometricsThenCover(WidgetTester tester, _Auth auth) async {
    final navigator = Navigator.of(tester.element(find.byType(SendScreen)));
    tester.binding.addPostFrameCallback((_) {
      navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('deep link'))));
    });
    auth.biometrics.complete(true);
    await settle(tester);
    expect(find.text('deep link'), findsOneWidget);
    return navigator;
  }

  // PIN이 없으면 인증기 호출을 건너뛰던 자리: 유비키 잠금이 켜져 있으면 유비키는 묻는다.
  testWidgets('hot wallet without a PIN: with the YubiKey lock on, signing starts only after one passed key', (
    tester,
  ) async {
    final hardware = await useLockedGate(tester);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await opensUtxoSelectionSheetOnEntry(
        tester,
        manualMode: true,
        withSelectedUtxos: true,
        exerciseHotWalletSigning: (send) async {
          hardware.hold = Completer<void>();
          await tapSign(tester);
          expect(find.byType(YubikeyConnectSheet), findsOneWidget);
          expect(keyRequests(hardware), 1);
          expect(send.txWaitingForSign, isNull);

          await tester.tap(find.text(t.cancel));
          await settle(tester);
          expect(send.txWaitingForSign, isNull);

          hardware.hold = null;
          await tapSign(tester);
          expect(keyRequests(hardware), 2);
          expect(send.txWaitingForSign, isNotNull);
        },
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'hot wallet with the YubiKey lock on: a screen that covers the send screen after the gate passed stops the signature',
    (tester) async {
      final hardware = await useLockedGate(tester);
      final auth = _Auth()..pinSet = true;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await opensUtxoSelectionSheetOnEntry(
          tester,
          manualMode: true,
          withSelectedUtxos: true,
          auth: auth,
          exerciseHotWalletSigning: (send) async {
            await tapSign(tester);
            expect(keyRequests(hardware), 1);
            expect(auth.biometricCalls, 1);
            final navigator = await passBiometricsThenCover(tester, auth);
            expect(send.txWaitingForSign, isNull);

            // 덮은 화면이 닫히면 다시 서명할 수 있고, 유비키부터 다시 묻는다.
            navigator.pop();
            await settle(tester);
            await tapSign(tester);
            expect(keyRequests(hardware), 2);
            expect(send.txWaitingForSign, isNotNull);
          },
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  // 잠금을 켠 적 없는 사용자의 서명은 이전과 같다: 생체 인증 뒤에 다른 화면이 덮어도 서명은 이어진다.
  testWidgets('hot wallet with a PIN and the lock off: a screen covering the send screen does not stop signing', (
    tester,
  ) async {
    final hardware = await useLockedGate(tester, lockOn: false);
    final auth = _Auth()..pinSet = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await opensUtxoSelectionSheetOnEntry(
        tester,
        manualMode: true,
        withSelectedUtxos: true,
        auth: auth,
        exerciseHotWalletSigning: (send) async {
          await tapSign(tester);
          expect(auth.biometricCalls, 1);
          await passBiometricsThenCover(tester, auth);
          expect(hardware.calls, isEmpty);
          expect(send.txWaitingForSign, isNotNull);
        },
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'hot wallet with a passphrase and the YubiKey lock on: a screen that covers the send screen after the sheet returned '
    'stops before the passphrase is checked',
    (tester) async {
      final hardware = await useLockedGate(tester);
      final auth = _Auth()..pinSet = true;
      final sheet = find.byType(HotWalletPassphraseInputSheet);
      // 패스프레이즈 검증까지 갔는가: 비밀이 없으면 복원 안내가 나오고, 검증이 틀리면 재입력으로 돌아간다.
      bool passphraseWasChecked() =>
          findText(t.wallet_home_screen.hot_wallet_restore.secret_unavailable_title).evaluate().isNotEmpty ||
          find.text(t.wallet_home_screen.hot_wallet_setup.passphrase_incorrect).evaluate().isNotEmpty;
      Future<void> submitPassphrase() async {
        await tapSign(tester);
        expect(sheet, findsOneWidget);
        await tester.enterText(find.descendant(of: sheet, matching: find.byType(EditableText)), 'secret');
        await tester.pump();
        await tester.tap(find.descendant(of: sheet, matching: find.text(t.sign)));
        await settle(tester);
      }

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await opensUtxoSelectionSheetOnEntry(
          tester,
          manualMode: true,
          withSelectedUtxos: true,
          auth: auth,
          hotWalletPassphrase: true,
          exerciseHotWalletSigning: (send) async {
            await submitPassphrase();
            expect(keyRequests(hardware), 1);
            expect(auth.biometricCalls, 1);
            final navigator = await passBiometricsThenCover(tester, auth);
            expect(passphraseWasChecked(), isFalse);
            expect(send.txWaitingForSign, isNull);

            // 덮은 화면이 닫히면 다시 제출할 수 있고, 그때는 유비키 뒤에 패스프레이즈를 확인한다.
            navigator.pop();
            await settle(tester);
            await submitPassphrase();
            expect(keyRequests(hardware), 2);
            expect(passphraseWasChecked(), isTrue);
          },
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
