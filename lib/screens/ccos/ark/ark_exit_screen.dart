import 'dart:math';

import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_exit_addresses.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_board.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_fill_source.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_exit_reminder_sheet.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_exit_fee_return_row.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_backup_nudge.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_exit_vtxo_sheet.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_expiry_text.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_move_parts.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_wallet_navigation.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/utils/clipboard_copy_util.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/info/info_section.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_exit_tx_cells.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_glow.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_info_row.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_info_tooltip.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_result_layout.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_signed_amount.dart';
import 'package:coconut_wallet/widgets/common/skeleton_box.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';

/// 서버 없이 출금(설정 안). 출금 전이면 안내, 시작했으면 진행 단계, 끝났으면 완료
class ArkExitScreen extends StatefulWidget {
  const ArkExitScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      settings: const RouteSettings(name: AnalyticsScreenNames.ccosArkWalletExit),
      builder: (_) => const ArkExitScreen(),
    ),
  );

  @override
  State<ArkExitScreen> createState() => _ArkExitScreenState();
}

class _ArkExitScreenState extends State<ArkExitScreen> {
  /// 보고 있던 결과. 다 끝나 지난 출금으로 정리돼도 확인을 누를 때까지 그대로 둠
  ArkExitSession? _result;

  @override
  Widget build(BuildContext context) {
    final wallet = context.watch<ArkWalletProvider>();
    final session = wallet.exit;
    if (session != null && (session.phase == ArkExitPhase.done || session.isClaimSubmitted)) {
      _result = session;
    } else if (session != null) {
      _result = null;
    } else if (_result case final shown?) {
      _result = wallet.filedExit(shown) ?? shown;
    }
    final result = _result;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child:
          result != null
              ? KeyedSubtree(
                key: const ValueKey('exit-done'),
                child: _ArkExitDoneView(session: result, onDismiss: wallet.acknowledgeExit),
              )
              : KeyedSubtree(key: const ValueKey('exit-progress'), child: _scaffold(context, session)),
    );
  }

  Widget _scaffold(BuildContext context, ArkExitSession? session) {
    return Scaffold(
      backgroundColor: context.coconutColors.background,
      appBar: CoconutAppBar.build(
        context: context,
        backgroundColor: context.coconutColors.background,
        title: t.ark_wallet.exit_title,
      ),
      body: session == null ? const _ArkExitIntro() : _ArkExitProgressView(session: session),
    );
  }
}

/// 노아의 경고 화면처럼 무엇인지와 네 가지 사실, 그리고 언제까지 시작해야 하는지
class _ArkExitIntro extends StatefulWidget {
  const _ArkExitIntro();

  @override
  State<_ArkExitIntro> createState() => _ArkExitIntroState();
}

class _ArkExitIntroState extends State<_ArkExitIntro> {
  ArkExitQuote? _quote;
  bool _failed = false;
  late final bool _reserveTimeLine;

  @override
  void initState() {
    super.initState();
    final wallet = context.read<ArkWalletProvider>();
    _reserveTimeLine = !wallet.isServerInfoMissing;
    wallet
        .estimateExit()
        .then((quote) {
          if (mounted) setState(() => _quote = quote);
        })
        .catchError((Object error) {
          Logger.error('ArkExitScreen: estimate failed: $error');
          if (mounted) setState(() => _failed = true);
        });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final wallet = context.watch<ArkWalletProvider>();
    final quote = _quote;
    final delay = quote?.exitDelta;
    final firstExpiry = quote?.firstExpiryHeight;
    final blocksToExpiry = firstExpiry == null || wallet.tipHeight == null ? null : firstExpiry - wallet.tipHeight!;
    final expiryTight = blocksToExpiry != null && quote != null && blocksToExpiry <= arkExitBlocksNeeded(quote);
    final problem =
        _failed
            ? t.ark_wallet.problem_fee
            : quote != null && quote.vtxoIds.isEmpty
            ? t.ark_wallet.exit_nothing
            : null;
    return Stack(
      children: [
        ListView(
          padding: EdgeInsets.fromLTRB(16, 8, 16, FixedBottomButton.scrollBottomPadding(context)),
          children: [
            Text(
              TextUtils.preventLineBreakInsideWords(t.ark_wallet.exit_intro),
              style: CoconutTypography.body2_14.setColor(colors.secondaryText),
            ),
            CoconutLayout.spacing_500h,
            _ArkExitFact(
              iconPath: CommonStateIconPath.clock,
              title: t.ark_wallet.exit_fact_time,
              line:
                  delay != null || (_reserveTimeLine && quote == null && !_failed)
                      ? _ArkExitTimeLine(delay: delay)
                      : null,
              animateLine: true,
            ),
            _ArkExitFact(
              iconPath: FeatureTransactionIconPath.receipt,
              title: t.ark_wallet.exit_fact_fee,
              line: Text(t.ark_wallet.exit_fact_fee_line),
            ),
            _ArkExitFact(
              iconPath: CommonStateIconPath.stopSign,
              title: t.ark_wallet.exit_fact_final,
              line: Text(t.ark_wallet.exit_fact_final_line),
            ),
            _ArkExitFact(
              iconPath: FeatureArkIconPath.boat,
              title: t.ark_wallet.exit_fact_ark,
              line: Text(t.ark_wallet.exit_fact_ark_line),
            ),
            if (blocksToExpiry != null && blocksToExpiry > 0) ...[
              CoconutLayout.spacing_600h,
              Text(
                TextUtils.preventLineBreakInsideWords(t.ark_wallet.exit_expiry(time: arkExpiryText(blocksToExpiry))),
                key: const Key('ark-exit-expiry'),
                style:
                    expiryTight
                        ? CoconutTypography.body2_14_Bold.setColor(colors.warning)
                        : CoconutTypography.body2_14.setColor(colors.secondaryText),
              ),
            ],
          ],
        ),
        FixedBottomButton(
          buttonKey: const Key('ark-exit-next'),
          text: t.next,
          isActive: quote != null && quote.vtxoIds.isNotEmpty,
          subWidget: problem == null ? null : arkMoveProblemText(context, problem),
          onButtonClicked: () => _ArkExitReviewScreen.open(context, quote!),
        ),
      ],
    );
  }
}

