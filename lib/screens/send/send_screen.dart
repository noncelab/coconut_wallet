import 'package:coconut_wallet/ccos/features/ark/ark_feature.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_server_config.dart';
import 'package:coconut_wallet/ccos/open_store/coconut_open_store_navigation.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_handoff_popup.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'dart:math' as math;
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'dart:async';
import 'dart:ui' as ui;
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/analytics/amount_input_analytics.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/constants/address.dart';
import 'package:coconut_wallet/constants/lottie_path.dart';

import 'package:coconut_design_system/coconut_design_system.dart'
    hide
        CoconutAppBar,
        CoconutTextField,
        CoconutPulldownMenu,
        CoconutPulldownMenuItem,
        CoconutPulldownMenuGroup,
        CoconutToolTip,
        CoconutTooltipType,
        CoconutTooltipState,
        CoconutToast,
        CoconutToastLevel,
        CoconutPopup,
        CoconutUnderlinedButton;
import 'package:coconut_wallet/services/payjoin/payjoin_sender.dart' show isPayjoinUri;
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/ui/coconut/coconut_pulldown_menu.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_wallet/widgets/features/send/vault_receiving_address_field.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/constants/app_language.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/extensions/int_extensions.dart';
import 'package:coconut_wallet/extensions/string_extensions.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/transaction_draft.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/model/wallet/wallet_address.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/view_model/send/send_view_model.dart';
import 'package:coconut_wallet/providers/view_model/send/send_confirm_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart' show TransactionDraftRepository;
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/screens/send/select_wallet_bottom_sheet.dart';
import 'package:coconut_wallet/screens/send/broadcasting_screen.dart';
import 'package:coconut_wallet/screens/send/hot_wallet_passphrase_input_sheet.dart';
import 'package:coconut_wallet/screens/common/flutter_hot_wallet_authenticator.dart';
import 'package:coconut_wallet/screens/send/utxo_selection_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/address_list_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/utils/address_util.dart';
import 'package:coconut_wallet/utils/address_scan_util.dart';
import 'package:coconut_wallet/utils/balance_format_util.dart';
import 'package:coconut_wallet/utils/dashed_border_painter.dart';
import 'package:coconut_wallet/utils/fee_rate_mixin.dart';
import 'package:coconut_wallet/utils/fiat_input_quote.dart';
import 'package:coconut_wallet/utils/integer_amount_edit_guard.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/utils/numeric_input_formatters.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/utils/wallet_util.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_swap_line.dart';
import 'package:coconut_wallet/widgets/common/buttons/coconut_icon_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/features/transaction/card/transaction_draft_card.dart';
import 'package:coconut_wallet/widgets/features/send/send_amount_header.dart';
import 'package:coconut_wallet/widgets/features/home/all_features_hint.dart';
import 'package:coconut_wallet/widgets/common/dialogs/hot_wallet_secret_unavailable_dialog.dart';
import 'package:coconut_wallet/widgets/common/dialogs/dialog.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:coconut_wallet/widgets/common/effects/ripple_effect.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:lottie/lottie.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';
import 'package:tuple/tuple.dart';

part 'send_screen_draft.dart';

enum _SendHotWalletSigningStage { idle, authentication, signing, completed, finalReview }

class SendScreen extends StatefulWidget {
  final int? walletId;
  final bool isMoveToVault;
  final int? receivingVaultWalletId;
  final SendEntryPoint sendEntryPoint;
  final int? transactionDraftId;
  final int? initialSatsFromP2P;
  final List<UtxoState>? selectedUtxoList;
  final String? initialBitcoinUri;

  const SendScreen({
    super.key,
    this.walletId,
    this.isMoveToVault = false,
    this.receivingVaultWalletId,
    required this.sendEntryPoint,
    this.transactionDraftId,
    this.initialSatsFromP2P,
    this.selectedUtxoList,
    this.initialBitcoinUri,
  });

  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  /// 수신자 카드의 `모두 보내기` 버튼 중앙과 맞춘 안내 말풍선의 y 좌표.
  double get _addRecipientHintCenterY => _fiatInput ? 95 + _recipientLineHeight - _conversionLift : 95;

  /// The conversion line sits this much into the amount row's bottom space.
  static const double _conversionLift = 8;
  double get _recipientLineHeight => !_fiatInput || _viewModel.recipientList.isEmpty ? 0 : FiatSwapLine.height;

  /// Read once as the screen opens. Off keeps the earlier bitcoin-only amount input: no unit button, no conversion.
  late final bool _fiatInput;

  final GlobalKey _viewMoreButtonKey = GlobalKey();
  final GlobalKey _addressInputFieldKey = GlobalKey();
  double _addressInputFieldBottomDy = 0; // 주소 입력창의 하단 Position.dy

  final LayerLink _vaultInfoLink = LayerLink();
  Timer? _vaultInfoTimer;
  bool _isVaultInfoVisible = false;

  void _hideVaultInfo() {
    _vaultInfoTimer?.cancel();
    if (_isVaultInfoVisible && mounted) setState(() => _isVaultInfoVisible = false);
  }

  void _toggleVaultInfo() {
    if (_isVaultInfoVisible) {
      _hideVaultInfo();
      return;
    }
    setState(() => _isVaultInfoVisible = true);
    _vaultInfoTimer?.cancel();
    _vaultInfoTimer = Timer(const Duration(seconds: 5), _hideVaultInfo);
  }

  bool _isDropdownMenuVisible = false;
  bool _hasRetriedRecommendedFees = false;
  bool _isHotWalletSigning = false;
  SendConfirmViewModel? _hotWalletSigningViewModel;
  _SendHotWalletSigningStage _hotWalletSigningStage = _SendHotWalletSigningStage.idle;
  bool _showHotWalletSigningStatus = false;
  late final AnimationController _hotWalletSignatureController;
  final Completer<void> _hotWalletSignatureCompositionLoaded = Completer<void>();

  // 스크롤 범위 연산에 사용하는 값들
  final double kCoconutAppbarHeight = 60;
  // 삭제 버튼이 없는 금고 보내기에서는 하단 예약 공간을 20px 줄입니다.
  double get kPageViewHeight => (widget.isMoveToVault && !_viewModel.isBatchMode ? 206 : 226) + _recipientLineHeight;
  double get kAddressBoardPosition => 186 + _recipientLineHeight;
  final double kTooltipHeight = 43;
  final double kTooltipPadding = 5;
  final double kAmountHeight = 34;
  final double kFeeBoardBottomPadding = 12;
  double get addressBoardHeight => walletAddressListHeight + 100;
  double get walletAddressListHeight => _viewModel.orderedRegisteredWallets.length >= 2 ? 100 : 48;
  double get keyboardHeight => MediaQuery.of(context).viewInsets.bottom;
  double get feeBoardHeight => _viewModel.isMaxMode ? 100 : 154;

  late final SendViewModel _viewModel;
  late int _lastExcludedUtxoNonce;
  bool _isInitialUtxoSelectionPending = false;
  Timer? _ownAddressCheckTimer;
  final _recipientPageController = PageController();
  int _focusedPageIndex = 0;

  final ScrollController _screenScrollController = ScrollController();
  final ScrollController _addressListScrollController = ScrollController();

  final List<TextEditingController> _addressControllerList = [];
  List<WalletAddress> _vaultReceivingAddresses = [];
  String _receivingVaultName = '';
  final List<FocusNode> _addressFocusNodeList = [];
  // Each recipient's unit button, which moves between the amount's sides with ₿ as the same button.
  final _unitButtonKeys = <int, GlobalKey>{};
  final List<VoidCallback> _addressTextListenerList = [];
  // 주소 입력란이 focus된 시점의 텍스트 기록, focus out 시점 텍스트와 비교하기 위함
  final List<String> _addressFocusInTextList = [];

  final TextEditingController _feeRateController = TextEditingController();
  final FocusNode _feeRateFocusNode = FocusNode();
  ui.FlutterView? _flutterView;

  final TextEditingController _amountController = TextEditingController();
  final FocusNode _amountFocusNode = FocusNode();

  // 배치 트랜잭션 드래그 가이드
  late bool hasSeenAddRecipientCard;
  bool _isLeftDragGuideViewVisible = false;

  bool get _hasKeyboard => _amountFocusNode.hasFocus || _feeRateFocusNode.hasFocus || _isAddressFocused;

  bool get _isAddressFocused => _addressFocusNodeList.any((e) => e.hasFocus);

  String get incomingBalanceTooltipText => t.tooltip.amount_to_be_sent(
    bitcoin: _viewModel.currentUnit.displayBitcoinAmount(_viewModel.incomingBalance),
    unit: _viewModel.currentUnit.symbol,
  );

  double _previousKeyboardHeight = 0;

