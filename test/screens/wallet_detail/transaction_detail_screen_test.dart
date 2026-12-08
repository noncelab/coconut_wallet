import 'package:coconut_wallet/widgets/common/buttons/custom_underlined_button.dart';
import 'package:coconut_wallet/widgets/features/transaction/card/transaction_input_output_card.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/model/node/node_provider_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'dart:ui' as ui;
import 'dart:io';
import 'dart:async';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/node/wallet_update_info.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/transaction_address.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/node_provider/transaction/block_timestamp_backfill.dart';
import 'package:coconut_wallet/providers/node_provider/transaction/transaction_record_service.dart';
import 'package:coconut_wallet/providers/preferences/block_explorer_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/address_repository.dart';
import 'package:coconut_wallet/repository/realm/converter/transaction.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/repository/realm/transaction_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/transaction_detail_view_model.dart';
import 'package:coconut_wallet/screens/wallet_detail/transaction_detail_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/transaction_fee_bumping_screen.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/services/electrum_service.dart';
import 'package:coconut_wallet/services/model/response/block_timestamp.dart';
import 'package:coconut_wallet/services/network/socket/socket_manager.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutPopup;
import 'package:coconut_wallet/utils/result.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/price_history/price_history_schedule.dart';
import 'package:coconut_wallet/utils/fiat_util.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_price.dart';
import 'package:coconut_wallet/widgets/features/transaction/transaction_value_card.dart';
import '../../fixtures/m14_entitlement.dart';
import '../safety/safety_test_harness.dart' show findText, findTextContaining;
import '../../fixtures/price_history_fixture.dart';
import '../../fixtures/yubikey/yubikey_render.dart';
import '../../fixtures/cjk_test_font.dart';
import '../../fixtures/detail_action_layout.dart';
import '../../fixtures/thai_test_font.dart';
import '../../repository/realm/test_realm_manager.dart';

/// mainnet 블록 974348의 segwit coinbase (witness commitment·OP_RETURN 출력 포함)
const _segwitCoinbase =
    '010000000001010000000000000000000000000000000000000000000000000000000000000000ffffffff54030cde0e174d696e6564206279204c75786f72c500a5066efcffb601fabe6d6da908b586aba7f6acac5bab755ca68c0bcbf3acf63aa36658a8811e288ebd509c100000000000000000000ad0000000000000001affffffff05220200000000000017a914bf73ad4cf3a107812bad3deb310611bee49a3c79875181a2120000000017a914056adde53ebc396a1b3b678bb0d3a5c116ff430c870000000000000000266a24aa21a9ede81ab8ab0f420793c41e1b720e64683981756d14bd63c30ae4cc357f5dc983e000000000000000002f6a2d434f524501a21cbd3caa4fe89bccd1d716c92ce4533e4d4733f459cc4ca322d298304ff163b2a360d756c5db8400000000000000002b6a2952534b424c4f434b3ae027f6b7e503f9e32b9e598a5d16bdc9d2a223bda39073ba11117f1d008f1f7e0120000000000000000000000000000000000000000000000000000000000000000000000000';

/// mainnet 블록 974375의 일반 거래 (P2SH 멀티시그 지출)
final _knownInputs = [TransactionAddress('bc1qknowninput0000000000000000000000000000', 100000)];

const _normalTransaction =
    '020000000102817ff5816ab1089c3ab748c396966c95f6804d3fd4d2502f26239b6028114400000000fc0047304402202e62a8721861731146eb233300b6bb69f874e96fd00014406de81cf5bef36c8402206fe7b73a97f51bd0f41c4df15c0b13748029b714053b2f2497e4c118ada82c2a0147304402201405683cd4dbbb0a276e44dba891555ab46c8f0e70bc897a3f551e7116a351f902206052a0f6975865d600835bd046079eb11392605a74619b42a730fc146465e4cd014c6952210222a9e782e240e4af71abc5a3596ea79cae3464c0b24068aed78bb152f730248d210259ed71ed808ada292c5b53ff5dbacad2c92be4d6d77e4369c57732b31ea3fdc1210368960b9ac05e1b8a7bd8b914ab116e82f9846964201e4f4c876747c3abd5407b53aefdffffff01dd4c00000000000016001456c3ae770a0af960fc238745f7a73d919cd24b5824de0e00';

late WalletItemBase _wallet;
late TransactionRecord _tx;
late String _txHex;
String? _myAddress;

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  @override
  WalletItemBase getWalletById(int id) => _wallet;
  @override
  bool isTransactionSuspicious(TransactionRecord transaction) => false;
  @override
  bool containsAddressInAnyWallet(String address) => address == _myAddress;
  @override
  List<WalletItemBase> get walletItemList => [_wallet];
  @override
  bool containsAddress(int walletId, String address, {bool? isChange}) => address == _myAddress;
  @override
  int? findWalletIdContainingAddress(String address) => address == _myAddress ? 1 : null;
  @override
  UtxoState? getUtxoState(int walletId, String utxoId) => null;
}