class _ArkExitTimeLine extends StatelessWidget {
  const _ArkExitTimeLine({required this.delay});

  final int? delay;

  @override
  Widget build(BuildContext context) {
    final strut = StrutStyle.fromTextStyle(DefaultTextStyle.of(context).style, forceStrutHeight: true);
    Text timeLine(int blocks) => Text(t.ark_wallet.exit_fact_time_line(time: arkBlocksText(blocks)), strutStyle: strut);

    return Stack(
      children: [
        // 실제 시간이 더 짧게 줄바꿈되어도 아래 사실 행의 위치를 유지한다.
        Opacity(opacity: 0, child: timeLine(144)),
        if (delay == null) const Positioned.fill(child: SkeletonBox(key: Key('ark-exit-time-skeleton'))),
        AnimatedOpacity(
          opacity: delay == null ? 0 : 1,
          duration: const Duration(milliseconds: 160),
          child: delay == null ? const SizedBox.shrink() : timeLine(delay!),
        ),
      ],
    );
  }
}

class _ArkExitFact extends StatelessWidget {
  const _ArkExitFact({required this.iconPath, required this.title, required this.line, this.animateLine = false});

  final String iconPath;
  final String title;
  final Widget? line;
  final bool animateLine;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: CoconutTypography.body2_14_Bold.setColor(colors.primaryText)),
        if (line case final detail?) ...[
          CoconutLayout.spacing_100h,
          DefaultTextStyle.merge(style: CoconutTypography.body3_12.setColor(colors.secondaryText), child: detail),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: colors.surfaceButton, shape: BoxShape.circle),
            child: Center(
              child: SvgPicture.asset(
                iconPath,
                width: 16,
                height: 16,
                colorFilter: ColorFilter.mode(colors.primaryText, BlendMode.srcIn),
              ),
            ),
          ),
          CoconutLayout.spacing_300w,
          Expanded(
            child:
                animateLine
                    ? AnimatedSize(
                      alignment: Alignment.topLeft,
                      duration: const Duration(milliseconds: 250),
                      // 큰 글자로 여러 줄이 접혀도 첫 프레임에 이동이 몰리지 않게 한다.
                      curve: const Cubic(0.4, 0.5, 0.82, 1),
                      child: label,
                    )
                    : label,
          ),
        ],
      ),
    );
  }
}

/// 노아의 VTXO 고르기·시작 요약처럼 받을 금액과 수수료, 받을 지갑과 수수료 낼 지갑
class _ArkExitReviewScreen extends StatefulWidget {
  const _ArkExitReviewScreen({required this.quote});

  final ArkExitQuote quote;

  static Future<void> open(BuildContext context, ArkExitQuote quote) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      settings: const RouteSettings(name: AnalyticsScreenNames.ccosArkWalletExitReview),
      builder: (_) => _ArkExitReviewScreen(quote: quote),
    ),
  );

  @override
  State<_ArkExitReviewScreen> createState() => _ArkExitReviewScreenState();
}

class _ArkExitReviewScreenState extends State<_ArkExitReviewScreen> {
  bool _running = false;
  int? _destinationWalletId;
  int? _feeWalletId;
  String? _feeAddress;
  int? _transferFeeSats;

  @override
  void initState() {
    super.initState();
    final wallets = context.read<WalletProvider>();
    final all = wallets.walletItemList;
    _destinationWalletId = all.isEmpty ? null : all.first.id;
    final feeWallets = _feeWalletIds(wallets)
      ..sort((a, b) => wallets.getWalletBalance(b).confirmed.compareTo(wallets.getWalletBalance(a).confirmed));
    _feeWalletId = feeWallets.isEmpty ? null : feeWallets.first;
    context.read<ArkWalletProvider>().exitFeeAddress().then((address) {
      _feeAddress = address;
      _quoteTransferFee();
    });
  }

