import 'dart:async';
import 'dart:typed_data';

import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_design_system/coconut_design_system.dart'
    hide
        CoconutAppBar,
        CoconutToolTip,
        CoconutTooltipType,
        CoconutTooltipState,
        CoconutToast,
        CoconutToastLevel,
        CoconutPopup,
        CoconutUnderlinedButton;
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/constants/lottie_path.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/error/app_error.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/transaction_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/view_model/send/broadcasting_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/screens/send/broadcasting_complete_screen.dart';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/screens/send/hot_wallet_passphrase_input_sheet.dart';
import 'package:coconut_wallet/repository/realm/payjoin_session_repository.dart';
import 'package:coconut_wallet/screens/payjoin/payjoin_vault_sign_screen.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_psbt.dart' show finalizeDeviceSignedPsbt;
import 'package:coconut_wallet/services/payjoin/payjoin_send_attempt.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_sender.dart' show PayjoinCheckedProposal;
import 'package:coconut_wallet/services/payjoin/payjoin_signer.dart';
import 'package:coconut_wallet/widgets/features/payjoin/payjoin_send_without_popup.dart';
import 'package:coconut_wallet/widgets/features/send/payjoin_send_progress_view.dart';
import 'package:coconut_wallet/widgets/features/send/payjoin_send_row.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:coconut_wallet/utils/transaction_intent_validator.dart';
import 'package:coconut_wallet/utils/transaction_util.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_tween_button.dart';
import 'package:coconut_wallet/widgets/features/send/send_transaction_flow_card.dart';
import 'package:coconut_wallet/widgets/common/dialogs/dialog.dart';
import 'package:coconut_wallet/widgets/common/overlays/coconut_loading_overlay.dart';
import 'package:coconut_wallet/widgets/common/overlays/error_tooltip.dart';
import 'package:coconut_wallet/widgets/features/send/send_amount_header.dart';
import 'package:coconut_wallet/widgets/features/send/send_output_detail_card.dart';
import 'package:coconut_wallet/widgets/features/send/tag_inheritance_dialog.dart';
import 'package:coconut_wallet/widgets/features/transaction/card/transaction_warning_card.dart';
import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:provider/provider.dart';
import 'package:coconut_wallet/constants/icon_path.dart';

class BroadcastingScreen extends StatefulWidget {
  final int? signedTransactionDraftId;

  /// 지갑 상세에서 이어서 서명하고 보낼 페이조인 보내기 세션
  final String? payjoinSendSessionId;
  final bool animateHotWalletEntry;
  final int? initialAmount;
  final int? initialTotalAmount;
  const BroadcastingScreen({
    super.key,
    this.signedTransactionDraftId,
    this.payjoinSendSessionId,
    this.animateHotWalletEntry = false,
    this.initialAmount,
    this.initialTotalAmount,
  });

  @override
  State<BroadcastingScreen> createState() => _BroadcastingScreenState();
}

enum _BroadcastAnimationOutcome { pending, succeeded, failed }

/// 보내기 진행 단계
/// - choosing: 태그 상속 선택 중 (송금 확정 전)
/// - sending: 송금 확정 후 노드 응답까지 (백그라운드·화면 이탈 시 취소 대상)
///   내용이 아래로 스크롤된 상태면 맨 위로 스크롤(320ms)한 뒤 전송하므로, 이 스크롤 구간도 포함
/// - finishing: 결과를 받아 애니메이션 마무리 중
/// - left: 화면을 떠남 (완료 화면 이동 또는 뒤로 가기, 이후 완료 화면으로 다시 이동하지 않음)
enum _BroadcastingPhase { idle, choosing, sending, finishing, left }

