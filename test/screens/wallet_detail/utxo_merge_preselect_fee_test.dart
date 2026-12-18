import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/enums/utxo_enums.dart';
import 'package:coconut_wallet/enums/utxo_merge_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/wallet_address.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/utxo_merge/utxo_merge_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/address_repository.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/screens/wallet_detail/utxo_merge/utxo_merge_screen.dart';
import 'package:coconut_wallet/services/model/response/recommended_fee.dart';
import 'package:coconut_wallet/utils/fee_rate_mixin.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:provider/provider.dart';

import '../../mock/utxo_mock.dart';
import '../../mock/wallet_sync_node_provider_mock.dart';
import '../../repository/realm/test_realm_manager.dart';

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  _Wallets(this.wallet, this.vault, this.utxos);
  final WalletItemBase wallet;
  final SingleSignatureVault vault;
  final UtxoRepository utxos;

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
  WalletAddress getReceiveAddress(int walletId) => _address(0, false);
  @override
  WalletAddress getChangeAddress(int walletId) => _address(1, true);
  @override
  List<UtxoState> getUtxoList(int walletId) => utxos.getUtxoStateList(walletId);
  @override
  List<UtxoState> getUtxoListByStatus(int walletId, UtxoStatus utxoStatus) => const [];
}

class _Connectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  @override
  bool get isInternetOn => true;
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  String getFiatPrice(int satoshiAmount, {FiatCode? fiatCode, bool showCurrencySymbol = true}) => '';
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  BitcoinUnit get currentUnit => BitcoinUnit.sats;
  @override
  TransactionFeeLevel get defaultFeeLevel => TransactionFeeLevel.halfhour;
  @override
  String get language => 'ko';
  @override
  List<int> get walletOrder => const [1];
  @override
  UtxoOrder get utxoSortOrder => UtxoOrder.byAmountDesc;
}

