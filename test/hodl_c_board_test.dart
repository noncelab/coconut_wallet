import 'package:coconut_wallet/design_system/theme/coconut_theme_extension.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/screens/home/hodl_board.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final cNow = DateTime(2026, 12, 29, 12);

TransactionRecord cTx(String hash, int amount, int fee, {int height = 10, int daysAgo = 0, DateTime? date}) =>
    TransactionRecord(
      hash,
      date ?? DateTime(cNow.year, cNow.month, cNow.day - daysAgo),
      height,
      amount > 0 ? TransactionType.received : TransactionType.sent,
      null,
      amount,
      fee,
      [],
      [],
      120,
      cNow,
    );

class CBoardWallet extends WalletItemBase {
  CBoardWallet(int id, String name)
    : super(
        id: id,
        name: name,
        colorIndex: id,
        iconIndex: id,
        descriptor: 'wallet$id',
        walletType: WalletType.singleSignature,
        walletImportSource: WalletImportSource.coconutVault,
      );
}

/// Three wallets total 0.42 BTC. Only 0.022 BTC of that arrived, net of fees, in the last 30 days.
class CBoardData extends ChangeNotifier implements HomeWidgetsViewModel {
  @override
  bool get isWalletDataLoading => false;
  @override
  bool get isFakeBalance => false;
  @override
  bool get usesFakeBalance => false;
  @override
  void refresh() => notifyListeners();
  @override
  DateTime get now => cNow;
  @override
  final List<WalletItemBase> wallets = [CBoardWallet(1, '저축'), CBoardWallet(2, '생활비'), CBoardWallet(3, '비상금')];

  final balances = {1: 25000000, 2: 12000000, 3: 5000000};
  final records = {
    1: [
      cTx('pending', 1111111, 0, height: 0),
      cTx('today', 650000, 0),
      cTx('month', 2000000, 0, daysAgo: 29),
      cTx('old1', 22350000, 0, daysAgo: 365),
    ],
    2: [cTx('spent', -450000, 500, daysAgo: 6), cTx('old2', 12450000, 0, daysAgo: 370)],
    3: [cTx('year', 3000000, 0, daysAgo: 30), cTx('old3', 2000000, 0, daysAgo: 380)],
  };
  late final outputs = {
    for (final id in balances.keys)
      id: [
        UtxoState(
          transactionHash: id.toString().padLeft(64, '0'),
          index: 0,
          amount: balances[id]!,
          derivationPath: "m/84'/0'/0'/0/$id",
          blockHeight: 10,
          to: 'address$id',
          timestamp: DateTime(2026, 12, 29 - id),
          status: id == 3 ? UtxoStatus.locked : UtxoStatus.unspent,
        ),
        if (id == 1)
          UtxoState(
            transactionHash: '4'.padLeft(64, '0'),
            index: 0,
            amount: 1111111,
            derivationPath: "m/84'/0'/0'/0/4",
            blockHeight: 0,
            to: 'pendingAddress',
            timestamp: cNow,
            status: UtxoStatus.incoming,
          ),
      ],
  };
  final targets = <int, int>{};
  int? rate = 90000000;
  int? availableDays;

  @override
  int balanceOf(int walletId) => balances[walletId]!;
  @override
  int confirmedBalanceOf(int id) => balanceOf(id);
  @override
  int totalBalance([List<int>? walletIds]) =>
      (walletIds ?? balances.keys).fold<int>(0, (total, id) => total + balanceOf(id));
  @override
  List<TransactionRecord> transactionRecordsOf(int id) => records[id]!;
  @override
  List<UtxoState> utxosOf(int id) => outputs[id]!;
  @override
  Map<String, List<String>> utxoTagNamesOf(int id) => {};
  @override
  List<HomeGoalShare> savingsGoalShares({List<int>? walletIds}) => [
    for (final w in wallets)
      if (walletIds == null || walletIds.contains(w.id))
        HomeGoalShare(walletId: w.id, name: w.name, balance: balanceOf(w.id), target: targets[w.id]),
  ];
  @override
  HomeSavingsGoal? savingsGoal({List<int>? walletIds}) =>
      HomeSavingsGoal.aggregate(savingsGoalShares(walletIds: walletIds));
  @override
  List<int>? dailyPrices(FiatCode code, {int days = 7}) {
    final quote = priceOf(code);
    return quote == null ? null : List.filled(days.clamp(0, availableDays ?? days), quote);
  }