  HotWalletFillSource _source(int feeWalletId) => HotWalletFillSource(
    context.read<WalletProvider>(),
    context.read<NodeProvider>(),
    context.read<UtxoRepository>(),
    feeWalletId,
  );

  /// 수수료를 옮기는 거래의 수수료 추정
  void _quoteTransferFee() {
    final feeWalletId = _feeWalletId;
    final address = _feeAddress;
    if (!mounted || feeWalletId == null || address == null) return;
    final quote = widget.quote;
    setState(
      () =>
          _transferFeeSats = _source(
            feeWalletId,
          ).quoteFee(address, quote.fundingSats, quote.feeRateSatPerVb.toDouble()),
    );
  }

  int get _outgoingSats => widget.quote.fundingSats + (_transferFeeSats ?? 0);

  /// 서명할 때 패스프레이즈를 묻지 않는 싱글시그 핫월렛
  List<int> _feeWalletIds(WalletProvider wallets) => [
    for (final id in ArkWalletNavigation.fillWalletIds(wallets))
      if (!(wallets.getWalletById(id).hotWalletMetadata?.enterPassphraseWhenSigning ?? false)) id,
  ];

  Future<void> _pick({required bool destination}) async {
    final wallets = context.read<WalletProvider>();
    final candidates = destination ? [for (final wallet in wallets.walletItemList) wallet.id] : _feeWalletIds(wallets);
    if (candidates.isEmpty) return;
    final id = await pickCoconutWallet(
      context,
      candidates,
      AnalyticsScreenNames.ccosArkWalletExitWallet,
      title: destination ? t.ark_wallet.export_to : t.ark_wallet.exit_fee_from,
    );
    if (id == null || !mounted) return;
    setState(() => destination ? _destinationWalletId = id : _feeWalletId = id);
    if (!destination) _quoteTransferFee();
  }

  String? _problem(WalletProvider wallets) {
    final feeWalletId = _feeWalletId;
    if (feeWalletId == null) return t.ark_wallet.exit_no_fee_wallet;
    if (_feeAddress != null && _transferFeeSats == null ||
        wallets.getWalletBalance(feeWalletId).confirmed < _outgoingSats) {
      return t.alert.error_send.insufficient_balance;
    }
    return null;
  }

  /// 알림이 꺼져 있으면 왜 필요한지 먼저 알림
  Future<void> _startWithReminders() async {
    if (context.read<ArkWalletProvider>().remindersOff) {
      final proceed = await showArkExitReminderSheet(context);
      if (!proceed || !mounted) return;
    }
    await _start();
  }

