import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/report/transaction_report.dart';
import 'package:coconut_wallet/model/safety/safety_check.dart';
import 'package:coconut_wallet/model/safety/safety_state.dart';
import 'package:coconut_wallet/model/safety/wallet_health_report.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/transaction_address.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/safety_provider.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/transaction_export_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/shared_preference/safety_store.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/screens/premium/premium_subscriber_intro_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/transaction_export_bottom_sheet.dart';
import 'package:coconut_wallet/screens/wallet_detail/transaction_report_preview_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/price_history/price_history_files.dart';
import 'package:coconut_wallet/services/price_history/price_history_schedule.dart';
import 'package:coconut_wallet/services/report/report_file_service.dart';
import 'package:coconut_wallet/widgets/features/report/report_pages.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_guide_scaffold.dart';
import 'package:coconut_wallet/widgets/features/safety/wallet_health_cards.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart' show SharePlatform;

import '../../fixtures/cjk_test_font.dart';
import '../../fixtures/m14_entitlement.dart';
import '../../fixtures/price_history_fixture.dart';
import '../../fixtures/thai_test_font.dart';
import '../../mock/wallet_mock.dart';
import '../../model/report/report_fixtures.dart';

/// 스크린샷과 예시 PDF를 남길 폴더(`--dart-define=REPORT_RENDER_DIR=…`). 없으면 그리기만 확인한다
const _renderDir = String.fromEnvironment('REPORT_RENDER_DIR');

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  _Wallets(this.inputs, {bool sameAccount = false})
    : walletItemList = [
        for (final input in inputs) // 지갑마다 다른 계정(같은 계정이면 리포트가 한 번만 센다)
          WalletMock.createSingleSigWalletItem(id: input.id, randomDescriptor: !sameAccount && input.id != 1)
            ..name = input.name,
      ];

  final List<ReportWalletInput> inputs;

  @override
  final List<WalletItemBase> walletItemList;

  ReportWalletInput _input(int id) => inputs.firstWhere((w) => w.id == id);

  @override
  WalletItemBase getWalletById(int id) => walletItemList.firstWhere((w) => w.id == id);

  @override
  List<TransactionRecord> getTransactionRecordListWithBlockTimes(int walletId) => _input(walletId).transactions;

  @override
  List<UtxoState> getUtxoList(int walletId) => [
    for (final (i, utxo) in _input(walletId).utxos.indexed)
      UtxoState(
        transactionHash: '${walletId}f'.padLeft(64, '0'),
        index: i,
        amount: utxo.amount,
        derivationPath: "m/84'/0'/0'/0/$i",
        blockHeight: 800000,
        to: mineA,
        timestamp: utxo.time,
      ),
  ];

  @override
  List<RealmUtxoTag> getUtxoTags(int walletId) {
    final utxos = getUtxoList(walletId);
    final names = {for (final utxo in _input(walletId).utxos) ...utxo.tags};
    return [
      for (final name in names)
        RealmUtxoTag(
          name,
          walletId,
          name,
          0,
          reportNow,
          utxoIdList: [
            for (final (i, utxo) in _input(walletId).utxos.indexed)
              if (utxo.tags.contains(name)) utxos[i].utxoId,
          ],
        ),
    ];
  }

  @override
  List<RealmTransactionMemo> getAllTransactionMemos(int walletId) => const [];

  @override
  Set<String> getReplacedTransactionHashes(int walletId) => _input(walletId).replacedTxids;

  @override
  Set<String> filterOwnedAddresses(int walletId, Set<String> addresses) => reportOwnedAddresses(walletId, addresses);
}

/// 같은 계정을 두 번 넣은 지갑들. [ReportUtxo.spentBy]가 있는 출력은 그 거래가 쓰고 있는 '출금 중'으로 둔다
class _SameAccountWallets extends _Wallets {
  _SameAccountWallets(super.inputs) : super(sameAccount: true);

  @override
  List<UtxoState> getUtxoList(int walletId) => [
    for (final (i, utxo) in super.getUtxoList(walletId).indexed)
      UtxoState(
        transactionHash: utxo.transactionHash,
        index: utxo.index,
        amount: utxo.amount,
        derivationPath: utxo.derivationPath,
        blockHeight: utxo.blockHeight,
        to: utxo.to,
        timestamp: utxo.timestamp,
        status: _input(walletId).utxos[i].spentBy != null ? UtxoStatus.outgoing : UtxoStatus.unspent,
        spentByTransactionHash: _input(walletId).utxos[i].spentBy,
      ),
  ];
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  BitcoinUnit get currentUnit => BitcoinUnit.btc;

  @override
  FiatCode get selectedFiat => FiatCode.KRW;

  @override
  List<int> get walletOrder => const [1, 2];
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  int? getBitcoinPriceForFiat(FiatCode fiatCode) => 160000000;
}

/// 거래 상세와 같은 시세 저장소. 리포트는 저장된 종가를 읽기만 한다
class _Quotes extends PriceHistoryQuotes {
  @override
  int get today => utcDay(reportNow);

  @override
  HistoricalClose closeOn(FiatCode fiat, int day) =>
      day >= today
          ? const HistoricalClose(CloseStatus.awaitingClose)
          : HistoricalClose(CloseStatus.available, price: sampleClose(fiat, day));
}

/// 메모리에 종가가 아직 없는 경우
class _NoQuotes extends PriceHistoryQuotes {
  @override
  int get today => utcDay(reportNow);

  @override
  HistoricalClose closeOn(FiatCode fiat, int day) => const HistoricalClose(CloseStatus.unavailable);
}

/// 파일을 쓰거나 공유 시트를 띄우지 않고 부른 것만 적는다
class _Files extends ReportFileService {
  final csv = <String>[];
  final pdfPageCounts = <int>[];
  final shared = <String>[];
  final discarded = <String>[];
  var result = ReportShareResult.shared;

  /// 있으면 파일 쓰기가 이것을 기다린다
  Completer<void>? hold;

  @override
  Future<File> writeText(String content, String fileName) async {
    csv.add(content);
    await hold?.future;
    return File(fileName);
  }

  @override
  Future<void> discard(File file) async => discarded.add(file.path);

  @override
  Future<void> sweepExpired({DateTime? now}) async {}

  @override
  Future<File> writePdf(List<Widget> pages, ui.FlutterView view, String fileName) async {
    pdfPageCounts.add(pages.length);
    await hold?.future;
    return File(fileName);
  }

  @override
  Future<ReportShareResult> shareAndDelete(File file, String mimeType, {ui.Rect? sharePositionOrigin}) async {
    shared.add('${file.path} $mimeType');
    return result;
  }
}

/// 시세·분석·결제 어디에도 요청이 나가지 않는지 센다
class _CountingHttp extends HttpOverrides {
  int clients = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    clients++;
    return super.createHttpClient(context);
  }
}

final _shotKey = GlobalKey();

Widget _app({
  required EntitlementService? entitlement,
  required _Files files,
  List<ReportWalletInput>? wallets,
  double scale = 1,
  PriceHistoryQuotes? quotes,
  PriceHistoryFiles? priceFiles,
}) => MultiProvider(
  providers: [
    ChangeNotifierProvider<WalletProvider>.value(value: _Wallets(wallets ?? reportWallets())),
    ChangeNotifierProvider<PreferenceProvider>.value(value: _Preferences()),
    ChangeNotifierProvider<PriceProvider>.value(value: _Prices()),
    ChangeNotifierProvider<PriceHistoryQuotes>.value(value: quotes ?? _Quotes()),
    Provider<AnalyticsService>.value(value: AnalyticsService(null, true)),
    if (entitlement != null) Provider<EntitlementService>.value(value: entitlement),
  ],
  child: RepaintBoundary(
    key: _shotKey,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      // 앱 기본 테마는 다크
      theme: withThaiFontFallback(
        buildCoconutThemeData(variant: CoconutThemeVariant.dark),
        before: [cjkTestFontFamily],
      ),
      builder:
          (context, child) =>
              MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
      home: Scaffold(
        body: Builder(
          builder:
              (context) => Center(
                child: TextButton(
                  onPressed:
                      () => TransactionExportBottomSheet.open(
                        context,
                        walletId: 1,
                        fileService: files,
                        // 기본: 저장된 시세가 없는 기기(진짜 폴더를 찾는 플러그인 호출 없이 바로 끝난다)
                        priceFiles:
                            priceFiles ?? PriceHistoryFiles(directory: () async => throw StateError('no store')),
                        now: () => reportNow,
                      ),
                  child: const Text('open'),
                ),
              ),
        ),
      ),
    ),
  ),
);

void _useSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
}

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  await _settle(tester);
}

Future<void> _shot(WidgetTester tester, String name) async {
  if (_renderDir.isEmpty) return;
  await tester.runAsync(() async {
    final boundary = _shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      final file = File('$_renderDir/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
    } finally {
      image.dispose();
    }
  });
}

final _pdfRow = find.byKey(const ValueKey('tx-export-format-pdf'));
final _submit = find.byKey(const ValueKey('tx-export-submit'));
final _get = find.byKey(const ValueKey('tx-report-get'));
final _csvLink = find.byKey(const ValueKey('tx-report-csv'));

FakeEntitlementService _free() => FakeEntitlementService();
FakeEntitlementService _premium() => FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));

