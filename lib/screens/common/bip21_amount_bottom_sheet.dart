import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/analytics/amount_input_analytics.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/view_model/common/bip21_amount_input_view_model.dart';
import 'package:coconut_wallet/screens/common/single_text_field_bottom_sheet.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/utils/balance_format_util.dart';
import 'package:coconut_wallet/utils/fiat_input_quote.dart';
import 'package:coconut_wallet/utils/integer_amount_edit_guard.dart';
import 'package:coconut_wallet/utils/numeric_input_formatters.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_swap_line.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// An amount as typed in fiat, so reopening the sheet keeps that unit and text.
typedef Bip21FiatInput = ({FiatCode fiat, String text});

/// [Bip21AmountBottomSheet]에서 사용되는 결과 DTO
class Bip21AmountBottomSheetResult {
  final bool didEdit;
  final int? amountInSats;

  /// Set when the amount was entered in fiat.
  final Bip21FiatInput? fiatInput;

  const Bip21AmountBottomSheetResult({required this.didEdit, required this.amountInSats, this.fiatInput});
}

/// BIP21 금액 입력 BottomSheet 공통 호출 유틸
class Bip21AmountBottomSheet {
  static Future<Bip21AmountBottomSheetResult?> show({
    required BuildContext context,
    required BitcoinUnit currentUnit,
    required int? initialAmountSats,
    required String screenName,
    Bip21FiatInput? initialFiatInput,
  }) {
    if (!context.read<PreferenceProvider>().fiatAmountInput) {
      return _showBitcoinOnly(
        context: context,
        currentUnit: currentUnit,
        initialAmountSats: initialAmountSats,
        screenName: screenName,
      );
    }
    return SingleTextFieldBottomSheet.showBottomSheet<Bip21AmountBottomSheetResult>(
      context: context,
      title: t.address_list_screen.set_amount,
      screenName: screenName,
      child: _Bip21AmountInput(unit: currentUnit, initialSats: initialAmountSats, initialFiatInput: initialFiatInput),
    );
  }

  /// The earlier bitcoin-only sheet, kept as it was for when fiat input is off in App Settings.
  static Future<Bip21AmountBottomSheetResult?> _showBitcoinOnly({
    required BuildContext context,
    required BitcoinUnit currentUnit,
    required int? initialAmountSats,
    required String screenName,
  }) {
    final initialText = BalanceFormatUtil.formatSatsToBip21InputText(
      currentUnit: currentUnit,
      initialAmountSats: initialAmountSats,
    );

    return SingleTextFieldBottomSheet.showWithResult<Bip21AmountBottomSheetResult>(
      context: context,
      title: t.address_list_screen.set_amount,
      screenName: screenName,
      originalText: initialText,
      placeholder: t.address_list_screen.enter_receive_amount,
      keyboardType: currentUnit.isBtcUnit ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.number,
      visibleTextLimit: false,
      collapsedHeight: 240,
      textInputFormatters:
          currentUnit.isBtcUnit ? [const BtcAmountInputFormatter()] : [const SatoshiAmountInputFormatter()],
      completeEnabledWhen: (current, original) => current != original,
      focusOnlyWhenOriginalNotEmpty: false,
      prefix:
          currentUnit.isBip177Unit
              ? Padding(
                padding: const EdgeInsets.only(left: 12, right: 6),
                child: Text(
                  currentUnit.symbol,
                  style: CoconutTypography.body2_14_Bold.setColor(context.coconutColors.primaryText),
                ),
              )
              : null,
      suffix:
          (currentUnit.isBtcUnit || currentUnit.isSatsUnit)
              ? Text(
                currentUnit.symbol,
                style: CoconutTypography.body2_14_Bold.setColor(context.coconutColors.primaryText),
              )
              : null,
      resultBuilder: (currentText, originalText) {
        final sats = BalanceFormatUtil.parseAmountTextToSats(currentUnit: currentUnit, inputText: currentText);
        return Bip21AmountBottomSheetResult(didEdit: currentText != originalText, amountInSats: sats);
      },
    );
  }
}

class _Bip21AmountInput extends StatefulWidget {
  const _Bip21AmountInput({required this.unit, required this.initialSats, required this.initialFiatInput});

