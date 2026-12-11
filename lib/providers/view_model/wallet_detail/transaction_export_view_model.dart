import 'dart:io';
import 'dart:ui' as ui;

import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/report/transaction_report.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/view_model/settings/label_export_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/report/report_file_service.dart';
import 'package:coconut_wallet/services/report/transaction_csv.dart';
import 'package:coconut_wallet/widgets/features/report/report_pages.dart';
import 'package:flutter/widgets.dart';

enum TransactionExportFormat { csv, labels, pdf }

enum TransactionExportOutcome { shared, dismissed, nothingToExport, failed }

/// 거래 기록 내보내기(시트와 PDF 미리 보기가 함께 쓴다): 기간·지갑·형식 선택, 집계, 파일 만들기와 공유.
/// 언어·통화·단위는 앱 설정을 그대로 따르고, 당시 가치는 [closeOn]으로만 읽는다(새 네트워크 요청 없음).
class TransactionExportViewModel extends ChangeNotifier {
  TransactionExportViewModel({
    required WalletProvider walletProvider,
    required PreferenceProvider preferenceProvider,
    required PriceProvider priceProvider,
    required EntitlementService? entitlement,
    required ReportSafety Function(Set<int> walletIds) safety,
    required HistoricalCloseLookup closeOn,
    HistoricalClose Function(FiatCode fiat, int utcDay)? quoteOn,
    int? Function()? currentBlockHeight,
    Future<void> Function()? beforeExport,
    int? initialWalletId,
    ReportFileService fileService = const ReportFileService(),
    DateTime Function() now = DateTime.now,
  }) : _walletProvider = walletProvider,
       _preferenceProvider = preferenceProvider,
       _priceProvider = priceProvider,
       _entitlement = entitlement,
       _safety = safety,
       _closeOn = closeOn,
       _quoteOn = quoteOn,
       _currentBlockHeight = currentBlockHeight,
       _beforeExport = beforeExport,
       _fileService = fileService,
       _now = now,
       _walletId = initialWalletId {
    final order = preferenceProvider.walletOrder;
    wallets =
        walletProvider.walletItemList.toList()..sort((a, b) => order.indexOf(a.id).compareTo(order.indexOf(b.id)));
    _entitlement?.state.addListener(refresh);
  }

  final WalletProvider _walletProvider;
  final PreferenceProvider _preferenceProvider;
  final PriceProvider _priceProvider;
  final EntitlementService? _entitlement;
  final ReportSafety Function(Set<int> walletIds) _safety;
  final HistoricalCloseLookup _closeOn;

  /// 종가와 함께 없는 이유, 환율 기준일까지(Premium CSV의 시세 기준 칸). 없으면 [_closeOn]의 값만 쓴다
  final HistoricalClose Function(FiatCode fiat, int utcDay)? _quoteOn;
  final int? Function()? _currentBlockHeight;

  /// 파일을 만들기 전에 기다릴 일(아직 끝나지 않은 저장 시세 읽기)
  final Future<void> Function()? _beforeExport;
  final ReportFileService _fileService;
  final DateTime Function() _now;

  late final List<WalletItemBase> wallets;
  final _inputs = <int, ReportWalletInput>{};
  TransactionReport? _report;

  ReportPeriodKind _periodKind = ReportPeriodKind.all;
  DateTime? _customStart, _customEnd;
  int? _walletId;
  TransactionExportFormat _format = TransactionExportFormat.csv;
  bool _busy = false;
  bool _disposed = false;

  ReportPeriodKind get periodKind => _periodKind;

  /// null = 전체 지갑
  int? get walletId => _walletId;
  TransactionExportFormat get format => _format;
  bool get isBusy => _busy;
  BitcoinUnit get unit => _preferenceProvider.currentUnit;

  /// 학습용(regtest)에는 Premium이 없어 PDF 줄을 아예 보이지 않는다(M14)
  bool get showsPdf => _entitlement?.showsPremium == true;
  bool get isPremium => showsPdf && _entitlement!.state.value.isActive;

  ReportPeriod get period => ReportPeriod.of(_periodKind, _now(), customStart: _customStart, customEnd: _customEnd);

  /// 고른 지갑. 연 지갑이 그사이 사라졌으면 다른 지갑으로 넓히지 않고 빈 선택이 된다
  List<WalletItemBase> get _selected => _walletId == null ? wallets : wallets.where((w) => w.id == _walletId).toList();

  /// 리포트에 실리는 지갑 id(안전 쪽도 이 지갑들로만 좁힌다)
  Set<int> get selectedWalletIds => _selected.map((w) => w.id).toSet();

  TransactionReport get report => _report ??= _build();

