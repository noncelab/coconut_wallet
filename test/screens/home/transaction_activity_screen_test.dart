import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/transaction_address.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/screens/home/transaction_activity_screen.dart';
import 'package:coconut_wallet/utils/utxo_tier_theme.dart';
import 'package:coconut_wallet/widgets/common/icon/transaction_status_gradient_mask.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuple/tuple.dart';

import '../../mock/wallet_mock.dart';

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  final List<WalletItemBase> items;
  final Map<int, List<TransactionRecord>> records;

  _Wallets(this.items, this.records);

  @override
  WalletLoadState get walletLoadState => WalletLoadState.loadCompleted;

  @override
  late final ValueNotifier<WalletLoadState> walletLoadStateNotifier = ValueNotifier(walletLoadState);

  @override
  late final ValueNotifier<List<WalletItemBase>> walletItemListNotifier = ValueNotifier(items);

  @override
  List<WalletItemBase> get walletItemList => items;

  @override
  Balance getWalletBalance(int walletId) => Balance(0, 0);

  @override
  List<TransactionRecord> getTransactionRecordList(int walletId) => records[walletId] ?? const [];

  @override
  List<TransactionRecord> getConfirmedTransactionRecordListWithinDateRange(
    List<int> walletIds,
    Tuple2<DateTime, DateTime> dateRange,
  ) => [
    for (final id in walletIds)
      for (final tx in records[id] ?? const <TransactionRecord>[])
        if (tx.blockHeight > 0 && !tx.timestamp.isBefore(dateRange.item1) && !tx.timestamp.isAfter(dateRange.item2)) tx,
  ];

  @override
  List<UtxoState> getUtxoList(int walletId) => const [];

  @override
  List<RealmUtxoTag> getUtxoTags(int walletId) => const [];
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

class _Prices extends Fake with ChangeNotifier implements PriceProvider {}

// 정오로 고정하면 '오늘 오전' 거래가 항상 과거다.
final _now = DateTime(2026, 12, 4, 12);

TransactionRecord _tx(
  String hash,
  TransactionType type, {
  required DateTime at,
  int amount = 100000,
  int fee = 200,
  double vSize = 100,
  int blockHeight = 10,
  String? memo,
  List<TransactionAddress> outputs = const [],
}) => TransactionRecord(hash, at, blockHeight, type, memo, amount, fee, [], outputs, vSize, at);

Future<List<RouteSettings>> _pump(
  WidgetTester tester, {
  required List<WalletItemBase> wallets,
  required Map<int, List<TransactionRecord>> records,
  HomeWidgetPeriod period = HomeWidgetPeriod.week,
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(390 * 2, 3000 * 2);
  addTearDown(tester.view.reset);
  final pushed = <RouteSettings>[];
  final data = HomeWidgetsViewModel(
    walletProvider: _Wallets(wallets, records),
    preferenceProvider: _Preferences(),
    priceProvider: _Prices(),
    targetSatsOf: (_) => null,
    now: () => _now,
    usesFakeBalance: false,
  );
  final viewModel = HodlInsightsViewModel(data, activityPeriod: period);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildCoconutThemeData(),
      onGenerateRoute: (settings) {
        pushed.add(settings);
        return MaterialPageRoute<void>(settings: settings, builder: (_) => const Scaffold(body: Text('pushed')));
      },
      home: TransactionActivityScreen(viewModel: viewModel),
    ),
  );
  await tester.pump();
  // HomeWidgetsViewModel이 시세를 기다리는 10초 타이머를 끝낸다.
  await tester.pump(const Duration(seconds: 11));
  return pushed;
}

String _text(WidgetTester tester, Key key) => tester.widget<Text>(find.byKey(key)).data!;

