import 'package:coconut_wallet/services/model/response/recommended_fee.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'dart:async';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/constants/icon_path.dart';

import 'package:coconut_design_system/coconut_design_system.dart'
    hide CoconutUnderlinedButton, CoconutOptionPicker, CoconutTextField, CoconutTextFieldStyle;
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/ui/coconut/coconut_option_picker.dart';
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/core/exceptions/transaction_creation/transaction_creation_exception.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/utxo_merge_enums.dart';
import 'package:coconut_wallet/extensions/string_extensions.dart';
import 'package:coconut_wallet/extensions/widget_animation_extensions.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/utxo/utxo_tag.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/utxo_merge/utxo_merge_view_model.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/constants/dust_constants.dart';
import 'package:coconut_wallet/screens/common/tag_select_bottom_sheet.dart';
import 'package:coconut_wallet/screens/wallet_detail/utxo_overview/utxo_bucket_card_row.dart';
import 'package:coconut_wallet/utils/address_util.dart';
import 'package:coconut_wallet/utils/address_scan_util.dart';
import 'package:coconut_wallet/utils/wallet_visual_style_util.dart';
import 'package:coconut_wallet/utils/datetime_util.dart';
import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/utils/numeric_input_formatters.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/features/utxo/bottom_sheet/estimated_fee_bottom_sheet.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/common/loading/wallet_syncing_label.dart';
import 'package:coconut_wallet/widgets/common/text/fixed_text_scale.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:coconut_wallet/widgets/common/overlays/error_tooltip.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_svg/svg.dart';
import 'package:coconut_wallet/widgets/features/utxo/summary/animated_summary_card.dart';
import 'package:provider/provider.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:shimmer/shimmer.dart';

part 'utxo_merge_screen_components.dart';
part 'utxo_merge_screen_models.dart';
part 'utxo_merge_screen_animations.dart';
part 'utxo_merge_screen_bottom_sheets.dart';

class UtxoMergeScreen extends StatefulWidget {
  final int id;
  final bool isActive;

  /// 미리 선택해 둘 UTXO id(작은 금액 합치기). 쓸 수 있는 UTXO가 2개 이상 남을 때만 적용한다.
  final Set<String>? initialSelectedUtxoIds;

  /// 테스트에서 추천 수수료 조회를 바꿔 끼울 때 쓴다.
  final Future<RecommendedFee?> Function()? recommendedFeesLoader;

  const UtxoMergeScreen({
    super.key,
    required this.id,
    required this.isActive,
    this.initialSelectedUtxoIds,
    this.recommendedFeesLoader,
  });

  @override
  State<UtxoMergeScreen> createState() => _UtxoMergeScreenState();
}

class _UtxoMergeScreenState extends State<UtxoMergeScreen> with SingleTickerProviderStateMixin {
  static const Duration _headerAnimationDuration = Duration(milliseconds: 800);
  static const Duration _optionPickerAnimationDuration = Duration(milliseconds: 600);
  static const Duration _newestPickerRevealDelay = Duration(milliseconds: 1500);
  static const Duration _autoOpenBottomSheetDelay = Duration(milliseconds: 0);

  late UtxoMergeViewModel _viewModel;
  late final AnimationController _receiveAddressSummaryLottieController;
  MergeState? _lastObservedSummaryMergeState;
  late int _lastUsedUtxoExcludedNonce;
  bool _needsRevalidation = false;
  bool _isAmountTextHighlighted = false;
  UtxoMergeStep? _displayedHeaderStep;
  UtxoMergeStep? _pendingHeaderStep;
  UtxoMergeStep? _lastObservedHeaderStep;
  bool _isHeaderFadingOut = false;
  int _headerAnimationNonce = 0;
  UtxoMergeStep? _displayedOptionPickerStep;
  UtxoMergeStep? _pendingOptionPickerStep;
  UtxoMergeStep? _lastObservedOptionPickerStep;
  int _optionPickerAnimationNonce = 0;
  final List<UtxoMergeStep> _visibleOptionPickerSteps = [];
  bool _isMergeMethodBottomSheetOpen = false;
  bool _isAmountRangeBottomSheetOpen = false;
  bool _isTagBottomSheetOpen = false;
  bool _isReceiveAddressBottomSheetOpen = false;
  bool _isFeeBottomSheetOpen = false;

  Color get _pickerDividerColor => context.coconutColors.inputBorderUnfocused;