  /// 인증 뒤 수수료를 수수료 지갑으로 보내고 출금을 시작
  Future<void> _start() {
    final quote = widget.quote;
    final wallet = context.read<ArkWalletProvider>();
    final wallets = context.read<WalletProvider>();
    final destinationId = _destinationWalletId!;
    final feeWalletId = _feeWalletId!;
    final source = _source(feeWalletId);
    return runArkMove(
      context,
      authenticate: authenticateArkMove,
      run: () async {
        final (:receive, :feeReturn) = await reserveArkExitAddresses(
          wallets,
          destinationId: destinationId,
          feeWalletId: feeWalletId,
        );
        final feeAddress = _feeAddress ?? await wallet.exitFeeAddress();
        final signed = await source.sign(feeAddress, quote.fundingSats, quote.feeRateSatPerVb.toDouble());
        await ArkExitFeeTxids().add(signed.txid);
        await wallet.beginExit(
          ArkExitSession(
            vtxoIds: quote.vtxoIds,
            amountSats: quote.amountSats,
            vtxoSats: {
              for (final vtxo in wallet.vtxos)
                if (quote.vtxoIds.contains(vtxo.id)) vtxo.id: vtxo.amountSats,
            },
            destination: receive.address,
            destinationPath: receive.derivationPath,
            feeWalletId: feeWalletId,
            feeReturnAddress: feeReturn.address,
            feeReturnPath: feeReturn.derivationPath,
            fundingSats: quote.fundingSats,
            feeRateSatPerVb: quote.feeRateSatPerVb,
            firstExpiryHeight: quote.firstExpiryHeight,
            startedAt: DateTime.now(),
            claimFeeSats: quote.claimFeeSats,
            txTotal: quote.txCount,
            fundingFeeSats: signed.feeSats,
            fundingTxid: signed.txid,
            fundingTxHex: signed.signedTxHex,
          ),
        );
        try {
          if (!await source.broadcast(signed)) await wallet.broadcastTx(signed.signedTxHex);
        } catch (error) {
          if (!isArkFundingRejected(error)) {
            Logger.error('ArkExitScreen: fee transaction not sent yet, retrying with the exit: $error');
            return;
          }
          await wallet.cancelUnfundedExit();
          await releaseUnstartedArkExitAddresses([receive.address, feeReturn.address]);
          rethrow;
        }
        try {
          await source.markSpent(signed);
        } catch (error) {
          Logger.error('ArkExitScreen: could not mark the fee inputs spent: $error');
        }
      },
      doneMessage: (_) => t.ark_wallet.exit_started,
      failedMessage: t.ark_wallet.exit_start_failed,
      returnRoute: AnalyticsScreenNames.ccosArkWalletExit,
      onRunning: (running) {
        if (mounted) setState(() => _running = running);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final wallets = context.watch<WalletProvider>();
    final unit = context.select<ArkWalletProvider, BitcoinUnit>((wallet) => wallet.unit);
    String sats(int value) => unit.displayBitcoinAmount(value, withUnit: true);
    final quote = widget.quote;
    final destinationId = _destinationWalletId;
    final feeWalletId = _feeWalletId;
    final problem = _problem(wallets);
    final warning = problem == null ? null : arkMoveProblemText(context, problem);
    final canPickFeeWallet = _feeWalletIds(wallets).length > 1;
    return Scaffold(
      backgroundColor: colors.background,
      appBar: CoconutAppBar.build(context: context, backgroundColor: colors.background, title: t.ark_wallet.exit_title),
      body: Stack(
        children: [
          ListView(
            padding: EdgeInsets.fromLTRB(16, 8, 16, FixedBottomButton.scrollBottomPadding(context)),
            children: [
              ArkMoveRoute(
                key: const Key('ark-exit-route'),
                fromName: t.ark_wallet.wallet_name,
                fromBalance: sats(context.select<ArkWalletProvider, int>((wallet) => wallet.balance.spendable)),
                amount: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '- ${sats(quote.amountSats)}',
                      style: CoconutTypography.heading4_18_NumberBold.setColor(colors.primaryText),
                    ),
                    CoconutLayout.spacing_100h,
                    GestureDetector(
                      key: const Key('ark-exit-vtxos'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => showArkExitVtxoSheet(context, quote),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text(
                            quote.excluded.isEmpty
                                ? t.ark_wallet.exit_vtxo_total(n: quote.vtxoIds.length)
                                : t.ark_wallet.exit_vtxo_summary(
                                  n: quote.vtxoIds.length,
                                  excluded: quote.excluded.length,
                                ),
                            style: CoconutTypography.body3_12.setColor(colors.secondaryText),
                          ),
                          CoconutLayout.spacing_100w,
                          SvgPicture.asset(
                            CommonNavigationIconPath.arrowRight,
                            width: 4,
                            height: 7,
                            colorFilter: ColorFilter.mode(colors.secondaryText, BlendMode.srcIn),
                          ),
                        ],
                      ),
                    ),
                    if (quote.uneconomicSats > 0) ...[
                      CoconutLayout.spacing_100h,
                      Text(
                        arkWrapWords(t.ark_wallet.exit_uneconomic_note(amount: sats(quote.uneconomicSats))),
                        key: const Key('ark-exit-uneconomic-note'),
                        style: CoconutTypography.body3_12.setColor(colors.secondaryText),
                      ),
                    ],
                  ],
                ),
                fees: [
                  '${t.ark_wallet.fee_network} ${sats(quote.broadcastFeeSats)} · ${arkFeeRateText(quote.feeRateSatPerVb)}',
                  if (quote.leftoverSats > 0)
                    t.ark_wallet.exit_fee_leftover_used(left: sats(quote.leftoverSats), moved: sats(quote.fundingSats)),
                ],
                feeExtra:
                    feeWalletId == null
                        ? null
                        : GestureDetector(
                          key: const Key('ark-exit-fee-wallet'),
                          behavior: HitTestBehavior.opaque,
                          onTap: canPickFeeWallet ? () => _pick(destination: false) : null,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text.rich(
                                TextSpan(
                                  children: [
                                    arkNumberSpan(
                                      t.ark_wallet.exit_fee_out(
                                        wallet: wallets.getWalletById(feeWalletId).name,
                                        amount: sats(_outgoingSats),
                                      ),
                                      CoconutTypography.body3_12.setColor(colors.secondaryText),
                                    ),
                                    WidgetSpan(
                                      alignment: PlaceholderAlignment.middle,
                                      child: ArkInfoTooltip(
                                        message: t.ark_wallet.exit_funding_detail,
                                        iconSize: 14,
                                        closable: true,
                                      ),
                                    ),
                                    if (canPickFeeWallet)
                                      const WidgetSpan(alignment: PlaceholderAlignment.middle, child: InfoRowArrow()),
                                  ],
                                ),
                                style: CoconutTypography.body3_12.setColor(colors.secondaryText),
                              ),
                              Text.rich(
                                arkNumberSpan(
                                  t.ark_wallet.wallet_balance(
                                    amount: sats(wallets.getWalletBalance(feeWalletId).confirmed),
                                  ),
                                  CoconutTypography.body3_12.setColor(colors.secondaryText),
                                ),
                              ),
                            ],
                          ),
                        ),
                toName: destinationId == null ? '-' : wallets.getWalletById(destinationId).name,
                toBalance: destinationId == null ? '-' : sats(wallets.getWalletBalance(destinationId).total),
                onToTap: wallets.walletItemList.length > 1 ? () => _pick(destination: true) : null,
                arrival: sats(quote.receiveSats),
                arrivalDetail: switch (quote.waitBlocks) {
                  final blocks? => t.ark_wallet.exit_arrival_detail(
                    time: arkBlocksLaterText(blocks),
                    fee: sats(quote.claimFeeSats),
                  ),
                  null => t.ark_wallet.exit_arrival_fee_only(fee: sats(quote.claimFeeSats)),
                },
              ),
            ],
          ),
          FixedBottomButton(
            buttonKey: const Key('ark-exit-start'),
            text: t.ark_wallet.exit_start,
            isActive: problem == null && destinationId != null && !_running,
            subWidget: warning,
            onButtonClicked: _startWithReminders,
          ),
        ],
      ),
    );
  }
}