class _BroadcastingScreenState extends State<BroadcastingScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late BroadcastingViewModel _viewModel;
  late BitcoinUnit _currentUnit;
  late bool _showEntryChrome;
  late bool _showTransactionFlow;
  late bool _showOutputDetail;
  late bool _showBottomButton;
  late final AnimationController _broadcastLottieController;
  late final ScrollController _scrollController;
  final Completer<void> _broadcastLottieLoaded = Completer<void>();
  _BroadcastAnimationOutcome _broadcastAnimationOutcome = _BroadcastAnimationOutcome.pending;
  _BroadcastingPhase _phase = _BroadcastingPhase.idle;
  bool _showBroadcastLottie = false;
  bool _isBroadcastCompletionPhase = false;

  /// Whether this send went out as a payjoin; null when the receiver did not
  /// ask for one.
  bool? _sentAsPayjoin;

  /// 받는 사람을 기다리는 중인 페이조인 시도, 화면 전체에 진행 상황을 보여 준다
  PayjoinSendAttempt? _payjoinAttempt;

  /// 지갑 상세에서 이어 가는 페이조인 보내기일 때만
  PayjoinSessionRepository? _payjoinSessions;
  PayjoinSessionManager? _payjoinManager;

  int? get _displayAmount => _viewModel.amount ?? widget.initialAmount;

  int? get _displayTotalAmount => _viewModel.totalAmount ?? widget.initialTotalAmount;

  String get confirmText => _currentUnit.displayBitcoinAmount(_displayAmount);

  String get totalCostText {
    final cap = _viewModel.payjoinFeeCap;
    final total = _displayTotalAmount;
    if (cap == 0 || total == null) {
      return _currentUnit.displayBitcoinAmount(total, defaultWhenNull: t.calculation_failed);
    }
    return t.payjoin.send.up_to(amount: _currentUnit.displayBitcoinAmount(total + cap));
  }

  String get unitText => _currentUnit.symbol;

  bool get _isBroadcasting => _phase == _BroadcastingPhase.sending || _phase == _BroadcastingPhase.finishing;

  Future<void> _broadcast(Future<Result<String>?> Function() send) async {
    if (!mounted || _phase != _BroadcastingPhase.choosing) return;
    setState(() => _phase = _BroadcastingPhase.sending);
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      await _scrollController.animateTo(0, duration: const Duration(milliseconds: 320), curve: Curves.easeInOutCubic);
    }
    if (!mounted) return;
    await _prepareBroadcastAnimation();
    if (!mounted) return;
    final lottieAnimation = _runBroadcastLottie();
    try {
      final Result<String>? result;
      try {
        result = await send();
      } finally {
        _phase = _BroadcastingPhase.finishing;
      }

      if (result == null) {
        _broadcastAnimationOutcome = _BroadcastAnimationOutcome.failed;
        await lottieAnimation;
        if (!mounted) return;
        _restoreAfterBroadcastFailure();
        return;
      }

      if (result.isFailure) {
        _broadcastAnimationOutcome = _BroadcastAnimationOutcome.failed;
        await lottieAnimation;
        if (!mounted) return;
        _restoreAfterBroadcastFailure();
        if (_viewModel.isTransactionAccepted) {
          _goToBroadcastingCompleteIfAccepted();
          return;
        }
        vibrateMedium();
        String message = BroadcastingViewModel.broadcastFailureMessage(result.error.message);
        if (_viewModel.isTaprootScriptPathWallet && result.error.message.contains('non-final')) {
          message = t.alert.error_send.non_final_taproot_child;
        }
        if (!mounted) return;
        showInfoDialog(
          context,
          context.read<PreferenceProvider>().language,
          _viewModel.isBroadcastResultUnknown
              ? t.broadcasting_screen.dialog.result_unknown_title
              : t.broadcasting_screen.error_popup_title,
          message,
        );
        return;
      }

      if (result.isSuccess) {
        if (!mounted) return;
        if (_sentAsPayjoin == true && !_viewModel.isPayjoinProposalApplied) _sentAsPayjoin = false;
        _broadcastAnimationOutcome = _BroadcastAnimationOutcome.succeeded;
        await lottieAnimation;
        if (!mounted) return;
        if (_viewModel.tagInheritanceFailed) {
          await showInfoDialog(
            context,
            context.read<PreferenceProvider>().language,
            t.broadcasting_complete_screen.complete,
            t.broadcasting_screen.dialog.tag_apply_failed,
          );
          if (!mounted) return;
        }
        _goToBroadcastingComplete();
      }
    } catch (e) {
      _broadcastAnimationOutcome = _BroadcastAnimationOutcome.failed;
      await lottieAnimation;
      if (!mounted) return;
      _restoreAfterBroadcastFailure();
      final message = BroadcastingViewModel.broadcastFailureMessage(e);
      if (!mounted) return;
      showInfoDialog(
        context,
        context.read<PreferenceProvider>().language,
        t.broadcasting_screen.error_popup_title,
        message,
      );
      vibrateMedium();
    }
  }

  void _goToBroadcastingComplete() {
    if (_phase == _BroadcastingPhase.left) return;
    _phase = _BroadcastingPhase.left;
    Navigator.of(context).pushAndRemoveUntil(
      PageRouteBuilder<void>(
        settings: const RouteSettings(name: AppRouteNames.broadcastingComplete),
        transitionDuration: const Duration(milliseconds: 280),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder:
            (_, animation, secondaryAnimation) => BroadcastingCompleteScreen(
              id: _viewModel.walletId!,
              txHash: _viewModel.signedTx!.transactionHash,
              animateEntry: true,
              title: switch (_sentAsPayjoin) {
                true => t.payjoin.sent_as_payjoin,
                false => t.payjoin.sent_without_payjoin,
                null => null,
              },
              description:
                  _sentAsPayjoin == false
                      ? switch (_viewModel.payjoinFallbackReason) {
                        PayjoinFallbackReason.receiverSentOriginal => t.payjoin.fallback_receiver_sent,
                        PayjoinFallbackReason.skipped || null => null,
                      }
                      : null,
            ),
        transitionsBuilder:
            (_, animation, secondaryAnimation, child) =>
                FadeTransition(opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic), child: child),
      ),
      _sendStartRoute,
    );
  }

  /// 보내기를 시작한 화면
  RoutePredicate get _sendStartRoute => switch (_viewModel.sendEntryPoint) {
    SendEntryPoint.walletDetail => (route) => route.settings.name == AppRouteNames.walletDetail || route.isFirst,
    SendEntryPoint.transactionDetail =>
      (route) => route.settings.name == AppRouteNames.transactionDetail || route.isFirst,
    SendEntryPoint.home || null => (route) => route.isFirst,
  };

  Future<void> _prepareBroadcastAnimation() async {
    setState(() {
      _showEntryChrome = false;
      _showBottomButton = false;
      _broadcastAnimationOutcome = _BroadcastAnimationOutcome.pending;
      _isBroadcastCompletionPhase = false;
    });
    await Future.delayed(const Duration(milliseconds: 100));
    if (!mounted) return;
    setState(() => _showTransactionFlow = false);
    await Future.delayed(const Duration(milliseconds: 100));
    if (!mounted) return;
    setState(() => _showOutputDetail = false);
    await Future.delayed(const Duration(milliseconds: 320));
    if (!mounted) return;
    setState(() => _showBroadcastLottie = true);
    await WidgetsBinding.instance.endOfFrame;
    await _broadcastLottieLoaded.future;
  }

  Future<void> _runBroadcastLottie() async {
    const pivot = 22 / 60;
    const pivotDuration = Duration(milliseconds: 733);
    _broadcastLottieController.value = 0;
    while (_broadcastAnimationOutcome == _BroadcastAnimationOutcome.pending) {
      await _broadcastLottieController.animateTo(pivot, duration: pivotDuration, curve: Curves.easeInOut);
      if (_broadcastAnimationOutcome != _BroadcastAnimationOutcome.pending) {
        break;
      }
      await _broadcastLottieController.animateBack(0, duration: pivotDuration, curve: Curves.easeInOut);
    }

    if (_broadcastAnimationOutcome == _BroadcastAnimationOutcome.succeeded) {
      if (mounted) {
        vibrateLight();
        setState(() => _isBroadcastCompletionPhase = true);
      }
      await _broadcastLottieController.animateTo(
        1,
        duration: Duration(milliseconds: ((1 - _broadcastLottieController.value) * 2000).round()),
        curve: Curves.linear,
      );
    } else {
      _broadcastLottieController.stop();
      _broadcastLottieController.value = 0;
    }
  }

  void _restoreAfterBroadcastFailure() {
    setState(() {
      if (_phase != _BroadcastingPhase.left) _phase = _BroadcastingPhase.idle;
      _showBroadcastLottie = false;
      _showEntryChrome = true;
      _showTransactionFlow = true;
      _showOutputDetail = true;
      _showBottomButton = true;
      _isBroadcastCompletionPhase = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _viewModel,
      builder:
          (context, child) => PopScope(
            canPop: !_viewModel.isBroadcastDispatched,
            onPopInvokedWithResult: (didPop, result) {
              if (!didPop) return;
              _phase = _BroadcastingPhase.left;
              _viewModel.cancelPendingBroadcast();
              // 받는 사람을 기다리던 중이면 닫지 않고 뒤에서 계속 기다린다
              _payjoinAttempt?.detach();
              if (_viewModel.isFromSignedDraft || _viewModel.isResumingPayjoin) {
                _viewModel.clearSendInfo();
              }
            },
            child: child!,
          ),
      child: ChangeNotifierProxyProvider2<ConnectivityProvider, WalletProvider, BroadcastingViewModel>(
        create: (_) => _viewModel,
        update: (_, connectivityProvider, walletProvider, viewModel) {
          if (viewModel!.isNetworkOn != connectivityProvider.isInternetOn) {
            viewModel.setIsNetworkOn(connectivityProvider.isInternetOn);
          }

          return viewModel;
        },
        child: Consumer<BroadcastingViewModel>(
          builder: (context, viewModel, child) {
            if (viewModel.isLoadingTransaction) return const Scaffold(body: CoconutLoadingOverlay());
            final appBar = CoconutAppBar.build(title: t.broadcasting_screen.title, context: context);
            return Stack(
              children: [
                Scaffold(
                  floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
                  backgroundColor: context.coconutColors.background,
                  appBar: PreferredSize(
                    preferredSize: appBar.preferredSize,
                    child: AnimatedOpacity(
                      opacity: _showEntryChrome && !_isBroadcasting ? 1 : 0,
                      duration: const Duration(milliseconds: 280),
                      child: IgnorePointer(ignoring: !_showEntryChrome || _isBroadcasting, child: appBar),
                    ),
                  ),
                  body: SafeArea(
                    child: Stack(
                      children: [
                        _buildNormalBroadcastInfo(
                          viewModel,
                          viewModel.amount,
                          viewModel.fee,
                          viewModel.totalAmount,
                          viewModel.sendingAmountWhenAddressIsMyChange,
                          viewModel.isSendingToMyAddress,
                          viewModel.recipientAddresses,
                          viewModel.isNetworkOn,
                        ),
                        if (_isBroadcasting)
                          AnimatedPositioned(
                            duration: const Duration(milliseconds: 320),
                            curve: Curves.easeInOutCubic,
                            top:
                                _isBroadcastCompletionPhase
                                    ? MediaQuery.sizeOf(context).height * 0.3 - appBar.preferredSize.height
                                    : (MediaQuery.sizeOf(context).height -
                                            MediaQuery.paddingOf(context).vertical -
                                            appBar.preferredSize.height -
                                            118) /
                                        2,
                            left: 0,
                            right: 0,
                            child: AnimatedOpacity(
                              opacity: _showBroadcastLottie ? 1 : 0,
                              duration: const Duration(milliseconds: 220),
                              child: Column(
                                children: [
                                  Lottie.asset(
                                    TransactionLottiePath.checkSpinning,
                                    controller: _broadcastLottieController,
                                    width: 70,
                                    height: 70,
                                    repeat: false,
                                    onLoaded: (composition) {
                                      _broadcastLottieController.duration = composition.duration;
                                      if (!_broadcastLottieLoaded.isCompleted) {
                                        _broadcastLottieLoaded.complete();
                                      }
                                    },
                                  ),
                                  CoconutLayout.spacing_400h,
                                  AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 280),
                                    layoutBuilder:
                                        (currentChild, previousChildren) => Stack(
                                          alignment: Alignment.center,
                                          children: [...previousChildren, if (currentChild != null) currentChild],
                                        ),
                                    transitionBuilder: (child, animation) {
                                      final isIncoming = child.key == ValueKey(_isBroadcastCompletionPhase);
                                      final curvedAnimation = CurvedAnimation(
                                        parent: animation,
                                        curve: Curves.easeOutCubic,
                                        reverseCurve: Curves.easeInCubic,
                                      );
                                      final slideAnimation = Tween<Offset>(
                                        begin: isIncoming ? const Offset(0, 0.3) : const Offset(0, -0.4),
                                        end: Offset.zero,
                                      ).animate(curvedAnimation);

                                      return FadeTransition(
                                        opacity: curvedAnimation,
                                        child: SlideTransition(position: slideAnimation, child: child),
                                      );
                                    },
                                    child: Text(
                                      _isBroadcastCompletionPhase
                                          ? switch (_sentAsPayjoin) {
                                            true => t.payjoin.sent_as_payjoin,
                                            false => t.payjoin.sent_without_payjoin,
                                            null => t.broadcasting_complete_screen.complete,
                                          }
                                          : t.broadcasting_screen.requesting,
                                      key: ValueKey(_isBroadcastCompletionPhase),
                                      style: CoconutTypography.heading4_18_Bold.setColor(
                                        context.coconutColors.primaryText,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (viewModel.showsDraftActions) ...{
                          _BroadcastEntryTransition(
                            visible: _showBottomButton,
                            child: FixedBottomTweenButton(
                              leftButtonRatio: 0.35,
                              leftButtonClicked: () async {
                                if (viewModel.isAlreadySaved) {
                                  CoconutToast.showToast(
                                    context: context,
                                    text: t.broadcasting_screen.toast.already_saved_draft,
                                    isVisibleIcon: true,
                                  );
                                  return;
                                }
                                if (viewModel.isTransactionAccepted) {
                                  _goToBroadcastingComplete();
                                  return;
                                }
                                try {
                                  final result = await viewModel.saveTransactionDraft();
                                  if (!mounted || viewModel.isTransactionAccepted) return;
                                  if (result.isSuccess) {
                                    _showTransactionDraftSavedDialog();
                                  } else {
                                    _showTransactionDraftSaveFailedDialog(result.error.message);
                                  }
                                } catch (e) {
                                  _showTransactionDraftSaveFailedDialog(e.toString());
                                }
                              },
                              isRightButtonActive: viewModel.canSend,
                              rightButtonClicked: () async {
                                _onBroadcastButtonClicked(viewModel);
                              },
                              leftText: t.transaction_draft.save,
                              rightText: t.broadcasting_screen.btn_submit,
                              rightButtonBackgroundColor: context.coconutColors.primary,
                            ),
                          ),
                        } else ...{
                          _BroadcastEntryTransition(
                            visible: _showBottomButton,
                            child: FixedBottomButton(
                              isActive: viewModel.canSend,
                              onButtonClicked: () async {
                                _onBroadcastButtonClicked(viewModel);
                              },
                              text: t.broadcasting_screen.btn_submit,
                              backgroundColor: context.coconutColors.primary,
                            ),
                          ),
                        },
                      ],
                    ),
                  ),
                ),
                if (viewModel.isOverlayLoading)
                  const Positioned.fill(child: CoconutLoadingOverlay(applyFullScreen: true)),
                if (_payjoinAttempt case final attempt?)
                  Positioned.fill(
                    child: PayjoinSendProgressView(
                      stage: attempt.stage,
                      deadline: attempt.deadline,
                      signsAgain: viewModel.payjoinSignsTwice,
                      onSendWithoutPayjoin: attempt.abandon,
                      onRetry: attempt.retry,
                      onClose: attempt.detach,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _showTransactionDraftSavedDialog() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return CoconutPopup(
          languageCode: context.read<PreferenceProvider>().language,
          title: t.transaction_draft.dialog.transaction_draft_saved_broadcast_screen,
          description: t.transaction_draft.dialog.transaction_draft_saved_description_broadcast_screen,
          leftButtonText: t.transaction_draft.dialog.cancel,
          rightButtonText: t.transaction_draft.dialog.move,
          onTapRight: () {
            _viewModel.clearSendInfo();
            Navigator.pushNamedAndRemoveUntil(
              context,
              AppRouteNames.transactionDraft,
              (route) => route.isFirst,
              arguments: const TransactionDraftRouteArgs(isSignedTabActive: true),
            );
          },
          onTapLeft: () {
            Navigator.pop(context);
          },
        );
      },
    );
  }

  void _showTransactionDraftSaveFailedDialog(String errorMessage) {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return CoconutPopup(
          languageCode: context.read<PreferenceProvider>().language,
          title: t.transaction_draft.dialog.transaction_draft_save_failed,
          description: errorMessage,
          rightButtonText: t.transaction_draft.dialog.confirm,
          onTapRight: () {
            Navigator.pop(context);
          },
        );
      },
    );
  }

  Future<void> _showBroadcastUnavailable(BroadcastUnavailableReason reason) async {
    switch (reason) {
      case BroadcastUnavailableReason.priorResultUnknown:
        final dialog = t.broadcasting_screen.dialog;
        showInfoDialog(
          context,
          context.read<PreferenceProvider>().language,
          dialog.result_unknown_title,
          dialog.result_unknown,
        );
      case BroadcastUnavailableReason.offline:
        CoconutToast.showToast(
          context: context,
          isVisibleIcon: true,
          iconPath: CommonStateIconPath.triangleWarning,
          text: ErrorCodes.networkError.message,
          level: CoconutToastLevel.warning,
        );
      case BroadcastUnavailableReason.transactionConfirmed:
        await TransactionUtil.showTransactionConfirmedDialog(context);
    }
  }

  Future<void> _onBroadcastButtonClicked(BroadcastingViewModel viewModel) async {
    if (_phase != _BroadcastingPhase.idle) return;
    _phase = _BroadcastingPhase.choosing;
    try {
      await viewModel.onSendPressed(
        onUnavailable: _showBroadcastUnavailable,
        selectTags:
            (tags) => showDialog<List<String>>(
              context: context,
              builder:
                  (_) => TagInheritanceDialog(tags: tags, languageCode: context.read<PreferenceProvider>().language),
            ),
        onReady: (send) async {
          if (viewModel.isResumingPayjoin && _sentAsPayjoin == null) {
            final resumed = await _resumePayjoin(viewModel);
            if (!mounted) return;
            if (resumed == PayjoinAttemptResult.detached) {
              Navigator.pop(context);
              return;
            }
            _sentAsPayjoin = resumed == PayjoinAttemptResult.joined;
          } else if (viewModel.payjoinUri != null && _sentAsPayjoin == null) {
            final attempted = await _attemptPayjoin(viewModel);
            if (!mounted) return;
            if (attempted == PayjoinAttemptResult.closed || attempted == PayjoinAttemptResult.detached) {
              final sendStart = _sendStartRoute;
              _viewModel.clearSendInfo();
              Navigator.popUntil(context, sendStart);
              return;
            }
            _sentAsPayjoin = attempted == PayjoinAttemptResult.joined;
          }
          await _broadcast(send);
        },
      );
    } catch (e) {
      Logger.error('Preparing tag inheritance failed: $e');
      if (!mounted) return;
      showInfoDialog(
        context,
        context.read<PreferenceProvider>().language,
        t.broadcasting_screen.error_popup_title,
        e.toString(),
      );
    } finally {
      if (_phase == _BroadcastingPhase.choosing) {
        _phase = _BroadcastingPhase.idle;
      } else if (_phase == _BroadcastingPhase.sending && mounted) {
        _restoreAfterBroadcastFailure();
      }
    }
  }

  /// Offers the receiver a payjoin before sending, with a dialog that shows
  /// the receiver's progress and lets the sender go ahead without waiting.
  Future<PayjoinAttemptResult> _attemptPayjoin(BroadcastingViewModel viewModel) async {
    final sessions = context.read<PayjoinSessionRepository>();
    final sessionManager = context.read<PayjoinSessionManager>();
    final attempt = PayjoinSendAttempt(repository: sessions);
    var dialogOpen = true;
    setState(() => _payjoinAttempt = attempt);
    Future<void> closeDialog() async {
      if (!dialogOpen) return;
      dialogOpen = false;
      if (mounted) setState(() => _payjoinAttempt = null);
    }

    Future<String?> signProposal(PayjoinCheckedProposal proposal) async {
      if (viewModel.payjoinSigner != PayjoinSigner.hotWallet) await closeDialog();
      return _signProposal(viewModel, proposal);
    }

    try {
      final result = await viewModel.attemptPayjoin(sessions, attempt, signProposal: signProposal);
      if (result == PayjoinAttemptResult.detached && attempt.sessionId != null) {
        await sessionManager.detachSend(attempt.sessionId!);
      }
      // Let the sender see that the receiver joined before the send starts.
      if (result == PayjoinAttemptResult.joined && dialogOpen) {
        await Future.delayed(const Duration(milliseconds: 900));
      }
      return result;
    } finally {
      await closeDialog();
      attempt.dispose();
      sessionManager.sendSessionsChanged();
    }
  }

  /// 받는 사람의 제안에 이 지갑으로 서명한다. 볼트나 비밀번호 입력이 필요하면 그 화면을 연다
  Future<String?> _signProposal(BroadcastingViewModel viewModel, PayjoinCheckedProposal proposal) {
    return switch (viewModel.payjoinSigner) {
      PayjoinSigner.airGapped => _signProposalWithVault(viewModel, proposal),
      PayjoinSigner.hotWalletWithPassphrase => _signProposalWithPassphrase(viewModel, proposal),
      _ => AppGuard.runWithoutPrivacyScreen(() => viewModel.signPayjoinProposal(proposal)),
    };
  }

  /// 지갑 상세에서 이어 가는 페이조인 보내기: 저장된 받는 사람의 제안에 서명한다
  Future<PayjoinAttemptResult> _resumePayjoin(BroadcastingViewModel viewModel) async {
    final sessionId = widget.payjoinSendSessionId!;
    final proposal = await _payjoinManager!.sendProposal(sessionId);
    if (proposal == null) {
      Logger.error('Payjoin send $sessionId: no proposal to sign');
      if (mounted) {
        CoconutToast.showToast(
          context: context,
          isVisibleIcon: true,
          iconPath: CommonStateIconPath.triangleWarning,
          text: t.payjoin.send.send_now_failed,
          level: CoconutToastLevel.warning,
        );
      }
      return PayjoinAttemptResult.detached;
    }
    return viewModel.resumePayjoin(proposal, signProposal: (proposal) => _signProposal(viewModel, proposal));
  }

  /// The second signature of a wallet that keeps no passphrase. Null when the
  /// user closes the passphrase sheet.
  Future<String?> _signProposalWithPassphrase(BroadcastingViewModel viewModel, PayjoinCheckedProposal proposal) async {
    Uint8List? passphrase;
    while (passphrase == null) {
      if (!mounted) return null;
      passphrase = await promptHotWalletPassphrase(
        context,
        screenName: AnalyticsScreenNames.payjoinPassphraseSheet,
        validate: viewModel.validateHotWalletPassphrase,
      );
      if (passphrase != null) break;
      if (!mounted) return null;
      switch (await askStopSigning(context)) {
        case StopSigningChoice.send:
          return null;
        case StopSigningChoice.leave:
          throw const PayjoinSenderLeft();
        case null:
          continue;
      }
    }
    try {
      return await AppGuard.runWithoutPrivacyScreen(
        () => viewModel.signPayjoinProposal(proposal, passphrase: passphrase),
      );
    } finally {
      passphrase.fillRange(0, passphrase.length, 0);
    }
  }

  /// The second trip to Coconut Vault: the receiver's proposal out, our
  /// signatures back. Null when the user leaves without signing.
  Future<String?> _signProposalWithVault(BroadcastingViewModel viewModel, PayjoinCheckedProposal proposal) async {
    final psbtToSign = viewModel.payjoinProposalForVault(proposal);
    final result = await Navigator.push<Object?>(
      context,
      MaterialPageRoute<Object?>(
        settings: const RouteSettings(name: AnalyticsScreenNames.payjoinVaultSign),
        builder:
            (_) => PayjoinVaultSignScreen(
              psbtBase64: psbtToSign,
              walletImportSource: viewModel.walletImportSource,
              instruction:
                  viewModel.walletImportSource == WalletImportSource.coconutVault
                      ? t.payjoin.vault_sign_send(name: viewModel.walletName)
                      : t.payjoin.device_sign_send(device: viewModel.walletImportSource.displayName),
              accept: (answer) => finalizeDeviceSignedPsbt(answer, shownPsbtBase64: psbtToSign),
              confirmLeave: (context) async {
                final choice = await askStopSigning(context);
                return choice == null ? null : (result: choice);
              },
            ),
      ),
    );
    if (result == StopSigningChoice.leave) throw const PayjoinSenderLeft();
    return result is String ? result : null;
  }

  @override
  void initState() {
    super.initState();
    _showEntryChrome = !widget.animateHotWalletEntry;
    _showTransactionFlow = !widget.animateHotWalletEntry;
    _showOutputDetail = !widget.animateHotWalletEntry;
    _showBottomButton = !widget.animateHotWalletEntry;
    WidgetsBinding.instance.addObserver(this);
    _broadcastLottieController = AnimationController(vsync: this);
    _scrollController = ScrollController();
    _currentUnit = context.read<PreferenceProvider>().currentUnit;
    if (widget.payjoinSendSessionId != null) {
      _payjoinSessions = context.read<PayjoinSessionRepository>();
      _payjoinManager = context.read<PayjoinSessionManager>();
    }
    _viewModel = BroadcastingViewModel(
      Provider.of<SendInfoProvider>(context, listen: false),
      Provider.of<WalletProvider>(context, listen: false),
      Provider.of<UtxoTagProvider>(context, listen: false),
      Provider.of<ConnectivityProvider>(context, listen: false).isInternetOn,
      Provider.of<NodeProvider>(context, listen: false),
      Provider.of<TransactionProvider>(context, listen: false),
      Provider.of<TransactionDraftRepository>(context, listen: false),
      Provider.of<UtxoRepository>(context, listen: false),
      widget.signedTransactionDraftId,
      payjoinResume: switch (widget.payjoinSendSessionId) {
        final sessionId? => PayjoinSendResume(
          sessions: _payjoinSessions!,
          sessionId: sessionId,
          attach: () => _payjoinManager!.attachSend(sessionId),
        ),
        null => null,
      },
    )..addListener(() {
      if (_viewModel.isBroadcastFinalized) _goToBroadcastingCompleteIfAccepted();
    });

    final txInfo = _viewModel.setTxInfo()..ignore(); // Errors are shown after the entry animation below.
    WidgetsBinding.instance.addPostFrameCallback((duration) async {
      if (widget.animateHotWalletEntry) {
        await Future.delayed(const Duration(milliseconds: 250));
        if (mounted) {
          setState(() {
            _showEntryChrome = true;
            _showTransactionFlow = true;
            _showOutputDetail = true;
            _showBottomButton = true;
          });
        }
      }
      _viewModel.setOverlayLoading(true);

      try {
        final excludedUtxoStatus = await txInfo;
        if (excludedUtxoStatus != null && mounted && !_viewModel.isFromSignedDraft) {
          vibrateMedium();
          showInfoDialog(
            context,
            context.read<PreferenceProvider>().language,
            t.broadcasting_screen.dialog.send_unavailable,
            excludedUtxoStatus == SelectedUtxoExcludedStatus.used
                ? t.alert.error_send.used_utxo_included
                : t.alert.error_send.locked_utxo_included,
            barrierDismissible: false,
            onTapButton: () {
              Navigator.pop(context);
              Navigator.pop(context);
            },
          );
        } else if (excludedUtxoStatus != null && mounted) {
          final message =
              excludedUtxoStatus == SelectedUtxoExcludedStatus.used
                  ? t.transaction_draft.dialog.transaction_already_used_utxo_included
                  : t.transaction_draft.dialog.transaction_has_been_locked_utxo_included;
          showConfirmDialog(
            context,
            context.read<PreferenceProvider>().language,
            t.broadcasting_screen.dialog.send_unavailable,
            message,
            rightButtonText: t.delete,
            onTapRight: () async {
              Navigator.pop(context);
              _viewModel.setOverlayLoading(true);
              await Future.delayed(const Duration(seconds: 1));
              try {
                await _viewModel.deleteSignedDraft();
              } catch (e) {
                if (!mounted) return;
                showInfoDialog(
                  context,
                  context.read<PreferenceProvider>().language,
                  t.transaction_draft.dialog.transaction_draft_delete_failed,
                  e.toString(),
                );
                _viewModel.setOverlayLoading(false);
                return;
              }
              if (!mounted) return;
              Navigator.of(context).pushNamedAndRemoveUntil('/', (route) => false);
            },
          );
        }
      } on TransactionIntentMismatchException {
        vibrateMedium();
        if (!mounted) return;
        showInfoDialog(
          context,
          context.read<PreferenceProvider>().language,
          '',
          t.alert.signed_psbt.wrong_send_info,
          barrierDismissible: false,
          onTapButton: () {
            Navigator.pop(context);
            Navigator.pop(context);
          },
        );
      } catch (e) {
        vibrateMedium();
        if (!mounted) return;
        showInfoDialog(
          context,
          context.read<PreferenceProvider>().language,
          '',
          t.alert.error_tx.not_parsed(error: e),
          onTapButton: () => Navigator.pop(context),
        );
      }

      _viewModel.setOverlayLoading(false);
      // 볼트·비밀번호로 서명해야 하는 지갑은 카드의 [서명하기]가 곧 보내기다. 비밀번호를 저장한 핫월렛은
      // 페이조인이 반영된 내용을 보고 [보내기]를 눌러야 보낸다
      if (mounted &&
          _viewModel.isResumingPayjoin &&
          _viewModel.isInitDone &&
          _viewModel.payjoinSigner != PayjoinSigner.hotWallet) {
        await _onBroadcastButtonClicked(_viewModel);
      }
    });
  }

  void _goToBroadcastingCompleteIfAccepted() {
    if (!mounted || !_viewModel.isTransactionAccepted) return;
    if (_phase != _BroadcastingPhase.idle && _phase != _BroadcastingPhase.choosing) return;
    _goToBroadcastingComplete();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_phase == _BroadcastingPhase.sending &&
        (state == AppLifecycleState.hidden || state == AppLifecycleState.paused)) {
      _viewModel.cancelPendingBroadcast();
    }
  }

  @override
  void dispose() {
    // 보내지 않고 떠나면 다시 뒤에서 기다린다
    final sessionId = widget.payjoinSendSessionId;
    if (sessionId != null && _payjoinSessions?.find(sessionId)?.isClosed == false) {
      unawaited(_payjoinManager!.detachSend(sessionId));
    }
    WidgetsBinding.instance.removeObserver(this);
    _broadcastLottieController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Widget _buildNormalBroadcastInfo(
    BroadcastingViewModel viewModel,
    int? amount,
    int? fee,
    int? totalAmount,
    int? sendingAmountWhenAddressIsMyChange,
    bool isSendingToMyAddress,
    List<String> recipientAddresses,
    bool isNetworkOn,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: CoconutLayout.defaultPadding),
      child: SingleChildScrollView(
        controller: _scrollController,
        physics: _isBroadcasting ? const NeverScrollableScrollPhysics() : const AlwaysScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisAlignment: MainAxisAlignment.start,
          children: [
            if (!isNetworkOn) ErrorTooltip(isShown: !isNetworkOn, errorMessage: t.errors.network_error),
            if (viewModel.warnings.isNotEmpty) _buildUnresolvedWarning(viewModel.warnings),
            CoconutLayout.spacing_1000h,
            AnimatedSlide(
              offset:
                  _isBroadcastCompletionPhase
                      ? const Offset(0, -0.35)
                      : _isBroadcasting
                      ? const Offset(0, -0.12)
                      : Offset.zero,
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeInOutCubic,
              child: AnimatedOpacity(
                opacity: _isBroadcastCompletionPhase ? 0 : 1,
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                child: Column(
                  children: [
                    Text(
                      t.broadcasting_screen.description,
                      style: CoconutTypography.heading4_18_Bold.setColor(context.coconutColors.primaryText),
                      textAlign: TextAlign.center,
                    ),
                    CoconutLayout.spacing_400h,
                    SendAmountHeader(
                      amountText: confirmText,
                      unit: _currentUnit,
                      satoshiAmount: amount ?? widget.initialAmount ?? 0,
                      totalCostAmountText: totalCostText,
                      onTap: _toggleUnit,
                      topMargin: 0,
                      fiatTextStyle: CoconutTypography.body2_14_Number.setColor(context.coconutColors.secondaryText),
                    ),
                  ],
                ),
              ),
            ),
            CoconutLayout.spacing_300h,
            _BroadcastEntryTransition(visible: _showTransactionFlow, child: _buildTransactionFlowCard(viewModel)),
            if (viewModel.offersPayjoin && _sentAsPayjoin == null) ...[
              CoconutLayout.spacing_300h,
              _BroadcastEntryTransition(
                visible: _showOutputDetail,
                child: PayjoinSendRow(
                  isOn: viewModel.payjoinUri != null,
                  signsTwice: viewModel.payjoinSignsTwice,
                  onChanged: viewModel.setPayjoinOn,
                ),
              ),
              CoconutLayout.spacing_300h,
            ] else
              CoconutLayout.spacing_500h,
            _BroadcastEntryTransition(visible: _showOutputDetail, child: _buildOutputDetailCardSection(viewModel)),
            if (isSendingToMyAddress) ...[
              const SizedBox(height: 20),
              Text(
                t.broadcasting_screen.self_sending,
                textAlign: TextAlign.center,
                style: CoconutTypography.caption_10_Number.setColor(context.coconutColors.secondaryText),
              ),
            ],
            CoconutLayout.spacing_500h,
            CoconutLayout.spacing_2500h,
          ],
        ),
      ),
    );
  }

  Duration get _warningTransitionDuration =>
      MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context)
          ? Duration.zero
          : Durations.medium2;

  Widget _buildUnresolvedWarning(Map<String, int> renderedWarnings) {
    final copy = t.broadcasting_screen;
    final foreground = context.coconutColors.appLockWarningForeground;
    final duration = _warningTransitionDuration;
    const inset = TransactionWarningCard.verticalPadding;
    String words(String text) =>
        LocaleSettings.currentLocale == AppLocale.ko ? TextUtils.preventLineBreakInsideWords(text) : text;

    final card = TransactionWarningCard(
      message: words(copy.dialog.unresolved_send),
      backgroundColor: CoconutColors.warningAmber,
      foregroundColor: foreground,
      contentBuilder: (cardContext, message, textWidth) {
        CoconutUnderlinedButton action(String label, {required bool accept}) => CoconutUnderlinedButton(
          // A new snapshot must cancel any consent press still awaiting tap-up.
          key: ObjectKey(renderedWarnings),
          text: words(label),
          defaultColor: foreground,
          semanticsLabel: label,
          maxLines: null,
          textAlign: TextAlign.end,
          ensureMinTouchTarget: true,
          padding: const EdgeInsets.symmetric(vertical: inset),
          onTap: () {
            _viewModel.setWarningConsent(accept, renderedWarnings);
            if (accept && _viewModel.warningsAccepted) {
              Scrollable.ensureVisible(
                cardContext,
                alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
                duration: duration,
                curve: Curves.easeInOutCubic,
              );
            }
          },
        );

        final expanded = Column(
          key: const ValueKey('expanded'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: inset), child: message),
            SizedBox(
              width: textWidth,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: action(copy.unresolved_send_consent, accept: true),
              ),
            ),
          ],
        );
        final collapsed = Builder(
          key: const ValueKey('collapsed'),
          builder: (context) {
            final status = words(copy.unresolved_send_acknowledged);
            final review = action(copy.review_warning, accept: false);
            final bodyStyle = DefaultTextStyle.of(context).style;
            final summaryWidth = TextPainter.computeWidth(
              text: TextSpan(
                style: MediaQuery.boldTextOf(context) ? bodyStyle.copyWith(fontWeight: FontWeight.bold) : bodyStyle,
                children: [TextSpan(text: status), TextSpan(text: review.text, style: review.textStyle)],
              ),
              textDirection: Directionality.of(context),
              locale: Localizations.maybeLocaleOf(context),
              textScaler: MediaQuery.textScalerOf(context),
            );
            final stacked = summaryWidth + Sizes.size8 > textWidth;
            final summary = Padding(
              padding: EdgeInsets.only(top: inset, bottom: stacked ? 0 : inset),
              child: Text(status, semanticsLabel: copy.unresolved_send_acknowledged),
            );
            return Align(
              alignment: AlignmentDirectional.centerStart,
              child: SizedBox(
                width: textWidth,
                child:
                    stacked
                        ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [summary, Align(alignment: AlignmentDirectional.centerEnd, child: review)],
                        )
                        : Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [Flexible(child: summary), review],
                        ),
              ),
            );
          },
        );
        final accepted = _viewModel.warningsAccepted;
        if (duration == Duration.zero) return accepted ? collapsed : expanded;
        return AnimatedCrossFade(
          duration: duration,
          sizeCurve: Curves.easeInOutCubic,
          firstCurve: const Interval(0, 0.55),
          secondCurve: const Interval(0.45, 1),
          crossFadeState: accepted ? CrossFadeState.showSecond : CrossFadeState.showFirst,
          firstChild: expanded,
          secondChild: collapsed,
        );
      },
    );
    if (duration == Duration.zero) return _isBroadcasting ? const SizedBox.shrink() : card;
    return ClipRect(
      child: AnimatedAlign(
        duration: duration,
        curve: Curves.easeInOutCubic,
        alignment: Alignment.topCenter,
        heightFactor: _isBroadcasting ? 0 : 1,
        child: Visibility(
          visible: !_isBroadcasting,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: card,
        ),
      ),
    );
  }

  void _toggleUnit() {
    setState(() {
      _currentUnit = _currentUnit.next;
    });
  }

  Widget _buildTransactionFlowCard(BroadcastingViewModel viewModel) {
    final inputCount = viewModel.inputCount;
    final List<int?> inputAmounts = List<int?>.from(viewModel.inputAmounts);
    if (inputAmounts.length != inputCount) {
      inputAmounts
        ..clear()
        ..addAll(List<int?>.filled(inputCount, null));
    }

    return SendTransactionFlowCard(
      inputAmounts: inputAmounts,
      externalOutputAmounts: viewModel.externalOutputAmounts,
      externalOutputTapTargets: [
        for (final item in viewModel.outputDetailItems)
          if (!item.isChange)
            FlowOutputTapTarget(address: item.address, amount: item.amount, outputIndex: item.outputIndex),
      ],
      changeOutputAmounts: viewModel.changeOutputAmounts,
      fee: viewModel.fee,
      currentUnit: _currentUnit,
      showsCounterpartyInput: viewModel.payjoinUri != null,
      counterpartyFeeCap: viewModel.payjoinFeeCap,
    );
  }

  Widget _buildOutputDetailCardSection(BroadcastingViewModel viewModel) {
    final detailItems = viewModel.outputDetailItems;
    if (detailItems.isEmpty) {
      return const SizedBox.shrink();
    }

    final uiItems =
        detailItems.map((item) {
          return OutputDetailItem(
            label: item.isChange ? t.change : t.send_confirm_screen.flow_output_title(index: item.outputIndex),
            address: item.address,
            amountSats: item.amount,
            isChange: item.isChange,
          );
        }).toList();

    return SendOutputDetailCard(items: uiItems, currentUnit: _currentUnit);
  }
}

class _BroadcastEntryTransition extends StatelessWidget {
  const _BroadcastEntryTransition({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !visible,
    child: AnimatedSlide(
      offset: visible ? Offset.zero : const Offset(0, 0.12),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      child: AnimatedOpacity(opacity: visible ? 1 : 0, duration: const Duration(milliseconds: 240), child: child),
    ),
  );
}