  @override
  void initState() {
    super.initState();
    _receiveAddressSummaryLottieController = AnimationController(vsync: this, duration: const Duration(seconds: 1));
    _viewModel = UtxoMergeViewModel(
      widget.id,
      context.read<UtxoRepository>(),
      context.read<UtxoTagProvider>(),
      context.read<SendInfoProvider>(),
      context.read<WalletProvider>(),
      context.read<NodeProvider>(),
      _onWalletSynced,
      recommendedFeesLoader: widget.recommendedFeesLoader,
    )..initialize();
    if (widget.initialSelectedUtxoIds != null && _viewModel.applyInitialSelection(widget.initialSelectedUtxoIds!)) {
      // 첫 프레임 뒤에 합치기 거래를 준비한다. 수수료는 화면이 열린 뒤 받아 오므로 받으면 다시 준비된다.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_viewModel.prepareMergeTransaction());
      });
    }
    _lastObservedSummaryMergeState = _viewModel.mergeState;
    _lastUsedUtxoExcludedNonce = _viewModel.usedUtxoExcludedNonce;
    _viewModel.addListener(_handleMergeSummaryStateChanged);
    _viewModel.addListener(_handleUsedUtxoExcluded);
  }

  @override
  void didUpdateWidget(covariant UtxoMergeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      _needsRevalidation = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _revalidateIfVisible());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.of(context)?.isCurrent ?? true) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _revalidateIfVisible());
    }
  }

  /// 업데이트가 끝났을 때 이 탭이 보이는 중이면 바로, 아니면 다시 보일 때 UTXO를 다시 확인
  void _onWalletSynced() {
    _needsRevalidation = true;
    _revalidateIfVisible();
  }

  void _revalidateIfVisible() {
    if (!_needsRevalidation || !mounted || !widget.isActive) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    _needsRevalidation = false;
    _viewModel.revalidateAvailableUtxos();
  }

  @override
  void dispose() {
    _viewModel.removeListener(_handleMergeSummaryStateChanged);
    _viewModel.removeListener(_handleUsedUtxoExcluded);
    _receiveAddressSummaryLottieController.dispose();
    _viewModel.dispose();
    super.dispose();
  }

  void _handleMergeSummaryStateChanged() {
    final state = _viewModel.mergeState;
    if (state == _lastObservedSummaryMergeState) return;
    _lastObservedSummaryMergeState = state;
    _applyLottieForMergeState(state);
  }

  void _handleUsedUtxoExcluded() {
    final nonce = _viewModel.usedUtxoExcludedNonce;
    if (nonce == _lastUsedUtxoExcludedNonce) return;
    _lastUsedUtxoExcludedNonce = nonce;
    CoconutToast.showToast(
      context: context,
      isVisibleIcon: true,
      iconPath: CommonStateIconPath.triangleWarning,
      text: t.send_screen.toast.draft_utxo_used,
      level: CoconutToastLevel.warning,
    );
  }

  void _applyLottieForMergeState(MergeState state) {
    switch (state) {
      case MergeState.preparing:
        if (!_receiveAddressSummaryLottieController.isAnimating) {
          _receiveAddressSummaryLottieController
            ..stop()
            ..reset()
            ..repeat(period: const Duration(seconds: 1));
        }
        break;
      case MergeState.ready:
      case MergeState.failed:
      case MergeState.notEnoughSelectedUtxo:
        _receiveAddressSummaryLottieController
          ..stop()
          ..value = 1;
        break;
      case MergeState.idle:
        _receiveAddressSummaryLottieController.stop();
        if (_viewModel.selectedUtxoCount == 1) {
          _receiveAddressSummaryLottieController.value = 1;
        } else {
          _receiveAddressSummaryLottieController.reset();
        }
        break;
    }
  }

  void _setScreenState(VoidCallback fn) {
    if (!mounted) return;
    setState(fn);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _viewModel.clearSendInfo();
        }
      },
      child: ChangeNotifierProvider<UtxoMergeViewModel>.value(
        value: _viewModel,
        child: Scaffold(backgroundColor: context.coconutColors.background, body: _buildBody(context)),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    return Selector<UtxoMergeViewModel, UtxoMergeStep>(
      selector: (_, vm) => vm.currentStep,
      builder: (context, currentStep, _) {
        if (currentStep == UtxoMergeStep.entry) {
          // 2개 <= n(UTXO) < 11
          return _buildFewUtxosWarning();
        }
        return _buildMergeContent(context);
      },
    );
  }

  Widget _buildFewUtxosWarning() {
    int utxoCount = _viewModel.utxoCount;

    return Stack(
      children: [
        Container(
          width: MediaQuery.sizeOf(context).width,
          padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              CoconutSlideUpAnimation(
                delay: const Duration(milliseconds: 600),
                child: Text(
                  t.merge_utxos_screen.not_enough_utxos,
                  style: CoconutTypography.heading4_18_Bold,
                  textAlign: TextAlign.center,
                ),
              ),
              CoconutLayout.spacing_800h,
              CoconutSlideUpAnimation(
                delay: const Duration(milliseconds: 900),
                child: Text(
                  t.merge_utxos_screen.efficient_utxo_state(count: utxoCount),
                  textAlign: TextAlign.center,
                  style: CoconutTypography.body2_14,
                ),
              ),
            ],
          ),
        ),
        CoconutSlideUpAnimation(
          delay: const Duration(milliseconds: 1200),
          child: FixedBottomButton(
            onButtonClicked: () {
              _viewModel.setCurrentStep(UtxoMergeStep.selectMergeMethod);
              debugPrint(_viewModel.currentStep.toString());
            },
            text: t.merge_utxos_screen.merge_anyway,
          ),
        ),
      ],
    );
  }

  Widget _buildMergeContent(BuildContext context) {
    return Selector<
      UtxoMergeViewModel,
      ({bool hasUnexpectedError, bool isMergeButtonVisible, UtxoMergeStep currentStep})
    >(
      selector:
          (context, viewModel) => (
            hasUnexpectedError: viewModel.hasUnexpectedError,
            isMergeButtonVisible: viewModel.isMergeButtonVisible,
            currentStep: viewModel.currentStep,
          ),
      builder: (context, selector, child) {
        _scheduleHeaderAnimation(selector.currentStep);
        _scheduleOptionPickerAnimation(selector.currentStep);
        return SizedBox(
          height: MediaQuery.sizeOf(context).height - MediaQuery.paddingOf(context).top - kToolbarHeight,
          child: Stack(
            children: [
              SingleChildScrollView(
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    selector.hasUnexpectedError
                        ? 100
                        : (selector.currentStep == UtxoMergeStep.selectReceiveAddress ? 8 : 32),
                    16,
                    selector.isMergeButtonVisible ? 160 : 16,
                  ),
                  child: MediaQuery(
                    data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.0)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildAnimatedHeader(),
                        CoconutLayout.spacing_500h,
                        _buildVisibleOptionPickers(context),
                      ],
                    ),
                  ),
                ),
              ),

              /// Unexpected Error Tooltip
              _buildUnexpectedErrorTooltip(),
              _buildMergeCta(),
            ],
          ),
        );
      },
    );
  }

  Widget _buildUnexpectedErrorTooltip() {
    return Selector<UtxoMergeViewModel, ({bool hasUnexpectedError})>(
      selector: (context, viewModel) => (hasUnexpectedError: viewModel.hasUnexpectedError),
      builder: (context, selector, child) {
        return Positioned(
          top: 16,
          left: 16,
          right: 16,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            transitionBuilder: (child, animation) => FadeTransition(opacity: animation, child: child),
            child: ErrorTooltip(
              key: const ValueKey('unexpected-error-tooltip'),
              isShown: selector.hasUnexpectedError,
              errorMessage: '${t.errors.unexpected}\n${_viewModel.unexpectedErrorMessage}',
            ),
          ),
        );
      },
    );
  }

  Widget _buildMergeCta() {
    return Selector<
      UtxoMergeViewModel,
      ({
        bool isMergeButtonVisible,
        bool isMergeButtonEnabled,
        bool isWalletSyncing,
        MergeState summaryState,
        MergeRecommendationLevelAndInfo? mergeRecommendationLevelAndInfo,
        List<String> additionalWarnings,
      })
    >(
      selector:
          (_, viewModel) => (
            isMergeButtonVisible: viewModel.isMergeButtonVisible,
            isMergeButtonEnabled: viewModel.isMergeButtonEnabled,
            isWalletSyncing: viewModel.isWalletSyncing,
            summaryState: viewModel.mergeState,
            mergeRecommendationLevelAndInfo: viewModel.mergeRecommendationLevelAndInfo,
            additionalWarnings: viewModel.additionalWarnings,
          ),
      builder: (context, ctaState, child) {
        if (!ctaState.isMergeButtonVisible) {
          return const SizedBox.shrink();
        }

        Widget? subWidget =
            ctaState.isWalletSyncing
                ? const WalletSyncingLabel()
                : _getMergeButtonSubTextWidget(
                  ctaState.additionalWarnings,
                  ctaState.summaryState,
                  ctaState.mergeRecommendationLevelAndInfo,
                );

        return Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: SizedBox(
            height: subWidget != null ? 148 : 120,
            child: FixedBottomButton(
              onButtonClicked: _onMergeButtonClicked,
              isActive: ctaState.isMergeButtonEnabled,
              text: t.apply,
              subWidget: subWidget,
            ),
          ),
        );
      },
    );
  }

  Widget? _getMergeButtonSubTextWidget(
    List<String> warningMessages,
    MergeState summaryState,
    MergeRecommendationLevelAndInfo? mergeRecommendationLevelAndInfo,
  ) {
    final messages = <({String message, Color color})>[];

    for (final warning in warningMessages) {
      messages.add((message: warning, color: context.coconutColors.warning));
    }

    switch (summaryState) {
      case MergeState.notEnoughSelectedUtxo:
        messages.add((message: t.toast.merge_utxos_unavailable_description, color: context.coconutColors.danger));
      case MergeState.ready:
        if (mergeRecommendationLevelAndInfo != null) {
          final color = switch (mergeRecommendationLevelAndInfo.mergeRecommendationLevel) {
            MergeRecommendationLevel.discouraged => context.coconutColors.danger,
            MergeRecommendationLevel.neutral => context.coconutColors.warning,
            MergeRecommendationLevel.recommended => context.coconutColors.primaryText,
          };
          messages.add((message: mergeRecommendationLevelAndInfo.message, color: color));
        }
      case MergeState.idle:
      case MergeState.preparing:
      case MergeState.failed:
        return const SizedBox.shrink();
    }

    if (messages.isEmpty) {
      return const SizedBox.shrink();
    }

    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.0)),
      child: Column(
        children:
            messages
                .map(
                  (e) =>
                      Text(e.message, style: CoconutTypography.body3_12.setColor(e.color), textAlign: TextAlign.center),
                )
                .toList(),
      ),
    );
  }

  Future<void> _onMergeButtonClicked() async {
    if (_viewModel.mergeState != MergeState.ready || _viewModel.isWalletSyncing) return;

    context.loaderOverlay.show();

    try {
      if (!await _viewModel.saveForNext()) {
        return;
      }

      if (!mounted) return;
      context.loaderOverlay.hide();
      await Navigator.pushNamed(
        context,
        AppRouteNames.sendConfirm,
        arguments: SendConfirmRouteArgs(currentUnit: context.read<PreferenceProvider>().currentUnit),
      );
      if (mounted && widget.isActive) {
        _needsRevalidation = false;
        _viewModel.revalidateAvailableUtxos();
      }
    } finally {
      if (mounted && context.loaderOverlay.visible) {
        context.loaderOverlay.hide();
      }
    }
  }

  void _scheduleBottomSheetOpen(UtxoMergeStep step) async {
    if (step == UtxoMergeStep.selectReceiveAddress) return;
    await Future.delayed(_autoOpenBottomSheetDelay);
    // 옵션 피커가 생긴 뒤 BottomSheet 자동 노출 예약
    switch (step) {
      case UtxoMergeStep.selectMergeMethod:
        if (!_viewModel.didConfirmMergeMethod) {
          if (_canAutoOpenBottomSheet) {
            _showMergeOptionBottomSheet();
          }
        }
        break;
      case UtxoMergeStep.selectAmountRange:
        if (!_viewModel.didConfirmAmountRange) {
          if (_canAutoOpenBottomSheet) {
            _showAmountRangeBottomSheet();
          }
        }
        break;
      case UtxoMergeStep.selectTag:
        if (!_viewModel.didConfirmTagCriteria) {
          if (_canAutoOpenBottomSheet) {
            _showTagSelectBottomSheet();
          }
        }
        break;
      case UtxoMergeStep.selectReceiveAddress:
      default:
        break;
    }
  }

  bool get _canAutoOpenBottomSheet {
    final route = ModalRoute.of(context);
    return mounted &&
        widget.isActive &&
        !_isMergeMethodBottomSheetOpen &&
        !_isAmountRangeBottomSheetOpen &&
        !_isTagBottomSheetOpen &&
        !_isReceiveAddressBottomSheetOpen &&
        (route?.isCurrent ?? false);
  }

  String? _headerTextForStep(UtxoMergeStep? step) {
    switch (step) {
      case UtxoMergeStep.selectMergeMethod:
        return t.merge_utxos_screen.select_merge_method;
      case UtxoMergeStep.selectAmountRange:
        return t.merge_utxos_screen.select_amount_range;
      case UtxoMergeStep.selectTag:
        return t.merge_utxos_screen.select_tag;
      default:
        return null;
    }
  }

  Widget _buildAnimatedHeader() {
    final step = _displayedHeaderStep;

    if (step == null) {
      return const SizedBox.shrink();
    }

    if (step == UtxoMergeStep.selectReceiveAddress) {
      if (_viewModel.mergeState == MergeState.idle) {
        return const SizedBox.shrink();
      }

      final summaryCard = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTransactionSummaryCard(),
          Selector<UtxoMergeViewModel, ({bool hasDustUtxosInInputs, UtxoMergeMethod currentMethod})>(
            selector: (_, vm) => (hasDustUtxosInInputs: vm.hasDustUtxosInInputs, currentMethod: vm.currentMethod),
            builder: (context, value, _) {
              if (!value.hasDustUtxosInInputs || value.currentMethod == UtxoMergeMethod.smallAmounts) {
                return const SizedBox.shrink();
              }

              return Column(children: [const SizedBox(height: 12), _buildDustWarningRow()]);
            },
          ),
          const SizedBox(height: 12),
        ],
      );

      if (_isHeaderFadingOut) {
        return summaryCard.fadeOutAnimation(
          key: ValueKey('merge-header-out-${step.name}-$_headerAnimationNonce'),
          duration: const Duration(milliseconds: 100),
        );
      }

      return summaryCard.fadeInAnimation(
        key: ValueKey('merge-header-in-${step.name}-$_headerAnimationNonce'),
        duration: _headerAnimationDuration,
        delay: const Duration(milliseconds: 300),
      );
    }

    final text = _headerTextForStep(step);
    if (text == null) {
      return const SizedBox.shrink();
    }

    if (_isHeaderFadingOut) {
      return text.characterFadeOutAnimation(
        key: ValueKey('merge-header-out-${step.name}-$_headerAnimationNonce'),
        textStyle: CoconutTypography.heading4_18_Bold.setColor(context.coconutColors.primaryText),
        duration: const Duration(milliseconds: 100),
        slideDirection: CoconutCharacterFadeSlideDirection.slideUp,
      );
    }

    return text.characterFadeInAnimation(
      key: ValueKey('merge-header-in-${step.name}-$_headerAnimationNonce'),
      textStyle: CoconutTypography.heading4_18_Bold.setColor(context.coconutColors.primaryText),
      duration: _headerAnimationDuration,
      delay: const Duration(milliseconds: 300),
      slideDirection: CoconutCharacterFadeSlideDirection.slideDown,
    );
  }

  Widget _buildTransactionSummaryCard() {
    return Selector<
      UtxoMergeViewModel,
      ({UtxoMergeMethod method, MergeState mergeState, String selectedUtxosTotalAmountText, int selectedUtxoCount})
    >(
      selector:
          (_, vm) => (
            method: vm.currentMethod,
            mergeState: vm.mergeState,
            selectedUtxosTotalAmountText: vm.selectedUtxosTotalAmountText,
            selectedUtxoCount: vm.selectedUtxoCount,
          ),
      builder: (context, selector, _) {
        final isPreparing = selector.mergeState == MergeState.preparing;
        final isReady = selector.mergeState == MergeState.ready;
        final isFailed = selector.mergeState == MergeState.failed;
        final isInputOne = selector.mergeState == MergeState.notEnoughSelectedUtxo;
        final summaryContent = _buildReceiveAddressSummaryContent(
          method: selector.method,
          selectedUtxoCount: selector.selectedUtxoCount,
          selectedUtxosTotalAmountText: selector.selectedUtxosTotalAmountText,
          isPreparing: isPreparing,
          isReady: isReady,
          isFailed: isFailed,
          isInputOne: isInputOne,
        );
        return AnimatedSummaryCard(
          cardKey: const ValueKey('merge-transaction-summary-card'),
          lottieController: _receiveAddressSummaryLottieController,
          onLottieLoaded: (composition) {
            _receiveAddressSummaryLottieController.duration = composition.duration;
            if (_displayedHeaderStep == UtxoMergeStep.selectReceiveAddress) {
              if (isReady || isFailed || isInputOne) {
                _receiveAddressSummaryLottieController.value = 1;
              } else if (isPreparing && !_receiveAddressSummaryLottieController.isAnimating) {
                _receiveAddressSummaryLottieController.repeat(
                  period: _receiveAddressSummaryLottieController.duration ?? composition.duration,
                );
              } else if (!isPreparing) {
                _receiveAddressSummaryLottieController.reset();
              }
            }
          },
          child: summaryContent,
        );
      },
    );
  }

  Widget _buildDustWarningRow() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            t.merge_utxos_screen.dust_warning,
            style: CoconutTypography.body3_12.setColor(context.coconutColors.warning),
          ),
        ),
        ShrinkAnimationButton(
          onPressed: _toggleDustExclusion,
          defaultColor: Colors.transparent,
          pressedOverlayColor: context.coconutColors.surfacePressOverlay,
          borderRadius: 8,
          borderWidth: 0,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: context.coconutColors.border, width: 1),
                  ),
                  child:
                      _viewModel.excludeDustUtxos
                          ? Center(
                            child: SvgPicture.asset(
                              CommonActionIconPath.check,
                              width: 12,
                              height: 12,
                              colorFilter: ColorFilter.mode(context.coconutColors.primaryText, BlendMode.srcIn),
                            ),
                          )
                          : null,
                ),
                const SizedBox(width: 8),
                Text(
                  t.merge_utxos_screen.exclude_dust,
                  style: CoconutTypography.body3_12.setColor(context.coconutColors.primaryText),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDustWarningToggleCompact() {
    return ShrinkAnimationButton(
      onPressed: _toggleDustExclusion,
      defaultColor: Colors.transparent,
      pressedOverlayColor: context.coconutColors.surfacePressOverlay,
      borderRadius: 8,
      borderWidth: 0,
      child: Padding(
        padding: const EdgeInsets.all(0),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: context.coconutColors.border, width: 1),
              ),
              child:
                  _viewModel.excludeDustUtxos
                      ? Center(
                        child: SvgPicture.asset(
                          CommonActionIconPath.check,
                          width: 14,
                          height: 14,
                          colorFilter: ColorFilter.mode(context.coconutColors.primaryText, BlendMode.srcIn),
                        ),
                      )
                      : null,
            ),
            const SizedBox(width: 8),
            Text(
              t.merge_utxos_screen.exclude_dust,
              style: CoconutTypography.body3_12.setColor(context.coconutColors.primaryText),
            ),
          ],
        ),
      ),
    );
  }

  void _toggleDustExclusion() {
    setState(() {
      _viewModel.toggleDustExclusion();
    });
    unawaited(_viewModel.prepareMergeTransaction());
  }

  Widget _buildReceiveAddressSummaryContent({
    required UtxoMergeMethod method,
    required int selectedUtxoCount,
    required String selectedUtxosTotalAmountText,
    required bool isPreparing,
    required bool isReady,
    required bool isFailed,
    required bool isInputOne,
  }) {
    if (isReady || isFailed || isInputOne) {
      final content =
          isInputOne
              ? _buildSingleSelectionSummaryText(
                method: method,
                selectedUtxoCount: selectedUtxoCount,
                selectedUtxosTotalAmountText: selectedUtxosTotalAmountText,
              )
              : _buildMultiSelectionSummaryText(
                method: method,
                selectedUtxoCount: selectedUtxoCount,
                selectedUtxosTotalAmountText: selectedUtxosTotalAmountText,
              );

      return content.fadeInAnimation(
        key: ValueKey('receive-address-summary-text-fade-${_viewModel.receiveAddressSummaryAnimationNonce}'),
        duration: const Duration(milliseconds: 260),
      );
    }

    if (isPreparing) {
      return _buildReceiveAddressSummarySkeleton();
    }

    return _buildReceiveAddressSummaryFallback(message: '');
  }

  Widget _buildSingleSelectionSummaryText({
    required UtxoMergeMethod method,
    required int selectedUtxoCount,
    required String selectedUtxosTotalAmountText,
  }) {
    return RichText(
      key: const ValueKey('receive-address-summary-single-selection-text'),
      text: TextSpan(
        style: CoconutTypography.body1_16_Bold.setColor(context.coconutColors.primaryText),
        children: [
          _buildSelectableSummaryHeadlineSpan(_getSummaryCardHeadlineText(method, selectedUtxoCount)),
          const TextSpan(text: ','),
          TextSpan(text: t.merge_utxos_screen.summary_card_total(amount: selectedUtxosTotalAmountText)),
          TextSpan(text: _summaryCardDestinationText),
        ],
      ),
    );
  }

  Widget _buildMultiSelectionSummaryText({
    required UtxoMergeMethod method,
    required int selectedUtxoCount,
    required String selectedUtxosTotalAmountText,
  }) {
    return RichText(
      key: const ValueKey('receive-address-summary-text'),
      text: TextSpan(
        style: CoconutTypography.body1_16_Bold.setColor(context.coconutColors.primaryText),
        children: [
          _buildSelectableSummaryHeadlineSpan(_getSummaryCardHeadlineText(method, selectedUtxoCount)),
          const TextSpan(text: ','),
          TextSpan(text: t.merge_utxos_screen.summary_card_total(amount: selectedUtxosTotalAmountText)),
          TextSpan(text: _summaryCardDestinationText),
        ],
      ),
    );
  }

  TextSpan _buildSelectableSummaryHeadlineSpan(String text) {
    return TextSpan(
      text: text,
      style: TextStyle(
        decoration: TextDecoration.underline,
        color: _isAmountTextHighlighted ? context.coconutColors.secondaryText : context.coconutColors.primaryText,
      ),
      recognizer:
          TapGestureRecognizer()
            ..onTapDown = (_) {
              setState(() {
                _isAmountTextHighlighted = true;
              });
            }
            ..onTapUp = (_) {
              setState(() {
                _isAmountTextHighlighted = false;
              });
              _showSelectedUtxosPreviewBottomSheet();
            }
            ..onTapCancel = () {
              setState(() {
                _isAmountTextHighlighted = false;
              });
            },
    );
  }

  String _getSummaryCardHeadlineText(UtxoMergeMethod method, int utxoCount) {
    return t.merge_utxos_screen.summary_card_headline(
      count: utxoCount,
      amount_range: _summaryCardAmountRangeText(method),
    );
  }

  String get _summaryCardDestinationText {
    if (_viewModel.isDirectInputReceiveAddressWarning) {
      return t.merge_utxos_screen.summary_card_destination(
        destination: t.merge_utxos_screen.summary_card_to_unowned_address_destination,
      );
    }
    final walletName = _viewModel.selectedReceiveAddressWalletName;
    if (walletName != null && walletName.isNotEmpty) {
      return t.merge_utxos_screen.summary_card_destination(
        destination: t.merge_utxos_screen.summary_card_to_wallet_destination(wallet_name: walletName),
      );
    }
    return t.merge_utxos_screen.summary_card_destination(
      destination: t.merge_utxos_screen.summary_card_to_selected_address_destination,
    );
  }

  String get _summaryAmountThresholdText {
    switch (_viewModel.currentAmountRange) {
      case UtxoAmountRange.below001:
        return '${'0.01'.toBtcDisplayString()} BTC';
      case UtxoAmountRange.below0001:
        return '${'0.001'.toBtcDisplayString()} BTC';
      case UtxoAmountRange.below00001:
        return '${'0.0001'.toBtcDisplayString()} BTC';
      case UtxoAmountRange.custom:
        final customAmount = _viewModel.customAmountRangeText ?? '';
        final formattedAmount = customAmount.isEmpty ? customAmount : '${customAmount.toBtcDisplayString()} BTC';
        return formattedAmount;
    }
  }

  String _summaryCardAmountRangeText(UtxoMergeMethod method) {
    switch (method) {
      case UtxoMergeMethod.smallAmounts:
        return _viewModel.isCustomAmountLessThan
            ? t.merge_utxos_screen.summary_card_headline_under(amount: _summaryAmountThresholdText)
            : t.merge_utxos_screen.summary_card_headline_or_less(amount: _summaryAmountThresholdText);
      case UtxoMergeMethod.sameTag:
        return t.merge_utxos_screen.selected_tag_title(name: _viewModel.effectiveSelectedTagName ?? '');
      case UtxoMergeMethod.sameAddress:
        return t.merge_utxos_screen.reused_address;
    }
  }

  Widget _buildReceiveAddressSummarySkeleton() {
    return Shimmer.fromColors(
      key: const ValueKey('receive-address-summary-skeleton'),
      baseColor: context.coconutColors.surfaceSkeletonBase,
      highlightColor: context.coconutColors.surfaceSkeletonHighlight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          Container(
            width: 132,
            height: 16,
            decoration: BoxDecoration(
              color: context.coconutColors.surfaceSkeletonHighlight,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(height: 6),
          Container(
            width: 120,
            height: 16,
            decoration: BoxDecoration(
              color: context.coconutColors.surfaceSkeletonHighlight,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(height: 6),
          Container(
            width: 168,
            height: 16,
            decoration: BoxDecoration(
              color: context.coconutColors.surfaceSkeletonHighlight,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReceiveAddressSummaryFallback({required String message}) {
    return Text(
      message,
      key: ValueKey('receive-address-summary-fallback-$message'),
      style: CoconutTypography.body2_14.setColor(context.coconutColors.mutedText),
    );
  }

  String _getUtxosPreviewBottomSheetTitle(UtxoMergeMethod method) {
    switch (method) {
      case UtxoMergeMethod.smallAmounts:
        return _currentAmountRangeText;
      case UtxoMergeMethod.sameAddress:
        return t.merge_utxos_screen.reused_address;
      case UtxoMergeMethod.sameTag:
        return t.merge_utxos_screen.selected_tag_title(name: _viewModel.effectiveSelectedTagName ?? '');
    }
  }

  Future<void> _showSelectedUtxosPreviewBottomSheet() async {
    // 합치기 대상 후보 UTXO들
    final candidateUtxos = _viewModel.candidateUtxosForCurrentMethod;

    // BTC 단위로 고정
    const currentUnit = BitcoinUnit.btc;

    final reusedAddresses = _viewModel.reusedAddressesInWallet;
    final isEditingNotifier = ValueNotifier(false);
    final initialSelectedUtxoIds = _viewModel.selectedUtxosForCurrentMethod.map((utxo) => utxo.utxoId).toSet();
    final draftSelectedUtxoIdsNotifier = ValueNotifier<Set<String>>(initialSelectedUtxoIds);
    final method = _viewModel.currentMethod;

    try {
      await CommonBottomSheets.showDraggableBottomSheet<void>(
        minChildSize: 0.6,
        maxChildSize: 0.9,
        initialChildSize: 0.6,
        title: _getUtxosPreviewBottomSheetTitle(method),
        context: context,
        screenName: AnalyticsScreenNames.mergeUtxosPreviewUtxosSheet,
        adjustForKeyboardInset: false,
        childBuilder:
            (scrollController) => _SelectedUtxosPreviewBottomSheetBody(
              scrollController: scrollController,
              utxos: candidateUtxos,
              currentUnit: currentUnit,
              reusedAddresses: reusedAddresses,
              mergeMethod: method,
              amountRangeText: _currentAmountRangeText,
              selectedTagInlineWidgets:
                  method == UtxoMergeMethod.sameTag ? _buildSelectedTagInlineWidgets(context) : const [],
              isEditingListenable: isEditingNotifier,
              initialSelectedUtxoIds: initialSelectedUtxoIds,
              onSelectionChanged: (selectedUtxoIds) {
                draftSelectedUtxoIdsNotifier.value = Set<String>.from(selectedUtxoIds);
              },
              addressType: _viewModel.addressType,
            ),
        actionList: [
          ValueListenableBuilder<bool>(
            valueListenable: isEditingNotifier,
            builder:
                (context, isEditing, _) => Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: MediaQuery(
                    data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.0)),
                    child: CoconutUnderlinedButton(
                      text: isEditing ? t.done : t.edit,
                      onTap: () {
                        if (isEditing) {
                          final committedSelectedUtxoIds = Set<String>.from(draftSelectedUtxoIdsNotifier.value);
                          setState(() {
                            _viewModel.commitEditedSelectedUtxoIds(committedSelectedUtxoIds);
                          });
                          unawaited(_viewModel.prepareMergeTransaction());
                        }
                        isEditingNotifier.value = !isEditing;
                        vibrateExtraLight();
                      },
                    ),
                  ),
                ),
          ),
        ],
        backgroundColor: context.coconutColors.surfaceBottomSheet,
      );
    } finally {
      isEditingNotifier.dispose();
      draftSelectedUtxoIdsNotifier.dispose();
    }
  }

  String? _getCurrentMethodText(UtxoMergeMethod? method) {
    switch (method) {
      case UtxoMergeMethod.smallAmounts:
        return t.merge_utxos_screen.merge_method_bottomsheet.merge_small_amounts;
      case UtxoMergeMethod.sameTag:
        return t.merge_utxos_screen.merge_method_bottomsheet.merge_same_tag;
      case UtxoMergeMethod.sameAddress:
        return t.merge_utxos_screen.merge_method_bottomsheet.merge_same_address;
      default:
        return null;
    }
  }

  String get _currentAmountRangeText => _amountRangeText(_viewModel.currentAmountRange);
  String _amountRangeText(UtxoAmountRange range) {
    switch (range) {
      case UtxoAmountRange.below001:
        return _localizedAmountRangeText(t.merge_utxos_screen.amount_range_bottomsheet.below_001, '0.01');
      case UtxoAmountRange.below0001:
        return _localizedAmountRangeText(t.merge_utxos_screen.amount_range_bottomsheet.below_0001, '0.001');
      case UtxoAmountRange.below00001:
        return _localizedAmountRangeText(t.merge_utxos_screen.amount_range_bottomsheet.below_00001, '0.0001');
      case UtxoAmountRange.custom:
        if (_viewModel.customAmountRangeText != null && _viewModel.customAmountRangeText!.isNotEmpty) {
          // BTC 뒤 공백에 '이하' 앞 공백이 겹쳐 두 칸으로 나온다(다른 언어는 지금 모양 그대로 둔다). 태국어는 한 칸만 둔다
          final gap = LocaleSettings.currentLocale == AppLocale.th ? '' : ' ';
          return '${_viewModel.isCustomAmountLessThan ? '${t.merge_utxos_screen.amount_range_bottomsheet.less_than} ' : ''}${_viewModel.customAmountRangeText!.toBtcDisplayString()}${t.btc}$gap${_viewModel.isCustomAmountLessThan ? '' : ' ${t.merge_utxos_screen.amount_range_bottomsheet.or_less}'}';
        }
        return t.merge_utxos_screen.amount_range_bottomsheet.custom;
    }
  }

  String _localizedAmountRangeText(String text, String amount) {
    return text.replaceFirst(amount, amount.toBtcDisplayString());
  }

  String? _amountRangeDescription(UtxoAmountRange range) {
    switch (range) {
      case UtxoAmountRange.below001:
        return t.merge_utxos_screen.amount_range_bottomsheet.below_001_description;
      case UtxoAmountRange.below0001:
        return t.merge_utxos_screen.amount_range_bottomsheet.below_0001_description;
      case UtxoAmountRange.below00001:
        return t.merge_utxos_screen.amount_range_bottomsheet.below_00001_description;
      case UtxoAmountRange.custom:
        return null;
    }
  }

  Widget _buildVisibleOptionPickers(BuildContext context) {
    const gapBetweenWidgets = 40.0;
    final pickerWidgets =
        _visibleOptionPickerSteps.indexed.map(((int, UtxoMergeStep) entry) {
          final index = entry.$1;
          final step = entry.$2;
          final picker = _buildStepOptionPicker(context, step, _viewModel.currentMethod);
          final isNewest = step == _displayedOptionPickerStep && index == 0;

          if (isNewest) {
            return Padding(
              padding: const EdgeInsets.only(bottom: gapBetweenWidgets),
              child: picker.slideUpAnimation(
                key: ValueKey('merge-picker-in-${step.name}-$_optionPickerAnimationNonce'),
                duration: _optionPickerAnimationDuration,
                delay: _newestPickerRevealDelay,
                offset: const Offset(0, 24),
                onCompleted: () {
                  _scheduleBottomSheetOpen(step);
                },
              ),
            );
          }

          return Padding(padding: EdgeInsets.only(bottom: index == 0 ? 0 : gapBetweenWidgets), child: picker);
        }).toList();

    if (_viewModel.currentStep == UtxoMergeStep.selectReceiveAddress) {
      pickerWidgets.add(
        Padding(padding: const EdgeInsets.only(bottom: gapBetweenWidgets), child: _buildEstimatedFeeOptionPicker()),
      );
    }

    return AnimatedSize(
      duration: _optionPickerAnimationDuration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: Column(children: pickerWidgets),
    );
  }

  Widget _buildStepOptionPicker(BuildContext context, UtxoMergeStep step, UtxoMergeMethod? mergeMethod) {
    return switch (step) {
      UtxoMergeStep.selectMergeMethod => CoconutOptionPicker(
        text: _getCurrentMethodText(mergeMethod),
        isExpanded: _isMergeMethodBottomSheetOpen,
        label: _viewModel.currentStep == UtxoMergeStep.selectMergeMethod ? null : t.merge_utxos_screen.merge_method,
        dividerColor: _pickerDividerColor,
        onTap: _showMergeOptionBottomSheet,
      ),
      UtxoMergeStep.selectAmountRange => CoconutOptionPicker(
        text: _currentAmountRangeText,
        isExpanded: _isAmountRangeBottomSheetOpen,
        label: _viewModel.currentStep == UtxoMergeStep.selectAmountRange ? null : t.merge_utxos_screen.amount_range,
        dividerColor: _pickerDividerColor,
        onTap: _showAmountRangeBottomSheet,
        coconutOptionStateEnum:
            _viewModel.hasDustUtxosInInputs && !_viewModel.excludeDustUtxos
                ? CoconutOptionStateEnum.warning
                : CoconutOptionStateEnum.normal,
        guideText: _viewModel.hasDustUtxosInInputs ? t.merge_utxos_screen.dust_warning : null,
        subWidget: _viewModel.hasDustUtxosInInputs ? _buildDustWarningToggleCompact() : null,
      ),
      UtxoMergeStep.selectTag => CoconutOptionPicker(
        text: _viewModel.effectiveSelectedTagName == null ? t.merge_utxos_screen.select_tag : '',
        isExpanded: _isTagBottomSheetOpen,
        label: _viewModel.currentStep == UtxoMergeStep.selectTag ? null : t.merge_utxos_screen.selected_tag,
        dividerColor: _pickerDividerColor,
        onTap: _showTagSelectBottomSheet,
        inlineWidgets: _buildSelectedTagInlineWidgets(context),
        inlineSpacing: 0,
      ),
      UtxoMergeStep.selectReceiveAddress => CoconutOptionPicker(
        isExpanded: _isReceiveAddressBottomSheetOpen,
        inlineWidgets: [_buildReceiveAddressOptionText()],
        label: t.merge_utxos_screen.receive_address,
        dividerColor: _pickerDividerColor,
        onTap: _showReceiveAddressBottomSheet,
        enableTextWrap: true,
        coconutOptionStateEnum:
            _viewModel.isDirectInputReceiveAddressWarning
                ? CoconutOptionStateEnum.error
                : CoconutOptionStateEnum.normal,
        guideText:
            _viewModel.isDirectInputReceiveAddressWarning
                ? t.merge_utxos_screen.receive_address_bottomsheet.not_your_owned_wallet
                : null,
      ),
      _ => const SizedBox.shrink(),
    };
  }

  Widget _buildReceiveAddressOptionText() {
    final address = _viewModel.selectedReceiveAddress ?? '';
    final baseStyle = CoconutTypography.body1_16_Number.setColor(context.coconutColors.primaryText);
    final boldStyle = CoconutTypography.body1_16_NumberBold.setColor(context.coconutColors.primaryText);

    return _buildHighlightedSegwitAddressText(address: address, baseStyle: baseStyle, highlightedStyle: boldStyle);
  }

  Widget _buildEstimatedFeeOptionPicker() {
    return Selector<
      UtxoMergeViewModel,
      ({bool isFeeRateInputEmpty, String estimatedFeeText, bool isFeeTooHigh, double? feeRate})
    >(
      selector: (_, vm) {
        final exception = vm.preparedMergeTransactionBuildResult?.exception;
        return (
          isFeeRateInputEmpty: vm.feeRateInput.isEmpty,
          estimatedFeeText: vm.estimatedFeeText,
          isFeeTooHigh: exception is InsufficientBalanceException || exception is SendAmountTooLowException,
          feeRate: vm.feeRate,
        );
      },
      builder: (context, selector, _) {
        final shouldShowFeeRatePlaceholder = selector.isFeeRateInputEmpty;
        final isFeeTooHigh = selector.isFeeTooHigh;
        return CoconutOptionPicker(
          isExpanded: _isFeeBottomSheetOpen,
          text:
              shouldShowFeeRatePlaceholder
                  ? t.merge_utxos_screen.fee_rate_input_placeholder
                  : selector.estimatedFeeText,
          label: t.estimated_fee,
          textColor: shouldShowFeeRatePlaceholder ? context.coconutColors.mutedText : context.coconutColors.primaryText,
          dividerColor: _pickerDividerColor,
          onTap: _showEstimatedFeeBottomSheet,
          coconutOptionStateEnum:
              isFeeTooHigh || selector.feeRate == 0 ? CoconutOptionStateEnum.error : CoconutOptionStateEnum.normal,
          guideText: isFeeTooHigh ? t.merge_utxos_screen.exception.fee_too_high : null,
        );
      },
    );
  }

  void _showEstimatedFeeBottomSheet() {
    vibrateExtraLight();
    setState(() {
      _isFeeBottomSheetOpen = true;
    });
    EstimatedFeeBottomSheet.show(
      context: context,
      listenable: _viewModel,
      estimatedFeeTextGetter: () => _viewModel.estimatedFeeText,
      feeRateController: _viewModel.feeRateController,
      feeRateFocusNode: _viewModel.feeRateFocusNode,
      onFeeRateChanged: (text) {
        final isTooLow = _viewModel.onFeeRateChanged(text);
        final currentText = _viewModel.feeRateInput;
        if (currentText.isNotEmpty && !currentText.endsWith(NumberFormatConfig.instance.decimalSeparator)) {
          _viewModel.scheduleMergeTransactionPreparation();
        }
        return isTooLow;
      },
      onEditingComplete: () {
        _viewModel.removeTrailingDotInFeeRate();
        FocusScope.of(context).unfocus();
        Navigator.pop(context);
      },
      recommendedFeeFetchStatusGetter: () => _viewModel.recommendedFeeFetchStatus,
      feeInfosGetter: () => _viewModel.feeInfos,
      refreshRecommendedFees: _viewModel.refreshRecommendedFees,
      onFeeRateSelected: (sats) {
        _viewModel.setFeeRateFromRecommendation(sats);
        _viewModel.runMergeTransactionPreparationNow();
        FocusScope.of(context).unfocus();
        Navigator.pop(context);
      },
      onClosed: () {
        setState(() {
          _isFeeBottomSheetOpen = false;
        });
      },
    );
  }
}
