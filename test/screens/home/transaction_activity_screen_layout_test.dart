import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/home/home_widget_settings.dart';
import 'package:coconut_wallet/services/home/activity_detail_math.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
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
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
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

final _now = DateTime(2026, 12, 4, 12);

TransactionRecord _tx(String hash, TransactionType type, {required DateTime at, int amount = -1000, String? memo}) =>
    TransactionRecord(hash, at, 10, type, memo, amount, 200, [], [], 100, at);

// 갱신(동기화) 시뮬레이션용: 마지막 _pump 의 지갑 기록과 갱신 알림
late _Wallets _wallets;
late ChangeNotifier _updates;

Future<HodlInsightsViewModel> _pump(
  WidgetTester tester, {
  required Map<int, List<TransactionRecord>> records,
  List<WalletItemBase>? wallets,
  double width = 390,
  double scale = 1,
  CoconutThemeVariant theme = CoconutThemeVariant.dark,
  HomeWidgetPeriod period = HomeWidgetPeriod.week,
  AppLocale locale = AppLocale.ko,
  double height = 844,
}) async {
  await LocaleSettings.setLocale(locale);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  _wallets = _Wallets(wallets ?? [WalletMock.createSingleSigWalletItem(id: 31, name: 'A')], records);
  _updates = ChangeNotifier();
  final data = HomeWidgetsViewModel(
    walletProvider: _wallets,
    walletUpdates: _updates,
    preferenceProvider: _Preferences(),
    priceProvider: _Prices(),
    targetSatsOf: (_) => null,
    now: () => _now,
    usesFakeBalance: false,
  );
  final vm = HodlInsightsViewModel(data, activityPeriod: period);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildCoconutThemeData(variant: theme),
      builder:
          (context, child) =>
              MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
      onGenerateRoute:
          (settings) =>
              MaterialPageRoute<void>(settings: settings, builder: (_) => const Scaffold(body: Text('detail'))),
      home: TransactionActivityScreen(viewModel: vm),
    ),
  );
  await tester.pump(const Duration(seconds: 11));
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    vm.dispose();
    _updates.dispose();
    tester.view.reset();
    await LocaleSettings.setLocale(AppLocale.ko);
  });
  return vm;
}

int _mountedRows() =>
    find
        .byWidgetPredicate(
          (w) => w.key is Key && (w.key.toString()).contains('transaction-activity-row-'),
          skipOffstage: false,
        )
        .evaluate()
        .length;

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  final list = find.byKey(const Key('transaction-activity-detail-list'));
  for (var i = 0; i < 60 && target.evaluate().isEmpty; i++) {
    await tester.drag(list, const Offset(0, -400));
    await tester.pump();
  }
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pump();
}

