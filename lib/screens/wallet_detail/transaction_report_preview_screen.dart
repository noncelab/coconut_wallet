import 'dart:ui' as ui;

import 'package:coconut_design_system/coconut_design_system.dart'
    hide CoconutAppBar, CoconutToast, CoconutToastLevel, CoconutUnderlinedButton;
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/report/transaction_report.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/transaction_export_view_model.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/screens/premium/premium_subscriber_intro_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/transaction_export_bottom_sheet.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutToast, CoconutToastLevel;
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:coconut_wallet/widgets/features/report/report_pages.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// PDF 리포트 미리 보기(무료 사용자가 시트의 PDF 줄을 누르면 열린다).
/// 1쪽은 내 실제 숫자로 또렷하게, 나머지 쪽은 흐린 축소판과 제목만 보여 준다.
/// `Premium으로 받기` → 기존 Premium 결제 화면 → 결제가 끝나면 바로 PDF를 만들어 공유한다.
class TransactionReportPreviewScreen extends StatefulWidget {
  const TransactionReportPreviewScreen({super.key, required this.viewModel});

  final TransactionExportViewModel viewModel;

  static Future<void> open(BuildContext context, TransactionExportViewModel viewModel) => Navigator.of(context).push(
    CupertinoPageRoute<void>(
      settings: const RouteSettings(name: AppRouteNames.transactionReportPreview),
      builder: (_) => TransactionReportPreviewScreen(viewModel: viewModel),
    ),
  );

  @override
  State<TransactionReportPreviewScreen> createState() => _TransactionReportPreviewScreenState();
}

class _TransactionReportPreviewScreenState extends State<TransactionReportPreviewScreen> {
  TransactionExportViewModel get _viewModel => widget.viewModel;

  // 집계가 바뀔 때만(시세나 지갑 자료가 새로 들어왔을 때) 쪽을 다시 만든다
  TransactionReport? _shown;
  late final ReportSafety _safety;
  List<Widget> _pages = const [];

  @override
  void initState() {
    super.initState();
    _safety = reportSafetyOf(context, _viewModel.selectedWalletIds);
  }

  List<Widget> _pagesOf(TransactionReport report) {
    if (!identical(report, _shown)) {
      _shown = report;
      _pages = buildReportPages(report: report, safety: _safety, unit: _viewModel.unit, createdAt: DateTime.now());
    }
    return _pages;
  }

  /// 1쪽 그림을 화면 읽기 기능이 읽을 수 있게 요약 숫자를 글로 준다
  String _summaryLabel(TransactionReport report) {
    final r = t.tx_export.report;
    final unit = _viewModel.unit;
    String amount(int sats, {bool signed = false}) => '${reportAmount(sats, unit, signed: signed)} ${unit.symbol}';
    final endValue = reportEndValue(report);
    return [
      r.title,
      r.tx_count(count: report.rows.length),
      '${t.tx_export.period} ${reportDate(report.start)} – ${reportDate(report.end)}',
      '${r.end_holdings} ${amount(report.endHoldings)}',
      '${r.current_value} ${reportFiat(report.currentValue, report.fiat)}',
      // 값이 없으면 – 대신 이유를 읽는다
      if (endValue != null) '${endValue.label} ${endValue.reason ?? endValue.value}',
      '${r.start_holdings} ${amount(report.startHoldings)}',
      '${r.received} ${amount(report.received, signed: true)}',
      '${r.sent} ${amount(-report.sent, signed: true)}',
      '${t.fee} ${amount(report.fees)}',
      '${r.net} ${amount(report.net, signed: true)}',
    ].join(', ');
  }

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

  void _handle(TransactionExportOutcome outcome) {
    if (!mounted) return;
    switch (outcome) {
      case TransactionExportOutcome.failed:
        _toast(t.tx_export.failed);
      // 결제하는 사이 내보낼 거래가 없어졌을 때도 조용히 끝내지 않는다(시트와 같은 안내)
      case TransactionExportOutcome.nothingToExport:
        _toast(t.tx_export.empty);
      case TransactionExportOutcome.shared:
      case TransactionExportOutcome.dismissed:
    }
  }

  Future<void> _getPdf() async {
    if (!_viewModel.isPremium) {
      // 결제 화면에 있는 동안 Premium이 켜진 적이 있는지(완료 화면이 PDF를 예고했는지)
      var turnedOn = false;
      void watch() => turnedOn |= _viewModel.isPremium;
      _viewModel.addListener(watch);
      await PremiumPaywallScreen.open(context, source: PaywallSource.report);
      _viewModel.removeListener(watch);
      if (!mounted) return;
      // 결제(또는 복원)가 끝나 Premium이 켜졌을 때만 이어서 만든다
      if (!_viewModel.isPremium) {
        // 켜졌다가 확인 전에 꺼졌으면 PDF가 안 나오는 이유를 알린다. 결제하지 않고 닫았으면 아무 안내도 없다
        if (turnedOn) {
          final expired = context.read<EntitlementService?>()?.state.value.status == PremiumStatus.expired;
          _toast(expired ? t.premium.subscription.expired_title : t.premium.subscription.none_title);
        }
        return;
      }
    }
    _handle(await _viewModel.exportPdf(View.of(context), sharePositionOrigin: _shareOrigin));
  }

