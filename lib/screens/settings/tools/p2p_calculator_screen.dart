import 'package:coconut_wallet/constants/consensus_constants.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'dart:io';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/constants/lottie_path.dart';
import 'dart:math' as math;
import 'dart:ui' as ui;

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
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/extensions/int_extensions.dart';
import 'package:coconut_wallet/extensions/string_extensions.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/view_model/utility/p2p_calculator_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/screens/home/wallet_add/wallet_add_screen.dart';
import 'package:coconut_wallet/screens/send/select_wallet_bottom_sheet.dart';
import 'package:coconut_wallet/screens/settings/fiat_bottom_sheet.dart';
import 'package:coconut_wallet/utils/balance_format_util.dart';
import 'package:coconut_wallet/utils/clipboard_copy_util.dart';
import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/utils/numeric_input_formatters.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/common/buttons/coconut_icon_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/common/effects/ripple_effect.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoTextField;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/svg.dart';
import 'package:lottie/lottie.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

class P2PCalculatorScreen extends StatefulWidget {
  const P2PCalculatorScreen({super.key});

  @override
  State<P2PCalculatorScreen> createState() => _P2PCalculatorScreenState();
}

class _P2PCalculatorScreenState extends State<P2PCalculatorScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const double _maxBtc = 21000000;
  static const double _offlineBottomCardSwapThreshold = 0.4;
  final GlobalKey _shareButtonKey = GlobalKey();

  late P2PCalculatorViewModel _viewModel;

  late final TextEditingController _premiumController;
  late final TextEditingController _inputController;
  final TextEditingController _resultController = TextEditingController();
  final FocusNode _resultFocusNode = FocusNode();

  late final FocusNode _premiumFocusNode;
  late final FocusNode _premiumMirrorFocusNode;
  late final FocusNode _inputFocusNode;
  late final FocusNode _inputMirrorFocusNode; // 오프라인 상단 더미 카드용

  bool _isUpdatingController = false; // 무한 루프 방지 플래그

  final GlobalKey _billCaptureKey = GlobalKey(); // 거래 계산서 캡처용

  late final AnimationController _lottieController;
  late final AnimationController _flipController;
  late final ScrollController _scrollController;
  int _runningAutoScrolls = 0;
  double _keyboardInset = 0;
  @override
  void initState() {
    super.initState();
    _premiumController = TextEditingController(text: _formatLocaleDecimalText('1.0'));
    _inputController = TextEditingController();
    _scrollController = ScrollController();

    _premiumFocusNode = FocusNode();
    _premiumMirrorFocusNode = FocusNode(debugLabel: 'offline_premium_mirror')..canRequestFocus = false;
    _inputFocusNode = FocusNode();
    _inputMirrorFocusNode = FocusNode(debugLabel: 'offline_input_mirror');

    _premiumFocusNode.addListener(_onPremiumFocusChanged);
    _inputFocusNode.addListener(_onInputFocusChanged);
    WidgetsBinding.instance.addObserver(this);

    _lottieController = AnimationController(vsync: this);
    _flipController = AnimationController(vsync: this, duration: const Duration(milliseconds: 500));
    _flipController.addListener(_onFlipChanged);
  }

  void _resetCalculator() {
    _clearInputFields();
    _viewModel.resetInput();
  }

  void _clearInputFields() {
    _isUpdatingController = true;
    _inputController.clear();
    _resultController.clear();
    _premiumController.text = _formatLocaleDecimalText('1.0');
    _isUpdatingController = false;
  }

  @override
  void dispose() {
    _lottieController.dispose();
    _flipController.removeListener(_onFlipChanged);
    _flipController.dispose();
    _premiumController.dispose();
    _inputController.dispose();
    _resultController.dispose();
    _resultFocusNode.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _premiumFocusNode.removeListener(_onPremiumFocusChanged);
    _inputFocusNode.removeListener(_onInputFocusChanged);
    _premiumFocusNode.dispose();
    _premiumMirrorFocusNode.dispose();
    _inputFocusNode.dispose();
    _inputMirrorFocusNode.dispose();
    super.dispose();
  }

  void _onFlipChanged() {
    if (!mounted) return;
    setState(() {});
  }

  // 키보드가 올라온 뒤 본문을 맨 아래로 내린다.
  void _scrollToBottomAfterKeyboard() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future.delayed(const Duration(milliseconds: 600));
      if (!mounted || !_scrollController.hasClients) return;
      _runningAutoScrolls++;
      try {
        await _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      } finally {
        _runningAutoScrolls--;
      }
    });
  }

  // 키보드가 닫히기 시작하면(포커스를 잃거나 안드로이드 뒤로 가기) 내려가던 자동 스크롤을 멈춘다.
  // 멈추지 않으면 키보드가 열렸을 때의 맨 아래까지 내려가 본문 아래에 빈 곳이 보인다.
  @override
  void didChangeMetrics() {
    final keyboardInset = View.of(context).viewInsets.bottom;
    if (keyboardInset < _keyboardInset && _runningAutoScrolls > 0 && _scrollController.hasClients) {
      _scrollController.jumpTo(_scrollController.offset);
    }
    _keyboardInset = keyboardInset;
  }

  void _onPremiumFocusChanged() {
    if (_premiumFocusNode.hasFocus) {
      _scrollToBottomAfterKeyboard();
    } else {
      _formatPremiumOnFocusLost();
    }
    setState(() {});
  }

  void _onInputFocusChanged() {
    if (_inputFocusNode.hasFocus && _viewModel.isOfflineMode) {
      _scrollToBottomAfterKeyboard();
    }
    if (_viewModel.inputAssetType == InputAssetType.btc && !_viewModel.currentUnit.isBasedOnSatoshi) {
      final currentInput = _viewModel.inputAmount;
      if (currentInput != null && currentInput > 0) {
        final formatted = _formatBtcAmountText(currentInput);

        if (_inputController.text != formatted) {
          _isUpdatingController = true;
          _inputController.value = TextEditingValue(
            text: formatted,
            selection: TextSelection.collapsed(offset: formatted.length),
          );
          _isUpdatingController = false;
        }
      }
    } else if (!_inputFocusNode.hasFocus && _viewModel.inputAssetType == InputAssetType.fiat) {
      _stripTrailingZeroDecimalOnFocusLost();
    }
    setState(() {});
  }

  String _formatBtcAmountText(int sats) =>
      _inputFocusNode.hasFocus ? BalanceFormatUtil.formatSatoshiToBtcInputText(sats) : _viewModel.formatBtc(sats);

  /// 소수점 구분자 뒤 소수부가 비어있거나 전부 0이면(예: "50.", "50.0", "50.00")
  /// 포커스 아웃 시 소수점 이하를 통째로 제거한다.
  void _stripTrailingZeroDecimalOnFocusLost() {
    final decimalSeparator = NumberFormatConfig.instance.decimalSeparator;
    final text = _inputController.text;
    final sepIndex = text.indexOf(decimalSeparator);
    if (sepIndex == -1) return;

    final decimalPart = text.substring(sepIndex + decimalSeparator.length);
    if (decimalPart.isNotEmpty && (int.tryParse(decimalPart) ?? -1) != 0) {
      return;
    }

    final trimmed = text.substring(0, sepIndex);
    _isUpdatingController = true;
    _inputController.value = TextEditingValue(
      text: trimmed,
      selection: TextSelection.collapsed(offset: trimmed.length),
    );
    _isUpdatingController = false;
  }

  void _formatPremiumOnFocusLost() {
    var text = _normalizeLocaleDecimalText(_premiumController.text);

    if (text.isEmpty) {
      text = '0';
    } else if (text.endsWith('.')) {
      text = '${text}0';
    } else if (!text.contains('.')) {
      text = '$text.0';
    }

    _premiumController.text = _formatLocaleDecimalText(text);
    _viewModel.setPremiumRate(double.tryParse(text) ?? 0);
  }

  void _handlePremiumInputChanged(String value) {
    _viewModel.setPremiumRate(value.toDoubleSafe() ?? 0);
    _updateResultOnPremiumChange();
  }

  /// 현재 입력 필드가 소수점 입력을 허용해야 하는지 여부
  /// - fiat: 통화의 소수 자리수(decimalDigits)가 0보다 클 때 (예: USD, EUR)
  /// - btc: sats/BIP-177 기반이 아닌 BTC 단위일 때
  bool get _amountInputAllowsDecimal {
    if (_viewModel.inputAssetType == InputAssetType.fiat) {
      return _viewModel.fiatCode.decimalDigits > 0;
    }
    return !_viewModel.currentUnit.isBasedOnSatoshi;
  }

  List<TextInputFormatter> _amountInputFormatters() {
    if (_viewModel.inputAssetType == InputAssetType.fiat) {
      return [FiatAmountInputFormatter(decimalPlaces: _viewModel.fiatCode.decimalDigits)];
    }
    if (!_viewModel.currentUnit.isBasedOnSatoshi) {
      return [const BtcAmountInputFormatter()];
    }
    // sats·BIP-177: develop과 같은 digitsOnly. develop의 SatoshiAmountInputFormatter는 숫자가 없는 입력을 그대로
    // 돌려줘 빈 칸에 기호가 남고, 쉼표 소수점 설정에서 커서가 앞으로 튄다.
    return [FilteringTextInputFormatter.digitsOnly];
  }

  void _handleAmountInputChanged(String value) {
    if (_isUpdatingController) return; // 무한 루프 방지

    final String sanitized;
    if (_amountInputAllowsDecimal) {
      sanitized = _sanitizeInput(value);
    } else {
      // 소수 0자리 통화 칸은 '1000.0'처럼 소수점·부호·지수가 섞인 입력을 거부한다(숫자만 남기면 10000으로 커진다).
      // sats·BIP-177 칸은 develop처럼 형식기(digitsOnly)가 먼저 숫자만 남겨서 여기서 거부되지 않는다('1000.0' → 10,000).
      final digits = _strictIntegerDigits(value);
      if (digits == null) return;
      sanitized = digits;
    }

    if (sanitized.isEmpty) {
      _viewModel.setInputAmount(null);
      if (!_isUpdatingController) {
        _isUpdatingController = true;
        _inputController.clear();
        _isUpdatingController = false;
      }
      setState(() {});
      return;
    }

    final shouldUpdateController = value != _inputController.text;

    if (_viewModel.inputAssetType == InputAssetType.fiat) {
      _processFiatInput(sanitized, shouldUpdateController: shouldUpdateController);
    } else if (_viewModel.currentUnit.isBasedOnSatoshi) {
      _processSatsInput(sanitized);
    } else {
      _processBtcInput(sanitized, shouldUpdateController: shouldUpdateController);
    }

    setState(() {});
  }

  bool get _resultIsFiat => _viewModel.inputAssetType == InputAssetType.btc;

  void _handleResultInputChanged(String value) {
    final decimal = _resultIsFiat ? _viewModel.fiatCode.decimalDigits > 0 : !_viewModel.currentUnit.isBasedOnSatoshi;
    final sanitized = decimal ? _sanitizeInput(value) : _strictIntegerDigits(value);
    if (sanitized == null) return;
    if (sanitized.isEmpty) {
      _viewModel.setResultAmount(null);
      _isUpdatingController = true;
      _inputController.clear();
      _isUpdatingController = false;
    } else {
      var amount =
          _resultIsFiat
              ? _parseFiatTextToMinorUnits(sanitized)
              : _viewModel.currentUnit.isBasedOnSatoshi
              ? int.tryParse(sanitized) ?? 0
              : BalanceFormatUtil.parseAmountTextToSats(
                    currentUnit: _viewModel.currentUnit,
                    inputText: _formatLocaleDecimalText(sanitized),
                  ) ??
                  0;
      if (!_resultIsFiat) amount = amount.clamp(0, kMaxSupplySats).toInt();
      final inverse = _viewModel.calculateInputFromResult(amount);
      if (inverse == null) return;
      if (_resultIsFiat && inverse > kMaxSupplySats) {
        amount = _viewModel.calculateFiatFromSats(kMaxSupplySats);
      }
      _viewModel.setResultAmount(amount);
      _updateControllerWithResult(_viewModel.inputAmount!);
    }
    setState(() {});
  }

  double _amountFieldWidth(BuildContext context, String text, String placeholder, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text.isEmpty ? placeholder : text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = math.max(48.0, painter.width.ceilToDouble() + 4);
    painter.dispose();
    return width;
  }

  void _processFiatInput(String sanitized, {required bool shouldUpdateController}) {
    final fiatCode = _viewModel.fiatCode;
    var fiatText = filterNumericInput(sanitized, decimalPlaces: fiatCode.decimalDigits);
    var minorUnits = _parseFiatTextToMinorUnits(fiatText);

    if (_viewModel.btcPrice != null && _viewModel.btcPrice! > 0) {
      final minorUnitsPrice = _viewModel.btcPrice! * fiatCode.minorUnitsPerWhole;
      final btcFromFiat = minorUnits / minorUnitsPrice;
      if (btcFromFiat > _maxBtc) {
        minorUnits = (_maxBtc * minorUnitsPrice).round();
        fiatText = (minorUnits / fiatCode.minorUnitsPerWhole).toStringAsFixed(fiatCode.decimalDigits);
      }
    }

    // 정수 통화도 FiatAmountInputFormatter가 그룹과 selection/composing을 만든다.
    // 표시가 같으면 컨트롤러를 다시 쓰지 않는다. 소수 통화는 퀵 애드처럼 문자열이 다를 때만 갱신한다.
    final formatted = _formatFiatInputText(fiatText);
    final updateDisplay = fiatCode.decimalDigits == 0 ? formatted != _inputController.text : shouldUpdateController;
    if (updateDisplay) {
      _isUpdatingController = true;
      _inputController.value = TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
      _isUpdatingController = false;
    }

    _viewModel.setInputAmount(minorUnits);
  }

  /// fiatText(예: "50.25", 항상 '.'을 소수점으로 쓰는 canonical 포맷)를 통화 최소단위(minor unit, 예: cent) 정수로 변환
  /// - fiatText는 이미 filterNumericInput 등을 거쳐 로케일 구분자가 없는 canonical 포맷이므로
  ///   toDoubleSafe()(로케일 구분자 기준 정규화)를 쓰면 '.'이 그룹 구분자로 오인되어(es/de 등) 값이 왜곡된다.
  int _parseFiatTextToMinorUnits(String fiatText) {
    if (fiatText.isEmpty || fiatText == '.') return 0;
    final value = double.tryParse(fiatText) ?? 0;
    return (value * _viewModel.fiatCode.minorUnitsPerWhole).round();
  }

  String _formatFiatInputText(String fiatText) {
    final decimalDigits = _viewModel.fiatCode.decimalDigits;
    final displayText = _formatLocaleDecimalText(_stripTrailingZeroDecimal(fiatText));
    return FiatAmountInputFormatter(decimalPlaces: decimalDigits)
        .formatEditUpdate(
          const TextEditingValue(),
          TextEditingValue(text: displayText, selection: TextSelection.collapsed(offset: displayText.length)),
        )
        .text;
  }

  /// 소수부가 전부 0이면(예: "10.00") 소수점 이하를 제거해 "10"으로 반환한다.
  /// _formatFiatInputText는 프로그래매틱 갱신(Quick Add 등)에서만 호출되므로, 타이핑 중인 값은 영향받지 않는다.
  String _stripTrailingZeroDecimal(String fiatText) {
    final dotIndex = fiatText.indexOf('.');
    if (dotIndex == -1) return fiatText;
    final decimalPart = fiatText.substring(dotIndex + 1);
    if (decimalPart.isEmpty || (int.tryParse(decimalPart) ?? 0) == 0) {
      return fiatText.substring(0, dotIndex);
    }
    return fiatText;
  }

  /// [_viewModel.formatFiatResult]의 결과(로케일 포맷, 예: "50,00")에서 소수부가 전부 0이면
  /// 소수점 이하를 제거한다. 결과/명세서(bill) 등 표시 전용 용도로만 사용한다.
  String _formatFiatResultForDisplay(int fiatMinorUnits) {
    final formatted = _viewModel.formatFiatResult(fiatMinorUnits);
    final decimalSep = NumberFormatConfig.instance.decimalSeparator;
    final sepIndex = formatted.indexOf(decimalSep);
    if (sepIndex == -1) return formatted;

    final decimalPart = formatted.substring(sepIndex + decimalSep.length);
    if (decimalPart.isNotEmpty && (int.tryParse(decimalPart) ?? -1) == 0) {
      return formatted.substring(0, sepIndex);
    }
    return formatted;
  }

  void _processBtcInput(String sanitized, {required bool shouldUpdateController}) {
    var btcText = filterNumericInput(sanitized, decimalPlaces: 8);
    var sats =
        BalanceFormatUtil.parseAmountTextToSats(
          currentUnit: _viewModel.currentUnit,
          inputText: _formatLocaleDecimalText(btcText),
        ) ??
        0;

    if (sats > kMaxSupplySats) {
      sats = kMaxSupplySats;
      btcText = _maxBtc.toInt().toString();
    }

    if (shouldUpdateController) {
      final formatted = _formatBtcInputText(btcText);
      _isUpdatingController = true;
      _inputController.value = TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
      _isUpdatingController = false;
    }

    _viewModel.setInputAmount(sats);
  }

  String _formatBtcInputText(String btcText) {
    final displayText = _formatLocaleDecimalText(btcText);
    return const BtcAmountInputFormatter()
        .formatEditUpdate(
          const TextEditingValue(),
          TextEditingValue(text: displayText, selection: TextSelection.collapsed(offset: displayText.length)),
        )
        .text;
  }

  void _processSatsInput(String sanitized) {
    var sats = sanitized.toIntSafe() ?? 0;

    if (sats > kMaxSupplySats) {
      sats = kMaxSupplySats;
    }

    _viewModel.setInputAmount(sats);

    final formatted = sats.toThousandsSeparatedString();
    if (_inputController.text == formatted) return;
    _isUpdatingController = true;
    _inputController.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
    _isUpdatingController = false;
  }

  void _updateResultOnPremiumChange() {
    setState(() {});
  }

  Future<void> _captureAndShareBill() async {
    try {
      final RenderRepaintBoundary boundary =
          _billCaptureKey.currentContext!.findRenderObject() as RenderRepaintBoundary;

      final ui.Image image = await boundary.toImage(pixelRatio: 3.0);
      final ByteData? byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      final Uint8List pngBytes = byteData!.buffer.asUint8List();

      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/transaction_bill.png');
      await file.writeAsBytes(pngBytes);

      // 버튼 위치 계산
      final box = _shareButtonKey.currentContext?.findRenderObject() as RenderBox?;
      final Rect sharePositionOrigin =
          box != null ? box.localToGlobal(Offset.zero) & box.size : const Rect.fromLTWH(0, 400, 300, 50); // fallback

      AppGuard.disablePrivacyScreen();
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: t.utility.p2p_calculator.transaction_bill,
          sharePositionOrigin: sharePositionOrigin,
        ),
      );
    } catch (e, stack) {
      debugPrint('Failed to capture and share: $e');
      debugPrint('Stack: $stack');
    } finally {
      AppGuard.enablePrivacyScreen();
    }
  }

  void _onSendButtonPressed(int satsAmount) {
    final walletLength = _viewModel.wallets.length;
    switch (walletLength) {
      case 0:
        {
          showDialog(
            context: context,
            builder: (BuildContext context) {
              return CoconutPopup(
                languageCode: context.read<PreferenceProvider>().language,
                title: t.utility.p2p_calculator.no_wallet,
                description: t.utility.p2p_calculator.no_wallet_description,
                onTapRight: _returnToHomeAndAddWallet,
                onTapLeft: () {
                  Navigator.of(context).pop();
                },
                rightButtonText: t.utility.p2p_calculator.add_wallet,
                leftButtonText: t.cancel,
              );
            },
          );
          break;
        }
      case 1:
        {
          final walletId = _viewModel.wallets[0].id;
          Navigator.pushNamed(
            context,
            AppRouteNames.send,
            arguments: SendRouteArgs(
              id: walletId,
              sendEntryPoint: SendEntryPoint.home,
              transactionDraftId: null,
              initialSatsFromP2P: satsAmount,
            ),
          );
          break;
        }

      default:
        {
          SelectWalletBottomSheet.show(
            context: context,
            screenName: AnalyticsScreenNames.p2pCalculatorSelectWalletSheet,
            child: P2PSelectWalletBottomSheet(
              showOnlyMfpWallets: false,

              currentUnit: _viewModel.currentUnit,
              onWalletSelected: (walletId) {
                debugPrint('satsAmount: $satsAmount');

                Navigator.pop(context);
                Navigator.pushNamed(
                  context,
                  AppRouteNames.send,
                  arguments: SendRouteArgs(
                    id: walletId,
                    sendEntryPoint: SendEntryPoint.home,
                    transactionDraftId: null,
                    initialSatsFromP2P: satsAmount,
                  ),
                );
              },
            ),
          );
          break;
        }
    }
  }

  Future<void> _returnToHomeAndAddWallet() async {
    final navigator = Navigator.of(context);
    navigator.pop();
    navigator.popUntil((route) => route.isFirst);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!navigator.mounted) return;
    await WalletAddScreen.openByWalletCount(navigator.context);
  }

  void _changeInputAsset() {
    final currentInput = _viewModel.inputAmount;

    // 입력값이 있으면 계산 결과를 새로운 입력으로 설정
    if (currentInput != null && currentInput > 0) {
      final calculatedResult = _viewModel.calculate(currentInput);

      // 입력 타입 토글
      _viewModel.toggleInputAssetType();

      // 계산된 결과를 새로운 입력으로 설정
      _viewModel.setInputAmount(calculatedResult);
      // 컨트롤러 업데이트
      _updateControllerWithResult(calculatedResult);
    } else {
      // 입력값이 없으면 그냥 토글만
      _viewModel.toggleInputAssetType();
      _inputController.clear();
      _inputFocusNode.unfocus();
    }

    setState(() {});
  }

  /// BTC/Sats 단위 토글 시 입력 컨트롤러 업데이트
  void _onBtcUnitToggle() {
    final currentInput = _viewModel.inputAmount;
    final prevIsBasedOnSatoshi = _viewModel.currentUnit.isBasedOnSatoshi;
    FocusScope.of(context).unfocus();
    // 단위 토글
    _viewModel.cycleBtcUnit();

    // 입력값이 있으면 컨트롤러를 새 단위로 재포맷
    if (currentInput != null && currentInput > 0 && _viewModel.inputAssetType == InputAssetType.btc) {
      _isUpdatingController = true;

      if (prevIsBasedOnSatoshi && !_viewModel.currentUnit.isBasedOnSatoshi) {
        final formatted = _formatBtcAmountText(currentInput);
        _inputController.value = TextEditingValue(
          text: formatted,
          selection: TextSelection.collapsed(offset: formatted.length),
        );
      } else if (!prevIsBasedOnSatoshi && _viewModel.currentUnit.isBasedOnSatoshi) {
        // BTC → Sats 전환
        final formatted = currentInput.toThousandsSeparatedString();
        _inputController.value = TextEditingValue(
          text: formatted,
          selection: TextSelection.collapsed(offset: formatted.length),
        );
      }

      _isUpdatingController = false;
    } else {
      // 입력값이 없으면 focus 해제하여 placeholder가 보이도록
      _inputFocusNode.unfocus();
    }

    setState(() {});
  }

  /// 토글 후 컨트롤러를 결과값으로 업데이트
  void _updateControllerWithResult(int result) {
    _isUpdatingController = true;

    if (_viewModel.inputAssetType == InputAssetType.fiat) {
      // BTC → Fiat로 전환: result는 통화 최소단위(minor unit) 정수
      final formatted = _formatFiatResultForDisplay(result);
      _inputController.value = TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
    } else {
      // Fiat → BTC로 전환
      if (_viewModel.currentUnit.isBasedOnSatoshi) {
        // Sats 단위: 정수 포맷
        final formatted = result.toThousandsSeparatedString();
        _inputController.value = TextEditingValue(
          text: formatted,
          selection: TextSelection.collapsed(offset: formatted.length),
        );
      } else {
        final formatted = _formatBtcAmountText(result);
        _inputController.value = TextEditingValue(
          text: formatted,
          selection: TextSelection.collapsed(offset: formatted.length),
        );
      }
    }

    _isUpdatingController = false;
  }

  /// 소수 입력만 정규화한다. 정수 필드의 소수점·부호·지수는 [_strictIntegerDigits]가 거부한다.
  String _sanitizeInput(String value) {
    final normalizedValue = normalizeNumTextForNumParsing(value);
    final buffer = StringBuffer();
    bool dotSeen = false;
    for (final ch in normalizedValue.split('')) {
      if (ch == '.' && !dotSeen) {
        buffer.write('.');
        dotSeen = true;
      } else if (RegExp(r'[0-9]').hasMatch(ch)) {
        buffer.write(ch);
      }
    }
    return buffer.toString();
  }

  /// 그룹 구분자만 제거한 정수면 그 숫자열을 반환한다. 소수점, 부호, 지수, 깨진 그룹은 null이다.
  String? _strictIntegerDigits(String value) {
    final grouping = NumberFormatConfig.instance.groupingSeparator;
    final decimal = NumberFormatConfig.instance.decimalSeparator;
    if (value.contains(decimal)) return null;
    final alternate = decimal == '.' ? ',' : '.';
    if (grouping != alternate && value.contains(alternate)) return null;
    if (value.contains(grouping)) {
      final grouped = RegExp('^[0-9]{1,3}(?:${RegExp.escape(grouping)}[0-9]{3})*\$');
      if (!grouped.hasMatch(value)) return null;
    }
    final digits = value.replaceAll(grouping, '');
    if (!RegExp(r'^[0-9]*$').hasMatch(digits)) return null;
    return digits;
  }

  String formatResultAmount(int result) {
    if (_viewModel.inputAssetType == InputAssetType.fiat) {
      return _viewModel.formatSatsResult(result);
    } else {
      return _formatFiatResultForDisplay(result);
    }
  }

  String _formatLocaleDecimalText(String text) {
    return text.replaceAll('.', NumberFormatConfig.instance.decimalSeparator);
  }

  /// 로케일 포맷 텍스트를 canonical 포맷('.' 소수점, 구분자 없음)으로 정규화한다.
  /// grouping separator 제거 후 decimal separator를 '.'으로 변환하므로
  /// 모든 preset(swiss의 ’, frenchSpace의 공백 포함)에서 안전하다.
  String _normalizeLocaleDecimalText(String text) {
    return normalizeNumTextForNumParsing(text);
  }

  double _parsePremiumRate() {
    return _premiumController.text.toDoubleSafe() ?? 0;
  }

  String _formatPremiumAmount(double amount) {
    // 소수 3자리 통화(KWD·BHD)는 3자리까지 보인다(괄호 안 sats와 같은 금액). 0·2자리 통화는 지금처럼 2자리(A-C1)
    final fixedText = amount.toStringAsFixed(math.max(2, _viewModel.fiatCode.decimalDigits));
    final parts = fixedText.split('.');
    final integerText = (parts[0].toIntSafe() ?? 0).toThousandsSeparatedString();
    final decimalText = parts.length > 1 ? parts[1] : '';

    if (decimalText.replaceAll('0', '').isEmpty) {
      return integerText;
    }

    return '$integerText${NumberFormatConfig.instance.decimalSeparator}$decimalText';
  }

  void _onShowTransactionBill() {
    if (!_viewModel.isNetworkOn) {
      CoconutToast.showToast(context: context, text: t.errors.network_error, isVisibleIcon: true);
      return;
    }
    final input = _viewModel.inputAmount;
    if (input == null || input == 0) {
      CoconutToast.showToast(
        context: context,
        text: t.utility.p2p_calculator.enter_amount_first,
        iconPath: CommonStateIconPath.triangleWarning,
        level: CoconutToastLevel.warning,
        isVisibleIcon: true,
      );
      return;
    }

    final int result = _viewModel.resultAmount ?? _viewModel.calculate(input);
    final billCreatedAtString = _formatBillDateTime(DateTime.now());
    final priceAt = _viewModel.btcPriceAt;
    final priceSourceStr =
        priceAt == null
            ? _viewModel.priceSourceName
            : '${_viewModel.priceSourceName} · ${_formatBillDateTime(priceAt)}';

    final btcPriceStr = _viewModel.btcPrice?.toThousandsSeparatedString() ?? '-';
    final fiatAmountStr =
        _viewModel.inputAssetType == InputAssetType.fiat
            ? _formatFiatResultForDisplay(input)
            : _formatFiatResultForDisplay(result);
    final btcAmountStr =
        _viewModel.inputAssetType == InputAssetType.fiat
            ? _viewModel.formatSatsResult(result)
            : _viewModel.formatSatsResult(input);
    final premiumRateValueStr = _formatLocaleDecimalText(_premiumController.text);
    final premiumRateStr = '$premiumRateValueStr%';

    final premiumRate = _parsePremiumRate();
    // input/result는 통화 최소단위(minor unit) 정수이므로, whole unit(달러/원 등)으로 환산한 뒤 프리미엄을 계산한다.
    final fiatMinorUnitsAmount = _viewModel.inputAssetType == InputAssetType.fiat ? input : result;
    final fiatWholeUnitsAmount = fiatMinorUnitsAmount / _viewModel.fiatCode.minorUnitsPerWhole;
    final double premiumAmount = fiatWholeUnitsAmount * premiumRate / 100;

    // premiumAmount를 BTC 가격으로 변환하여 sats로 표시
    final btcPrice = _viewModel.btcPrice ?? 0;
    final premiumSats = btcPrice > 0 ? ((premiumAmount / btcPrice) * 100000000).round() : 0;

    final premiumAmountStr = _formatPremiumAmount(premiumAmount);
    final premiumSatsStr = premiumSats.toThousandsSeparatedString();

    vibrateLight();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        // 계산서 글자는 1.2배까지만 키운다(거래 카드·M37 팝업·M20과 같은 규칙, A-C2): 큰 글자에서 계산서가 화면을 넘지 않게
        return MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.2,
          child: Center(
            child: Material(
              color: Colors.transparent,
              child: Container(
                width: MediaQuery.of(context).size.width,
                padding: const EdgeInsets.all(8),
                margin: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: context.coconutColors.popupBackground,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Stack(
                  children: [
                    // 1.2배 상한에서도 작은 화면(320×568 등)에서는 계산서가 화면보다 길 수 있어 그때는 내용만 스크롤한다(A-C2)
                    SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          RepaintBoundary(
                            key: _billCaptureKey,
                            child: Container(
                              color: context.coconutColors.popupBackground,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  CoconutLayout.spacing_1000h,
                                  Align(
                                    alignment: Alignment.center,
                                    child: Text(
                                      t.utility.p2p_calculator.transaction_bill,
                                      style: CoconutTypography.heading3_21_Bold,
                                    ),
                                  ),
                                  CoconutLayout.spacing_900h,
                                  // 입력값
                                  _buildBillRow(
                                    _viewModel.inputAssetType == InputAssetType.fiat
                                        ? _viewModel.fiatCode.code
                                        : _viewModel.currentUnit.symbol,
                                    _viewModel.inputAssetType == InputAssetType.fiat
                                        ? _formatFiatResultForDisplay(input)
                                        : _viewModel.formatSatsResult(input),
                                    canCopy: true,
                                  ),
                                  const SizedBox(height: 8),
                                  // 결과값
                                  _buildBillRow(
                                    _viewModel.inputAssetType == InputAssetType.fiat
                                        ? _viewModel.currentUnit.symbol
                                        : _viewModel.fiatCode.code,
                                    _viewModel.inputAssetType == InputAssetType.fiat
                                        ? _viewModel.formatSatsResult(result)
                                        : _formatFiatResultForDisplay(result),
                                    canCopy: true,
                                  ),
                                  const SizedBox(height: 24),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 15),
                                    child: Divider(color: context.coconutColors.primaryText.withAlpha(50), height: 1),
                                  ),
                                  const SizedBox(height: 24),
                                  _buildBillRow(
                                    t.utility.p2p_calculator.bill_created_at,
                                    billCreatedAtString,
                                    valueLineHeight: 1.0,
                                  ),
                                  const SizedBox(height: 20),
                                  _buildBillRow(
                                    t.utility.p2p_calculator.reference_price,
                                    '${_viewModel.fiatCode.symbol} ${_viewModel.btcPrice?.toThousandsSeparatedString() ?? '-'} / BTC',
                                  ),
                                  const SizedBox(height: 2),
                                  _buildBillSubLine(priceSourceStr),
                                  const SizedBox(height: 20),
                                  _buildBillRow(
                                    t.utility.p2p_calculator.transaction_premium,
                                    '$premiumRateValueStr %',
                                    valueLineHeight: 1.0,
                                  ),
                                  const SizedBox(height: 2),
                                  _buildBillSubLine(
                                    '${_viewModel.fiatCode.symbol} $premiumAmountStr ($premiumSatsStr sats)',
                                  ),
                                  CoconutLayout.spacing_800h,
                                ],
                              ),
                            ),
                          ),
                          _buildBillActions(
                            btcPriceStr,
                            priceSourceStr,
                            fiatAmountStr,
                            btcAmountStr,
                            billCreatedAtString,
                            premiumRateStr,
                            premiumAmountStr,
                            premiumSatsStr,
                            _viewModel.inputAssetType == InputAssetType.fiat ? result : input,
                          ),
                          CoconutLayout.spacing_500h,
                        ],
                      ),
                    ),
                    // 시트 머리: 닫기 버튼은 위에 고정하고, 내용은 머리 아래로 지나가게 머리 자리를 시트 색으로 덮는다.
                    // 머리 높이는 계산서 위 빈 여백(spacing_1000h)과 같아 내리기 전 모습은 그대로다
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: ColoredBox(
                        key: const Key('p2p-bill-close-header'),
                        color: context.coconutColors.popupBackground,
                        child: CoconutLayout.spacing_1000h,
                      ),
                    ),
                    Positioned(
                      top: 0,
                      left: 0,
                      child: IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        // 화면 읽기에 "닫기"로 읽힌다
                        tooltip: t.close,
                        color: context.coconutColors.primaryText,
                        icon: SvgPicture.asset(
                          CommonActionIconPath.close,
                          colorFilter: ColorFilter.mode(context.coconutColors.primaryText, BlendMode.srcIn),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  String _formatBillDateTime(DateTime dateTime) {
    String twoDigits(int value) => value.toString().padLeft(2, '0');
    return '${dateTime.year.toString().substring(2)}-${twoDigits(dateTime.month)}-${twoDigits(dateTime.day)} '
        '${twoDigits(dateTime.hour)}:${twoDigits(dateTime.minute)}:${twoDigits(dateTime.second)}';
  }

  Widget _buildBillSubLine(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          // 출처·시각이 남은 폭보다 길면 오른쪽 끝선에 맞춰 줄을 바꾼다(A-C2)
          Flexible(
            child: Text(
              text,
              textAlign: TextAlign.end,
              style: CoconutTypography.body3_12_Number.copyWith(color: context.coconutColors.mutedText),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBillRow(String label, String value, {bool canCopy = false, double valueLineHeight = 1.4}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              label,
              style: CoconutTypography.body3_12.copyWith(
                height: 1.0,
                letterSpacing: -0.12,
                fontWeight: FontWeight.w500,
                color: context.coconutColors.secondaryText,
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (canCopy)
            _CopyableText(value: value)
          else
            Flexible(
              child: Text(
                value,
                textAlign: TextAlign.right,
                style: CoconutTypography.body2_14_Number.copyWith(
                  color: context.coconutColors.primaryText,
                  height: valueLineHeight,
                  letterSpacing: -0.28,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBillActions(
    String btcPriceStr,
    String priceSourceStr,
    String fiatAmountStr,
    String btcAmountStr,
    String billCreatedAt,
    String premiumRateStr,
    String premiumAmountStr,
    String premiumSatsStr,
    int satsAmount,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Column(
        children: [
          CoconutUnderlinedButton(
            text: t.utility.p2p_calculator.copy_all,
            textStyle: CoconutTypography.body3_12.setColor(context.coconutColors.primaryText),
            onTap: () async {
              final textToCopy = _viewModel.generateTransactionBill(
                btcPriceStr,
                priceSourceStr,
                fiatAmountStr,
                btcAmountStr,
                billCreatedAt,
                premiumRateStr,
                premiumAmountStr,
                premiumSatsStr,
              );
              await ClipboardCopyUtil.copyWithToast(context, text: textToCopy);
            },
          ),
          CoconutLayout.spacing_200h,
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Expanded(
                child: ShrinkAnimationButton(
                  borderRadius: 8,
                  pressedOverlayColor: context.coconutColors.surfacePressOverlay,
                  onPressed: () {
                    _onSendButtonPressed(satsAmount);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SvgPicture.asset(
                          FeatureTransactionIconPath.sendPlane,
                          colorFilter: ColorFilter.mode(context.coconutColors.iconPrimary, BlendMode.srcIn),
                          width: 16,
                          height: 16,
                        ),
                        CoconutLayout.spacing_200w,
                        Text(
                          t.utility.p2p_calculator.send,
                          style: CoconutTypography.body3_12.setColor(context.coconutColors.primaryText),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              CoconutLayout.spacing_300w,
              Expanded(
                child: ShrinkAnimationButton(
                  borderRadius: 8,
                  pressedOverlayColor: context.coconutColors.surfacePressOverlay,
                  onPressed: () {
                    _captureAndShareBill();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SvgPicture.asset(
                          CommonActionIconPath.export,
                          colorFilter: ColorFilter.mode(context.coconutColors.iconPrimary, BlendMode.srcIn),
                          width: 16,
                          height: 16,
                        ),
                        CoconutLayout.spacing_200w,
                        Text(
                          t.utility.p2p_calculator.share,
                          style: CoconutTypography.body3_12.setColor(context.coconutColors.primaryText),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final usableHeight = mediaQuery.size.height - mediaQuery.padding.top - mediaQuery.padding.bottom - 56;

    return ChangeNotifierProvider<P2PCalculatorViewModel>(
      create:
          (context) => P2PCalculatorViewModel(
            context.read<PreferenceProvider>(),
            context.read<ConnectivityProvider>(),
            context.read<PriceProvider>(),
            context.read<WalletProvider>(),
          ),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusScope.of(context).unfocus(),
        child: Scaffold(
          resizeToAvoidBottomInset: true,
          backgroundColor: context.coconutColors.background,
          appBar: CoconutAppBar.build(
            context: context,
            title: t.utility.p2p_calculator.calculator,
            actionButtonList: [
              CoconutAppBarActionButton(
                onPressed: () {
                  _viewModel.toggleP2PMode();
                  if (_viewModel.isOfflineMode) {
                    _lottieController.forward();
                    _flipController.forward();
                  } else {
                    _lottieController.reverse();
                    _flipController.reverse();
                  }
                },
                icon: Lottie.asset(
                  SettingsLottiePath.onlineOfflineSwitch,
                  width: 24,
                  height: 24,
                  controller: _lottieController,
                  delegates: LottieDelegates(
                    values: [
                      ValueDelegate.colorFilter([
                        '**',
                      ], value: ColorFilter.mode(context.coconutColors.iconPrimary, BlendMode.srcATop)),
                    ],
                  ),
                  onLoaded: (composition) {
                    _lottieController.duration = composition.duration;
                  },
                ),
              ),
              CoconutAppBarActionButton(
                onPressed: _onShowTransactionBill,
                icon: SvgPicture.asset(
                  FeatureSettingsIconPath.handShake,
                  width: 24,
                  height: 24,
                  colorFilter: ColorFilter.mode(context.coconutColors.iconPrimary, BlendMode.srcIn),
                ),
              ),
            ],
            isBottom: true,
          ),
          body: Consumer<P2PCalculatorViewModel>(
            builder: (context, viewModel, child) {
              _viewModel = viewModel;
              if (!viewModel.isNetworkOn && _inputController.text.isNotEmpty) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _resetCalculator();
                });
              }
              return SizedBox(
                height: usableHeight,
                child: Stack(
                  children: [
                    // 상자 스크롤(SingleChildScrollView)은 내용을 다시 배치할 때 당겨진 위치를 끝으로 붙인다.
                    // 시세가 올 때마다 계산 결과가 바뀌므로 슬리버 스크롤로 당김을 유지한다.
                    CustomScrollView(
                      controller: _scrollController,
                      // 키보드가 닫혀 스크롤 범위가 줄면 상자 스크롤처럼 끝에 붙인다(앱 기본 physics에는 없다).
                      physics: const _KeepInRangeScrollPhysics(),
                      slivers: [
                        SliverToBoxAdapter(
                          child: Container(
                            width: MediaQuery.sizeOf(context).width,
                            padding: const EdgeInsets.symmetric(horizontal: 16.0),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CoconutLayout.spacing_400h,
                                AnimatedSize(
                                  duration: const Duration(milliseconds: 300),
                                  curve: Curves.easeInOut,
                                  alignment: Alignment.topCenter,
                                  child: SizedBox(
                                    height: viewModel.isOfflineMode ? 0 : null,
                                    child: _buildPriceHeader(isVisible: !viewModel.isOfflineMode),
                                  ),
                                ),
                                _buildCalculatorCards(viewModel, usableHeight),
                                CoconutLayout.spacing_2500h,
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    _buildKeyboardToolbar(),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildPriceHeader({bool isVisible = true, bool isFiatButtonVisible = true}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(child: _buildCurrentPriceWidget(isVisible)),
        if (_viewModel.isNetworkOn && isFiatButtonVisible)
          ShrinkAnimationButton(
            pressedOverlayColor: context.coconutColors.surfacePressOverlay,
            onPressed: () async {
              await FiatBottomSheet.show(
                context,
                screenName: AnalyticsScreenNames.p2pCalculatorFiatSheet,
                title: t.fiat_bottom_sheet.select_title,
                closeOnSelect: true,
                selectedValue: _viewModel.fiatCode,
                onSelected: (fiat) {
                  if (_viewModel.selectFiat(fiat)) _clearInputFields();
                },
              );
              _inputFocusNode.unfocus();
            },
            defaultColor: context.coconutColors.surface,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              constraints: const BoxConstraints(minWidth: 60),
              child: Center(
                child: Text(
                  _viewModel.fiatCode.name,
                  style: CoconutTypography.body2_14_Bold.copyWith(
                    color: context.coconutColors.primaryText,
                    height: 1.0,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildCurrentPriceWidget(bool isVisible) {
    if (!isVisible) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 8.0, bottom: 7.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.2)),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  Text(
                    '${t.utility.p2p_calculator.one_btc} = ',
                    style: CoconutTypography.body1_16_Number.setColor(context.coconutColors.primaryText),
                  ),
                  Text(
                    _viewModel.formattedOneBtcPrice,
                    style: CoconutTypography.body1_16_Number.setColor(context.coconutColors.primaryText),
                  ),
                ],
              ),
            ),
          ),
          _buildExchangePriceLabel(),
        ],
      ),
    );
  }

  Widget _buildExchangePriceLabel() {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      transitionBuilder: (child, animation) {
        final isOutgoing = animation.status == AnimationStatus.reverse;
        final slideAnimation = Tween<Offset>(
          begin: isOutgoing ? const Offset(0, -0.5) : const Offset(0, 0.5),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: animation, curve: Curves.easeInOut));
        return ClipRect(
          child: FadeTransition(opacity: animation, child: SlideTransition(position: slideAnimation, child: child)),
        );
      },
      layoutBuilder: (currentChild, previousChildren) {
        return Stack(
          alignment: Alignment.centerLeft,
          children: [...previousChildren, if (currentChild != null) currentChild],
        );
      },
      child:
          _viewModel.isBtcPriceAvailable
              ? Text(
                _getExchangeLabel(_viewModel.fiatCode),
                key: ValueKey('exchange_${_viewModel.fiatCode.name}'),
                style: CoconutTypography.body3_12.setColor(context.coconutColors.secondaryText),
              )
              : Text(
                t.utility.p2p_calculator.offline_price_unavailable,
                key: const ValueKey('offline'),
                style: CoconutTypography.body3_12.setColor(context.coconutColors.danger),
              ),
    );
  }

  String _getExchangeLabel(FiatCode fiatCode) {
    switch (fiatCode) {
      case FiatCode.KRW:
        return t.utility.p2p_calculator.upbit_price;
      case FiatCode.USD:
        return t.utility.p2p_calculator.binance_price;
      case FiatCode.JPY:
        return t.utility.p2p_calculator.bitflyer_price;
      case FiatCode.EUR:
        return t.utility.p2p_calculator.binance_price;
      default:
        return t.utility.p2p_calculator.coingecko_price;
    }
  }

  Widget _buildCalculatorCards(P2PCalculatorViewModel viewModel, double usableHeight) {
    final hasInput = viewModel.inputAmount != null && viewModel.inputAmount! > 0;
    final result = viewModel.resultAmount ?? 0;
    if (viewModel.isEditingResult && viewModel.inputAmount != null) {
      _updateControllerWithResult(viewModel.inputAmount!);
    }
    if (!_resultFocusNode.hasFocus || !viewModel.isEditingResult) {
      final text = viewModel.resultAmount == null ? '' : formatResultAmount(result);
      if (_resultController.text != text) {
        _resultController.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
      }
    }
    final placeholder = viewModel.getPlaceholder(isInputCard: true);
    final isOffline = viewModel.isOfflineMode;
    // 가격 조회가 불가능하면(오프라인 등) '-'로 표시
    final isResultActive = hasInput && viewModel.isBtcPriceAvailable;
    final resultText =
        !viewModel.isBtcPriceAvailable
            ? '-'
            : hasInput
            ? formatResultAmount(result)
            : viewModel.getPlaceholder(isInputCard: false);
    final expandedHeight = (usableHeight) / 2 - kToolbarHeight;
    final cardHeight = isOffline ? expandedHeight : 175.0;

    Widget frontCard = _buildInputCardWidget(
      controller: _inputController,
      focusNode: _inputFocusNode,
      placeholderText: placeholder,
      prefix: viewModel.inputCardPrefix,
      postfix: viewModel.inputCardPostfix,
      premiumController: _premiumController,
      premiumFocusNode: _premiumFocusNode,
      onUnitToggle: viewModel.inputAssetType == InputAssetType.btc ? _onBtcUnitToggle : null,
      fixedHeight: cardHeight,
    );

    // onTap이 동작해야 하는 조건:
    // - isOfflineMode인 경우에는 항상
    // - isOfflineMode가 아니면, inputAssetType이 fiat일 때만
    final bool shouldHandleUnitToggle = isOffline || viewModel.inputAssetType == InputAssetType.fiat;
    final bool showOfflineBottomCard = isOffline && _flipController.value >= _offlineBottomCardSwapThreshold;
    final bool showOfflineBackCard = _flipController.value >= _offlineBottomCardSwapThreshold;

    final backContent =
        showOfflineBackCard
            ? _buildOfflineCardWidget(
              enablePremiumInput: false,
              enableInput: false,
              resultText: resultText,
              isActive: isResultActive,
              prefix: viewModel.resultCardPrefix,
              postfix: viewModel.resultCardPostfix,
              isFiatButtonVisible: false,
            )
            : _buildResultCardWidget(
              isActive: isResultActive,
              resultText: resultText,
              prefix: viewModel.resultCardPrefix,
              postfix: viewModel.resultCardPostfix,
              onTap: null,
            );

    // backCard: 오프라인 모드에서 뒤집힌 카드
    final backCard = _buildCardShell(fixedHeight: cardHeight, child: backContent, onTap: null);

    final frontCardShell = _buildCardShell(
      fixedHeight: cardHeight,
      child: frontCard,
      onTap: viewModel.inputAssetType == InputAssetType.btc ? _onBtcUnitToggle : null,
    );

    Widget flippingCard = AnimatedBuilder(
      animation: _flipController,
      child: frontCardShell,
      builder: (context, child) {
        final angle = _flipController.value * math.pi;
        final isBack = _flipController.value > 0.5;

        final visible =
            isBack
                ? Transform(
                  alignment: Alignment.center,
                  transform:
                      Matrix4.identity()
                        ..rotateX(math.pi)
                        ..rotateZ(math.pi),
                  child: backCard,
                )
                : child!;

        return Transform(
          alignment: Alignment.center,
          transform:
              Matrix4.identity()
                ..setEntry(3, 2, 0.001)
                ..rotateX(angle),
          child: visible,
        );
      },
    );
    return Stack(
      alignment: Alignment.center,
      children: [
        Column(
          children: [
            flippingCard,
            CoconutLayout.spacing_400h,
            _buildCardShell(
              fixedHeight: cardHeight,
              child:
                  showOfflineBottomCard
                      ? _buildOfflineCardWidget(
                        enablePremiumInput: true,
                        enableInput: true,
                        resultText: resultText,
                        isActive: isResultActive,
                        prefix: viewModel.resultCardPrefix,
                        postfix: viewModel.resultCardPostfix,
                      )
                      : _buildResultCardWidget(
                        editable: true,
                        isActive: isResultActive,
                        resultText: resultText,
                        prefix: viewModel.resultCardPrefix,
                        postfix: viewModel.resultCardPostfix,
                        onTap: shouldHandleUnitToggle ? _onBtcUnitToggle : null,
                      ),
              onTap: shouldHandleUnitToggle ? _onBtcUnitToggle : null,
            ),
          ],
        ),
        AnimatedScale(
          scale: isOffline ? 0 : 1,
          duration: const Duration(milliseconds: 200),
          child: _buildChangeInputAssetButton(),
        ),
      ],
    );
  }

  Widget _buildChangeInputAssetButton() {
    final isOfflineMode = _viewModel.isOfflineMode;
    final buttonSize = isOfflineMode ? 28.0 : 52.0;
    final iconSize = isOfflineMode ? 18.0 : 32.0;
    final borderRadius = isOfflineMode ? 8.0 : 26.0;

    return ShrinkAnimationButton(
      onPressed: _changeInputAsset,
      defaultColor: context.coconutColors.surfaceButton,
      pressedOverlayColor: context.coconutColors.surfacePressOverlay,
      borderRadius: borderRadius,
      childBuilder:
          (context, isPressed) => SizedBox(
            width: buttonSize,
            height: buttonSize,
            child: Center(
              child: SvgPicture.asset(
                CommonNavigationIconPath.arrowTopDown,
                width: iconSize,
                height: iconSize,
                colorFilter: ColorFilter.mode(
                  isPressed ? context.coconutColors.iconPrimary : context.coconutColors.iconSecondary,
                  BlendMode.srcIn,
                ),
              ),
            ),
          ),
    );
  }

  Widget _buildInputCardWidget({
    required TextEditingController controller,
    required FocusNode focusNode,
    required String placeholderText,
    TextEditingController? premiumController,
    FocusNode? premiumFocusNode,
    String? prefix,
    String? postfix,
    VoidCallback? onUnitToggle,
    double? fixedHeight,
    bool hidePlaceholderOnFocus = true,
  }) {
    final hasInput = _viewModel.inputAmount != null;
    final textColor = hasInput ? context.coconutColors.primaryText : context.coconutColors.mutedText;
    // focus가 있고 입력값이 비어있으면 placeholder 숨김 (단, controller.text가 있으면 표시)
    final shouldHidePlaceholder = hidePlaceholderOnFocus && focusNode.hasFocus && controller.text.isEmpty;
    final effectivePlaceholder = shouldHidePlaceholder ? '' : placeholderText;

    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.2)),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: focusNode.hasFocus ? null : onUnitToggle,
        child: Stack(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeInOut,
              constraints: BoxConstraints(minHeight: fixedHeight ?? 175),
              height: fixedHeight,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: context.coconutColors.surface),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (prefix != null)
                        Text('$prefix ', style: CoconutTypography.heading2_28_Bold.setColor(textColor)),
                      Builder(
                        builder:
                            (context) => SizedBox(
                              width: _amountFieldWidth(
                                context,
                                controller.text,
                                effectivePlaceholder,
                                CoconutTypography.body2_14.copyWith(
                                  fontSize: 28,
                                  fontFamily: 'Pretendard',
                                  fontWeight: FontWeight.w700,
                                  height: 1.4,
                                ),
                              ),
                              child: CoconutTextField(
                                key: ValueKey('input_textfield_$placeholderText'),
                                activeColor: textColor,
                                cursorColor: textColor,
                                enabled: _viewModel.isNetworkOn,
                                maxLines: 1,
                                controller: controller,
                                focusNode: focusNode,
                                placeholderText: effectivePlaceholder,
                                textInputFormatter: _amountInputFormatters(),
                                onChanged: _handleAmountInputChanged,
                                textInputType:
                                    _amountInputAllowsDecimal
                                        ? const TextInputType.numberWithOptions(signed: false, decimal: true)
                                        : TextInputType.number,
                                textInputAction: TextInputAction.done,
                                enableInteractiveSelection: false,
                                isVisibleBorder: false,
                                textAlign:
                                    (controller.text.isEmpty && focusNode.hasFocus) || controller.text == '0'
                                        ? TextAlign.start
                                        : TextAlign.center,
                                fontSize: 28,
                                fontWeight: FontWeight.w700,
                                padding: EdgeInsets.zero,
                              ),
                            ),
                      ),
                      if (postfix != null)
                        Text(' $postfix', style: CoconutTypography.heading2_28_Bold.setColor(textColor)),
                    ],
                  ),
                ),
              ),
            ),
            if (premiumController != null && premiumFocusNode != null && _viewModel.isNetworkOn)
              Positioned(
                bottom: 20,
                left: 0,
                right: 0,
                child: Center(
                  child: _buildPremiumInputWidget(
                    premiumFocusNode: premiumFocusNode,
                    premiumController: premiumController,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPremiumInputWidget({
    required FocusNode premiumFocusNode,
    required TextEditingController premiumController,
    bool isInteractive = true,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap:
          isInteractive
              ? () {
                if (!_viewModel.isNetworkOn) return;
                premiumFocusNode.requestFocus();
                final text = premiumController.text;
                if (text.isNotEmpty) {
                  premiumController.selection = TextSelection.fromPosition(TextPosition(offset: text.length));
                }
              }
              : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), color: context.coconutColors.divider),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              '${t.utility.p2p_calculator.premium} ',
              style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText),
            ),
            Builder(
              builder: (context) {
                final textPainter = TextPainter(
                  text: TextSpan(
                    text: '99${NumberFormatConfig.instance.decimalSeparator}9',
                    style: CoconutTypography.body2_14.copyWith(
                      fontFamily: 'Pretendard',
                      fontWeight: FontWeight.normal,
                      height: 1.4,
                    ),
                  ),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                )..layout();
                // Reserve the full allowed rate and caret even when the field is empty.
                final inputWidth = textPainter.width.ceilToDouble() + 4;
                textPainter.dispose();
                return SizedBox(
                  width: inputWidth,
                  child: Transform.translate(
                    offset: const Offset(0, -1.5),
                    child: CoconutTextField(
                      activeColor: context.coconutColors.primaryText,
                      cursorColor: context.coconutColors.primaryText,
                      enabled: _viewModel.isNetworkOn,
                      controller: premiumController,
                      focusNode: isInteractive ? premiumFocusNode : _premiumMirrorFocusNode,
                      padding: EdgeInsets.zero,
                      maxLines: 1,
                      height: 24,
                      textInputAction: TextInputAction.done,
                      textInputType: const TextInputType.numberWithOptions(signed: false, decimal: true),
                      textInputFormatter: const [RateInputFormatter(integerPlaces: 2, decimalPlaces: 1)],
                      onChanged: _handlePremiumInputChanged,
                      textAlign: TextAlign.end,
                      isVisibleBorder: false,
                    ),
                  ),
                );
              },
            ),
            Text('%', style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText)),
          ],
        ),
      ),
    );
  }

  Widget _buildCardShell({required double fixedHeight, required Widget child, VoidCallback? onTap}) {
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.2)),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          constraints: BoxConstraints(minHeight: fixedHeight),
          height: fixedHeight,
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: context.coconutColors.surface),
          child: child,
        ),
      ),
    );
  }

  Widget _buildResultCardWidget({
    required bool isActive,
    required String resultText,
    String? prefix,
    String? postfix,
    VoidCallback? onTap,
    bool editable = false,
  }) {
    final textColor = isActive ? context.coconutColors.primaryText : context.coconutColors.mutedText;

    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.center,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (prefix != null) Text('$prefix ', style: CoconutTypography.heading2_28_Bold.setColor(textColor)),
            if (editable)
              Builder(
                builder:
                    (context) => SizedBox(
                      width: _amountFieldWidth(
                        context,
                        _resultController.text,
                        resultText,
                        CoconutTypography.heading2_28_Bold,
                      ),
                      child: CupertinoTextField(
                        key: const Key('p2p-result-amount'),
                        controller: _resultController,
                        focusNode: _resultFocusNode,
                        enabled: _viewModel.isBtcPriceAvailable && _viewModel.calculateInputFromResult(0) != null,
                        padding: EdgeInsets.zero,
                        decoration: null,
                        textAlign: TextAlign.center,
                        style: CoconutTypography.heading2_28_Bold.setColor(textColor),
                        cursorColor: textColor,
                        placeholder: resultText,
                        placeholderStyle: CoconutTypography.heading2_28_Bold.setColor(textColor),
                        keyboardType: TextInputType.numberWithOptions(
                          decimal:
                              _resultIsFiat
                                  ? _viewModel.fiatCode.decimalDigits > 0
                                  : !_viewModel.currentUnit.isBasedOnSatoshi,
                        ),
                        textInputAction: TextInputAction.done,
                        enableInteractiveSelection: false,
                        inputFormatters:
                            _resultIsFiat
                                ? [FiatAmountInputFormatter(decimalPlaces: _viewModel.fiatCode.decimalDigits)]
                                : _viewModel.currentUnit.isBasedOnSatoshi
                                ? [FilteringTextInputFormatter.digitsOnly]
                                : [const BtcAmountInputFormatter()],
                        onChanged: _handleResultInputChanged,
                      ),
                    ),
              )
            else
              Text(resultText, style: CoconutTypography.heading2_28_Bold.setColor(textColor)),
            if (postfix != null) Text(' $postfix', style: CoconutTypography.heading2_28_Bold.setColor(textColor)),
          ],
        ),
      ),
    );
  }

  Widget _buildOfflineCardWidget({
    required bool enablePremiumInput,
    required bool enableInput,
    required String resultText,
    required bool isActive,
    String? prefix,
    String? postfix,
    bool isFiatButtonVisible = true,
  }) {
    return IgnorePointer(
      ignoring: !enableInput,
      child: Column(
        children: [
          _buildPriceHeader(isFiatButtonVisible: isFiatButtonVisible),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _buildInputCardWidget(
                    controller: _inputController,
                    focusNode: enableInput ? _inputFocusNode : _inputMirrorFocusNode,
                    placeholderText: _viewModel.getPlaceholder(isInputCard: true),
                    prefix: _viewModel.inputCardPrefix,
                    postfix: _viewModel.inputCardPostfix,
                    fixedHeight: 55,
                    hidePlaceholderOnFocus: false,
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (enablePremiumInput)
                        Row(
                          children: [
                            _buildChangeInputAssetButton(),
                            CoconutLayout.spacing_100w,
                            if (_viewModel.isNetworkOn)
                              _buildPremiumInputWidget(
                                premiumFocusNode: _premiumFocusNode,
                                premiumController: _premiumController,
                              ),
                          ],
                        )
                      else
                        IgnorePointer(
                          ignoring: true,
                          child:
                              _viewModel.isNetworkOn
                                  ? _buildPremiumInputWidget(
                                    premiumFocusNode: _premiumFocusNode,
                                    premiumController: _premiumController,
                                    isInteractive: false,
                                  )
                                  : const SizedBox.shrink(),
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16.0, top: 8.0),
                    child: _buildResultCardWidget(
                      editable: enableInput,
                      isActive: isActive,
                      resultText: resultText,
                      prefix: prefix,
                      postfix: postfix,
                      onTap: _viewModel.inputAssetType == InputAssetType.fiat ? _onBtcUnitToggle : null,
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

  Widget _buildKeyboardToolbar() {
    final keyboardHeight = MediaQuery.of(context).viewInsets.bottom;
    final hasFocus = _premiumFocusNode.hasFocus || _inputFocusNode.hasFocus;

    if (!hasFocus || keyboardHeight == 0) {
      return const SizedBox.shrink();
    }

    final buttonData = _getQuickAddAmounts();

    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: GestureDetector(
        onTap: () {},
        child: Container(
          width: MediaQuery.of(context).size.width,
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          color: context.coconutColors.surface,
          child: Row(
            children: [
              for (int i = 0; i < buttonData.length; i++) ...[
                if (i > 0) const SizedBox(width: 3),
                Flexible(
                  fit: FlexFit.tight,
                  child: RippleEffect(
                    borderRadius: 8,
                    onTap: () {
                      _onToolbarButtonPressed(buttonData[i]['value']!);
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: context.coconutColors.border, width: 1.2),
                        borderRadius: BorderRadius.circular(8),
                      ),

                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8.0),
                        child: Text(
                          buttonData[i]['label']!,
                          style: CoconutTypography.body3_12.setColor(context.coconutColors.primaryText),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _onToolbarButtonPressed(String value) {
    if (_premiumFocusNode.hasFocus) {
      final currentPremium = _parsePremiumRate();
      final addValue = double.tryParse(value) ?? 0;
      final newPremium = (currentPremium + addValue).clamp(0.0, 99.9);
      _premiumController.text = _formatLocaleDecimalText(newPremium.toStringAsFixed(1));
      _viewModel.setPremiumRate(newPremium);
      _updateResultOnPremiumChange();
    } else if (_inputFocusNode.hasFocus) {
      if (_viewModel.inputAssetType == InputAssetType.fiat) {
        final fiatCode = _viewModel.fiatCode;
        final currentMinorUnits = _viewModel.inputAmount ?? 0;
        final addMinorUnits = _parseFiatTextToMinorUnits(value); // value는 whole unit 기준 문자열 (예: "10000")
        final nextMinorUnits = currentMinorUnits + addMinorUnits;
        final nextWholeUnitsText = (nextMinorUnits / fiatCode.minorUnitsPerWhole).toStringAsFixed(
          fiatCode.decimalDigits,
        );
        _handleAmountInputChanged(_formatLocaleDecimalText(nextWholeUnitsText));
      } else if (_viewModel.currentUnit.isBasedOnSatoshi) {
        final currentValue = _inputController.text.toIntSafe() ?? 0;
        final addValue = value.toIntSafe() ?? 0;
        _handleAmountInputChanged((currentValue + addValue).toString());
      } else {
        final currentSats = _viewModel.inputAmount ?? 0;
        final addSats =
            BalanceFormatUtil.parseAmountTextToSats(
              currentUnit: _viewModel.currentUnit,
              inputText: _formatLocaleDecimalText(value),
            ) ??
            0;
        final nextSats = (currentSats + addSats).clamp(0, kMaxSupplySats).toInt();
        _handleAmountInputChanged(BalanceFormatUtil.formatSatoshiToBtcInputText(nextSats));
      }
    }
  }

  /// Quick Add 버튼 데이터 반환
  List<Map<String, String>> _getQuickAddAmounts() {
    final isPremiumFocused = _premiumFocusNode.hasFocus;
    final isInputFocused = _inputFocusNode.hasFocus;
    if (isPremiumFocused) {
      return [
        {'label': '+${_formatLocaleDecimalText('0.1')} %', 'value': '0.1'},
        {'label': '+${_formatLocaleDecimalText('0.5')} %', 'value': '0.5'},
        {'label': '+${_formatLocaleDecimalText('1.0')} %', 'value': '1.0'},
        {'label': '+${_formatLocaleDecimalText('5.0')} %', 'value': '5.0'},
      ];
    }

    if (!isInputFocused) return [];

    if (_viewModel.inputAssetType == InputAssetType.fiat) {
      final amounts = kFiatQuickAddAmounts[_viewModel.fiatCode] ?? const [10, 50, 100, 500];
      return [
        for (final amount in amounts) {'label': '+${amount.toThousandsSeparatedString()}', 'value': '$amount'},
      ];
    } else {
      // BTC/Sats 입력
      if (_viewModel.currentUnit.isBasedOnSatoshi) {
        return [
          {'label': '+${10000.toThousandsSeparatedString()}', 'value': '10000'},
          {'label': '+${50000.toThousandsSeparatedString()}', 'value': '50000'},
          {'label': '+${100000.toThousandsSeparatedString()}', 'value': '100000'},
          {'label': '+${500000.toThousandsSeparatedString()}', 'value': '500000'},
        ];
      } else {
        return [
          {'label': '+${_formatLocaleDecimalText('0.0001')}', 'value': '0.0001'},
          {'label': '+${_formatLocaleDecimalText('0.0005')}', 'value': '0.0005'},
          {'label': '+${_formatLocaleDecimalText('0.001')}', 'value': '0.001'},
          {'label': '+${_formatLocaleDecimalText('0.005')}', 'value': '0.005'},
        ];
      }
    }
  }
}

class _CopyableText extends StatefulWidget {
  final String value;

  const _CopyableText({required this.value});

  @override
  State<_CopyableText> createState() => _CopyableTextState();
}

class _CopyableTextState extends State<_CopyableText> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) {
        setState(() {
          _isPressed = true;
        });
      },
      onTapUp: (_) {
        setState(() {
          _isPressed = false;
        });
        Clipboard.setData(ClipboardData(text: widget.value));
      },
      onTapCancel: () {
        setState(() {
          _isPressed = false;
        });
      },
      child: Container(
        constraints: BoxConstraints(minWidth: MediaQuery.sizeOf(context).width * 0.3),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text(
              widget.value,
              style: CoconutTypography.body1_16_Number.copyWith(
                color: _isPressed ? context.coconutColors.secondaryText : context.coconutColors.primaryText,
                height: 1.4,
                letterSpacing: -0.32,
              ),
            ),
            CoconutLayout.spacing_100w,
            SvgPicture.asset(
              CommonActionIconPath.copy,
              colorFilter: ColorFilter.mode(
                _isPressed ? context.coconutColors.secondaryText : context.coconutColors.primaryText,
                BlendMode.srcIn,
              ),
              width: 16,
              height: 16,
            ),
          ],
        ),
      ),
    );
  }
}

/// 범위 유지 physics는 관성 스크롤이나 튕김처럼 움직이는 중에는 위치를 맞추지 않는다.
/// 그래서 그때 키보드가 닫혀 범위가 줄면 본문 아래에 빈 곳이 커진다.
/// 움직이는 중에도 맨 아래와의 거리를 지키게 맞추고, 위쪽 당김은 그대로 둬서 시세 갱신으로 튀지 않게 한다.
class _KeepInRangeScrollPhysics extends RangeMaintainingScrollPhysics {
  const _KeepInRangeScrollPhysics({super.parent});

  @override
  _KeepInRangeScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _KeepInRangeScrollPhysics(parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final pixels = super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
    if (oldPosition.pixels < oldPosition.minScrollExtent) return pixels;
    // 범위 안이면 줄어든 끝을 넘지 않고, 아래로 넘쳐 튕기는 중이면 넘친 만큼만 남긴다.
    final overBottom = math.max(0.0, oldPosition.pixels - oldPosition.maxScrollExtent);
    return math.min(pixels, newPosition.maxScrollExtent + overBottom);
  }
}