  @override
  int? priceOf(FiatCode code) => code == FiatCode.USD ? 70000 : rate;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class CBoardVm extends HodlInsightsViewModel {
  CBoardVm({CBoardData? data, super.walletIds}) : super(data ?? CBoardData());
  @override
  CBoardData get data => super.data as CBoardData;
}

Finder cKey(String suffix) => find.byKey(ValueKey('hodl-c-$suffix'));

Future<CBoardVm> openCBoard(
  WidgetTester tester, {
  CBoardVm? vm,
  Brightness brightness = Brightness.light,
  Size size = const Size(390, 844),
  AppLocale locale = AppLocale.ko,
  bool reduced = true,
  Map<String, Object> prefs = const {},
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final before = LocaleSettings.currentLocale;
  LocaleSettings.setLocaleSync(locale);
  addTearDown(() => LocaleSettings.setLocaleSync(before));
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final model = vm ?? CBoardVm();
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        brightness: brightness,
        extensions: [brightness == Brightness.dark ? CoconutThemeExtension.dark() : CoconutThemeExtension.light()],
      ),
      builder:
          (context, child) =>
              MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: reduced), child: child!),
      home: const SizedBox(),
      initialRoute: '/board',
      routes: {
        '/board':
            (_) => ChangeNotifierProvider<HodlInsightsViewModel>(
              create: (_) => model,
              child: HodlBoard.c(settings: () {}, classic: () {}),
            ),
      },
    ),
  );
  if (reduced) {
    await tester.pumpAndSettle();
  } else {
    // The character has a repeating idle animation.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
  }
  return model;
}