  @override
  void initState() {
    super.initState();
    _fiatInput = context.read<PreferenceProvider>().fiatAmountInput;
    _hotWalletSignatureController = AnimationController(vsync: this);
    _addAddressField();
    _viewModel = SendViewModel(
      context.read<WalletProvider>(),
      context.read<SendInfoProvider>(),
      context.read<PreferenceProvider>(),
      context.read<TransactionDraftRepository>(),
      context.read<UtxoRepository>(),
      context.read<NodeProvider>(),
      context.read<ConnectivityProvider>().isInternetOn,
      _onAmountTextUpdate,
      _onFeeRateTextUpdate,
      _onRecipientPageDeleted,
      widget.walletId,
      widget.sendEntryPoint,
      widget.transactionDraftId,
      widget.selectedUtxoList,
      FiatInputQuoteNotifier(
        fiat: context.read<PreferenceProvider>().selectedFiat,
        prices: context.read<PriceProvider>(),
        connectivity: context.read<ConnectivityProvider>(),
      ),
      arkWalletStatus: () {
        final ark = context.read<ArkWalletProvider>();
        return (
          isUsable: !ArkServerConfig.isMainnetOnlyPreview,
          isAdded: context.read<PreferenceProvider>().getCcosFeatureAvailability(ArkFeature.id).isActivated,
          hasWallet: ark.hasWallet,
          spendableSats: ark.balance.lightningSpendable,
        );
      },
    );
    _lastExcludedUtxoNonce = _viewModel.excludedUtxoNonce;
    _viewModel.addListener(_onUtxoExcludedBySync);
    _viewModel.addListener(_retryInitialUtxoSelection);
    if (widget.isMoveToVault && widget.receivingVaultWalletId != null) {
      final walletProvider = context.read<WalletProvider>();
      final vault = walletProvider.getWalletById(widget.receivingVaultWalletId!);
      _receivingVaultName = vault.name;
      final firstAddress = walletProvider.getReceiveAddress(vault.id);
      _vaultReceivingAddresses = [firstAddress];
      _addressControllerList.first.text = firstAddress.address;
      _loadVaultReceivingAddresses(walletProvider, vault, firstAddress.index);
    }
    if (widget.initialSatsFromP2P != null) {
      // initialSatsFromP2P가 있는 경우, 계산기에서 '보내기'를 실행한 경우이므로, UTXO 자동 선택 모드로 기본 설정합니다.
      _viewModel.setIsUtxoSelectionAuto(true);
      final sats = widget.initialSatsFromP2P!;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _viewModel.setAmountText(sats, 0);
      });
    }

    if (widget.selectedUtxoList != null && widget.selectedUtxoList!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _viewModel.setSelectedUtxoList(widget.selectedUtxoList!);
      });
    }

    if (!widget.isMoveToVault && widget.initialBitcoinUri != null && widget.initialBitcoinUri!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _applyIncomingBitcoinUri(widget.initialBitcoinUri!, 0);
        _viewModel.updateFeeBoardVisibility();
      });
    }

    _amountFocusNode.addListener(
      () => setState(() {
        if (!_amountFocusNode.hasFocus) {
          _viewModel.finishAmountEditing();
          _viewModel.validateAllFieldsOnFocusLost();
        }
        if (_isDropdownMenuVisible) {
          _setDropdownMenuVisiblility(false);
        }
      }),
    );
    _feeRateFocusNode.addListener(() => setState(() {}));
    _recipientPageController.addListener(_recipientPageListener);

    // 수신자 카드를 보기 전까지 Bounce 애니메이션을 처리한다.
    hasSeenAddRecipientCard = context.read<PreferenceProvider>().hasSeenAddRecipientCard;
    if (!hasSeenAddRecipientCard) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await Future.delayed(const Duration(milliseconds: 300));
        // _startBounce();
        if (!mounted) return;
        setState(() {
          _isLeftDragGuideViewVisible = true;
        });
      });
    }

    // MFP 없는 지갑이 선택된 경우 다이얼로그 출력
    if (isWalletWithoutMfp(_viewModel.selectedWalletItem)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        showNoMfpDialog(context, () {
          final navigator = Navigator.of(context);
          navigator.pop(); // 다이얼로그 닫기
          final walletId = widget.walletId!;
          final isFromWalletScreen = widget.sendEntryPoint == SendEntryPoint.walletDetail;

          if (isFromWalletScreen) {
            navigator.pop(); // SendScreen 닫기
            navigator.pushNamed(
              AppRouteNames.walletInfo,
              arguments: WalletInfoRouteArgs(
                id: walletId,
                walletType: _viewModel.selectedWalletItem?.walletType ?? WalletType.singleSignature,
                showMfpInput: true,
              ),
            );
          } else {
            navigator.pop(); // SendScreen 닫기
            navigator.pushNamed(AppRouteNames.walletDetail, arguments: WalletDetailRouteArgs(id: walletId));
            navigator.pushNamed(
              AppRouteNames.walletInfo,
              arguments: WalletInfoRouteArgs(
                id: walletId,
                walletType: _viewModel.selectedWalletItem?.walletType ?? WalletType.singleSignature,
                showMfpInput: true,
              ),
            );
          }
        });
      });
    } else if (_viewModel.incomingBalance > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        String amountText = _viewModel.currentUnit.displayBitcoinAmount(_viewModel.incomingBalance, withUnit: false);
        CoconutToast.showToast(
          isVisibleIcon: true,
          context: context,
          seconds: 5,
          text: t.tooltip.amount_to_be_sent(bitcoin: amountText, unit: _viewModel.currentUnit.symbol),
        );
      });
    }

    if (!_viewModel.isSelectedWalletNull && !isWalletWithoutMfp(_viewModel.selectedWalletItem)) {
      // b17c6f22: 진입 시 UTXO 선택 시트는 수동 선택 모드이고 고른 UTXO가 없을 때만 띄움(미리 고른 진입·초안 복원 포함)
      Future.delayed(const Duration(milliseconds: 500), _openInitialUtxoSelection);
    }

    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      _previousKeyboardHeight = _currentKeyboardHeightFromView();
      final addressInputFieldRect = _addressInputFieldKey.currentContext?.findRenderObject();
      if (addressInputFieldRect is! RenderBox) return;

      setState(() {
        _addressInputFieldBottomDy =
            addressInputFieldRect.localToGlobal(Offset.zero).dy +
            addressInputFieldRect.size.height -
            _topPaddingFromView() -
            kToolbarHeight;
      });

      if (widget.transactionDraftId != null) {
        _onDraftSelected(widget.transactionDraftId!);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _flutterView = View.maybeOf(context);
    if (ModalRoute.of(context)?.isCurrent ?? true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _onUtxoExcludedBySync();
        _retryInitialUtxoSelection();
      });
    }
  }

  @override
  void dispose() {
    _viewModel.removeListener(_onUtxoExcludedBySync);
    _viewModel.removeListener(_retryInitialUtxoSelection);
    WidgetsBinding.instance.removeObserver(this);
    _vaultInfoTimer?.cancel();
    _ownAddressCheckTimer?.cancel();
    _hotWalletSignatureController.dispose();

    _recipientPageController.dispose();
    _feeRateController.dispose();
    _feeRateFocusNode.dispose();
    _amountController.dispose();
    _amountFocusNode.dispose();

    for (var focusNode in _addressFocusNodeList) {
      focusNode.dispose();
    }
    for (var controller in _addressControllerList) {
      controller.dispose();
    }

    _addressFocusNodeList.clear();
    _addressControllerList.clear();
    _addressTextListenerList.clear();
    _addressFocusInTextList.clear();

    super.dispose();
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final currentKeyboardHeight = _currentKeyboardHeightFromView();

      if (_previousKeyboardHeight > 0 && currentKeyboardHeight == 0) {
        _clearFocusOnKeyboardDismiss();
      }

      _previousKeyboardHeight = currentKeyboardHeight;
    });
  }

  double _currentKeyboardHeightFromView() {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final view = _flutterView ?? (views.isNotEmpty ? views.first : null);
    if (view == null) return 0;

    return view.viewInsets.bottom / view.devicePixelRatio;
  }

  double _topPaddingFromView() {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final view = _flutterView ?? (views.isNotEmpty ? views.first : null);
    if (view == null) return 0;

    return view.padding.top / view.devicePixelRatio;
  }

  void _clearFocusOnKeyboardDismiss() {
    _amountFocusNode.unfocus();
    _feeRateFocusNode.unfocus();

    for (var focusNode in _addressFocusNodeList) {
      focusNode.unfocus();
    }

    FocusManager.instance.primaryFocus?.unfocus();

    if (mounted) {
      setState(() {});
    }
  }

  void _setDropdownMenuVisiblility(bool isVisible) {
    if (isVisible) {
      _feeRateController.text = _removeTrailingDecimalSeparator(_feeRateController.text);
      FocusManager.instance.primaryFocus?.unfocus();

      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _isDropdownMenuVisible = true;
          });
        }
      });
    } else {
      if (_isDropdownMenuVisible != isVisible) {
        setState(() {
          _isDropdownMenuVisible = false;
        });
      }
    }
  }

  bool _validateEnteredAddresses() {
    // 임시저장 가능한지 확인하기 위한 함수
    for (var address in _addressControllerList) {
      if (address.text.isEmpty || !_viewModel.validateAddress(address.text, _addressControllerList.indexOf(address))) {
        return false;
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    // usableHeight: height - safeArea - toolbar
    final usableHeight =
        MediaQuery.of(context).size.height -
        MediaQuery.of(context).padding.top -
        MediaQuery.of(context).padding.bottom -
        kCoconutAppbarHeight;
    final appBar = _buildAppBar(context);

    return PopScope(
      canPop: !_isHotWalletSigning,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _viewModel.clearSendInfo();
        }
      },
      child: ChangeNotifierProxyProvider2<ConnectivityProvider, WalletProvider, SendViewModel>(
        create: (_) => _viewModel,
        update: (_, connectivityProvider, walletProvider, previous) {
          if (connectivityProvider.isInternetOn != previous?.isNetworkOn) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              previous?.setIsNetworkOn(connectivityProvider.isInternetOn);
            });
          }
          return previous ?? _viewModel;
        },
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          backgroundColor: context.coconutColors.background,
          appBar: PreferredSize(
            preferredSize: appBar.preferredSize,
            child: AnimatedOpacity(
              opacity: _hotWalletSigningStage == _SendHotWalletSigningStage.idle ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              child: IgnorePointer(ignoring: _hotWalletSigningStage != _SendHotWalletSigningStage.idle, child: appBar),
            ),
          ),
          body: GestureDetector(
            onTap: _clearFocus,
            onTapDown: (_) => _hideVaultInfo(),
            behavior: HitTestBehavior.translucent,
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height,
              child: Stack(
                children: [
                  AnimatedOpacity(
                    opacity: _hotWalletSigningStage == _SendHotWalletSigningStage.idle ? 1 : 0,
                    duration: const Duration(milliseconds: 220),
                    child: SizedBox(
                      height: usableHeight,
                      child: Stack(
                        children: [
                          _buildInvisibleAmountField(),
                          Column(
                            children: [
                              Expanded(
                                child: LayoutBuilder(
                                  builder: (context, viewport) => _buildScrollableContent(viewport.maxHeight),
                                ),
                              ),
                              if (_amountFocusNode.hasFocus || _feeRateFocusNode.hasFocus) ...[
                                _buildKeyboardToolbar(context),
                                SizedBox(height: keyboardHeight),
                              ],
                            ],
                          ),
                          Selector<SendViewModel, Tuple5<bool, bool?, bool, bool, bool>>(
                            selector:
                                (_, vm) => Tuple5(
                                  vm.isSaved,
                                  vm.hasDrafts,
                                  vm.canSaveDraft,
                                  vm.isUtxoSelectionAuto,
                                  vm.canUseTransactionDrafts,
                                ),
                            builder: (context, data, child) {
                              if (!data.item5) return const SizedBox.shrink();
                              return _buildDropdownMenu(
                                isSaved: data.item1,
                                hasDrafts: data.item2,
                                canSaveDraft: data.item3,
                                isUtxoSelectionAuto: data.item4,
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (widget.isMoveToVault && _isVaultInfoVisible)
                    Positioned(
                      left: 16,
                      right: 16,
                      top: 0,
                      child: CompositedTransformFollower(
                        link: _vaultInfoLink,
                        showWhenUnlinked: false,
                        targetAnchor: Alignment.bottomRight,
                        followerAnchor: Alignment.topRight,
                        offset: Offset.zero,
                        child: Align(
                          alignment: Alignment.topRight,
                          child: SizedBox(
                            width: _vaultInfoWidth(context),
                            child: CoconutToolTip(
                              width: _vaultInfoWidth(context),
                              isBubbleClipperSideLeft: false,
                              bubbleArrowPosition: _vaultInfoWidth(context) - 15,
                              tooltipType: CoconutTooltipType.placement,
                              backgroundColor: context.coconutColors.popoverBackground,
                              isPlacementTooltipVisible: true,
                              onTapRemove: _hideVaultInfo,
                              richText: RichText(
                                text: TextSpan(
                                  text:
                                      LocaleSettings.currentLocale == AppLocale.ko
                                          ? TextUtils.preventLineBreakInsideWords(
                                            t.send_screen.vault_transfer_description,
                                          )
                                          : t.send_screen.vault_transfer_description,
                                  style: CoconutTypography.body3_12
                                      .setColor(context.coconutColors.popoverText)
                                      .copyWith(height: 1.3),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_hotWalletSigningStage == _SendHotWalletSigningStage.idle) _buildFinalButton(context),
                  if (_hotWalletSigningStage != _SendHotWalletSigningStage.idle) _buildHotWalletSigningOverlay(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDropdownMenu({
    required bool isSaved,
    required bool? hasDrafts,
    required bool canSaveDraft,
    required bool isUtxoSelectionAuto,
  }) {
    if (!_isDropdownMenuVisible || !_viewModel.canUseTransactionDrafts) return const SizedBox.shrink();

    return Positioned(
      top: 0,
      right: 20,
      child: CoconutPulldownMenu(
        shadowColor: context.coconutColors.pulldownMenuBackground.withValues(alpha: 0.1),
        dividerColor: context.coconutColors.pulldownMenuDividerColor,
        backgroundColor: context.coconutColors.pulldownMenuBackground,
        textColor: context.coconutColors.pulldownMenuTextColor,
        entries: [
          if (isSaved) ...[
            CoconutPulldownMenuItem(title: t.transaction_draft.update, isDisabled: !canSaveDraft), // 변경 사항 저장
          ] else ...[
            CoconutPulldownMenuItem(
              title: t.transaction_draft.save,
              isDisabled: hasDrafts == null || !canSaveDraft,
            ), // 임시 저장
          ],
          CoconutPulldownMenuItem(title: t.transaction_draft.load, isDisabled: hasDrafts != true),
        ],
        onSelected: ((index, selectedText) async {
          _setDropdownMenuVisiblility(false);
          if (selectedText == t.transaction_draft.save) {
            await _onSaveNewDraft();
          } else if (selectedText == t.transaction_draft.update) {
            await _onUpdateDraft();
          } else if (selectedText == t.transaction_draft.load) {
            await _onLoadDraft();
          }
        }),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(BuildContext context) {
    return CoconutAppBar.build(
      height: kCoconutAppbarHeight,
      customTitle: Selector<SendViewModel, Tuple6<WalletItemBase?, bool, int, int, BitcoinUnit, bool>>(
        selector:
            (_, viewModel) => Tuple6(
              viewModel.selectedWalletItem,
              viewModel.isUtxoSelectionAuto,
              viewModel.selectedUtxoAmountSum,
              viewModel.selectedUtxoListLength,
              viewModel.currentUnit,
              viewModel.isWalletSyncing,
            ),
        builder: (context, data, child) {
          final selectedWalletItem = data.item1;
          final isUtxoSelectionAuto = data.item2;
          final selectedUtxoListLength = data.item4;
          final currentUnit = data.item5;
          final isWalletSyncing = data.item6;

          // 지갑이 선택되지 않았거나 mfp가 없을 때
          if (selectedWalletItem == null || isWalletWithoutMfp(_viewModel.selectedWalletItem)) {
            return Container(
              color: Colors.transparent,
              width: 50,
              child: Text(
                textAlign: TextAlign.center,
                '-',
                style: CoconutTypography.body1_16.setColor(context.coconutColors.primaryText),
              ),
            );
          }

          String amountText = currentUnit.displayBitcoinAmount(_viewModel.balance, withUnit: true);
          if (!isUtxoSelectionAuto) {
            amountText += t.send_screen.n_utxos(count: selectedUtxoListLength);
          }

          return Column(
            children: [
              Text(
                isWalletWithoutMfp(_viewModel.selectedWalletItem) ? '-' : selectedWalletItem.name,
                style: CoconutTypography.body1_16.setColor(context.coconutColors.primaryText),
              ),
              CoconutLayout.spacing_50h,
              if (!isWalletWithoutMfp(_viewModel.selectedWalletItem) && isWalletSyncing)
                _SendOptionButton(
                  label: t.status_updating,
                  onPressed: () {},
                  isActive: false,
                  leading: SizedBox.square(
                    dimension: 10,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      strokeAlign: CircularProgressIndicator.strokeAlignInside,
                      color: context.coconutColors.surfaceButtonText,
                    ),
                  ),
                  textColor: context.coconutColors.surfaceButtonText,
                  padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 2.5),
                )
              else if (!isWalletWithoutMfp(_viewModel.selectedWalletItem))
                _SendOptionButton(
                  label: isUtxoSelectionAuto ? t.send_screen.utxo_auto_selection : amountText,
                  onPressed: _onUtxoSelectionModeButtonPressed,
                  backgroundColor:
                      isUtxoSelectionAuto || selectedUtxoListLength == 0
                          ? context.coconutColors.surfaceButton
                          : context.coconutColors.brandAccentBackground,
                  textColor:
                      isUtxoSelectionAuto
                          ? context.coconutColors.surfaceButtonText
                          : selectedUtxoListLength == 0
                          ? context.coconutColors.surfaceButtonText
                          : context.coconutColors.brandAccentForeground,
                  padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 2.5),
                ),
            ],
          );
        },
      ),
      onTitlePressed: () {
        if (!_viewModel.isSelectedWalletNull && !isWalletWithoutMfp(_viewModel.selectedWalletItem)) {
          _onUtxoSelectionModeButtonPressed();
        }
      },
      context: context,
      isBottom: true,
      actionButtonList: [
        ListenableBuilder(
          listenable: _viewModel,
          builder: (context, _) {
            if (!_viewModel.canUseTransactionDrafts) return const SizedBox.shrink();
            return CoconutAppBarActionButton(
              icon: SvgPicture.asset(
                CommonMenuIconPath.kebab,
                colorFilter: ColorFilter.mode(context.coconutColors.primaryText, BlendMode.srcIn),
              ),
              onPressed: () => _setDropdownMenuVisiblility(!_isDropdownMenuVisible),
            );
          },
        ),
      ],
      onBackPressed: () {
        Navigator.of(context).pop();
      },
    );
  }

  /// 다른 화면에 가려져 있으면 안내를 미뤘다가 다시 보일 때 띄움
  void _onUtxoExcludedBySync() {
    final nonce = _viewModel.excludedUtxoNonce;
    if (!mounted || nonce == _lastExcludedUtxoNonce) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    _lastExcludedUtxoNonce = nonce;
    _showExcludedUtxoToast(_viewModel.lastExcludedUtxoStatus!);
  }

  /// 지갑 업데이트가 끝나고 스택의 가장 위에 이 화면이 있을때만 UTXO 선택 시트를 띄움
  void _openInitialUtxoSelection() {
    if (!mounted || _viewModel.isUtxoSelectionAuto || _viewModel.selectedUtxoList.isNotEmpty) {
      _isInitialUtxoSelectionPending = false;
      return;
    }
    if (_viewModel.isWalletSyncing || ModalRoute.of(context)?.isCurrent == false) {
      _isInitialUtxoSelectionPending = true;
      return;
    }
    _isInitialUtxoSelectionPending = false;
    _onUtxoSelectionModeButtonPressed();
  }

  void _retryInitialUtxoSelection() {
    if (_isInitialUtxoSelectionPending) _openInitialUtxoSelection();
  }

  void _onUtxoSelectionModeButtonPressed() async {
    if (_viewModel.isWalletSyncing) return;
    _setDropdownMenuVisiblility(false);
    final result = await CommonBottomSheets.showDraggableBottomSheet<List<UtxoState>>(
      context: context,
      screenName: AnalyticsScreenNames.sendSelectUtxoSheet,
      minChildSize: 0.6,
      maxChildSize: 0.9,
      initialChildSize: 0.9,
      childBuilder:
          (scrollController) => UtxoSelectionScreen(
            selectedUtxoList: _viewModel.isUtxoSelectionAuto ? List<UtxoState>.empty() : _viewModel.selectedUtxoList,
            walletId: _viewModel.selectedWalletItem!.id,
            currentUnit: _viewModel.currentUnit,
            scrollController: scrollController,
            backgroundColor: context.coconutColors.surfaceBottomSheet,
            showSkipButton: false,
          ),
    );
    if (result != null) {
      _viewModel.setSelectedUtxoList(List<UtxoState>.from(result));
    }
  }

  Widget _buildInvisibleAmountField() {
    return Selector<SendViewModel, (BitcoinUnit, bool, bool)>(
      selector: (_, vm) => (vm.currentUnit, vm.isFiatMode, vm.isAmountDisabled),
      builder: (context, data, child) {
        final (unit, fiatMode, readOnly) = data;
        final digits = _viewModel.fiat.decimalDigits;
        return SizedBox(
          width: 0,
          height: 0,
          child: TextField(
            controller: _amountController,
            focusNode: _amountFocusNode,
            showCursor: false,
            enableInteractiveSelection: false,
            readOnly: readOnly,
            onChanged: _viewModel.editAmount,
            onEditingComplete: () => FocusScope.of(context).unfocus(),
            keyboardType: TextInputType.numberWithOptions(
              decimal: !unit.isBasedOnSatoshi || (_fiatInput && digits > 0),
            ),
            inputFormatters:
                fiatMode
                    ? [FiatAmountInputFormatter(decimalPlaces: digits), FiatSupplyCapFormatter(_viewModel.readQuote)]
                    : unit.isBasedOnSatoshi
                    ? [IntegerAmountEditGuard(inner: FilteringTextInputFormatter.digitsOnly)]
                    : [const BtcAmountInputFormatter()],
          ),
        );
      },
    );
  }

  Future<void> _enterHotWalletSigningStage(_SendHotWalletSigningStage stage) async {
    if (!mounted) return;
    final shouldFadeInStatus = _hotWalletSigningStage == _SendHotWalletSigningStage.idle;
    setState(() {
      _hotWalletSigningStage = stage;
      _showHotWalletSigningStatus = !shouldFadeInStatus;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || _hotWalletSigningStage != stage) return;
    if (shouldFadeInStatus) {
      setState(() => _showHotWalletSigningStatus = true);
      await WidgetsBinding.instance.endOfFrame;
    }
    await _hotWalletSignatureCompositionLoaded.future;
    if (!mounted || _hotWalletSigningStage != stage) return;
    if (stage == _SendHotWalletSigningStage.authentication) {
      _hotWalletSignatureController.value = 1;
    } else if (stage == _SendHotWalletSigningStage.signing) {
      _hotWalletSignatureController.repeat();
    }
  }

  void _restoreHotWalletSendContent() {
    if (!mounted) return;
    _hotWalletSignatureController.stop();
    setState(() {
      _isHotWalletSigning = false;
      _hotWalletSigningStage = _SendHotWalletSigningStage.idle;
      _showHotWalletSigningStatus = false;
      _hotWalletSigningViewModel = null;
    });
  }

  void _resumeHotWalletPassphraseInput() {
    if (!mounted) return;
    _hotWalletSignatureController.stop();
    setState(() {
      _hotWalletSigningStage = _SendHotWalletSigningStage.idle;
      _showHotWalletSigningStatus = false;
    });
  }

  Future<void> _startHotWalletSigning() async {
    if (_isHotWalletSigning) return;
    setState(() => _isHotWalletSigning = true);
    final signingViewModel = SendConfirmViewModel(context.read<SendInfoProvider>(), context.read<WalletProvider>());
    _hotWalletSigningViewModel = signingViewModel;
    Uint8List? passphrase;
    try {
      context.loaderOverlay.show();
      try {
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        await signingViewModel.setEstimatedFeeAndTotalUsedAmount();
      } finally {
        if (mounted) context.loaderOverlay.hide();
      }
      if (!mounted) return;
      final requiresAuthentication = context.read<AuthProvider>().isAuthEnabled;
      if (signingViewModel.shouldEnterPassphraseWhenSigning) {
        var showIncorrectError = false;
        while (mounted) {
          passphrase = await CommonBottomSheets.showBottomSheet<Uint8List>(
            context: context,
            screenName: AnalyticsScreenNames.sendHotWalletPassphraseSheet,
            title: t.send_confirm_screen.passphrase_input_title,
            showCloseButton: true,
            backgroundColor: context.coconutColors.surfaceBottomSheet,
            showDragHandle: true,
            titlePadding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            keyboardInsetAnimationDuration: Duration.zero,
            child: HotWalletPassphraseInputSheet(
              requiresAuthentication: requiresAuthentication,
              showIncorrectError: showIncorrectError,
              onAuthenticationStarted: () => _enterHotWalletSigningStage(_SendHotWalletSigningStage.authentication),
              onPassphraseInputResumed: _resumeHotWalletPassphraseInput,
            ),
          );
          if (!mounted || passphrase == null) return;

          await _enterHotWalletSigningStage(_SendHotWalletSigningStage.signing);
          if (!mounted) return;
          final isMatchingWallet = await AppGuard.runWithoutPrivacyScreen(
            () => signingViewModel.validateHotWalletPassphrase(passphrase!),
          );
          if (!mounted) return;
          if (isMatchingWallet) break;

          passphrase.fillRange(0, passphrase.length, 0);
          passphrase = null;
          showIncorrectError = true;
          _resumeHotWalletPassphraseInput();
        }
      } else {
        if (requiresAuthentication) {
          await _enterHotWalletSigningStage(_SendHotWalletSigningStage.authentication);
          if (!mounted) return;
          final authenticated = await AppGuard.runWithoutPrivacyScreen(
            () => FlutterHotWalletAuthenticator(context).authenticate(),
          );
          if (!mounted) return;
          if (!authenticated) {
            await showInfoDialog(
              context,
              context.read<PreferenceProvider>().language,
              t.send_confirm_screen.authentication_failed_title,
              t.send_confirm_screen.authentication_failed_description,
            );
            return;
          }
        }
        await _enterHotWalletSigningStage(_SendHotWalletSigningStage.signing);
        if (!mounted) return;
      }

      final signingAnimationStartedAt = DateTime.now();
      await AppGuard.runWithoutPrivacyScreen(() => signingViewModel.signHotWallet(passphrase: passphrase));
      if (!mounted) return;
      final signingAnimationElapsed = DateTime.now().difference(signingAnimationStartedAt);
      const minimumSigningAnimationDuration = Duration(milliseconds: 1500);
      if (signingAnimationElapsed < minimumSigningAnimationDuration) {
        await Future.delayed(minimumSigningAnimationDuration - signingAnimationElapsed);
      }
      if (!mounted) return;
      _hotWalletSignatureController.stop();
      await _hotWalletSignatureController.forward();
      if (!mounted) return;
      setState(() => _hotWalletSigningStage = _SendHotWalletSigningStage.completed);
      await Future.delayed(const Duration(milliseconds: 1300));
      if (!mounted) return;
      setState(() => _hotWalletSigningStage = _SendHotWalletSigningStage.finalReview);
      await Future.delayed(const Duration(milliseconds: 300));
      if (!mounted) return;
      await Navigator.of(context).push(
        PageRouteBuilder<void>(
          settings: const RouteSettings(name: AppRouteNames.broadcasting),
          transitionDuration: const Duration(milliseconds: 280),
          reverseTransitionDuration: const Duration(milliseconds: 200),
          pageBuilder:
              (_, animation, secondaryAnimation) => BroadcastingScreen(
                animateHotWalletEntry: true,
                initialAmount: UnitUtil.convertBitcoinToSatoshi(signingViewModel.totalSendAmount ?? 0),
                initialTotalAmount: signingViewModel.totalUsedAmount,
              ),
          transitionsBuilder:
              (_, animation, secondaryAnimation, child) =>
                  FadeTransition(opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic), child: child),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      if (await showHotWalletSecretUnavailableDialogIfNeeded(context, error, signingViewModel.walletId)) return;
      if (!mounted) return;
      await showInfoDialog(
        context,
        context.read<PreferenceProvider>().language,
        t.send_confirm_screen.signing_failed_title,
        t.send_confirm_screen.signing_failed_description,
      );
    } finally {
      passphrase?.fillRange(0, passphrase.length, 0);
      if (mounted) _restoreHotWalletSendContent();
    }
  }

  Widget _buildHotWalletSigningStatus() {
    final (text, emphasized) = switch (_hotWalletSigningStage) {
      _SendHotWalletSigningStage.authentication => (
        t.send_confirm_screen.authentication_required,
        t.send_confirm_screen.authentication_emphasis,
      ),
      _SendHotWalletSigningStage.signing => (
        t.send_confirm_screen.signing_in_progress,
        t.send_confirm_screen.signing_emphasis,
      ),
      _SendHotWalletSigningStage.completed => (t.send_confirm_screen.signing_completed, ''),
      _SendHotWalletSigningStage.finalReview => (t.broadcasting_screen.description, ''),
      _ => ('', ''),
    };
    if (_hotWalletSigningStage == _SendHotWalletSigningStage.idle) {
      return const SizedBox.shrink(key: ValueKey('idle'));
    }
    final parts = emphasized.isEmpty ? <String>[text] : text.split(emphasized);
    return Padding(
      key: ValueKey(_hotWalletSigningStage),
      padding: EdgeInsets.zero,
      child: Text.rich(
        TextSpan(
          style: CoconutTypography.heading4_18_Bold.setColor(context.coconutColors.primaryText),
          children: [
            TextSpan(text: parts.first),
            if (emphasized.isNotEmpty) ...[
              TextSpan(text: emphasized, style: TextStyle(color: context.coconutColors.primary)),
              if (parts.length > 1) TextSpan(text: parts.sublist(1).join(emphasized)),
            ],
          ],
        ),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _buildHotWalletSigningOverlay() {
    final signingViewModel = _hotWalletSigningViewModel;
    final statusReservedHeight = _measureFinalHotWalletSigningStatusHeight();
    return Positioned.fill(
      child: IgnorePointer(
        child: Transform.translate(
          offset: const Offset(0, -4),
          child: Stack(
            children: [
              Column(
                children: [
                  CoconutLayout.spacing_1000h,
                  SizedBox(height: statusReservedHeight),
                  CoconutLayout.spacing_400h,
                  if (signingViewModel != null)
                    TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 360),
                      curve: Curves.easeInOutCubic,
                      builder: (context, progress, child) {
                        final detailsOpacity = const Interval(0.3, 1, curve: Curves.easeOutCubic).transform(progress);
                        return SendAmountHeader(
                          amountText: _viewModel.currentUnit.displayBitcoinAmount(
                            UnitUtil.convertBitcoinToSatoshi(signingViewModel.totalSendAmount ?? 0),
                          ),
                          unit: _viewModel.currentUnit,
                          satoshiAmount: UnitUtil.convertBitcoinToSatoshi(signingViewModel.totalSendAmount ?? 0),
                          totalCostAmountText: _viewModel.currentUnit.displayBitcoinAmount(
                            signingViewModel.totalUsedAmount,
                            defaultWhenZero: t.calculation_failed,
                            shouldCheckZero: true,
                          ),
                          topMargin: 0,
                          amountOffsetY: -40 * (1 - progress),
                          amountFontSize: 28 + (8 * progress),
                          unitFontSize: 18,
                          detailsOpacity: detailsOpacity,
                        );
                      },
                    ),
                ],
              ),
              Positioned(top: 40, left: 16, right: 16, child: _buildHotWalletSigningStatusLayer(statusReservedHeight)),
              Center(
                child: AnimatedOpacity(
                  opacity:
                      _hotWalletSigningStage == _SendHotWalletSigningStage.completed ||
                              _hotWalletSigningStage == _SendHotWalletSigningStage.finalReview
                          ? 0
                          : 1,
                  duration: const Duration(milliseconds: 220),
                  child: Lottie.asset(
                    ActionLottiePath.signature,
                    controller: _hotWalletSignatureController,
                    width: 180,
                    height: 180,
                    repeat: false,
                    delegates: LottieDelegates(
                      values: [
                        ValueDelegate.colorFilter([
                          '**',
                        ], value: ColorFilter.mode(context.coconutColors.iconPrimary, BlendMode.srcATop)),
                      ],
                    ),
                    onLoaded: (composition) {
                      _hotWalletSignatureController.duration = composition.duration;
                      if (!_hotWalletSignatureCompositionLoaded.isCompleted) {
                        _hotWalletSignatureCompositionLoaded.complete();
                      }
                      if (_hotWalletSigningStage == _SendHotWalletSigningStage.authentication) {
                        _hotWalletSignatureController.value = 1;
                      } else if (_hotWalletSigningStage == _SendHotWalletSigningStage.signing) {
                        _hotWalletSignatureController.repeat();
                      }
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  double _measureFinalHotWalletSigningStatusHeight() {
    final painter = TextPainter(
      text: TextSpan(
        text: t.broadcasting_screen.description,
        style: CoconutTypography.heading4_18_Bold.setColor(context.coconutColors.primaryText),
      ),
      textAlign: TextAlign.center,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: MediaQuery.sizeOf(context).width - 32);
    return painter.height > 25.2 ? painter.height : 25.2;
  }

  Widget _buildHotWalletSigningStatusLayer(double height) {
    return AnimatedOpacity(
      opacity: _showHotWalletSigningStatus ? 1 : 0,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      child: SizedBox(
        height: height,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 360),
          layoutBuilder:
              (currentChild, previousChildren) => Stack(
                alignment: Alignment.bottomCenter,
                children: [...previousChildren, if (currentChild != null) currentChild],
              ),
          transitionBuilder: (child, animation) {
            final isIncoming = child.key == ValueKey(_hotWalletSigningStage);
            final sequencedAnimation = CurvedAnimation(
              parent: animation,
              curve: const Interval(0.5, 1, curve: Curves.easeOutCubic),
            );
            final slideAnimation = Tween<Offset>(
              begin: isIncoming ? const Offset(0, 0.35) : const Offset(0, -0.35),
              end: Offset.zero,
            ).animate(sequencedAnimation);
            return SlideTransition(
              position: slideAnimation,
              child: FadeTransition(opacity: sequencedAnimation, child: child),
            );
          },
          child: _buildHotWalletSigningStatus(),
        ),
      ),
    );
  }

  Widget _buildFinalButton(BuildContext context) {
    return Selector<SendViewModel, (String, bool, bool, int?)>(
      selector: (_, vm) => (vm.finalErrorMessage, vm.canGoNext, vm.isFeeRateLowerThanMin, vm.unintendedDustFee),
      builder: (context, data, child) {
        debugPrint('vm.unintendedDustFee: ${data.$4}');
        final (finalErrorMessage, canGoNext, isFeeRateLowerThanMin, unintendedDustFee) = data;
        final isHotWallet =
            _viewModel.selectedWalletItem?.hasLocalKey == true &&
            _viewModel.selectedWalletItem?.hotWalletMetadata != null;
        final finalButtonMessages = [];

        /// errorMessage가 있으면 errorMessage만 표기
        /// isFeeRateLowerThanMin, unintendedDustFee중에서는 있는 것을 모두 표시
        if (finalErrorMessage.isNotEmpty) {
          finalButtonMessages.add(
            FinalButtonMessage(textColor: context.coconutColors.dangerText, message: finalErrorMessage),
          );
        } else {
          if (isFeeRateLowerThanMin) {
            finalButtonMessages.add(
              FinalButtonMessage(
                textColor: context.coconutColors.warning,
                message: t.toast.min_fee(minimum: _viewModel.minimumFeeRate ?? 0),
              ),
            );
          }
          if (unintendedDustFee != null) {
            finalButtonMessages.add(
              FinalButtonMessage(
                textColor: context.coconutColors.primaryText,
                message: t.send_screen.unintended_dust_fee(unintendedDustFee: unintendedDustFee.toString()),
              ),
            );
          }
        }

        return Stack(
          alignment: Alignment.center,
          children: [
            FixedBottomButton(
              showSurroundings: false,
              isVisibleAboveKeyboard: false,
              subWidget:
                  finalButtonMessages.isNotEmpty
                      ? Column(
                        children:
                            finalButtonMessages.asMap().entries.map((entry) {
                              return Text(
                                entry.value.message,
                                style: CoconutTypography.body3_12.setColor(entry.value.textColor),
                              );
                            }).toList(),
                      )
                      : null,
              onButtonClicked: () async {
                if (_isHotWalletSigning || !_viewModel.canGoNext) return;
                FocusScope.of(context).unfocus();
                if (_viewModel.payjoinNeedsFallbackConfirm && !await _confirmSendWithoutPayjoin()) return;
                if (!context.mounted || !_viewModel.prepareToSend()) return;
                if (isHotWallet) {
                  _startHotWalletSigning();
                  return;
                }
                Navigator.pushNamed(
                  context,
                  AppRouteNames.sendConfirm,
                  arguments: SendConfirmRouteArgs(currentUnit: _viewModel.currentUnit),
                );
              },
              isActive: !_isHotWalletSigning && canGoNext,
              text: isHotWallet ? t.sign : t.next,
            ),
          ],
        );
      },
    );
  }

  Widget _buildFeeItem(String imagePath, double? sats, bool isFetching) {
    final feeRateText = sats != null ? _formatDecimalTextForDisplay(sats.toStringAsFixed(1)) : "-";
    final child = Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border.all(width: 1, color: context.coconutColors.border),
        borderRadius: const BorderRadius.all(Radius.circular(8)),
      ),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SvgPicture.asset(
            imagePath,
            height: 12,
            colorFilter: ColorFilter.mode(context.coconutColors.primaryText, BlendMode.srcIn),
          ),
          CoconutLayout.spacing_100w,
          Text(
            "$feeRateText ${t.send_screen.fee_rate_suffix}",
            style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );

    return Expanded(
      child: RippleEffect(
        borderRadius: 8,
        onTap: () {
          if (isFetching) return;
          final feeRateText = sats != null ? sats.toStringAsFixed(1) : '';
          _feeRateController.text = _formatDecimalTextForDisplay(feeRateText);
          _viewModel.setFeeRateText(feeRateText);
          _clearFocus();
        },
        child:
            !isFetching
                ? child
                : Shimmer.fromColors(
                  enabled: !MediaQuery.disableAnimationsOf(context) && !MediaQuery.accessibleNavigationOf(context),
                  baseColor: context.coconutColors.primaryText.withValues(alpha: 0.2),
                  highlightColor: context.coconutColors.primaryText.withValues(alpha: 0.6),
                  child: child,
                ),
      ),
    );
  }

  Widget _buildScrollableContent(double usableHeight) {
    return SingleChildScrollView(
      controller: _screenScrollController,
      child: Selector<SendViewModel, (bool, bool, bool, bool)>(
        selector:
            (_, vm) => (
              vm.showAddressBoard,
              vm.currentUnit.isBasedOnSatoshi,
              vm.isBatchMode,
              vm.currentIndex == vm.addRecipientCardIndex,
            ),
        builder: (context, data, child) => SizedBox(height: _getScrollableHeight(usableHeight), child: child),
        child: Selector<SendViewModel, (bool, bool)>(
          selector: (_, vm) => (vm.isBatchMode, vm.currentIndex == vm.addRecipientCardIndex),
          builder:
              (context, _, child) => Stack(
                children: [
                  _buildCounter(context),
                  _buildPageView(context),
                  _buildBoard(context),
                  if (widget.isMoveToVault) _buildVaultInfoLabel(context),
                ],
              ),
        ),
      ),
    );
  }

  Widget _buildKeyboardToolbar(BuildContext context) {
    return GestureDetector(
      key: const ValueKey('send-keyboard-toolbar'),
      onTap: () {}, // ignore
      child: Container(
        width: MediaQuery.of(context).size.width,
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
        color: context.coconutColors.surface,
        child: _amountFocusNode.hasFocus ? _buildAmountKeyboardToolbar(context) : _buildFeeRateKeyboardToolbar(context),
      ),
    );
  }

  Widget _buildAmountKeyboardToolbar(BuildContext context) {
    return Row(
      children: [
        const Spacer(),
        GestureDetector(
          onTap: _viewModel.toggleUnit,
          child: Container(
            color: Colors.transparent,
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
            child: Selector<SendViewModel, String>(
              selector: (_, vm) => vm.currentUnit.symbol,
              builder: (context, unitLabel, child) {
                return Row(
                  children: [
                    SvgPicture.asset(
                      CommonActionIconPath.check,
                      colorFilter: ColorFilter.mode(context.coconutColors.primaryText, BlendMode.srcIn),
                      width: 10,
                      height: 10,
                    ),
                    CoconutLayout.spacing_200w,
                    Text(unitLabel, style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText)),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFeeRateKeyboardToolbar(BuildContext context) {
    return Selector<SendViewModel, Tuple2<RecommendedFeeFetchStatus, bool>>(
      selector: (_, viewModel) => Tuple2(viewModel.recommendedFeeFetchStatus, viewModel.isNetworkOn),
      builder: (context, data, child) {
        final recommendedFeeFetchStatus = data.item1;
        final isNetworkOn = data.item2;

        if (isNetworkOn &&
            recommendedFeeFetchStatus == RecommendedFeeFetchStatus.failed &&
            !_hasRetriedRecommendedFees) {
          _hasRetriedRecommendedFees = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _viewModel.refreshRecommendedFees();
          });
        } else if (recommendedFeeFetchStatus == RecommendedFeeFetchStatus.succeed) {
          _hasRetriedRecommendedFees = false;
        }

        final isFailed = recommendedFeeFetchStatus == RecommendedFeeFetchStatus.failed;
        final isFetching = recommendedFeeFetchStatus == RecommendedFeeFetchStatus.fetching;

        return Row(
          children: [
            if (isFailed) ...[
              SvgPicture.asset(
                CommonStateIconPath.triangleWarning,
                colorFilter: ColorFilter.mode(context.coconutColors.primaryText, BlendMode.srcIn),
                width: 20,
              ),
              CoconutLayout.spacing_200w,
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.send_screen.recommended_fee_unavailable,
                    style: CoconutTypography.body2_14_Bold.setColor(context.coconutColors.primaryText),
                  ),
                  Text(
                    t.send_screen.recommended_fee_unavailable_description,
                    style: CoconutTypography.body3_12.setColor(context.coconutColors.secondaryTextStrong),
                  ),
                ],
              ),
            ] else ...[
              _buildFeeItem(FeatureTransactionIconPath.feeRateLow, _viewModel.feeInfos[2].satsPerVb, isFetching),
              CoconutLayout.spacing_150w,
              _buildFeeItem(FeatureTransactionIconPath.feeRateMedium, _viewModel.feeInfos[1].satsPerVb, isFetching),
              CoconutLayout.spacing_150w,
              _buildFeeItem(FeatureTransactionIconPath.feeRateHigh, _viewModel.feeInfos[0].satsPerVb, isFetching),
            ],
          ],
        );
      },
    );
  }

  Widget _buildBottomTooltips(BuildContext context) {
    return Selector<SendViewModel, Tuple3<bool, int, String>>(
      selector: (_, viewModel) => Tuple3(viewModel.isMaxMode, _viewModel.recipientList.length, viewModel.amountSumText),
      builder: (context, data, child) {
        return Column(
          children: [
            CoconutLayout.spacing_300h,
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              transitionBuilder: (child, animation) {
                return FadeTransition(opacity: animation, child: child);
              },
              child:
                  _viewModel.isBatchMode
                      ? Padding(
                        key: const ValueKey('batch_tooltip'),
                        padding: EdgeInsets.only(bottom: kTooltipPadding),
                        child:
                            widget.isMoveToVault
                                ? _buildVaultRecipientSummary(context)
                                : _buildTooltip(
                                  iconPath: FeatureTransactionIconPath.receipt,
                                  text: t.send_screen.tooltip_text(
                                    count: _viewModel.recipientList.length,
                                    amount: _viewModel.amountSumText,
                                  ),
                                ),
                      )
                      : const SizedBox.shrink(key: ValueKey('batch_empty')),
            ),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              transitionBuilder: (child, animation) {
                return FadeTransition(opacity: animation, child: child);
              },
              child:
                  _viewModel.isMaxMode
                      ? _buildTooltip(
                        key: const ValueKey('max_tooltip'),
                        iconPath: FeatureSettingsIconPath.broom,
                        text: t.send_screen.tooltip_max_mode_text,
                      )
                      : const SizedBox.shrink(key: ValueKey('max_empty')),
            ),
          ],
        );
      },
    );
  }

  Widget _buildVaultRecipientSummary(BuildContext context) {
    return Consumer<SendViewModel>(
      builder: (context, model, _) {
        final color = context.coconutColors.secondaryText;
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(color: context.coconutColors.surface, borderRadius: BorderRadius.circular(12)),
          child: Column(
            children: [
              SizedBox(
                height: 20,
                child: Row(
                  children: [
                    SvgPicture.asset(
                      FeatureTransactionIconPath.receipt,
                      width: 16,
                      height: 16,
                      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              _receivingVaultName,
                              style: CoconutTypography.body2_14_Bold.setColor(color),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            ' ${t.send_screen.vault_recipient_summary(count: model.recipientList.length, amount: model.amountSumText)}',
                            style: CoconutTypography.body2_14_Bold.setColor(color),
                            maxLines: 1,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTooltip({required String iconPath, required String text, Key? key}) {
    return SizedBox(
      child: CoconutToolTip(
        key: key,
        backgroundColor: context.coconutColors.surface,
        borderColor: context.coconutColors.surface,
        borderRadius: 12,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
        icon: Transform.translate(
          offset: const Offset(0, 3),
          child: SvgPicture.asset(
            iconPath,
            colorFilter: ColorFilter.mode(context.coconutColors.secondaryText, BlendMode.srcIn),
          ),
        ),
        tooltipType: CoconutTooltipType.fixed,
        richText: RichText(
          text: TextSpan(
            text: text,
            style: CoconutTypography.body2_14_Bold.setColor(context.coconutColors.secondaryTextStrong),
          ),
        ),
      ),
    );
  }

  Widget _buildFeeBoard(BuildContext context) {
    return Column(
      children: [
        Selector<SendViewModel, Tuple5<bool, int?, int, bool, bool>>(
          selector:
              (_, viewModel) => Tuple5(
                viewModel.showFeeBoard,
                viewModel.estimatedFeeInSats,
                viewModel.balance,
                viewModel.isMaxMode,
                viewModel.isFeeSubtractedFromSendAmount,
              ),
          builder: (context, data, child) {
            if (!_viewModel.showFeeBoard) return const SizedBox();
            return Container(
              padding: const EdgeInsets.only(left: 16, right: 14, top: 12, bottom: 20),
              decoration: BoxDecoration(
                border: Border.all(color: context.coconutColors.border, width: 1),
                borderRadius: const BorderRadius.all(Radius.circular(12)),
              ),
              child: Column(
                children: [
                  child!,
                  CoconutLayout.spacing_200h,
                  Row(
                    children: [
                      _buildFeeRowLabel(t.send_screen.estimated_fee),
                      CoconutLayout.spacing_200w,
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            "${_viewModel.estimatedFeeInSats?.toThousandsSeparatedString() ?? '-'} sats",
                            style: CoconutTypography.body2_14_NumberBold.setColor(
                              _viewModel.isEstimatedFeeGreaterThanBalance
                                  ? context.coconutColors.dangerText
                                  : context.coconutColors.primaryText,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (!_viewModel.isMaxMode) _buildFeeSubtractedFromSendAmount(),
                  _buildTaprootSignPath(),
                ],
              ),
            );
          },
          child: _buildFeeRateRow(),
        ),
        _buildBottomTooltips(context),
      ],
    );
  }

  Widget _buildFeeSubtractedFromSendAmount() {
    return Column(
      children: [
        CoconutLayout.spacing_400h,
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildFeeRowLabel(t.send_screen.fee_subtracted_from_send_amount),
                  FittedBox(
                    child: Text(
                      _viewModel.isFeeSubtractedFromSendAmount
                          ? t.send_screen.fee_subtracted_from_send_amount_enabled_description
                          : t.send_screen.fee_subtracted_from_send_amount_disabled_description,
                      style: CoconutTypography.body3_12.setColor(context.coconutColors.secondaryTextStrong),
                      maxLines: 2, // en - right overflow 방지
                      softWrap: true,
                    ),
                  ),
                ],
              ),
            ),
            CoconutLayout.spacing_200w,
            CoconutSwitch(
              scale: 0.7,
              isOn: _viewModel.isFeeSubtractedFromSendAmount,
              activeTrackColor: context.coconutColors.switchActiveTrack,
              activeThumbColor: context.coconutColors.switchActiveThumb,
              inactiveTrackColor: context.coconutColors.switchInactiveTrack,
              inactiveThumbColor: context.coconutColors.switchInactiveThumb,
              onChanged: (isOn) => _viewModel.setIsFeeSubtractedFromSendAmount(isOn),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTaprootSignPath() {
    return Selector<SendViewModel, TaprootSpendType?>(
      selector: (_, viewModel) => viewModel.taprootSpendType,
      builder: (context, taprootSpendType, child) {
        if (taprootSpendType == null) return const SizedBox();

        return Column(
          children: [
            CoconutLayout.spacing_400h,
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildFeeRowLabel(t.send_screen.taproot.sign_path),
                      FittedBox(
                        child: Text(
                          taprootSpendType == TaprootSpendType.keyPath
                              ? t.send_screen.taproot.sign_by_parent
                              : t.send_screen.taproot.sign_by_child,
                          style: CoconutTypography.body3_12.setColor(context.coconutColors.secondaryTextStrong),
                          maxLines: 2, // en - right overflow 방지
                          softWrap: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildFeeRateRow() {
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(child: _buildFeeRowLabel(t.send_screen.fee_rate)),
        Expanded(
          flex: textScale > 1 ? 2 : 1,
          child: Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: 100 * textScale,
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: CoconutTextField(
                  placeholderColor: context.coconutColors.inputPlaceholder,
                  textInputType: const TextInputType.numberWithOptions(signed: false, decimal: true),
                  textInputFormatter: const [RateInputFormatter()],
                  enableInteractiveSelection: false,
                  textAlign: TextAlign.end,
                  controller: _feeRateController,
                  focusNode: _feeRateFocusNode,
                  backgroundColor: context.coconutColors.inputSurface,
                  onEditingComplete: () {
                    _feeRateController.text = _removeTrailingDecimalSeparator(_feeRateController.text);
                    FocusScope.of(context).unfocus();
                  },
                  height: 30 * textScale,
                  padding: const EdgeInsets.only(left: 0),
                  onChanged: (text) {
                    final normalizedText = normalizeNumTextForNumParsing(text);
                    final isTooLow = _viewModel.handleFeeRateChanged(normalizedText, (formattedText) {
                      final displayText = _formatDecimalTextForDisplay(formattedText);
                      _feeRateController.text = displayText;
                      _viewModel.setFeeRateText(formattedText);
                    });
                    if (isTooLow) {
                      CoconutToast.showToast(
                        context: context,
                        isVisibleIcon: true,
                        text: t.send_screen.fee_rate_too_low,
                        seconds: 1,
                      );
                    }
                  },
                  maxLines: 1,
                  fontFamily: 'SpaceGrotesk',
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  borderRadius: 8,
                  suffix: Align(
                    alignment: Alignment.center,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Text(
                        t.send_screen.fee_rate_suffix,
                        style: CoconutTypography.body2_14_NumberBold.copyWith(
                          color: context.coconutColors.primaryText,
                          height: 1.0,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFeeRowLabel(String label) {
    return Text(label, style: CoconutTypography.body2_14.setColor(context.coconutColors.secondaryTextStrong));
  }

  double _vaultInfoWidth(BuildContext context) => math.min(MediaQuery.sizeOf(context).width - 32, 280);

  Widget _buildVaultInfoLabel(BuildContext context) {
    return Positioned(
      top: 4,
      left: 16,
      right: 16,
      child: CompositedTransformTarget(
        link: _vaultInfoLink,
        child: Align(
          alignment: Alignment.centerRight,
          child: ShrinkAnimationButton(
            key: const Key('send-vault-info-chip'),
            onPressed: _toggleVaultInfo,
            defaultColor: context.coconutColors.surface,
            pressedOverlayColor: context.coconutColors.surfacePressOverlay,
            borderRadius: 100,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    t.wallet_detail_screen.move_to_vault,
                    style: CoconutTypography.body3_12_Bold
                        .setColor(context.coconutColors.secondaryText)
                        .copyWith(leadingDistribution: TextLeadingDistribution.even),
                  ),
                  const SizedBox(width: 4),
                  SvgPicture.asset(
                    CommonStateIconPath.circleInfo,
                    width: 14,
                    height: 14,
                    colorFilter: ColorFilter.mode(context.coconutColors.secondaryText, BlendMode.srcIn),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPageView(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerMove: (_) {
        _hideVaultInfo();
      },
      child: Stack(
        children: [
          SizedBox(
            height: kPageViewHeight,
            width: MediaQuery.of(context).size.width,
            child: Selector<SendViewModel, Tuple2<int, bool>>(
              selector: (_, viewModel) => Tuple2(viewModel.recipientList.length, viewModel.isMaxMode),
              builder: (context, data, child) {
                final recipientListLength = data.item1;
                final isMaxMode = data.item2;
                return PageView.builder(
                  controller: _recipientPageController,
                  onPageChanged: (index) {
                    // 수신자 추가 카드 확인 여부 업데이트
                    if (index == _viewModel.addRecipientCardIndex) _completeAddRecipientGuide();

                    _viewModel.setCurrentPage(index);
                  },
                  // isMaxMode: 수신자 추가 버튼 안보임
                  itemCount: recipientListLength + (!isMaxMode ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index == recipientListLength) {
                      return _buildAddRecipientCard();
                    }
                    return _buildRecipientPage(context, index);
                  },
                );
              },
            ),
          ),
          AnimatedOpacity(
            opacity: _isLeftDragGuideViewVisible ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 500),
            child: IgnorePointer(
              ignoring: !_isLeftDragGuideViewVisible,
              child: Stack(
                children: [
                  Positioned(
                    top: _addRecipientHintCenterY,
                    right: 8,
                    child: FractionalTranslation(
                      translation: const Offset(0, -0.5),
                      child: AllFeaturesHint(
                        title: t.add_recipient_hint.title,
                        description: t.add_recipient_hint.description,
                        onOpen: _openAddRecipientCard,
                        onClose: _completeAddRecipientGuide,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAddRecipientCard() {
    return Padding(
      // 수신자 카드의 환산 줄만큼 하단 여백을 두어 추가 버튼 높이를 유지합니다.
      padding: EdgeInsets.only(
        top: 40,
        left: 16,
        right: 16,
        bottom: (widget.isMoveToVault && !_viewModel.isBatchMode ? 5 : 25) + _recipientLineHeight,
      ),
      child: ShrinkAnimationButton(
        defaultColor: context.coconutColors.surface,
        onPressed: () {
          _viewModel.addRecipient();
          _amountController.text = '';
          _addAddressField();
          _setDropdownMenuVisiblility(false);
        },
        child: CustomPaint(
          painter: DashedBorderPainter(dashSpace: 4.0, dashWidth: 4.0, color: context.coconutColors.border),
          child: SizedBox.expand(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SvgPicture.asset(
                  CommonActionIconPath.plus,
                  colorFilter: ColorFilter.mode(context.coconutColors.primaryText, BlendMode.srcIn),
                ),
                CoconutLayout.spacing_100w,
                Text(
                  t.send_screen.add_recipient,
                  style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _hideLeftDragGuide() {
    if (!_isLeftDragGuideViewVisible) return;
    setState(() {
      _isLeftDragGuideViewVisible = false;
    });
  }

  void _completeAddRecipientGuide() {
    if (!hasSeenAddRecipientCard) {
      hasSeenAddRecipientCard = true;
      unawaited(context.read<PreferenceProvider>().setHasSeenAddRecipientCard());
    }
    _hideLeftDragGuide();
  }

  void _openAddRecipientCard() {
    _recipientPageController.animateToPage(
      _viewModel.addRecipientCardIndex,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  void _revealAmountActions(BuildContext actionsContext) {
    if (!actionsContext.mounted || !_amountFocusNode.hasFocus) return;
    // Reveal the controls in the vertical viewport without moving the horizontal recipient page.
    final page = Scrollable.of(actionsContext, axis: Axis.horizontal).context.findRenderObject()!;
    _screenScrollController.position.ensureVisible(
      page,
      targetRenderObject: actionsContext.findRenderObject(),
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  /// 단위 버튼이 없는 금액(모두 보내기, 법정 화폐 입력을 끈 경우)은 숫자 옆에 비트코인 단위를 그대로 보여 준다.
  Widget _amountWithUnit(String value, BitcoinUnit unit, Color color) {
    final number = Text(value, style: CoconutTypography.heading2_28_NumberBold.setColor(color));
    final symbol = Text(unit.symbol, style: CoconutTypography.heading4_18_Number.setColor(color));
    final prefix = unit.isPrefixSymbol;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: prefix ? CrossAxisAlignment.center : CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: prefix ? [symbol, CoconutLayout.spacing_100w, number] : [number, CoconutLayout.spacing_100w, symbol],
    );
  }

  Widget _buildRecipientAmount({
    required Key buttonKey,
    required String amountText,
    required BitcoinUnit unit,
    required FiatSwapLine line,
    required Color color,
    required bool readOnly,
    required bool insufficient,
  }) {
    final fiat = line.fiatMode;
    final value =
        amountText.isEmpty
            ? '0'
            : fiat
            ? amountText
            : amountText.toBtcDisplayString();
    final number = SizedBox(
      height: kAmountHeight,
      child: FittedBox(
        child:
            insufficient
                ? Text(
                  t.send_screen.max_mode_insufficient_balance,
                  style: CoconutTypography.heading3_21_Bold.setColor(context.coconutColors.danger),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                )
                : readOnly || !_fiatInput
                ? _amountWithUnit(value, unit, color)
                : Text(value, style: CoconutTypography.heading2_28_NumberBold.setColor(color)),
      ),
    );
    final idle = _hotWalletSigningStage == _SendHotWalletSigningStage.idle;
    if (!_fiatInput) return Opacity(opacity: idle ? 1 : 0, child: IgnorePointer(child: number));
    // ₿ keeps its button before a bitcoin amount and moves it after a fiat one. BTC and sats keep it after.
    final unitFirst = unit.isPrefixSymbol;
    Widget button({required bool fiatButton, bool leading = false}) => FiatSwapButton(
      key: fiatButton == fiat ? buttonKey : null,
      label: fiatButton ? _viewModel.fiat.code : unit.symbol,
      fiatMode: fiatButton,
      enabled: line.canSwap,
      onSwap: _swapAmountUnit,
      height: 44,
      contentHeight: kAmountHeight,
      spacing: 8,
      leading: leading,
      fadesLabel: !unitFirst,
    );
    // The tap target extends into the space above the conversion without pushing the text down.
    final lineTop = kAmountHeight - _conversionLift;
    return AbsorbPointer(
      absorbing: !idle,
      child: SizedBox(
        height: lineTop + FiatSwapLine.height,
        child: Stack(
          children: [
            // The conversion is drawn from lineTop, under the number's bottom space, but only takes taps below
            // the number. Taps on the number itself reach the amount panel behind it.
            Positioned.fill(top: lineTop, child: IgnorePointer(child: line)),
            Positioned.fill(
              top: kAmountHeight,
              child: TextFieldTapRegion(
                child: GestureDetector(behavior: HitTestBehavior.opaque, excludeFromSemantics: true, onTap: () {}),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 44,
              child: Opacity(
                opacity: idle ? 1 : 0,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!readOnly && unitFirst)
                        FiatSwapSlot(
                          visible: !fiat,
                          alignment: Alignment.centerRight,
                          child: button(fiatButton: false, leading: true),
                        ),
                      Flexible(
                        child: IgnorePointer(
                          child:
                              readOnly
                                  ? number
                                  : LayoutBuilder(
                                    builder:
                                        (_, constraints) => FiatSwapGlide(
                                          text: value,
                                          fiatMode: fiat,
                                          maxWidth: constraints.maxWidth,
                                          anchor: unitFirst && !fiat ? Alignment.centerLeft : Alignment.centerRight,
                                          child: number,
                                        ),
                                  ),
                        ),
                      ),
                      if (!readOnly)
                        unitFirst
                            ? FiatSwapSlot(
                              visible: fiat,
                              alignment: Alignment.centerLeft,
                              child: button(fiatButton: true),
                            )
                            : button(fiatButton: fiat),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecipientPage(BuildContext context, int index) {
    return Stack(
      children: [
        // Amount Touch Event Panel
        GestureDetector(
          onTap: () {
            // 금액 키보드가 떠 있을 때 누르면 닫는다. 주소·수수료를 입력하던 중이면 한 번에 금액 입력으로 넘어간다.
            if (_amountFocusNode.hasFocus) {
              _clearFocus();
              return;
            }
            if (_viewModel.isAmountDisabled) {
              if (_hasKeyboard) _clearFocus();
              return;
            }
            _feeRateController.text = _removeTrailingDecimalSeparator(_feeRateController.text);
            _amountFocusNode.requestFocus();
          },
          child: Container(
            color: Colors.transparent,
            width: MediaQuery.of(context).size.width,
            height: kAmountHeight + Sizes.size80 + _recipientLineHeight,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 40, left: 16, right: 16),
          child: Column(
            children: [
              Selector<SendViewModel, (String, String?, BitcoinUnit, bool, bool, bool, bool)>(
                selector: (_, vm) {
                  final recipient = vm.recipientList[index];
                  final fiat = vm.usesFiatInput(index);
                  final error =
                      vm.isTotalSendAmountExceedsBalance ||
                      recipient.minimumAmountError.isError ||
                      (index == vm.lastIndex && vm.isLastAmountInsufficient);
                  return (
                    fiat ? vm.amountInputText(index) : recipient.amount,
                    vm.amountLineText(index),
                    vm.currentUnit,
                    fiat,
                    error,
                    vm.isMaxModeLastIndex(index),
                    vm.isAmountInsufficient(index),
                  );
                },
                builder: (context, data, child) {
                  final (amountText, line, unit, fiat, error, readOnly, insufficient) = data;
                  final colors = context.coconutColors;
                  final amountTextColor =
                      error
                          ? colors.dangerText
                          : readOnly
                          ? colors.secondaryText
                          : amountText.isEmpty
                          ? colors.secondaryTextStrong
                          : colors.primaryText;
                  final hasEnglishWordOrder =
                      AppLanguage.fromCode(context.read<PreferenceProvider>().language).hasEnglishWordOrder;
                  final maxButtonBaseText = t.send_screen.input_maximum_amount;
                  final maxButtonText =
                      _viewModel.isMaxMode
                          ? (!hasEnglishWordOrder ? '$maxButtonBaseText ${t.cancel}' : '${t.cancel} $maxButtonBaseText')
                          : maxButtonBaseText;

                  return Column(
                    children: [
                      _buildRecipientAmount(
                        buttonKey: _unitButtonKeys.putIfAbsent(index, GlobalKey.new),
                        amountText: amountText,
                        unit: unit,
                        color: amountTextColor,
                        line: FiatSwapLine(fiatMode: fiat, text: line),
                        readOnly: readOnly,
                        insufficient: insufficient,
                      ),
                      CoconutLayout.spacing_200h,
                      Selector<SendViewModel, Tuple3<int, bool, bool>>(
                        selector:
                            (_, viewModel) =>
                                Tuple3(viewModel.lastIndex, viewModel.isMaxMode, viewModel.isUtxoSelectionAuto),
                        builder: (context, data, child) {
                          final isLastIndex = index == data.item1;
                          final isMaxMode = data.item2;
                          final isUtxoSelectionAuto = data.item3;
                          if (index == _viewModel.currentIndex && _amountFocusNode.hasFocus && keyboardHeight > 0) {
                            WidgetsBinding.instance.addPostFrameCallback((_) => _revealAmountActions(context));
                          }

                          return MediaQuery(
                            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.0)),
                            child: IgnorePointer(
                              ignoring: !isLastIndex,
                              child: Opacity(
                                opacity: isLastIndex ? 1.0 : 0.0,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    _SendOptionButton(
                                      iconPath: FeatureSettingsIconPath.broom,
                                      iconWidth: 16,
                                      iconAlpha: 0.5,
                                      label: maxButtonText,
                                      onPressed: () {
                                        _viewModel.setMaxMode(!isMaxMode);
                                        _clearFocus();
                                      },
                                    ),
                                    AnimatedSwitcher(
                                      duration: const Duration(milliseconds: 220),
                                      transitionBuilder: (child, animation) {
                                        return FadeTransition(
                                          opacity: animation,
                                          child: SizeTransition(
                                            sizeFactor: animation,
                                            axis: Axis.horizontal,
                                            axisAlignment: -1,
                                            child: child,
                                          ),
                                        );
                                      },
                                      child:
                                          !isUtxoSelectionAuto
                                              ? Row(
                                                key: const ValueKey('manual_utxo_button'),
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  CoconutLayout.spacing_200w,
                                                  _SendOptionButton(
                                                    iconPath: CommonActionIconPath.arrowReload,
                                                    iconWidth: 15,
                                                    iconAlpha: 0.5,
                                                    label: t.send_screen.utxo_auto_selection,
                                                    onPressed: () {
                                                      _viewModel.setIsUtxoSelectionAuto(true);
                                                      _clearFocus();
                                                    },
                                                  ),
                                                ],
                                              )
                                              : const SizedBox(key: ValueKey('manual_utxo_button_empty')),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  );
                },
              ),
              CoconutLayout.spacing_500h,
              Selector<SendViewModel, Tuple2<String, AddressError>>(
                selector:
                    (_, viewModel) =>
                        Tuple2(viewModel.recipientList[index].address, viewModel.recipientList[index].addressError),
                builder: (context, data, child) {
                  final isAddressError = data.item2.isError;
                  final controller = _addressControllerList[index];
                  if (widget.isMoveToVault) {
                    return VaultReceivingAddressField(
                      key: index == 0 ? _addressInputFieldKey : null,
                      address: controller.text,
                      placeholder: t.send_screen.vault_address_placeholder,
                      isError: isAddressError,
                      onTap: () {
                        _clearFocus();
                        _setDropdownMenuVisiblility(false);
                        _viewModel.setShowAddressBoard(true);
                      },
                    );
                  }
                  final field = CoconutTextField(
                    readOnly: widget.isMoveToVault,
                    key: index == 0 ? _addressInputFieldKey : null,
                    controller: _addressControllerList[index],
                    focusNode: _addressFocusNodeList[index],
                    backgroundColor: context.coconutColors.inputSurface,
                    padding: const EdgeInsets.only(left: 16, right: 0),
                    onChanged: (text) {},
                    maxLines: 1,
                    clearButtonVisibility:
                        widget.isMoveToVault
                            ? CoconutTextFieldClearButtonVisibility.never
                            : CoconutTextFieldClearButtonVisibility.whenNotEmpty,
                    onClear: () {
                      controller.clear();
                      _viewModel.validateAllFieldsOnFocusLost();
                    },
                    onSuffixPressed: () async {
                      _setDropdownMenuVisiblility(false);
                      final String? scannedData = await showAddressScannerBottomSheet(context, title: t.send);
                      if (scannedData != null) {
                        _applyIncomingBitcoinUri(scannedData, index);
                      }
                    },
                    suffixSemanticLabel: t.send_address_screen.text2,
                    suffixIconAsset: widget.isMoveToVault ? null : CommonActionIconPath.scan,
                    suffixIconColor: context.coconutColors.primaryText,
                    suffixIconSize: 18,
                    placeholderText:
                        widget.isMoveToVault
                            ? t.send_screen.vault_address_placeholder
                            : t.send_screen.address_placeholder,
                    isError: isAddressError,
                  );
                  if (_viewModel.payjoinUsableFor(index) != true) return field;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      field,
                      CoconutLayout.spacing_200h,
                      Padding(
                        key: const ValueKey('send-payjoin-label'),
                        padding: const EdgeInsets.only(left: 4),
                        child: Text(
                          t.payjoin.label,
                          style: CoconutTypography.body3_12.setColor(context.coconutColors.secondaryTextStrong),
                        ),
                      ),
                    ],
                  );
                },
              ),
              // CoconutLayout.spacing_100h,
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Selector<SendViewModel, int>(
                      selector: (_, viewModel) => viewModel.recipientList.length,
                      builder: (context, data, child) {
                        if (!_viewModel.isBatchMode) return const SizedBox();
                        return FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: CoconutUnderlinedButton(
                            text: t.send_screen.delete,
                            onTap: () {
                              _deleteAddressField(_viewModel.currentIndex);
                              _viewModel.deleteRecipient();
                              _setDropdownMenuVisiblility(false);
                            },
                            textStyle: CoconutTypography.body3_12.setColor(context.coconutColors.secondaryTextStrong),
                            padding: EdgeInsets.zero,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCounter(BuildContext context) {
    return Selector<SendViewModel, Tuple2<int, int>>(
      selector: (_, viewModel) => Tuple2(viewModel.currentIndex, viewModel.recipientList.length),
      builder: (context, data, child) {
        final currentIndex = data.item1;
        final recipientListLength = data.item2;
        if (recipientListLength == 1 || currentIndex >= recipientListLength) {
          return const SizedBox();
        }
        return Positioned(
          left: 16,
          top: widget.isMoveToVault ? 4 : null,
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              color: context.coconutColors.surfaceInfoChip,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  "${currentIndex + 1} ",
                  style: CoconutTypography.body3_12.setColor(context.coconutColors.primaryText),
                ),
                Text(
                  "/ $recipientListLength",
                  style: CoconutTypography.body3_12.setColor(context.coconutColors.secondaryTextStrong),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAddressRow(
    BuildContext context,
    int index,
    String address,
    String walletName,
    String derivationPath, {
    required bool isCurrentWallet,
    bool isSelected = false,
  }) {
    return ShrinkAnimationButton(
      onPressed: () {
        final currentIndex = _viewModel.currentIndex;
        if (currentIndex < _addressControllerList.length) {
          // 리스너를 제거하여 notifyListeners 호출 방지
          _addressControllerList[currentIndex].removeListener(_addressTextListenerList[currentIndex]);
          _addressControllerList[currentIndex].text = address;
          // 리스너는 빌드 완료 후 다시 추가
          SchedulerBinding.instance.addPostFrameCallback((_) {
            if (mounted && currentIndex < _addressControllerList.length) {
              _addressControllerList[currentIndex].addListener(_addressTextListenerList[currentIndex]);
              // ViewModel에 직접 설정 (이미 텍스트가 같으면 notifyListeners 호출 안 함)
              _viewModel.setAddressText(address, currentIndex);
              // The read-only vault field does not lose focus after selection.
              // Validate and rebuild explicitly instead of relying on focus listeners.
              _viewModel.validateAllFieldsOnFocusLost();
            }
          });
        }
        if (widget.isMoveToVault) {
          _viewModel.setShowAddressBoard(false);
        } else {
          _viewModel.markWalletAddressForUpdate(index);
        }
        vibrateLight();

        // _clearFocus는 한 프레임 더 지연
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _clearFocus();
          }
        });
      },
      defaultColor: Colors.transparent,
      pressedOverlayColor: context.coconutColors.surfacePressOverlay,
      borderRadius: 12.0,
      child: SizedBox(
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.only(left: 14, right: 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CoconutLayout.spacing_100h,
                    Text(
                      shortenAddress(address, head: 12, tail: 14),
                      style: CoconutTypography.body2_14_Number.setColor(context.coconutColors.primaryText),
                    ),
                    _buildAddressRowSubtitle(
                      context,
                      walletName,
                      derivationPath,
                      isCurrentWallet,
                      addressNumber: widget.isMoveToVault ? _vaultReceivingAddresses[index].index : null,
                    ),
                    CoconutLayout.spacing_100h,
                  ],
                ),
              ),
              if (isSelected)
                SvgPicture.asset(
                  CommonActionIconPath.check,
                  key: ValueKey('vault-address-selected-$address'),
                  width: 12,
                  height: 12,
                  colorFilter: ColorFilter.mode(context.coconutColors.iconPrimary, BlendMode.srcIn),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 현재 보내기 지갑의 주소면 `이름 • 현재 지갑 라벨 • derivation path`, 아니면 기존 `이름 • derivation path`.
  Widget _buildAddressRowSubtitle(
    BuildContext context,
    String walletName,
    String derivationPath,
    bool isCurrentWallet, {
    int? addressNumber,
  }) {
    final fontStyle = CoconutTypography.body3_12.setColor(context.coconutColors.secondaryText);
    if (widget.isMoveToVault && addressNumber != null) {
      return Text(t.send_screen.vault_nth_address(n: addressNumber), style: fontStyle);
    }
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: walletName, style: fontStyle),
          if (isCurrentWallet) ...[
            TextSpan(
              text: ' • ${t.send_screen.current_wallet_label}',
              style: fontStyle.setColor(context.coconutColors.accentForeground),
            ),
          ],
          TextSpan(text: ' • $derivationPath', style: fontStyle),
        ],
      ),
    );
  }

  Widget buildAddressBoard(BuildContext context) {
    return SizedBox(
      height: addressBoardHeight + (widget.isMoveToVault || _viewModel.orderedRegisteredWallets.length <= 2 ? 0 : 30),
      child: Column(
        children: [
          CoconutLayout.spacing_50h,
          Expanded(
            child: GestureDetector(
              onTap: () => {}, // ignore
              child: Container(
                decoration: BoxDecoration(
                  color: context.coconutColors.background,
                  border: Border.all(color: context.coconutColors.borderStrong, width: 1),
                  borderRadius: const BorderRadius.all(Radius.circular(14)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 14, right: 14, top: 14),
                      child: Container(
                        constraints: const BoxConstraints(maxHeight: 20),
                        child: Row(
                          children: [
                            Expanded(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  widget.isMoveToVault
                                      ? t.send_screen.vault_addresses(name: _receivingVaultName)
                                      : t.send_screen.my_address,
                                  style: CoconutTypography.body3_12_Bold.setColor(context.coconutColors.primaryText),
                                ),
                              ),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: CoconutUnderlinedButton(
                                text: t.close,
                                onTap: () => _viewModel.setShowAddressBoard(false),
                                textStyle: CoconutTypography.body3_12,
                                padding: const EdgeInsets.only(left: 24),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (widget.isMoveToVault)
                      Expanded(
                        child: Selector<SendViewModel, Tuple2<int, List<String>>>(
                          selector:
                              (_, model) =>
                                  Tuple2(model.currentIndex, model.recipientList.map((item) => item.address).toList()),
                          builder: (context, selection, _) {
                            final selected = {
                              for (var i = 0; i < selection.item2.length; i++)
                                if (i != selection.item1) selection.item2[i],
                            };
                            final available =
                                _vaultReceivingAddresses.where((item) => !selected.contains(item.address)).toList();
                            return ListView.builder(
                              controller: _addressListScrollController,
                              padding: const EdgeInsets.only(top: 16, bottom: 16),
                              itemCount: available.length,
                              itemBuilder: (context, index) {
                                final address = available[index];
                                return _buildAddressRow(
                                  context,
                                  _vaultReceivingAddresses.indexOf(address),
                                  address.address,
                                  _receivingVaultName,
                                  address.derivationPath,
                                  isCurrentWallet: false,
                                  isSelected:
                                      selection.item1 < selection.item2.length &&
                                      selection.item2[selection.item1] == address.address,
                                );
                              },
                            );
                          },
                        ),
                      )
                    else
                      buildWalletAddressList(),
                    CoconutLayout.spacing_200h,
                    if (!widget.isMoveToVault)
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 14, bottom: 14),
                            child: CoconutUnderlinedButton(
                              key: _viewMoreButtonKey,
                              text: t.view_more,
                              onTap: () {
                                _clearFocus();
                                if (_viewModel.orderedRegisteredWallets.length == 1) {
                                  showAddressListBottomSheet(_viewModel.orderedRegisteredWallets[0].id);
                                  return;
                                }
                                SelectWalletBottomSheet.show(
                                  context: context,
                                  screenName: AnalyticsScreenNames.sendSelectWalletSheet,
                                  child: SelectWalletBottomSheet(
                                    showOnlyMfpWallets: false,

                                    currentUnit: _viewModel.currentUnit,
                                    walletId: _viewModel.selectedWalletId,
                                    onWalletChanged: (id) {
                                      Navigator.pop(context);
                                      showAddressListBottomSheet(id);
                                    },
                                  ),
                                );
                              },
                              textStyle: CoconutTypography.body3_12,
                              padding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _loadVaultReceivingAddresses(WalletProvider walletProvider, WalletItemBase vault, int firstIndex) async {
    try {
      final addresses = await walletProvider.getWalletAddressList(
        vault,
        firstIndex - 1,
        kSubscriptionGapLimit,
        false,
        true,
      );
      if (!mounted) return;
      setState(() {
        _vaultReceivingAddresses = addresses.where((address) => !address.isUsed && !address.isChange).toList();
      });
    } catch (error) {
      // Keep the already loaded first receive address available if loading fails.
      Logger.error('Failed to load receiving vault addresses: $error');
    }
  }

  Widget buildWalletAddressList() {
    if (_viewModel.orderedRegisteredWallets.length <= 2) {
      return Column(
        children: [
          CoconutLayout.spacing_200h,
          SizedBox(
            height: walletAddressListHeight,
            child: ListView.builder(
              controller: _addressListScrollController,
              itemCount: _viewModel.orderedRegisteredWallets.length,
              itemBuilder: (BuildContext context, int index) {
                final entry = _viewModel.registeredWalletAddressMap.entries.toList()[index];
                final walletAddressInfo = entry.value;
                final isCurrentWallet = entry.key == _viewModel.selectedWalletId;
                return Column(
                  children: [
                    _buildAddressRow(
                      context,
                      index,
                      walletAddressInfo.walletAddress.address,
                      walletAddressInfo.name,
                      walletAddressInfo.walletAddress.derivationPath,
                      isCurrentWallet: isCurrentWallet,
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      );
    }
    return Stack(
      children: [
        Column(
          children: [
            CoconutLayout.spacing_200h,
            SizedBox(
              height: walletAddressListHeight + 30,
              child: Scrollbar(
                controller: _addressListScrollController,
                thumbVisibility: true,
                child: ListView.builder(
                  controller: _addressListScrollController,
                  itemCount: _viewModel.orderedRegisteredWallets.length,
                  itemBuilder: (BuildContext context, int index) {
                    final entry = _viewModel.registeredWalletAddressMap.entries.toList()[index];
                    final walletAddressInfo = entry.value;
                    final isCurrentWallet = entry.key == _viewModel.selectedWalletId;
                    return Column(
                      children: [
                        if (index == 0) CoconutLayout.spacing_200h,
                        _buildAddressRow(
                          context,
                          index,
                          walletAddressInfo.walletAddress.address,
                          walletAddressInfo.name,
                          walletAddressInfo.walletAddress.derivationPath,
                          isCurrentWallet: isCurrentWallet,
                        ),
                        if (index == _viewModel.orderedRegisteredWallets.length - 1) CoconutLayout.spacing_200h,
                      ],
                    );
                  },
                ),
              ),
            ),
            CoconutLayout.spacing_200h,
          ],
        ),
        Positioned(
          left: 0,
          right: 4,
          top: 0,
          child: IgnorePointer(
            ignoring: true,
            child: Container(
              height: 30,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [context.coconutColors.background, context.coconutColors.background.withValues(alpha: 0)],
                  stops: const [0.0, 1.0],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 4,
          bottom: 0,
          child: IgnorePointer(
            ignoring: true,
            child: Container(
              height: 30,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [context.coconutColors.background.withValues(alpha: 0), context.coconutColors.background],
                  stops: const [0.0, 1.0],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBoard(BuildContext context) {
    return Selector<SendViewModel, bool>(
      selector: (_, viewModel) => viewModel.showAddressBoard,
      builder: (context, showAddressBoard, child) {
        return Positioned(
          left: 16,
          right: 16,
          top: !showAddressBoard ? kPageViewHeight : _addressInputFieldBottomDy,
          child: !showAddressBoard ? Column(children: [_buildFeeBoard(context)]) : buildAddressBoard(context),
        );
      },
    );
  }

  double _getScrollableHeight(double usableHeight) {
    if (_amountFocusNode.hasFocus) return math.max(usableHeight, kPageViewHeight);
    if (_feeRateFocusNode.hasFocus) return math.max(usableHeight, kPageViewHeight + feeBoardHeight);
    double scrollbarHeight = usableHeight;
    if (_viewModel.showAddressBoard) {
      // AddressBoard와 키보드간 간격만큼 스크롤 범위를 조정한다.
      final addressBoardBottomPos = kAddressBoardPosition + addressBoardHeight;

      // 사용 가능 높이에 키보드 높이와 보드의 바텀 위치를 빼서 스크롤 가능 범위를 구한다.
      final keyboardGap = usableHeight - keyboardHeight - addressBoardBottomPos;
      if (keyboardGap < 0) {
        scrollbarHeight += -keyboardGap + CoconutLayout.defaultPadding;
      }
    } else if (_viewModel.showFeeBoard && _isAddressFocused) {
      // FeeBoard와 키보드간 간격만큼 스크롤 범위를 조정한다.
      double bottomPos = kPageViewHeight + feeBoardHeight;
      int tooltipCount = 0;
      if (_viewModel.isBatchMode) ++tooltipCount;
      if (_viewModel.isMaxMode) ++tooltipCount;

      // 수수료 보드와 툴팁 사이 패딩
      if (tooltipCount > 0) bottomPos += kFeeBoardBottomPadding;
      // 툴팁 개수에 따른 패딩 계산
      if (tooltipCount > 1) bottomPos += kTooltipPadding * (tooltipCount - 1);
      // 툴팁 개수에 따른 높이 계산
      bottomPos += tooltipCount * kTooltipHeight;
      if (widget.isMoveToVault && _viewModel.isBatchMode) {
        bottomPos += 56 + 48 * _viewModel.recipientList.length - kTooltipHeight;
      }

      final keyboardGap = usableHeight - keyboardHeight - bottomPos;
      if (keyboardGap < 0) {
        scrollbarHeight += -keyboardGap + CoconutLayout.defaultPadding;
      }
    }

    return scrollbarHeight;
  }

  void showAddressListBottomSheet(int walletId) {
    CommonBottomSheets.showCustomHeightBottomSheet(
      context: context,
      screenName: AnalyticsScreenNames.sendAddressListSheet,
      heightRatio: 0.9,
      child: AddressListScreen(
        id: walletId,
        isFullScreen: false,
        backgroundColor: context.coconutColors.surfaceBottomSheet,
      ),
    );
  }

  Future<bool> _confirmSendWithoutPayjoin() async {
    var confirmed = false;
    await showConfirmDialog(
      context,
      context.read<PreferenceProvider>().language,
      t.payjoin.send.cannot_join,
      t.payjoin.send.low_balance_description,
      rightButtonText: t.payjoin.send.send_as_normal,
      onTapRight: () {
        confirmed = true;
        Navigator.pop(context);
      },
    );
    if (confirmed) _viewModel.sendWithoutPayjoin();
    return confirmed;
  }

  void _applyIncomingBitcoinUri(String scannedData, int index) {
    if (_offerArkHandoff(scannedData, index)) return;
    _applyOnchainInput(scannedData, index);
  }

  bool _offerArkHandoff(String input, int index) {
    final handoff = _viewModel.arkHandoffFor(input);
    if (handoff == null) return false;
    if (!handoff.offersBitcoin) {
      _viewModel.setPayjoinUri(null, index);
      _addressControllerList[index].text = handoff.input;
      _viewModel.setAddressText(handoff.input, index);
      _viewModel.validateAllFieldsOnFocusLost();
    }
    SchedulerBinding.instance.addPostFrameCallback((_) => _showArkHandoff(handoff, index));
    return true;
  }

  Future<void> _showArkHandoff(SendArkHandoff handoff, int index) async {
    if (!mounted) return;
    final choice = await showArkHandoffPopup(context, handoff, unit: _viewModel.currentUnit);
    if (!mounted) return;
    if (choice == ArkHandoffChoice.proceed) {
      final navigator = Navigator.of(context);
      switch (handoff.kind) {
        case SendArkHandoffKind.send:
          ArkFeature.openWalletFrom(navigator, sendInput: handoff.input);
        case SendArkHandoffKind.lowBalance:
          ArkFeature.openWalletFrom(navigator);
        case SendArkHandoffKind.addArk:
          openCoconutOpenStoreFeature(context, ArkFeature.id);
        case SendArkHandoffKind.createWallet:
          ArkFeature.openWallet(context);
      }
    } else if (handoff.offersBitcoin) {
      _applyOnchainInput(handoff.input, index);
    }
  }

  void _applyOnchainInput(String scannedData, int index) {
    _viewModel.setPayjoinUri(isPayjoinUri(scannedData) ? scannedData : null, index);
    if (scannedData.toLowerCase().startsWith('bitcoin:')) {
      final bip21Data = parseBip21Uri(scannedData);
      _addressControllerList[index].text = bip21Data.address;
      _viewModel.setAddressText(bip21Data.address, index);
      if (_viewModel.isPayjoinToSendingWallet(index)) {
        CoconutToast.showToast(context: context, isVisibleIcon: true, text: t.payjoin.send.same_wallet);
      }

      if (bip21Data.amount != null) {
        _viewModel.setAmountText(bip21Data.amount!, index, validate: false);
      }
      _viewModel.validateAllFieldsOnFocusLost();
      return;
    }

    final normalized = normalizeAddress(scannedData);
    _addressControllerList[index].text = normalized;
    _viewModel.setAddressText(normalized, index);
    _viewModel.validateAllFieldsOnFocusLost();
  }

  void _recipientPageListener() {
    final page = _recipientPageController.page;

    // 페이지가 완전히 변경되었고 이전에 Address 필드에 포커싱이 있었다면, 새로운 페이지의 Address 필드를 포커싱한다.
    if (page == page!.roundToDouble() && page != _focusedPageIndex) {
      _focusedPageIndex = page.toInt();

      if (_isAddressFocused && _focusedPageIndex < _viewModel.recipientList.length) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _addressFocusNodeList[_focusedPageIndex].requestFocus();
          _addressControllerList[_focusedPageIndex].selection = TextSelection.fromPosition(
            TextPosition(offset: _addressControllerList[_focusedPageIndex].text.length),
          );
        });
      }
    }
  }

  void _onRecipientPageDeleted(int page) {
    // PageController가 아직 attach되지 않았으면 (PageView가 빌드되지 않았으면) 실행하지 않음
    if (!_recipientPageController.hasClients) return;
    if (_recipientPageController.page == page) return;
    _recipientPageController.animateToPage(page, duration: const Duration(milliseconds: 200), curve: Curves.easeInOut);
  }

  void _onFeeRateTextUpdate(String text) {
    _feeRateController.text = _formatDecimalTextForDisplay(text);
  }

  void _onAmountTextUpdate(String text) {
    // TextField.onChanged only reports user edits, so synchronizing a page never reprices its sats.
    if (_amountController.text == text) return;
    _amountController.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }

  void _swapAmountUnit() {
    if (_viewModel.swapAmountUnit()) {
      context.read<AnalyticsService>().logAmountInputUnitSwapped(
        screen: AmountInputScreen.send,
        toFiat: _viewModel.isFiatMode,
      );
    }
  }

  void _addAddressField() {
    final controller = TextEditingController();
    final index = _addressControllerList.length;
    addressTextListener() {
      _viewModel.setAddressText(controller.text, index);
      if (_viewModel.currentIndex == index && controller.text.length >= 26) {
        _ownAddressCheckTimer?.cancel();
        _ownAddressCheckTimer = Timer(const Duration(milliseconds: 300), () {
          if (_viewModel.isOwnAddress(controller.text)) {
            _viewModel.setShowAddressBoard(false);
          }
        });
      }
    }

    controller.addListener(addressTextListener);
    _addressTextListenerList.add(addressTextListener);
    _addressControllerList.add(controller);
    _addressFocusInTextList.add(controller.text);

    final focusNode = FocusNode();
    focusNode.addListener(
      () => setState(() {
        _feeRateController.text = _removeTrailingDecimalSeparator(_feeRateController.text);

        final isOwn = controller.text.length >= 26 && _viewModel.isOwnAddress(controller.text);
        final shouldShowBoard = focusNode.hasFocus && _viewModel.selectedWalletItem != null && !isOwn;
        _viewModel.setShowAddressBoard(shouldShowBoard);
        if (!focusNode.hasFocus) {
          final changed = _hasAddressTextChangedSinceFocus(index, controller.text);
          if (changed && controller.text.toLowerCase().startsWith('bitcoin:')) {
            _applyIncomingBitcoinUri(controller.text, index);
          } else if (!(changed && _offerArkHandoff(controller.text, index))) {
            // 원래 주소로 되돌렸더라도 수정 중 무효화한 계산 결과를 복구한다.
            _viewModel.validateAllFieldsOnFocusLost();
          }
        } else {
          _addressFocusInTextList[index] = controller.text;
          Future.delayed(const Duration(milliseconds: 1000), () {
            if (!mounted) return;
            final context = _viewMoreButtonKey.currentContext;
            if (context == null || !context.mounted) return;
            final viewMoreButtonRect = context.findRenderObject() as RenderBox?;
            if (viewMoreButtonRect == null) return;
            final viewMoreButtonPosition = viewMoreButtonRect.localToGlobal(Offset.zero);
            final viewMoreButtonBottom = viewMoreButtonPosition.dy + viewMoreButtonRect.size.height;
            bool isViewMoreButtonVisible =
                viewMoreButtonBottom < MediaQuery.of(context).size.height - MediaQuery.of(context).viewInsets.bottom;
            if (!isViewMoreButtonVisible) {
              _screenScrollController.animateTo(
                _screenScrollController.position.maxScrollExtent,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeInOut,
              );
            }
          });
        }
        if (_isDropdownMenuVisible) {
          _setDropdownMenuVisiblility(false);
        }
      }),
    );
    _addressFocusNodeList.add(focusNode);
  }

  bool _hasAddressTextChangedSinceFocus(int index, String currentText) {
    return _addressFocusInTextList[index] != currentText;
  }

  void _deleteAddressField(int index) {
    _addressControllerList[index].dispose();
    _addressFocusNodeList[index].dispose();

    _addressControllerList.removeAt(index);
    _addressFocusNodeList.removeAt(index);
    _addressTextListenerList.removeAt(index);
    _addressFocusInTextList.removeAt(index);
    rebindAddressTextListeners(index);
  }

  void rebindAddressTextListeners(int index) {
    for (int i = index; i < _addressTextListenerList.length; ++i) {
      final controller = _addressControllerList[i];
      newAddressTextListener() => _viewModel.setAddressText(controller.text, i);
      controller.removeListener(_addressTextListenerList[i]);
      controller.addListener(newAddressTextListener);
      _addressTextListenerList[i] = newAddressTextListener;
    }
  }

  void _clearFocus() {
    _feeRateController.text = _removeTrailingDecimalSeparator(_feeRateController.text);
    FocusManager.instance.primaryFocus?.unfocus();

    // setState 변경은 빌드 완료 후 실행
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      if (_isDropdownMenuVisible) {
        setState(() {
          _isDropdownMenuVisible = false;
        });
      }
    });
  }

  /// 텍스트 끝의 소수점 구분자를 제거하는 함수
  String _removeTrailingDecimalSeparator(String text) {
    final decimalSeparator = NumberFormatConfig.instance.decimalSeparator;
    if (text.endsWith(decimalSeparator) || text.endsWith('.')) {
      return text.substring(0, text.length - 1);
    }
    return text;
  }

  String _formatDecimalTextForDisplay(String text) {
    return text.replaceAll('.', NumberFormatConfig.instance.decimalSeparator);
  }

  /// recipientList와 _addressControllerList 동기화
  void syncAddressControllersWithRecipientList() {
    final recipientListLength = _viewModel.recipientList.length;
    final currentControllerLength = _addressControllerList.length;

    // recipientList의 길이에 맞춰 _addressControllerList 조정
    if (recipientListLength > currentControllerLength) {
      // 부족한 만큼 추가
      for (int i = currentControllerLength; i < recipientListLength; i++) {
        _addAddressField();
      }
    } else if (recipientListLength < currentControllerLength) {
      // 초과하는 만큼 삭제
      for (int i = currentControllerLength - 1; i >= recipientListLength; i--) {
        _deleteAddressField(i);
      }
    }

    for (int i = 0; i < recipientListLength; i++) {
      if (i < _addressControllerList.length) {
        _addressControllerList[i].removeListener(_addressTextListenerList[i]);

        final address = _viewModel.recipientList[i].address;
        if (_addressControllerList[i].text != address) {
          _addressControllerList[i].text = address;
        }
      }
    }

    // 모든 리스너를 다시 추가 (빌드 완료 후)
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (int i = 0; i < recipientListLength && i < _addressControllerList.length; i++) {
        _addressControllerList[i].addListener(_addressTextListenerList[i]);
      }
    });

    if (_viewModel.currentIndex < recipientListLength) {
      _onAmountTextUpdate(_viewModel.amountInputText(_viewModel.currentIndex));
    }

    setState(() {});
  }
}

// 앱바 UTXO 모드 변환 버튼, 수량 입력란 하단 보조 버튼에 사용
class _SendOptionButton extends StatelessWidget {
  const _SendOptionButton({
    required this.label,
    required this.onPressed,
    this.iconPath,
    this.iconWidth,
    this.iconAlpha = 1.0,
    this.backgroundColor,
    this.textColor,
    this.padding,
    this.leading,
    this.isActive = true,
  });

  final String label;
  final Widget? leading;
  final bool isActive;
  final VoidCallback onPressed;
  final String? iconPath;
  final double? iconWidth;
  final double iconAlpha;
  final EdgeInsetsGeometry? padding;
  final Color? backgroundColor;
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final resolvedBackground = backgroundColor ?? colors.surfaceButton;
    final resolvedTextColor = textColor ?? colors.primaryText;
    return ShrinkAnimationButton(
      onPressed: onPressed,
      isActive: isActive,
      disabledColor: resolvedBackground,
      defaultColor: resolvedBackground,
      pressedOverlayColor: colors.surface,
      pressedOverlayOpacity: 0.8,
      borderRadius: 4.0,
      child: Container(
        padding: padding ?? const EdgeInsets.symmetric(horizontal: 12.0, vertical: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[leading!, CoconutLayout.spacing_100w],
            Text(label, style: CoconutTypography.body3_12_Number.setColor(resolvedTextColor)),
          ],
        ),
      ),
    );
  }
}

class FinalButtonMessage {
  final Color textColor;
  final String message;

  FinalButtonMessage({required this.textColor, required this.message});
}