/// 미리 선택해 합치기 화면을 열 때 수수료 기본값(보통)과 예상 수수료가 기존 진입과 같이 채워지는지 확인한다.
void main() {
  late TestRealmManager manager;
  late WalletSyncNodeProviderMock node;
  final vault = SingleSignatureVault.fromEntropy(Uint8List(16));
  final smallIds = {for (var i = 0; i < 12; i++) getUtxoId(i.toRadixString(16).padLeft(64, '0'), 0)};

  setUpAll(() {
    NetworkType.setNetworkType(NetworkType.regtest);
    LocaleSettings.setLocaleSync(AppLocale.ko);
  });

  setUp(() {
    manager = TestRealmManager();
    node = WalletSyncNodeProviderMock();
    manager.realm.write(() {
      manager.realm.add(
        RealmWalletBase(
          1,
          0,
          0,
          vault.descriptor,
          'QA',
          WalletType.singleSignature.name,
          generatedReceiveIndex: 19,
          generatedChangeIndex: 19,
        ),
      );
      manager.realm.addAll<RealmWalletAddress>([
        for (final isChange in [false, true])
          for (var i = 0; i < 20; i++)
            RealmWalletAddress(
              getWalletAddressId(1, i, vault.getAddress(i, isChange: isChange)),
              1,
              vault.getAddress(i, isChange: isChange),
              i,
              isChange,
              '${vault.derivationPath}/${isChange ? 1 : 0}/$i',
              false,
              0,
              0,
              0,
            ),
      ]);
      manager.realm.add(
        UtxoMock.createUnspentRealmUtxo(
          walletId: 1,
          address: vault.getAddress(19),
          amount: 1000000,
          transactionHash: 'f' * 64,
          addressIndex: 19,
        ),
      );
      for (var i = 0; i < 12; i++) {
        manager.realm.add(
          UtxoMock.createUnspentRealmUtxo(
            walletId: 1,
            address: vault.getAddress(i),
            amount: 20000,
            transactionHash: i.toRadixString(16).padLeft(64, '0'),
            addressIndex: i,
          ),
        );
      }
    });
  });
  tearDown(() => manager.dispose());

  Future<void> settle(WidgetTester tester, [int steps = 12]) async {
    for (var i = 0; i < steps; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<UtxoMergeViewModel> open(
    WidgetTester tester, {
    required Future<RecommendedFee?> Function() loader,
    Set<String>? preselect,
  }) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(393 * 2, 852 * 2);
    addTearDown(tester.view.reset);
    final wallet = SinglesigWalletItem(id: 1, name: 'QA', colorIndex: 0, iconIndex: 0, descriptor: vault.descriptor);
    final utxos = UtxoRepository(manager);
    final wallets = _Wallets(wallet, vault, utxos);
    final tags = UtxoTagProvider(utxos);
    addTearDown(tags.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AnalyticsService>.value(value: AnalyticsService(null, false)),
          Provider<SendInfoProvider>.value(value: SendInfoProvider()),
          ChangeNotifierProvider<WalletProvider>.value(value: wallets),
          ChangeNotifierProvider<PreferenceProvider>(create: (_) => _Preferences()),
          ChangeNotifierProvider<UtxoTagProvider>.value(value: tags),
          ChangeNotifierProvider<NodeProvider>.value(value: node),
          ChangeNotifierProvider<ConnectivityProvider>(create: (_) => _Connectivity()),
          ChangeNotifierProvider<PriceProvider>(create: (_) => _Prices()),
          Provider<UtxoRepository>.value(value: utxos),
          Provider<AddressRepository>.value(value: AddressRepository(manager)),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          home: LoaderOverlay(
            child: UtxoMergeScreen(
              id: 1,
              isActive: true,
              initialSelectedUtxoIds: preselect,
              recommendedFeesLoader: loader,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    return tester.element(find.byType(Selector<UtxoMergeViewModel, UtxoMergeStep>)).read<UtxoMergeViewModel>();
  }

  // 낮음 10 · 보통 20 · 높음 30 sat/vB
  Future<RecommendedFee?> fees() async => RecommendedFee(30, 20, 10, 5, 1);

  /// 기존 진입: 사용자가 기준을 고르고 받는 주소 단계까지 가는 흐름
  void walkNormalEntry(UtxoMergeViewModel viewModel) {
    viewModel
      ..confirmMergeMethodSelection(UtxoMergeMethod.smallAmounts)
      ..confirmAmountRangeSelection(range: UtxoAmountRange.below0001, customAmountText: null, isLessThan: false)
      ..setCurrentStep(UtxoMergeStep.selectReceiveAddress)
      ..runMergeTransactionPreparationNow();
  }

  void expectReady(UtxoMergeViewModel viewModel) {
    expect(viewModel.feeRateInput, '20.0', reason: '수수료 기본값(보통=halfHourFee)');
    expect(viewModel.feeInfos[1].satsPerVb, 20);
    expect(viewModel.mergeState, MergeState.ready);
    expect(viewModel.estimatedFeeText, endsWith('BTC'));
    expect(viewModel.isMergeButtonEnabled, isTrue);
  }

  testWidgets('미리 선택 + 수수료 정상: 보통이 선택되고 합치기 거래가 준비되어 예상 수수료가 보인다', (tester) async {
    final viewModel = await open(tester, loader: fees, preselect: smallIds);
    expect(viewModel.currentStep, UtxoMergeStep.selectReceiveAddress);
    expectReady(viewModel);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('미리 선택 + 수수료 응답이 늦음: 받기 전에는 비어 있다가 받으면 기본값과 예상 수수료가 채워진다', (tester) async {
    final completer = Completer<RecommendedFee?>();
    final viewModel = await open(tester, loader: () => completer.future, preselect: smallIds);
    expect(viewModel.feeRateInput, isEmpty);
    expect(viewModel.estimatedFeeText, '-');
    expect(viewModel.isMergeButtonEnabled, isFalse);

    completer.complete(RecommendedFee(30, 20, 10, 5, 1));
    await settle(tester);
    expectReady(viewModel);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('미리 선택 + 수수료 조회 실패: 비어 있고 합치기가 막히며, 다시 받으면 준비된다', (tester) async {
    var ok = false;
    final viewModel = await open(
      tester,
      loader: () async => ok ? RecommendedFee(30, 20, 10, 5, 1) : null,
      preselect: smallIds,
    );
    expect(viewModel.recommendedFeeFetchStatus, RecommendedFeeFetchStatus.failed);
    expect(viewModel.feeRateInput, isEmpty);
    expect(viewModel.estimatedFeeText, '-');
    expect(viewModel.isMergeButtonEnabled, isFalse);

    ok = true;
    await viewModel.refreshRecommendedFees();
    await settle(tester);
    expectReady(viewModel);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('기존 진입(미리 선택 없음)과 같은 수수료 기본값·예상 수수료가 나온다', (tester) async {
    final viewModel = await open(tester, loader: fees);
    expect(viewModel.currentStep, isNot(UtxoMergeStep.selectReceiveAddress));
    walkNormalEntry(viewModel);
    await settle(tester);
    expectReady(viewModel);
    final normalEntryFee = viewModel.estimatedFeeText;
    await tester.pump(const Duration(seconds: 5));

    // 같은 UTXO를 미리 선택해 열면 같은 값이다.
    await tester.pumpWidget(const SizedBox());
    final preselected = await open(tester, loader: fees, preselect: smallIds);
    expectReady(preselected);
    expect(preselected.estimatedFeeText, normalEntryFee);
    await tester.pump(const Duration(seconds: 5));
  });
}