void main() {
  setUpAll(() async {
    for (final (family, assets) in [
      ('Pretendard', ['assets/fonts/Pretendard-Regular.ttf', 'assets/fonts/Pretendard-Bold.ttf']),
      ('SpaceGrotesk', ['assets/fonts/SpaceGrotesk-Regular.ttf', 'assets/fonts/SpaceGrotesk-Bold.ttf']),
      ('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']),
    ]) {
      final loader = FontLoader(family);
      for (final path in assets) {
        loader.addFont(rootBundle.load(path));
      }
      await loader.load();
    }
    // 태국어와 일본어를 빈 칸이 아니라 진짜 글자 폭과 높이로 그린다(macOS 글꼴이 있을 때)
    await loadThaiTestFont();
    await loadCjkTestFont();
    reportTestFontFallback = [cjkTestFontFamily, thaiTestFontFamily];
  });
  tearDownAll(() => reportTestFontFallback = const []);

  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));
  tearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  group('무료', () {
    testWidgets('PDF 줄에 Premium 알약이 있고, 지갑 기본값은 연 지갑이다', (tester) async {
      _useSize(tester, const Size(393, 852));
      final files = _Files();
      await tester.pumpWidget(_app(entitlement: _free(), files: files));
      await _openSheet(tester);

      expect(find.text(t.tx_export.title), findsOneWidget);
      expect(find.text(t.tx_export.csv_body), findsOneWidget);
      expect(find.text(t.tx_export.csv_body_premium), findsNothing);
      expect(find.descendant(of: _pdfRow, matching: find.byType(PremiumChip)), findsOneWidget);
      // 전체 기간, 일상용 지갑: 금고로 옮긴 것도 이 지갑에서는 보내기라 6건
      expect(find.text(t.tx_export.count_csv(count: 6)), findsOneWidget);

      await tester.tap(find.text(t.tx_export.all_wallets));
      await _settle(tester);
      expect(find.text(t.tx_export.count_csv(count: 7)), findsOneWidget);

      await tester.tap(find.text(t.tx_export.last_year));
      await _settle(tester);
      expect(find.text(t.tx_export.count_csv(count: 1)), findsOneWidget);
      expect(find.text('2025.01.01'), findsOneWidget);
      expect(find.text('2025.12.31'), findsOneWidget);

      // CSV 내보내기: 고른 기간과 지갑 그대로
      await tester.tap(_submit);
      await _settle(tester);
      expect(files.csv.single.split('\r\n').where((line) => line.isNotEmpty).length, 2);
      expect(files.csv.single.contains('\r\n\r\n'), isFalse, reason: '무료 CSV에는 연도별 요약이 없다');
      expect(files.shared.single, 'coconut_transactions_2025-01-01_2025-12-31.csv text/csv');
      expect(find.byType(TransactionExportBottomSheet), findsNothing, reason: '공유가 끝나면 시트를 닫는다');
    });

    testWidgets('PDF 줄 → 미리 보기 → Premium 결제 화면 → 결제가 끝나면 바로 PDF를 만든다', (tester) async {
      _useSize(tester, const Size(393, 852));
      final files = _Files();
      final entitlement = _free();
      await tester.pumpWidget(_app(entitlement: entitlement, files: files));
      await _openSheet(tester);
      await tester.tap(find.text(t.tx_export.all_wallets));
      await _settle(tester);

      await tester.tap(_pdfRow);
      await _settle(tester);
      expect(find.byType(TransactionReportPreviewScreen), findsOneWidget);
      expect(find.text(t.tx_export.preview_title), findsOneWidget);
      // 1쪽은 내 실제 숫자(전체 기간, 지갑 2개, 거래 7건)
      expect(find.byType(ReportSummaryPage), findsOneWidget);
      final page = find.byType(ReportSummaryPage);
      expect(find.descendant(of: page, matching: find.text(t.premium.name)), findsOneWidget);
      expect(find.descendant(of: page, matching: find.text(t.premium.badge)), findsNothing);
      expect(find.text(t.tx_export.report.tx_count(count: 7)), findsWidgets);
      expect(find.textContaining(t.tx_export.preview_summary(wallets: 2, count: 7)), findsOneWidget);
      // 나머지 쪽은 제목만. 기간이 두 해(2025, 2026)에 걸치면 작은 그림은 연도별 표부터다(연도별, 지갑별, 거래)
      for (final (page, title) in [
        (2, t.tx_export.report.yearly_title),
        (3, t.tx_export.report.wallets_title),
        (4, t.tx_export.report.tx_title),
      ]) {
        final tile = find.byKey(ValueKey('tx-report-section-${page - 2}'));
        expect(find.descendant(of: tile, matching: find.text(t.tx_export.preview_page(page: page))), findsOneWidget);
        expect(find.descendant(of: tile, matching: find.text(title)), findsWidgets);
        expect(find.descendant(of: tile, matching: find.byType(ImageFiltered)), findsOneWidget, reason: '흐리게');
      }
      expect(_csvLink, findsOneWidget, reason: 'CSV 링크는 늘 보인다');
      // 1쪽 그림은 화면 읽기 기능에 요약 숫자를 글로 준다. 잠긴 쪽은 쪽 번호와 제목만
      final semantics = tester.ensureSemantics();
      final summary = tester.getSemantics(find.byKey(const ValueKey('tx-report-page-1'))).label;
      expect(summary, contains(t.tx_export.report.end_holdings));
      expect(summary, contains(t.tx_export.report.net));
      expect(summary, contains(t.tx_export.report.tx_count(count: 7)));
      expect(
        tester.getSemantics(find.byKey(const ValueKey('tx-report-section-0'))).label,
        '${t.tx_export.preview_page(page: 2)}, ${t.tx_export.report.yearly_title}',
      );
      semantics.dispose();

      await tester.tap(_get);
      await _settle(tester);
      expect(find.byType(PremiumPaywallScreen), findsOneWidget);
      expect(files.pdfPageCounts, isEmpty, reason: '결제 전에는 PDF를 만들지 않는다');

      // 결제를 마치고 결제 화면이 닫히면 이어서 만든다
      entitlement.emit(const PremiumState(PremiumStatus.active));
      Navigator.of(tester.element(find.byType(PremiumPaywallScreen))).pop(true);
      await _settle(tester);
      expect(files.pdfPageCounts, [5]);
      expect(files.shared.single, 'coconut_care_plus_report_2025-06-01_2026-12-07.pdf application/pdf');
      expect(find.text(t.tx_export.preview_ready), findsOneWidget);
      expect(find.byType(ImageFiltered), findsNothing, reason: '결제 뒤에는 흐림을 걷는다');
    });

    testWidgets('결제하지 않고 돌아오면 PDF를 만들지 않고, CSV 링크로 내보낼 수 있다', (tester) async {
      _useSize(tester, const Size(393, 852));
      final files = _Files();
      await tester.pumpWidget(_app(entitlement: _free(), files: files));
      await _openSheet(tester);
      await tester.tap(_pdfRow);
      await _settle(tester);

      await tester.tap(_get);
      await _settle(tester);
      Navigator.of(tester.element(find.byType(PremiumPaywallScreen))).pop(false);
      await _settle(tester);
      expect(files.pdfPageCounts, isEmpty);
      expect(find.text(t.premium.subscription.none_title), findsNothing, reason: '결제하지 않고 닫으면 안내도 없다');
      expect(find.text(t.tx_export.preview_get), findsOneWidget);

      await tester.tap(_csvLink);
      await _settle(tester);
      expect(files.csv.length, 1);
      expect(files.shared.single, endsWith('.csv text/csv'));
    });
  });

  group('Premium', () {
    testWidgets('CSV 줄은 Premium CSV를 알리고, 파일 하나에 거래 표와 연도별 요약을 담아 공유한다', (tester) async {
      _useSize(tester, const Size(393, 852));
      final files = _Files();
      await tester.pumpWidget(_app(entitlement: _premium(), files: files));
      await _openSheet(tester);

      expect(find.text(t.tx_export.csv_body_premium), findsOneWidget);
      expect(find.text(t.tx_export.csv_body), findsNothing);
      await tester.tap(find.text(t.tx_export.all_wallets));
      await _settle(tester);
      await tester.tap(_submit);
      await _settle(tester);

      expect(files.shared.single, startsWith('coconut_care_plus_transactions_2025-06-01_'));
      expect(files.shared.single, endsWith('.csv text/csv'));
      final tables = files.csv.single.split('\r\n\r\n');
      expect(tables.length, 2);
      final rows = tables.first.split('\r\n'), years = tables.last.trimRight().split('\r\n');
      expect(rows.length, 1 + 7);
      expect(
        rows.first,
        endsWith(',${t.tx_export.csv.fee_rate},${t.tx_export.csv.basis},${t.tx_export.csv.moved(unit: 'BTC')}'),
      );
      // 시세 기준은 거래 상세와 같은 시세 저장소의 답으로 채운다
      expect(rows[1], endsWith(',2025-06-01 (UTC) · Upbit KRW-BTC,'));
      expect(rows.last, endsWith(',${t.transaction_detail_screen.fiat_value.pending},'));
      expect(years.map((line) => line.split(',').first), [t.tx_export.csv.year, '2025', '2026 (12/7까지)']);
      // 앞 11칸은 같은 시트에서 무료로 받은 CSV와 줄마다 같다
      await tester.pumpWidget(const SizedBox());
      final freeFiles = _Files();
      await tester.pumpWidget(_app(entitlement: _free(), files: freeFiles));
      await _openSheet(tester);
      await tester.tap(find.text(t.tx_export.all_wallets));
      await _settle(tester);
      await tester.tap(_submit);
      await _settle(tester);
      final free = freeFiles.csv.single.trimRight().split('\r\n');
      expect(free.length, rows.length);
      for (final (i, line) in free.indexed) {
        // 무료 CSV의 맨 뒤 칸(옮긴 양)은 Premium에서도 맨 뒤라서 앞 11칸과 마지막 칸을 따로 본다
        final cut = line.lastIndexOf(',');
        expect(rows[i], startsWith('${line.substring(0, cut)},'));
        expect(rows[i], endsWith(line.substring(cut)));
      }
    });

    for (final (locale, size, scale) in [
      (AppLocale.ko, const Size(393, 852), 1.0),
      (AppLocale.ko, const Size(320, 568), 2.0),
      (AppLocale.en, const Size(393, 852), 1.0),
      (AppLocale.en, const Size(320, 568), 2.0),
    ]) {
      final tag = '${locale.languageCode}-${size.width.toInt()}x${scale.toStringAsFixed(1)}';
      testWidgets('거래 없이 보유만 한 해: Premium CSV는 연도별 요약만으로 내보내고, 무료 CSV와 PDF는 그대로 꺼져 있다 $tag', (tester) async {
        _useSize(tester, size);
        LocaleSettings.setLocaleSync(locale);
        debugDisableShadows = false;
        List<ReportWalletInput> wallets() => [
          ReportWalletInput(
            id: 1,
            name: '금고',
            kind: '보기 전용',
            transactions: [reportTx('old', DateTime(2024, 5, 1, 9), TransactionType.received, 1000000)],
          ),
        ];
        final e = t.tx_export;

        final files = _Files();
        await tester.pumpWidget(_app(entitlement: _premium(), files: files, wallets: wallets(), scale: scale));
        await _openSheet(tester);
        await tester.tap(find.text(e.last_year));
        await _settle(tester);
        final note = tester.renderObject<RenderParagraph>(find.text(e.count_csv_summary_only));
        expect(note.didExceedMaxLines, isFalse);
        expect(note.size.width, lessThanOrEqualTo(size.width - 40));
        expect(find.text(e.empty), findsNothing);
        final view = Offset.zero & size;
        expect(view.contains(tester.getRect(_submit).topLeft), isTrue);
        expect(view.contains(tester.getRect(_submit).bottomRight), isTrue);
        expect(tester.takeException(), isNull);
        await _shot(tester, 'sheet-premium-summary-only-$tag');

        // PDF를 고르면 지금처럼 내보낼 거래가 없다
        await tester.ensureVisible(_pdfRow);
        await tester.tap(_pdfRow);
        await _settle(tester);
        expect(find.text(e.empty), findsOneWidget);
        await tester.tap(_submit);
        await _settle(tester);
        expect(files.shared, isEmpty);

        await tester.ensureVisible(find.byKey(const ValueKey('tx-export-format-csv')));
        await tester.tap(find.byKey(const ValueKey('tx-export-format-csv')));
        await _settle(tester);
        await tester.tap(_submit);
        await _settle(tester);
        expect(files.shared.single, 'coconut_care_plus_transactions_2025-01-01_2025-12-31.csv text/csv');
        final tables = files.csv.single.split('\r\n\r\n');
        expect(tables.first.split('\r\n').length, 1, reason: '거래 표는 머리글뿐');
        expect(
          tables.last.trimRight().split('\r\n').last,
          startsWith('2025,0.00000000,0,0.00000000,0,0.00000000,0,0.01000000,'),
        );

        // 무료: 버튼이 꺼져 있고 아무것도 만들지 않는다
        await tester.pumpWidget(const SizedBox());
        final freeFiles = _Files();
        await tester.pumpWidget(_app(entitlement: _free(), files: freeFiles, wallets: wallets(), scale: scale));
        await _openSheet(tester);
        await tester.tap(find.text(e.last_year));
        await _settle(tester);
        expect(find.text(e.empty), findsOneWidget);
        expect(find.text(e.count_csv_summary_only), findsNothing);
        await tester.tap(_submit);
        await _settle(tester);
        expect(freeFiles.csv, isEmpty);
        expect(freeFiles.shared, isEmpty);
        await tester.pumpWidget(const SizedBox());
        debugDisableShadows = true;
      });
    }

    testWidgets('메모리 시세가 비어 있어도 저장소가 기록 없음이라고 아는 날은 시세 기준에 그렇게 적는다', (tester) async {
      _useSize(tester, const Size(393, 852));
      final directory = (await tester.runAsync(() => Directory.systemTemp.createTemp('stored_prices')))!;
      addTearDown(() => directory.deleteSync(recursive: true));
      final priceFiles = PriceHistoryFiles(directory: () async => directory);
      // 1월 9~11일을 조회했고 10일 종가만 없다
      final day = utcDay(DateTime(2026, 1, 10, 9));
      await tester.runAsync(
        () => priceFiles.write(
          (source: HistorySource.upbit, fiat: FiatCode.KRW),
          DailySeries(day - 1, day + 1, {day - 1: 100000000, day + 1: 100000000}),
          () => true,
        ),
      );
      final files = _Files();
      await tester.pumpWidget(_app(entitlement: _premium(), files: files, quotes: _NoQuotes(), priceFiles: priceFiles));
      await _openSheet(tester);
      await tester.tap(_submit);
      for (var i = 0; i < 20 && files.csv.isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
      await _settle(tester);
      final rows = files.csv.single.split('\r\n');
      final labels = t.transaction_detail_screen.fiat_value;
      expect(rows[1], contains(',a1,'));
      expect(rows[1], endsWith(',${labels.no_record},'));
      // 저장소도 모르는 날은 그대로 불러오지 못했어요
      expect(rows[2], endsWith(',${labels.unavailable},'));
    });

    testWidgets('Premium이 켜지고 꺼지면 열려 있는 시트의 CSV도 바로 바뀐다(만료는 무료 CSV)', (tester) async {
      _useSize(tester, const Size(393, 852));
      final files = _Files()..result = ReportShareResult.dismissed;
      final entitlement = _free();
      await tester.pumpWidget(_app(entitlement: entitlement, files: files));
      await _openSheet(tester);

      Future<String> export() async {
        await tester.tap(_submit);
        await _settle(tester);
        return files.csv.last;
      }

      final free = await export();
      expect(free.contains('\r\n\r\n'), isFalse);
      expect(free.split('\r\n').first.split(',').length, 12);
      expect(files.shared.last, startsWith('coconut_transactions_2026'));

      entitlement.emit(const PremiumState(PremiumStatus.active));
      await _settle(tester);
      expect(find.text(t.tx_export.csv_body_premium), findsOneWidget);
      final premium = await export();
      final freeHeader = free.trimRight().split('\r\n').first;
      expect(premium, startsWith(freeHeader.substring(0, freeHeader.lastIndexOf(','))));
      expect(premium.split('\r\n\r\n').length, 2);
      expect(files.shared.last, startsWith('coconut_care_plus_transactions_'));

      for (final status in [
        PremiumStatus.expired,
        PremiumStatus.none,
        PremiumStatus.verifying,
        PremiumStatus.pending,
      ]) {
        entitlement.emit(PremiumState(status));
        await _settle(tester);
        expect(find.text(t.tx_export.csv_body), findsOneWidget, reason: '$status');
        expect(await export(), free, reason: '$status');
        expect(files.shared.last, startsWith('coconut_transactions_2026'), reason: '$status');
      }
    });

    testWidgets('PDF 줄을 고르고 내보내면 미리 보기 없이 바로 만든다', (tester) async {
      _useSize(tester, const Size(393, 852));
      final files = _Files();
      await tester.pumpWidget(_app(entitlement: _premium(), files: files));
      await _openSheet(tester);

      expect(find.descendant(of: _pdfRow, matching: find.byType(PremiumChip)), findsNothing);
      expect(find.descendant(of: _pdfRow, matching: find.byType(PremiumMark)), findsNothing);
      await tester.tap(_pdfRow);
      await _settle(tester);
      expect(find.byType(TransactionReportPreviewScreen), findsNothing);
      expect(find.text(t.tx_export.count_pdf(count: 6)), findsOneWidget);

      await tester.tap(_submit);
      await _settle(tester);
      expect(files.pdfPageCounts, [4]);
      expect(files.shared.single, endsWith('.pdf application/pdf'));
      expect(find.byType(PremiumPaywallScreen), findsNothing);
      expect(find.byType(TransactionExportBottomSheet), findsNothing);
    });

    testWidgets('확인 중에는 내보내기 PDF 행에만 기능 배지가 남고 누르면 미리 보기가 열린다', (tester) async {
      _useSize(tester, const Size(393, 852));
      final service = _free();
      await tester.pumpWidget(_app(entitlement: service, files: _Files()));
      await _openSheet(tester);
      for (final preview in [false, true]) {
        final surface = preview ? find.byType(TransactionReportPreviewScreen) : _pdfRow;
        if (preview) {
          service.emit(const PremiumState(PremiumStatus.none));
          await _settle(tester);
          await tester.tap(_pdfRow);
          await _settle(tester);
        }
        final chip = find.descendant(of: surface, matching: find.byType(PremiumChip));
        for (final status in PremiumStatus.values) {
          service.emit(PremiumState(status));
          await _settle(tester);
          expect(surface, findsOneWidget);
          final hidden = status == PremiumStatus.active || (preview && status == PremiumStatus.verifying);
          expect(chip, hidden ? findsNothing : findsOneWidget, reason: status.name);
          if (!preview && (status == PremiumStatus.pending || status == PremiumStatus.verifying)) {
            final radio = find.descendant(
              of: _pdfRow,
              matching: find.byWidgetPredicate(
                (w) => w is AnimatedContainer && (w.decoration as BoxDecoration?)?.shape == BoxShape.circle,
              ),
            );
            expect(radio, findsNothing);
            await tester.tap(_pdfRow);
            await _settle(tester);
            final screen = find.byType(TransactionReportPreviewScreen);
            expect(screen, findsOneWidget);
            expect(
              find.descendant(of: screen, matching: find.byType(PremiumChip)),
              status == PremiumStatus.verifying ? findsNothing : findsOneWidget,
            );
            Navigator.of(tester.element(screen)).pop();
            await _settle(tester);
          }
        }
        await service.setDebugOverride(true);
        await _settle(tester);
        expect(chip, findsNothing);
        await service.setDebugOverride(false);
      }
    });

    testWidgets('PDF 공유를 마치면 위에 열린 소개를 유지하고 내보내기 시트만 닫는다', (tester) async {
      _useSize(tester, const Size(393, 852));
      final files = _Files()..hold = Completer<void>();
      await tester.pumpWidget(_app(entitlement: _premium(), files: files));
      await _openSheet(tester);
      await tester.tap(_pdfRow);
      await _settle(tester);
      await tester.tap(_submit);
      await _settle(tester);
      expect(files.pdfPageCounts, isNotEmpty);
      unawaited(PremiumSubscriberIntroScreen.open(tester.element(_pdfRow), source: PaywallSource.report));
      await _settle(tester);
      files.hold!.complete();
      await _settle(tester);
      expect(files.shared, hasLength(1));
      expect(find.byType(PremiumSubscriberIntroScreen), findsOneWidget);
      expect(find.byType(TransactionExportBottomSheet, skipOffstage: false), findsNothing);
    });

    testWidgets('공유를 취소하면 시트가 남고, 거래가 없는 기간은 내보낼 수 없다', (tester) async {
      _useSize(tester, const Size(393, 852));
      final files = _Files()..result = ReportShareResult.dismissed;
      await tester.pumpWidget(_app(entitlement: _premium(), files: files, wallets: [reportWallets().first]));
      await _openSheet(tester);
      // 지갑이 하나면 지갑 고르기를 보이지 않는다
      expect(find.text(t.tx_export.all_wallets), findsNothing);

      await tester.tap(_submit);
      await _settle(tester);
      expect(files.shared.length, 1);
      expect(find.byType(TransactionExportBottomSheet), findsOneWidget);

      await tester.tap(find.text(t.tx_export.last_year));
      await _settle(tester);
      expect(find.text(t.tx_export.empty), findsOneWidget);
      await tester.tap(_submit);
      await _settle(tester);
      expect(files.shared.length, 1, reason: '거래가 없으면 버튼이 꺼져 있다');
    });
  });

  testWidgets('라벨을 고르면 기간은 흐려지고, 내보낼 메모가 없으면 알려 준다', (tester) async {
    _useSize(tester, const Size(393, 852));
    final files = _Files();
    // 메모도 태그도 없는 지갑
    await tester.pumpWidget(_app(entitlement: _free(), files: files, wallets: [reportWallets().last]));
    await _openSheet(tester);

    await tester.tap(find.byKey(const ValueKey('tx-export-format-labels')));
    await _settle(tester);
    expect(find.text(t.tx_export.count_labels), findsOneWidget);
    final period = find.ancestor(of: find.text(t.tx_export.this_year), matching: find.byType(IgnorePointer)).first;
    expect(tester.widget<IgnorePointer>(period).ignoring, isTrue);

    await tester.tap(_submit);
    await _settle(tester);
    expect(find.text(t.label_export_screen.no_labels_to_export), findsOneWidget);
    expect(files.shared, isEmpty);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('학습용(regtest): PDF 줄이 없고 CSV와 라벨은 그대로다', (tester) async {
    _useSize(tester, const Size(393, 852));
    final entitlement = (await m14Entitlement(tester, NetworkType.regtest)).service;
    final files = _Files();
    await tester.pumpWidget(_app(entitlement: entitlement, files: files));
    await _openSheet(tester);

    expect(_pdfRow, findsNothing);
    expect(find.byKey(const ValueKey('tx-export-format-csv')), findsOneWidget);
    expect(find.byKey(const ValueKey('tx-export-format-labels')), findsOneWidget);
    expectNoPremiumCopy();

    expect(find.text(t.tx_export.csv_body), findsOneWidget);
    await tester.tap(_submit);
    await _settle(tester);
    // 학습용에는 Premium이 없어 무료 CSV만 받는다
    expect(files.csv.single.contains('\r\n\r\n'), isFalse);
    expect(files.csv.single.split('\r\n').first.split(',').length, 12);
    expect(files.shared.single, startsWith('coconut_transactions_2026'));
  }, skip: m14Qa);

  group('실제 글꼴 배치', () {
    // 7개 언어 모두(태국어처럼 글자가 높은 언어, 독일어처럼 긴 언어 포함)
    for (final locale in AppLocale.values) {
      for (final (size, scale) in [(const Size(393, 852), 1.0), (const Size(320, 568), 2.0)]) {
        final tag = '${locale.languageCode}-${size.width.toInt()}x${scale.toStringAsFixed(1)}';

        testWidgets('시트(무료와 Premium)와 미리 보기 $tag', (tester) async {
          _useSize(tester, size);
          LocaleSettings.setLocaleSync(locale);
          final small = scale > 1;
          // 스크린샷에 그림자가 검은 덩어리로 찍히지 않게. 시험이 끝나기 전에 되돌린다
          debugDisableShadows = false;

          for (final premium in [false, true]) {
            final files = _Files();
            final entitlement = premium ? _premium() : _free();
            await tester.pumpWidget(
              _app(entitlement: entitlement, files: files, scale: scale, wallets: sampleWallets()),
            );
            await _openSheet(tester);
            expect(find.text(premium ? t.tx_export.csv_body_premium : t.tx_export.csv_body), findsOneWidget);
            // 제목은 잘리지 않는다
            final title = tester.renderObject<RenderParagraph>(find.text(t.tx_export.title));
            expect(title.didExceedMaxLines, isFalse);
            expect(title.size.width, lessThanOrEqualTo(size.width - 40));
            await tester.ensureVisible(find.text(t.tx_export.all_wallets));
            await tester.pump();
            await tester.tap(find.text(t.tx_export.all_wallets));
            await _settle(tester);
            if (premium) {
              await tester.ensureVisible(_pdfRow);
              await tester.tap(_pdfRow);
              await _settle(tester);
            }
            expect(tester.takeException(), isNull);

            // 내보내기 버튼은 스크롤 없이 보이고, 긴 내용은 시트 안에서 스크롤된다
            final view = Offset.zero & size;
            expect(view.contains(tester.getRect(_submit).topLeft), isTrue);
            expect(view.contains(tester.getRect(_submit).bottomRight), isTrue);
            final scroll = tester.state<ScrollableState>(
              find.descendant(of: find.byType(TransactionExportBottomSheet), matching: find.byType(Scrollable)).first,
            );
            if (small) expect(scroll.position.maxScrollExtent, greaterThan(0), reason: '320dp × 2.0에서는 스크롤');
            await _shot(tester, 'sheet-${premium ? 'premium' : 'free'}-$tag');

            // 스크롤해 PDF 줄까지 가서 실제로 누를 수 있다
            await tester.ensureVisible(_pdfRow);
            await _settle(tester);
            expect(tester.getRect(_pdfRow).bottom, lessThanOrEqualTo(tester.getRect(_submit).top));
            if (small) await _shot(tester, 'sheet-${premium ? 'premium' : 'free'}-$tag-scrolled');

            if (!premium) {
              await tester.tap(_pdfRow);
              await _settle(tester);
              expect(tester.takeException(), isNull);
              expect(find.byType(TransactionReportPreviewScreen), findsOneWidget);
              // Premium CSV 안내 한 줄: 잘리지 않고 화면 폭 안에 있다
              final note = tester.renderObject<RenderParagraph>(find.text(t.tx_export.preview_premium_csv));
              expect(note.didExceedMaxLines, isFalse);
              expect(note.size.width, lessThanOrEqualTo(size.width - 40));
              // 받기 버튼과 CSV 링크는 스크롤 없이 보인다
              for (final finder in [_get, _csvLink]) {
                expect(view.contains(tester.getRect(finder).topLeft), isTrue);
                expect(view.contains(tester.getRect(finder).bottomRight), isTrue);
              }
              final previewScroll = tester.state<ScrollableState>(
                find
                    .descendant(of: find.byType(TransactionReportPreviewScreen), matching: find.byType(Scrollable))
                    .first,
              );
              if (small) expect(previewScroll.position.maxScrollExtent, greaterThan(0));
              await _shot(tester, 'preview-$tag');
              await tester.tap(_csvLink);
              await _settle(tester);
              expect(files.csv.length, 1);
            }
            await tester.pumpWidget(const SizedBox());
          }
          debugDisableShadows = true;
        });
      }
    }
  });

  group('리포트에서 결제한 뒤 완료 화면의 PDF 안내', () {
    final hint = find.byKey(const Key('premium-result-report-hint'));
    final rescueHint = find.byKey(const Key('premium-result-rescue-hint'));
    final confirm = find.byKey(const Key('safety-result-button'));

    for (final locale in AppLocale.values) {
      for (final (size, scale) in [(const Size(393, 852), 1.0), (const Size(320, 568), 2.0)]) {
        final tag = '${locale.languageCode}-${size.width.toInt()}x${scale.toStringAsFixed(1)}';

        testWidgets('안내가 확인 버튼에 가리지 않고, 확인을 누르면 PDF를 만들어 공유한다 $tag', (tester) async {
          _useSize(tester, size);
          LocaleSettings.setLocaleSync(locale);
          final files = _Files();
          final entitlement = _free();
          await tester.pumpWidget(_app(entitlement: entitlement, files: files, scale: scale));
          await _openSheet(tester);
          await tester.ensureVisible(_pdfRow);
          await tester.tap(_pdfRow);
          await _settle(tester);
          await tester.tap(_get);
          await _settle(tester);
          expect(find.byType(PremiumPaywallScreen), findsOneWidget);

          // 구매, 복원, 권한 확인, 승인 모두 권한이 켜지는 이 한 길로 성공 화면이 뜬다
          entitlement.emit(const PremiumState(PremiumStatus.active));
          await _settle(tester);
          await _settle(tester);
          expect(find.byKey(const Key('premium-result-purchased')), findsOneWidget);
          // 체크 그림을 불러와 다 그릴 때까지
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
          await _settle(tester);
          await _settle(tester);
          expect(tester.widget<Text>(hint).data!.replaceAll('\u2060', ''), t.premium.purchased.report_hint);
          expect(files.pdfPageCounts, isEmpty, reason: '확인을 누르기 전에는 만들지 않는다');
          // 버튼 이름이 곧 다음 할 일이다: "PDF 리포트 만들기"
          expect(
            find.descendant(
              of: confirm,
              matching: find.byWidgetPredicate(
                (w) => w is Text && (w.data ?? '').replaceAll('\u2060', '') == t.premium.purchased.report_button,
              ),
            ),
            findsOneWidget,
          );

          final scroll =
              tester
                  .state<ScrollableState>(
                    find.descendant(of: find.byType(SafetyResultPage), matching: find.byType(Scrollable)).first,
                  )
                  .position;
          final view = Offset.zero & size;
          if (scale == 1) {
            // 기본 글자 크기에서는 스크롤 없이 두 안내가 다 보인다
            expect(scroll.maxScrollExtent, 0);
            expect(view.contains(tester.getRect(hint).topLeft), isTrue);
          }
          await _shot(tester, 'purchased-report-$tag');
          scroll.jumpTo(scroll.maxScrollExtent);
          await tester.pump();
          for (final line in [hint, rescueHint]) {
            final rect = tester.getRect(line);
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(size.width));
            expect(rect.bottom, lessThanOrEqualTo(tester.getRect(confirm).top));
          }
          expect(view.contains(tester.getRect(confirm).topLeft), isTrue);
          expect(view.contains(tester.getRect(confirm).bottomRight), isTrue);
          expect(tester.takeException(), isNull);
          if (scale > 1) await _shot(tester, 'purchased-report-$tag-scrolled');

          await tester.tap(confirm);
          await _settle(tester);
          await _settle(tester);
          expect(files.pdfPageCounts, [4]);
          expect(files.shared.single, endsWith('.pdf application/pdf'));
        });
      }
    }
  });

  group('완료 화면에서 확인을 눌렀는데 PDF를 만들 수 없으면 조용히 끝나지 않는다', () {
    final confirm = find.byKey(const Key('safety-result-button'));

    /// 미리 보기 → 결제 화면 → 권한이 켜져 완료 화면이 뜬 데까지
    Future<void> openPurchased(WidgetTester tester, FakeEntitlementService entitlement) async {
      await _openSheet(tester);
      await tester.tap(_pdfRow);
      await _settle(tester);
      await tester.tap(_get);
      await _settle(tester);
      entitlement.emit(const PremiumState(PremiumStatus.active));
      await _settle(tester);
      await _settle(tester);
      expect(find.byKey(const Key('premium-result-purchased')), findsOneWidget);
    }

    testWidgets('결제하는 사이 내보낼 거래가 없어지면 내보낼 거래가 없다고 알린다', (tester) async {
      _useSize(tester, const Size(393, 852));
      final files = _Files();
      final entitlement = _free();
      final transactions = [...reportWallets().first.transactions];
      final input = ReportWalletInput(id: 1, name: '지갑', kind: 'k', transactions: transactions);
      await tester.pumpWidget(_app(entitlement: entitlement, files: files, wallets: [input]));
      await openPurchased(tester, entitlement);

      transactions.clear();
      await tester.tap(confirm);
      await _settle(tester);
      await _settle(tester);
      expect(files.pdfPageCounts, isEmpty);
      expect(find.text(t.tx_export.empty), findsOneWidget);
      await _shot(tester, 'purchased-report-nothing-left');
      await tester.pump(const Duration(seconds: 4)); // 토스트가 사라질 때까지
      await _settle(tester);
    });

    for (final (status, message) in [
      (PremiumStatus.expired, () => t.premium.subscription.expired_title),
      (PremiumStatus.none, () => t.premium.subscription.none_title),
    ]) {
      testWidgets('완료 화면을 보는 사이 Premium이 꺼지면(${status.name}) 사실대로 알린다', (tester) async {
        _useSize(tester, const Size(393, 852));
        final files = _Files();
        final entitlement = _free();
        await tester.pumpWidget(_app(entitlement: entitlement, files: files));
        await openPurchased(tester, entitlement);

        entitlement.emit(PremiumState(status));
        await tester.tap(confirm);
        await _settle(tester);
        await _settle(tester);
        expect(find.byType(PremiumPaywallScreen), findsNothing);
        expect(files.pdfPageCounts, isEmpty);
        expect(find.text(message()), findsOneWidget);
        if (status == PremiumStatus.expired) await _shot(tester, 'purchased-report-premium-off');
        await tester.pump(const Duration(seconds: 4));
        await _settle(tester);
      });
    }
  });

  group('리뷰 반영', () {
    TransactionExportViewModel viewModel(
      _Wallets wallets,
      _Files files, {
      int? walletId,
      void Function(Set<int>)? onSafety,
      FakeEntitlementService? entitlement,
    }) {
      final vm = TransactionExportViewModel(
        walletProvider: wallets,
        preferenceProvider: _Preferences(),
        priceProvider: _Prices(),
        entitlement: entitlement ?? _premium(),
        safety: (ids) {
          onSafety?.call(ids);
          return sampleSafety;
        },
        closeOn: sampleClose,
        currentBlockHeight: () => 800009,
        initialWalletId: walletId,
        fileService: files,
        now: () => reportNow,
      );
      addTearDown(vm.dispose);
      return vm;
    }

    testWidgets('PDF의 안전 쪽은 고른 지갑만 본다. 사라진 지갑으로 열면 다른 지갑으로 넓히지 않는다', (tester) async {
      final files = _Files();
      final asked = <Set<int>>[];
      final one = viewModel(_Wallets(reportWallets()), files, walletId: 1, onSafety: asked.add);
      await one.exportPdf(tester.view);
      expect(asked, [
        {1},
      ]);

      final gone = viewModel(_Wallets(reportWallets()), files, walletId: 99);
      expect(gone.selectedWalletIds, isEmpty);
      expect(gone.report.rows, isEmpty);
      expect(await gone.exportCsv(), TransactionExportOutcome.nothingToExport);
    });

    testWidgets('안전 값은 고르지 않은 지갑의 이름과 점검 결과를 싣지 않는다', (tester) async {
      final wallets = _Wallets(reportWallets());
      final safety = SafetyProvider.fixed(
        WalletHealthReport(
          status: WalletHealthStatus.scored,
          score: 80,
          evaluatedAt: reportNow,
          reviewItems: const [SafetyCheckResult(SafetyCheckId.mnemonicBackup, SafetyOutcome.failed, walletId: 2)],
          allGoodItems: const [
            SafetyCheckResult(SafetyCheckId.appLock, SafetyOutcome.passed),
            SafetyCheckResult(SafetyCheckId.mnemonicBackup, SafetyOutcome.passed, walletId: 1),
          ],
        ),
        state: SafetyState(
          rescue: {
            1: (destination: RescueDestination(address: 'bc1q', setAt: reportNow), draft: null),
            2: (destination: RescueDestination(address: 'bc1q', setAt: reportNow), draft: null),
          },
        ),
      );
      late ReportSafety onlyFirst, both;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<WalletProvider>.value(value: wallets),
            ChangeNotifierProvider<SafetyProvider>.value(value: safety),
          ],
          child: Builder(
            builder: (context) {
              onlyFirst = reportSafetyOf(context, {1});
              both = reportSafetyOf(context, {1, 2});
              return const SizedBox();
            },
          ),
        ),
      );
      final backup = safetyCheckName(SafetyCheckId.mnemonicBackup);
      expect(onlyFirst.checks, [
        (name: safetyCheckName(SafetyCheckId.appLock), passed: true),
        (name: '$backup (일상용)', passed: true),
      ]);
      expect(onlyFirst.checks.any((check) => check.name.contains('금고')), isFalse);
      expect(onlyFirst.rescueDestinationCount, 1);
      expect(both.checks.first, (name: '$backup (금고)', passed: false));
      expect(both.rescueDestinationCount, 2);
    });

    testWidgets('컨펌 수는 노드가 아는 블록 높이로 채운다', (tester) async {
      final files = _Files();
      await viewModel(_Wallets(reportWallets()), files, walletId: 1, entitlement: _free()).exportCsv();
      expect(files.csv.single.split('\r\n')[1], endsWith(',a1,10,'));
      // Premium CSV에서도 같은 칸에 같은 값이 들어간다
      await viewModel(_Wallets(reportWallets()), files, walletId: 1).exportCsv();
      expect(files.csv.last.split('\r\n')[1], contains(',a1,10,'));
    });

    testWidgets('파일은 화면에 보이던 값이 아니라 만드는 순간의 거래로 만든다', (tester) async {
      final files = _Files();
      final wallets = _Wallets(reportWallets());
      final vm = viewModel(wallets, files, walletId: 1);
      expect(vm.report.rows.length, 6);
      // 시트를 연 뒤 동기화로 거래가 하나 더 들어왔다
      wallets.inputs.first.transactions.add(reportTx('late', DateTime(2026, 6, 1, 9), TransactionType.received, 12345));
      await vm.exportCsv();
      expect(files.csv.single, contains(',late,'));
      expect(vm.report.rows.length, 7);
    });

    testWidgets('라벨은 임시 파일로 공유하고, 백업 기록은 공유했을 때만 남긴다', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await SharedPrefsRepository().init();
      Future<bool> recorded() async {
        await tester.pump();
        return SafetyStore(SharedPrefsRepository()).load().metadataExport != null;
      }

      final files = _Files()..result = ReportShareResult.dismissed;
      final vm = viewModel(_Wallets(reportWallets()), files);
      expect(await vm.exportLabels(), TransactionExportOutcome.dismissed);
      expect(files.shared.single, 'coconut-labels.jsonl application/jsonl');
      expect(files.csv.single, contains('"type":"output"'));
      expect(await recorded(), isFalse, reason: '취소한 공유는 백업으로 치지 않는다');

      // 플랫폼이 공유됐는지 알려 주지 않으면 화면은 끝난 것으로 다루지만 백업으로 치지 않는다
      files.result = ReportShareResult.unconfirmed;
      expect(await vm.exportLabels(), TransactionExportOutcome.shared);
      expect(await recorded(), isFalse);

      files.result = ReportShareResult.shared;
      expect(await vm.exportLabels(), TransactionExportOutcome.shared);
      expect(await recorded(), isTrue);
    });

    // 결과를 모르는 전송의 입력은 그 거래가 기록되기 전까지 기록 잔액에서 빠지지 않았으므로 '출금 중'으로 세지 않는다.
    // 그래야 가장 최근까지 동기화한 지갑의 UTXO 목록이 합 검사를 통과해 쓰인다
    test('an input of a send whose result is unknown is not taken as spending when picking the UTXO list', () {
      final deposit = reportTx('in', DateTime(2026, 1, 10, 9), TransactionType.received, 1000000);
      ReportWalletInput copy(int id, ReportUtxo utxo) =>
          ReportWalletInput(id: id, name: '$id', kind: 'k', transactions: [deposit], utxos: [utxo]);
      final vm = TransactionExportViewModel(
        walletProvider: _SameAccountWallets([
          copy(1, ReportUtxo(amount: 1000000, time: DateTime(2026, 1, 10, 9), tags: const ['보관'], spentBy: 'e' * 64)),
          copy(2, ReportUtxo(amount: 1000000, time: DateTime(2026, 1, 10, 9))),
        ]),
        preferenceProvider: _Preferences(),
        priceProvider: _Prices(),
        entitlement: _premium(),
        safety: (_) => sampleSafety,
        closeOn: sampleClose,
        now: () => reportNow,
      );
      addTearDown(vm.dispose);

      final section = vm.report.wallets.single;
      expect(section.utxoCount, 1);
      expect(section.byTag.map((g) => g.label), ['보관']);
    });

    // 기록된 승인 대기 지출이 쓰는 출력은 그대로 '출금 중'으로 빼고 맞춰 본다
    test('an input of a recorded pending send is still taken as spending when picking the UTXO list', () {
      final deposit = reportTx('in', DateTime(2026, 1, 10, 9), TransactionType.received, 1000000);
      final spend = reportTx('out', DateTime(2026, 2, 1, 9), TransactionType.sent, -1000000, blockHeight: 0);
      ReportWalletInput copy(int id, List<ReportUtxo> utxos) =>
          ReportWalletInput(id: id, name: '$id', kind: 'k', transactions: [deposit, spend], utxos: utxos);
      final vm = TransactionExportViewModel(
        walletProvider: _SameAccountWallets([
          copy(1, [ReportUtxo(amount: 1000000, time: DateTime(2026, 1, 10, 9), spentBy: 'out')]),
          copy(2, const []),
        ]),
        preferenceProvider: _Preferences(),
        priceProvider: _Prices(),
        entitlement: _premium(),
        safety: (_) => sampleSafety,
        closeOn: sampleClose,
        now: () => reportNow,
      );
      addTearDown(vm.dispose);

      expect(vm.report.wallets.single.utxoCount, 1);
    });

    // 보낸 사본의 출력이 옛 지출 old를 가리켜도, 다른 사본만 아는 대체 거래 new가 그 출력을 쓰면 빼고 맞춰 본다
    test('an input replaced by a send only the other copy knows is still taken as spending', () {
      final deposits = [
        reportTx('in1', DateTime(2026, 1, 10, 9), TransactionType.received, 1000000),
        reportTx('in2', DateTime(2026, 1, 11, 9), TransactionType.received, 500000),
      ];
      TransactionRecord spend(String txid, DateTime time) => TransactionRecord(
        txid,
        time,
        0,
        TransactionType.sent,
        null,
        -1000000,
        1000,
        [TransactionAddress(mineA, 1000000, outpoint: (txid: '1f'.padLeft(64, '0'), vout: 0))],
        const [],
        141,
        time,
      );
      final vm = TransactionExportViewModel(
        walletProvider: _SameAccountWallets([
          ReportWalletInput(
            id: 1,
            name: '1',
            kind: 'k',
            transactions: [...deposits, spend('old', DateTime(2026, 2, 1, 9))],
            utxos: [
              ReportUtxo(amount: 1000000, time: DateTime(2026, 1, 10, 9), spentBy: 'old'),
              ReportUtxo(amount: 500000, time: DateTime(2026, 1, 11, 9), tags: const ['남은 코인']),
            ],
          ),
          ReportWalletInput(
            id: 2,
            name: '2',
            kind: 'k',
            transactions: [...deposits, spend('new', DateTime(2026, 2, 1, 10))],
            replacedTxids: const {'old'},
            utxos: [ReportUtxo(amount: 500000, time: DateTime(2026, 1, 11, 9))],
          ),
        ]),
        preferenceProvider: _Preferences(),
        priceProvider: _Prices(),
        entitlement: _premium(),
        safety: (_) => sampleSafety,
        closeOn: sampleClose,
        now: () => reportNow,
      );
      addTearDown(vm.dispose);

      expect(vm.report.wallets.single.byTag.map((g) => g.label), ['남은 코인']);
    });

    testWidgets('파일을 만드는 사이 시트가 닫히면 공유하지 않고 지운다', (tester) async {
      final files = _Files()..hold = Completer<void>();
      final vm = TransactionExportViewModel(
        walletProvider: _Wallets(reportWallets()),
        preferenceProvider: _Preferences(),
        priceProvider: _Prices(),
        entitlement: _premium(),
        safety: (_) => sampleSafety,
        closeOn: sampleClose,
        fileService: files,
        now: () => reportNow,
      );
      final pending = vm.exportCsv();
      await tester.pump();
      vm.dispose();
      files.hold!.complete();
      expect(await pending, TransactionExportOutcome.dismissed);
      expect(files.shared, isEmpty);
      expect(files.discarded.length, 1);
    });

    testWidgets('신규 무료 지갑은 정기 동기화로 받은 종가를 CSV에 쓰고, 내보내기는 시세를 요청하지 않는다', (tester) async {
      _useSize(tester, const Size(393, 852));
      final market = HistoryFixture(clock: reportNow);
      final firstPage = Completer<List<Object>>();
      market.reply = (_) {
        market.reply = market.dataFor;
        return firstPage.future;
      };
      final entitlement = _free();
      final schedule = PriceHistorySchedule(_Preferences(), mainnet: true, store: market.store, now: () => market.now);
      final files = _Files();
      try {
        schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pumpWidget(_app(entitlement: entitlement, files: files, quotes: schedule.quotes));
        await _settle(tester);
        expect(market.requests, hasLength(1), reason: '빈 시세 캐시에서도 앱 시작 때 동기화한다');
        final first = market.requests.single;

        await _openSheet(tester);
        await tester.tap(_submit);
        await _settle(tester);
        expect(files.csv.single.split('\r\n')[1], contains(',0.01000000,,–,'));
        expect(market.requests, [first]);

        firstPage.complete(market.dataFor(first));
        await _settle(tester);
        final scheduled = List.of(market.requests);
        expect(scheduled.length, greaterThan(1));
        await _openSheet(tester);
        await tester.tap(_submit);
        await _settle(tester);
        expect(files.csv.last.split('\r\n')[1], contains(',0.01000000,,1234000,'));
        expect(market.requests, scheduled);
      } finally {
        await tester.pumpWidget(const SizedBox());
        schedule.dispose();
        entitlement.dispose();
      }
    });

    testWidgets('무료 CSV도 이 기기에 저장된 시세가 있으면 당시 가치를 채우고, 없으면 –와 안내 줄을 넣는다', (tester) async {
      _useSize(tester, const Size(393, 852));
      final http = _CountingHttp();
      final previousHttp = HttpOverrides.current;
      HttpOverrides.global = http;
      addTearDown(() => HttpOverrides.global = previousHttp);
      final directory = (await tester.runAsync(() => Directory.systemTemp.createTemp('stored_prices')))!;
      addTearDown(() => directory.deleteSync(recursive: true));
      final priceFiles = PriceHistoryFiles(directory: () async => directory);

      Future<String> exportCsv() async {
        final files = _Files();
        await tester.pumpWidget(_app(entitlement: _free(), files: files, quotes: _NoQuotes(), priceFiles: priceFiles));
        await _openSheet(tester);
        expect(find.byKey(const ValueKey('tx-export-missing-note')), findsOneWidget);
        expect(find.text(t.tx_export.csv.note_missing), findsOneWidget);
        // 저장 시세를 읽는 진짜 I/O가 끝나기 전에 바로 누른다. 파일 만들기가 그 읽기를 기다려야 한다
        await tester.tap(_submit);
        for (var i = 0; i < 20 && files.csv.isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await tester.pump();
        }
        await _settle(tester);
        await tester.pumpWidget(const SizedBox());
        return files.csv.single;
      }

      // 저장된 시세가 없는 기기: 파일에는 –만 쓰고, 안내는 시트에서 한다
      final empty = await exportCsv();
      expect(empty.split('\r\n')[1], contains(',0.01000000,,–,'));
      expect(empty.contains(t.tx_export.csv.note_missing), isFalse);

      // 예전에 받아 둔 업비트 종가가 있는 기기(2026-01-10 종가 1억)
      final day = utcDay(DateTime(2026, 1, 10, 9));
      await tester.runAsync(
        () => priceFiles.write(
          (source: HistorySource.upbit, fiat: FiatCode.KRW),
          DailySeries(day - 1, day + 1, {day: 100000000}),
          () => true,
        ),
      );
      final stored = await exportCsv();
      expect(stored.split('\r\n')[1], contains(',0.01000000,,1000000,'));
      expect(http.clients, 0, reason: '저장 파일만 읽는다');
    });

    testWidgets('거래가 없을 때 연 시트도 첫 입금이 동기화되면 다시 열지 않고 내보낼 수 있다', (tester) async {
      _useSize(tester, const Size(393, 852));
      final files = _Files();
      final transactions = <TransactionRecord>[];
      final input = ReportWalletInput(id: 1, name: '새 지갑', kind: 'k', transactions: transactions);
      late WalletProvider wallets;
      await tester.pumpWidget(_app(entitlement: _free(), files: files, wallets: [input]));
      wallets = Provider.of<WalletProvider>(tester.element(find.text('open')), listen: false);
      await _openSheet(tester);
      expect(find.text(t.tx_export.empty), findsOneWidget);
      await tester.tap(_submit);
      await _settle(tester);
      expect(files.csv, isEmpty, reason: '거래가 없으면 버튼이 꺼져 있다');

      // 동기화가 끝나 첫 입금이 들어왔다
      input.transactions.add(reportTx('first', DateTime(2026, 6, 1, 9), TransactionType.received, 50000));
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      wallets.notifyListeners();
      await _settle(tester);
      expect(find.text(t.tx_export.count_csv(count: 1)), findsOneWidget);
      await tester.tap(_submit);
      await _settle(tester);
      expect(files.csv.single, contains(',first,'));
    });

    testWidgets('끝 글자만 다른 긴 지갑 이름도 320dp × 2.0에서 끝까지 보인다', (tester) async {
      _useSize(tester, const Size(320, 568));
      final base = reportWallets();
      const first = '가나다라마바사아자차카타파하가나다라마1', second = '가나다라마바사아자차카타파하가나다라마2';
      final wallets = [
        ReportWalletInput(id: 1, name: first, kind: 'k', transactions: base.first.transactions),
        ReportWalletInput(id: 2, name: second, kind: 'k', transactions: base.last.transactions),
      ];
      await tester.pumpWidget(_app(entitlement: _free(), files: _Files(), wallets: wallets, scale: 2));
      await _openSheet(tester);
      for (final name in [first, second]) {
        final paragraph = tester.renderObject<RenderParagraph>(find.text(name));
        expect(paragraph.didExceedMaxLines, isFalse, reason: name);
        expect(paragraph.size.height, greaterThan(40), reason: '여러 줄');
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('PDF 연도별 표와 기준일 가치', () {
    final created = reportNow;

    /// [from]년부터 2026년까지 해마다 받기 하나와 보내기 하나
    List<ReportWalletInput> manyYears(int from) => [
      ReportWalletInput(
        id: 1,
        name: '일상용',
        kind: '핫월렛',
        transactions: [
          for (var year = from; year <= 2026; year++) ...[
            reportTx(
              'r$year',
              DateTime(year, 3, 5, 10),
              TransactionType.received,
              12000000 + year * 1000,
              blockHeight: 1000 + (year - 1990) * 20000,
            ),
            reportTx(
              's$year',
              DateTime(year, 9, 9, 10),
              TransactionType.sent,
              -3000500,
              fee: 500,
              blockHeight: 11000 + (year - 1990) * 20000,
            ),
          ],
        ],
      ),
    ];

    /// 해마다 오르는 시세. 2014년과 2019년은 기록이 없다
    double? closeByYear(FiatCode fiat, int day) {
      final year = int.parse(isoDay(day).substring(0, 4));
      return year == 2014 || year == 2019 ? null : 700000.0 * (year - 2012) * (year - 2012);
    }

    TransactionReport fourteenYears({DateTime? end}) => buildReport(
      kind: ReportPeriodKind.custom,
      wallets: manyYears(2013),
      customStart: DateTime(2013),
      customEnd: end ?? DateTime(2026, 11, 30),
      closeOn: closeByYear,
    );

    TransactionReport sample({DateTime? end, HistoricalCloseLookup closeOn = sampleClose}) => buildReport(
      kind: ReportPeriodKind.custom,
      wallets: sampleWallets(),
      customStart: DateTime(2025, 12),
      customEnd: end ?? DateTime(2026, 11, 30),
      closeOn: closeOn,
      currentPrice: 162000000,
    );

    List<Widget> pagesOf(TransactionReport report) =>
        buildReportPages(report: report, safety: sampleSafety, unit: BitcoinUnit.btc, createdAt: created);

    Future<void> pumpPage(WidgetTester tester, Widget page) async {
      _useSize(tester, reportPageSize);
      await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: page));
    }

    /// 쪽 내용이 쪽 높이 안에 있다(넘치는 내용은 잘려서 오류가 나지 않으므로 높이를 직접 잰다)
    void expectFitsPage(WidgetTester tester) {
      expect(tester.takeException(), isNull);
      final box = tester.renderObject<RenderBox>(find.byType(OverflowBox));
      final content = tester.renderObject<RenderBox>(
        find.descendant(of: find.byType(OverflowBox), matching: find.byType(Column)).first,
      );
      expect(content.size.height, lessThanOrEqualTo(box.size.height));
    }

    test('한 해 기간에는 연도별 쪽이 없고, 두 해 이상이면 요약 다음에 온다', () {
      final oneYear = buildReport(wallets: sampleWallets());
      expect(oneYear.years.length, 1);
      expect(pagesOf(oneYear).whereType<ReportYearsPage>(), isEmpty);
      expect(reportPageNumbers(oneYear), (wallets: 2, transactions: 3, safety: 4, total: 4));

      final twoYears = sample();
      final pages = pagesOf(twoYears);
      expect(pages[1], isA<ReportYearsPage>());
      expect(pages.whereType<ReportYearsPage>().single.years.map((y) => y.year), [2025, 2026]);
      expect(reportPageNumbers(twoYears), (wallets: 3, transactions: 4, safety: 5, total: 5));
      expect(pages.length, 5);
      expect(pages[2], isA<ReportWalletsPage>());
      expect((pages[2] as ReportWalletsPage).page, 3);
      expect(pages.last, isA<ReportSafetyPage>());
      expect((pages.last as ReportSafetyPage).page, 5);
    });

    test('열네 해는 한 쪽에, 서른 해가 넘으면 쪽을 나눈다(쪽 번호와 전체 쪽 수가 맞다)', () {
      final fourteen = pagesOf(fourteenYears());
      final table = fourteen.whereType<ReportYearsPage>().single;
      expect(table.years.length, 14);
      expect((table.page, table.pageCount), (2, fourteen.length));

      final long = buildReport(
        kind: ReportPeriodKind.custom,
        wallets: manyYears(1990),
        customStart: DateTime(1990),
        customEnd: DateTime(2026, 11, 30),
        closeOn: closeByYear,
      );
      final pages = pagesOf(long);
      final tables = pages.whereType<ReportYearsPage>().toList();
      expect(tables.map((page) => page.years.length), [reportYearsPerPage, 37 - reportYearsPerPage]);
      expect(tables.map((page) => page.page), [2, 3]);
      expect(tables.expand((page) => page.years.map((y) => y.year)), [for (var y = 1990; y <= 2026; y++) y]);
      expect(tables.every((page) => page.pageCount == pages.length), isTrue);
      expect(reportPageNumbers(long).wallets, 4);
      expect(reportPageNumbers(long).total, pages.length);
      expect((pages[3] as ReportWalletsPage).page, 4);
    });

    for (final locale in AppLocale.values) {
      final tag = locale.languageCode;
      final skip = locale == AppLocale.th && !hasThaiTestFont;

      testWidgets('요약 쪽의 기준일 가치 $tag', (tester) async {
        LocaleSettings.setLocaleSync(locale);
        final r = t.tx_export.report;
        final line = find.byKey(const ValueKey('report-end-value'));
        Finder inLine(String text) => find.descendant(of: line, matching: find.text(text));

        // 기간이 오늘 끝나면 그날 종가가 아직 없다: 줄이 없고 현재 가치만 보인다
        await pumpPage(tester, pagesOf(sample(end: reportNow)).first);
        expect(line, findsNothing);
        expect(find.text(r.current_value), findsOneWidget);
        expectFitsPage(tester);

        // 지난 날에 끝나면 날짜를 적은 줄에 그날 종가로 본 가치
        final report = sample();
        await pumpPage(tester, pagesOf(report).first);
        final label = r.end_value(date: '2026.11.30');
        expect(inLine(label), findsOneWidget);
        expect(inLine(reportFiat(report.years.last.value, FiatCode.KRW)), findsOneWidget);
        expect(report.years.last.value, isNotNull);
        expect(find.descendant(of: line, matching: find.byType(Text)), findsNWidgets(2), reason: '이름과 값뿐');
        expect(tester.renderObject<RenderParagraph>(inLine(label)).didExceedMaxLines, isFalse);
        expect(find.text(r.current_value), findsOneWidget);
        expectFitsPage(tester);
        if (const ['ko', 'de', 'th'].contains(tag)) await _shot(tester, 'summary-after-$tag');

        // 그날 종가가 없으면 –와 이유(이유별 문구는 아래 '수정 1차')
        final missingDay = utcDay(DateTime.utc(2026, 11, 30));
        await pumpPage(
          tester,
          pagesOf(sample(closeOn: (fiat, day) => day == missingDay ? null : sampleClose(fiat, day))).first,
        );
        expect(inLine(label), findsOneWidget);
        expect(inLine('–'), findsOneWidget);
        final reason = inLine(t.transaction_detail_screen.fiat_value.unavailable);
        expect(tester.renderObject<RenderParagraph>(reason).didExceedMaxLines, isFalse);
        expectFitsPage(tester);
      }, skip: skip);

      testWidgets('연도별 표 쪽: 열네 해가 넘치지 않고 글자가 잘리지 않는다 $tag', (tester) async {
        LocaleSettings.setLocaleSync(locale);
        final r = t.tx_export.report;
        final report = fourteenYears();
        final page = pagesOf(report)[1];
        await pumpPage(tester, page);
        expectFitsPage(tester);
        for (final paragraph in tester.renderObjectList<RenderParagraph>(find.byType(RichText))) {
          expect(paragraph.didExceedMaxLines, isFalse, reason: paragraph.text.toPlainText());
        }
        // 숫자 칸은 줄어들지 않고 제 크기로 들어간다
        for (final fitted in tester.renderObjectList<RenderFittedBox>(find.byType(FittedBox))) {
          expect(fitted.child!.size.width, lessThanOrEqualTo(fitted.size.width + 0.01));
        }
        expect(find.text(r.yearly_title), findsOneWidget);
        // 가치를 모르는 거래가 있는 해(2014, 2019)는 표시하고 표 아래에 건수를 적는다
        expect(find.text('2014 *'), findsOneWidget);
        expect(find.text('2019 *'), findsOneWidget);
        expect(find.text('2015'), findsOneWidget);
        expect(report.missingValueCount, 4);
        expect(find.text(r.yearly_missing(count: 4)), findsOneWidget);
        // 마지막 해는 기간 끝을 적고, 그날 종가로 본 가치는 요약 쪽의 기준일 가치와 같다
        expect(find.text(t.tx_export.csv.year_until(year: 2026, month: 11, day: 30)), findsOneWidget);
        expect(find.text(reportFiat(report.years.last.value, FiatCode.KRW)), findsOneWidget);
        expect(find.text(reportAmount(report.endHoldings, BitcoinUnit.btc, full: true)), findsOneWidget);
        if (const ['ko', 'de', 'th'].contains(tag)) await _shot(tester, 'yearly-$tag');

        // 서른 해를 꽉 채운 쪽도 넘치지 않는다
        final long = buildReport(
          kind: ReportPeriodKind.custom,
          wallets: manyYears(1990),
          customStart: DateTime(1990),
          customEnd: DateTime(2026, 11, 30),
          closeOn: closeByYear,
        );
        await pumpPage(tester, pagesOf(long)[1]);
        expectFitsPage(tester);

        // 가치를 모르는 거래가 없으면 표시도 안내도 없다
        await pumpPage(tester, pagesOf(sample())[1]);
        expect(find.textContaining('*'), findsNothing);
        expect(find.text('2025'), findsOneWidget);
        expectFitsPage(tester);
      }, skip: skip);
    }

    // 소수 자리가 있는 통화(USD)의 긴 금액: PDF 쪽마다 금액이 잘리지 않고, 요약 카드의 당시 가치 합계는
    // 이름이 긴 언어(독일어·스페인어)에서도 금액이 끝까지 보인다
    for (final locale in AppLocale.values) {
      final tag = locale.languageCode;
      testWidgets('소수 자리 금액이 PDF 쪽에서 잘리지 않는다 $tag', (tester) async {
        LocaleSettings.setLocaleSync(locale);
        // 1 BTC ≈ 98,000 ~ 123,000 USD, 종가에 센트가 있다
        final report = buildReport(
          kind: ReportPeriodKind.custom,
          wallets: sampleWallets(),
          customStart: DateTime(2025, 12),
          customEnd: DateTime(2026, 11, 30),
          closeOn: (fiat, day) => sampleClose(fiat, day)! / 1300 + 0.37,
          currentPrice: 124615,
          fiat: FiatCode.USD,
        );
        expect(report.receivedValue! % 100, isNot(0), reason: '센트가 있는 자료');
        final sums = [
          for (final value in [report.receivedValue, report.sentValue, report.feeValue])
            reportFiat(value, FiatCode.USD),
        ];
        final pages = pagesOf(report);
        for (final (i, page) in pages.indexed) {
          await pumpPage(tester, page);
          expectFitsPage(tester);
          var amounts = 0;
          for (final paragraph in tester.renderObjectList<RenderParagraph>(find.byType(RichText))) {
            final text = paragraph.text.toPlainText();
            if (!text.contains(r'$')) continue;
            amounts++;
            expect(paragraph.didExceedMaxLines, isFalse, reason: '$tag ${i + 1}쪽: $text');
            expect(
              paragraph.getMaxIntrinsicWidth(double.infinity),
              lessThanOrEqualTo(paragraph.size.width + 0.01),
              reason: '$tag ${i + 1}쪽: $text',
            );
          }
          if (page is ReportSummaryPage) {
            // 당시 가치 합계 셋: 금액이 통째로 보인다
            for (final sum in sums) {
              expect(find.textContaining(sum), findsWidgets, reason: '$tag: $sum');
            }
            expect(find.textContaining(reportFiat(report.currentValue, FiatCode.USD)), findsOneWidget);
            if (const ['ko', 'de', 'es'].contains(tag)) await _shot(tester, 'decimals-summary-$tag');
          }
          if (page is! ReportSafetyPage) expect(amounts, greaterThan(0), reason: '$tag ${i + 1}쪽에 금액이 있다');
          if (page is ReportTransactionsPage && i == 3 && const ['ko', 'de'].contains(tag)) {
            await _shot(tester, 'decimals-transactions-$tag');
          }
          if (page is ReportYearsPage && const ['ko', 'de'].contains(tag)) await _shot(tester, 'decimals-yearly-$tag');
        }
      }, skip: locale == AppLocale.th && !hasThaiTestFont);
    }

    testWidgets('요약 카드의 당시 가치 합계: 한 줄에 다 들어가면 그대로, 하나라도 넘치면 세 카드 모두 두 줄로 나눈다', (tester) async {
      // 원화·한국어는 한 줄
      LocaleSettings.setLocaleSync(AppLocale.ko);
      final krw = sample();
      await pumpPage(tester, pagesOf(krw).first);
      final oneLine = t.tx_export.report.value_at_time_sum(amount: reportFiat(krw.receivedValue, FiatCode.KRW));
      expect(find.text(oneLine), findsOneWidget);
      // 원화·독일어는 고치기 전에 '₩ 39,17…'로 잘렸다
      for (final locale in [AppLocale.de, AppLocale.es]) {
        LocaleSettings.setLocaleSync(locale);
        await pumpPage(tester, pagesOf(krw).first);
        final r = t.tx_export.report;
        for (final value in [krw.receivedValue, krw.sentValue, krw.feeValue]) {
          final amount = reportFiat(value, FiatCode.KRW);
          final text = find.text(r.value_at_time_sum(amount: amount).replaceFirst(' $amount', '\n$amount'));
          expect(text, findsOneWidget, reason: '${locale.languageCode}: $amount');
          expect(tester.renderObject<RenderParagraph>(text).didExceedMaxLines, isFalse);
        }
        expectFitsPage(tester);
        if (locale == AppLocale.de) await _shot(tester, 'summary-cards-after-de');
      }
    });

    group('수정 1차', () {
      final line = find.byKey(const ValueKey('report-end-value'));
      Finder inLine(String text) => find.descendant(of: line, matching: find.text(text));

      // 서울처럼 UTC보다 이른 곳: 1월 1일 02:00은 UTC로 아직 12월 31일이다
      testWidgets(
        '끝 날(현지)이 어제면 UTC로는 아직 그날이어도 기준일 가치 줄이 있다(종가는 내일 표시)',
        (tester) async {
          final now = DateTime(2026, 1, 1, 2);
          final report = buildReport(
            kind: ReportPeriodKind.custom,
            wallets: sampleWallets(),
            customStart: DateTime(2025, 12),
            customEnd: DateTime(2025, 12, 31),
            closeOn: sampleClose,
            now: now,
          );
          await pumpPage(tester, pagesOf(report).first);
          expect(inLine(t.tx_export.report.end_value(date: '2025.12.31')), findsOneWidget);
          expect(inLine('–'), findsOneWidget);
          expect(inLine(t.transaction_detail_screen.fiat_value.tomorrow), findsOneWidget);
          expectFitsPage(tester);
        },
        skip: utcDay(DateTime(2026, 1, 1, 2)) != utcDay(DateTime.utc(2025, 12, 31)),
      );

      // LA처럼 UTC보다 늦은 곳(TZ=America/Los_Angeles로 돌린다): 12월 31일 20:00은 UTC로 이미 1월 1일이다
      testWidgets('끝 날(현지)이 오늘이면 UTC로는 지난 날이어도 기준일 가치 줄이 없다', (tester) async {
        final now = DateTime(2025, 12, 31, 20);
        for (final end in [null, now]) {
          final report = buildReport(
            kind: end == null ? ReportPeriodKind.all : ReportPeriodKind.custom,
            wallets: sampleWallets(),
            customStart: DateTime(2025, 12),
            customEnd: end,
            closeOn: sampleClose,
            now: now,
          );
          expect(reportDate(report.end), '2025.12.31');
          await pumpPage(tester, pagesOf(report).first);
          expect(line, findsNothing);
          expect(find.text(t.tx_export.report.current_value), findsOneWidget);
        }
      }, skip: utcDay(DateTime(2025, 12, 31, 20)) != utcDay(DateTime.utc(2026)));

      for (final locale in AppLocale.values) {
        testWidgets(
          '끝 날의 종가가 없는 이유를 구분해 적는다: 내일 표시, 불러오지 못함, 기록 없음 ${locale.languageCode}',
          (tester) async {
            LocaleSettings.setLocaleSync(locale);
            final labels = t.transaction_detail_screen.fiat_value;
            final endDay = utcDay(DateTime.utc(2026, 12, 6));
            for (final (status, reason) in [
              (CloseStatus.awaitingClose, labels.tomorrow),
              (CloseStatus.unavailable, labels.unavailable),
              (CloseStatus.noRecord, labels.no_record),
            ]) {
              final viewModel = TransactionExportViewModel(
                walletProvider: _Wallets(sampleWallets()),
                preferenceProvider: _Preferences(),
                priceProvider: _Prices(),
                entitlement: _premium(),
                safety: (_) => sampleSafety,
                closeOn: (fiat, day) => day == endDay ? null : sampleClose(fiat, day),
                quoteOn:
                    (fiat, day) =>
                        day == endDay
                            ? HistoricalClose(status)
                            : HistoricalClose(CloseStatus.available, price: sampleClose(fiat, day)),
                fileService: _Files(),
                now: () => reportNow,
              );
              viewModel
                ..selectPeriod(ReportPeriodKind.custom)
                ..setCustomRange(start: DateTime(2025, 12), end: DateTime(2026, 12, 6));
              await pumpPage(tester, pagesOf(viewModel.report).first);
              expect(inLine(t.tx_export.report.end_value(date: '2026.12.06')), findsOneWidget);
              expect(inLine('–'), findsOneWidget);
              expect(inLine(reason), findsOneWidget, reason: '$status');
              expect(tester.renderObject<RenderParagraph>(inLine(reason)).didExceedMaxLines, isFalse);
              expectFitsPage(tester);
              if (locale == AppLocale.ko) await _shot(tester, 'summary-${status.name}-ko');
              viewModel.dispose();
              await tester.pumpWidget(const SizedBox());
            }
          },
          skip: locale == AppLocale.th && !hasThaiTestFont,
        );
      }

      testWidgets('미리 보기 1쪽의 읽기 글에 기준일 가치가 있고, 한 해 기간의 작은 그림은 지갑별, 거래, 안전이다', (tester) async {
        _useSize(tester, const Size(393, 852));
        await tester.pumpWidget(_app(entitlement: _free(), files: _Files()));
        await _openSheet(tester);
        await tester.tap(find.text(t.tx_export.all_wallets));
        await _settle(tester);
        await tester.tap(find.text(t.tx_export.last_year));
        await _settle(tester);
        await tester.tap(_pdfRow);
        await _settle(tester);
        expect(find.byType(TransactionReportPreviewScreen), findsOneWidget);
        // 2025년 말 보유량 0.001 BTC × 그날 종가 1억 3070만
        expect(find.text('₩ 130,700'), findsOneWidget);
        final semantics = tester.ensureSemantics();
        final summary = tester.getSemantics(find.byKey(const ValueKey('tx-report-page-1'))).label;
        expect(summary, contains('${t.tx_export.report.end_value(date: '2025.12.31')} ₩ 130,700'));
        for (final (i, page, title) in [
          (0, 2, t.tx_export.report.wallets_title),
          (1, 3, t.tx_export.report.tx_title),
          (2, 4, t.tx_export.report.safety_title),
        ]) {
          expect(
            tester.getSemantics(find.byKey(ValueKey('tx-report-section-$i'))).label,
            '${t.tx_export.preview_page(page: page)}, $title',
          );
        }
        semantics.dispose();
      });

      testWidgets('미리 보기 1쪽의 읽기 글: 기간이 오늘 끝나면 기준일 가치가 없고, 종가가 없으면 이유를 읽는다', (tester) async {
        _useSize(tester, const Size(393, 852));
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(_app(entitlement: _free(), files: _Files()));
        await _openSheet(tester);
        await tester.tap(_pdfRow);
        await _settle(tester);
        final label = t.tx_export.report.end_value(date: '2026.12.07');
        expect(tester.getSemantics(find.byKey(const ValueKey('tx-report-page-1'))).label, isNot(contains(label)));
        await tester.pumpWidget(const SizedBox());

        await tester.pumpWidget(_app(entitlement: _free(), files: _Files(), quotes: _NoQuotes()));
        await _openSheet(tester);
        await tester.tap(find.text(t.tx_export.all_wallets));
        await _settle(tester);
        await tester.tap(find.text(t.tx_export.last_year));
        await _settle(tester);
        await tester.tap(_pdfRow);
        await _settle(tester);
        expect(
          tester.getSemantics(find.byKey(const ValueKey('tx-report-page-1'))).label,
          contains(
            '${t.tx_export.report.end_value(date: '2025.12.31')} ${t.transaction_detail_screen.fiat_value.unavailable}',
          ),
        );
        semantics.dispose();
      });

      testWidgets('연도별 표가 두 쪽이면 쪽마다 그 쪽에 있는 해의 건수만 적고, 표시가 없는 쪽에는 그 줄이 없다', (tester) async {
        final r = t.tx_export.report;
        TransactionReport long(Set<int> unknownYears) => buildReport(
          kind: ReportPeriodKind.custom,
          wallets: manyYears(1990),
          customStart: DateTime(1990),
          customEnd: DateTime(2026, 11, 30),
          closeOn:
              (fiat, day) => unknownYears.contains(int.parse(isoDay(day).substring(0, 4))) ? null : 50000000.0 + day,
        );
        // 앞쪽(1990~2019)에 한 해, 뒤쪽(2020~2026)에 두 해
        final both = pagesOf(long({2000, 2022, 2023}));
        await pumpPage(tester, both[1]);
        expect(find.text(r.yearly_missing(count: 2)), findsOneWidget);
        expect(find.textContaining('*'), findsNWidgets(2));
        await _shot(tester, 'yearly-two-pages-1-ko');
        await pumpPage(tester, both[2]);
        expect(find.text(r.yearly_missing(count: 4)), findsOneWidget);
        expect(find.textContaining('*'), findsNWidgets(3));
        await _shot(tester, 'yearly-two-pages-2-ko');

        // 뒤쪽에만 표시가 있으면 앞쪽에는 안내 줄이 없다
        final onlyLast = pagesOf(long({2025}));
        await pumpPage(tester, onlyLast[1]);
        expect(find.textContaining('*'), findsNothing);
        await pumpPage(tester, onlyLast[2]);
        expect(find.text(r.yearly_missing(count: 2)), findsOneWidget);
      });

      test('새 문구: 1건일 때 복수형이 나오지 않고, 시세 기록이 시작되기 전의 –를 설명하고, 종가 한 용어를 쓴다', () {
        for (final locale in [AppLocale.en, AppLocale.de, AppLocale.es]) {
          LocaleSettings.setLocaleSync(locale);
          expect(
            t.tx_export.report.yearly_missing(count: 1),
            isNot(matches(RegExp(r'\b1 (transactions|Transaktionen|transacciones)\b'))),
          );
          expect(t.tx_export.report.yearly_missing(count: 1), contains('1'));
        }
        final before = <AppLocale, String>{
          AppLocale.ko: '시세 기록이 시작되기 전',
          AppLocale.en: 'before price records begin',
          AppLocale.ja: '相場の記録が始まる前',
          AppLocale.es: 'antes de que empiecen los registros de precios',
          AppLocale.de: 'vor Beginn der Kursdaten',
          AppLocale.th: 'ก่อนเริ่มมีบันทึกราคา',
          AppLocale.id: 'sebelum catatan harga dimulai',
        };
        for (final locale in AppLocale.values) {
          LocaleSettings.setLocaleSync(locale);
          expect(t.tx_export.report.yearly_note, contains(before[locale]), reason: locale.languageCode);
        }
        LocaleSettings.setLocaleSync(AppLocale.ko);
        expect(t.tx_export.report.summary_note, contains('종가'));
        expect(t.tx_export.report.summary_note, isNot(contains('마감 시세')));
      });

      testWidgets('Premium 시트의 PDF 설명: 두 해 이상이면 연도별 표를 알리고, 쪽 수는 기간을 따라 바뀐다', (tester) async {
        _useSize(tester, const Size(393, 852));
        await tester.pumpWidget(_app(entitlement: _premium(), files: _Files()));
        await _openSheet(tester);
        Finder inPdfRow(String text) => find.descendant(of: _pdfRow, matching: find.textContaining(text));
        // 일상용 지갑, 전체 기간: 2026년 한 해 → 4쪽, 연도별 표 없음
        expect(inPdfRow(t.tx_export.pdf_body_premium(count: 4)), findsOneWidget);
        expect(inPdfRow(t.tx_export.report.yearly_title), findsNothing);
        // 전체 지갑: 2025~2026 두 해 → 5쪽, 연도별 표
        await tester.tap(find.text(t.tx_export.all_wallets));
        await _settle(tester);
        expect(inPdfRow(t.tx_export.report.yearly_title), findsOneWidget);
        expect(inPdfRow('5쪽'), findsOneWidget);
        expect(inPdfRow(t.tx_export.pdf_body_premium(count: 5)), findsNothing);
      });
    });
  });

  testWidgets('예시 데이터로 실제 PDF를 만들고, 그동안 네트워크 요청은 0건이다', (tester) async {
    final http = _CountingHttp();
    final previousHttp = HttpOverrides.current;
    HttpOverrides.global = http;
    final previousShare = SharePlatform.instance;
    addTearDown(() {
      HttpOverrides.global = previousHttp;
      SharePlatform.instance = previousShare;
    });
    final destination =
        _renderDir.isEmpty ? await tester.runAsync(() => Directory.systemTemp.createTemp('report_pdf')) : null;
    final out = _renderDir.isEmpty ? destination!.path : _renderDir;
    late TransactionExportOutcome pdfOutcome, csvOutcome;
    final files = _RealFiles();
    final share = SharePlatform.instance = _SharePlatform(out);

    {
      final viewModel = TransactionExportViewModel(
        walletProvider: _Wallets(sampleWallets()),
        preferenceProvider: _Preferences(),
        priceProvider: _Prices(),
        entitlement: _premium(),
        safety: (_) => sampleSafety,
        currentBlockHeight: () => 800009,
        closeOn: sampleClose,
        fileService: files,
        now: () => reportNow,
      );
      addTearDown(viewModel.dispose);
      viewModel.setCustomRange(start: DateTime(2025, 12), end: DateTime(2026, 11, 30));
      expect(viewModel.report.rows.length, 40);
      // 요약, 연도별(2025와 2026), 지갑별, 거래, 안전
      expect(viewModel.pageNumbers.total, 5);
      await tester.runAsync(() async {
        pdfOutcome = await viewModel.exportPdf(tester.view);
        csvOutcome = await viewModel.exportCsv();
      });
    }

    expect(pdfOutcome, TransactionExportOutcome.shared);
    expect(csvOutcome, TransactionExportOutcome.shared);
    expect(http.clients, 0, reason: '내보내기는 네트워크를 쓰지 않는다');
    expect(share.shared, [
      'coconut_care_plus_report_2025-12-01_2026-11-30.pdf',
      'coconut_care_plus_transactions_2025-12-01_2026-11-30.csv',
    ]);

    await tester.runAsync(() async {
      // 공유가 끝나면 임시 파일을 지운다
      expect(files.directory.listSync(), isEmpty);

      final pdf = File('$out/coconut_care_plus_report_2025-12-01_2026-11-30.pdf');
      final text = String.fromCharCodes(await pdf.readAsBytes());
      expect(text.startsWith('%PDF-1.4'), isTrue);
      expect(text, contains('/Type /Pages /Count 5 '));
      expect(RegExp(r'/Width 1240 /Height 1754 ').allMatches(text).length, 5);
      // Premium CSV: 머리글 + 거래 40줄, 빈 줄, 연도 머리글 + 2025와 2026 줄
      final csv = await File('$out/coconut_care_plus_transactions_2025-12-01_2026-11-30.csv').readAsString();
      final tables = csv.split('\r\n\r\n');
      expect(tables.map((table) => table.trimRight().split('\r\n').length), [41, 3]);
      expect(tables.last, contains('\r\n2025,'));
      expect(tables.last, contains('\r\n2026 (11/30까지),'));

      if (Platform.isMacOS) {
        final png = '$out/sips-check.png';
        final sips = await Process.run('sips', ['-s', 'format', 'png', pdf.path, '--out', png]);
        expect(sips.exitCode, 0, reason: '${sips.stderr}');
        expect(File(png).lengthSync(), greaterThan(10000));
        File(png).deleteSync();
      }
      if (destination != null) await destination.delete(recursive: true);
    });
  });
}