void main() {
  final walletA = WalletMock.createSingleSigWalletItem(id: 31, name: '장기 보관');
  final walletB = WalletMock.createSingleSigWalletItem(id: 32, name: '생활비');

  Map<int, List<TransactionRecord>> sample() => {
    31: [
      _tx('aa11', TransactionType.received, at: DateTime(2026, 12, 3, 18, 42), amount: 200000, memo: '정기 매수'),
      _tx('bb22', TransactionType.sent, at: DateTime(2026, 12, 3, 10, 5), amount: -300000, fee: 1000, memo: '월세'),
      _tx('cc33', TransactionType.sent, at: DateTime(2026, 12, 4, 9, 18), amount: -100000, blockHeight: 0),
      // 실제 규칙대로 self의 amount는 -fee, 정리한 금액은 출력(전부 내 지갑) 합이다.
      _tx(
        'dd44',
        TransactionType.self,
        at: DateTime(2026, 12, 1, 14, 20),
        amount: -240,
        fee: 240,
        outputs: [TransactionAddress('x1', 3000000)],
      ),
      _tx('ee55', TransactionType.sent, at: DateTime(2026, 11, 30, 9), amount: -50000, fee: 0),
      // 내 지갑 간 이동: 31에서 보내고 32에서 받는다.
      _tx('ff66', TransactionType.sent, at: DateTime(2026, 12, 2, 8), amount: -70000, fee: 500),
    ],
    32: [_tx('ff66', TransactionType.received, at: DateTime(2026, 12, 2, 8), amount: 70000)],
  };

  testWidgets('shows summary, fee totals and a date-grouped list with pending and unknown-fee marks', (tester) async {
    await _pump(tester, wallets: [walletA, walletB], records: sample());

    expect(find.text(t.transaction_activity_screen.pending_summary_note), findsOneWidget);
    expect(find.text(t.transaction_activity_screen.internal_summary_note), findsOneWidget);
    expect(find.text(t.transaction_activity_screen.weighted_rate_note), findsOneWidget);
    expect(_text(tester, const Key('transaction-activity-detail-received')), '1회 · 0.002 BTC');
    // 확인된 보내기만 센다: bb22, ee55. 대기 중 cc33과 내 지갑 간 이동 ff66은 뺀다.
    expect(_text(tester, const Key('transaction-activity-detail-sent')).startsWith('2회'), isTrue);
    expect(_text(tester, const Key('transaction-activity-detail-internal')).startsWith('1회'), isTrue);
    // 정리 금액은 수수료(240 sat)가 아니라 정리한 금액이다.
    expect(_text(tester, const Key('transaction-activity-detail-organized')), '1회 · 0.03 BTC');
    // 수수료: bb22 1000 + dd44 240 + ff66 500, ee55는 확인 불가
    expect(_text(tester, const Key('transaction-activity-detail-fee')), '1,740 sat');
    expect(find.byKey(const Key('transaction-activity-detail-fee-unknown')), findsOneWidget);
    final pending = find.byKey(const Key('transaction-activity-row-31-cc33'));
    expect(find.text('대기 중'), findsNWidgets(2)); // 그룹 제목과 거래 상태
    expect(find.descendant(of: pending, matching: find.textContaining('12월 4일 · 09:18')), findsOneWidget);
    // 받은 쪽 사본은 목록에서 사라진다.
    expect(find.byKey(const Key('transaction-activity-row-32-ff66')), findsNothing);
    expect(find.byKey(const Key('transaction-activity-row-31-ff66')), findsOneWidget);
    expect(find.text('12월 3일'), findsOneWidget);
    expect(find.text('12월 4일'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pending receipt alone shows only the pending summary note', (tester) async {
    await _pump(
      tester,
      wallets: [walletA],
      records: {
        31: [_tx('pending', TransactionType.received, at: DateTime(2026, 12, 3), amount: 200000, blockHeight: 0)],
      },
    );
    expect(find.text(t.transaction_activity_screen.pending_summary_note), findsOneWidget);
    expect(find.text(t.transaction_activity_screen.internal_summary_note), findsNothing);
    expect(find.text(t.transaction_activity_screen.weighted_rate_note), findsNothing);
    expect(_text(tester, const Key('transaction-activity-detail-received')), '0회');
  });

  testWidgets('summary lines with no transactions show only the count', (tester) async {
    await _pump(
      tester,
      wallets: [walletA],
      records: {
        31: [_tx('aa11', TransactionType.received, at: DateTime(2026, 12, 3, 18), amount: 200000)],
      },
    );

    expect(find.text(t.transaction_activity_screen.pending_summary_note), findsNothing);
    expect(find.text(t.transaction_activity_screen.internal_summary_note), findsNothing);
    expect(find.text(t.transaction_activity_screen.weighted_rate_note), findsNothing);
    expect(_text(tester, const Key('transaction-activity-detail-received')), '1회 · 0.002 BTC');
    for (final key in ['sent', 'organized']) {
      final text = _text(tester, Key('transaction-activity-detail-$key'));
      expect(text, '0회');
      expect(text.contains('·'), isFalse);
      expect(text.contains('-'), isFalse);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('the list header and row time use the local calendar for a UTC timestamp', (tester) async {
    final utc = DateTime.utc(2026, 11, 30, 16, 30);
    final local = utc.toLocal();
    await _pump(
      tester,
      wallets: [walletA],
      records: {
        31: [_tx('u1', TransactionType.received, at: utc)],
      },
    );

    expect(find.text('${local.month}월 ${local.day}일'), findsOneWidget);
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    expect(find.text('$hh:$mm'), findsOneWidget);
    // 한국 시간대(UTC+9)면 12월 1일 01:30이다.
    if (local.timeZoneOffset == const Duration(hours: 9)) {
      expect(find.text('12월 1일'), findsOneWidget);
      expect(find.text('01:30'), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a self transaction without output info shows unavailable instead of a confirmed 0', (tester) async {
    await _pump(
      tester,
      wallets: [walletA],
      records: {
        31: [_tx('old1', TransactionType.self, at: DateTime(2026, 12, 3, 9), amount: -240, fee: 240)],
      },
    );

    // 요약: 횟수는 세고 금액은 확인 불가. 0 BTC를 확정으로 보여 주지 않는다.
    expect(_text(tester, const Key('transaction-activity-detail-organized')), '1회 · 확인 불가');
    expect(find.byKey(const Key('transaction-activity-detail-organized-unknown')), findsOneWidget);
    expect(find.textContaining('0 BTC'), findsNothing);
    // 행도 확인 불가
    expect(
      find.descendant(of: find.byKey(const Key('transaction-activity-row-31-old1')), matching: find.text('확인 불가')),
      findsOneWidget,
    );
    // 수수료는 그대로 센다.
    expect(_text(tester, const Key('transaction-activity-detail-fee')), '240 sat');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a normal self transaction keeps its organized amount and has no unavailable note', (tester) async {
    await _pump(
      tester,
      wallets: [walletA],
      records: {
        31: [
          _tx(
            'ok1',
            TransactionType.self,
            at: DateTime(2026, 12, 3, 9),
            amount: -240,
            fee: 240,
            outputs: [TransactionAddress('x1', 3000000)],
          ),
        ],
      },
    );
    expect(_text(tester, const Key('transaction-activity-detail-organized')), '1회 · 0.03 BTC');
    expect(find.byKey(const Key('transaction-activity-detail-organized-unknown')), findsNothing);
  });

  testWidgets('every text is at least 12pt', (tester) async {
    await _pump(tester, wallets: [walletA, walletB], records: sample());

    for (final element in find.byType(Text).evaluate()) {
      final text = element.widget as Text;
      final size = (text.style ?? DefaultTextStyle.of(element).style).fontSize;
      expect(size, greaterThanOrEqualTo(12), reason: 'Text "${text.data}" is smaller than 12pt');
    }
  });

  testWidgets('rows use the existing transaction SVG icons for every kind, pending and internal moves', (tester) async {
    await _pump(
      tester,
      wallets: [walletA, walletB],
      records: {
        31: [
          _tx('r1', TransactionType.received, at: DateTime(2026, 12, 3, 9)),
          _tx('s1', TransactionType.sent, at: DateTime(2026, 12, 3, 8)),
          _tx('o1', TransactionType.self, at: DateTime(2026, 12, 3, 7)),
          _tx('r2', TransactionType.received, at: DateTime(2026, 12, 4, 9), blockHeight: 0),
          _tx('s2', TransactionType.sent, at: DateTime(2026, 12, 4, 8), blockHeight: 0),
          _tx('o2', TransactionType.self, at: DateTime(2026, 12, 4, 7), blockHeight: 0),
          // 내 지갑 간 이동은 정리 아이콘을 쓴다.
          _tx('m1', TransactionType.sent, at: DateTime(2026, 12, 2, 8)),
        ],
        32: [_tx('m1', TransactionType.received, at: DateTime(2026, 12, 2, 8))],
      },
    );

    String assetOf(String hash) {
      final row = find.byKey(Key('transaction-activity-row-31-$hash'));
      final svg = tester.widget<SvgPicture>(
        find.descendant(of: row, matching: find.byWidgetPredicate((w) => w is SvgPicture)),
      );
      expect(tester.getSize(find.descendant(of: row, matching: find.byType(SvgPicture))), const Size(36, 36));
      return (svg.bytesLoader as SvgAssetLoader).assetName;
    }

    expect(assetOf('r1'), FeatureTransactionIconPath.txReceived);
    expect(assetOf('s1'), FeatureTransactionIconPath.txSent);
    expect(assetOf('o1'), FeatureTransactionIconPath.txSelf);
    expect(assetOf('r2'), FeatureTransactionIconPath.txReceiving);
    expect(assetOf('s2'), FeatureTransactionIconPath.txSending);
    expect(assetOf('o2'), FeatureTransactionIconPath.txSelfSending);
    expect(assetOf('m1'), FeatureTransactionIconPath.txSelf);
    // 한 목록에서 Material 아이콘과 섞이지 않는다.
    expect(find.byType(Icon), findsNothing);
    // 정리(내 지갑 간 이동 포함)만 그라데이션 마스크를 쓴다.
    expect(find.byType(TransactionStatusGradientMask), findsNWidgets(7));
    expect(
      tester
          .widgetList<TransactionStatusGradientMask>(find.byType(TransactionStatusGradientMask))
          .where((w) => w.enabled)
          .length,
      3,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a row opens the existing transaction detail', (tester) async {
    final pushed = await _pump(tester, wallets: [walletA, walletB], records: sample());

    await tester.tap(find.byKey(const Key('transaction-activity-row-31-bb22')));
    await tester.pump();

    final route = pushed.last;
    expect(route.name, AppRouteNames.transactionDetail);
    final args = route.arguments as TransactionDetailRouteArgs;
    expect(args.id, 31);
    expect(args.txHash, 'bb22');
  });

  testWidgets('filters the list by type and names the filter when nothing matches', (tester) async {
    await _pump(
      tester,
      wallets: [walletA],
      records: {
        31: [_tx('aa11', TransactionType.received, at: DateTime(2026, 12, 3, 18))],
      },
    );

    await tester.tap(find.byKey(const Key('transaction-activity-filter-sent')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('transaction-activity-row-31-aa11')), findsNothing);
    expect(_text(tester, const Key('transaction-activity-detail-empty-filter')), '보내기 거래가 없어요');

    await tester.tap(find.byKey(const Key('transaction-activity-filter-received')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('transaction-activity-row-31-aa11')), findsOneWidget);
  });

  testWidgets('omits the wallet name on rows for a single wallet', (tester) async {
    await _pump(
      tester,
      wallets: [walletA],
      records: {
        31: [_tx('aa11', TransactionType.received, at: DateTime(2026, 12, 3, 18))],
      },
    );
    expect(
      find.descendant(of: find.byKey(const Key('transaction-activity-row-31-aa11')), matching: find.text('장기 보관31')),
      findsNothing,
    );
  });

  testWidgets('shows the wallet name on rows when several wallets are in scope', (tester) async {
    await _pump(
      tester,
      wallets: [walletA, walletB],
      records: {
        31: [_tx('aa11', TransactionType.received, at: DateTime(2026, 12, 3, 18))],
      },
    );
    expect(
      find.descendant(of: find.byKey(const Key('transaction-activity-row-31-aa11')), matching: find.text('장기 보관31')),
      findsOneWidget,
    );
  });

  testWidgets('empty period shows the last transaction date and widening moves to the next period', (tester) async {
    await _pump(
      tester,
      wallets: [walletA],
      records: {
        31: [_tx('old1', TransactionType.received, at: DateTime(2026, 9, 28, 10))],
      },
    );

    expect(find.text('마지막 거래: 9월 28일'), findsOneWidget);
    expect(find.byKey(const Key('transaction-activity-detail-summary')), findsNothing);

    // 1주 → 1개월(여전히 비어 있음) → 3개월
    await tester.tap(find.byKey(const Key('transaction-activity-widen-period')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('마지막 거래: 9월 28일'), findsOneWidget);
    await tester.tap(find.byKey(const Key('transaction-activity-widen-period')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('transaction-activity-row-31-old1')), findsOneWidget);
  });

  testWidgets('전체 기간 14개월의 마지막 눈금은 마지막 묶음의 종료 월이다', (tester) async {
    await _pump(
      tester,
      wallets: [walletA],
      period: HomeWidgetPeriod.all,
      records: {
        31: [
          _tx('first', TransactionType.received, at: DateTime(2025, 11, 15)),
          _tx('last', TransactionType.received, at: _now),
        ],
      },
    );
    expect(find.text('25.11'), findsOneWidget);
    expect(find.text('26.05'), findsOneWidget);
    expect(find.text('26.12'), findsOneWidget);
    expect(_text(tester, const Key('transaction-activity-detail-scope')), endsWith('25.11 ~ 26.12'));
    expect(find.byKey(const Key('transaction-activity-detail-bar-6')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the all period hides the widen button when it is empty', (tester) async {
    await _pump(
      tester,
      wallets: [walletA],
      period: HomeWidgetPeriod.all,
      records: {
        31: [_tx('old1', TransactionType.received, at: DateTime(2026, 9, 28, 10))],
      },
    );
    // 전체 기간이면 첫 거래부터 보므로 비어 있지 않다.
    expect(find.byKey(const Key('transaction-activity-widen-period')), findsNothing);
    expect(find.byKey(const Key('transaction-activity-row-31-old1')), findsOneWidget);
  });

  testWidgets('a wallet with no transactions shows the single empty message without a last-date line', (tester) async {
    await _pump(tester, wallets: [walletA], records: const {});
    expect(find.text('아직 거래가 없어요'), findsOneWidget);
    expect(find.textContaining('마지막 거래'), findsNothing);
    expect(find.byKey(const Key('transaction-activity-widen-period')), findsNothing);
  });

  testWidgets('tapping a bar highlights it without breaking the list', (tester) async {
    await _pump(tester, wallets: [walletA, walletB], records: sample());

    await tester.tap(find.byKey(const Key('transaction-activity-detail-bar-5')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('transaction-activity-row-31-aa11')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