Future<void> tapC(WidgetTester tester, Finder finder) async {
  if (finder.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _inside(String key, String value) => find.descendant(of: cKey(key), matching: find.text(value));
Finder _chart() => find.descendant(of: cKey('balance-chart'), matching: find.byType(CustomPaint));

void main() {
  for (final mode in Brightness.values) {
    testWidgets('C opens directly on a $mode board with a matching amount and chart', (tester) async {
      await openCBoard(tester, brightness: mode);
      final dark = mode == Brightness.dark;
      expect(find.text(t.hodl_c.title), findsOneWidget);
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
        dark ? const Color(0xff0b0b0e) : const Color(0xfff1f3f6),
      );
      final amount = _inside('balance', '0.42 BTC');
      expect(tester.widget<Text>(amount).style?.color, dark ? Colors.white : const Color(0xff17181c));
      expect(_inside('balance', '0.022 BTC 늘었어요 · 30일'), findsOneWidget);
      expect(_inside('balance-in', '0.0265'), findsOneWidget);
      expect(_inside('balance-out', '0.0045'), findsOneWidget);
      expect(_inside('balance-pockets', '3개'), findsOneWidget);
      expect(tester.getSize(_chart()).height, 110);
      expect(tester.getSize(cKey('balance-period')).height, greaterThanOrEqualTo(44));
      expect(tester.takeException(), isNull);
      await tapC(tester, find.byKey(const Key('hodl-back')));
      expect(find.byType(HodlBoard), findsNothing);
    });
  }

  testWidgets('all four periods include today, ignore pending and count sent fees just once', (tester) async {
    await openCBoard(tester);
    for (final (period, note, received) in [
      ('1주', '0.002 BTC 늘었어요 · 1주', '0.0065'),
      ('1년', '0.052 BTC 늘었어요 · 1년', '0.0565'),
      ('전체', '0.42 BTC 늘었어요 · 전체 기간', '0.4245'),
      ('1개월', '0.022 BTC 늘었어요 · 30일', '0.0265'),
    ]) {
      await tapC(tester, _inside('balance-period', period));
      expect(_inside('balance', note), findsOneWidget);
      expect(_inside('balance-in', received), findsOneWidget);
      expect(_inside('balance-out', '0.0045'), findsOneWidget);
      expect(_inside('balance', '0.42 BTC'), findsOneWidget);
      expect(find.text('0.022 BTC 늘었어요'), findsWidgets, reason: 'The headline stays on the 30-day window');
    }
  });

  testWidgets('toggling wallet chips updates the selected set, balance, delta and confirmed pocket count', (
    tester,
  ) async {
    final vm = await openCBoard(tester);
    Future<void> choose(String chip, List<int>? ids, String total, String delta, int count) async {
      await tapC(tester, cKey('wallet-$chip'));
      expect(vm.walletIds, ids);
      expect(_inside('balance', '$total BTC'), findsOneWidget);
      expect(_inside('balance', '$delta · 30일'), findsOneWidget);
      expect(_inside('balance-pockets', '$count개'), findsOneWidget);
    }

    await choose('1', [1], '0.25', '0.0265 BTC 늘었어요', 1);
    await choose('2', [1, 2], '0.37', '0.022 BTC 늘었어요', 2);
    await choose('1', [2], '0.12', '0.0045 BTC 줄었어요', 1);
    await choose('all', null, '0.42', '0.022 BTC 늘었어요', 3);
    await choose('3', [3], '0.05', '변동이 없어요', 1);
    await choose('3', null, '0.42', '0.022 BTC 늘었어요', 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets('KRW conversion is free and only the historical chart requires Plus preview', (tester) async {
    final vm = await openCBoard(tester);
    await tapC(tester, _inside('balance-unit', t.hodl_c.bal_value));
    expect(_inside('balance', '약 3,780만 원'), findsOneWidget);
    expect(_inside('balance-plus', t.hodl_c.bal_question), findsOneWidget);
    await tapC(tester, cKey('balance-plus'));
    expect(find.text(t.hodl_board.plus.no_charge), findsOneWidget);
    await tapC(tester, find.text(t.hodl_board.panels.preview_plus));
    expect(cKey('balance-plus'), findsNothing);
    expect(_chart(), findsOneWidget);
    vm.data.availableDays = 3;
    vm.data.refresh();
    await tester.pumpAndSettle();
    expect(_inside('balance', '약 3,780만 원'), findsOneWidget);
    expect(_inside('balance-chart', t.hodl_board.metrics.incomplete_prices), findsOneWidget);
    vm.data.rate = null;
    vm.data.refresh();
    await tester.pumpAndSettle();
    expect(_inside('balance', t.hodl_board.metrics.price_error), findsOneWidget);
    expect(_inside('balance', '약 3,780만 원'), findsNothing);
    await tapC(tester, _inside('balance-unit', t.hodl_c.bal_amount));
    expect(_inside('balance', '0.42 BTC'), findsOneWidget);
    expect(_chart(), findsOneWidget);
  });

  testWidgets('hiding amounts removes the chart, the header amounts and detail values until revealed', (tester) async {
    await openCBoard(tester);
    await tapC(tester, cKey('visibility'));
    expect(find.textContaining('0.42'), findsNothing);
    expect(find.textContaining('0.022'), findsNothing);
    expect(_inside('balance-in', '0.0265'), findsNothing);
    expect(_inside('balance-out', '0.0045'), findsNothing);
    expect(_inside('balance-pockets', '3개'), findsNothing);
    expect(_chart(), findsNothing);
    await tapC(tester, _inside('balance-unit', t.hodl_c.bal_value));
    expect(find.textContaining('3,780'), findsNothing);
    await tapC(tester, cKey('visibility'));
    expect(_inside('balance', '약 3,780만 원'), findsOneWidget);
    expect(_inside('balance-pockets', '3개'), findsOneWidget);
  });

  testWidgets('tapping the alert on the coconut scrolls to health while wallet chips stay fixed', (tester) async {
    await openCBoard(tester, size: const Size(360, 640));
    final badge = _inside('coconut', '!');
    expect(badge, findsOneWidget);
    final chip = tester.getRect(cKey('wallet-all'));
    final health = cKey('health');
    expect(tester.getTopLeft(health).dy, greaterThan(600));
    await tapC(tester, badge);
    expect(tester.getRect(cKey('wallet-all')), chip);
    expect(tester.getTopLeft(health).dy, inInclusiveRange(chip.bottom, chip.bottom + 60));
    expect(_inside('health', t.hodl_c.check_title), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