  /// 주소 칸은 CSV에만 있다. 기간 안 거래의 입출력 주소를 지갑마다 한 번에 DB에 묻는다.
  /// 거래의 유형과 내 수수료를 정할 때, 같은 계정의 지갑들이 다르게 적은 거래를 다시 계산할 때도
  /// 같은 조회를 쓴다(PDF와 화면도)
  TransactionReport _build({bool withAddresses = false}) {
    final fiat = _preferenceProvider.selectedFiat;
    return TransactionReport.build(
      wallets: _selected.map(_inputOf).toList(),
      period: period,
      fiat: fiat,
      now: _now(),
      currentPrice: _priceProvider.getBitcoinPriceForFiat(fiat),
      closeOn: _closeOn,
      closeStatusOn: _quoteOn == null ? null : (fiat, day) => _quoteOn(fiat, day).status,
      ownedAddresses: (walletId, addresses) => _walletProvider.filterOwnedAddresses(walletId, addresses),
      addressColumn: withAddresses,
    );
  }

  /// Premium CSV는 거래가 없어도 그 기간 내내 보유했다면 연도별 요약(연말 보유량과 가치)만으로 내보낸다
  bool get exportsSummaryOnly => isPremium && report.rows.isEmpty && report.startHoldings > 0;

  ({int wallets, int transactions, int safety, int total}) get pageNumbers => reportPageNumbers(report);

  ReportWalletInput _inputOf(WalletItemBase wallet) =>
      _inputs[wallet.id] ??= () {
        // utxoId = txid + 출력 순번이라 앞 64자가 txid
        final tagsByUtxo = <String, List<String>>{};
        final tagsByTxid = <String, Set<String>>{};
        for (final tag in _walletProvider.getUtxoTags(wallet.id)) {
          for (final utxoId in tag.utxoIdList) {
            tagsByUtxo.putIfAbsent(utxoId, () => []).add(tag.name);
            if (utxoId.length >= 64) tagsByTxid.putIfAbsent(utxoId.substring(0, 64), () => {}).add(tag.name);
          }
        }
        // 거래 상세와 같은 규칙으로 블록 시각이 확인된 거래만 당시 가치를 낸다
        final transactions = _walletProvider.getTransactionRecordListWithBlockTimes(wallet.id);
        return ReportWalletInput(
          id: wallet.id,
          name: wallet.name,
          accountKey: wallet.accountKey,
          kind:
              wallet.hasLocalKey
                  ? t.wallet_home_screen.wallet_filter.hot
                  : wallet.walletType == WalletType.multiSignature
                  ? t.wallet_stack_list.multisig
                  : t.wallet_home_screen.wallet_filter.watch_only,
          transactions: transactions,
          replacedTxids: _walletProvider.getReplacedTransactionHashes(wallet.id),
          utxos: [
            for (final utxo in _walletProvider.getUtxoList(wallet.id))
              ReportUtxo(
                amount: utxo.amount,
                time: utxo.timestamp,
                tags: tagsByUtxo[utxo.utxoId] ?? const [],
                spentBy: utxo.status == UtxoStatus.outgoing ? utxo.spentByTransactionHash : null,
                outpoint: (txid: utxo.transactionHash, vout: utxo.index),
              ),
          ],
          tagsByTxid: tagsByTxid.map((txid, tags) => MapEntry(txid, tags.toList())),
        );
      }();

  @override
  void notifyListeners() {
    // 공유를 기다리는 사이 시트가 닫혔으면 알리지 않는다
    if (!_disposed) super.notifyListeners();
  }

  /// 지갑 자료, 시세, 권한이 바뀌었을 때: 다음에 읽을 때 DB와 시세 저장소를 다시 읽는다
  void refresh() {
    _inputs.clear();
    _report = null;
    notifyListeners();
  }

  void _changed() {
    _report = null;
    notifyListeners();
  }

  void selectPeriod(ReportPeriodKind kind) {
    if (kind == ReportPeriodKind.custom && _customStart == null) {
      // 직접 고르기의 첫 값: 지금 보이던 기간
      final current = report;
      _customStart = current.start;
      _customEnd = current.end;
    }
    _periodKind = kind;
    _changed();
  }

  void setCustomRange({DateTime? start, DateTime? end}) {
    _customStart = start ?? _customStart;
    _customEnd = end ?? _customEnd;
    if (_customStart != null && _customEnd != null && _customStart!.isAfter(_customEnd!)) {
      // 방금 고른 쪽에 다른 쪽을 맞춘다
      start != null ? _customEnd = _customStart : _customStart = _customEnd;
    }
    _periodKind = ReportPeriodKind.custom;
    _changed();
  }

  void selectWallet(int? walletId) {
    _walletId = walletId;
    _changed();
  }

