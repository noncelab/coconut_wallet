import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/safety/safety_state.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/wallet_address.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/rescue_ready_provider.dart';
import 'package:coconut_wallet/providers/safety_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/safety/rescue/rescue_ready_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/model/response/recommended_fee.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/safety/wallet_verification.dart';
import 'package:coconut_wallet/services/wallet_add_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../analytics/screen_view_recorder.dart';
import '../../../fixtures/cjk_test_font.dart';
import '../../../fixtures/thai_test_font.dart';
import '../../../fixtures/yubikey/yubikey_render.dart' show loadYubikeyRenderFonts;
import '../../../mock/wallet_mock.dart';
import '../../../services/safety/safety_fakes.dart';
import '../safety_test_harness.dart' show useLocale;

const rescueTestAddress = 'bcrt1qxa3vg30kvqsd73knsv0dj8z26jx223chv8fzcx';

Uint8List _entropy(int seed) => Uint8List.fromList(List.filled(16, seed));

SinglesigWalletItem rescueWallet(int id, int seed, {bool hot = false, String? name}) {
  final vault = SingleSignatureVault.fromEntropy(_entropy(seed));
  return SinglesigWalletItem(
    id: id,
    name: name ?? 'w$id',
    colorIndex: 0,
    iconIndex: 0,
    descriptor: vault.descriptor,
    hotWalletMetadata:
        hot
            ? HotWalletMetadata(
              walletId: id,
              secureStorageKey: 'k$id',
              masterFingerprint: vault.keyStore.masterFingerprint,
              derivationPath: vault.derivationPath,
              accountIndex: 0,
              backupVerified: true,
              enterPassphraseWhenSigning: false,
              createdAt: DateTime(2026, 10, 1),
            )
            : null,
  );
}

SinglesigWalletItem walletWithoutMfp(int id, int seed) {
  final xpub = SingleSignatureVault.fromEntropy(_entropy(seed)).keyStore.extendedPublicKey.serialize();
  final wallet = SingleSignatureWallet.fromExtendedPublicKey(
    AddressType.p2wpkh,
    xpub,
    WalletAddService.masterFingerprintPlaceholder,
  );
  return SinglesigWalletItem(id: id, name: 'w$id', colorIndex: 0, iconIndex: 0, descriptor: wallet.descriptor);
}

class RescueTestWallets extends SafetyWalletsFake {
  RescueTestWallets(super.wallets);

  /// 주소 → 그 주소를 가진 지갑들(같은 디스크립터를 핫·보기 전용으로 둘 다 가질 수 있다)
  final owners = <String, Set<int>>{};

  @override
  WalletAddress getReceiveAddress(int walletId) => throw StateError('no generated address');

  @override
  int? findWalletIdContainingAddress(String address) => owners[address]?.first;

  @override
  bool containsAddress(int walletId, String address, {bool? isChange}) => owners[address]?.contains(walletId) ?? false;
}

/// 지금 이동은 Safety Assist 흐름(Track H)이 맡는다. 화면은 부르기만 하는지 본다
class RescueTestProvider extends RescueReadyProvider {
  RescueTestProvider({
    required super.walletProvider,
    required super.nodeProvider,
    required super.entitlement,
    super.store,
  }) : super(fetchFees: () async => RecommendedFee(10, 10, 10, 10, 1));

  final moves = <int>[];

  /// 제외 지갑에서 도출된 주소(실제 도출은 isolate라 위젯 테스트의 가짜 시간에서 돌지 않는다. 규칙은 provider 테스트가 본다)
  final derivedFromExcluded = <String>{};

  /// 도출 확인 자체가 실패(isolate 오류 등)
  bool deriveFails = false;

  @override
  Future<void> moveNow(BuildContext context, int walletId, {String? incidentId}) async => moves.add(walletId);

  @override
  Future<bool> derivesFromExcludedWallet(int walletId, String address) async {
    if (deriveFails) throw StateError('derive failed');
    return derivedFromExcluded.contains(address);
  }
}

late RescueTestWallets wallets;
late SafetyNodeFake node;
late SafetyStoreFake store;
late FakeEntitlementService premium;
late RescueTestProvider rescue;
late RescueDraftSummary draft;