/// 진행 중. 노아처럼 지금 어느 단계인지와 언제 받을 수 있는지
class _ArkExitProgressView extends StatelessWidget {
  const _ArkExitProgressView({required this.session});

  final ArkExitSession session;

  String? _feeWalletName(BuildContext context) {
    final wallets = context.read<WalletProvider>();
    final walletId = session.feeWalletId;
    if (walletId == null || !wallets.walletItemList.any((wallet) => wallet.id == walletId)) return null;
    return wallets.getWalletById(walletId).name;
  }

  /// 수수료를 가져온 지갑과 그 지갑에서 나간 금액(옮기는 거래 수수료 포함, 핫월렛 내역과 같음). 지갑을 기록하기 전에 시작한 출금이나 지운 지갑이면 금액만
  String _fundLine(BuildContext context, BitcoinUnit unit) {
    final amount = unit.displayBitcoinAmount(session.fundingSats + session.fundingFeeSats, withUnit: true);
    final name = _feeWalletName(context);
    return name == null ? amount : t.ark_wallet.exit_step_fund_detail(wallet: name, amount: amount);
  }

  static Widget _stepTransition(Widget child, Animation<double> animation) =>
      FadeTransition(opacity: animation, child: SizeTransition(sizeFactor: animation, axisAlignment: -1, child: child));

  /// 모자란 만큼에 여유를 둬 더 옮길 금액. 모자란 금액을 모르면 처음 옮긴 금액의 절반, 보낼 수 있는 가장 작은 금액 이상
  int get _topUpSats {
    final short = session.feeShortSats ?? 0;
    return max(short > 0 ? (short * 3 / 2).ceil() : (session.fundingSats / 2).ceil(), kArkExitMinFundingSats);
  }

  bool _canTopUp(BuildContext context) {
    final walletId = session.feeWalletId;
    return walletId != null && context.read<WalletProvider>().walletItemList.any((wallet) => wallet.id == walletId);
  }

  /// 처음과 같은 지갑에서 수수료 지갑으로 더 옮김
  /// 더 옮기는 거래의 수수료 추정. 핫월렛 내역에 보이는 나간 금액과 맞추려고
  Future<int?> _quoteTopUpFee(BuildContext context) async {
    final source = HotWalletFillSource(
      context.read<WalletProvider>(),
      context.read<NodeProvider>(),
      context.read<UtxoRepository>(),
      session.feeWalletId!,
    );
    final address = await context.read<ArkWalletProvider>().exitFeeAddress();
    return source.quoteFee(address, _topUpSats, session.feeRateSatPerVb.toDouble());
  }