  void selectFormat(TransactionExportFormat format) {
    _format = format;
    notifyListeners();
  }

  String _fileName(TransactionReport report, String kind, String extension) {
    String iso(DateTime day) => day.toIso8601String().substring(0, 10);
    return '${kind}_${iso(report.start)}_${iso(report.end)}.$extension';
  }

  Future<TransactionExportOutcome> _run(Future<TransactionExportOutcome> Function() export) async {
    if (_busy) return TransactionExportOutcome.failed;
    _busy = true;
    notifyListeners();
    try {
      await _beforeExport?.call();
      // 파일은 화면에 보이던 값이 아니라 지금의 DB와 시세로 만든다(결제하는 동안, 동기화하는 동안 바뀐 것까지)
      refresh();
      return await export();
    } catch (_) {
      return TransactionExportOutcome.failed;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// 파일을 다 만들었을 때 시트가 이미 닫혔으면 공유하지 않고 지운다
  Future<ReportShareResult> _shareFile(Future<File> pending, String mimeType, ui.Rect? origin) async {
    final file = await pending;
    if (_disposed) {
      await _fileService.discard(file);
      return ReportShareResult.dismissed;
    }
    return _fileService.shareAndDelete(file, mimeType, sharePositionOrigin: origin);
  }

  static TransactionExportOutcome _outcome(ReportShareResult result) =>
      result == ReportShareResult.dismissed ? TransactionExportOutcome.dismissed : TransactionExportOutcome.shared;

  Future<TransactionExportOutcome> _share(Future<File> pending, String mimeType, ui.Rect? origin) async =>
      _outcome(await _shareFile(pending, mimeType, origin));

  Future<TransactionExportOutcome> exportCsv({ui.Rect? sharePositionOrigin}) => _run(() async {
    if (report.rows.isEmpty && !exportsSummaryOnly) return TransactionExportOutcome.nothingToExport;
    final current = _build(withAddresses: true);
    // Premium은 상세 칸과 연도별 요약이 든 파일을, 무료·만료·학습용은 지금의 11칸 파일을 받는다
    final premium = isPremium;
    final height = _currentBlockHeight?.call();
    final csv =
        premium
            ? TransactionCsv.buildPremium(
              current,
              unit: unit,
              currentBlockHeight: height,
              quoteOn:
                  _quoteOn ??
                  (fiat, day) {
                    final price = _closeOn(fiat, day);
                    return HistoricalClose(
                      price == null ? CloseStatus.unavailable : CloseStatus.available,
                      price: price,
                    );
                  },
              now: _now(),
            )
            : TransactionCsv.build(current, unit: unit, currentBlockHeight: height);
    return _share(
      _fileService.writeText(
        csv,
        _fileName(current, premium ? 'coconut_care_plus_transactions' : 'coconut_transactions', 'csv'),
      ),
      'text/csv',
      sharePositionOrigin,
    );
  });

  /// 라벨(BIP-329)은 설정의 메모 내보내기와 같은 내용이다. 기간은 적용하지 않는다.
  /// 여기서는 임시 파일로만 만들어 공유가 끝나면 지우고, 백업 기록은 공유했을 때만 남긴다
  Future<TransactionExportOutcome> exportLabels({ui.Rect? sharePositionOrigin}) => _run(() async {
    final labels = LabelExportViewModel(
      walletProvider: _walletProvider,
    ).buildLabelsForWallets(selectedWalletIds.toList());
    if (labels == null) return TransactionExportOutcome.nothingToExport;
    final result = await _shareFile(
      _fileService.writeText(labels.content, 'coconut-labels.jsonl'),
      'application/jsonl',
      sharePositionOrigin,
    );
    // 플랫폼이 공유됐다고 확인해 준 때만 백업으로 친다
    if (result == ReportShareResult.shared) labels.markExported();
    return _outcome(result);
  });

  /// Premium일 때만. 쪽을 그림으로 구워 PDF로 묶고 공유한다
  Future<TransactionExportOutcome> exportPdf(ui.FlutterView view, {ui.Rect? sharePositionOrigin}) => _run(() async {
    if (!isPremium) return TransactionExportOutcome.failed;
    final current = report;
    if (current.rows.isEmpty) return TransactionExportOutcome.nothingToExport;
    final pages = buildReportPages(report: current, safety: _safety(selectedWalletIds), unit: unit, createdAt: _now());
    return _share(
      _fileService.writePdf(pages, view, _fileName(current, 'coconut_care_plus_report', 'pdf')),
      'application/pdf',
      sharePositionOrigin,
    );
  });

  @override
  void dispose() {
    _disposed = true;
    _entitlement?.state.removeListener(refresh);
    super.dispose();
  }
}
