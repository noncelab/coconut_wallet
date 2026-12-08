import 'package:coconut_wallet/analytics/analytics_parameter_values.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/routes/route_observer.dart';
import 'dart:async';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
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
import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/extensions/num_extensions.dart';
import 'package:coconut_wallet/model/error/app_error.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_tag.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/node_provider/transaction/block_timestamp_backfill.dart';
import 'package:coconut_wallet/providers/preferences/block_explorer_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/utils/wallet_visual_style_util.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/transaction_detail_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/address_repository.dart';
import 'package:coconut_wallet/screens/wallet_detail/transaction_fee_bumping_screen.dart';
import 'package:coconut_wallet/utils/datetime_util.dart';
import 'package:coconut_wallet/utils/transaction_util.dart';
import 'package:coconut_wallet/utils/wallet_util.dart';
import 'package:coconut_wallet/widgets/common/buttons/copy_text_container.dart';
import 'package:coconut_wallet/widgets/features/send/send_transaction_flow_card.dart';
import 'package:coconut_wallet/widgets/features/transaction/card/transaction_input_output_card.dart';
import 'package:coconut_wallet/widgets/features/transaction/card/underline_button_item_card.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_price.dart';
import 'package:coconut_wallet/widgets/features/transaction/transaction_value_card.dart';
import 'package:coconut_wallet/widgets/common/info/highlighted_info_area.dart';
import 'package:coconut_wallet/screens/common/single_text_field_bottom_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:coconut_wallet/widgets/features/transaction/icon/pending_transaction_lottie_icon.dart';
import 'package:coconut_wallet/widgets/features/wallet/icon/wallet_refresh_icon.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';
import 'package:coconut_wallet/utils/uri_launcher.dart';
import 'package:coconut_wallet/widgets/features/safety/transaction_safety_banner.dart';

class TransactionDetailScreen extends StatefulWidget {
  final int id;

  final String txHash;

  const TransactionDetailScreen({super.key, required this.id, required this.txHash});

  /// 보낸 새 거래의 기록을 기다리는 시간을 테스트가 넘길 수 있게
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  @override
  State<TransactionDetailScreen> createState() => _TransactionDetailScreenState();
}

class _TransactionDetailScreenState extends State<TransactionDetailScreen> with TickerProviderStateMixin, RouteAware {
  static const _minimumRefreshIndicatorDuration = Duration(milliseconds: 700);
  Timer? _timer; // timeGap을 최신화 하기 위한 타이머
  late TransactionDetailViewModel _viewModel;
  late AnimationController _animationController;
  late Animation<Offset> _slideInAnimation;
  late Animation<Offset> _slideOutAnimation;
  bool isAnimating = false; // 애니메이션 실행 중 여부 확인
  bool _isPullToRefreshing = false;
  late BitcoinUnit _currentUnit;

