import 'dart:async';

import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutToast, CoconutToastLevel;
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/screens/premium/premium_subscriber_intro_screen.dart';
import 'package:coconut_wallet/model/report/transaction_report.dart';
import 'package:coconut_wallet/model/safety/safety_check.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/rescue_ready_provider.dart';
import 'package:coconut_wallet/providers/safety_provider.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/transaction_export_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/wallet_detail/transaction_report_preview_screen.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/price_history/price_history_files.dart';
import 'package:coconut_wallet/services/report/report_file_service.dart';
import 'package:coconut_wallet/services/report/stored_price_history.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutToast, CoconutToastLevel;
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:coconut_wallet/widgets/features/report/report_pages.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:coconut_wallet/widgets/features/safety/wallet_health_cards.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

const _quick = Duration(milliseconds: 220);
const _ease = Curves.easeOutCubic;

/// 리포트 안전 쪽에 실을 값을 기존 서비스에서 읽는다(점수, 비상 이동 준비, 유비키 잠금, 점검 항목).
/// 지갑별 점검과 비상 이동은 리포트에 실리는 지갑([walletIds])의 것만 싣는다. 고르지 않은 지갑의 이름과 상태는
/// 파일에 들어가지 않는다. 점수와 유비키 잠금은 기기 전체의 값이라 쪽에 그렇게 적는다.
/// 저장된 점수 기록이 없어서 지금 점수만 싣는다. 키·복구 문구·주소는 읽지 않는다.
ReportSafety reportSafetyOf(BuildContext context, Set<int> walletIds) {
  final safety = context.read<SafetyProvider?>();
  final report = safety?.report;
  final wallets = context.read<WalletProvider>().walletItemList;
  final lock = YubikeyLockService.instance.snapshot.value.state;
  final keys = lock?.credentials ?? const [];
  bool included(SafetyCheckResult check) => check.walletId == null || walletIds.contains(check.walletId);
  String nameOf(SafetyCheckResult check) {
    final wallet = wallets.where((w) => w.id == check.walletId).firstOrNull;
    return wallet == null ? safetyCheckName(check.id) : '${safetyCheckName(check.id)} (${wallet.name})';
  }

  final drafts = context.read<RescueReadyProvider?>()?.drafts ?? const {};
  return ReportSafety(
    score: report?.score,
    evaluatedAt: report?.score == null ? null : report?.evaluatedAt,
    rescueDestinationCount: safety?.state.rescue.keys.where(walletIds.contains).length ?? 0,
    rescueReadyCount: drafts.entries.where((d) => walletIds.contains(d.key) && d.value.blocker == null).length,
    yubikeyOn: lock?.isEnabled ?? false,
    yubikeySince: keys.isEmpty ? null : keys.map((k) => k.createdAt).reduce((a, b) => a.isBefore(b) ? a : b).toLocal(),
    yubikeyCount: keys.length,
    checks: [
      for (final check in (report?.reviewItems ?? const <SafetyCheckResult>[]).where(included))
        (name: nameOf(check), passed: false),
      for (final check in (report?.allGoodItems ?? const <SafetyCheckResult>[]).where(included))
        (name: nameOf(check), passed: true),
    ],
  );
}

/// 거래 기록 내보내기 시트: 기간, 지갑, 형식(CSV, 라벨, PDF 리포트)
class TransactionExportBottomSheet extends StatefulWidget {
  const TransactionExportBottomSheet({super.key, required this.viewModel});

  final TransactionExportViewModel viewModel;