  Future<void> _topUp(BuildContext context, void Function(bool running) onRunning) {
    final wallet = context.read<ArkWalletProvider>();
    final source = HotWalletFillSource(
      context.read<WalletProvider>(),
      context.read<NodeProvider>(),
      context.read<UtxoRepository>(),
      session.feeWalletId!,
    );
    final sats = _topUpSats;
    return runArkMove(
      context,
      authenticate: authenticateArkMove,
      run: () async {
        final signed = await source.sign(await wallet.exitFeeAddress(), sats, session.feeRateSatPerVb.toDouble());
        if (!await source.broadcast(signed)) await wallet.broadcastTx(signed.signedTxHex);
        await source.markSpent(signed);
        await ArkExitFeeTxids().add(signed.txid);
        await wallet.addExitFunding(sats: sats, feeSats: signed.feeSats);
      },
      doneMessage: (_) => t.ark_wallet.exit_fee_topped_up,
      failedMessage: t.ark_wallet.exit_fee_top_up_failed,
      returnRoute: AnalyticsScreenNames.ccosArkWalletExit,
      onRunning: onRunning,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final wallet = context.watch<ArkWalletProvider>();
    final unit = context.select<ArkWalletProvider, BitcoinUnit>((wallet) => wallet.unit);
    final failed = session.phase == ArkExitPhase.failed;
    final tip = wallet.tipHeight;
    final claimable = session.claimableHeight;
    final current = switch (session.phase) {
      ArkExitPhase.funding => 0,
      ArkExitPhase.exiting => 1,
      ArkExitPhase.waiting => 2,
      ArkExitPhase.claiming => 3,
      ArkExitPhase.done || ArkExitPhase.failed => 4,
    };
    final waitBlocks = claimable == null || tip == null ? null : claimable - tip;
    final waitDetail = switch (waitBlocks) {
      null => null,
      <= 0 => t.ark_wallet.exit_step_wait_soon,
      _ => t.ark_wallet.exit_step_wait_detail(time: arkBlocksLaterText(waitBlocks)),
    };
    final secondary = CoconutTypography.body3_12.setColor(colors.secondaryText);
    final steps = <(String, Widget?, String?)>[
      (t.ark_wallet.exit_step_fund, Text(_fundLine(context, unit), style: secondary), null),
      (
        t.ark_wallet.exit_step_send,
        session.txTotal == 0
            ? null
            : ArkExitTxCells(
              done: session.txDone,
              total: session.txTotal,
              maxWidth: MediaQuery.sizeOf(context).width - 32 - 20 - 12,
            ),
        t.ark_wallet.exit_step_send_tooltip,
      ),
      (
        t.ark_wallet.exit_step_wait,
        waitDetail == null
            ? null
            : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(waitDetail, style: secondary),
                if (session.phase == ArkExitPhase.waiting && waitBlocks! > 0) ...[
                  CoconutLayout.spacing_100h,
                  Text(
                    arkWrapWords(t.ark_wallet.exit_step_wait_notice),
                    key: const Key('ark-exit-wait-notice'),
                    style: secondary,
                  ),
                ],
              ],
            ),
        t.ark_wallet.exit_step_wait_tooltip,
      ),
      (t.ark_wallet.exit_step_claim, null, null),
    ];
    final lastStep = steps.length - 1;
    return Stack(
      children: [
        ListView(
          padding: EdgeInsets.fromLTRB(16, 8, 16, FixedBottomButton.scrollBottomPadding(context)),
          children: [
            Text(t.ark_wallet.exit_receive, style: CoconutTypography.body2_14.setColor(colors.secondaryText)),
            CoconutLayout.spacing_100h,
            Align(
              alignment: Alignment.centerLeft,
              child: ArkSignedAmount(unit: unit, sats: session.receiveSats, struck: failed, signed: false),
            ),
            CoconutLayout.spacing_500h,
            if (session.isActive && wallet.remindersOff) ...[
              ArkNudgeCard(
                key: const Key('ark-exit-reminders-off'),
                title: t.ark_wallet.exit_reminders_off,
                buttonText:
                    wallet.remindersBlocked ? t.ark_wallet.exit_reminders_settings : t.ark_wallet.exit_reminders_allow,
                onPressed: wallet.allowReminders,
              ),
              CoconutLayout.spacing_500h,
            ],
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: _stepTransition,
              child:
                  session.isActive && session.feeShortSats != null && _canTopUp(context)
                      ? Column(
                        key: const ValueKey('fee-short'),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _ArkFeeTopUpCard(
                            line:
                                (transferFee) => t.ark_wallet.exit_fee_short_line(
                                  wallet: context.read<WalletProvider>().getWalletById(session.feeWalletId!).name,
                                  amount: unit.displayBitcoinAmount(_topUpSats + transferFee, withUnit: true),
                                ),
                            quoteTransferFee: () => _quoteTopUpFee(context),
                            topUp: (onRunning) => _topUp(context, onRunning),
                          ),
                          CoconutLayout.spacing_500h,
                        ],
                      )
                      : const SizedBox(key: ValueKey('fee-enough'), width: double.infinity),
            ),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              child:
                  failed
                      ? Align(
                        key: const ValueKey('exit-failed'),
                        alignment: Alignment.centerLeft,
                        child: Text(
                          wallet.exitKeptBalance
                              ? t.ark_wallet.exit_phase_kept
                              : session.failure == ArkExitFailure.spent
                              ? t.ark_wallet.exit_phase_spent
                              : session.failure == ArkExitFailure.funding
                              ? t.ark_wallet.exit_phase_funding_rejected
                              : t.ark_wallet.exit_phase_expired,
                          key: const Key('ark-exit-failed'),
                          style: CoconutTypography.body2_14_Bold.setColor(
                            wallet.exitKeptBalance ? colors.primaryText : colors.danger,
                          ),
                        ),
                      )
                      : Column(
                        key: const ValueKey('exit-steps'),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (index, (title, detail, tooltip)) in steps.indexed)
                            _ArkExitStep(
                              key: ValueKey('ark-exit-step-$index'),
                              title: title,
                              tooltip: tooltip,
                              tooltipKey: Key(index == 1 ? 'ark-exit-send-tooltip' : 'ark-exit-wait-tooltip'),
                              detail:
                                  index == lastStep
                                      ? _ArkExitAddress(session: session)
                                      : index == 0 || index == current
                                      ? detail
                                      : null,
                              state:
                                  index < current
                                      ? _StepState.done
                                      : index == current
                                      ? _StepState.current
                                      : _StepState.next,
                              isLast: index == lastStep,
                            ),
                        ],
                      ),
            ),
            if (failed)
              if (arkExitFeeReturnGroup(context, session, (value) => unit.displayBitcoinAmount(value, withUnit: true))
                  case final group?) ...[
                CoconutLayout.spacing_500h,
                Text(
                  arkWrapWords(t.ark_wallet.exit_failed_fee_return_note),
                  key: const Key('ark-exit-failed-return-note'),
                  style: CoconutTypography.body2_14.setColor(colors.secondaryText),
                ),
                CoconutLayout.spacing_300h,
                ArkInfoBox(key: const Key('ark-exit-failed-return'), children: [group]),
              ],
          ],
        ),
        if (failed)
          FixedBottomButton(
            buttonKey: const Key('ark-exit-dismiss'),
            text: t.confirm,
            onButtonClicked: () async {
              final navigator = Navigator.of(context);
              await wallet.acknowledgeExit();
              if (navigator.canPop()) navigator.pop();
            },
          ),
      ],
    );
  }
}