  void _toggleUnit() {
    setState(() {
      _currentUnit = _currentUnit.next;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProxyProvider2<WalletProvider, TransactionProvider, TransactionDetailViewModel>(
      create: (_) {
        _viewModel = TransactionDetailViewModel(
          widget.id,
          widget.txHash,
          Provider.of<WalletProvider>(context, listen: false),
          Provider.of<TransactionProvider>(context, listen: false),
          Provider.of<NodeProvider>(context, listen: false),
          Provider.of<AddressRepository>(context, listen: false),
          Provider.of<ConnectivityProvider>(context, listen: false),
          Provider.of<BlockExplorerProvider>(context, listen: false),
          blockTimes: context.read<BlockTimestampBackfill?>(),
        );

        _viewModel.showDialogNotifier.addListener(_showDialogListener);
        _viewModel.addListener(_onViewModelChanged);
        // 기록이 아직 없으면(방금 보낸 거래 등) 목록이 비어 있다. 기록이 생기면 갱신이 목록과 상태를 만든다
        final list = _viewModel.transactionList;
        if (list != null && list.isNotEmpty) {
          _viewModel.setTransactionStatus(TransactionUtil.getStatus(list[_viewModel.selectedTransactionIndex]));
        }

        _updateAnimation();
        return _viewModel;
      },
      update: (_, walletProvider, txProvider, viewModel) {
        viewModel!.updateProvider();
        return viewModel;
      },
      child: Consumer<TransactionDetailViewModel>(
        builder: (_, viewModel, child) {
          final txList = viewModel.transactionList;
          if (txList == null || txList.isEmpty) {
            return const Center(child: InlineLoadingIndicator(padding: EdgeInsets.zero));
          }
          final tx = viewModel.transactionList![viewModel.selectedTransactionIndex];
          final txMemo = viewModel.fetchTransactionMemo();

          return Scaffold(
            backgroundColor: context.coconutColors.background,
            appBar: CoconutAppBar.build(
              title: t.view_tx_details,
              context: context,
              backgroundColor: context.coconutColors.background,
              actionButtonList: [WalletRefreshIndicator(isRefreshing: _isPullToRefreshing)],
            ),
            body: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                CupertinoSliverRefreshControl(
                  onRefresh: () => _onRefresh(viewModel),
                  refreshTriggerPullDistance: 80,
                  refreshIndicatorExtent: 0,
                  builder: (_, _, _, _, _) => const SizedBox.shrink(),
                ),
                SliverToBoxAdapter(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        TransactionSafetyBanner(walletId: widget.id, txHash: tx.transactionHash),
                        HighlightedInfoArea(textList: DateTimeUtil.formatTimestamp(tx.timestamp.toLocal())),
                        CoconutLayout.spacing_500h,
                        _buildAmount(tx),
                        CoconutLayout.spacing_400h,
                        if (_isTransactionStatusPending(txList.last) && viewModel.isSendType != null) ...[
                          _buildFeeBumpingWidget(txList, viewModel),
                        ],
                        if (viewModel.isFetchingFromMempool) ...[
                          _buildTransactionFlowCardSkeleton(),
                        ] else if (tx.inputAddressList.isNotEmpty) ...[
                          _buildTransactionFlowCard(context, tx, viewModel),
                        ],
                        CoconutLayout.spacing_300h,
                        _buildTxInputOutputDetail(context, tx, viewModel),
                        _buildTxId(tx, viewModel),
                        _buildFeeRate(tx),
                        _buildTxMemo(context, txMemo, viewModel),
                        _buildBlockHeight(tx, viewModel),
                        _buildTagSection(context, widget.id, tx),
                        CoconutLayout.spacing_1000h,
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// 보낸 수수료 올리기의 새 거래. 보내기 완료 화면에 가려 있는 동안, 또는 그 거래가 아직 이 기기에 저장되지 않은 동안 남겨 두고
  /// 이 상세가 맨 위이고 기록이 생겼을 때 그 거래의 상세로 바꾼다. 보내기 성공과 저장은 따로 일어난다
  String? _sentFeeBumpTxid;
  DateTime? _sentFeeBumpUntil;
  bool _sentFeeBumpCheckScheduled = false;

  /// ponytail: 이 상세가 다시 보인 뒤 저장을 이만큼만 기다린다(완료 화면에서 메모·태그를 오래 써도 그 시간은 세지 않는다).
  /// 넘으면 지금 상세에 남는다(묶음이 갱신되면 칩으로 새 거래를 고를 수 있다)
  static const _sentFeeBumpWait = Duration(minutes: 1);
  ModalRoute<void>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != _route && route != null) {
      if (_route != null) routeObserver.unsubscribe(this);
      _route = route;
      routeObserver.subscribe(this, route);
    }
  }

  /// 위 화면(보내기 완료)이 닫혀 이 상세가 다시 보인다
  @override
  void didPopNext() => _scheduleSentFeeBumpCheck();

  /// 기록이 바뀌었다(갱신은 빌드 중에 알리므로 다음 프레임에 본다)
  void _onViewModelChanged() => _scheduleSentFeeBumpCheck();

  void _scheduleSentFeeBumpCheck() {
    if (_sentFeeBumpTxid == null || _sentFeeBumpCheckScheduled) return;
    _sentFeeBumpCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sentFeeBumpCheckScheduled = false;
      _trySwapToSent();
    });
  }

  /// 보낸 새 거래의 상세로 바꿀 수 있으면 바꾼다: 이 상세가 맨 위이고 그 거래의 기록이 이 기기에 있을 때만(없는 기록으로 상세를
  /// 열면 아무것도 보여 줄 수 없다). 다시 보인 뒤 기다리는 시간이 지나면 그만둔다
  void _trySwapToSent() {
    final txHash = _sentFeeBumpTxid;
    if (txHash == null || !mounted || ModalRoute.isCurrentOf(context) != true) return;
    // 기다림은 이 상세가 다시 보인 때부터 센다
    final until = _sentFeeBumpUntil ??= TransactionDetailScreen.now().add(_sentFeeBumpWait);
    if (TransactionDetailScreen.now().isAfter(until)) {
      _sentFeeBumpTxid = null;
      return;
    }
    if (context.read<TransactionProvider>().getTransactionRecord(widget.id, txHash) == null) return;
    _sentFeeBumpTxid = null;
    _replaceWithTransaction(txHash);
  }

  /// 이 상세에서 보낸 수수료 올리기 뒤: 이 상세를 새 거래의 상세로 바꾼다(애니메이션 없이 제자리에서). 그러면 처음 고른 거래와
  /// 메모가 새 거래로 맞는다. 다른 갱신(외부 대체·복구)은 고르던 거래를 그대로 둔다
  void _replaceWithTransaction(String txHash) {
    final navigator = Navigator.of(context);
    final current = ModalRoute.of(context);
    final args = current?.settings.arguments;
    final next = navigator.widget.onGenerateRoute?.call(
      RouteSettings(
        name: AppRouteNames.transactionDetail,
        arguments: TransactionDetailRouteArgs(
          id: widget.id,
          txHash: txHash,
          purpose: args is TransactionDetailRouteArgs ? args.purpose : null,
        ),
      ),
    );
    if (current == null || next == null) return;
    navigator.replace(oldRoute: current, newRoute: next);
  }

  Future<void> _onRefresh(TransactionDetailViewModel viewModel) async {
    if (_isPullToRefreshing) return;

    setState(() => _isPullToRefreshing = true);
    final stopwatch = Stopwatch()..start();
    try {
      await viewModel.onRefresh();
    } finally {
      final remaining = _minimumRefreshIndicatorDuration - stopwatch.elapsed;
      if (remaining > Duration.zero) {
        await Future<void>.delayed(remaining);
      }
      if (mounted) setState(() => _isPullToRefreshing = false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_timer != null) {
      _timer = null;
    }
    routeObserver.unsubscribe(this);
    _animationController.dispose();
    _viewModel.showDialogNotifier.removeListener(_showDialogListener);
    _viewModel.removeListener(_onViewModelChanged);
    _viewModel.clearTransationList();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _currentUnit = context.read<PreferenceProvider>().currentUnit;
    _animationController = AnimationController(vsync: this, duration: const Duration(milliseconds: 500));

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _animationController.value = 1.0;
    });
  }

  void _updateAnimation() {
    final bool slideRight = _viewModel.selectedTransactionIndex > _viewModel.previousTransactionIndex;

    _slideInAnimation = Tween<Offset>(
      begin: slideRight ? const Offset(1.0, 0.0) : const Offset(-1.0, 0.0),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _animationController, curve: Curves.easeInOut));

    _slideOutAnimation = Tween<Offset>(
      begin: Offset.zero,
      end: slideRight ? const Offset(-1.0, 0.0) : const Offset(1.0, 0.0),
    ).animate(CurvedAnimation(parent: _animationController, curve: Curves.easeInOut));
  }

  Widget _rbfHistoryWidget() {
    final rbfHistoryLineColor = context.coconutColors.feeBumpingHistoryLine;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        children: List.generate(_viewModel.feeBumpingHistoryList!.length, (index) {
          final feeHistory = _viewModel.feeBumpingHistoryList![index];
          bool isLast = index == _viewModel.feeBumpingHistoryList!.length - 1;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (index == 0)
                SizedBox(width: 7, child: Center(child: Container(width: 1, height: 4, color: rbfHistoryLineColor))),
              // 타임라인 선
              Row(
                children: [
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      Column(
                        children: [
                          Container(width: 1, height: isLast ? 16 : 33, color: rbfHistoryLineColor),
                          if (isLast) Container(width: 1, height: 16, color: Colors.transparent),
                        ],
                      ),
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(color: rbfHistoryLineColor, shape: BoxShape.circle),
                      ),
                      // )
                    ],
                  ),
                  CoconutLayout.spacing_100w,
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      CoconutChip(
                        color:
                            _viewModel.selectedTransactionIndex == index
                                ? context.coconutColors.sendingColor
                                : context.coconutColors.surface,
                        label:
                            !isLast
                                ? t.transaction_fee_bumping_screen.new_fee
                                : t.transaction_fee_bumping_screen.existing_fee,
                        labelColor:
                            _viewModel.selectedTransactionIndex == index
                                ? context.coconutColors.background
                                : context.coconutColors.primaryText,
                        isSelected: _viewModel.selectedTransactionIndex == index,
                        onTap: () {
                          _changeTransaction(index);
                        },
                      ),
                      CoconutLayout.spacing_200w,
                      Text(
                        t.transaction_fee_bumping_screen.existing_fee_value(
                          value: _formatFeeRateForDisplay(feeHistory.feeRate),
                        ),
                        style: CoconutTypography.body2_14_Number.setColor(context.coconutColors.primaryText),
                        textScaler: const TextScaler.linear(1.0),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          );
        }),
      ),
    );
  }

  void _changeTransaction(int newIndex) {
    if (newIndex == _viewModel.selectedTransactionIndex || _animationController.isAnimating) {
      return;
    }

    setState(() {
      _viewModel.updateTransactionIndex(newIndex);
      _updateAnimation();
    });

    _animationController.forward(from: 0);
  }

  Widget _cpfpHistoryWidget() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        children: List.generate(_viewModel.feeBumpingHistoryList!.length, (index) {
          final feeHistory = _viewModel.feeBumpingHistoryList![index];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 타임라인 선
              Padding(
                padding: EdgeInsets.only(left: (20 * index).toDouble()),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Stack(
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(left: 2.5),
                          child: Column(
                            children: [
                              Container(width: 1, height: 22, color: context.coconutColors.feeBumpingHistoryLine),
                              Container(width: 1, height: 11, color: Colors.transparent),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 16.5),
                          child: Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: context.coconutColors.feeBumpingHistoryLine,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ],
                    ),
                    CoconutLayout.spacing_100w,
                    Row(
                      children: [
                        CoconutChip(
                          color: context.coconutColors.surface,
                          label:
                              index == 0
                                  ? t.transaction_fee_bumping_screen.existing_fee
                                  : t.transaction_fee_bumping_screen.new_fee,
                          labelColor: context.coconutColors.primaryText,
                        ),
                        CoconutLayout.spacing_200w,
                        Text(
                          t.transaction_fee_bumping_screen.existing_fee_value(
                            value: _formatFeeRateForDisplay(feeHistory.feeRate),
                          ),
                          style: CoconutTypography.body2_14_Number.setColor(context.coconutColors.primaryText),
                          textScaler: const TextScaler.linear(1.0),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        }),
      ),
    );
  }

  bool _isTransactionStatusPending(TransactionRecord tx) {
    _timer?.cancel();

    if (tx.blockHeight != 0) {
      _timer?.cancel();
      if (_timer != null) {
        _timer = null;
      }
      return false;
    }

    // 'n분 째' 최신화를 위한 타이머, pending 상태인 tx일 때만 타이머가 작동합니다.
    _timer = Timer.periodic(const Duration(seconds: 30), (timer) {
      if (mounted) {
        setState(() {});
      }
    });
    return true;
  }

  Widget _pendingWidget(TransactionRecord tx) {
    if (_viewModel.transactionStatus == null || _viewModel.isSendType == null) {
      return Container();
    }

    return Container(
      width: MediaQuery.sizeOf(context).width,
      decoration: BoxDecoration(
        border: Border.all(width: 1, color: context.coconutColors.feeBumpingHistoryLine),
        borderRadius: BorderRadius.circular(CoconutStyles.radius_200),
      ),
      padding: const EdgeInsets.all(10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 8),
            child: PendingTransactionLottieIcon(isIncoming: !_viewModel.isSendType!, size: 24),
          ),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text.rich(
                TextSpan(
                  text: _viewModel.isSendType! ? t.status_sending : t.status_receiving,
                  style: CoconutTypography.body2_14
                      .setColor(context.coconutColors.primaryText)
                      .copyWith(fontWeight: FontWeight.w500),
                  children: [
                    TextSpan(
                      text: ' (${_getTimeGapString()})',
                      style: CoconutTypography.body3_12
                          .setColor(context.coconutColors.primaryText)
                          .copyWith(fontWeight: FontWeight.w300),
                    ),
                  ],
                ),
              ),
            ),
          ),
          CoconutLayout.spacing_50w,
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Align(
                alignment: Alignment.centerRight,
                child: Visibility(
                  visible: _viewModel.isSendType! || (_viewModel.feeBumpingHistoryList?.length ?? 0) < 2,
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: GestureDetector(
                    onTap: () async {
                      if (_viewModel.isFeeBumpingBlocked(tx)) return;
                      if (!_viewModel.isNetworkOn) {
                        CoconutToast.showToast(
                          context: context,
                          isVisibleIcon: true,
                          iconPath: CommonStateIconPath.triangleWarning,
                          text: ErrorCodes.networkError.message,
                          level: CoconutToastLevel.warning,
                        );
                        return;
                      }

                      if (_viewModel.needsMfp) {
                        final bool? result = await showNoMfpDialog(context, () {
                          if (context.mounted) {
                            Navigator.of(context).pop(true);
                          }
                        });

                        if (result == false || !mounted) {
                          return;
                        }

                        await Navigator.pushNamed(
                          context,
                          AppRouteNames.walletInfo,
                          arguments: WalletInfoRouteArgs(
                            id: widget.id,
                            walletType: _viewModel.walletType,
                            showMfpInput: true,
                          ),
                        );
                        _viewModel.setNeedsMfp();
                        return;
                      }

                      RbfSentHandoff.take(); // 앞선 다른 흐름이 남긴 값은 버린다
                      await Navigator.pushNamed(
                        context,
                        AppRouteNames.transactionFeeBumping,
                        arguments: TransactionFeeBumpingRouteArgs(
                          transaction: tx,
                          feeBumpingType: _viewModel.isSendType! ? FeeBumpingType.rbf : FeeBumpingType.cpfp,
                          id: widget.id,
                          walletName: _viewModel.getWalletName(),
                        ),
                      );
                      // 수수료 올리기를 보냈을 때만(취소·실패가 아니면) 이 상세를 보낸 새 거래의 상세로 바꾼다. 보통은 보내기 완료 화면이
                      // 위에 떠 있어 이 상세가 다시 보일 때 바꾼다(가려진 채 만들면 레이아웃 전이라 입출력 카드가 크기를 읽다 깨진다)
                      final sent = RbfSentHandoff.take();
                      if (sent == null || !mounted) return;
                      _sentFeeBumpTxid = sent;
                      _sentFeeBumpUntil = null; // 이 상세가 다시 보일 때부터 센다
                      _trySwapToSent();
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: Text(
                        _viewModel.isSendType! ? t.quick_send : t.quick_receive,
                        style: CoconutTypography.body2_14.setColor(
                          (_viewModel.isSendType!
                                  ? context.coconutColors.sendingColor
                                  : context.coconutColors.receivingColor)
                              .withValues(alpha: _viewModel.isFeeBumpingBlocked(tx) ? 0.4 : 1),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _getTimeGapString() {
    if (_viewModel.transactionList?.last.timestamp == null) {
      return '';
    }

    DateTime? timeStamp = _viewModel.transactionList?.last.timestamp;
    if (timeStamp == null) return '';

    DateTime now = DateTime.now();
    Duration difference = now.difference(timeStamp);

    if (difference.inMinutes < 1) {
      return t.transaction_detail_screen.time_ago.just_now; // 1분 미만일 경우
    } else if (difference.inMinutes < 60) {
      return t.transaction_detail_screen.time_ago.minutes(count: difference.inMinutes); // 1~59분
    } else if (difference.inHours < 24) {
      return t.transaction_detail_screen.time_ago.hours(count: difference.inHours); // 1~23시간
    } else {
      return t.transaction_detail_screen.time_ago.days(count: difference.inDays); // 1일 이상
    }
  }

  Widget _buildTransactionFlowCardSkeleton() {
    return Shimmer.fromColors(
      baseColor: context.coconutColors.surfaceSkeletonBase,
      highlightColor: context.coconutColors.surfaceSkeletonHighlight,
      child: Container(
        width: double.infinity,
        height: 180,
        decoration: BoxDecoration(
          color: context.coconutColors.surfaceSkeletonBase,
          borderRadius: BorderRadius.circular(CoconutStyles.radius_400),
        ),
      ),
    );
  }

  bool _isOutputNavigable(BuildContext context, TransactionRecord tx, String address, int outputIndex) {
    final walletProvider = context.read<WalletProvider>();
    if (!walletProvider.containsAddressInAnyWallet(address)) return false;
    final walletId = walletProvider.findWalletIdContainingAddress(address);
    if (walletId == null) return false;
    final utxoId = getUtxoId(tx.transactionHash, outputIndex);
    return walletProvider.getUtxoState(walletId, utxoId) != null;
  }

  Widget _buildTxInputOutputDetail(BuildContext context, TransactionRecord tx, TransactionDetailViewModel viewModel) {
    return Stack(
      children: [
        if (viewModel.previousTransactionIndex != viewModel.selectedTransactionIndex)
          AnimatedBuilder(
            animation: _animationController,
            builder: (context, child) {
              return SlideTransition(
                position: _slideOutAnimation,
                child: Opacity(opacity: 1.0 - _animationController.value, child: child),
              );
            },
            child: TransactionInputOutputCard(
              key: ValueKey(viewModel.getTransactionKey(viewModel.previousTransactionIndex)),
              transaction: viewModel.transactionList![viewModel.previousTransactionIndex],
              isSameAddress: viewModel.isSameAddress,
              isCoinbase: viewModel.isCoinbase,
              currentUnit: _currentUnit,
              isOutputNavigable:
                  (address, outputIndex) => _isOutputNavigable(
                    context,
                    viewModel.transactionList![viewModel.previousTransactionIndex],
                    address,
                    outputIndex,
                  ),
              onOutputTap:
                  (address, outputIndex, amount) => _navigateToUtxoDetailFromFlow(
                    viewModel.transactionList![viewModel.previousTransactionIndex],
                    FlowOutputTapTarget(address: address, amount: amount, outputIndex: outputIndex),
                    viewModel,
                  ),
            ),
          ),
        AnimatedBuilder(
          animation: _animationController,
          builder: (context, child) {
            return SlideTransition(
              position: _slideInAnimation,
              child: Opacity(opacity: _animationController.value, child: child),
            );
          },
          child: TransactionInputOutputCard(
            key: ValueKey(viewModel.getTransactionKey(viewModel.selectedTransactionIndex)),
            transaction: viewModel.transactionList![viewModel.selectedTransactionIndex],
            isSameAddress: viewModel.isSameAddress,
            isCoinbase: viewModel.isCoinbase,
            currentUnit: _currentUnit,
            isOutputNavigable:
                (address, outputIndex) => _isOutputNavigable(
                  context,
                  viewModel.transactionList![viewModel.selectedTransactionIndex],
                  address,
                  outputIndex,
                ),
            onOutputTap:
                (address, outputIndex, amount) => _navigateToUtxoDetailFromFlow(
                  tx,
                  FlowOutputTapTarget(address: address, amount: amount, outputIndex: outputIndex),
                  viewModel,
                ),
          ),
        ),
      ],
    );
  }

  Widget _buildAmount(TransactionRecord tx) {
    final bool isPositive = _getPrefix(tx) != '-';
    final Color amountColor = isPositive ? context.coconutColors.receivingColor : context.coconutColors.sendingColor;

    return GestureDetector(
      onTap: _toggleUnit,
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [_amountText(context, tx)],
            ),
          ),
          CoconutLayout.spacing_100h,
          TransactionValueSlot(
            tx: tx,
            blockTimePending: _viewModel.isBlockTimePending(tx.blockHeight),
            amountKnown:
                tx.inputAddressList.isNotEmpty || (_viewModel.isCoinbase && tx.transactionHash == widget.txHash),
            child: FiatPrice(
              satoshiAmount: tx.amount.abs(),
              textStyle: CoconutTypography.body2_14_Number.setColor(amountColor.withValues(alpha: 0.7)),
            ),
          ),
        ],
      ),
    );
  }

  List<UtxoTag> _getOutputTagsForTransaction(BuildContext context, int walletId, TransactionRecord tx) {
    final tagProvider = context.read<UtxoTagProvider>();
    final isOutputMine = context.read<WalletProvider>().containsAddressInAnyWallet;
    final selectedTags = <String, UtxoTag>{};

    for (var i = 0; i < tx.outputAddressList.length; i++) {
      final output = tx.outputAddressList[i];
      if (!isOutputMine(output.address)) continue;

      final utxoId = getUtxoId(tx.transactionHash, i);
      final tags = tagProvider.getUtxoTagsByUtxoId(walletId, utxoId);
      for (final tag in tags) {
        selectedTags[tag.id] = tag;
      }
    }
    return selectedTags.values.toList();
  }

  Widget _buildTagSection(BuildContext context, int walletId, TransactionRecord tx) {
    final selectedTags = _getOutputTagsForTransaction(context, walletId, tx);
    return UnderlineButtonItemCard(
      label: 'UTXO ${t.tag}',
      underlineButtonLabel: null,
      onTapUnderlineButton: null,
      showDivider: false,
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (selectedTags.isEmpty)
              Text('-', style: CoconutTypography.body2_14_Number.setColor(context.coconutColors.primaryText))
            else
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: List.generate(selectedTags.length, (index) {
                  final colorIndex = WalletVisualStyleUtil.normalizePaletteIndex(selectedTags[index].colorIndex);
                  final foregroundColor = tagColorPalette[colorIndex];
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
          ],
        ),
      ),
    );
  }

  Widget _buildTxMemo(BuildContext context, String? txMemo, TransactionDetailViewModel viewModel) {
    return Column(
      children: [
        UnderlineButtonItemCard(
          label: t.tx_memo,
          underlineButtonLabel: t.edit,
          onTapUnderlineButton: () {
            SingleTextFieldBottomSheet.show(
              context: context,
              title: t.tx_memo,
              screenName: AnalyticsScreenNames.transactionDetailEditMemoSheet,
              originalText: txMemo ?? '',
              completeButtonText: t.done,
              collapsedHeight: 300,
              onComplete: (memo) {
                if (!viewModel.updateTransactionMemo(memo)) {
                  CoconutToast.showToast(
                    context: context,
                    isVisibleIcon: true,
                    iconPath: CommonStateIconPath.triangleWarning,
                    text: t.toast.memo_update_failed,
                    level: CoconutToastLevel.warning,
                  );
                }
              },
            );
          },
          child: Text(
            txMemo?.isNotEmpty == true ? txMemo! : '-',
            style: CoconutTypography.body2_14_Number.setColor(context.coconutColors.primaryText),
          ),
        ),
      ],
    );
  }

  Widget _buildTxId(TransactionRecord tx, TransactionDetailViewModel viewModel) {
    return UnderlineButtonItemCard(
      isFirst: true,
      label: t.tx_id,
      underlineButtonLabel: t.view_mempool,
      onTapUnderlineButton: () {
        launchURL(
          context,
          viewModel.explorerUrlFor(BlockExplorerPathType.tx, tx.transactionHash),
          openInApp: true,
          destination: ExternalLinkDestination.explorerTx,
        );
      },
      child: CopyTextContainer(
        text: viewModel.isSendType! ? tx.transactionHash : widget.txHash,
        textStyle: CoconutTypography.body2_14_Number.setColor(context.coconutColors.primaryText),
      ),
    );
  }

  Widget _buildFeeRate(TransactionRecord tx) {
    return UnderlineButtonItemCard(
      label: t.fee_rate,
      underlineButtonLabel: '',
      onTapUnderlineButton: () {},
      child: Text(
        // 인풋을 조회할 수 없는 경우, 수수료 표시 안 함.
        tx.inputAddressList.isNotEmpty ? '${tx.feeRate.toLocaleString(maxDecimalPlaces: 2)} sats/vB' : '-',
        style: CoconutTypography.body2_14_Number.setColor(context.coconutColors.primaryText),
      ),
    );
  }

  Widget _buildBlockHeight(TransactionRecord tx, TransactionDetailViewModel viewModel) {
    return UnderlineButtonItemCard(
      label: t.block_num,
      underlineButtonLabel: tx.blockHeight != 0 ? t.view_mempool : '',
      onTapUnderlineButton: () {
        if (tx.blockHeight != 0) {
          launchURL(
            context,
            _viewModel.explorerUrlFor(BlockExplorerPathType.block, tx.blockHeight.toString()),
            openInApp: true,
            destination: ExternalLinkDestination.explorerBlock,
          );
        }
      },

      child: Text(
        tx.blockHeight != 0
            ? t.transaction_detail_screen.confirmation(
              height: tx.blockHeight.toString(),
              count: _confirmedCountText(tx, viewModel.currentBlock?.height),
            )
            : '-',
        style: CoconutTypography.body2_14_Number.setColor(context.coconutColors.primaryText),
      ),
    );
  }

  Widget _buildFeeBumpingWidget(List<TransactionRecord> txList, TransactionDetailViewModel viewModel) {
    return Column(
      children: [
        _pendingWidget(txList.first),
        if (viewModel.isSendType!)
          (txList.last.rbfHistoryList != null && txList.last.rbfHistoryList!.isNotEmpty)
              ? _rbfHistoryWidget()
              : Container()
        else
          txList.last.cpfpHistory != null ? _cpfpHistoryWidget() : Container(),
        CoconutLayout.spacing_300h,
      ],
    );
  }

  Widget _buildTransactionFlowCard(BuildContext context, TransactionRecord tx, TransactionDetailViewModel viewModel) {
    final inputAmounts = tx.inputAddressList.map((a) => a.amount.abs()).toList();
    final externalOutputAmounts = <int>[];
    final changeOutputAmounts = <int>[];
    final externalOutputTapTargets = <FlowOutputTapTarget>[];
    final navigableOutputTapTargets = <FlowOutputTapTarget>[];
    final orderedOutputs = <FlowOutputTapTarget>[];

    // isOutputMine: output 중 navigable 목록 추출
    // isOutputToMyWallet: flow 색상 추출 시 현재 지갑 주소 여부 확인 필요
    // 내 지갑 주소 & utxo 존재 시에만 navigable
    final walletProvider = context.read<WalletProvider>();
    final isOutputMine = walletProvider.containsAddressInAnyWallet;
    final isOutputToMyWallet = walletProvider.containsAddress;
    FlowOutputTapTarget? changeTapTarget;

    for (var i = 0; i < tx.outputAddressList.length; i++) {
      final output = tx.outputAddressList[i];
      final amount = output.amount.abs();
      final isChangeOutput =
          isOutputMine(output.address) && walletProvider.containsAddress(widget.id, output.address, isChange: true);

      final target = FlowOutputTapTarget(
        address: output.address,
        amount: amount,
        outputIndex: i,
        isChange: isChangeOutput,
      );
      orderedOutputs.add(target);
      if (isOutputMine(output.address)) {
        if (isChangeOutput) {
          changeOutputAmounts.add(amount);
        } else {
          externalOutputAmounts.add(amount);
          externalOutputTapTargets.add(target);
        }
        final walletId = walletProvider.findWalletIdContainingAddress(output.address);
        if (walletId != null) {
          final utxoId = getUtxoId(tx.transactionHash, i);
          final utxoState = walletProvider.getUtxoState(walletId, utxoId);
          if (utxoState != null) {
            if (isChangeOutput) {
              changeTapTarget = target;
            } else {
              navigableOutputTapTargets.add(target);
            }
          }
        }
      } else {
        externalOutputAmounts.add(amount);
        externalOutputTapTargets.add(target);
      }
    }

    if (changeTapTarget != null) {
      navigableOutputTapTargets.insert(0, changeTapTarget);
    }

    if (inputAmounts.isEmpty || (externalOutputAmounts.isEmpty && changeOutputAmounts.isEmpty)) {
      return const SizedBox.shrink();
    }

    return SendTransactionFlowCard(
      inputAmounts: List<int?>.from(inputAmounts),
      externalOutputAmounts: externalOutputAmounts,
      changeOutputAmounts: changeOutputAmounts,
      fee: tx.fee,
      currentUnit: _currentUnit,
      mode: SendTransactionFlowCardMode.navigable,
      externalOutputTapTargets: externalOutputTapTargets,
      navigableOutputTapTargets: navigableOutputTapTargets,
      isOutputMine: isOutputMine,
      walletId: widget.id,
      isOutputToMyWallet: isOutputToMyWallet,
      onOutputTap: (target) => _navigateToUtxoDetailFromFlow(tx, target, viewModel),
      transactionStatus: viewModel.transactionStatus,
      orderedOutputs: orderedOutputs,
    );
  }

  void _navigateToUtxoDetailFromFlow(
    TransactionRecord tx,
    FlowOutputTapTarget target,
    TransactionDetailViewModel viewModel,
  ) {
    final walletProvider = context.read<WalletProvider>();
    final walletId = walletProvider.findWalletIdContainingAddress(target.address);
    if (walletId == null) return;

    final derivationPath = context.read<AddressRepository>().getDerivationPath(walletId, target.address);
    final status =
        tx.blockHeight == 0
            ? (viewModel.isSendType == true ? UtxoStatus.outgoing : UtxoStatus.incoming)
            : UtxoStatus.unspent;

    final utxo = UtxoState(
      transactionHash: tx.transactionHash,
      index: target.outputIndex,
      amount: target.amount,
      derivationPath: derivationPath,
      blockHeight: tx.blockHeight,
      to: target.address,
      timestamp: tx.timestamp,
      status: status,
    );

    Navigator.pushNamed(context, AppRouteNames.utxoDetail, arguments: UtxoDetailRouteArgs(utxo: utxo, id: walletId));
  }

  String _getPrefix(TransactionRecord tx) {
    switch (TransactionUtil.getStatus(tx)) {
      case TransactionStatus.receiving:
      case TransactionStatus.received:
        return '+';
      case TransactionStatus.self:
      case TransactionStatus.selfsending:
      case TransactionStatus.sent:
      case TransactionStatus.sending:
        return '-';
      default:
        return '';
    }
  }

  Widget _amountText(BuildContext context, TransactionRecord tx) {
    final bool isPositive = _getPrefix(tx) != '-';
    final Color color = isPositive ? context.coconutColors.receivingColor : context.coconutColors.sendingColor;
    final String sign = isPositive ? '+' : '-';
    final String absAmount = _currentUnit.displayBitcoinAmount(tx.amount.abs());
    final String symbol = _currentUnit.symbol;
    final boldStyle = CoconutTypography.heading2_28_NumberBold.copyWith(fontSize: 24, color: color);
    final unitStyle = CoconutTypography.heading4_18_NumberBold.copyWith(color: color);

    if (_currentUnit.isPrefixSymbol) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(sign, style: boldStyle),
          Text(symbol, style: unitStyle),
          CoconutLayout.spacing_50w,
          Text(absAmount, style: boldStyle),
        ],
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [Text('$sign$absAmount', style: boldStyle), CoconutLayout.spacing_50w, Text(symbol, style: unitStyle)],
    );
  }

  String _confirmedCountText(TransactionRecord? tx, int? blockHeight) {
    if (blockHeight == null || tx == null) {
      return '';
    }

    if (tx.blockHeight != 0 && blockHeight != 0) {
      final confirmationCount = blockHeight - tx.blockHeight + 1;
      if (confirmationCount > 0) {
        return '$confirmationCount ';
      }
    }
    return '';
  }

  String _formatFeeRateForDisplay(double value, {int? decimalPlaces}) {
    final text =
        decimalPlaces == null
            ? (value % 1 == 0 ? value.toInt().toString() : value.toString())
            : value.toStringAsFixed(decimalPlaces);
    return text.replaceAll('.', NumberFormatConfig.instance.decimalSeparator);
  }

  void _showDialogListener() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return CoconutPopup(
          languageCode: context.read<PreferenceProvider>().language,
          title: t.alert.tx_detail.fetch_failed,
          description: t.alert.tx_detail.fetch_failed_description,
          onTapRight: () {
            Navigator.pop(context); // 팝업 닫기
            Navigator.pop(context); // 지갑 상세 이동
          },
          rightButtonText: t.OK,
        );
      },
    );
  }
}

class FeeHistory {
  final double feeRate;
  final bool isSelected;

  FeeHistory({required this.feeRate, this.isSelected = false});
}
