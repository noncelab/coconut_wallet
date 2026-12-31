import 'dart:convert';
import 'package:coconut_wallet/design_system/theme/coconut_theme_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/services/home/hodl_export.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/providers/view_model/home/hodl_insights_view_model.dart';
import 'package:coconut_wallet/providers/view_model/home/home_widgets_view_model.dart';
import 'package:coconut_wallet/screens/home/hodl_board.dart';
import 'package:coconut_wallet/screens/home/hodl_motion.dart';
import 'package:coconut_wallet/screens/home/hodl_press.dart';
import 'package:coconut_wallet/services/home/activity_detail_math.dart';
import 'package:coconut_wallet/services/home/hodl_ledger.dart';
import 'package:coconut_wallet/widgets/features/wallet/icon/wallet_icon_small.dart';

final now = DateTime(2026, 12, 29);
TransactionRecord tx(String hash, int amount, int fee, {int height = 10, DateTime? date}) => TransactionRecord(
  hash,
  date ?? now,
  height,
  amount > 0 ? TransactionType.received : TransactionType.sent,
  null,
  amount,
  fee,
  [],
  [],
  120,
  now,
);

class _Wallet extends Fake implements WalletItemBase {
  @override
  WalletType get walletType => WalletType.singleSignature;
  @override
  final int id;
  _Wallet([this.id = 1]);
  @override
  WalletImportSource get walletImportSource => WalletImportSource.coconutVault;
  @override
  int get colorIndex => id == 1 ? 4 : 6;
  @override
  int get iconIndex => id == 1 ? 2 : 9;
  @override
  String get name => '저축';
  @override
  String get descriptor => 'test$id';
  @override
  bool get hasLocalKey => false;
  @override
  Null get hotWalletMetadata => null;
}

class _Data extends Fake implements HomeWidgetsViewModel {
  @override
  List<Never> utxosOf(int id) => [];
  @override
  Map<String, List<String>> utxoTagNamesOf(int id) => {};
  @override
  DateTime get now => DateTime(2026, 12, 29);
  @override
  List<WalletItemBase> get wallets => [_Wallet(), _Wallet(2)];
  @override
  int confirmedBalanceOf(int id) => id == 1 ? 6400000 : 0;
  @override
  List<HomeGoalShare> savingsGoalShares({List<int>? walletIds}) => [
    for (final w in wallets)
      if (walletIds == null || walletIds.contains(w.id))
        HomeGoalShare(walletId: w.id, name: w.name, balance: confirmedBalanceOf(w.id), target: null),
  ];
  @override
  List<TransactionRecord> transactionRecordsOf(int id) => id == 1 ? [tx('in', 282000, 100)] : [tx('out', -42000, 2000)];
  int? availableDays;
  @override
  List<int> dailyPrices(FiatCode code, {int days = 7}) =>
      List.filled(days.clamp(0, availableDays ?? days), priceOf(code));
  @override
  int priceOf(FiatCode code) => code == FiatCode.USD ? 70000 : 100000000;
}

class _Vm extends ChangeNotifier implements HodlInsightsViewModel {
  @override
  final _Data data = _Data();
  @override
  List<int>? walletIds;
  @override
  void setWalletIds(List<int>? ids) {
    walletIds = ids;
    notifyListeners();
  }

