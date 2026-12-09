import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart' show TransactionType;
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/screens/home/balance_by_wallet_screen.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/utxo_summary_fee_view_model.dart';
import 'package:coconut_wallet/screens/home/hodl_insights_screen.dart';
import 'package:coconut_wallet/screens/home/utxo_summary_screen.dart';
import 'package:coconut_wallet/services/model/response/recommended_fee.dart';
import 'package:coconut_wallet/utils/utxo_tier_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tuple/tuple.dart';

import '../test/mock/transaction_mock.dart';
import '../test/mock/utxo_mock.dart';
import '../test/mock/wallet_mock.dart';

/// HODL 인사이트 상세 화면(지갑별 잔액, UTXO 요약)을 실기기에서 자동으로 확인한다.
///
/// 앱 전체(Realm/노드)를 띄우지 않고 가짜 데이터 제공자 위에서 실제 화면과 전환을 그대로 쓴다.
/// 수수료는 UtxoSummaryScreen이 쓰는 기본 조회 대신 화면이 직접 로드하므로,
/// 기기에서 네트워크가 없으면 수수료 오류 상태가 나올 수 있다. 그 경우 칩 전환 검증은 건너뛰지 않고 실패로 남긴다.
///
/// 실행:
/// ```bash
/// .fvm/flutter_sdk/bin/flutter test integration_test/hodl_insight_detail_test.dart --flavor regtest -d <device>
/// ```
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // 실기기 화면에 진행 모습이 계속 그려지게 한다(기본값 fadePointers는 pump한 프레임만 그린다).
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  final walletA = WalletMock.createSingleSigWalletItem(id: 21, name: 'Alpha');
  final walletB = WalletMock.createSingleSigWalletItem(id: 22, name: 'Bravo');
  final walletC = WalletMock.createSingleSigWalletItem(id: 23, name: 'Charlie');

  late Directory shotDir;
  var shotNo = 0;

  Future<void> shot(WidgetTester tester, String name) async {
    try {
      // iOS에서 binding.takeScreenshot은 Flutter 화면 대신 "Test starting..." 오버레이를 찍으므로
      // 화면 루트의 RepaintBoundary를 직접 이미지로 만든다.
      final bytes = await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot-root')));
        final image = await boundary.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ImageByteFormat.png);
        return data!.buffer.asUint8List();
      });
      final file = File('${shotDir.path}/${(++shotNo).toString().padLeft(2, '0')}_$name.png');
      await file.writeAsBytes(bytes!);
      // flutter test는 기기 파일을 가져오지 못하므로 로그로 내보낸다(tool/decode_screenshots 참고: SHOTB64 줄을 이어 붙여 base64 복원).
      final b64 = base64Encode(bytes);
      final name0 = file.uri.pathSegments.last;
      for (var i = 0; i * 700 < b64.length; i++) {
        // ignore: avoid_print
        print('SHOTB64 $name0 $i ${b64.substring(i * 700, (i + 1) * 700 > b64.length ? b64.length : (i + 1) * 700)}');
      }
      // ignore: avoid_print
      print('SCREENSHOT ${file.path}');
    } catch (e) {
      // ignore: avoid_print
      print('SCREENSHOT_FAILED $name: $e');
    }
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPrefsRepository().init();
    final docs = await getApplicationDocumentsDirectory();
    shotDir = Directory('${docs.path}/hodl_shots');
    if (shotDir.existsSync()) shotDir.deleteSync(recursive: true);
    shotDir.createSync(recursive: true);
    // ignore: avoid_print
    print('SCREENSHOT_DIR ${shotDir.path}');
  });

  // 소액 UTXO가 5개 있는 지갑 A는 합치기 대상이 된다.
  Map<int, List<UtxoState>> utxos() => {
    21: [for (var i = 0; i < 5; i++) _utxo(21, i, 5000 + i * 1000), _utxo(21, 9, 300000, height: 200)],
    22: [_utxo(22, 1, 3000000), _utxo(22, 2, 2000000, height: 150)],
    23: [_utxo(23, 1, 800000), _utxo(23, 2, 90000, height: 300), _utxo(23, 3, 80000, height: 310)],
  };

  // 지갑별 최근 변화량이 잔액 순서와 다르게 되도록 한다. 잔액: B > C > A, 변화량: C > A > B.
  Map<int, List<TransactionRecord>> txs() {
    final now = DateTime.now();
    TransactionRecord received(int wallet, int amount, int hash) => TransactionMock.createMockTransactionRecord(
      transactionHash: hash.toRadixString(16).padLeft(64, '0'),
      timestamp: now.subtract(const Duration(days: 2)),
      blockHeight: 500 + hash,
      transactionType: TransactionType.received,
      amount: amount,
      fee: 0,
    );
    return {
      21: [received(21, 250000, 1)],
      22: [received(22, 100000, 2)],
      23: [received(23, 600000, 3)],
    };
  }

  Future<ValueKey<String>> pumpHome(WidgetTester tester, {List<RouteSettings>? pushed}) async {
    // 주의: tester.view.physicalSize/devicePixelRatio를 덮어쓰지 않는다. 실기기 화면 크기와 다른 크기로
    // 장면을 내보내면 엔진이 그 프레임을 화면에 올리지 않아 'Test starting...'만 남을 수 있다.
    final data = HomeWidgetsViewModel(
      walletProvider: _Wallets([walletA, walletB, walletC], utxos(), txs()),
      preferenceProvider: _Preferences(),
      priceProvider: _Prices(),
      targetSatsOf: (_) => null,
      now: DateTime.now,
      usesFakeBalance: false,
    );
    addTearDown(data.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<HomeWidgetsViewModel>.value(
        value: data,
        child: RepaintBoundary(
          key: const Key('shot-root'),
          child: MaterialApp(
            theme: buildCoconutThemeData(),
            onGenerateRoute: (settings) {
              pushed?.add(settings);
              return MaterialPageRoute<void>(
                settings: settings,
                builder:
                    (_) =>
                        settings.name == AppRouteNames.utxoOrganizer
                            ? const Scaffold(body: Center(child: Text('organizer-stub', key: Key('organizer-stub'))))
                            : const Scaffold(),
              );
            },
            home: Builder(
              builder:
                  (context) => Scaffold(
                    body: Center(
                      child: ElevatedButton(
                        key: const Key('open-hodl'),
                        onPressed: () => HodlInsightsScreen.open(context),
                        child: const Text('open'),
                      ),
                    ),
                  ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    return const ValueKey('home');
  }

  // 사람이 폰 화면으로 따라볼 수 있게 실제 시간이 흐르도록 기다린다(프레임은 계속 그린다).
  Future<void> live(WidgetTester tester, int ms) async {
    for (var elapsed = 0; elapsed < ms; elapsed += 100) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  // 화면 전환·칩 탭·스크롤 뒤에 사람이 볼 시간을 준다.
  Future<void> pause(WidgetTester tester, [int ms = 3000]) => live(tester, ms);

  const totalSteps = 10;
  var stepNo = 0;
  void step(String text) {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    // ignore: avoid_print
    print('STEP ${++stepNo}/$totalSteps: $text ${two(n.hour)}:${two(n.minute)}:${two(n.second)}');
  }

  Future<void> openInsights(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('open-hodl')));
    await live(tester, 1500);
    expect(find.byKey(const Key('hodl-insights-list')), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  Future<void> tapCard(WidgetTester tester, Key key) async {
    final finder = find.byKey(key);
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable:
          find.descendant(of: find.byKey(const Key('hodl-insights-list')), matching: find.byType(Scrollable)).first,
    );
    await pause(tester); // 스크롤된 카드를 보여 준다
    await tester.tap(finder, warnIfMissed: false);
    await live(tester, 1500);
  }

  double topOf(WidgetTester tester, int walletId) =>
      tester.getTopLeft(find.byKey(ValueKey('balance-by-wallet-row-$walletId'))).dy;

  testWidgets('지갑별 잔액 상세: 진입, 정렬 칩 전환, 뒤로가기', (tester) async {
    await pumpHome(tester);
    step('HODL 인사이트 첫 화면 열기 (5초 대기)');
    await openInsights(tester);
    await shot(tester, 'insights');
    await live(tester, 5000);

    step('지갑별 잔액 카드로 스크롤해 눌러 상세 진입');
    await tapCard(tester, const Key('hodl-insights-balance-by-wallet'));
    expect(find.byKey(const Key('balance-by-wallet-list')), findsOneWidget, reason: '지갑별 잔액 상세 진입 실패');
    expect(tester.takeException(), isNull, reason: '진입 전환 중 예외');
    await shot(tester, 'balance_by_wallet');
    await pause(tester);

    final list = find.byKey(const Key('balance-by-wallet-list'));
    final scrollable = find.descendant(of: list, matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(
      find.byKey(const Key('balance-by-wallet-sort-change')),
      200,
      scrollable: scrollable,
    );
    await pause(tester);

    step('정렬 칩: 잔액 순');
    await tester.tap(find.byKey(const Key('balance-by-wallet-sort-balance')));
    await live(tester, 600);
    final byBalance = [22, 23, 21]..sort((a, b) => topOf(tester, a).compareTo(topOf(tester, b)));
    expect(byBalance, [22, 23, 21], reason: '잔액 순 목록 순서');
    await shot(tester, 'sort_balance');
    await pause(tester);

    step('정렬 칩: 변화량 순');
    await tester.tap(find.byKey(const Key('balance-by-wallet-sort-change')));
    await live(tester, 600);
    final byChange = [22, 23, 21]..sort((a, b) => topOf(tester, a).compareTo(topOf(tester, b)));
    // ignore: avoid_print
    print('ROW_ORDER balance=$byBalance change=$byChange');
    expect(byChange, isNot(byBalance), reason: '변화량 순으로 바꿨는데 순서가 그대로');
    expect(byChange.first, 23, reason: '변화량이 가장 큰 지갑 C가 맨 위여야 함');
    await shot(tester, 'sort_change');
    expect(tester.takeException(), isNull);
    await pause(tester);

    step('뒤로가기');
    // 아래 경로들의 뒤로가기 버튼도 남아 있으므로 이 화면 안의 것을 누른다.
    await tester.tap(find.descendant(of: find.byType(BalanceByWalletScreen), matching: find.byTooltip('Back')).first);
    await live(tester, 1500);
    expect(find.byKey(const Key('balance-by-wallet-list')), findsNothing, reason: '뒤로가기 후에도 상세 화면이 남음');
    expect(find.byKey(const Key('hodl-insights-list')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await shot(tester, 'back_to_insights');
    await pause(tester);
  });

  testWidgets('UTXO 요약 상세: 수수료 칩, 합치기 미리 선택, 정렬 행 오버플로 없음', (tester) async {
    final pushed = <RouteSettings>[];
    await pumpHome(tester, pushed: pushed);
    await openInsights(tester);
    await live(tester, 2000);

    step('UTXO 요약 카드를 눌러 상세 진입 (실제 카드 경로)');
    await tapCard(tester, const Key('hodl-insights-utxo-card'));
    expect(find.byKey(const Key('utxo-summary-summary')), findsOneWidget, reason: 'UTXO 요약 상세 진입 실패');
    expect(tester.takeException(), isNull, reason: '진입 전환 중 예외');
    await shot(tester, 'utxo_summary_top');
    await pause(tester);

    // 카드 경로는 화면이 수수료를 직접 조회한다(외부 네트워크). 결과는 참고용으로 기록만 하고 단언하지 않는다.
    for (var i = 0; i < 20 && find.byKey(const Key('utxo-summary-cost-total')).evaluate().isEmpty; i++) {
      await live(tester, 500);
    }
    // ignore: avoid_print
    print('FEE_LOOKUP_REAL(참고, 단언 없음) failed=${find.byKey(const Key('utxo-summary-fee-error')).evaluate().isNotEmpty}');

    step('양 끝 정렬 행·보유 기간 행 등 각 카드를 스크롤하며 오버플로 확인');
    final scrollable = find.descendant(of: find.byType(Scaffold).last, matching: find.byType(Scrollable)).first;
    for (final key in const [
      'utxo-summary-summary',
      'utxo-summary-cost',
      'utxo-summary-holding',
      'utxo-summary-tags',
      'utxo-summary-merge',
    ]) {
      final finder = find.byKey(Key(key));
      if (finder.evaluate().isEmpty) continue;
      await tester.scrollUntilVisible(finder, 150, scrollable: scrollable);
      await pause(tester);
      expect(tester.takeException(), isNull, reason: '$key 영역 오버플로/예외');
      await shot(tester, key);
    }

    // 고정 수수료를 쓰려면 화면의 feeViewModel을 주입해야 하는데, 카드 경로(UtxoSummaryScreen.open)는
    // 주입 인자가 없다. 앱 코드를 바꾸지 않고, 같은 인사이트 뷰모델로 화면을 직접 열어 주입한다.
    step('상세에서 뒤로 나와, 고정 수수료(낮음10·보통20·높음30 sat/vB)를 주입한 UTXO 요약 열기');
    final insightsContext = tester.element(find.byType(HodlInsightsScreen));
    final insights = Provider.of<HodlInsightsViewModel>(insightsContext, listen: false);
    await tester.tap(find.descendant(of: find.byType(UtxoSummaryScreen), matching: find.byTooltip('Back')).first);
    await live(tester, 1500);
    await pause(tester);
    final fees = UtxoSummaryFeeViewModel(loader: () async => RecommendedFee(30, 20, 10, 5, 1));
    addTearDown(fees.dispose);
    // ignore: unawaited_futures
    Navigator.of(
      insightsContext,
    ).push(MaterialPageRoute<void>(builder: (_) => UtxoSummaryScreen(viewModel: insights, feeViewModel: fees)));
    await live(tester, 1500);
    expect(find.byKey(const Key('utxo-summary-fee-error')), findsNothing, reason: '고정 수수료를 주입했는데 오류 상태');
    expect(find.byKey(const Key('utxo-summary-cost-total')), findsOneWidget, reason: '고정 수수료로 비용이 계산되지 않음');
    // ignore: avoid_print
    print('FEE_LOOKUP failed=false (고정 주입)');
    await pause(tester);

    step('수수료 칩: 낮음 → 보통 → 높음');
    final fixedScrollable = find.descendant(of: find.byType(Scaffold).last, matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.byKey(const Key('utxo-summary-fee-low')), -150, scrollable: fixedScrollable);
    await pause(tester);
    int total() => int.parse(
      tester.widget<Text>(find.byKey(const Key('utxo-summary-cost-total'))).data!.replaceAll(RegExp(r'[^0-9]'), ''),
    );
    await tester.tap(find.byKey(const Key('utxo-summary-fee-low')));
    await live(tester, 600);
    final low = total();
    await pause(tester);
    await tester.tap(find.byKey(const Key('utxo-summary-fee-normal')));
    await live(tester, 600);
    final normal = total();
    await pause(tester);
    await tester.tap(find.byKey(const Key('utxo-summary-fee-high')));
    await live(tester, 600);
    final high = total();
    // ignore: avoid_print
    print('FEE_TOTALS low=$low normal=$normal high=$high');
    expect(low, lessThan(normal), reason: '낮음 >= 보통');
    expect(normal, lessThan(high), reason: '보통 >= 높음');
    // 낮음 10 → 높음 30 sat/vB. 구간별 올림 때문에 정확히 3배는 아니어도 그 근처다.
    expect(high, inInclusiveRange(low * 3 - 4, low * 3), reason: '고정 수수료 비율(3배)과 다름');
    expect(tester.takeException(), isNull);
    await shot(tester, 'fee_high');
    await pause(tester);

    step('합치기 버튼 탭 → 합치기 화면에 미리 선택될 UTXO 확인');
    final button = find.byKey(const Key('utxo-summary-merge-button-21'));
    await tester.scrollUntilVisible(button, 150, scrollable: fixedScrollable);
    await pause(tester);
    await shot(tester, 'merge_card');
    await tester.tap(button);
    await live(tester, 1500);

    final route = pushed.where((s) => s.name == AppRouteNames.utxoOrganizer).toList();
    expect(route, hasLength(1), reason: '합치기 화면 경로가 열리지 않음');
    final args = route.single.arguments as UtxoOrganizerRouteArgs;
    expect(args.id, 21);
    final expected =
        utxos()[21]!.where((u) => u.status == UtxoStatus.unspent && u.amount <= 100000).map((u) => u.utxoId).toSet();
    // ignore: avoid_print
    print('MERGE_ARGS ids=${args.initialMergeUtxoIds} expected=$expected');
    expect(args.initialMergeUtxoIds, isNotNull);
    expect(args.initialMergeUtxoIds!.length, greaterThanOrEqualTo(2));
    expect(args.initialMergeUtxoIds!.difference(expected), isEmpty, reason: '미리 선택된 UTXO가 소액 UTXO가 아님');
    expect(tester.takeException(), isNull);
    await shot(tester, 'merge_opened');
    await pause(tester);
    step('완료');
  });
}

UtxoState _utxo(int wallet, int n, int amount, {UtxoStatus status = UtxoStatus.unspent, int height = 100}) =>
    UtxoMock.createMockUtxoState(
      walletId: wallet,
      transactionHash: (wallet * 100 + n).toRadixString(16).padLeft(64, '0'),
      index: 0,
      address: 'a$wallet-$n',
      amount: amount,
      status: status,
      blockHeight: height,
    );

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  final List<WalletItemBase> items;
  final Map<int, List<UtxoState>> utxos;
  final Map<int, List<TransactionRecord>> txs;

  _Wallets(this.items, this.utxos, this.txs);

  @override
  WalletLoadState get walletLoadState => WalletLoadState.loadCompleted;

  @override
  late final ValueNotifier<WalletLoadState> walletLoadStateNotifier = ValueNotifier(walletLoadState);

  @override
  late final ValueNotifier<List<WalletItemBase>> walletItemListNotifier = ValueNotifier(items);

  @override
  List<WalletItemBase> get walletItemList => items;

  @override
  Balance getWalletBalance(int walletId) {
    final total = (utxos[walletId] ?? const []).fold<int>(0, (sum, u) => sum + u.amount);
    return Balance(total, 0);
  }

  @override
  List<TransactionRecord> getTransactionRecordList(int walletId) => txs[walletId] ?? const [];

  @override
  List<UtxoState> getUtxoList(int walletId) => utxos[walletId] ?? const [];

  @override
  List<RealmUtxoTag> getUtxoTags(int walletId) => const [];

  @override
  List<TransactionRecord> getConfirmedTransactionRecordListWithinDateRange(
    List<int> walletIds,
    Tuple2<DateTime, DateTime> dateRange,
  ) => [
    for (final id in walletIds)
      for (final tx in txs[id] ?? const <TransactionRecord>[])
        if (tx.blockHeight > 0 && !tx.timestamp.isBefore(dateRange.item1) && !tx.timestamp.isAfter(dateRange.item2)) tx,
  ];
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  BitcoinUnit get currentUnit => BitcoinUnit.btc;

  @override
  FiatCode get selectedFiat => FiatCode.KRW;

  @override
  bool get isFakeBalanceActive => false;

  @override
  List<int> get walletOrder => const [];

  @override
  UtxoTierTheme get utxoTierTheme => UtxoTierThemes.pastelWallet;
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  int? getBitcoinPriceForFiat(FiatCode fiatCode) => 130000000;

  @override
  DateTime? priceReceivedAt(FiatCode fiatCode) => DateTime.now();
}