  /// [walletId]가 있으면 그 지갑을 기본으로 고른다
  static Future<void> open(
    BuildContext context, {
    int? walletId,
    ReportFileService fileService = const ReportFileService(),
    PriceHistoryFiles? priceFiles,
    DateTime Function() now = DateTime.now,
  }) {
    final quotes = context.read<PriceHistoryQuotes?>();
    final node = context.read<NodeProvider?>();
    final fiat = context.read<PreferenceProvider>().selectedFiat;
    // 앱 시작 직후 메모리에 아직 올라오지 않은 종가는 기기에 저장된 파일에서 읽는다.
    PriceHistoryQuotes? stored;
    late final Future<void> reading;
    late final TransactionExportViewModel viewModel;
    // 값이 있는 쪽을 쓴다(메모리 먼저). 둘 다 없으면 없는 이유를 아는 쪽(기록 없음, 내일 표시)을 따른다
    HistoricalClose quoteOn(FiatCode fiat, int day) {
      final known = [quotes?.closeOn(fiat, day), stored?.closeOn(fiat, day)].nonNulls;
      return known.where((quote) => quote.price != null).firstOrNull ??
          known.where((quote) => quote.status != CloseStatus.unavailable).firstOrNull ??
          const HistoricalClose(CloseStatus.unavailable);
    }

    viewModel = TransactionExportViewModel(
      walletProvider: context.read<WalletProvider>(),
      preferenceProvider: context.read<PreferenceProvider>(),
      priceProvider: context.read<PriceProvider>(),
      entitlement: context.read<EntitlementService?>(),
      safety: (walletIds) => reportSafetyOf(context, walletIds),
      // 거래 상세와 같은 시세 저장소를 읽기만 한다. 여기서 시세를 받지 않는다
      closeOn: (fiat, day) => quoteOn(fiat, day).price,
      quoteOn: quoteOn,
      // 노드가 이미 알고 있는 블록 높이. 내보내려고 다시 묻지 않는다
      currentBlockHeight: () => (node?.currentBlockHeight ?? 0) > 0 ? node!.currentBlockHeight : null,
      beforeExport: () => reading,
      initialWalletId: walletId,
      fileService: fileService,
      now: now,
    );
    var open = true;
    quotes?.addListener(viewModel.refresh);
    // 저장 시세 읽기. 파일을 만들 때는 이 읽기가 끝나기를 기다린다(beforeExport)
    reading = readStoredPriceHistory(fiat, files: priceFiles, now: now).then((loaded) {
      stored = loaded;
      if (open) viewModel.refresh();
    }, onError: (_) {});
    // 시트가 열려 있는 동안 동기화로 거래가 들어오면 다시 센다(첫 입금 뒤 버튼이 켜지게). 잦은 알림은 한 번으로 모은다
    Timer? pending;
    void walletsChanged() {
      pending?.cancel();
      pending = Timer(const Duration(milliseconds: 300), () {
        if (open) viewModel.refresh();
      });
    }

    final wallets = context.read<WalletProvider>()..addListener(walletsChanged);
    final syncing = node?.syncStateStream.listen((_) => walletsChanged());
    unawaited(fileService.sweepExpired().catchError((_) {}));
    // 제목이 긴 언어와 큰 글자에서도 잘리지 않게 손잡이와 제목을 시트 안에서 직접 그린다
    return CommonBottomSheets.showBottomSheet_100<void>(
      context: context,
      screenName: '/transaction-export',
      isDismissible: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      child: TransactionExportBottomSheet(viewModel: viewModel),
    ).whenComplete(() {
      open = false;
      pending?.cancel();
      wallets.removeListener(walletsChanged);
      syncing?.cancel();
      quotes?.removeListener(viewModel.refresh);
      viewModel.dispose();
    });
  }

  @override
  State<TransactionExportBottomSheet> createState() => _TransactionExportBottomSheetState();
}

class _TransactionExportBottomSheetState extends State<TransactionExportBottomSheet> {
  TransactionExportViewModel get _viewModel => widget.viewModel;

  Rect? get _shareOrigin {
    final box = context.findRenderObject();
    return box is RenderBox && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
  }

  void _toast(String text) => CoconutToast.showToast(
    context: context,
    text: text,
    isVisibleIcon: true,
    iconPath: CommonStateIconPath.circleInfo,
    level: CoconutToastLevel.info,
  );

  Future<void> _openPreview() async {
    if (!_viewModel.isBusy) await TransactionReportPreviewScreen.open(context, _viewModel);
  }

  Future<void> _export() async {
    final format = _viewModel.format;
    if (format == TransactionExportFormat.pdf && !_viewModel.isPremium) return _openPreview();
    final outcome = await switch (format) {
      TransactionExportFormat.csv => _viewModel.exportCsv(sharePositionOrigin: _shareOrigin),
      TransactionExportFormat.labels => _viewModel.exportLabels(sharePositionOrigin: _shareOrigin),
      TransactionExportFormat.pdf => _viewModel.exportPdf(View.of(context), sharePositionOrigin: _shareOrigin),
    };
    if (!mounted) return;
    switch (outcome) {
      case TransactionExportOutcome.shared:
        final route = ModalRoute.of(context);
        if (route == null || !route.isActive) return;
        if (route.isCurrent) {
          Navigator.of(context).pop();
        } else {
          Navigator.of(context).removeRoute(route);
        }
      case TransactionExportOutcome.nothingToExport:
        _toast(
          format == TransactionExportFormat.labels ? t.label_export_screen.no_labels_to_export : t.tx_export.empty,
        );
      case TransactionExportOutcome.failed:
        _toast(t.tx_export.failed);
      case TransactionExportOutcome.dismissed:
    }
  }