class _Transactions extends Fake with ChangeNotifier implements TransactionProvider {
  @override
  TransactionRecord? getTransaction(int walletId, String txHash, {String? utxoTo}) => _tx;
  @override
  TransactionRecord? getTransactionRecord(int walletId, String txHash) => _tx;
  @override
  TransactionRecord? get transaction => _tx;
  @override
  void initTransaction(int walletId, String txHash, {String? utxoTo}) {}

  @override
  Future<void> updateTransaction(int walletId, String txHash, TransactionRecord updatedTx) async => _tx = updatedTx;

  /// 동기화·멤풀 보정으로 저장된 기록이 바뀐 것처럼 알림
  void replaceRecord(TransactionRecord record) {
    _tx = record;
    notifyListeners();
  }
}

class _Preferences extends HistoryPreferences {
  _Preferences([super.selectedFiat = FiatCode.KRW]);
  @override
  BitcoinUnit get currentUnit => BitcoinUnit.btc;
  @override
  String get language => LocaleSettings.currentLocale.languageCode;
}

class _Connectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  @override
  bool get isInternetOn => online;
  bool online = true;
  void setOnline(bool next) {
    online = next;
    notifyListeners();
  }
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  _Prices([this.quote = '', this.rate, this.fiat = FiatCode.KRW]);
  final String quote;
  final int? rate;
  final FiatCode fiat;
  final DateTime received = DateTime.now();
  @override
  DateTime? priceReceivedAt(FiatCode fiatCode) => rate == null ? null : received;
  @override
  bool isPriceStale(FiatCode fiatCode) => rate == null;
  @override
  int? getBitcoinPriceForFiat(FiatCode fiatCode) => rate;
  @override
  String getFiatPrice(int satoshiAmount, {FiatCode? fiatCode, bool showCurrencySymbol = true}) =>
      rate == null
          ? quote
          : FiatUtil.formatSatoshiAmount(
            satoshiAmount,
            rate!,
            fiatCode ?? fiat,
            showCurrencySymbol: showCurrencySymbol,
          );
}

class _Explorer extends Fake with ChangeNotifier implements BlockExplorerProvider {}

class _Addresses extends Fake implements AddressRepository {
  @override
  bool containsAddress(int walletId, String address, {bool? isChange}) => address == _myAddress;
  @override
  String getDerivationPath(int walletId, String address) => "m/84'/0'/0'/0/0";
}

/// 지갑별 업데이트 상태를 직접 바꿀 수 있는 노드
class _Node extends Fake with ChangeNotifier implements NodeProvider {
  final _walletStates = StreamController<Map<int, WalletUpdateInfo>>.broadcast();
  Map<int, WalletUpdateInfo> _registered = {};
  TransactionRecord? refreshedRecord;
  final headerRequests = <Set<int>>[];
  late final headers = Completer<Result<Map<int, BlockTimestamp>>>();
  @override
  bool get isConnected => true;
  @override
  Future<Result<Map<int, BlockTimestamp>>> fetchBlocksByHeight(Set<int> heights) {
    headerRequests.add(heights);
    return headers.future;
  }

  @override
  Future<Result<TransactionRecord>> getTransactionRecord(
    WalletItemBase walletItem,
    String txHash, {
    Duration? timeout,
  }) async => Result.success(refreshedRecord!);

  void setSyncing(int walletId, bool syncing) {
    _registered = {
      ..._registered,
      walletId: WalletUpdateInfo(
        walletId,
        subscription: WalletSyncState.completed,
        balance: WalletSyncState.completed,
        transaction: WalletSyncState.completed,
        utxo: WalletSyncState.completed,
        isSyncQueued: syncing,
        balanceSnapshot: 0,
      ),
    };
    _walletStates.add(_registered);
  }

  @override
  NodeProviderState get state =>
      NodeProviderState(nodeSyncState: NodeSyncState.completed, registeredWallets: _registered);
  @override
  Stream<NodeSyncState> get syncStateStream => const Stream.empty();
  @override
  Future<Result<BlockTimestamp>> getLatestBlock() async =>
      Result.success(BlockTimestamp(974400, DateTime(2026, 11, 3)));
  @override
  Future<Result<String>> getTransaction(String txHash) async => Result.success(_txHex);
  @override
  Stream<WalletUpdateInfo> getWalletStateStream(int walletId) =>
      _walletStates.stream.map((wallets) => wallets[walletId]).where((state) => state != null).cast<WalletUpdateInfo>();
}

