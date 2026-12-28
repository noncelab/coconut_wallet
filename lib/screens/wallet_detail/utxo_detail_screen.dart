import 'package:coconut_wallet/analytics/analytics_parameter_values.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'dart:async';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:coconut_design_system/coconut_design_system.dart'
    hide
        CoconutAppBar,
        CoconutToolTip,
        CoconutTooltipType,
        CoconutTooltipState,
        CoconutToast,
        CoconutToastLevel,
        CoconutPopup;
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/model/node/wallet_update_info.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_tag.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/block_explorer_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/repository/realm/address_repository.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/utxo_detail_view_model.dart';
import 'package:coconut_wallet/screens/common/tag_apply_bottom_sheet.dart';
import 'package:coconut_wallet/utils/wallet_visual_style_util.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/common/amount/bitcoin_amount_unit.dart';
import 'package:coconut_wallet/widgets/common/clipper/bubble_clipper.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:coconut_wallet/widgets/common/buttons/copy_text_container.dart';
import 'package:coconut_wallet/widgets/features/transaction/card/transaction_input_output_card.dart';
import 'package:coconut_wallet/widgets/features/transaction/card/underline_button_item_card.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_price.dart';
import 'package:coconut_wallet/widgets/common/info/highlighted_info_area.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:coconut_wallet/widgets/features/payjoin/payjoin_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:shimmer/shimmer.dart';
import 'package:coconut_wallet/widgets/features/transaction/icon/pending_transaction_lottie_icon.dart';
import 'package:provider/provider.dart';
import 'package:tuple/tuple.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/utils/uri_launcher.dart';
import 'package:coconut_wallet/widgets/common/buttons/coconut_icon_button.dart';

class UtxoDetailScreen extends StatefulWidget {
  final int id;
  final UtxoState utxo;

  const UtxoDetailScreen({super.key, required this.id, required this.utxo});

  @override
  State<UtxoDetailScreen> createState() => _UtxoDetailScreenState();
}

class _UtxoDetailScreenState extends State<UtxoDetailScreen> {
  final GlobalKey _utxoTooltipIconKey = GlobalKey();
  late Size _utxoTooltipIconSize;
  late Offset _utxoTooltipIconPosition;

  final GlobalKey _balanceWidthKey = GlobalKey();
  bool _isUtxoTooltipVisible = false;
  late UtxoDetailViewModel _viewModel;
  late UtxoState _utxoState;
  late WalletProvider _walletProvider;
  late BitcoinUnit _currentUnit;
  late Stream<WalletUpdateInfo> _walletSyncStateStream;
  StreamSubscription<WalletUpdateInfo>? _walletSyncStateSubscription;