  Future<void> _pickDate({required bool start}) async {
    final report = _viewModel.report;
    final picked = await _ExportDateSheet.open(
      context,
      title: start ? t.tx_export.start_date : t.tx_export.end_date,
      initial: start ? report.start : report.end,
    );
    if (mounted && picked != null) _viewModel.setCustomRange(start: start ? picked : null, end: start ? null : picked);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final e = t.tx_export;
    return ListenableBuilder(
      listenable: _viewModel,
      builder: (context, _) {
        final vm = _viewModel;
        final report = vm.report;
        final labels = vm.format == TransactionExportFormat.labels;
        final custom = vm.periodKind == ReportPeriodKind.custom;
        final count = report.rows.length;
        final summaryOnly = vm.format == TransactionExportFormat.csv && vm.exportsSummaryOnly;
        final summary = switch (vm.format) {
          TransactionExportFormat.labels => e.count_labels,
          _ when summaryOnly => e.count_csv_summary_only,
          _ when count == 0 => e.empty,
          TransactionExportFormat.csv => e.count_csv(count: count),
          TransactionExportFormat.pdf => e.count_pdf(count: count),
        };

        Widget label(String text) => Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Text(text, style: CoconutTypography.body3_12.setColor(colors.secondaryText)),
        );

        Widget date(DateTime day, {required bool start}) => GestureDetector(
          key: ValueKey(start ? 'tx-export-start' : 'tx-export-end'),
          behavior: HitTestBehavior.opaque,
          onTap: custom ? () => _pickDate(start: start) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              reportDate(day),
              style: CoconutTypography.body3_12_Number
                  .setColor(custom ? colors.primaryText : colors.secondaryText)
                  .copyWith(
                    decoration: custom ? TextDecoration.underline : TextDecoration.none,
                    decorationColor: colors.primaryText,
                  ),
            ),
          ),
        );

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Center(
                child: Container(
                  width: 55,
                  height: 4,
                  decoration: BoxDecoration(color: colors.bottomSheetHandle, borderRadius: BorderRadius.circular(4)),
                ),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Semantics(
                        header: true,
                        child: Text(
                          e.title,
                          textAlign: TextAlign.center,
                          style: CoconutTypography.heading4_18_Bold.setColor(colors.primaryText),
                        ),
                      ),
                    ),
                    // 라벨 파일은 기간으로 나누지 않아서 기간 고르기를 흐리게 둔다
                    IgnorePointer(
                      ignoring: labels,
                      child: AnimatedOpacity(
                        opacity: labels ? 0.35 : 1,
                        duration: _quick,
                        curve: _ease,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(e.period, style: CoconutTypography.body3_12.setColor(colors.secondaryText)),
                            ),
                            _ChoiceGrid(
                              keyPrefix: 'tx-export-period',
                              labels: [t.all, e.this_year, e.last_year, e.custom],
                              selected: vm.periodKind.index,
                              onSelected: (i) => vm.selectPeriod(ReportPeriodKind.values[i]),
                            ),
                            Row(
                              children: [
                                date(report.start, start: true),
                                Text(' – ', style: CoconutTypography.body3_12.setColor(colors.secondaryText)),
                                date(report.end, start: false),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (vm.wallets.length > 1) ...[
                      label(t.tx_export.wallet),
                      _ChoiceGrid(
                        keyPrefix: 'tx-export-wallet',
                        labels: [e.all_wallets, for (final w in vm.wallets) w.name],
                        selected:
                            vm.walletId == null
                                ? 0
                                : vm.selectedWalletIds.isEmpty
                                ? -1
                                : 1 + vm.wallets.indexWhere((w) => w.id == vm.walletId),
                        onSelected: (i) => vm.selectWallet(i == 0 ? null : vm.wallets[i - 1].id),
                        maxColumns: 3,
                      ),
                    ],
                    label(e.format),
                    _FormatRow(
                      key: const ValueKey('tx-export-format-csv'),
                      title: 'CSV',
                      body: vm.isPremium ? e.csv_body_premium : e.csv_body,
                      selected: vm.format == TransactionExportFormat.csv,
                      onTap: () => vm.selectFormat(TransactionExportFormat.csv),
                    ),
                    _FormatRow(
                      key: const ValueKey('tx-export-format-labels'),
                      title: e.labels_title,
                      body: e.labels_body,
                      selected: labels,
                      onTap: () => vm.selectFormat(TransactionExportFormat.labels),
                    ),
                    if (vm.showsPdf)
                      _FormatRow(
                        key: const ValueKey('tx-export-format-pdf'),
                        title: e.pdf_title,
                        body:
                            vm.isPremium
                                ? (vm.report.years.length > 1
                                    ? e.pdf_body_premium_yearly(count: vm.pageNumbers.total)
                                    : e.pdf_body_premium(count: vm.pageNumbers.total))
                                : e.pdf_body_free(count: vm.pageNumbers.total),
                        selected: vm.isPremium && vm.format == TransactionExportFormat.pdf,
                        premium: vm.isPremium,
                        trailing: vm.isPremium ? null : const PremiumChip(),
                        // 무료: 고르지 않고 내 숫자로 만든 미리 보기를 연다
                        onTap: vm.isPremium ? () => vm.selectFormat(TransactionExportFormat.pdf) : _openPreview,
                      ),
                    CoconutLayout.spacing_200h,
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 16 + MediaQuery.paddingOf(context).bottom),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AnimatedSwitcher(
                    duration: _quick,
                    switchInCurve: _ease,
                    switchOutCurve: _ease,
                    child: Text(
                      summary,
                      key: ValueKey(summary),
                      textAlign: TextAlign.center,
                      style: CoconutTypography.body3_12.setColor(colors.secondaryText),
                    ),
                  ),
                  // 당시 가치를 채우지 못한 거래가 있으면 파일이 아니라 여기서 알린다
                  AnimatedSize(
                    duration: _quick,
                    curve: _ease,
                    alignment: Alignment.topCenter,
                    child:
                        !labels && report.missingValueCount > 0
                            ? Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                e.csv.note_missing,
                                key: const ValueKey('tx-export-missing-note'),
                                textAlign: TextAlign.center,
                                style: CoconutTypography.body3_12.setColor(colors.tertiaryText),
                              ),
                            )
                            : const SizedBox(width: double.infinity),
                  ),
                  CoconutLayout.spacing_300h,
                  InlineActionButton(
                    key: const ValueKey('tx-export-submit'),
                    isActive: !vm.isBusy && (labels || count > 0 || summaryOnly),
                    onPressed: _export,
                    text: vm.isBusy ? null : t.export,
                    child:
                        vm.isBusy
                            ? InlineLoadingIndicator(
                              padding: EdgeInsets.zero,
                              color: colors.buttonPrimaryDisabledForeground,
                              radius: 9,
                            )
                            : null,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 같은 너비 선택 칸. 글자가 커지거나 길어 한 줄에 다 못 들어가면 줄을 나눈다(잘리거나 줄어들지 않게)
class _ChoiceGrid extends StatelessWidget {
  const _ChoiceGrid({
    required this.keyPrefix,
    required this.labels,
    required this.selected,
    required this.onSelected,
    this.maxColumns,
  });

  final String keyPrefix;
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  final int? maxColumns;

  static const _gap = 6.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    const style = CoconutTypography.body2_14;
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        var widest = 0.0;
        for (final label in labels) {
          final painter = TextPainter(
            text: TextSpan(text: label, style: style),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          if (painter.width > widest) widest = painter.width;
          painter.dispose();
        }
        var columns = (maxColumns ?? labels.length).clamp(1, labels.length);
        while (columns > 1 && (constraints.maxWidth - _gap * (columns - 1)) / columns < widest + 20) {
          columns--;
        }
        final width = (constraints.maxWidth - _gap * (columns - 1)) / columns;
        return Wrap(
          spacing: _gap,
          runSpacing: _gap,
          children: [
            for (var i = 0; i < labels.length; i++)
              Semantics(
                button: true,
                selected: i == selected,
                child: GestureDetector(
                  key: ValueKey('$keyPrefix-$i'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelected(i),
                  child: AnimatedContainer(
                    duration: _quick,
                    curve: _ease,
                    // 반올림 오차로 마지막 칸이 다음 줄로 밀리지 않게 조금 줄인다
                    width: width - 0.01,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    decoration: BoxDecoration(
                      color: i == selected ? colors.chipSelectedBackground : colors.chipUnselectedBackground,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: AnimatedDefaultTextStyle(
                      duration: _quick,
                      curve: _ease,
                      style: (i == selected ? CoconutTypography.body2_14_Bold : style).setColor(
                        i == selected ? colors.chipSelectedText : colors.chipUnselectedText,
                      ),
                      textAlign: TextAlign.center,
                      // 한 줄에 하나씩 놓일 만큼 긴 이름은 여러 줄로 다 보여 준다(끝만 다른 이름이 같은 말줄임표가 되지 않게)
                      maxLines: columns == 1 ? null : 1,
                      overflow: columns == 1 ? TextOverflow.clip : TextOverflow.ellipsis,
                      child: Text(labels[i]),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _FormatRow extends StatelessWidget {
  const _FormatRow({
    super.key,
    required this.title,
    required this.body,
    required this.selected,
    required this.onTap,
    this.premium = false,
    this.trailing,
  });

  final String title;
  final String body;
  final bool selected;
  final VoidCallback onTap;

  /// 제목 옆에 Premium 표시
  final bool premium;

  /// 없으면 선택 동그라미
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    // 큰 글자에서는 알약이 옆에 있으면 설명이 좁은 기둥이 된다. 설명 아래로 내린다
    final trailingBelow = trailing != null && MediaQuery.textScalerOf(context).scale(10) > 13;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        button: true,
        selected: selected,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedContainer(
            duration: _quick,
            curve: _ease,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: colors.surfaceBottomSheetElevated,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: selected ? colors.primary : Colors.transparent, width: 1.5),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(title, style: CoconutTypography.body1_16_Bold.setColor(colors.primaryText)),
                          ),
                          if (premium) ...[
                            CoconutLayout.spacing_100w,
                            const PremiumIntroLink(source: PaywallSource.report, child: PremiumMark(size: 12)),
                          ],
                        ],
                      ),
                      CoconutLayout.spacing_50h,
                      Text(body, style: CoconutTypography.body3_12.setColor(colors.secondaryText)),
                      if (trailingBelow) ...[CoconutLayout.spacing_200h, trailing!],
                    ],
                  ),
                ),
                if (!trailingBelow) CoconutLayout.spacing_300w,
                if (trailingBelow)
                  const SizedBox.shrink()
                else
                  trailing ??
                      AnimatedContainer(
                        duration: _quick,
                        curve: _ease,
                        width: 20,
                        height: 20,
                        padding: const EdgeInsets.all(3.5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: selected ? colors.primary : colors.iconDisabled, width: 1.5),
                        ),
                        child: AnimatedOpacity(
                          opacity: selected ? 1 : 0,
                          duration: _quick,
                          curve: _ease,
                          child: DecoratedBox(decoration: BoxDecoration(color: colors.primary, shape: BoxShape.circle)),
                        ),
                      ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 기간을 직접 고를 때의 날짜 휠. 목표 날짜 시트와 같은 모양이고, 휠은 글자 배율을 따르지 않는다(칸 높이가 고정)
class _ExportDateSheet extends StatefulWidget {
  const _ExportDateSheet({required this.initial});

  final DateTime initial;

  static Future<DateTime?> open(BuildContext context, {required String title, required DateTime initial}) =>
      CommonBottomSheets.showBottomSheet<DateTime>(
        context: context,
        screenName: '/transaction-export/date',
        title: title,
        showCloseButton: true,
        child: _ExportDateSheet(initial: initial),
      );

  @override
  State<_ExportDateSheet> createState() => _ExportDateSheetState();
}

class _ExportDateSheetState extends State<_ExportDateSheet> {
  // 비트코인 첫 블록 날부터 오늘까지
  static final _first = DateTime(2009, 1, 3);
  late final DateTime _last = DateUtils.dateOnly(DateTime.now());
  late DateTime _value = _clamp(DateUtils.dateOnly(widget.initial));

  DateTime _clamp(DateTime day) => day.isBefore(_first) ? _first : (day.isAfter(_last) ? _last : day);

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 216,
            child: MediaQuery.withNoTextScaling(
              // 앱은 기본(영어) Cupertino 문구만 등록한다. 날짜 휠만 앱 언어로 보여 준다.
              child: Localizations.override(
                context: context,
                locale: LocaleSettings.currentLocale.flutterLocale,
                delegates: const [GlobalCupertinoLocalizations.delegate],
                child: CupertinoTheme(
                  data: CupertinoThemeData(
                    brightness: Theme.of(context).brightness,
                    textTheme: CupertinoTextThemeData(
                      dateTimePickerTextStyle: CoconutTypography.heading4_18.copyWith(color: colors.primaryText),
                    ),
                  ),
                  child: CupertinoDatePicker(
                    key: const ValueKey('tx-export-date-picker'),
                    mode: CupertinoDatePickerMode.date,
                    initialDateTime: _value,
                    minimumDate: _first,
                    maximumDate: _last,
                    onDateTimeChanged: (date) => _value = _clamp(DateUtils.dateOnly(date)),
                  ),
                ),
              ),
            ),
          ),
          CoconutLayout.spacing_400h,
          InlineActionButton(
            key: const ValueKey('tx-export-date-done'),
            text: t.complete,
            onPressed: () => Navigator.of(context).pop(_value),
          ),
        ],
      ),
    );
  }
}