const _valueShots = String.fromEnvironment('P1_SHOTS');
const _captureDir = String.fromEnvironment('TX_DETAIL_CAPTURE_DIR');

void main() {
  late TestRealmManager manager;
  late _Node node;
  late List<String?> pushedRoutes;
  late List<Object?> pushedArguments;
  final boundaryKey = GlobalKey();

  setUpAll(() async {
    NetworkType.setNetworkType(NetworkType.mainnet);
    LocaleSettings.setLocaleSync(AppLocale.ko);
    if (_captureDir.isNotEmpty) {
      // 테스트에는 한글 대체 폰트가 없어 숫자 글꼴 자리도 Pretendard로 그림 (캡처 전용)
      for (final family in ['Pretendard', 'SpaceGrotesk']) {
        final loader = FontLoader(family);
        for (final weight in ['Regular', 'Bold']) {
          loader.addFont(
            Future.value(ByteData.sublistView(File('assets/fonts/Pretendard-$weight.ttf').readAsBytesSync())),
          );
        }
        await loader.load();
      }
    }
  });
  tearDownAll(() => NetworkType.setNetworkType(NetworkType.regtest));
  setUp(() {
    manager = TestRealmManager();
    node = _Node();
    pushedRoutes = [];
    pushedArguments = [];
  });
  tearDown(() => manager.dispose());

  /// 이전 거래 없이 기록을 만들어 입력 목록이 빈 상태로 상세 화면을 연다
  TransactionRecord correctedSentRecord() => TransactionRecord.fromTransactions(
    transactionHash: _tx.transactionHash,
    timestamp: _tx.timestamp,
    blockHeight: 0,
    transactionType: TransactionType.sent,
    amount: -_tx.amount,
    fee: 300,
    inputAddressList: _knownInputs,
    outputAddressList: _tx.outputAddressList,
    vSize: _tx.vSize,
  );

  Future<void> openDetail(
    WidgetTester tester,
    String hex, {
    int blockHeight = 974348,
    List<TransactionAddress>? inputAddressList,
    List<TransactionAddress>? outputAddressList,
    TransactionRecord? record,
    _Prices? prices,
    _Preferences? preferences,
    _Connectivity? connectivity,
    EntitlementService? entitlement,
    PriceHistoryQuotes? history,
    TransactionProvider? transactions,
    BlockTimestampBackfill? blockTimes,
    Size size = const Size(393, 852),
  }) async {
    _txHex = hex;
    final tx = Transaction.parse(hex);
    _myAddress = tx.outputs.map((output) => output.scriptPubKey.getAddress()).first;
    _wallet = SinglesigWalletItem(
      id: 1,
      name: 'QA',
      colorIndex: 0,
      iconIndex: 0,
      descriptor: SingleSignatureVault.fromEntropy(Uint8List(16)).descriptor,
    );
    final details = TransactionRecordService(
      ElectrumService(socketManager: SocketManager()),
      _Addresses(),
    ).processTransactionDetails(tx, const [], 1);
    _tx =
        record ??
        TransactionRecord.fromTransactions(
          transactionHash: tx.transactionHash,
          timestamp: DateTime(2026, 11, 3),
          blockHeight: blockHeight,
          transactionType: details.txType,
          amount: details.amount,
          fee: details.fee,
          inputAddressList: inputAddressList ?? details.inputAddressList,
          outputAddressList: outputAddressList ?? details.outputAddressList,
          vSize: tx.getVirtualByte(),
        );
    final tags = UtxoTagProvider(UtxoRepository(manager));
    addTearDown(tags.dispose);
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = size * tester.view.devicePixelRatio;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          if (entitlement != null) Provider<EntitlementService>.value(value: entitlement),
          if (history != null) ChangeNotifierProvider<PriceHistoryQuotes>.value(value: history),
          if (blockTimes != null) ChangeNotifierProvider<BlockTimestampBackfill>.value(value: blockTimes),
          ChangeNotifierProvider<WalletProvider>(create: (_) => _Wallets()),
          ChangeNotifierProvider<TransactionProvider>(create: (_) => transactions ?? _Transactions()),
          ChangeNotifierProvider<PreferenceProvider>(create: (_) => preferences ?? _Preferences()),
          ChangeNotifierProvider<ConnectivityProvider>(create: (_) => connectivity ?? _Connectivity()),
          ChangeNotifierProvider<PriceProvider>(create: (_) => prices ?? _Prices()),
          ChangeNotifierProvider<BlockExplorerProvider>(create: (_) => _Explorer()),
          ChangeNotifierProvider<NodeProvider>.value(value: node),
          ChangeNotifierProvider<UtxoTagProvider>.value(value: tags),
          Provider<AddressRepository>.value(value: _Addresses()),
        ],
        child: RepaintBoundary(
          key: boundaryKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: withThaiFontFallback(
              buildCoconutThemeData(variant: CoconutThemeVariant.dark),
              before: const ['Pretendard', cjkTestFontFamily],
            ),
            home: TransactionDetailScreen(id: 1, txHash: _tx.transactionHash),
            onGenerateRoute: (settings) {
              pushedRoutes.add(settings.name);
              pushedArguments.add(settings.arguments);
              return MaterialPageRoute<void>(builder: (_) => const SizedBox());
            },
          ),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  TransactionRecord valueRecord({bool sent = false, DateTime? at, int height = 974348, int? satsOverride}) {
    final parsed = Transaction.parse(_normalTransaction);
    final own = parsed.outputs.single.scriptPubKey.getAddress();
    final other = _knownInputs.single.address;
    final sats = satsOverride ?? (sent ? -321875 : 1000000);
    return TransactionRecord.fromTransactions(
      transactionHash: parsed.transactionHash,
      timestamp: at ?? DateTime.utc(2026, 11, 23, 5, 2),
      blockHeight: height,
      hasVerifiedBlockTime: height > 0,
      transactionType: sent ? TransactionType.sent : TransactionType.received,
      amount: sats,
      fee: 150,
      inputAddressList: [TransactionAddress(sent ? own : other, sent ? -sats : sats + 150)],
      outputAddressList: [TransactionAddress(sent ? other : own, sent ? -sats - 150 : sats)],
      vSize: parsed.getVirtualByte(),
    );
  }

  group('historical fiat detail', () {
    setUpAll(() async {
      await loadYubikeyRenderFonts();
      await loadCjkTestFont();
      await loadThaiTestFont();
    });

    for (final (name, status) in [('free', PremiumStatus.none), ('expired', PremiumStatus.expired)]) {
      testWidgets('$name screen reference with cached prices', (tester) async {
        await openDetail(
          tester,
          _normalTransaction,
          record: valueRecord(),
          prices: _Prices('₩ 1,493,140'),
          entitlement: FakeEntitlementService(initial: PremiumState(status)),
          history: FixedPriceHistory(const HistoricalClose(CloseStatus.available, price: 123400000)),
        );
        expect(find.byType(TransactionValueCard), findsNothing);
        expect(find.text('₩ 1,493,140'), findsOneWidget);
        await saveYubikeyRender(tester, boundaryKey, name, destination: _valueShots);
      });
    }
    void checkGeometry(WidgetTester tester) {
      final card = find.byType(TransactionValueCard);
      final boundary = tester.getRect(card).inflate(.1);
      final paragraphs = tester.renderObjectList<RenderParagraph>(
        find.descendant(of: card, matching: find.byType(RichText)),
      );
      final previous = <Rect>[];
      for (final p in paragraphs) {
        expect(p.didExceedMaxLines, isFalse);
        final boxes = p.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: p.text.toPlainText().length));
        final rects = boxes.map((b) => b.toRect().shift(p.localToGlobal(Offset.zero))).toList();
        for (final rect in rects) {
          expect(
            boundary.contains(rect.topLeft) && boundary.contains(rect.bottomRight),
            isTrue,
            reason: p.text.toPlainText(),
          );
          expect(previous.any((r) => r.overlaps(rect.deflate(.1))), isFalse, reason: p.text.toPlainText());
        }
        previous.addAll(rects);
      }
      expect(tester.takeException(), isNull);
    }

    Future<void> fullShot(WidgetTester tester, String name) async {
      if (_valueShots.isEmpty) return;
      final physical = tester.view.physicalSize;
      final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      tester.view.physicalSize = Size(
        physical.width,
        physical.height + position.maxScrollExtent.ceil() * tester.view.devicePixelRatio,
      );
      await tester.pump();
      await saveYubikeyRender(tester, boundaryKey, name, destination: _valueShots);
      tester.view.physicalSize = physical;
      await tester.pump();
    }

    for (final locale in AppLocale.values) {
      for (final (width, scale) in [(393.0, 1.0), (320.0, 2.0)]) {
        for (final sent in [false, true]) {
          final name = '${sent ? 'send' : 'receive'}-${locale.languageCode}-${width.toInt()}-${scale.toInt()}x';
          testWidgets('real fonts $name', (tester) async {
            LocaleSettings.setLocaleSync(locale);
            addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
            final entitlement = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
            final fiat = locale == AppLocale.en ? FiatCode.USD : FiatCode.KRW;
            final rate = fiat == FiatCode.USD ? 106652 : 149314000;
            final then = fiat == FiatCode.USD ? (sent ? 114250.0 : 88142.0) : (sent ? 159950000.0 : 123400000.0);
            final quotes = FixedPriceHistory(HistoricalClose(CloseStatus.available, price: then));
            final online = _Connectivity();
            final tx = valueRecord(sent: sent);
            await openDetail(
              tester,
              _normalTransaction,
              record: tx,
              prices: _Prices('', rate, fiat),
              preferences: _Preferences(fiat),
              history: quotes,
              entitlement: entitlement,
              connectivity: online,
              size: Size(width, 852),
            );
            Finder field(String key) => find.byKey(ValueKey('fiat-$key'));
            String textOf(String key) => tester.widget<Text>(field(key)).data!;
            final labels = t.transaction_detail_screen.fiat_value;
            expect(textOf('change'), sent ? '-7%' : '+21%');
            expect(textOf('historical'), FiatUtil.formatSatoshiAmount(tx.amount.abs(), then, fiat));
            expect(textOf('current'), FiatUtil.formatSatoshiAmount(tx.amount.abs(), rate, fiat));
            expect(find.byType(FiatPrice), findsNothing);
            final context = tester.element(find.byType(TransactionValueCard));
            final colors = context.coconutColors;
            expect(tester.widget<Text>(field('change')).style?.color, sent ? colors.priceDownText : colors.priceUpText);
            expect(MediaQuery.textScalerOf(context).scale(12), 12 * scale);
            if (locale == AppLocale.th && hasThaiTestFont) expectThaiGlyphs(tester, find.byType(TransactionValueCard));
            checkGeometry(tester);
            final height = tester.getSize(find.byType(TransactionValueCard)).height;
            if (locale == AppLocale.ko || locale == AppLocale.en) await fullShot(tester, name);
            final txs = context.read<TransactionProvider>() as _Transactions;
            Future<void> state(String key, String expected) async {
              await tester.pump();
              expect(textOf('historical'), expected);
              expect(field('change'), findsNothing);
              expect(tester.getSize(find.byType(TransactionValueCard)).height, closeTo(height, .1), reason: key);
              checkGeometry(tester);
              if (locale == AppLocale.ko && !sent && scale == 1) await fullShot(tester, 'state-$key-ko');
            }

            txs.replaceRecord(valueRecord(sent: sent, height: 0));
            await state('pending', labels.pending);
            txs.replaceRecord(valueRecord(sent: sent, at: dayStart(quotes.today)));
            await state('today', labels.tomorrow);
            txs.replaceRecord(tx);
            quotes.publish(const HistoricalClose(CloseStatus.noRecord));
            await state('no-record', labels.no_record);
            quotes.publish(const HistoricalClose(CloseStatus.unavailable));
            await state('unavailable', labels.unavailable);
            quotes.publish(HistoricalClose(CloseStatus.available, price: then));
            online.setOnline(false);
            await state('offline', FiatUtil.formatSatoshiAmount(tx.amount.abs(), then, fiat));
            expect(textOf('current'), '–');
            online.setOnline(true);
            await tester.pump();
            await tester.tap(field('historical'));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 350));
            expect(findText(labels.basis_title), findsOneWidget);
            expect(find.byType(CoconutPopup), findsOneWidget);
            expect(findTextContaining(isoDay(utcDay(tx.timestamp))), findsOneWidget);
            await tester.tap(findText(t.OK));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 350));
            entitlement.emit(const PremiumState(PremiumStatus.expired));
            await tester.pump();
            expect(find.byType(TransactionValueCard), findsNothing);
            expect(find.byType(FiatPrice), findsOneWidget);
          });
        }
      }
    }

    for (final found in [true, false]) {
      testWidgets('an open legacy detail shows checking until its Electrum header settles (found=$found)', (
        tester,
      ) async {
        final legacy = valueRecord(at: DateTime.utc(2010));
        final header = BlockTimestamp(legacy.blockHeight, DateTime.utc(2020, 3, 4));
        final repo = TransactionRepository(manager);
        manager.realm.write(
          () => manager.realm.add(
            mapTransactionToRealmTransaction(legacy, 1, getRealmTransactionId(1, legacy.transactionHash)),
          ),
        );
        final entitlement = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
        final fx = HistoryFixture();
        await tester.runAsync(() => fx.sync(FiatCode.USD));
        final marketRequests = List.of(fx.requests);
        expect(marketRequests, isNotEmpty);
        final blockTimes = BlockTimestampBackfill(repo, node, mainnet: true, walletIds: () => {1});
        addTearDown(blockTimes.dispose);
        expect(node.headerRequests, [
          {legacy.blockHeight},
        ]);
        await openDetail(
          tester,
          _normalTransaction,
          record: legacy,
          prices: _Prices('', 150, FiatCode.USD),
          preferences: _Preferences(FiatCode.USD),
          entitlement: entitlement,
          history: fx.store.quotes,
          transactions: TransactionProvider(repo),
          blockTimes: blockTimes,
        );
        final labels = t.transaction_detail_screen.fiat_value;
        expect(find.text(labels.checking), findsOneWidget);
        expect(find.text(labels.unavailable), findsNothing);
        expect(find.byKey(const ValueKey('fiat-change')), findsNothing);
        node.headers.complete(Result.success(found ? {header.height: header} : {}));
        // The header write is a real Realm writeAsync: give it real time, then flush the fake zone's continuations.
        for (var i = 0; i < 100 && blockTimes.isPending(header.height); i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump();
        }
        await tester.pump();
        expect(blockTimes.isPending(header.height), isFalse);
        expect(repo.getTransactionRecord(1, legacy.transactionHash)!.hasVerifiedBlockTime, found);
        final atTime = tester.widget<Text>(find.byKey(const ValueKey('fiat-historical'))).data;
        expect(
          atTime,
          found ? FiatUtil.formatSatoshiAmount(legacy.amount.abs(), 100, FiatCode.USD) : labels.unavailable,
        );
        expect(find.text(labels.checking), findsNothing);
        expect(node.headerRequests, [
          {legacy.blockHeight},
        ]);
        expect(fx.requests, marketRequests);
      });
    }

    for (final fiat in [FiatCode.VND, FiatCode.IDR]) {
      testWidgets('large ${fiat.code} values, neutral change and FX basis fit at double text size', (tester) async {
        final tx = valueRecord(satsOverride: 987654321000);
        final basis = utcDay(tx.timestamp) - 2;
        final quotes = FixedPriceHistory(
          HistoricalClose(CloseStatus.available, price: 100000000, fxReferenceDay: basis),
        );
        final entitlement = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await openDetail(
          tester,
          _normalTransaction,
          record: tx,
          preferences: _Preferences(fiat),
          entitlement: entitlement,
          history: quotes,
          prices: _Prices('', 1334000000, fiat),
          size: const Size(320, 852),
        );
        expect(find.text('+1,234%'), findsOneWidget);
        checkGeometry(tester);
        await tester.tap(find.byType(TransactionValueCard));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(findTextContaining('Frankfurter'), findsOneWidget);
        expect(findTextContaining(isoDay(basis)), findsOneWidget);
        await tester.tap(findText(t.OK));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        quotes.publish(HistoricalClose(CloseStatus.available, price: 1334000001, fxReferenceDay: basis));
        await tester.pump();
        final change = tester.widget<Text>(find.byKey(const ValueKey('fiat-change')));
        expect(change.data, '0%');
        expect(change.style!.color, tester.element(find.byType(TransactionValueCard)).coconutColors.secondaryText);
        checkGeometry(tester);
      });
    }

    testWidgets('learning entitlement keeps the original fiat line with cached prices', (tester) async {
      final (:service, :storeCalls) = await m14Entitlement(tester, NetworkType.regtest);
      await openDetail(
        tester,
        _normalTransaction,
        record: valueRecord(),
        prices: _Prices('₩ 1,493,140'),
        entitlement: service,
        history: FixedPriceHistory(const HistoricalClose(CloseStatus.available, price: 123400000)),
      );
      expect(find.byType(TransactionValueCard), findsNothing);
      expect(find.byType(FiatPrice), findsOneWidget);
      await saveYubikeyRender(tester, boundaryKey, 'regtest', destination: _valueShots);
      if (m14Training(NetworkType.regtest)) {
        expect(storeCalls, isEmpty);
      } else {
        await service.setDebugOverride(true);
        await tester.pump();
        expect(find.byType(TransactionValueCard), findsOneWidget);
      }
    });

    testWidgets('empty, recent and 2017 wallets make the same price requests across subscription states', (
      tester,
    ) async {
      List<Uri>? baseline;
      for (final status in [PremiumStatus.none, PremiumStatus.active, PremiumStatus.expired]) {
        for (final date in [null, DateTime.utc(2026, 11, 23), DateTime.utc(2017, 8, 18)]) {
          final fx = HistoryFixture();
          final preferences = _Preferences(FiatCode.USD);
          final entitlement = FakeEntitlementService(initial: PremiumState(status));
          final schedule = PriceHistorySchedule(preferences, mainnet: true, store: fx.store, now: () => fx.now);
          schedule.didChangeAppLifecycleState(AppLifecycleState.resumed);
          await tester.pump(const Duration(milliseconds: 100));
          baseline ??= List.of(fx.requests);
          expect(baseline, hasLength(4));
          expect(fx.requests, baseline, reason: '$status, $date');

          if (date != null) {
            await openDetail(
              tester,
              _normalTransaction,
              record: valueRecord(at: date),
              history: schedule.quotes,
              entitlement: entitlement,
              preferences: preferences,
              prices: _Prices('', 100, FiatCode.USD),
            );
            if (status == PremiumStatus.active) {
              final context = tester.element(find.byType(TransactionValueCard));
              (context.read<TransactionProvider>() as _Transactions).replaceRecord(valueRecord(at: DateTime.utc(2011)));
              await tester.pump();
              expect(find.text(t.transaction_detail_screen.fiat_value.no_record), findsOneWidget);
              await tester.tap(find.byType(TransactionValueCard));
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 350));
              entitlement.emit(const PremiumState(PremiumStatus.expired));
              await tester.pump();
            }
            expect(find.byType(TransactionValueCard), findsNothing);
            expect(find.byType(FiatPrice), findsOneWidget);
          }
          expect(schedule.quotes.closeOn(FiatCode.USD, usdHistory.firstDay).price, 100);
          expect(fx.memory.files[usdHistory]?.values[usdHistory.firstDay], 100);
          expect(fx.requests, baseline);
          await tester.pumpWidget(const SizedBox());
          schedule.dispose();
          entitlement.dispose();
        }
      }
    });
  });

  Future<void> expandInputOutput(WidgetTester tester) async {
    await tester.tap(find.text(t.transaction_detail_screen.input_output_detail_title));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> capture(WidgetTester tester, String name) async {
    if (_captureDir.isEmpty) return;
    await tester.runAsync(() async {
      final boundary = boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await File('$_captureDir/$name.png').writeAsBytes(png.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('segwit coinbase는 입력 경고 대신 채굴 보상 안내를 보여 준다', (tester) async {
    await openDetail(tester, _segwitCoinbase);
    await expandInputOutput(tester);

    expect(find.text(t.transaction_detail_screen.coinbase_input), findsOneWidget);
    expect(find.text(t.errors.empty_input), findsNothing);
  });

  testWidgets('이전 거래를 찾지 못한 일반 거래는 입력 경고를 그대로 보여 준다', (tester) async {
    await openDetail(tester, _normalTransaction);
    await expandInputOutput(tester);

    expect(find.text(t.errors.empty_input), findsOneWidget);
    expect(find.text(t.transaction_detail_screen.coinbase_input), findsNothing);
  });

  group('빨리 받기', () {
    testWidgets('이 지갑이 업데이트 중이면 눌러도 수수료 올리기로 넘어가지 않고, 끝나면 넘어간다', (tester) async {
      node.setSyncing(1, true);
      await openDetail(tester, _normalTransaction, blockHeight: 0, inputAddressList: _knownInputs);
      await capture(tester, 'quick_receive_syncing');

      await tester.tap(find.text(t.quick_receive));
      await tester.pump(const Duration(milliseconds: 300));
      expect(pushedRoutes, isEmpty);

      node.setSyncing(1, false);
      await tester.pump(const Duration(milliseconds: 100));
      await capture(tester, 'quick_receive_synced');
      await tester.tap(find.text(t.quick_receive));
      await tester.pump(const Duration(milliseconds: 300));
      expect(pushedRoutes, [AppRouteNames.transactionFeeBumping]);
    });

    testWidgets('다른 지갑만 업데이트 중이면 막지 않는다', (tester) async {
      node.setSyncing(2, true);
      await openDetail(tester, _normalTransaction, blockHeight: 0, inputAddressList: _knownInputs);

      await tester.tap(find.text(t.quick_receive));
      await tester.pump(const Duration(milliseconds: 300));
      expect(pushedRoutes, [AppRouteNames.transactionFeeBumping]);
    });

    testWidgets('이전 거래를 못 받아 입력을 모르는 기록이면 업데이트가 끝나도 막는다', (tester) async {
      node.setSyncing(1, false);
      await openDetail(tester, _normalTransaction, blockHeight: 0);
      await capture(tester, 'quick_receive_unknown_inputs');

      await tester.tap(find.text(t.quick_receive));
      await tester.pump(const Duration(milliseconds: 300));
      expect(pushedRoutes, isEmpty);
    });

    testWidgets('입력을 모르던 보낸 거래가 보정되면 빨리 보내기(RBF)로 열린다', (tester) async {
      node.setSyncing(1, false);
      await openDetail(tester, _normalTransaction, blockHeight: 0);
      expect(find.text(t.quick_receive), findsOneWidget);

      final corrected = correctedSentRecord();
      (tester.element(find.byType(TransactionDetailScreen)).read<TransactionProvider>() as _Transactions).replaceRecord(
        corrected,
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text(t.quick_send), findsOneWidget);
      await tester.tap(find.text(t.quick_send));
      await tester.pump(const Duration(milliseconds: 300));
      expect(pushedRoutes, [AppRouteNames.transactionFeeBumping]);
      expect((pushedArguments.single as TransactionFeeBumpingRouteArgs).feeBumpingType, FeeBumpingType.rbf);
    });

    testWidgets('당겨서 새로고침으로 보정된 보낸 거래도 빨리 보내기(RBF)로 열린다', (tester) async {
      node.setSyncing(1, false);
      await openDetail(tester, _normalTransaction, blockHeight: 0);
      expect(find.text(t.quick_receive), findsOneWidget);

      node.refreshedRecord = correctedSentRecord();
      await tester.element(find.text(t.quick_receive)).read<TransactionDetailViewModel>().onRefresh();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text(t.quick_send), findsOneWidget);
      await tester.tap(find.text(t.quick_send));
      await tester.pump(const Duration(milliseconds: 300));
      expect((pushedArguments.single as TransactionFeeBumpingRouteArgs).feeBumpingType, FeeBumpingType.rbf);
    });
  });

  group('transaction actions with the app fonts', () {
    setUpAll(() async {
      for (final family in ['Pretendard', 'SpaceGrotesk']) {
        final loader = FontLoader(family);
        for (final weight in ['Regular', 'Bold']) {
          loader.addFont(
            Future.value(ByteData.sublistView(File('assets/fonts/$family-$weight.ttf').readAsBytesSync())),
          );
        }
        await loader.load();
      }
      await loadThaiTestFont();
      await loadCjkTestFont();
    });

    for (final locale in AppLocale.values) {
      for (final (size, scale) in [(const Size(320, 568), 2.0), (const Size(390, 844), 1.0)]) {
        testWidgets(
          '${locale.languageCode} ${size.width.toInt()}-$scale: input and output pagination keeps its compact actions',
          (tester) async {
            LocaleSettings.setLocaleSync(locale);
            addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
            final address = Transaction.parse(_normalTransaction).outputs.single.scriptPubKey.getAddress();
            await openDetail(
              tester,
              _normalTransaction,
              size: size,
              inputAddressList: List.generate(6, (i) => TransactionAddress(_knownInputs.first.address, 15000 + i)),
              outputAddressList: List.generate(5, (i) => TransactionAddress(address, 10000 + i)),
            );
            final title = find.text(t.transaction_detail_screen.input_output_detail_title);
            await tester.ensureVisible(title);
            await tester.pump();
            await expandInputOutput(tester);
            for (final label in [t.view_more, t.view_less]) {
              final actions = find.text(label);
              expect(actions, findsNWidgets(2));
              if (locale == AppLocale.th) expectThaiGlyphs(tester, actions.first);
              if (scale == 1) {
                final card = find.ancestor(of: actions.first, matching: find.byType(TransactionInputOutputCard)).first;
                expect(tester.getSize(card).height, label == t.view_more ? 337 : 433);
              }
              for (var i = 0; i < 2; i++) {
                expectCompactActionHeight(tester, actions.first);
                await tester.ensureVisible(actions.first);
                await tester.pump();
                await tester.tap(actions.first);
                await tester.pump();
              }
            }
            expect(find.text(t.view_more), findsNWidgets(2));
          },
          skip: (locale == AppLocale.ja && !hasCjkTestFont) || (locale == AppLocale.th && !hasThaiTestFont),
        );

        testWidgets(
          '${locale.languageCode} ${size.width.toInt()}-$scale: transaction actions stay on one line',
          (tester) async {
            LocaleSettings.setLocaleSync(locale);
            addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
            await openDetail(tester, _normalTransaction);
            tester.view
              ..physicalSize = size * 3
              ..devicePixelRatio = 3;
            for (var i = 0; i < 10; i++) {
              await tester.pump(const Duration(milliseconds: 100));
            }

            for (final text in [t.edit, t.view_mempool]) {
              final buttons = find.descendant(of: find.byType(CustomUnderlinedButton), matching: find.text(text));
              expect(buttons, findsWidgets);
              for (final element in buttons.evaluate().toList()) {
                final button = find.byElementPredicate((e) => e == element);
                await Scrollable.ensureVisible(element, alignment: .35);
                await tester.pump();
                expectDetailActionLayout(tester, button);
              }
            }
            if (locale == AppLocale.th) expectThaiGlyphs(tester, find.text(t.tx_memo));
            expect(tester.takeException(), isNull);
          },
          skip: (locale == AppLocale.ja && !hasCjkTestFont) || (locale == AppLocale.th && !hasThaiTestFont),
        );
      }
    }
  });
}
