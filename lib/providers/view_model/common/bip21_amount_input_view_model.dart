import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/utils/balance_format_util.dart';
import 'package:coconut_wallet/utils/fiat_input_quote.dart';
import 'package:flutter/widgets.dart';

class Bip21AmountInputViewModel extends ChangeNotifier {
  Bip21AmountInputViewModel({
    required this.unit,
    required this.initialSats,
    required this.fiat,
    required PriceProvider prices,
    required ConnectivityProvider connectivity,
    String? initialFiatText,
  }) : _sats = initialSats,
       amountController = TextEditingController(
         text: BalanceFormatUtil.formatSatsToBip21InputText(currentUnit: unit, initialAmountSats: initialSats),
       ),
       _quotes = FiatInputQuoteNotifier(fiat: fiat, prices: prices, connectivity: connectivity) {
    _quotes.addListener(_onQuoteChanged);
    // Reopened after a fiat amount: show what was typed. The sats stay as fixed when it was typed.
    if (initialFiatText != null && quote != null) {
      _fiatMode = true;
      _writeText(initialFiatText);
    }
  }

  final BitcoinUnit unit;
  final FiatCode fiat;
  final int? initialSats;
  final TextEditingController amountController;
  final FiatInputQuoteNotifier _quotes;
  int? _sats;
  bool _fiatMode = false;
  bool _pendingFiat = false;
  bool _blockedUntilEdit = false;
  bool _writingController = false;

  bool get isFiatMode => _fiatMode;
  int? get sats => _sats;
  FiatInputQuote? get quote => _quotes.value;
  bool get didEdit => _sats != initialSats;
  bool get _hasTextWithoutSats => amountController.text.isNotEmpty && _sats == null;

  String? get lineText {
    final q = quote;
    if (q == null) return null;
    final amount = _sats ?? 0;
    return _fiatMode ? '≈ ${unit.displayBitcoinAmount(amount, withUnit: true)}' : '≈ ${q.formatFiat(amount)}';
  }

  bool get canComplete {
    if (_blockedUntilEdit) return false;
    if (!_fiatMode) return didEdit && !_hasTextWithoutSats;
    if (_quotes.readCurrent() == null) return false;
    if (amountController.text.isEmpty) return initialSats != null;
    return (_sats ?? 0) > 0 && didEdit;
  }

  FiatInputQuote? refreshQuote() => _quotes.refresh();

  void onTextChanged(String text) {
    if (_writingController) return;
    _blockedUntilEdit = false;
    _pendingFiat = false;
    if (!_fiatMode) {
      try {
        _sats = BalanceFormatUtil.parseAmountTextToSats(currentUnit: unit, inputText: text);
      } on FormatException {
        _sats = null;
      }
    } else {
      final q = refreshQuote();
      _sats = q?.satsFromFiatText(text);
      _pendingFiat = q == null;
    }
    notifyListeners();
  }

  void _onQuoteChanged() {
    final q = quote;
    if (_fiatMode && _pendingFiat && q != null) {
      _pendingFiat = false;
      _sats = q.satsFromFiatText(amountController.text);
      if (_hasTextWithoutSats) {
        _blockedUntilEdit = true;
        _writeText('');
      }
    }
    notifyListeners();
  }

  void swap() {
    if (_fiatMode) {
      if (_pendingFiat || _sats == 0) _blockedUntilEdit = true;
      _pendingFiat = false;
      refreshQuote();
      _fiatMode = false;
      _writeText(BalanceFormatUtil.formatSatsToBip21InputText(currentUnit: unit, initialAmountSats: _sats));
    } else {
      final q = refreshQuote();
      if (q == null) return;
      if (_hasTextWithoutSats) _blockedUntilEdit = true;
      _fiatMode = true;
      _writeText(_sats == null ? '' : q.fiatInputText(_sats!));
    }
    notifyListeners();
  }

  void _writeText(String text) {
    // CoconutTextField reports controller writes too. Only an actual edit may replace the fixed sats.
    _writingController = true;
    try {
      amountController.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    } finally {
      _writingController = false;
    }
  }

  @override
  void dispose() {
    _quotes.dispose();
    amountController.dispose();
    super.dispose();
  }
}