  @override
  HomeSavingsGoal? get goal => null;
  @override
  int get balance => 6400000;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void _expectFocusedField(WidgetTester tester, Finder formField) {
  final field = tester.widget<TextField>(find.descendant(of: formField, matching: find.byType(TextField)));
  final colors = CoconutThemeExtension.dark().colors;
  final editable = find.descendant(of: formField, matching: find.byType(EditableText));
  final input = tester.widget<EditableText>(editable);
  expect(input.focusNode.hasFocus, isTrue);
  expect(input.cursorColor, colors.primaryText);
  expect(input.selectionColor, colors.primaryText.withValues(alpha: .28));
  expect(TextSelectionTheme.of(tester.element(editable)).selectionHandleColor, colors.primaryText);
  expect(field.decoration!.focusedBorder!.borderSide.color, colors.inputBorderFocused);
  expect(field.cursorColor, colors.primaryText);
}

void _expectWalletIcon(WidgetTester tester, Finder parent, {int? walletId}) {
  final fallback = find.descendant(of: parent, matching: find.byIcon(Icons.account_balance_wallet_outlined));
  final custom = find.descendant(of: parent, matching: find.byType(WalletIconSmall));
  if (walletId == null) {
    expect(fallback, findsOneWidget);
    expect(custom, findsNothing);
    return;
  }
  expect(fallback, findsNothing);
  final icon = tester.widget<WalletIconSmall>(custom);
  final wallet = _Wallet(walletId);
  expect(icon.walletImportSource, wallet.walletImportSource);
  expect(icon.iconIndex, wallet.iconIndex);
  expect(icon.colorIndex, wallet.colorIndex);
}

Future<void> _openBoardCard(WidgetTester tester, int index) async {
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      home: ChangeNotifierProvider<HodlInsightsViewModel>(
        create: (_) => _Vm(),
        child: HodlBoard(settings: () {}, classic: () {}),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(t.hodl_board.panels.total_balance));
  await tester.pumpAndSettle();
  final card = find.byKey(ValueKey('hodl-board-card-$index'));
  await tester.scrollUntilVisible(card, 300, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
  await tester.tap(card);
  await tester.pumpAndSettle();
}

void main() {
  test('monthly reconciliation excludes pending and counts internal fees once', () {
    final rows = ActivityDetailMath.entries(
      wallets: [(id: 1, name: 'A'), (id: 2, name: 'B')],
      records: {
        1: [
          tx('in', 282000, 123),
          tx('out', -41500, 1500),
          tx('transfer', -10500, 500),
          tx('pending', 400, 0, height: 0),
          tx('jan', 100, 0, date: DateTime(2027)),
        ],
        2: [tx('transfer', 10000, 500)],
      },
      start: DateTime(2026),
      end: DateTime(2027, 2),
    );
    final l = HodlLedger(rows, DateTime(2026, 12), DateTime(2027), 6400100);
    expect(
      [l.opening, l.received, l.sent, l.fees, l.transfers, l.net, l.closing],
      [6160000, 282000, 40000, 2000, 1, 240000, 6400000],
    );
    expect(l.series(31).last, l.closing);
  });
  testWidgets("PDF summary renders a complete one-page file", (tester) async {
    final bytes = await tester.runAsync(() => hodlPdf(["호들보드", "보유 수량 6,400,000 sats"]));
    expect(String.fromCharCodes(bytes!.take(8)), "%PDF-1.4");
    expect(String.fromCharCodes(bytes.skip(bytes.length - 6)), "%%EOF\n");
  });
  testWidgets('health still flags a withdrawal outside the selected wallet', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final vm = _Vm()..walletIds = [1];
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: const SizedBox(),
        initialRoute: '/board',
        routes: {
          '/board':
              (_) => ChangeNotifierProvider<HodlInsightsViewModel>(
                create: (_) => vm,
                child: HodlBoard(settings: () {}, classic: () {}),
              ),
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('홈'), findsOneWidget);
    await tester.tap(find.text('저축').first);
    await tester.pumpAndSettle();
    expect(vm.walletIds, [1]);
    expect(find.text('+282,000 sats'), findsOneWidget);
    final labels = t.hodl_board;
    await tester.tap(find.text(labels.metrics.wallet_health));
    await tester.pumpAndSettle();
    expect(find.text(labels.health.scope), findsOneWidget);
    final review = find.byKey(const ValueKey('hodl-health-action'));
    expect(find.descendant(of: review, matching: find.text(labels.health.review)), findsOneWidget);
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(find.text(labels.history.check_question), findsOneWidget);
    expect(find.text('-42,000 sats'), findsOneWidget);
    final notMine = find.text(labels.history.not_mine);
    await tester.ensureVisible(notMine);
    await tester.pumpAndSettle();
    await tester.tap(notMine);
    await tester.pumpAndSettle();
    expect(find.text(labels.history.check_question), findsNothing);
    expect(find.text(labels.health.risk), findsOneWidget);
    expect(find.descendant(of: review, matching: find.text(labels.health.review_risk)), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsWidgets);
    await tester.tap(find.byKey(const Key('hodl-back')));
    await tester.pumpAndSettle();
    expect(vm.walletIds, [1]);
    expect(find.text(labels.metrics.flagged(count: 1)), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('wallet draft, period buttons, transaction timeline and criteria use one scope', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final vm = _Vm();
    final labels = t.hodl_board;
    await tester.pumpWidget(
      MaterialApp(
        home: const SizedBox(),
        initialRoute: '/board',
        routes: {
          '/board':
              (_) => ChangeNotifierProvider<HodlInsightsViewModel>(
                create: (_) => vm,
                child: HodlBoard(settings: () {}, classic: () {}),
              ),
        },
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Finder control(String key) => find.byKey(ValueKey('hodl-$key'));
    await tap(find.text(labels.panels.total_balance));
    _expectWalletIcon(tester, control('wallet-scope'));
    await tap(control('wallet-scope'));
    expect(find.text(labels.panels.choose_wallets), findsOneWidget);
    _expectWalletIcon(tester, control('picker-all'));
    for (final id in [1, 2]) {
      _expectWalletIcon(tester, control('picker-$id'), walletId: id);
    }
    final allChecked = find.descendant(of: control('picker-all'), matching: find.byIcon(Icons.check));
    expect(allChecked, findsOneWidget);
    expect(find.text(labels.panels.watch_single), findsNWidgets(2));
    expect(find.text(t.balance_by_wallet_screen.wallet_count(count: 2)), findsOneWidget);
    await tap(control('picker-all'));
    expect(allChecked, findsNothing);
    _expectWalletIcon(tester, control('picker-all'));
    expect(tester.widget<HodlPress>(control('picker-apply')).onTap, isNull);
    expect(find.text(labels.panels.selected(count: 0)), findsOneWidget);
    await tap(control('picker-2'));
    expect(find.text(labels.panels.selected(count: 1)), findsOneWidget);
    expect(vm.walletIds, isNull);
    await tester.tapAt(const Offset(20, 50));
    await tester.pumpAndSettle();
    await tap(control('wallet-scope'));
    expect(find.text(labels.panels.selected(count: 2)), findsOneWidget);
    await tap(control('picker-2'));
    await tap(control('picker-apply'));
    expect(vm.walletIds, [1]);
    _expectWalletIcon(tester, control('wallet-scope'), walletId: 1);
    await tap(find.text(labels.metrics.show_chart));
    expect(tester.getSize(control('period-0')).height, 32);
    expect(tester.getRect(control('period-1')).left - tester.getRect(control('period-0')).right, closeTo(4, .01));
    await tap(control('period-0'));
    await tap(find.text(labels.transactions).first);
    expect(find.text('거래 활동'), findsNothing);
    expect(find.text('12.23 – 12.29 · 잔액 변화'), findsOneWidget);
    expect(find.text('+282,000 sats'), findsWidgets);
    expect(find.text('1건'), findsOneWidget);
    await tap(control('history-criteria'));
    expect(find.text(labels.panels.criteria), findsOneWidget);
    expect(find.text('100,000,000원'), findsOneWidget);
    expect(find.text(labels.panels.confirmed), findsOneWidget);
    expect(find.text(labels.history.criteria_example(start: '12.23', end: '12.29')), findsOneWidget);
    await tap(find.text(t.confirm));
    await tap(control('wallet-scope'));
    await tap(control('picker-all'));
    await tap(control('picker-apply'));
    expect(vm.walletIds, isNull);
    _expectWalletIcon(tester, control('wallet-scope'));
    expect(find.text('2건'), findsOneWidget);
    expect(find.text('+240,000 sats'), findsWidgets);
    expect(find.text('12.29'), findsOneWidget);
    await tap(control('period-2'));
    expect(find.text('10.1 – 12.29 · 잔액 변화'), findsOneWidget);
    await tap(control('period-3'));
    expect(find.text('12.30 – 12.29 · 잔액 변화'), findsOneWidget);
    await tap(find.byKey(const ValueKey(('hodl-history-entry', 1, 'in'))));
    expect(find.text(labels.history.tx_price), findsOneWidget);
    expect(find.text('+282,000원'), findsOneWidget);
    await tap(find.text(t.confirm));
    await tap(find.text(labels.detail.i_sent_it));
    expect(find.text(labels.history.check_question), findsNothing);
    expect(find.text(labels.history.export_csv), findsOneWidget);
    await tap(control('back'));
    expect(find.text(t.feature_registry.hodl_insights), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  group('board layouts', () {
    Future<void> openBoard(WidgetTester tester, {int? layout, int? availableDays}) async {
      SharedPreferences.setMockInitialValues({if (layout != null) 'hodl.board.v1.layout': layout});
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: ChangeNotifierProvider<HodlInsightsViewModel>(
            create: (_) => _Vm()..data.availableDays = availableDays,
            child: HodlBoard(settings: () {}, classic: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.hodl_board.panels.total_balance));
      await tester.pumpAndSettle();
    }

    testWidgets('a short daily price history keeps the market preview and shows its coverage warning', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 3600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await openBoard(tester, layout: 0, availableDays: 32);
      final market = find.byKey(const ValueKey('hodl-board-card-4'));
      final incomplete = find.descendant(of: market, matching: find.text(t.hodl_board.metrics.incomplete_prices));
      final chart = find.descendant(
        of: market,
        matching: find.byWidgetPredicate((w) => w is CustomPaint && w.painter != null),
      );
      expect(incomplete, findsNothing);
      expect(chart, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hodl-period-2')));
      await tester.pumpAndSettle();
      expect(incomplete, findsOneWidget);
      expect(chart, findsOneWidget);
      expect(find.descendant(of: market, matching: find.text(t.hodl_board.cards.deposits(count: 1))), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('each saved layout orders all seven cards below shortcuts and keeps the criteria footer', (
      tester,
    ) async {
      // Keep all lazy list children mounted so their actual vertical positions can be compared.
      await tester.binding.setSurfaceSize(const Size(390, 3600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final labels = t.hodl_board;
      final month = t.home_widgets.months_short[now.month - 1];
      final headings = [
        labels.panels.storage,
        labels.metrics.target,
        labels.panels.calendar(month: month),
        labels.pocket_title,
        labels.panels.deposit_price,
        labels.panels.recent,
        labels.panels.savings_flow(month: month),
      ];
      const orders = [
        [6, 0, 4, 5, 1, 3, 2],
        [6, 2, 1, 4, 5, 0, 3],
        [3, 0, 6, 1, 5, 4, 2],
      ];
      for (final (layout, order) in orders.indexed) {
        await openBoard(tester, layout: layout == 1 ? null : layout);
        var bottom = tester.getRect(find.byKey(const ValueKey('hodl-quick-0'))).bottom;
        for (final index in order) {
          final card = find.byKey(ValueKey('hodl-board-card-$index'));
          expect(card, findsOneWidget);
          expect(
            find.descendant(of: card, matching: find.text(headings[index])),
            findsOneWidget,
            reason: 'layout $layout, card $index',
          );
          final bounds = tester.getRect(card);
          expect(bounds.top, greaterThanOrEqualTo(bottom - .01), reason: 'layout $layout, card $index');
          expect(bounds.height, greaterThan(0));
          bottom = bounds.bottom;
        }
        final report = find.ancestor(
          of: find.text(labels.panels.report_month(month: month)),
          matching: find.byType(HodlPress),
        );
        expect(report, findsOneWidget);
        expect(find.descendant(of: report, matching: find.text(labels.panels.report_intro)), findsOneWidget);
        final reportBounds = tester.getRect(report);
        expect(reportBounds.top, greaterThanOrEqualTo(bottom - .01));
        final footer = find.text(labels.cards.example);
        expect(tester.getRect(footer).top, greaterThan(reportBounds.bottom));
        expect(tester.getRect(find.text(labels.edit_board).last).top, greaterThan(reportBounds.bottom));
        if (layout == 0) {
          await tester.tap(footer);
          await tester.pumpAndSettle();
          expect(find.text(labels.panels.criteria_note), findsOneWidget);
          await tester.tap(find.text(t.confirm));
          await tester.pumpAndSettle();
        }
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('monthly report shows three summary tiles, ordered sections and no printable data while hidden', (
      tester,
    ) async {
      // Keep the entire report mounted to catch amounts left visible below the fold.
      await tester.binding.setSurfaceSize(const Size(390, 3600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final labels = t.hodl_board;
      final copy = labels.monthly;
      Finder section(String name) => find.byKey(ValueKey('hodl-report-$name'));
      Finder inside(String sectionName, String value) =>
          find.descendant(of: section(sectionName), matching: find.textContaining(value, findRichText: true));

      await openBoard(tester);
      await tester.tap(find.text(labels.panels.report_month(month: t.home_widgets.months_short[now.month - 1])));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(labels.panels.free_preview));
      await tester.pumpAndSettle();
      await tester.tap(find.text(labels.panels.free_preview));
      await tester.pumpAndSettle();

      var bottom = 0.0;
      for (final name in ['summary', 'change', 'effects', 'holdings', 'comparison', 'history', 'print', 'formula']) {
        final block = section(name);
        expect(block, findsOneWidget);
        final rect = tester.getRect(block);
        expect(rect.top, greaterThanOrEqualTo(bottom - .01), reason: name);
        expect(rect.height, greaterThan(0));
        bottom = rect.bottom;
      }
      final tiles = [
        for (final title in [labels.detail.received_count, labels.detail.received_amount, labels.detail.sent_amount])
          tester.getCenter(inside('summary', title)),
      ];
      expect(tiles[0].dx, lessThan(tiles[1].dx));
      expect(tiles[1].dx, lessThan(tiles[2].dx));
      expect(inside('summary', '1${labels.detail.times}'), findsOneWidget);
      expect(inside('summary', '282,000'), findsOneWidget);
      expect(inside('summary', '40,000'), findsOneWidget);
      expect(inside('change', copy.change), findsOneWidget);
      expect(inside('change', '+240,000 sats'), findsOneWidget);
      expect(inside('effects', labels.metrics.change_causes), findsOneWidget);
      expect(inside('holdings', labels.metrics.holdings_change), findsOneWidget);
      expect(inside('comparison', copy.comparison), findsOneWidget);
      expect(inside('history', labels.transactions), findsOneWidget);
      expect(inside('print', copy.print_pdf), findsOneWidget);
      expect(find.text(copy.formula), findsOneWidget);

      const channel = MethodChannel('onl.coconut.wallet/hodl_report');
      final messenger = tester.binding.defaultBinaryMessenger;
      int printRequests = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        printRequests++;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await tester.pumpAndSettle();
      expect(section('summary'), findsOneWidget);
      expect(inside('summary', '1${labels.detail.times}'), findsNothing);
      for (final value in ['282,000', '40,000', '42,000', '240,000', '6,160,000', '6,400,000', '2,000']) {
        expect(find.textContaining(value, findRichText: true), findsNothing);
      }
      await tester.tap(section('print'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(SnackBar), matching: find.text(copy.unhide)), findsOneWidget);
      expect(printRequests, 0);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.visibility_off_outlined));
      await tester.pumpAndSettle();
      expect(inside('change', '+240,000 sats'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('report info and footer both open the formula sheet without losing scroll position', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await openBoard(tester);
      final labels = t.hodl_board;
      final copy = labels.monthly;
      final scrollable = find.byType(Scrollable).first;
      final report = find.byKey(const ValueKey('hodl-quick-3'));
      await tester.scrollUntilVisible(report, 240, scrollable: scrollable);
      await tester.pumpAndSettle();
      await tester.tap(report);
      await tester.pumpAndSettle();
      final preview = find.text(labels.panels.free_preview);
      await tester.ensureVisible(preview);
      await tester.pumpAndSettle();
      await tester.tap(preview);
      await tester.pumpAndSettle();

      for (final name in ['info', 'formula']) {
        final trigger = find.byKey(ValueKey('hodl-report-$name'));
        await tester.scrollUntilVisible(trigger, 260, scrollable: scrollable);
        await tester.pumpAndSettle();
        final top = tester.getRect(trigger).top;
        if (name == 'formula') expect(tester.state<ScrollableState>(scrollable).position.pixels, greaterThan(0));
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        final sheet = find.byType(BottomSheet);
        for (final label in [copy.formula_title, copy.intro, copy.flow, copy.market]) {
          expect(find.descendant(of: sheet, matching: find.text(label)), findsOneWidget);
        }
        final confirm = find.descendant(of: sheet, matching: find.text(t.confirm));
        await tester.ensureVisible(confirm);
        await tester.pumpAndSettle();
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        expect(sheet, findsNothing);
        expect(tester.getRect(trigger).top, closeTo(top, .5));
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('saving a new layout from the footer returns to the top of the board', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final labels = t.hodl_board;
      await openBoard(tester);
      final scrollable = find.byType(Scrollable).first;
      double scrollOffset() => tester.state<ScrollableState>(scrollable).position.pixels;
      // The layout subtitle can wrap. Verify the position of the whole header row.
      final header =
          find.ancestor(of: find.text(labels.user_board(name: labels.coconut)), matching: find.byType(Row)).first;
      final startY = tester.getTopLeft(header).dy;
      await tester.scrollUntilVisible(find.text(labels.cards.example), 450, scrollable: scrollable);
      await tester.pumpAndSettle();
      expect(scrollOffset(), greaterThan(0));
      await tester.tap(find.text(labels.edit_board).last);
      await tester.pumpAndSettle();
      final choice = find.byKey(const ValueKey('hodl-layout-2'));
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pumpAndSettle();
      final save = find.text(labels.save);
      await tester.scrollUntilVisible(save, 340, scrollable: scrollable);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect((await SharedPreferences.getInstance()).getInt('hodl.board.v1.layout'), 2);
      expect(scrollOffset(), closeTo(0, .01));
      expect(tester.getTopLeft(header).dy, closeTo(startY, .5));
      expect(find.textContaining(labels.hold), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('goal draft cancels cleanly and a saved BTC target persists with the correct progress', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _openBoardCard(tester, 1);
    Finder goal(String name) => find.byKey(ValueKey('hodl-goal-$name'));
    final input = goal('input');
    final save = goal('save');
    final saveButton = find.descendant(of: save, matching: find.byType(HodlPress));
    final progress = find.descendant(of: goal('card'), matching: find.text('64%'));
    expect(goal('card'), findsOneWidget);
    await tester.tap(goal('edit'));
    await tester.pumpAndSettle();
    await tester.enterText(input, '0.1');
    await tester.pumpAndSettle();
    _expectFocusedField(tester, input);
    expect(tester.widget<HodlPress>(saveButton).onTap, isNotNull);
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
    expect(input, findsNothing);
    expect(progress, findsNothing);
    final prefs = await SharedPreferences.getInstance();
    final targets = prefs.getKeys().where((key) => key.startsWith('hodl.board.v1.target.'));
    expect(targets, isEmpty);

    await tester.tap(goal('card'));
    await tester.pumpAndSettle();
    await tester.enterText(input, '0');
    await tester.pumpAndSettle();
    expect(tester.widget<HodlPress>(saveButton).onTap, isNull);
    await tester.enterText(input, '0.1');
    await tester.pumpAndSettle();
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(input, findsNothing);
    expect(progress, findsOneWidget);
    final targetKey = prefs.getKeys().singleWhere((key) => key.startsWith('hodl.board.v1.target.'));
    expect(prefs.getInt(targetKey), 10000000);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await _openBoardCard(tester, 1);
    expect(progress, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('monthly flow compares deposits through the chosen day, then opens the calendar', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _openBoardCard(tester, 6);
    expect(find.text(t.hodl_board.month_flow), findsOneWidget);
    final slider = find.byKey(const Key('hodl-flow-slider'));
    expect(tester.widget<Slider>(slider).value, 29);
    expect(find.text('12월 29일까지'), findsOneWidget);
    expect(find.text('11월 29일까지'), findsOneWidget);
    expect(find.text('+282,000 sats'), findsWidgets);
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    await tester.tap(slider);
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, 15);
    expect(find.text('12월 15일까지'), findsOneWidget);
    expect(find.text('11월 15일까지'), findsOneWidget);
    expect(find.text('같아요'), findsWidgets);
    final calendar = find.byKey(const Key('hodl-flow-calendar'));
    await tester.scrollUntilVisible(calendar, 300, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(calendar);
    await tester.pumpAndSettle();
    expect(find.text(t.hodl_board.calendar_title), findsOneWidget);
    expect(find.byKey(const ValueKey('hodl-calendar-day-29')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('market card opens Plus and prices only incoming deposits in the selected currency', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final labels = t.hodl_board;
    final market = labels.market_view;
    Finder control(String suffix) => find.byKey(ValueKey('hodl-market-$suffix'));
    Finder sheetText(String label) => find.descendant(of: find.byType(BottomSheet), matching: find.text(label));

    Future<void> tap(Finder finder) async {
      if (finder.evaluate().isEmpty) {
        await tester.scrollUntilVisible(finder, 250, scrollable: find.byType(Scrollable).first);
      } else if (finder.hitTestable().evaluate().isEmpty) {
        await tester.ensureVisible(finder);
      }
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> dismissSheet() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
    }

    await _openBoardCard(tester, 4);
    expect(sheetText('Coconut Plus'), findsOneWidget);
    await tap(find.text(labels.panels.free_preview));
    expect(find.text(labels.panels.market_deposits), findsOneWidget);
    await tap(control('USD'));
    await tap(control('current'));
    expect(sheetText(r'$70,000'), findsOneWidget);
    expect(sheetText('+282,000 sats'), findsOneWidget);
    await dismissSheet();

    await tester.drag(find.byType(ListView).first, const Offset(0, 800));
    await tester.pumpAndSettle();
    await tap(control('KRW'));
    for (final mode in [market.fear, market.spiral, market.rainbow, market.price]) {
      await tap(control(mode));
      expect(tester.getCenter(control('thumb')).dx, closeTo(tester.getCenter(control(mode)).dx, 1));
      if (mode == market.fear) expect(find.text(market.unavailable), findsOneWidget);
    }
    await tap(control('current'));
    expect(sheetText('+282,000 sats'), findsOneWidget);
    expect(sheetText('100,000,000원'), findsOneWidget);
    expect(sheetText('282,000원'), findsOneWidget);
    await dismissSheet();
    await tap(control('all'));
    expect(sheetText(labels.cards.deposits(count: 1)), findsOneWidget);
    expect(sheetText('-42,000 sats'), findsNothing);
    await dismissSheet();
    await tap(control('calc'));
    expect(sheetText(market.calculation), findsOneWidget);
    await dismissSheet();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the Plus preview button can be reached by scrolling a short screen', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(360, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final labels = t.hodl_board.panels;
    await tester.pumpWidget(
      MaterialApp(
        home: ChangeNotifierProvider<HodlInsightsViewModel>(
          create: (_) => _Vm(),
          child: HodlBoard(settings: () {}, classic: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(labels.total_balance));
    await tester.pumpAndSettle();
    final report = find.byKey(const ValueKey('hodl-quick-3'));
    await tester.scrollUntilVisible(report, 220, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(report);
    await tester.pumpAndSettle();
    expect(find.text('Coconut Plus'), findsWidgets);
    final preview = find.text(labels.free_preview);
    expect(preview, findsOneWidget);
    expect(preview.hitTestable(), findsNothing);
    await tester.ensureVisible(preview);
    await tester.pumpAndSettle();
    expect(preview.hitTestable(), findsOneWidget);
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(find.text(labels.monthly_report), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('board settings switch units, persist across reopen and keep the bottom menu reachable', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final labels = t.hodl_board;
    var classic = false;
    Future<void> mount() async {
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: ChangeNotifierProvider<HodlInsightsViewModel>(
            create: (_) => _Vm(),
            child: HodlBoard(settings: () {}, classic: () => classic = true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(labels.panels.total_balance));
      await tester.pumpAndSettle();
    }

    Future<void> open() async {
      await tester.tap(find.byIcon(Icons.more_horiz).first);
      await tester.pumpAndSettle();
      expect(find.text(labels.display_unit), findsOneWidget);
    }

    final btc = find.byKey(const ValueKey('hodl-unit-BTC'));
    final sats = find.byKey(const ValueKey('hodl-unit-sats'));
    await mount();
    await open();
    expect(tester.getSize(btc).width, tester.getSize(sats).width);
    final sheet = find.byKey(const ValueKey('hodl-settings-sheet'));
    final thumb = find.byKey(const ValueKey('hodl-unit-thumb'));
    await tester.binding.setSurfaceSize(const Size(390, 900));
    await tester.pumpAndSettle();
    expect(tester.getSize(sheet).height, closeTo(855, 1));
    expect(tester.getCenter(thumb), tester.getCenter(sats));
    await tester.tap(btc);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    expect(tester.getCenter(thumb).dx, inExclusiveRange(tester.getCenter(sats).dx, tester.getCenter(btc).dx));
    await tester.pumpAndSettle();
    expect(tester.getCenter(thumb), tester.getCenter(btc));
    await tester.tap(find.byTooltip(labels.panels.close));
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(360, 640));
    await tester.pumpAndSettle();
    expect(find.text(labels.display_unit), findsNothing);
    expect(find.text('0.064'), findsWidgets);
    await mount();
    expect(find.text('0.064'), findsWidgets);
    await open();
    await tester.tap(find.byTooltip(labels.panels.close));
    await tester.pumpAndSettle();
    expect(find.text('0.064'), findsWidgets);
    await open();
    await tester.tap(sats);
    await tester.pumpAndSettle();
    expect(tester.getCenter(thumb), tester.getCenter(sats));
    expect(find.text('6,400,000'), findsWidgets);
    final last = find.text(labels.panels.classic);
    await tester.ensureVisible(last);
    await tester.pumpAndSettle();
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(classic, isTrue);
  });
  for (final locale in AppLocale.values) {
    testWidgets('${locale.languageCode} home, shortcut edges, details, preview, export and back', (tester) async {
      final previous = LocaleSettings.currentLocale;
      LocaleSettings.setLocaleSync(locale);
      addTearDown(() => LocaleSettings.setLocaleSync(previous));
      const size = Size(360, 800);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          // The real app shell keeps the default English Material delegates.
          locale: const Locale('en'),
          home: const SizedBox(),
          initialRoute: '/board',
          routes: {
            '/board':
                (_) => ChangeNotifierProvider<HodlInsightsViewModel>(
                  create: (_) => _Vm(),
                  child: HodlBoard(settings: () {}, classic: () {}),
                ),
          },
        ),
      );
      await tester.pumpAndSettle();
      final labels = t.hodl_board;
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        final control = find.ancestor(
          of: finder,
          matching: find.byWidgetPredicate((w) => w is HodlPress && w.onTap != null),
        );
        await tester.tap(control.evaluate().isEmpty ? finder : control.first);
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      expect(find.text(labels.home), findsOneWidget);
      final widgetEdit = find.text(labels.panels.edit_widget);
      final editButton = find.ancestor(of: widgetEdit, matching: find.byType(HodlPress));
      final adjustIcon = find.descendant(of: editButton, matching: find.byIcon(Icons.tune_rounded));
      expect(adjustIcon, findsOneWidget);
      expect(tester.getRect(adjustIcon).right, lessThan(tester.getRect(widgetEdit).left));
      await tester.tap(adjustIcon);
      await tester.pumpAndSettle();
      expect(find.text(labels.edit_board), findsWidgets);
      final nickname = find.byType(TextFormField);
      await tester.showKeyboard(nickname);
      await tester.pumpAndSettle();
      _expectFocusedField(tester, nickname);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final nextLayout = find.byKey(const ValueKey('hodl-layout-0'));
      await tap(nextLayout);
      final selection = tester.widget<HodlLayoutCheck>(
        find.descendant(of: nextLayout, matching: find.byType(HodlLayoutCheck)),
      );
      expect(selection.selected, isTrue);
      expect(tester.widgetList<HodlLayoutCheck>(find.byType(HodlLayoutCheck)).where((w) => w.selected), hasLength(1));
      await tap(find.byKey(const ValueKey('hodl-option-0')));
      expect(find.text('3 / 4'), findsOneWidget);
      await tap(find.byKey(const ValueKey('hodl-option-0')));
      expect(find.text('4 / 4'), findsOneWidget);
      final widgets = [labels.summary, labels.saving, labels.pockets, labels.check];
      for (var i = 0; i < widgets.length; i++) {
        await tap(find.byKey(ValueKey('hodl-home-${widgets[i]}')));
        expect(find.text(labels.widget_descriptions[i]), findsOneWidget);
      }
      await tap(find.text(labels.preview));
      expect(find.text(labels.phone.headline), findsOneWidget);
      expect(find.text(labels.phone.hidden), findsOneWidget);
      final mask = find.byKey(const ValueKey('hodl-phone-mask'));
      final modes = [labels.detail.small, labels.detail.wide, labels.detail.lock_screen];
      for (final (index, name) in modes.indexed) {
        final sizeButton = find.byKey(ValueKey('hodl-phone-$name'));
        await tap(sizeButton);
        expect(find.byKey(ValueKey('hodl-wall-$index')), findsOneWidget);
        expect(
          tester.getCenter(find.byKey(const ValueKey('hodl-phone-thumb'))).dx,
          closeTo(tester.getCenter(sizeButton).dx, .1),
        );
        expect(find.text(labels.phone.hidden), findsOneWidget);
        if (index == 1) expect(find.text(labels.phone.goal(value: '••')), findsOneWidget);
        if (index == 2) expect(find.text(labels.phone.unlock), findsOneWidget);
        await tester.tap(mask);
        await tester.pumpAndSettle();
        expect(find.text(labels.phone.hidden), findsNothing);
        expect(find.textContaining(labels.phone.change(amount: '').trim()), findsWidgets);
        if (locale == AppLocale.ko) expect(find.textContaining('6,400,000'), findsOneWidget);
        if (index == 1) expect(find.text(labels.phone.goal(value: labels.phone.no_goal)), findsOneWidget);
        await tester.tap(mask);
        await tester.pumpAndSettle();
        expect(find.text(labels.phone.hidden), findsOneWidget);
      }
      await tester.drag(find.byType(ListView).first, const Offset(0, -700));
      await tester.pumpAndSettle();
      expect(find.text(labels.phone.third_note), findsOneWidget);
      expect(find.text(labels.in_app), findsOneWidget);
      await back();
      expect(find.text(labels.widget_descriptions.last), findsOneWidget);
      await back();
      await tap(find.text(labels.panels.total_balance));
      expect(find.text(t.feature_registry.hodl_insights), findsOneWidget);
      if (locale == AppLocale.ko) {
        await tester.tap(find.text('6,400,000'));
        await tester.pumpAndSettle();
        expect(find.text('보드 편집'), findsWidgets);
      }
      await tap(find.byKey(const ValueKey('hodl-wallet-scope')));
      expect(find.text(labels.panels.watch_single), findsNWidgets(2));
      await back();
      await tap(find.text(labels.transactions).first);
      expect(find.text(labels.metrics.holdings_change), findsOneWidget);
      await tap(find.byKey(const ValueKey('hodl-history-criteria')));
      expect(find.text(labels.panels.criteria_note), findsOneWidget);
      await tap(find.text(t.confirm));
      await back();
      await tap(find.text(labels.metrics.wallet_health));
      expect(find.text(labels.health.items), findsOneWidget);
      await tap(find.text(labels.health.criteria));
      expect(find.text(labels.health.all_rule), findsOneWidget);
      expect(find.text(labels.health.sent_rule), findsOneWidget);
      expect(find.text(labels.health.backup_rule), findsOneWidget);
      expect(find.text(labels.health.lock_rule), findsOneWidget);
      await tap(find.text(labels.panels.close));
      expect(find.text(labels.health.all_rule), findsNothing);
      expect(find.text(labels.health.items), findsOneWidget);
      await back();
      final targets = [labels.distribution, labels.pocket_title, labels.calendar_title, 'Coconut Plus'];
      for (var i = 0; i < 4; i++) {
        final cell = find.byKey(ValueKey('hodl-quick-$i'));
        await tester.ensureVisible(cell);
        await tester.pumpAndSettle();
        final bounds = tester.getRect(cell);
        expect(bounds.width, closeTo((size.width - 32) / 4, .1));
        expect(bounds.height, closeTo(68, .1));
        expect(find.descendant(of: cell, matching: find.bySubtype<InkResponse>()), findsNothing);
        await tester.tapAt(bounds.bottomCenter + const Offset(0, 3));
        await tester.pumpAndSettle();
        expect(cell, findsOneWidget);
        final press = await tester.startGesture(bounds.topLeft + Offset(i.isEven ? 2 : bounds.width - 2, 20));
        await tester.pump();
        for (var j = 0; j < 4; ++j) {
          final feedback = find.descendant(
            of: find.byKey(ValueKey('hodl-quick-$j')),
            matching: find.byType(AnimatedOpacity),
          );
          expect(tester.widget<AnimatedOpacity>(feedback).opacity, i == j ? .73 : 1);
        }
        await press.up();
        await tester.pumpAndSettle();
        expect(find.text(targets[i]), findsWidgets);
        if (i == 0) {
          final firstWallet = find.byKey(const ValueKey('hodl-dist-1'));
          final type = find.descendant(of: firstWallet, matching: find.text(labels.panels.watch_single));
          final name = find.descendant(of: firstWallet, matching: find.text('저축'));
          expect(tester.getCenter(name).dy, lessThan(tester.getCenter(type).dy));
          await tap(find.byKey(ValueKey('hodl-dist-${labels.panels.by_type}')));
          expect(tester.getCenter(type).dy, lessThan(tester.getCenter(name).dy));
          await tap(firstWallet);
          expect(find.text(labels.wallet_detail), findsOneWidget);
          await back();
          expect(find.byKey(const ValueKey('hodl-dist-2')), findsOneWidget);
        }
        if (i == 1 && locale == AppLocale.ko) {
          final pocket = labels.pocket;
          final wallet = find.byKey(const ValueKey('hodl-pocket-wallet'));
          final all = find.byKey(const ValueKey('hodl-pocket-wallet-all'));
          Finder option(int id) => find.byKey(ValueKey('hodl-pocket-wallet-$id'));
          _expectWalletIcon(tester, wallet);
          await tap(wallet);
          _expectWalletIcon(tester, all);
          expect(find.descendant(of: all, matching: find.byIcon(Icons.check)), findsOneWidget);
          for (final id in [1, 2]) {
            _expectWalletIcon(tester, option(id), walletId: id);
          }
          await tap(option(2));
          _expectWalletIcon(tester, wallet, walletId: 2);
          await tap(wallet);
          expect(find.descendant(of: option(2), matching: find.byIcon(Icons.check)), findsOneWidget);
          await tap(all);
          _expectWalletIcon(tester, wallet);
          await tap(find.byKey(const ValueKey('hodl-pocket-help')));
          expect(find.text(pocket.explanation), findsOneWidget);
          await tap(find.text(t.confirm));
          await tap(find.byKey(ValueKey('hodl-pocket-axis-${pocket.by_age}')));
          expect(find.text(pocket.ages.first), findsOneWidget);
          expect(find.text(pocket.sizes.first), findsNothing);
          final emptyGroup = find.byKey(const ValueKey('hodl-pocket-group-0'));
          expect(tester.widget<HodlPress>(emptyGroup).onTap, isNull);
          await tap(find.byKey(const ValueKey('hodl-pocket-missing')));
          expect(find.text(pocket.selected(count: 0)), findsOneWidget);
          await tap(find.byKey(const ValueKey('hodl-pocket-clear')));
          expect(find.text(pocket.all(count: 0)), findsOneWidget);
          await tap(find.byKey(const ValueKey('hodl-pocket-sort')));
          await tap(find.text(pocket.sorts[2]));
          expect(
            find.descendant(of: find.byKey(const ValueKey('hodl-pocket-sort')), matching: find.text(pocket.sorts[2])),
            findsOneWidget,
          );
        }
        if (i == 2) {
          final calendar = tester.element(find.text(labels.calendar_title).first);
          expect(Localizations.localeOf(calendar).languageCode, locale.languageCode);
          if (locale == AppLocale.ko) {
            expect(find.text('2026년 12월'), findsOneWidget);
            expect(find.text('월'), findsOneWidget);
            expect(find.text('December 2026'), findsNothing);
            final copy = labels.savings_calendar;
            Finder calendarControl(String name) => find.byKey(ValueKey('hodl-calendar-$name'));
            expect(tester.widget<HodlPress>(calendarControl('next')).onTap, isNull);
            expect(tester.widget<HodlPress>(calendarControl('day-28')).onTap, isNull);
            await tap(calendarControl('previous'));
            expect(find.text('2026년 11월'), findsOneWidget);
            expect(find.text(copy.empty), findsOneWidget);
            await tap(calendarControl('next'));
            expect(find.text('2026년 12월'), findsOneWidget);
            expect(find.text(copy.saved(count: 0)), findsOneWidget);
            await tap(calendarControl('day-29'));
            expect(find.text(labels.metrics.all_dates), findsOneWidget);
            expect(calendarControl('mark-out'), findsNothing);
            await tap(calendarControl('mark-in'));
            expect(find.text(copy.undo), findsOneWidget);
            await tester.pump(const Duration(seconds: 3));
            await tester.pumpAndSettle();
            await tap(calendarControl('action'));
            expect(find.text(copy.view_history), findsOneWidget);
            await tester.drag(find.byType(ListView).first, const Offset(0, 800));
            await tester.pumpAndSettle();
            expect(find.text(copy.saved(count: 1)), findsOneWidget);
            expect(find.text(copy.amount(amount: '282,000 sats')), findsOneWidget);
            await tap(calendarControl('previous'));
            await tap(calendarControl('action'));
            expect(find.text(copy.saved(count: 1)), findsOneWidget);
            await tap(calendarControl('mark-in'));
            expect(find.text(copy.save), findsOneWidget);
            await tester.pump(const Duration(seconds: 3));
            await tester.pumpAndSettle();
          }
        }
        if (i == 3) {
          await tap(find.text(labels.panels.later));
          expect(find.text(targets[i]), findsNothing);
          await tap(cell);
          await tap(find.text(labels.panels.free_preview));
          expect(find.text(labels.panels.monthly_report), findsOneWidget);
          if (locale == AppLocale.ko) expect(find.text('+240,000 sats'), findsWidgets);
          await tester.tap(find.byIcon(Icons.visibility_outlined));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('hodl-report-summary')), findsOneWidget);
          expect(find.text('+240,000 sats'), findsNothing);
          await tester.tap(find.byIcon(Icons.visibility_off_outlined));
          await tester.pumpAndSettle();
        }
        await back();
        expect(tester.getRect(cell).top, closeTo(bounds.top, .5));
      }
      await back();
      expect(find.text(labels.home), findsOneWidget);
      final entries = ActivityDetailMath.entries(
        wallets: [(id: 1, name: 'test-wallet')],
        records: {
          1: [tx('test-hash', 15000, 0)],
        },
        start: DateTime(2026, 12),
        end: DateTime(2027),
      );
      final csv = utf8.decode(hodlCsv(HodlLedger(entries, DateTime(2026, 12), DateTime(2027), 15000)));
      expect(csv.split('\r\n').first, labels.detail.csv_header);
      expect(csv, contains(',${labels.detail.received},15000,0'));
      expect(csv, isNot(contains('test-wallet')));
      expect(csv, isNot(contains('test-hash')));
      await tester.pumpWidget(const SizedBox());
    });
  }
}