void setUpRescueScreen() {
  setUpAll(() {
    NetworkType.setNetworkType(NetworkType.regtest);
    LocaleSettings.setLocaleSync(AppLocale.ko);
  });

  setUp(() {
    wallets = RescueTestWallets([
      rescueWallet(1, 1, hot: true),
      rescueWallet(2, 2),
      walletWithoutMfp(4, 4),
      rescueWallet(6, 6, hot: true),
    ]);
    wallets.balances[1] = Balance(150000, 0);
    node = SafetyNodeFake();
    store = SafetyStoreFake();
    draft = RescueDraftSummary(
      destinationAddress: rescueTestAddress,
      amount: 148590,
      fee: 1410,
      inputCount: 2,
      feeRate: 10,
      preparedAt: DateTime.now().subtract(const Duration(minutes: 3)),
    );
    store.state = SafetyState(
      rescue: {1: (destination: RescueDestination(walletId: 2, setAt: DateTime(2026, 10, 20)), draft: draft)},
    );
    premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
  });

  tearDown(() {
    rescue.dispose();
    wallets.dispose();
    node.dispose();
  });
}

Future<void> pumpScreen(
  WidgetTester tester,
  CoconutThemeVariant variant, {
  int? walletId,
  SafetyState? safety,
  SafetyProvider? safetyProvider,
  ScreenViewRecorder? recorder,
  EntitlementService? entitlement,
  GlobalKey? renderKey,
  Size? size,
  List<String>? fontFamilyFallback,
}) async {
  // 목적지 시트의 모든 줄이 한 화면에 그려지게(ListView.builder는 화면 밖 줄을 만들지 않는다)
  tester.view.physicalSize = size ?? (renderKey == null ? const Size(400, 1600) : const Size(390, 844));
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final service = entitlement ?? premium;
  final theme = buildCoconutThemeData(variant: variant);
  rescue = RescueTestProvider(walletProvider: wallets, nodeProvider: node, entitlement: service, store: store);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<WalletProvider>.value(value: wallets),
        ChangeNotifierProvider<RescueReadyProvider>.value(value: rescue),
        Provider<EntitlementService>.value(value: service),
        if (safety != null || safetyProvider != null)
          ChangeNotifierProvider<SafetyProvider>.value(
            value: safetyProvider ?? SafetyProvider.fixed(null, state: safety),
          ),
        // 페이월은 스스로 화면을 기록한다(앱은 루트에서 AnalyticsService를 준다). 기록기를 주지 않으면 꺼진 서비스
        Provider<AnalyticsService>.value(value: recorder ?? AnalyticsService(null, true)),
      ],
      child: MaterialApp(
        theme:
            fontFamilyFallback == null
                ? theme
                : theme.copyWith(textTheme: theme.textTheme.apply(fontFamilyFallback: fontFamilyFallback)),
        home: RescueReadyScreen(walletId: walletId),
        navigatorObservers: [if (recorder != null) recorder.observer],
        builder: renderKey == null ? null : (_, child) => RepaintBoundary(key: renderKey, child: child!),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Text textOf(WidgetTester tester, Finder finder) => tester.widget<Text>(finder);

/// 단어 이음 문자(R1, U+2060)를 빼면 [text]와 같은 글. 공용 부품(SafetyChoiceRow·주소 시트·검증 줄)이 이음 문자를
/// 넣는지와 무관하게 찾는다. 이 화면이 직접 넣는 R1은 따로 정확히 본다
Finder plainText(String text) => find.byWidgetPredicate((w) => w is Text && w.data?.replaceAll('\u2060', '') == text);
Finder plainTextContaining(String text) =>
    find.byWidgetPredicate((w) => w is Text && (w.data?.replaceAll('\u2060', '').contains(text) ?? false));

void expectFirstWalletBelowTitle(WidgetTester tester) {
  final title = plainText(t.premium.rescue.picker_question);
  final appBar = find.ancestor(of: title, matching: find.byKey(const Key('rescue-destination-header')));
  expect(find.descendant(of: appBar, matching: find.byType(Text)), findsOneWidget);
  final list = tester.widget<ListView>(find.byKey(const Key('rescue-destination-list')));
  final firstWallet = find.byKey(const Key('rescue-destination-wallet:2'));
  final topPadding = list.padding!.resolve(TextDirection.ltr).top;
  expect(tester.getTopLeft(firstWallet).dy, closeTo(tester.getBottomLeft(appBar).dy + topPadding, 0.1));
}

WatchOnlyVerification verification(
  WalletItemBase wallet,
  VerificationResult result, {
  String? descriptorHash,
  DateTime? at,
  VerificationMethod method = VerificationMethod.qr,
}) => WatchOnlyVerification(
  method: method,
  result: result,
  matchedIndex: 0,
  descriptorHash: descriptorHash ?? WalletVerification.descriptorHash(wallet.descriptor),
  at: at ?? DateTime(2026, 10, 20),
);

Future<void> loadDestinationFonts() async {
  await loadYubikeyRenderFonts();
  await loadCjkTestFont();
  await loadThaiTestFont();
}

List<String>? destinationFontFallback(AppLocale locale) => switch (locale) {
  AppLocale.ja => const [cjkTestFontFamily],
  AppLocale.th => const [thaiTestFontFamily],
  _ => null,
};

bool hasDestinationFont(AppLocale locale) => switch (locale) {
  AppLocale.ja => hasCjkTestFont,
  AppLocale.th => hasThaiTestFont,
  _ => true,
};

void setDestinationViewport(WidgetTester tester, double scale) {
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final padding = FakeViewPadding(top: scale == 1 ? 47 : 20, bottom: scale == 1 ? 34 : 0);
  tester.view.viewPadding = padding;
  tester.view.padding = padding;
}

Future<String> pumpLongDestination(
  WidgetTester tester,
  AppLocale locale, {
  required bool expired,
  int repeats = 7,
  bool bsmsMismatch = false,
  GlobalKey? renderKey,
}) async {
  useLocale(locale);
  final name = List.filled(repeats, '부모님과 함께 관리하는 장기 비상금 지갑').join(' ');
  final wallet = bsmsMismatch ? WalletMock.createMultiSigWalletItem(id: 2, name: name) : rescueWallet(2, 2, name: name);
  wallets.walletItemListNotifier.value = [wallets.walletItemList.first, wallet];
  if (expired) {
    premium.emit(const PremiumState(PremiumStatus.expired));
  } else {
    store.state = SafetyState.initial();
  }
  if (bsmsMismatch) {
    store.state = store.state.copyWith(bsms: {2: _mismatchedBsms(wallet)});
  }
  setDestinationViewport(tester, 2);
  await pumpScreen(
    tester,
    CoconutThemeVariant.light,
    walletId: 1,
    size: const Size(320, 568),
    fontFamilyFallback: destinationFontFallback(locale),
    renderKey: renderKey,
  );
  return name;
}

Future<SinglesigWalletItem> pumpLocalizedDestination(
  WidgetTester tester,
  AppLocale locale,
  Size size,
  double scale, {
  GlobalKey? renderKey,
}) async {
  useLocale(locale);
  setDestinationViewport(tester, scale);
  final vault = rescueWallet(2, 2, name: locale == AppLocale.ko ? '금고' : 'Vault');
  wallets.walletItemListNotifier.value = [wallets.walletItemList.first, vault, walletWithoutMfp(4, 4)];
  store.state = SafetyState(watchOnlyVerifications: {2: verification(vault, VerificationResult.match)});
  await pumpScreen(
    tester,
    CoconutThemeVariant.dark,
    walletId: 1,
    size: size,
    fontFamilyFallback: destinationFontFallback(locale),
    renderKey: renderKey,
    safety: store.state,
  );
  return vault;
}

BsmsVerification _mismatchedBsms(WalletItemBase wallet) => BsmsVerification(
  matched: false,
  configHash: WalletVerification.descriptorHash(wallet.descriptor),
  at: DateTime(2026, 10, 20),
);

Future<void> pumpExcludedDestinations(WidgetTester tester, {GlobalKey? renderKey}) async {
  final multisig = WalletMock.createMultiSigWalletItem(id: 8, name: '가족 지갑');
  final alias = rescueWallet(9, 2, name: '보기 전용 사본');
  wallets.walletItemListNotifier.value = [...wallets.walletItemList, multisig, alias];
  store.state = store.state.copyWith(
    watchOnlyVerifications: {
      2: verification(wallets.walletItemList[1], VerificationResult.mismatch),
      9: verification(alias, VerificationResult.mismatch, descriptorHash: 'old'),
    },
    bsms: {8: _mismatchedBsms(multisig)},
    cautionWalletIds: {4},
  );
  await pumpScreen(tester, CoconutThemeVariant.light, walletId: 6, size: const Size(393, 852), renderKey: renderKey);
}

Future<void> pumpRescueWithoutSubscription(WidgetTester tester, {GlobalKey? renderKey}) async {
  NetworkType.setNetworkType(NetworkType.mainnet);
  addTearDown(() => NetworkType.setNetworkType(NetworkType.regtest));
  premium.emit(const PremiumState(PremiumStatus.none));
  await pumpScreen(tester, CoconutThemeVariant.light, size: const Size(393, 852), renderKey: renderKey);
}
