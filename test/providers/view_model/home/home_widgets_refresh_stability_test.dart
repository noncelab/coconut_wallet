import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/home/home_item.dart';
import 'package:coconut_wallet/model/home/home_item_ids.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/services/historical_bitcoin_price_service.dart';
import 'package:coconut_wallet/services/home/builtin_home_widgets.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/activity_widget_views.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../mock/wallet_mock.dart';

/// 당겨서 새로고침하면 노드 알림이 여러 번 오고 홈 위젯 데이터를 매번 다시 계산한다.
/// 보여 줄 거래가 그대로면 최근 거래 목록은 가짜 잔액을 켜든 끄든 사라졌다 나타나지 않아야 한다.
void main() {
  for (final fake in [false, true]) {
    testWidgets('the recent transactions list stays still through refresh notifications (fake balance: $fake)', (
      tester,
    ) async {
      var clock = DateTime(2026, 12, 21, 20);
      final nodeUpdates = ValueNotifier(0);
      final viewModel = HomeWidgetsViewModel(
        walletProvider: _Wallets(clock),
        preferenceProvider: _Preferences(isFakeBalanceActive: fake),
        priceProvider: _Prices(),
        targetSatsOf: (_) => null,
        historicalPriceService: _History(),
        now: () => clock,
        walletUpdates: nodeUpdates,
      );
      await _pumpRecentTransactions(tester, viewModel);
      expect(find.byKey(const ValueKey('recent-transactions-row-2')), findsOneWidget);
      final shownBefore = _shownKeys(tester);
      expect(shownBefore, hasLength(1));

      for (var i = 0; i < 6; i++) {
        clock = clock.add(const Duration(milliseconds: 400));
        nodeUpdates.value++;
        for (var frame = 0; frame < 25; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          // 목록이 바뀌었다고 보면 이전 목록이 사라지는 동안 두 벌이 겹친다
          expect(_shownKeys(tester), shownBefore, reason: 'notification ${i + 1}, frame ${frame + 1}');
        }
      }
      await tester.pumpWidget(const SizedBox());
      viewModel.dispose();
    });
  }

  test('fake recent transactions stay the same within a day and move one day forward the next day', () {
    var clock = DateTime(2026, 12, 21, 20);
    final nodeUpdates = ValueNotifier(0);
    final viewModel = HomeWidgetsViewModel(
      walletProvider: _Wallets(clock),
      preferenceProvider: _Preferences(isFakeBalanceActive: true),
      priceProvider: _Prices(),
      targetSatsOf: (_) => null,
      historicalPriceService: _History(),
      now: () => clock,
      walletUpdates: nodeUpdates,
    );
    addTearDown(viewModel.dispose);
    String rows(List<HomeRecentTransaction> transactions) =>
        [for (final tx in transactions) '${tx.walletId}/${tx.amount}/${tx.time.toIso8601String()}'].join(',');

    final first = viewModel.recentTransactions();
    expect(first, hasLength(3));
    // 오늘 0시 기준이라 가짜 거래는 모두 어제 이전이다
    expect(first.every((tx) => tx.time.isBefore(DateTime(2026, 12, 21))), isTrue);
    for (final later in [const Duration(seconds: 1), const Duration(minutes: 7), const Duration(hours: 3)]) {
      clock = DateTime(2026, 12, 21, 20).add(later);
      nodeUpdates.value++;
      final again = viewModel.recentTransactions();
      expect(identical(again, first), isFalse, reason: 'the notification must make it recompute');
      expect(rows(again), rows(first), reason: 'recomputed $later later');
    }

    // 다음 날에는 하루 뒤로 옮겨 최근 거래로 남는다
    clock = DateTime(2026, 12, 22, 9);
    final nextDay = viewModel.recentTransactions();
    final dayShift = DateTime(2026, 12, 22).difference(DateTime(2026, 12, 21));
    expect([for (final tx in nextDay) tx.time], [for (final tx in first) tx.time.add(dayShift)]);
  });
}

Future<void> _pumpRecentTransactions(WidgetTester tester, HomeWidgetsViewModel viewModel) async {
  final definition = builtinHomeWidgets().firstWhere((definition) => definition.id == HomeItemIds.recentTransactions);
  const item = HomeItem(
    id: 'recent',
    definitionId: HomeItemIds.recentTransactions,
    kind: HomeItemKind.widget,
    order: 0,
    span: HomeSpan.wide,
  );
  await tester.pumpWidget(
    ChangeNotifierProvider<HomeWidgetsViewModel>.value(
      value: viewModel,
      child: MaterialApp(
        theme: buildCoconutThemeData(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              height: RecentTransactionsView.heightFor(RecentTransactionsView.defaultRows),
              child: Builder(builder: (context) => definition.build(context, item)),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 최근 거래 위젯이 지금 그리고 있는 목록들. 전환 중이 아니면 하나다.
List<String> _shownKeys(WidgetTester tester) => [
  for (final widget in tester.widgetList<KeyedSubtree>(find.byType(KeyedSubtree)))
    if (widget.key case ValueKey<String>(:final value) when value.startsWith('recent-transactions-shown-')) value,
];

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  final List<WalletItemBase> _wallets = [
    for (var id = 1; id <= 7; id++) WalletMock.createSingleSigWalletItem(id: id, name: 'Wallet '),
  ];
  final List<TransactionRecord> _transactions;

  _Wallets(DateTime now)
    : _transactions = [
        for (final (index, hash) in ['a', 'b', 'c'].indexed)
          TransactionRecord(
            hash,
            now.subtract(Duration(days: index + 1)),
            100,
            index.isEven ? TransactionType.received : TransactionType.sent,
            null,
            index.isEven ? 5000000 : -1000000,
            0,
            const [],
            const [],
            0,
            now,
          ),
      ];

  @override
  WalletLoadState get walletLoadState => WalletLoadState.loadCompleted;

  @override
  late final ValueNotifier<WalletLoadState> walletLoadStateNotifier = ValueNotifier(WalletLoadState.loadCompleted);

  @override
  late final ValueNotifier<List<WalletItemBase>> walletItemListNotifier = ValueNotifier(_wallets);

  @override
  List<WalletItemBase> get walletItemList => _wallets;

  @override
  Balance getWalletBalance(int walletId) => Balance(walletId * 10000000, 0);

  @override
  List<TransactionRecord> getTransactionRecordList(int walletId) => walletId == 2 ? _transactions : const [];
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  final bool isFakeBalanceActive;

  _Preferences({required this.isFakeBalanceActive});

  @override
  BitcoinUnit get currentUnit => BitcoinUnit.sats;

  @override
  FiatCode get selectedFiat => FiatCode.KRW;

  @override
  List<int> get walletOrder => const [];

  @override
  double getFakeBalance(int walletId) => 300000000000;
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  int? getBitcoinPriceForFiat(FiatCode fiatCode) => 100000000;
}

class _History extends Fake implements HistoricalBitcoinPriceService {}