/// 진짜로 굽고 쓰고 지운다. 임시 폴더 위치만 바꾼다
class _RealFiles extends ReportFileService {
  final directory = Directory.systemTemp.createTempSync('tx_export_test');

  @override
  Future<Directory> exportDirectory() async => directory;
}

/// 공유 시트 대신: 공유받은 파일을 [out]에 복사해 둔다
class _SharePlatform extends SharePlatform {
  _SharePlatform(this.out);

  final String out;
  final shared = <String>[];

  @override
  Future<ShareResult> share(ShareParams params) async {
    for (final file in params.files!) {
      shared.add(file.name);
      await Directory(out).create(recursive: true);
      await File(file.path).copy('$out/${file.name}');
    }
    return const ShareResult('', ShareResultStatus.success);
  }
}

/// 예시: 12달 동안 일상용 지갑으로 받고 쓰고, 두 달에 한 번쯤 금고로 옮긴다(거래 40건)
List<ReportWalletInput> sampleWallets() {
  const receiveMemos = ['거래소에서 출금', '친구 정산', '중고 거래 대금', '강의료', '모임 회비'];
  const sendMemos = ['원두 구매', '친구에게 송금', '기부', '생일 선물', '책 구매', '숙소 예약'];
  final daily = <TransactionRecord>[reportTx('seed-a', DateTime(2025, 11, 20, 10), TransactionType.received, 20000000)];
  final vault = <TransactionRecord>[reportTx('seed-b', DateTime(2025, 10, 2, 10), TransactionType.received, 85000000)];
  var n = 0;
  String txid() => (0xabc000 + n++).toRadixString(16).padLeft(64, '0');
  for (var i = 0; i < 12; i++) {
    final month = DateTime(2025, 12 + i);
    DateTime day(int d, int hour) => DateTime(month.year, month.month, d, hour, 7 * i % 60);
    final big = 1300000 + (i * 370000) % 1700000;
    daily.add(
      reportTx(
        txid(),
        day(3 + i % 5, 12),
        TransactionType.received,
        big,
        memo: receiveMemos[0],
        outputs: [TransactionAddress(mineA, big)],
      ),
    );
    final spend = 250000 + (i * 190000) % 800000;
    daily.add(
      reportTx(
        txid(),
        day(20 + i % 6, 10),
        TransactionType.sent,
        -spend - 200 - i * 17,
        fee: 200 + i * 17,
        memo: sendMemos[i % sendMemos.length],
        outputs: [TransactionAddress(outside, spend)],
      ),
    );
    // 나머지 16건: 여덟 달은 작은 받기, 여덟 달은 금고로 옮기기(지갑 사이 이동은 한 줄)
    if (i % 3 != 2) {
      final small = 150000 + i * 31000;
      daily.add(
        reportTx(
          txid(),
          day(11 + i % 4, 14),
          TransactionType.received,
          small,
          memo: receiveMemos[1 + i % 4],
          outputs: [TransactionAddress(mineA, small)],
        ),
      );
    }
    if (i % 3 != 0) {
      final moved = 3700000 + i * 40000;
      final id = txid();
      final time = day(28, 12);
      daily.add(
        reportTx(
          id,
          time,
          TransactionType.sent,
          -moved - 411,
          fee: 411,
          memo: '금고로 옮김',
          outputs: [TransactionAddress(mineB, moved)],
        ),
      );
      vault.add(reportTx(id, time, TransactionType.received, moved, outputs: [TransactionAddress(mineB, moved)]));
    }
  }
  final base = reportWallets();
  // 블록 높이는 시각을 따라 다르게 둔다(한 시간에 6블록). 같은 거래는 두 지갑에서 같은 블록이다
  List<TransactionRecord> mined(List<TransactionRecord> records) => [
    for (final tx in records)
      reportTx(
        tx.transactionHash,
        tx.timestamp,
        tx.transactionType,
        tx.amount,
        fee: tx.fee,
        memo: tx.memo,
        outputs: tx.outputAddressList,
        blockHeight: 735000 + tx.timestamp.difference(DateTime(2025, 10)).inHours * 6,
      ),
  ];
  return [
    ReportWalletInput(id: 1, name: '일상용', kind: '핫월렛', transactions: mined(daily), utxos: base.first.utxos),
    ReportWalletInput(id: 2, name: '금고', kind: '보기 전용', transactions: mined(vault)),
  ];
}

/// 예시 시세: 2025-12-01에 1 BTC = 1.28억, 그 뒤로 하루에 9만씩 오른다
double? sampleClose(FiatCode fiat, int day) => 128000000 + 90000.0 * (day - utcDay(DateTime.utc(2025, 12)));

ReportSafety get sampleSafety => ReportSafety(
  score: 92,
  evaluatedAt: reportNow,
  rescueDestinationCount: 1,
  rescueReadyCount: 1,
  yubikeyOn: true,
  yubikeySince: DateTime(2026, 7, 9),
  yubikeyCount: 2,
  checks: [
    (name: safetyCheckName(SafetyCheckId.metadataBackup), passed: false),
    for (final id in [SafetyCheckId.appLock, SafetyCheckId.appUpdate, SafetyCheckId.addressReuse])
      (name: safetyCheckName(id), passed: true),
    (name: '${safetyCheckName(SafetyCheckId.mnemonicBackup)} (일상용)', passed: true),
    (name: '${safetyCheckName(SafetyCheckId.watchOnlyVerify)} (금고)', passed: true),
  ],
);