  final BitcoinUnit unit;
  final int? initialSats;
  final Bip21FiatInput? initialFiatInput;

  @override
  State<_Bip21AmountInput> createState() => _Bip21AmountInputState();
}

class _Bip21AmountInputState extends State<_Bip21AmountInput> with SingleTickerProviderStateMixin {
  late final Bip21AmountInputViewModel _vm;
  late final _swapAnimation = AnimationController(vsync: this, duration: FiatSwapTransition.duration, value: 1);
  late final _progress = _swapAnimation.drive(CurveTween(curve: FiatSwapTransition.curve));
  late final _changes = Listenable.merge([_vm, _progress]);
  String _previousInput = '';

  @override
  void initState() {
    super.initState();
    final fiat = context.read<PreferenceProvider>().selectedFiat;
    final input = widget.initialFiatInput;
    _vm = Bip21AmountInputViewModel(
      unit: widget.unit,
      initialSats: widget.initialSats,
      initialFiatText: input != null && input.fiat == fiat ? input.text : null,
      fiat: fiat,
      prices: context.read<PriceProvider>(),
      connectivity: context.read<ConnectivityProvider>(),
    );
  }

  @override
  void dispose() {
    _swapAnimation.dispose();
    _vm.dispose();
    super.dispose();
  }

  void _swap() {
    final wasFiat = _vm.isFiatMode;
    final input = _vm.amountController.text;
    _vm.swap();
    if (_vm.isFiatMode != wasFiat) {
      _previousInput = input;
      _swapAnimation.forward(from: 0);
      context.read<AnalyticsService>().logAmountInputUnitSwapped(
        screen: AmountInputScreen.receive,
        toFiat: _vm.isFiatMode,
      );
    }
  }

  Widget? _buildPreviousValue(TextStyle style, StrutStyle strutStyle) {
    if (_swapAnimation.isCompleted || _previousInput.isEmpty) return null;
    return FiatSwapTransition.slideFade(
      Text(
        _previousInput,
        maxLines: 1,
        overflow: TextOverflow.clip,
        strutStyle: strutStyle,
        style: style.copyWith(color: context.coconutColors.primaryText),
      ),
      ReverseAnimation(_progress),
      fiat: !_vm.isFiatMode,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _changes,
    builder: (context, _) {
      final fiat = _vm.isFiatMode;
      final unit = _vm.unit;
      final line = FiatSwapLine(
        fiatMode: fiat,
        text: _vm.lineText,
        alignment: Alignment.centerLeft,
        lineHeight: 36,
        padding: const EdgeInsets.only(left: 16, bottom: 8),
      );
      return SingleTextFieldBottomSheet(
        controller: _vm.amountController,
        onChanged: _vm.onTextChanged,
        placeholder: t.address_list_screen.enter_receive_amount,
        keyboardType: TextInputType.numberWithOptions(decimal: unit.isBtcUnit || _vm.fiat.decimalDigits > 0),
        visibleTextLimit: false,
        textInputFormatters:
            fiat
                ? [
                  FiatAmountInputFormatter(decimalPlaces: _vm.fiat.decimalDigits),
                  FiatSupplyCapFormatter(_vm.refreshQuote),
                ]
                : unit.isBtcUnit
                ? [const BtcAmountInputFormatter()]
                : [const IntegerAmountEditGuard(inner: SatoshiAmountInputFormatter())],
        completeEnabledWhen: (current, original) => _vm.canComplete,
        textOverlayBuilder: _buildPreviousValue,
        textColor:
            _swapAnimation.isCompleted ? null : context.coconutColors.primaryText.withValues(alpha: _progress.value),
        suffix: FiatSwapButton(
          label: fiat ? _vm.fiat.code : unit.symbol,
          fiatMode: fiat,
          enabled: line.canSwap,
          onSwap: _swap,
          height: 52,
          spacing: 4,
        ),
        belowField: line,
        onComplete: (_) {},
        resultBuilder:
            (_) => Bip21AmountBottomSheetResult(
              didEdit: _vm.didEdit,
              amountInSats: _vm.sats,
              fiatInput: _vm.isFiatMode ? (fiat: _vm.fiat, text: _vm.amountController.text) : null,
            ),
      );
    },
  );
}