enum _StepState { done, current, next }

class _ArkExitStep extends StatelessWidget {
  const _ArkExitStep({
    super.key,
    required this.title,
    required this.detail,
    required this.state,
    required this.isLast,
    this.tooltip,
    this.tooltipKey,
  });

  final String title;
  final Widget? detail;

  /// 있으면 제목 옆 인포 말풍선
  final String? tooltip;
  final Key? tooltipKey;
  final _StepState state;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final active = state != _StepState.next;
    const duration = Duration(milliseconds: 300);
    return Stack(
      children: [
        if (!isLast) Positioned(left: 9.5, top: 24, bottom: 4, child: Container(width: 1, color: colors.divider)),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox.square(
              dimension: 20,
              child: AnimatedSwitcher(
                duration: duration,
                child: KeyedSubtree(
                  key: ValueKey(state),
                  child: switch (state) {
                    _StepState.done => SvgPicture.asset(
                      CommonFormIconPath.circleCheck,
                      colorFilter: ColorFilter.mode(colors.primaryText, BlendMode.srcIn),
                    ),
                    _StepState.current => Center(
                      child: ArkGlow(
                        key: const Key('ark-exit-step-glow'),
                        builder:
                            (context, strength) => Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: colors.primaryText,
                                boxShadow: [
                                  BoxShadow(
                                    color: colors.primaryText.withValues(alpha: 0.2 + 0.5 * strength),
                                    blurRadius: 4 + 8 * strength,
                                    spreadRadius: 1 + 2 * strength,
                                  ),
                                ],
                              ),
                            ),
                      ),
                    ),
                    _StepState.next => SvgPicture.asset(
                      CommonFormIconPath.circle,
                      colorFilter: ColorFilter.mode(colors.tertiaryText, BlendMode.srcIn),
                    ),
                  },
                ),
              ),
            ),
            CoconutLayout.spacing_300w,
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: isLast ? 0 : 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: AnimatedDefaultTextStyle(
                            duration: duration,
                            style: (state == _StepState.current
                                    ? CoconutTypography.body2_14_Bold
                                    : CoconutTypography.body2_14)
                                .setColor(active ? colors.primaryText : colors.tertiaryText),
                            child: Text(title),
                          ),
                        ),
                        if (tooltip != null) ArkInfoTooltip(message: tooltip!, iconKey: tooltipKey),
                      ],
                    ),
                    AnimatedSize(
                      duration: duration,
                      curve: Curves.easeInOut,
                      alignment: Alignment.topLeft,
                      child: AnimatedSwitcher(
                        duration: duration,
                        layoutBuilder:
                            (current, previous) => Stack(
                              alignment: Alignment.topLeft,
                              children: [...previous, if (current != null) current],
                            ),
                        child:
                            detail == null
                                ? const SizedBox(key: ValueKey('no-detail'), width: double.infinity)
                                : Padding(
                                  key: const ValueKey('detail'),
                                  padding: const EdgeInsets.only(top: 8),
                                  child: detail,
                                ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 온체인 보내기 완료 화면과 같은 모양: 위 30%에 완료 체크와 제목, 받은 금액과 줄들, 아래 확인
class _ArkExitDoneView extends StatelessWidget {
  const _ArkExitDoneView({required this.session, required this.onDismiss});

  final ArkExitSession session;
  final Future<void> Function() onDismiss;

  String _took() {
    final finished = session.finishedAt;
    if (finished == null) return '-';
    final minutes = finished.difference(session.startedAt).inMinutes;
    if (minutes <= 1) return t.ark_wallet.duration_one_minute;
    if (minutes < 60) return t.ark_wallet.duration_minutes(n: minutes);
    if (minutes < 60 * 24) return arkHoursText(minutes ~/ 60);
    final days = minutes ~/ (60 * 24);
    return days == 1 ? t.ark_wallet.duration_one_day : t.ark_wallet.duration_days(n: days);
  }

  @override
  Widget build(BuildContext context) {
    final unit = context.select<ArkWalletProvider, BitcoinUnit>((wallet) => wallet.unit);
    String sats(int value) => unit.displayBitcoinAmount(value, withUnit: true);
    final received = session.receivedSats ?? session.receiveSats;
    final done = session.phase == ArkExitPhase.done;
    final descriptionStyle = CoconutTypography.body2_14.setColor(context.coconutColors.secondaryText);
    return ArkResultLayout(
      icon: SvgPicture.asset(
        done ? FeatureArkIconPath.txExported : FeatureArkIconPath.txExporting,
        key: ValueKey('ark-exit-result-icon-$done'),
        width: 48,
        height: 48,
      ),
      title: done ? t.ark_wallet.exit_phase_done_unknown : t.ark_wallet.exit_claim_pending,
      description:
          done
              ? null
              : Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(t.ark_wallet.export_result_desc, textAlign: TextAlign.center, style: descriptionStyle),
              ),
      amountSats: session.amountSats,
      outgoing: true,
      amountKey: const Key('ark-exit-received'),
      box: ArkInfoBox(
        key: const Key('ark-exit-done-box'),
        children: [
          ArkInfoRow(
            label: done ? t.ark_wallet.exit_received : t.ark_wallet.exit_receive,
            value: sats(received),
            isNumber: true,
          ),
          if (session.reclaimedSats > 0)
            ArkInfoRow(
              key: const Key('ark-exit-lost'),
              label: t.ark_wallet.exit_lost_vtxos,
              value: sats(session.reclaimedSats),
              isNumber: true,
            ),
          if (session.spentSats > 0)
            ArkInfoRow(
              key: const Key('ark-exit-spent'),
              label: t.ark_wallet.exit_spent_vtxos,
              value: sats(session.spentSats),
              isNumber: true,
            ),
          ArkInfoRow(
            label: t.fee,
            value: sats(session.exitFeeSats ?? session.amountSats - session.lostSats - received),
            isNumber: true,
          ),
          ArkCopyRow(
            key: const Key('ark-exit-done-address'),
            label: done ? t.ark_wallet.from : t.ark_wallet.recipient,
            value: session.destination,
            detail: session.destinationPath,
          ),
          if (done) ArkInfoRow(label: t.ark_wallet.exit_took, value: _took()),
          if (arkExitFeeReturnGroup(context, session, sats) case final group?) group,
        ],
      ),
      buttonKey: const Key('ark-exit-dismiss'),
      buttonText: done ? t.confirm : t.close,
      onButtonClicked: () async {
        final navigator = Navigator.of(context);
        if (done) await onDismiss();
        navigator.pop();
      },
    );
  }
}

/// 수수료가 모자랄 때 더 옮기는 카드. 누르면 끝날 때까지 다시 누를 수 없음
class _ArkFeeTopUpCard extends StatefulWidget {
  const _ArkFeeTopUpCard({required this.line, required this.quoteTransferFee, required this.topUp});

  /// 옮기는 거래 수수료를 더한, 지갑에서 나가는 금액으로 쓴 안내
  final String Function(int transferFee) line;
  final Future<int?> Function() quoteTransferFee;
  final Future<void> Function(void Function(bool running) onRunning) topUp;

  @override
  State<_ArkFeeTopUpCard> createState() => _ArkFeeTopUpCardState();
}

class _ArkFeeTopUpCardState extends State<_ArkFeeTopUpCard> {
  bool _running = false;
  int? _transferFee;

  @override
  void initState() {
    super.initState();
    widget.quoteTransferFee().then(
      (fee) {
        if (mounted) setState(() => _transferFee = fee ?? 0);
      },
      onError: (Object _) {
        if (mounted) setState(() => _transferFee = 0);
      },
    );
  }

  /// 성공하면 수수료가 채워져 카드가 사라질 때까지 막아 둠. 인증을 취소했거나 실패하면 다시 누를 수 있음
  Future<void> _press() async {
    if (_running) return;
    setState(() => _running = true);
    var started = false;
    await widget.topUp((running) {
      started = true;
      if (mounted) setState(() => _running = running);
    });
    if (!started && mounted) setState(() => _running = false);
  }

  @override
  Widget build(BuildContext context) => ArkNudgeCard(
    key: const Key('ark-exit-fee-short'),
    title: t.ark_wallet.exit_fee_short_title,
    line: widget.line(_transferFee ?? 0),
    buttonText: t.ark_wallet.exit_fee_short_button,
    isActive: !_running && _transferFee != null,
    onPressed: _press,
  );
}

/// 진행 화면의 받기 단계 아래 받을 주소와 파생 경로, 다른 단계 보조 글자와 같은 모양. 누르면 주소만 복사
class _ArkExitAddress extends StatelessWidget {
  const _ArkExitAddress({required this.session});

  final ArkExitSession session;

  @override
  Widget build(BuildContext context) {
    final style = CoconutTypography.body3_12_Number.setColor(context.coconutColors.secondaryText);
    return GestureDetector(
      key: const Key('ark-exit-progress-address'),
      behavior: HitTestBehavior.opaque,
      onTap: () => ClipboardCopyUtil.copyWithToast(context, text: session.destination),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(session.destination, style: style),
          if (session.destinationPath != null) Text(session.destinationPath!, style: style),
        ],
      ),
    );
  }
}