  Future<void> _exportCsv() async => _handle(await _viewModel.exportCsv(sharePositionOrigin: _shareOrigin));

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final e = t.tx_export;
    return ListenableBuilder(
      listenable: _viewModel,
      builder: (context, _) {
        final vm = _viewModel;
        final report = vm.report;
        final numbers = vm.pageNumbers;
        final pages = _pagesOf(report);
        final premium = vm.isPremium;
        // 작은 그림 세 장: 기간이 두 해 이상이면 연도별 표(2쪽)부터 보여 준다
        final sections = [
          if (report.years.length > 1) (2, e.report.yearly_title),
          (numbers.wallets, e.report.wallets_title),
          (numbers.transactions, e.report.tx_title),
          if (report.years.length == 1) (numbers.safety, e.report.safety_title),
        ];
        return Scaffold(
          backgroundColor: colors.background,
          appBar: CoconutAppBar.build(
            context: context,
            title: e.pdf_title,
            actionButtonList: const [
              Padding(
                padding: EdgeInsets.only(right: 16),
                child: PremiumIntroLink(source: PaywallSource.report, child: PremiumChip()),
              ),
            ],
          ),
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 300),
                          layoutBuilder:
                              (current, previous) => Stack(
                                alignment: Alignment.centerLeft,
                                children: [...previous, if (current != null) current],
                              ),
                          child: Text(
                            premium ? e.preview_ready : e.preview_title,
                            key: ValueKey(premium),
                            style: CoconutTypography.heading4_18_Bold.setColor(colors.primaryText),
                          ),
                        ),
                        CoconutLayout.spacing_100h,
                        Text(
                          '${reportDate(report.start)} – ${reportDate(report.end)}, '
                          '${e.preview_summary(wallets: report.walletNames.length, count: report.rows.length)}',
                          style: CoconutTypography.body3_12.setColor(colors.secondaryText),
                        ),
                        if (!premium) ...[
                          CoconutLayout.spacing_100h,
                          Text(
                            e.preview_premium_csv,
                            key: const ValueKey('tx-report-premium-csv-note'),
                            style: CoconutTypography.body3_12.setColor(colors.secondaryText),
                          ),
                        ],
                        CoconutLayout.spacing_400h,
                        _PageThumbnail(
                          key: const ValueKey('tx-report-page-1'),
                          page: pages.first,
                          semanticsLabel: _summaryLabel(report),
                        ),
                        CoconutLayout.spacing_200h,
                        Row(
                          children: [
                            for (final (i, (number, title)) in sections.indexed) ...[
                              if (i > 0) CoconutLayout.spacing_200w,
                              Expanded(
                                child: _PageThumbnail(
                                  key: ValueKey('tx-report-section-$i'),
                                  page: pages[number - 1],
                                  aspectRatio: 1.24,
                                  blurred: !premium,
                                  label: e.preview_page(page: number),
                                  title: title,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InlineActionButton(
                        key: const ValueKey('tx-report-get'),
                        isActive: !vm.isBusy && report.rows.isNotEmpty,
                        onPressed: _getPdf,
                        text:
                            vm.isBusy
                                ? null
                                : premium
                                ? e.preview_export
                                : e.preview_get,
                        child:
                            vm.isBusy
                                ? InlineLoadingIndicator(
                                  padding: EdgeInsets.zero,
                                  color: colors.buttonPrimaryDisabledForeground,
                                  radius: 9,
                                )
                                : null,
                      ),
                      CoconutLayout.spacing_200h,
                      // CSV는 무료라서 이 화면에서도 늘 보인다
                      Center(
                        child: CoconutUnderlinedButton(
                          key: const ValueKey('tx-report-csv'),
                          text: e.preview_csv,
                          textStyle: CoconutTypography.body2_14,
                          isActive: !vm.isBusy,
                          wrapLabel: true,
                          onTap: _exportCsv,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 리포트 쪽을 화면 너비에 맞춰 줄여 보여 준다. [aspectRatio]가 있으면 쪽의 위쪽만 보인다.
class _PageThumbnail extends StatelessWidget {
  const _PageThumbnail({
    super.key,
    required this.page,
    this.aspectRatio,
    this.blurred = false,
    this.label,
    this.title,
    this.semanticsLabel,
  });

  final Widget page;
  final double? aspectRatio;
  final bool blurred;
  final String? label;
  final String? title;

  /// 쪽 그림 대신 읽어 줄 글. 없으면 [label]과 [title]을 읽는다
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final ratio = aspectRatio ?? reportPageSize.aspectRatio;
    return Semantics(
      container: true,
      image: true,
      label: semanticsLabel ?? '$label, $title',
      child: ExcludeSemantics(child: _build(context, ratio)),
    );
  }

  Widget _build(BuildContext context, double ratio) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(aspectRatio == null ? 10 : 6),
      child: AspectRatio(
        aspectRatio: ratio,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 결제가 끝나면 흐림이 서서히 걷힌다
            TweenAnimationBuilder<double>(
              tween: Tween(end: blurred ? 6 : 0),
              duration: const Duration(milliseconds: 400),
              curve: Curves.easeOutCubic,
              builder:
                  (context, sigma, child) =>
                      sigma < 0.05
                          ? child!
                          : ImageFiltered(
                            imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
                            child: child,
                          ),
              child: ExcludeSemantics(
                child: FittedBox(
                  fit: BoxFit.fitWidth,
                  alignment: Alignment.topCenter,
                  clipBehavior: Clip.hardEdge,
                  child: RepaintBoundary(child: page),
                ),
              ),
            ),
            if (label != null)
              AnimatedOpacity(
                opacity: blurred ? 1 : 0,
                duration: const Duration(milliseconds: 400),
                curve: Curves.easeOutCubic,
                child: ColoredBox(
                  // 흐린 쪽 위에서도 제목이 읽히게 밝은 막을 깐다(쪽은 늘 밝은 바탕)
                  color: Colors.white.withValues(alpha: 0.72),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    // 큰 글자에서도 칸 밖으로 나가지 않게 줄여 넣는다
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(label!, style: CoconutTypography.body3_12.setColor(Colors.black54)),
                          Text(title!, style: CoconutTypography.body2_14_Bold.setColor(Colors.black)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