  @override
  void initState() {
    super.initState();
    _utxoState = widget.utxo;
    _currentUnit = context.read<PreferenceProvider>().currentUnit;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _updateUtxoTooltipPosition();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _walletProvider = Provider.of<WalletProvider>(context, listen: false);
    _walletSyncStateStream = Provider.of<NodeProvider>(context, listen: false).getWalletStateStream(widget.id);
    _walletSyncStateSubscription?.cancel();
    _walletSyncStateSubscription = _walletSyncStateStream.listen(_onWalletUpdate);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _updateUtxoTooltipPosition();
    });
  }

  @override
  void dispose() {
    _walletSyncStateSubscription?.cancel();
    super.dispose();
  }

  void _onWalletUpdate(WalletUpdateInfo info) {
    if (!mounted) return;
    final updatedUtxo = _walletProvider.getUtxoState(widget.id, widget.utxo.utxoId);
    if (updatedUtxo != null) {
      setState(() {
        _utxoState = updatedUtxo;
      });
    }
  }

  void _toggleUnit() {
    setState(() {
      _currentUnit = _currentUnit.next;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<UtxoDetailViewModel>(
      create: (_) {
        _viewModel = UtxoDetailViewModel(
          widget.id,
          _utxoState,
          Provider.of<UtxoTagProvider>(context, listen: false),
          Provider.of<TransactionProvider>(context, listen: false),
          Provider.of<WalletProvider>(context, listen: false),
          Provider.of<AddressRepository>(context, listen: false),
          Provider.of<NodeProvider>(context, listen: false).getWalletStateStream(widget.id),
          Provider.of<BlockExplorerProvider>(context, listen: false),
        );
        return _viewModel;
      },
      child: Builder(
        builder: (context) {
          return GestureDetector(
            onTap: _removeUtxoTooltip,
            child: Stack(children: [_buildScaffold(context), if (_isUtxoTooltipVisible) _buildTooltip(context)]),
          );
        },
      ),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      backgroundColor: context.coconutColors.background,
      appBar: _buildAppBar(context),
      // 상자 스크롤(SingleChildScrollView)은 내용을 다시 배치할 때 당겨진 위치를 끝으로 붙인다.
      // 법정화폐 금액이 시세마다 바뀌므로 슬리버 스크롤로 당김을 유지한다.
      body: CustomScrollView(
        // 키보드 등으로 스크롤 범위가 줄면 상자 스크롤처럼 끝에 붙인다(앱 기본 physics에는 없다).
        physics: const AlwaysScrollableScrollPhysics(parent: RangeMaintainingScrollPhysics()),
        slivers: [
          SliverToBoxAdapter(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 0),
              child: Selector<
                UtxoDetailViewModel,
                Tuple7<TransactionRecord?, List<String>, List<UtxoTag>, List<UtxoTag>, UtxoStatus, bool, bool>
              >(
                selector:
                    (_, viewModel) => Tuple7(
                      viewModel.transaction,
                      viewModel.dateString,
                      viewModel.utxoTagList,
                      viewModel.selectedUtxoTagList,
                      viewModel.utxoStatus,
                      viewModel.isFetchingFromMempool,
                      viewModel.isSuspiciousDustUtxo,
                    ),
                builder: (_, data, __) {
                  final tx = data.item1;
                  final dateString = data.item2;
                  final tags = data.item3;
                  final selectedTags = data.item4;
                  final utxoStatus = data.item5;
                  final isFetchingFromMempool = data.item6;
                  final isSuspiciousDustUtxo = data.item7;

                  return Column(
                    children: [
                      _buildSuspiciousDustUtxoWarning(isSuspiciousDustUtxo, utxoStatus == UtxoStatus.locked),
                      if (tx == null)
                        const Center(child: InlineLoadingIndicator(padding: EdgeInsets.zero))
                      else ...{
                        _buildDateTime(dateString),
                        _buildAmount(),
                        if (utxoStatus == UtxoStatus.unspent || utxoStatus == UtxoStatus.locked)
                          _buildPrice()
                        else ...{
                          _buildPendingStatus(utxoStatus),
                        },
                        _buildAddress(),
                        _buildLockStatus(utxoStatus == UtxoStatus.locked, isSuspiciousDustUtxo),
                        _buildTagSection(context, tags, selectedTags),
                        _buildTxId(
                          context,
                          child:
                              isFetchingFromMempool && tx.inputAddressList.isEmpty
                                  ? _buildTransactionInputOutputSkeleton()
                                  : TransactionInputOutputCard(
                                    transaction: tx,
                                    isSameAddress: (address, index) {
                                      return address == widget.utxo.to && index == widget.utxo.index;
                                    },
                                    isForTransaction: false,
                                    currentUnit: _currentUnit,
                                  ),
                        ),
                        _buildTxMemo(tx.memo),
                        _buildBlockHeight(),
                        CoconutLayout.spacing_1000h,
                        _buildBalanceWidthCheck(),
                      },
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(BuildContext context) {
    return CoconutAppBar.build(
      title: t.utxo,
      context: context,
      onBackPressed: () {
        Navigator.pop(context);
      },
      actionButtonList: [
        CoconutAppBarActionButton(
          key: _utxoTooltipIconKey,
          icon: SvgPicture.asset(
            CommonStateIconPath.questionMark,
            colorFilter: ColorFilter.mode(context.coconutColors.iconPrimary, BlendMode.srcIn),
          ),
          onPressed: _toggleUtxoTooltip,
        ),
      ],
    );
  }

  Widget _buildTooltip(BuildContext context) {
    final anchor = _utxoTooltipIconPosition & _utxoTooltipIconSize;
    return Positioned(
      top: _utxoTooltipIconPosition.dy + _utxoTooltipIconSize.height - 10,
      right: RightTriangleBubbleClipper.rightOffsetForAnchor(
        viewportWidth: MediaQuery.sizeOf(context).width,
        anchor: anchor,
      ),
      child: GestureDetector(
        onTap: _removeUtxoTooltip,
        child: ClipPath(
          clipper: RightTriangleBubbleClipper(),
          child: Container(
            width: MediaQuery.sizeOf(context).width * 0.68,
            padding: const EdgeInsets.only(top: 28, left: 16, right: 16, bottom: 12),
            color: context.coconutColors.popoverBackground,
            child: Text(
              t.tooltip.utxo,
              style: CoconutTypography.body3_12.copyWith(color: context.coconutColors.popoverText, height: 1.3),
            ),
          ),
        ),
      ),
    );
  }

  void _removeUtxoTooltip() {
    _isUtxoTooltipVisible = false;
    setState(() {});
  }

  void _toggleUtxoTooltip() {
    final willShow = !_isUtxoTooltipVisible;
    if (willShow && !_updateUtxoTooltipPosition()) {
      return;
    }

    setState(() {
      _isUtxoTooltipVisible = willShow;
    });
  }

  bool _updateUtxoTooltipPosition() {
    final renderBox = _utxoTooltipIconKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) {
      return false;
    }

    _utxoTooltipIconPosition = renderBox.localToGlobal(Offset.zero);
    _utxoTooltipIconSize = renderBox.size;
    return true;
  }

  Widget _buildBalanceWidthCheck() {
    return Text(
      key: _balanceWidthKey,
      '0.0000 0000',
      style: CoconutTypography.body2_14_Number.copyWith(color: Colors.transparent, height: 16 / 14),
    );
  }

  Widget _buildDateTime(List<String> timeString) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 28.0),
      child: HighlightedInfoArea(textList: timeString, textStyle: CoconutTypography.body2_14_Number),
    );
  }

  Widget _buildAmount() {
    return GestureDetector(
      onTap: _toggleUnit,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 2.0),
        child: Center(
          child: FittedBox(
            child: BitcoinAmountUnit(
              currentUnit: _currentUnit,
              unitStyle: CoconutTypography.heading4_18_Number.setColor(context.coconutColors.primaryText),
              child: Text(
                _currentUnit.displayBitcoinAmount(widget.utxo.amount),
                style: CoconutTypography.heading2_28_NumberBold.setColor(context.coconutColors.primaryText),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPrice() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 28),
      child: Center(child: GestureDetector(onTap: _toggleUnit, child: FiatPrice(satoshiAmount: widget.utxo.amount))),
    );
  }

  Widget _buildPendingStatus(UtxoStatus status) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 28),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          PendingTransactionLottieIcon(isIncoming: status == UtxoStatus.incoming, size: 20),
          CoconutLayout.spacing_200w,
          Text(
            status == UtxoStatus.incoming ? t.status_receiving : t.status_sending,
            style: CoconutTypography.body2_14_Number.setColor(context.coconutColors.primaryText),
          ),
        ],
      ),
    );
  }

  Widget _buildAddress() {
    final path = widget.utxo.derivationPath.split('/');

    return Column(
      children: [
        UnderlineButtonItemCard(
          isFirst: true,
          label: t.utxo_detail_screen.address,
          underlineButtonLabel: t.view_mempool,
          onTapUnderlineButton: () {
            launchURL(
              context,
              _viewModel.explorerUrlFor(BlockExplorerPathType.address, widget.utxo.to),
              openInApp: true,
              destination: ExternalLinkDestination.explorerAddress,
            );
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CopyTextContainer(
                text: widget.utxo.to,
                textStyle: CoconutTypography.body2_14_Number.setColor(context.coconutColors.primaryText),
                suffixText: '${path.join('/')} · ${_viewModel.walletNameDisplay}',
                suffixTextStyle: CoconutTypography.body3_12_Number.setColor(context.coconutColors.secondaryText),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTxMemo(String? memo) {
    return UnderlineButtonItemCard(
      label: t.tx_memo,
      child: Text(
        memo?.isNotEmpty == true ? memo! : '-',
        style: CoconutTypography.body2_14_Number.setColor(context.coconutColors.primaryText),
      ),
    );
  }

  Widget _buildTxId(BuildContext context, {required Widget child}) {
    return UnderlineButtonItemCard(
      label: t.tx_id,
      underlineButtonLabel: t.view_tx_details,
      onTapUnderlineButton: () async {
        await Navigator.pushNamed(
          context,
          AppRouteNames.transactionDetail,
          arguments: TransactionDetailRouteArgs(id: widget.id, txHash: widget.utxo.transactionHash),
        );
        if (!context.mounted) return;
        context.read<UtxoDetailViewModel>().refreshTransaction();
      },
      child: Column(
        children: [
          CopyTextContainer(
            text: widget.utxo.transactionHash,
            textStyle: CoconutTypography.body2_14_Number.setColor(context.coconutColors.primaryText),
          ),
          CoconutLayout.spacing_300h,
          child,
        ],
      ),
    );
  }

  Widget _buildBlockHeight() {
    return UnderlineButtonItemCard(
      label: t.block_num,
      underlineButtonLabel: widget.utxo.status == UtxoStatus.unspent ? t.view_mempool : '',
      showDivider: false,
      onTapUnderlineButton: () {
        if (widget.utxo.status == UtxoStatus.unspent) {
          launchURL(
            context,
            _viewModel.explorerUrlFor(BlockExplorerPathType.block, widget.utxo.blockHeight.toString()),
            openInApp: true,
            destination: ExternalLinkDestination.explorerBlock,
          );
        }
      },
      child: Text(
        widget.utxo.blockHeight != 0 ? widget.utxo.blockHeight.toString() : '-',
        style: CoconutTypography.body2_14_Number.setColor(context.coconutColors.primaryText),
      ),
    );
  }

  Widget _buildTransactionInputOutputSkeleton() {
    return Shimmer.fromColors(
      baseColor: context.coconutColors.surfaceSkeletonBase,
      highlightColor: context.coconutColors.surfaceSkeletonHighlight,
      child: Container(
        width: double.infinity,
        height: 60,
        decoration: BoxDecoration(
          color: context.coconutColors.surfaceSkeletonBase,
          borderRadius: BorderRadius.circular(CoconutStyles.radius_300),
        ),
      ),
    );
  }

  Widget _buildTagSection(BuildContext context, List<UtxoTag> tags, List<UtxoTag> selectedTags) {
    return UnderlineButtonItemCard(
      label: t.tag,
      underlineButtonLabel: t.edit,
      onTapUnderlineButton: showTagBottomSheet, //() => _showTagBottomSheet(context, tags, selectedTags, viewModel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (selectedTags.isEmpty) ...{
            Text('-', style: CoconutTypography.body2_14_Number.setColor(context.coconutColors.primaryText)),
          } else ...{
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: List.generate(selectedTags.length, (index) {
                final colorIndex = WalletVisualStyleUtil.normalizePaletteIndex(selectedTags[index].colorIndex);
                // colorIndex == 8(gray)은 화면에서 잘 보이지 않으므로
                // gray400으로 설정한다.
                Color foregroundColor = tagColorPalette[colorIndex];
                return IntrinsicWidth(
                  child: CoconutChip(
                    minWidth: 40,
                    color: CoconutColors.backgroundColorPaletteDark[colorIndex],
                    borderColor: foregroundColor,
                    label: '#${selectedTags[index].name}',
                    labelSize: 12,
                    labelColor: foregroundColor,
                  ),
                );
              }),
            ),
          },
        ],
      ),
    );
  }

  Future<void> showTagBottomSheet() async {
    final List<String> currentUtxoIds = [widget.utxo.utxoId];

    final result = await CommonBottomSheets.showBottomSheet_100<TagApplyResult>(
      context: context,
      screenName: AnalyticsScreenNames.utxoDetailTagApplySheet,
      isDismissible: true,
      useSafeArea: false,
      backgroundColor: Colors.transparent,
      child: TagApplyBottomSheet(walletId: widget.id, selectedUtxoIds: currentUtxoIds),
    );

    if (result == null) return;
    if (!mounted) return;

    final mode = result.mode;
    final tagStates = result.tagStates;

    if (mode == UtxoTagApplyEditMode.add ||
        mode == UtxoTagApplyEditMode.update ||
        mode == UtxoTagApplyEditMode.delete) {
      _viewModel.refreshTagList();
      return;
    }

    if (mode == UtxoTagApplyEditMode.changeAppliedTags) {
      final tagProvider = context.read<UtxoTagProvider>();

      await tagProvider.applyTagsToUtxos(
        walletId: widget.id,
        selectedUtxoIds: currentUtxoIds,
        tagStates: tagStates,
        getCurrentTagsCallback: (_) => _viewModel.appliedUtxoTagList.map((e) => e.name).toList(),
      );

      _viewModel.refreshTagList();

      if (mounted) {
        CoconutToast.showToast(
          context: context,
          isVisibleIcon: true,
          iconPath: CommonStateIconPath.circleInfo,
          text: t.utxo_list_screen.utxo_tag_updated,
        );
      }
    }
  }

  Future<void> _toggleUtxoLock({required bool lock, bool showToast = true}) async {
    final sessions = context.read<PayjoinSessionManager>();
    if (!lock && sessions.reservedUtxoIds(widget.id).contains(widget.utxo.utxoId)) {
      if (!await confirmStopPayjoin(context, sessions.reservingRoles(widget.id, [widget.utxo.utxoId]))) return;
      if (!mounted) return;
      await sessions.stopReceiveReserving(widget.id, widget.utxo.utxoId);
      if (!mounted) return;
      _viewModel.syncLockStatus();
      if (_viewModel.utxoStatus == UtxoStatus.locked) {
        await _toggleUtxoLock(lock: false, showToast: showToast);
        return;
      }
      if (showToast) {
        CoconutToast.showToast(
          context: context,
          isVisibleIcon: true,
          iconPath: CommonStateIconPath.circleInfo,
          text: t.utxo_detail_screen.utxo_unlocked_toast_msg,
        );
      }
      return;
    }
    final result = await _viewModel.toggleUtxoLockStatus();
    if (mounted && !result && showToast) {
      CoconutToast.showToast(
        context: context,
        isVisibleIcon: true,
        iconPath: CommonStateIconPath.triangleWarning,
        text: lock ? t.errors.utxo_lock_error : t.errors.utxo_unlock_error,
        level: CoconutToastLevel.warning,
      );
      return;
    }
    _removeUtxoTooltip();
    vibrateLight();
    if (mounted && showToast) {
      CoconutToast.showToast(
        context: context,
        isVisibleIcon: true,
        iconPath: CommonStateIconPath.circleInfo,
        text: lock ? t.utxo_detail_screen.utxo_locked_toast_msg : t.utxo_detail_screen.utxo_unlocked_toast_msg,
      );
    }
  }

  Widget _buildSuspiciousDustUtxoWarning(bool isSuspiciousDustUtxo, bool isLocked) {
    if (!isSuspiciousDustUtxo) return const SizedBox(height: 20);

    final color = isLocked ? context.coconutColors.primaryText : context.coconutColors.danger;

    return AnimatedSize(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
      alignment: Alignment.topCenter,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        margin: const EdgeInsets.only(bottom: 28),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2.0),
              child: SvgPicture.asset(
                FeatureUtxoIconPath.dust,
                width: 14,
                height: 14,
                colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
              ),
            ),
            CoconutLayout.spacing_100w,
            Flexible(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: Text(
                  isLocked ? t.utxo_detail_screen.suspicious_dust_locked : t.utxo_detail_screen.suspicious_dust_warning,
                  key: ValueKey(isLocked),
                  style: CoconutTypography.body3_12.setColor(color),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLockStatus(bool isLocked, bool isSuspiciousDustUtxo) {
    return UnderlineButtonItemCard(
      label: t.utxo_detail_screen.lock_status,
      underlineButtonLabel:
          isLocked ? t.utxo_detail_screen.utxo_unlocked_button : t.utxo_detail_screen.utxo_locked_button,
      onTapUnderlineButton: () => _toggleUtxoLock(lock: !isLocked, showToast: !isSuspiciousDustUtxo),
      child: Selector<PayjoinSessionManager, bool>(
        selector: (_, m) => m.reservedUtxoIds(widget.id).contains(widget.utxo.utxoId),
        builder:
            (context, reserved, _) => UtxoLockStatusChip(
              isLocked: isLocked,
              isSuspiciousDustUtxo: isSuspiciousDustUtxo,
              isPayjoinReserved: reserved,
            ),
      ),
    );
  }
}

class UtxoLockStatusChip extends StatefulWidget {
  final bool isLocked;
  final bool isSuspiciousDustUtxo;
  final bool isPayjoinReserved;
  const UtxoLockStatusChip({
    super.key,
    required this.isLocked,
    required this.isSuspiciousDustUtxo,
    this.isPayjoinReserved = false,
  });

  @override
  State<UtxoLockStatusChip> createState() => _UtxoLockStatusChip();
}

class _UtxoLockStatusChip extends State<UtxoLockStatusChip> {
  @override
  Widget build(BuildContext context) {
    final color =
        widget.isSuspiciousDustUtxo && !widget.isLocked
            ? context.coconutColors.danger
            : context.coconutColors.primaryText;

    return Row(
      children: [
        Container(
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(CoconutStyles.radius_300),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10.0, horizontal: 16.0),
            child: Row(
              children: [
                SvgPicture.asset(
                  widget.isLocked ? CommonSecurityIconPath.lock : CommonSecurityIconPath.unlock,
                  width: 14,
                  height: 14,
                  colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
                ),
                CoconutLayout.spacing_100w,
                Text(
                  key: widget.isPayjoinReserved ? const ValueKey('utxo-detail-payjoin-reserved') : null,
                  widget.isPayjoinReserved
                      ? t.payjoin.utxo.reserved_lock_status
                      : widget.isLocked
                      ? t.utxo_detail_screen.utxo_locked
                      : t.utxo_detail_screen.utxo_unlocked,
                  style: CoconutTypography.body3_12.copyWith(color: color, height: 1.2),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