void main() {
  testWidgets('긴 BTC 수량은 짧은 라벨 옆의 남은 폭을 사용해 한 줄로 표시한다', (tester) async {
    await _pump(
      tester,
      records: {
        31: [_tx('long', TransactionType.received, at: DateTime(2026, 12, 3), amount: 123456789)],
      },
    );
    final value = find.byKey(const Key('transaction-activity-detail-received'));
    final text = tester.widget<Text>(value);
    final painter = TextPainter(
      text: TextSpan(text: text.data, style: DefaultTextStyle.of(tester.element(value)).style.merge(text.style)),
      textDirection: TextDirection.ltr,
    )..layout();
    addTearDown(painter.dispose);
    final summary = tester.getRect(find.byKey(const Key('transaction-activity-detail-summary')));
    expect(painter.width, greaterThan(summary.width / 2));
    expect(tester.getSize(value).width, greaterThanOrEqualTo(painter.width));
    expect(tester.getSize(value).height, closeTo(painter.height, 1));
  });

  group('QI-014 작은 화면·확대 글씨에서도 넘치지 않는다', () {
    // 21M BTC 금액(sats)과 일반 금액
    for (final amount in [-100000, -2100000000000000]) {
      for (final width in [320.0, 390.0]) {
        for (final scale in [1.0, 1.3, 2.0]) {
          for (final theme in [CoconutThemeVariant.dark, CoconutThemeVariant.light]) {
            for (final locale in [AppLocale.ko, AppLocale.en]) {
              testWidgets('width=$width scale=$scale ${theme.name} ${locale.name} amount=$amount', (tester) async {
                await _pump(
                  tester,
                  width: width,
                  scale: scale,
                  theme: theme,
                  locale: locale,
                  wallets: [
                    WalletMock.createSingleSigWalletItem(id: 31, name: 'synthetic long wallet name ' * 4),
                    WalletMock.createSingleSigWalletItem(id: 32, name: 'B'),
                  ],
                  records: {
                    31: [
                      _tx('one', TransactionType.sent, at: DateTime(2026, 12, 3), amount: amount, memo: 'memo ' * 12),
                    ],
                  },
                );
                await _scrollTo(tester, find.byKey(const Key('transaction-activity-row-31-one')));
                expect(tester.takeException(), isNull);
                // 줄바꿈으로 해결하고 글자를 줄이지 않는다.
                for (final element in find.byType(Text).evaluate()) {
                  final text = element.widget as Text;
                  final size = (text.style ?? DefaultTextStyle.of(element).style).fontSize;
                  expect(size, greaterThanOrEqualTo(12), reason: '"${text.data}"');
                }
              });
            }
          }
        }
      }
    }
  });

  group('QI-013 번역된 문구(긴 단어 포함)도 넘치지 않는다', () {
    for (final locale in [AppLocale.de, AppLocale.es, AppLocale.ja, AppLocale.th]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('width=320 scale=$scale ${locale.name}', (tester) async {
          await _pump(
            tester,
            width: 320,
            scale: scale,
            locale: locale,
            wallets: [
              WalletMock.createSingleSigWalletItem(id: 31, name: 'A'),
              WalletMock.createSingleSigWalletItem(id: 32, name: 'B'),
            ],
            records: {
              31: [
                _tx('one', TransactionType.sent, at: DateTime(2026, 12, 3), amount: -2100000000000000),
                _tx('self', TransactionType.self, at: DateTime(2026, 12, 3, 8), amount: -240),
                _tx('pend', TransactionType.sent, at: DateTime(2026, 12, 4, 9), amount: -1000, memo: 'memo ' * 10),
              ],
            },
          );
          await _scrollTo(tester, find.byKey(const Key('transaction-activity-row-31-one')));
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('QI-016 거래 목록은 화면 밖 행을 지연 생성한다', () {
    for (final count in [1, 1000, 5000]) {
      testWidgets('$count건', (tester) async {
        final watch = Stopwatch()..start();
        await _pump(
          tester,
          records: {
            31: [for (var i = 0; i < count; i++) _tx('p$i', TransactionType.sent, at: DateTime(2026, 12, 3))],
          },
        );
        watch.stop();
        final mounted = _mountedRows();
        // ignore: avoid_print
        print('PERF count=$count first_pump_ms=${watch.elapsedMilliseconds} mounted_rows=$mounted');
        // 화면 한 장에 들어가는 만큼만 만들어진다.
        expect(mounted, lessThanOrEqualTo(30));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('QI-016 지연 생성 목록에서도 기존 동작을 지킨다', () {
    // 8월~12월에 걸친 120일치 거래. 1년 기간은 달 막대다.
    List<TransactionRecord> manyDays() => [
      for (var i = 0; i < 120; i++) _tx('x$i', TransactionType.sent, at: DateTime(2026, 12, 3 - i, 10)),
    ];

    testWidgets('오래된 달 막대를 누르면 지연 생성된 그 날짜 머리글까지 스크롤한다', (tester) async {
      final vm = await _pump(tester, period: HomeWidgetPeriod.year, records: {31: manyDays()});
      final structure = vm.activityBars.bars;
      final txs = manyDays();
      final index = ActivityDetailMath.barIndexOf(structure, txs.last.timestamp)!;
      expect(_mountedRows(), lessThan(30), reason: '처음에는 화면 밖 행이 없다');

      await tester.tap(find.byKey(Key('transaction-activity-detail-bar-$index')));
      await tester.pumpAndSettle();

      final controller = tester.widget<ListView>(find.byKey(const Key('transaction-activity-detail-list'))).controller!;
      expect(controller.offset, greaterThan(0));
      final firstInBucket = txs.firstWhere((tx) => ActivityDetailMath.barIndexOf(structure, tx.timestamp) == index);
      final row = find.byKey(Key('transaction-activity-row-31-${firstInBucket.transactionHash}'));
      expect(row, findsOneWidget);
      final y = tester.getTopLeft(row).dy;
      expect(y, inInclusiveRange(0, 844));
      expect(tester.takeException(), isNull);
    });

    testWidgets('상세로 갔다 돌아와도 스크롤 위치와 필터가 그대로다', (tester) async {
      final vm = await _pump(tester, period: HomeWidgetPeriod.year, records: {31: manyDays()});
      final controller = tester.widget<ListView>(find.byKey(const Key('transaction-activity-detail-list'))).controller!;
      final filter = find.byKey(const Key('transaction-activity-filter-sent'));
      await tester.dragUntilVisible(
        filter,
        find.byKey(const Key('transaction-activity-detail-list')),
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();
      final filterOffset = controller.offset;
      await tester.tap(filter);
      await tester.pumpAndSettle();
      controller.jumpTo(1500);
      await tester.pump();
      final offset = controller.offset;

      final navigator = Navigator.of(tester.element(find.byType(TransactionActivityScreen)));
      navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('detail'))));
      await tester.pumpAndSettle();
      navigator.pop();
      await tester.pumpAndSettle();

      expect(controller.offset, offset);
      expect(vm.activityPeriod, HomeWidgetPeriod.year);
      expect(find.byKey(const Key('transaction-activity-filter-sent')), findsNothing, reason: '스크롤로 화면 밖');
      controller.jumpTo(filterOffset);
      await tester.pump();
      expect(filter, findsOneWidget);
    });

    testWidgets('거래 요약과 목록이 화면 여백에 맞춰 배치된다', (tester) async {
      await _pump(
        tester,
        height: 2000,
        records: {
          31: [
            _tx('a', TransactionType.sent, at: DateTime(2026, 12, 3, 9)),
            _tx('b', TransactionType.sent, at: DateTime(2026, 12, 2, 9)),
          ],
        },
      );
      Rect section(String name) => tester.getRect(find.byKey(Key('transaction-activity-detail-$name')));
      final chart = section('chart-card');
      final summary = section('summary');
      final list = section('list-card');
      expect(chart.left, 20);
      expect(summary.top - chart.bottom, 40);
      expect(list.top - summary.bottom, 48);
      expect(list.left, chart.left);
      expect(list.right, chart.right);
      final row = find.byKey(const Key('transaction-activity-row-31-a'));
      final icon = find.descendant(of: row, matching: find.byKey(const ValueKey('transaction-activity-icon-sent')));
      final date = find.text(t.transaction_activity_screen.date_header(month: 12, day: 3)).last;
      expect(tester.getTopLeft(icon).dy - tester.getBottomLeft(date).dy, 12);
      expect(tester.getTopLeft(icon).dy - tester.getTopLeft(row).dy, 12);
    });
  });

  group('QI-017 날짜별 거래 수가 고르지 않아도 막대 탭이 목표 날짜에 닿는다', () {
    List<TransactionRecord> uneven() => [
      for (var i = 0; i < 2500; i++)
        _tx('new$i', TransactionType.sent, at: DateTime(2026, 12, 3, 12).subtract(Duration(seconds: i))),
      _tx('target', TransactionType.sent, at: DateTime(2026, 12, 2, 12)),
      for (var i = 0; i < 2500; i++)
        _tx('old$i', TransactionType.sent, at: DateTime(2026, 12, 1, 12).subtract(Duration(seconds: i))),
    ];

    Future<void> tapBarAt(WidgetTester tester, int index) async {
      // 차트도 목록 안에 있어서, 앞선 이동으로 밀려났으면 위로 올라가서 누른다.
      tester.widget<ListView>(find.byKey(const Key('transaction-activity-detail-list'))).controller!.jumpTo(0);
      await tester.pump();
      final bar = find.byKey(Key('transaction-activity-detail-bar-$index'));
      await tester.ensureVisible(bar);
      await tester.pump();
      await tester.tap(bar);
      await tester.pumpAndSettle();
    }

    Future<void> tapBarOf(WidgetTester tester, HodlInsightsViewModel vm, DateTime at) async {
      final index = ActivityDetailMath.barIndexOf(vm.activityBars.bars, at)!;
      await tapBarAt(tester, index);
    }

    testWidgets('2500 / 1 / 2500 건에서 가운데 날짜 한 건에 닿는다', (tester) async {
      final vm = await _pump(tester, records: {31: uneven()});
      await tapBarOf(tester, vm, DateTime(2026, 12, 2, 12));

      final row = find.byKey(const Key('transaction-activity-row-31-target'));
      expect(row, findsOneWidget);
      expect(tester.getTopLeft(row).dy, inInclusiveRange(0, 844));
      expect(tester.takeException(), isNull);
    });

    testWidgets('가장 오래된 날짜와 다시 최근 날짜로도 양방향으로 닿는다', (tester) async {
      final vm = await _pump(tester, records: {31: uneven()});
      await tapBarOf(tester, vm, DateTime(2026, 12, 1, 12));
      var row = find.byKey(const Key('transaction-activity-row-31-old0'));
      expect(row, findsOneWidget);
      expect(tester.getTopLeft(row).dy, inInclusiveRange(0, 844));

      await tapBarOf(tester, vm, DateTime(2026, 12, 3, 12));
      row = find.byKey(const Key('transaction-activity-row-31-new0'));
      expect(row, findsOneWidget);
      expect(tester.getTopLeft(row).dy, inInclusiveRange(0, 844));

      await tapBarOf(tester, vm, DateTime(2026, 12, 2, 12));
      row = find.byKey(const Key('transaction-activity-row-31-target'));
      expect(row, findsOneWidget);
      expect(tester.getTopLeft(row).dy, inInclusiveRange(0, 844));
    });

    testWidgets('필터를 적용한 채로도 닿고 필터는 유지된다', (tester) async {
      final vm = await _pump(tester, records: {31: uneven()});
      final chip = find.byKey(const Key('transaction-activity-filter-sent'));
      tester.widget<ListView>(find.byKey(const Key('transaction-activity-detail-list'))).controller!.jumpTo(300);
      await tester.pump();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      await tapBarOf(tester, vm, DateTime(2026, 12, 2, 12));

      expect(find.byKey(const Key('transaction-activity-row-31-target')), findsOneWidget);
      // 필터 상태는 그대로(맨 위로 돌아가 확인)
      tester.widget<ListView>(find.byKey(const Key('transaction-activity-detail-list'))).controller!.jumpTo(300);
      await tester.pump();
      expect(find.byKey(const Key('transaction-activity-filter-sent')), findsOneWidget);
    });

    testWidgets('거래가 없는 막대는 아무것도 하지 않고 오류도 없다', (tester) async {
      await _pump(tester, records: {31: uneven()});
      await tapBarAt(tester, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('QI-018 동기화로 거래가 앞쪽에 들어와도 읽던 행이 밀리지 않는다', () {
    List<TransactionRecord> hundred() => [
      for (var i = 0; i < 100; i++)
        _tx('a$i', TransactionType.sent, at: DateTime(2026, 12, 3, 12).subtract(Duration(minutes: i))),
    ];

    Key? firstRowBelow(WidgetTester tester, double minY) {
      for (final element
          in find.byWidgetPredicate((w) => w.key.toString().contains('transaction-activity-row-')).evaluate()) {
        final key = element.widget.key!;
        final y = tester.getTopLeft(find.byKey(key)).dy;
        if (y > minY && y < 700) return key;
      }
      return null;
    }

    testWidgets('드래그 중 갱신은 손을 뗀 뒤 마지막 위치를 기준으로 반영한다', (tester) async {
      await _pump(tester, records: {31: hundred()});
      final list = find.byKey(const Key('transaction-activity-detail-list'));
      final controller = tester.widget<ListView>(list).controller!;
      controller.jumpTo(1800);
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(tester.getCenter(list));
      await gesture.moveBy(const Offset(0, -80));
      await tester.pump();
      final before = controller.offset;
      for (var i = 0; i < 3; i++) {
        _wallets.records[31]!.insert(0, _tx('new$i', TransactionType.sent, at: DateTime(2026, 12, 4, 10, i)));
        _updates.notifyListeners();
        await gesture.moveBy(const Offset(0, -40));
        await tester.pump(const Duration(milliseconds: 32));
      }
      expect(controller.offset, closeTo(before + 120, 1));
      final anchor = firstRowBelow(tester, 100)!;
      final y = tester.getTopLeft(find.byKey(anchor)).dy;
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(anchor)).dy, closeTo(y, 1));
      expect(controller.offset, greaterThan(before + 120));
    });

    for (final incoming in [false, true]) {
      testWidgets('차트에서 시작한 관성 스크롤이 갱신 도중에도 이어진다 (새 거래 $incoming)', (tester) async {
        await _pump(tester, records: {31: hundred()});
        final list = find.byKey(const Key('transaction-activity-detail-list'));
        final controller = tester.widget<ListView>(list).controller!;
        await tester.fling(
          find.byKey(const Key('transaction-activity-detail-chart-card')),
          const Offset(0, -240),
          4200,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 160));
        expect(controller.position.isScrollingNotifier.value, isTrue);
        final before = controller.offset;
        if (incoming) {
          _wallets.records[31]!.insert(0, _tx('incoming', TransactionType.sent, at: DateTime(2026, 12, 4, 10)));
        }
        _updates.notifyListeners();
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
        expect(controller.position.isScrollingNotifier.value, isTrue);
        expect(controller.offset, greaterThan(before));
        await tester.pumpAndSettle();
        if (incoming) {
          controller.jumpTo(500);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('transaction-activity-row-31-incoming')), findsOneWidget);
        }
      });
    }

    for (final selected in [false, true]) {
      for (final count in [1, 5]) {
        testWidgets('읽던 위치에서 새 거래가 들어와도 같은 행이 같은 자리에 있다 (막대 선택 $selected, $count건)', (tester) async {
          final vm = await _pump(tester, records: {31: hundred()});
          if (selected) {
            final index = ActivityDetailMath.barIndexOf(vm.activityBars.bars, DateTime(2026, 12, 3, 12))!;
            await tester.tap(find.byKey(Key('transaction-activity-detail-bar-$index')));
            await tester.pumpAndSettle();
          }
          final controller =
              tester.widget<ListView>(find.byKey(const Key('transaction-activity-detail-list'))).controller!;
          controller.jumpTo(2000);
          await tester.pumpAndSettle();
          final anchor = find.byKey(firstRowBelow(tester, 100)!);
          final before = tester.getTopLeft(anchor).dy;
          for (var i = 0; i < count; i++) {
            _wallets.records[31]!.insert(0, _tx('incoming$i', TransactionType.sent, at: DateTime(2026, 12, 4, 10, i)));
          }
          _updates.notifyListeners();
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(anchor).dy, closeTo(before, 1));
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('한꺼번에 많이 들어와 화면 밖으로 밀려도 읽던 행을 되찾는다', (tester) async {
      await _pump(tester, records: {31: hundred()});
      final controller = tester.widget<ListView>(find.byKey(const Key('transaction-activity-detail-list'))).controller!;
      controller.jumpTo(2000);
      await tester.pumpAndSettle();
      final anchor = firstRowBelow(tester, 100)!;
      final before = tester.getTopLeft(find.byKey(anchor)).dy;

      _wallets.records[31]!.insertAll(0, [
        for (var i = 0; i < 400; i++) _tx('burst$i', TransactionType.sent, at: DateTime(2026, 12, 4, 10, i % 60)),
      ]);
      _updates.notifyListeners();
      await tester.pumpAndSettle();

      expect(find.byKey(anchor), findsOneWidget);
      expect(tester.getTopLeft(find.byKey(anchor)).dy, closeTo(before, 1));
    });

    testWidgets('맨 위에 있으면 새 거래가 위에 보인다(기존 동작)', (tester) async {
      await _pump(tester, records: {31: hundred()});
      final controller = tester.widget<ListView>(find.byKey(const Key('transaction-activity-detail-list'))).controller!;
      expect(controller.offset, 0);

      _wallets.records[31]!.insert(0, _tx('incoming', TransactionType.sent, at: DateTime(2026, 12, 4, 10)));
      _updates.notifyListeners();
      await tester.pumpAndSettle();

      expect(controller.offset, 0);
      // 맨 위에 머물렀으니 새 거래가 목록의 첫 행이다. 첫 행이 보이는 곳까지 내려가 확인한다.
      controller.jumpTo(500);
      await tester.pump();
      expect(find.byKey(const Key('transaction-activity-row-31-incoming')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('기간을 바꾸는 것은 읽던 위치 보정 대상이 아니다', (tester) async {
      await _pump(tester, records: {31: hundred()});
      final controller = tester.widget<ListView>(find.byKey(const Key('transaction-activity-detail-list'))).controller!;
      controller.jumpTo(600);
      await tester.pumpAndSettle();
      controller.jumpTo(0);
      await tester.pump();
      await tester.tap(find.byKey(const Key('transaction-activity-detail-period-month')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('QI-019 막대 탭 이동은 새 요청과 사용자 스크롤에 취소된다', () {
    List<TransactionRecord> uneven() => [
      for (var i = 0; i < 2500; i++)
        _tx('new$i', TransactionType.sent, at: DateTime(2026, 12, 3, 12).subtract(Duration(seconds: i))),
      _tx('target', TransactionType.sent, at: DateTime(2026, 12, 2, 12)),
      for (var i = 0; i < 2500; i++)
        _tx('old$i', TransactionType.sent, at: DateTime(2026, 12, 1, 12).subtract(Duration(seconds: i))),
    ];

    ScrollController list(WidgetTester tester) =>
        tester.widget<ListView>(find.byKey(const Key('transaction-activity-detail-list'))).controller!;

    Finder barOf(HodlInsightsViewModel vm, int day) => find.byKey(
      Key(
        'transaction-activity-detail-bar-${ActivityDetailMath.barIndexOf(vm.activityBars.bars, DateTime(2026, 12, day, 12))!}',
      ),
    );

    testWidgets('8px 이동해 경계를 넘으면 마지막 날짜로 이동하고 해당 거래만 한 번 강조한다', (tester) async {
      final vm = await _pump(
        tester,
        records: {
          31: [
            for (var i = 0; i < 20; i++) _tx('new$i', TransactionType.sent, at: DateTime(2026, 12, 3)),
            _tx('target', TransactionType.sent, at: DateTime(2026, 12, 2, 12)),
            _tx('second', TransactionType.sent, at: DateTime(2026, 12, 2, 10)),
            _tx('older', TransactionType.sent, at: DateTime(2026, 12, 1)),
          ],
        },
      );
      final edge = Offset(tester.getRect(barOf(vm, 2)).right, tester.getCenter(barOf(vm, 3)).dy);
      final gesture = await tester.startGesture(edge + const Offset(4, 0));
      await gesture.moveTo(edge - const Offset(4, 0));
      await tester.pump();
      final cell = tester.widget<Semantics>(barOf(vm, 2)).child! as Container;
      expect((cell.decoration! as BoxDecoration).color, isNot(Colors.transparent));
      await gesture.up();
      final target = find.byKey(const ValueKey('activity-highlight-31-target-0'));
      BoxDecoration decoration(Finder finder) => tester.widget<DecoratedBox>(finder).decoration as BoxDecoration;
      double alpha() => decoration(target).color!.a;
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (target.evaluate().isNotEmpty && alpha() > 0) break;
      }
      expect(alpha(), greaterThan(0));
      final second = find.byKey(const ValueKey('activity-highlight-31-second-0'));
      final row = find.byKey(const Key('transaction-activity-row-31-target'));
      final bounds = tester.getRect(row);
      expect(tester.getRect(target), Rect.fromLTRB(bounds.left - 12, bounds.top - 4, bounds.right + 12, bounds.bottom));
      expect(tester.getRect(second).top, bounds.bottom);
      expect(decoration(target).borderRadius, const BorderRadius.vertical(top: Radius.circular(12)));
      expect(decoration(second).borderRadius, const BorderRadius.vertical(bottom: Radius.circular(12)));
      expect(find.byKey(const ValueKey('activity-highlight-31-older-0')), findsNothing);
      await tester.pump(const Duration(milliseconds: 200));
      expect(alpha(), greaterThan(0.12));
      await tester.pump(const Duration(milliseconds: 200));
      expect(alpha(), 0);
      await tester.pump(const Duration(milliseconds: 200));
      expect(alpha(), 0);
      final scale = find.descendant(of: row, matching: find.byType(ScaleTransition));
      final press = await tester.startGesture(tester.getCenter(row));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.widget<ScaleTransition>(scale).scale.value, lessThan(1));
      await press.cancel();
      await tester.pumpAndSettle();
    });

    testWidgets('막대를 누른 순간부터 좌우로 강조하고 손을 뗀 마지막 날짜로만 이동한다', (tester) async {
      final vm = await _pump(tester, records: {31: uneven()});
      bool highlighted(int day) {
        final cell = tester.widget<Semantics>(barOf(vm, day)).child! as Container;
        return (cell.decoration! as BoxDecoration).color != Colors.transparent;
      }

      final gesture = await tester.startGesture(tester.getCenter(barOf(vm, 3)));
      await tester.pump();
      expect(highlighted(3), isTrue);
      await gesture.moveTo(tester.getCenter(barOf(vm, 1)));
      await tester.pump();
      expect(highlighted(1), isTrue);
      expect(highlighted(3), isFalse);
      await gesture.moveTo(tester.getCenter(barOf(vm, 2)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(highlighted(2), isTrue);
      expect(list(tester).offset, 0);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(const Key('transaction-activity-row-31-target'))).dy,
        inInclusiveRange(0, 844),
      );
    });

    testWidgets('좌우 탐색 취소 시 이동하지 않고 차트 위에서 세로 스크롤할 수 있다', (tester) async {
      final vm = await _pump(tester, records: {31: uneven()});
      final start = tester.getCenter(barOf(vm, 3));
      final gesture = await tester.startGesture(start);
      await gesture.moveTo(tester.getCenter(barOf(vm, 2)));
      await tester.pump();
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(list(tester).offset, 0);
      await tester.dragFrom(start, const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(list(tester).offset, inInclusiveRange(1, 150));
    });

    for (final automatic in [false, true]) {
      testWidgets('손으로 잡아 옮기면 이동이 취소되고 손을 뗀 뒤에도 그 자리에 있다 (자동 이동=$automatic)', (tester) async {
        final vm = await _pump(tester, records: {31: uneven()});
        if (automatic) {
          await tester.tap(barOf(vm, 2));
          await tester.pump();
        } else {
          list(tester).jumpTo(2000);
          await tester.pumpAndSettle();
        }
        final start = list(tester).offset;
        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(const Key('transaction-activity-detail-list'))),
        );
        await gesture.moveBy(const Offset(0, 250));
        await tester.pump();
        await gesture.moveBy(const Offset(0, 250));
        await tester.pump();
        final user = list(tester).offset;
        await tester.pump(const Duration(milliseconds: 600));
        final hold = list(tester).offset;
        await gesture.up();
        await tester.pumpAndSettle();

        expect((start - user).abs(), greaterThan(1));
        expect(hold, closeTo(user, 1));
        expect(list(tester).offset, closeTo(user, 1), reason: '손을 뗀 뒤 이전 목표 방향으로 더 움직이지 않는다');
        expect(tester.takeException(), isNull);
      });
    }

    for (final pair in [(1, 3), (3, 1)]) {
      testWidgets('같은 프레임에 ${pair.$1}일 → ${pair.$2}일 막대를 연달아 누르면 마지막 선택에서 끝난다', (tester) async {
        final vm = await _pump(tester, records: {31: uneven()});
        await tester.tap(barOf(vm, pair.$1));
        await tester.tap(barOf(vm, pair.$2));
        await tester.pumpAndSettle();

        final row = find.byKey(Key('transaction-activity-row-31-${pair.$2 == 1 ? 'old0' : 'new0'}'));
        expect(row, findsOneWidget);
        expect(tester.getTopLeft(row).dy, inInclusiveRange(0, 844));
        expect(tester.takeException(), isNull);
      });
    }

    for (final count in [1, 600]) {
      testWidgets('이동 중 새 거래 $count건이 앞에 들어와도 목표 날짜에 닿는다 (QI-020)', (tester) async {
        final vm = await _pump(tester, records: {31: uneven()});
        await tester.tap(barOf(vm, 2));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        _wallets.records[31]!.insertAll(0, [
          for (var i = 0; i < count; i++)
            _tx('incoming$i', TransactionType.sent, at: DateTime(2026, 12, 4, 10).add(Duration(seconds: i))),
        ]);
        _updates.notifyListeners();
        await tester.pumpAndSettle();

        final row = find.byKey(const Key('transaction-activity-row-31-target'));
        expect(row, findsOneWidget);
        expect(tester.getTopLeft(row).dy, inInclusiveRange(0, 844));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('이동 중 접근성 탭으로 상세에 들어갔다 돌아와도 위치가 바뀌지 않는다 (QI-021)', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        final vm = await _pump(tester, records: {31: uneven()});
        await tester.tap(barOf(vm, 2));
        await tester.pump();
        Key? chosen;
        for (var i = 0; i < 20 && chosen == null; i++) {
          await tester.pump(const Duration(milliseconds: 8));
          for (final element
              in find.byWidgetPredicate((w) => w.key.toString().contains('transaction-activity-row-')).evaluate()) {
            final finder = find.byKey(element.widget.key!);
            final y = tester.getTopLeft(finder).dy;
            if (y > 100 && y + tester.getSize(finder).height < 750 && list(tester).position.isScrollingNotifier.value) {
              chosen = element.widget.key;
              break;
            }
          }
        }
        expect(chosen, isNotNull, reason: '이동 중에 보이는 행을 확보');
        final before = list(tester).offset;
        final node = tester.getSemantics(find.byKey(chosen!));
        // 렌더 뷰의 시맨틱스 소유자는 deprecated된 binding.pipelineOwner 쪽에서만 닿는다(rootPipelineOwner는 비어 있다).
        // ignore: deprecated_member_use
        tester.binding.pipelineOwner.semanticsOwner!.performAction(node.id, SemanticsAction.tap);
        await tester.pumpAndSettle();
        expect(find.text('detail'), findsOneWidget);
        Navigator.of(tester.element(find.text('detail'))).pop();
        await tester.pumpAndSettle();

        expect(list(tester).offset, closeTo(before, 1));
        expect(tester.takeException(), isNull);
      } finally {
        handle.dispose();
      }
    });
  });
}
