import 'dart:async';
import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/constants/dust_constants.dart';
import 'package:coconut_wallet/base/async/cancelable_task.dart';
import 'package:coconut_wallet/core/transaction/utxo_split_transaction_builder.dart';
import 'package:coconut_wallet/core/exceptions/utxo_split/utxo_split_exception.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/utxo/utxo_tag.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/node_provider/wallet_sync_watcher.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/utils/fee_rate_mixin.dart';
import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/address_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/extensions/string_extensions.dart';
import 'package:flutter/material.dart';

typedef UsePreviewConfirmPrompt = Future<bool> Function();

/// 고른 UTXO가 이미 사용됐을 때 화면이 알림을 띄운 뒤 [restart]로 첫 단계부터 다시 시작
typedef UsedUtxoExcludedHandler = void Function(VoidCallback restart);

enum SplitErrorType { none, feeExceedsAmount, dust }

enum SplitMethod {
  byAmount,
  evenly,
  manually;

  String getLabel(Translations t) {
    switch (this) {
      case SplitMethod.byAmount:
        return t.split_utxo_screen.method_bottom_sheet.split_by_amount;
      case SplitMethod.evenly:
        return t.split_utxo_screen.method_bottom_sheet.split_evenly;
      case SplitMethod.manually:
        return t.split_utxo_screen.method_bottom_sheet.split_manually;
    }
  }
}

class UtxoSplitViewModel extends ChangeNotifier with FeeRateMixin {
  final int walletId;
  final PreferenceProvider _preferenceProvider;
  final WalletProvider _walletProvider;
  final AddressRepository _addressRepository;
  final UtxoRepository _utxoRepository;
  final SendInfoProvider _sendInfoProvider;
  final UtxoTagProvider _utxoTagProvider;
  final UsePreviewConfirmPrompt _showUsePreviewConfirmPrompt;
  final UsedUtxoExcludedHandler _onUsedUtxoExcluded;
  final VoidCallback _onWalletSynced;
  late final WalletSyncWatcher _walletSyncWatcher;

  /// 이 지갑이 업데이트 중이면 나누기를 기다림 (다른 지갑의 업데이트와는 무관)
  bool get isWalletSyncing => _walletSyncWatcher.isSyncing;

  // State
  List<UtxoState> _selectedUtxoList = [];
  List<UtxoTag> _selectedUtxoTags = [];
  SplitMethod? _selectedMethod;
  List<int> _recommendedSplitCounts = [];

  final TextEditingController amountController = TextEditingController();
  final FocusNode amountFocusNode = FocusNode();
  final TextEditingController feeRateController = TextEditingController();
  final FocusNode feeRateFocusNode = FocusNode();
  final TextEditingController splitCountController = TextEditingController(text: '1');
  final FocusNode splitCountFocusNode = FocusNode();
  String _lastAmountText = '';
  String _lastSplitCountText = '1';
  late final WalletItemBase _wallet;
  late final UtxoSplitTransactionBuilder _splitBuilder;

  UtxoSplitResult? _splitResult;
  UtxoSplitResult? get splitResult => _splitResult;
  double? get feeRatio {
    if (_splitResult != null) {
      return _splitResult!.feeRatio;
    } else if (usePreview) {
      return _splitBuilder.calculateFeeRatio(_splitPreview!.estimatedFee.toInt(), _selectedUtxoAmount);
    }
    return null;
  }

  final List<ManualSplitItem> manualSplitItems = [];
  Timer? _debounceTimer;
  SplitPreview? _splitPreview;
  CancelableTask<UtxoSplitResult>? _activeBuildTask;
  int _buildRequestId = 0;
  bool _isCalculating = false;
  bool _isDisposed = false;

  bool _isDustError = false;
  bool _isAmountInsufficientAfterFee = false; // byAmount or manual: 수수료를 제외하면 나눌 수 없는 금액이에요
  bool _isFeeExceedsUtxoAmount = false;
  bool _isTxTooLarge = false;
  double? _errorEstimatedFee;
  String _unexpectedErrorMessage = "";
  bool _isPreparingNextStep = false;

  /// Input + Output 개수가 많을 때 트랜잭션 생성 시 1분 이상 걸릴 수 있으므로 컨펌 필요
  final int _bigTxIoThreshold = 1000;
  bool? _usePreview;

  // --- UI Getter ---
  String get unexpectedErrorMessage => _unexpectedErrorMessage;
  bool get isDustError => _isDustError;
  bool get isPreparingNextStep => _isPreparingNextStep;
  List<UtxoState> get selectedUtxoList => _selectedUtxoList;
  List<UtxoTag> get selectedUtxoTags => _selectedUtxoTags;
  SplitMethod? get selectedMethod => _selectedMethod;
  bool get isUtxoSelected => _selectedUtxoList.isNotEmpty;
  bool get hasFeeRate => feeRateController.text.isNotEmpty;
  BitcoinUnit get currentUnit => _preferenceProvider.currentUnit;

  int get _selectedUtxoAmount => _selectedUtxoList.fold<int>(0, (sum, utxo) => sum + utxo.amount);
  String get _splitAmountInput => amountController.text.trim();

  int get splitCount {
    final count = splitCountController.text.trim().toIntSafe() ?? 0;
    return count;
  }

  bool get usePreview =>
      _splitPreview != null &&
      _selectedUtxoList.length + _splitPreview!.amountCountMap.values.fold<int>(0, (sum, count) => sum + count) >
          _bigTxIoThreshold &&
      _usePreview == true;

  bool get showSkeletonResultBox => _isCalculating || _activeBuildTask != null;
  bool get showSplitResultBox =>
      shouldShowFeePicker &&
      hasFeeRate &&
      (showSkeletonResultBox || _splitResult != null || usePreview) &&
      headerTitleErrorMessage == null &&
      splitAmountErrorText == null &&
      hasSelectedUtxoAmountError == false;

  void notifyIfNotDisposed() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  List<double> get recommendedSplitAmounts {
    if (_selectedUtxoAmount <= 0) return [];

    final validAmounts =
        UtxoSplitTransactionBuilder.niceAmounts
            .where((sats) {
              return sats < _selectedUtxoAmount;
            })
            .map((sats) => sats / 1e8)
            .toList();

    if (validAmounts.length <= 6) return validAmounts;
    return validAmounts.sublist(validAmounts.length - 6);
  }

  List<int> get recommendedSplitCounts => _recommendedSplitCounts;

  // --- Initialization ---
  UtxoSplitViewModel(
    this.walletId,
    this._preferenceProvider,
    this._walletProvider,
    this._addressRepository,
    this._utxoRepository,
    this._sendInfoProvider,
    this._utxoTagProvider,
    this._showUsePreviewConfirmPrompt,
    NodeProvider nodeProvider,
    this._onUsedUtxoExcluded,
    this._onWalletSynced,
  ) {
    _walletSyncWatcher = WalletSyncWatcher(nodeProvider, _onWalletSyncChanged)..watch(walletId);
    amountController.addListener(() {
      if (_lastAmountText != amountController.text) {
        _lastAmountText = amountController.text;
        _onInputChanged();
      }
    });
    amountFocusNode.addListener(notifyIfNotDisposed);

    splitCountController.addListener(() {
      if (_lastSplitCountText != splitCountController.text) {
        _lastSplitCountText = splitCountController.text;
        _onInputChanged();
      }
    });
    splitCountFocusNode.addListener(notifyIfNotDisposed);

    _wallet = _walletProvider.getWalletById(walletId);
    _splitBuilder = UtxoSplitTransactionBuilder(
      dustThreshold: _wallet.walletType == WalletType.singleSignature ? DustThresholds.p2wpkh : DustThresholds.p2wsh,
      feeRate: 1.0,
      walletListItemBase: _wallet,
      addressRepository: _addressRepository,
    );
    addManualSplitItem();
    clearSendInfo();
    refreshRecommendedFees();
  }

  // --- UI Text Getter ---

  /// utxo.amount를 000 나눌게요
  String get splitSummaryTitle {
    if (_selectedMethod == null || _selectedUtxoList.isEmpty) return '';
    final utxoAmountText = currentUnit.displayBitcoinAmount(
      _selectedUtxoAmount,
      withUnit: true,
      forceEightDecimals: false,
    );

    if (_selectedMethod == SplitMethod.byAmount) {
      final formattedSplitAmount = currentUnit.displayBitcoinAmount(
        splitAmountSats,
        withUnit: true,
        forceEightDecimals: false,
      );
      return t.split_utxo_screen.expected_result.split_by_amount(
        utxoAmountText: utxoAmountText,
        formattedSplitAmount: formattedSplitAmount,
      );
    } else if (_selectedMethod == SplitMethod.evenly) {
      return t.split_utxo_screen.expected_result.split_evenly(utxoAmountText: utxoAmountText, splitCount: splitCount);
    } else if (_selectedMethod == SplitMethod.manually) {
      return t.split_utxo_screen.expected_result.split_manually(utxoAmountText: utxoAmountText);
    } else {
      return '-';
    }
  }

  /// N x M
  String? get splitOutputText {
    if (usePreview) {
      return _splitPreview!.amountCountMap.entries
          .map((e) {
            final formattedAmount = currentUnit.displayBitcoinAmount(
              e.key,
              withUnit: true,
              forceEightDecimals: currentUnit.isBtcUnit,
            );
            return '${e.value} × $formattedAmount';
          })
          .join('\n');
    }
    if (_splitResult == null) return null;
    if (_splitResult!.exception != null) return null;

    final outputMap = _splitResult!.splitAmountMap;
    if (outputMap.isNotEmpty) {
      return outputMap.entries
          .map((e) {
            final formattedAmount = currentUnit.displayBitcoinAmount(
              e.key,
              withUnit: true,
              forceEightDecimals: currentUnit.isBtcUnit,
            );
            return '${e.value} × $formattedAmount';
          })
          .join('\n');
    }

    return null;
  }

  String? get splitAmountErrorText {
    if (_selectedUtxoList.isEmpty) return null;
    if (_splitAmountInput.isEmpty) return null;

    if (splitAmountSats >= _selectedUtxoAmount) {
      return t.split_utxo_screen.amount_error.amount_too_large;
    }

    if (_isAmountInsufficientAfterFee && _selectedMethod == SplitMethod.byAmount) {
      return t.split_utxo_screen.amount_error.insufficient_after_fee;
    }

    return null;
  }

  String? get headerTitleErrorMessage {
    if (isOutputSumOverInput && _selectedMethod == SplitMethod.manually) {
      return t.split_utxo_screen.amount_error.manual_sum_over_input;
    }

    if (_isDustError) {
      return t.split_utxo_screen.dust_error;
    }

    if (_isTxTooLarge) {
      return t.split_utxo_screen.tx_too_large_error;
    }

    if (_isAmountInsufficientAfterFee && _selectedMethod == SplitMethod.manually) {
      return t.split_utxo_screen.amount_error.insufficient_after_fee;
    }

    return null;
  }

  int get splitAmountSats {
    if (_splitAmountInput.isEmpty) return 0;
    final splitAmountDouble = _splitAmountInput.toDoubleSafe() ?? 0.0;
    return currentUnit.toSatoshi(splitAmountDouble);
  }

  void _onInputChanged() {
    if (!isSplitInputValid) {
      if (_debounceTimer?.isActive ?? false) _debounceTimer!.cancel();
      _cancelActiveBuild();
      _isCalculating = false;
      _splitResult = null;
      _splitPreview = null;
      _isDustError = false;
      _isAmountInsufficientAfterFee = false;
      _isFeeExceedsUtxoAmount = false;
      _isTxTooLarge = false;
      _errorEstimatedFee = null;
      _unexpectedErrorMessage = "";
      notifyIfNotDisposed();
      return;
    }

    _isCalculating = true;
    _splitResult = null;
    _splitPreview = null;
    _isDustError = false;
    _isAmountInsufficientAfterFee = false;
    _isFeeExceedsUtxoAmount = false;
    _isTxTooLarge = false;
    _errorEstimatedFee = null;
    _unexpectedErrorMessage = "";
    notifyIfNotDisposed();

    if (_debounceTimer?.isActive ?? false) _debounceTimer!.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 1000), () async {
      Logger.log('--> UtxoSplitViewModel _onInputChanged');
      final requestId = ++_buildRequestId;
      await _cancelActiveBuild();

      final SplitPreview? preview = await _updatePreview();
      if (requestId != _buildRequestId) {
        return;
      }
      if (preview == null) {
        _isCalculating = false;
        notifyIfNotDisposed();
        return;
      }

      final outputCount = preview.amountCountMap.values.fold<int>(0, (sum, count) => sum + count);
      bool isBuildTx = true;
      if (_selectedUtxoList.length + outputCount > _bigTxIoThreshold) {
        final usePreview = _usePreview ?? await _showUsePreviewConfirmPrompt();
        if (requestId != _buildRequestId) {
          return;
        }
        _usePreview = usePreview;
        isBuildTx = !usePreview;
      }

      if (isBuildTx) {
        try {
          final result = await _buildTransaction();
          if (requestId != _buildRequestId) {
            return;
          }
          _splitResult = result;
        } on TaskCancelledException {
          if (requestId != _buildRequestId) {
            return;
          }
        }
      }
      _isCalculating = false;
      notifyIfNotDisposed();
    });
  }

  double get feeRate {
    final feeRateText = normalizeNumTextForNumParsing(feeRateController.text);
    return double.tryParse(feeRateText) ?? 0.0;
  }

  bool get isSplitInputValid {
    if (_selectedMethod == null || _selectedUtxoList.isEmpty || hasSelectedUtxoAmountError) {
      return false;
    }
    if (feeRate <= 0) {
      return false;
    }

    if (_selectedMethod == SplitMethod.byAmount) {
      return splitAmountSats > 0 && splitAmountSats < _selectedUtxoAmount;
    }
    if (_selectedMethod == SplitMethod.evenly) {
      return splitCount >= 2; // TODO: max 이하인지도 확인해야함
    }
    if (_selectedMethod == SplitMethod.manually) {
      return manualSplitItems.any((item) => item.isInputValid) && !isOutputSumOverInput;
    }
    return false;
  }

  bool get shouldShowFeePicker {
    if (_selectedMethod == SplitMethod.byAmount) {
      return splitAmountSats > 0;
    }
    if (_selectedMethod == SplitMethod.evenly) {
      return splitCount >= 2;
    }
    if (_selectedMethod == SplitMethod.manually) {
      return manualSplitItems.any((item) => item.isInputValid);
    }
    return false;
  }

  int get _manualSplitRequestedTotal {
    int total = 0;
    for (final item in manualSplitItems) {
      if (item.isInputValid) {
        final amount = currentUnit.toSatoshi(item.amountController.text.toDoubleSafe() ?? 0.0);
        final count = item.countController.text.toIntSafe() ?? 0;
        total += amount * count;
      }
    }
    return total;
  }

  bool get _doesManualSplitRequestedTotalExceedInput {
    return _selectedUtxoList.isNotEmpty && _manualSplitRequestedTotal >= _selectedUtxoAmount;
  }

  bool get isOutputSumOverInput {
    if (_selectedMethod == SplitMethod.byAmount) {
      return _selectedUtxoList.isNotEmpty && splitAmountSats >= _selectedUtxoAmount;
    }

    if (_selectedMethod == SplitMethod.manually) {
      return _doesManualSplitRequestedTotalExceedInput;
    }

    return false;
  }

  Map<int, int> get _manualSplitInput {
    final Map<int, int> amountCountMap = {};
    for (var item in manualSplitItems) {
      if (item.isInputValid) {
        final amount = currentUnit.toSatoshi(item.amountController.text.toDoubleSafe() ?? 0.0);
        final count = item.countController.text.toIntSafe() ?? 0;
        amountCountMap[amount] = (amountCountMap[amount] ?? 0) + count;
      }
    }
    return amountCountMap;
  }

  Future<SplitPreview?> _updatePreview() async {
    _isDustError = false;
    _isAmountInsufficientAfterFee = false;
    _isFeeExceedsUtxoAmount = false;
    _isTxTooLarge = false;
    _errorEstimatedFee = null;
    _unexpectedErrorMessage = "";
    _splitPreview = null;
    _splitResult = null;

    if (!isSplitInputValid) {
      notifyIfNotDisposed();
      return null;
    }

    try {
      if (_selectedMethod == SplitMethod.byAmount) {
        _splitPreview = await _splitBuilder.getFixedAmountSplitPreview(amountPerOutput: splitAmountSats);
      } else if (_selectedMethod == SplitMethod.evenly) {
        _splitPreview = await _splitBuilder.getEqualAmountSplitPreview(splitCount: splitCount);
      } else if (_selectedMethod == SplitMethod.manually) {
        _splitPreview = await _splitBuilder.getCustomAmountSplitPreview(amountCountMap: _manualSplitInput);
      }
    } on SplitOutputDustException {
      _isDustError = true;
    } on FeeExceedsUtxoAmountException catch (e) {
      _isFeeExceedsUtxoAmount = true;
      _errorEstimatedFee = e.estimatedFee;
    } on SplitInsufficientAmountException catch (e) {
      _isAmountInsufficientAfterFee = true;
      _errorEstimatedFee = e.estimatedFee;
    } on SplitTxTooLargeException {
      _isTxTooLarge = true;
    } catch (e) {
      Logger.error(e);
      _unexpectedErrorMessage = e.toString();
    }

    notifyIfNotDisposed();
    return _splitPreview;
  }

  // --- Validation ---
  bool get hasSelectedUtxoAmountError {
    if (_selectedUtxoList.isEmpty) return false;
    return _selectedUtxoAmount < 20000;
  }

  bool get hasSelectedUtxoAmountWarning {
    if (_selectedUtxoList.isEmpty) return false;
    return _selectedUtxoAmount >= 20000 && _selectedUtxoAmount < 50000;
  }

  bool get isSplitValid {
    if (_selectedMethod == null || _selectedUtxoList.isEmpty) return false;
    if (hasSelectedUtxoAmountError) return false;

    if (_isDustError ||
        _isAmountInsufficientAfterFee ||
        _isFeeExceedsUtxoAmount ||
        _isTxTooLarge ||
        isOutputSumOverInput) {
      return false;
    }
    if (_splitPreview == null) return false;
    if (_selectedMethod == SplitMethod.byAmount) {
      if (splitAmountSats <= 0) return false;
      if (splitAmountSats >= _selectedUtxoAmount) return false;
    } else if (_selectedMethod == SplitMethod.evenly) {
      if (splitCount < 2) return false;
    }

    return true;
  }

  // --- Network ---
  Future<bool> refreshRecommendedFees() async {
    return await fetchRecommendedFees(
      currentFeeRateText: normalizeNumTextForNumParsing(feeRateController.text),
      defaultLevel: _preferenceProvider.defaultFeeLevel,
      onDefaultFeeRateSet: (text) {
        feeRateController.text = text.replaceAll('.', NumberFormatConfig.instance.decimalSeparator);
        _splitBuilder.feeRate = double.parse(text);
        _updateRecommendedSplitCountsIfNeeded();
      },
    );
  }

  void setSelectedUtxoList(List<UtxoState> utxoList) {
    final oldIds = _selectedUtxoList.map((u) => u.utxoId).toSet();
    final newIds = utxoList.map((u) => u.utxoId).toSet();
    final isChanged = !oldIds.containsAll(newIds) || !newIds.containsAll(oldIds);

    _selectedUtxoList = utxoList;
    final seenTagIds = <String>{};
    _selectedUtxoTags =
        utxoList
            .expand((utxo) => _utxoTagProvider.getUtxoTagsByUtxoId(walletId, utxo.utxoId))
            .where((tag) => seenTagIds.add(tag.id))
            .toList();

    if (_selectedUtxoList.isEmpty || hasSelectedUtxoAmountError) {
      _selectedMethod = null;
      _splitBuilder.setUtxos([]);
    } else {
      _splitBuilder.setUtxos(_selectedUtxoList);
    }

    if (isChanged) {
      /// 선택이 바뀌면 진행 중인 빌드를 즉시 무효화한다.
      /// (requestId 증가는 디바운스 내부에서 일어나므로 여기서 올려주지 않으면
      ///  stale한 빌드 결과가 _splitResult에 할당될 수 있다)
      ++_buildRequestId;
      _cancelActiveBuild();
      _clearResult();
    }

    _updateRecommendedSplitCountsIfNeeded();
    _onInputChanged();
  }

  void revalidateSelectedUtxo() {
    if (_selectedUtxoList.isEmpty) return;

    final latestById = {for (final utxo in _utxoRepository.getUtxoStateList(walletId)) utxo.utxoId: utxo};
    final revalidated = <UtxoState>[];
    var hasChanged = false;
    var hasUsed = false;
    for (final selected in _selectedUtxoList) {
      final latest = latestById[selected.utxoId];
      if (latest == null || latest.status != UtxoStatus.unspent) {
        hasChanged = true;
        hasUsed = true;
        continue;
      }
      if (latest.amount != selected.amount || latest.to != selected.to || latest.blockHeight != selected.blockHeight) {
        hasChanged = true;
      }
      revalidated.add(latest);
    }
    if (!hasChanged) return;

    ++_buildRequestId;
    _cancelActiveBuild();
    if (hasUsed) {
      _onUsedUtxoExcluded(() {
        if (_isDisposed) return;
        _clearResult();
        setSelectedUtxoList([]);
      });
      return;
    }
    _clearResult();
    setSelectedUtxoList(revalidated);
  }

  void _onWalletSyncChanged(bool isSyncing) {
    if (_isDisposed) return;
    notifyListeners();
    if (!isSyncing) _onWalletSynced();
  }

  void setSplitMethod(SplitMethod method) {
    ++_buildRequestId;
    _cancelActiveBuild();
    _selectedMethod = method;
    _clearResult();
    _updateRecommendedSplitCountsIfNeeded();
  }

  void _clearResult() {
    _lastAmountText = '';
    _lastSplitCountText = '1';
    amountController.text = '';
    splitCountController.text = '1';
    _resetManualSplitInput();
    _isDustError = false;
    _isAmountInsufficientAfterFee = false;
    _isFeeExceedsUtxoAmount = false;
    _isTxTooLarge = false;
    _errorEstimatedFee = null;
    _usePreview = null;
    _unexpectedErrorMessage = "";
    _splitResult = _splitPreview = null;
    _isCalculating = false;
    notifyIfNotDisposed();

    //feeRateController.text = '';
    //refreshRecommendedFees();
  }

  void _resetManualSplitInput() {
    if (manualSplitItems.isEmpty) {
      addManualSplitItem();
      return;
    }

    for (var item in manualSplitItems) {
      item.amountController.text = '';
      item.countController.text = '1';
    }
  }

  Future<void> _cancelActiveBuild() async {
    final task = _activeBuildTask;
    _activeBuildTask = null;
    if (task != null) {
      Logger.log(
        '--> UtxoSplitViewModel._cancelActiveBuild cancelling taskHash=${task.hashCode} requestId=$_buildRequestId',
      );
      await task.cancel();
      Logger.log(
        '--> UtxoSplitViewModel._cancelActiveBuild cancelled taskHash=${task.hashCode} requestId=$_buildRequestId',
      );
    } else {
      Logger.log('--> UtxoSplitViewModel._cancelActiveBuild no active task requestId=$_buildRequestId');
    }
  }

  Future<UtxoSplitResult?> _buildTransaction() async {
    assert(_splitPreview != null);
    CancelableTask<UtxoSplitResult>? task;
    try {
      _unexpectedErrorMessage = "";
      Logger.log(
        '--> UtxoSplitViewModel._buildTransaction start\n'
        '  requestId: $_buildRequestId\n'
        '  method: $_selectedMethod\n'
        '  feeRate: $feeRate\n'
        '  splitAmountSats: $splitAmountSats\n'
        '  splitCount: $splitCount\n'
        '  manualSplitInput: $_manualSplitInput\n'
        '  preview: ${_splitPreview?.amountCountMap}',
      );

      if (_selectedMethod == SplitMethod.byAmount) {
        task = _splitBuilder.buildFixedAmountSplit(amountPerOutput: splitAmountSats);
      } else if (_selectedMethod == SplitMethod.evenly) {
        task = _splitBuilder.buildEqualAmountSplit(splitCount: splitCount);
      } else if (_selectedMethod == SplitMethod.manually) {
        task = _splitBuilder.buildCustomAmountSplit(amountCountMap: _manualSplitInput);
      }

      _activeBuildTask = task;
      final result = await task?.future;

      if (result != null && result.isSuccess) {
        return result;
      } else if (result != null) {
        _unexpectedErrorMessage = result.exception.toString();
      }
    } on TaskCancelledException {
      rethrow;
    } catch (e) {
      _unexpectedErrorMessage = e.toString();
    } finally {
      if (identical(_activeBuildTask, task)) {
        _activeBuildTask = null;
      }
      notifyIfNotDisposed();
    }
    return null;
  }

  void clearSendInfo() {
    _sendInfoProvider.clear();
  }

  Future<bool> buildTxAndSaveForNext() async {
    if (!isSplitValid || _isPreparingNextStep) return false;

    _isPreparingNextStep = true;
    notifyIfNotDisposed();
    await Future.delayed(const Duration(milliseconds: 200));

    try {
      _splitResult ??= await _buildTransaction();

      if (_splitResult != null && _splitResult!.isSuccess) {
        clearSendInfo();
        _sendInfoProvider.setSendEntryPoint(SendEntryPoint.walletDetail);
        _sendInfoProvider.setWalletId(_wallet.id);
        _sendInfoProvider.setTransaction(_splitResult!.transaction!);
        _sendInfoProvider.setIsMultisig(_wallet.walletType == WalletType.multiSignature);
        _sendInfoProvider.setWalletImportSource(_wallet.walletImportSource);
        _sendInfoProvider.setFeeRate(feeRate);
        _sendInfoProvider.setIsMaxMode(true);
        return true;
      }

      if (_splitResult != null) {
        _unexpectedErrorMessage = _splitResult!.exception.toString();
      }
    } catch (e) {
      _unexpectedErrorMessage = e.toString();
    } finally {
      _isPreparingNextStep = false;
      notifyIfNotDisposed();
    }
    return false;
  }

  // --- UI Presentation Helpers ---
  String getSelectedUtxoAmountText(Translations t) {
    if (!isUtxoSelected) {
      return t.split_utxo_screen.placeholder_utxo;
    }
    final amountText = currentUnit.displayBitcoinAmount(_selectedUtxoAmount, withUnit: true);
    final countText = t.split_utxo_screen.selected_utxo_count(count: _selectedUtxoList.length);
    return '$amountText ($countText)';
  }

  CoconutOptionStateEnum get utxoOptionState {
    if (hasSelectedUtxoAmountError) return CoconutOptionStateEnum.error;
    if (hasSelectedUtxoAmountWarning) return CoconutOptionStateEnum.warning;
    return CoconutOptionStateEnum.normal;
  }

  String? getUtxoGuideText(Translations t) {
    if (hasSelectedUtxoAmountError) return t.split_utxo_screen.utxo_error;
    if (hasSelectedUtxoAmountWarning) return t.split_utxo_screen.utxo_warning;
    return null;
  }

  /// ---------------- estimated fee option picker ----------------
  CoconutOptionStateEnum get feeOptionState {
    if (_isFeeExceedsUtxoAmount) return CoconutOptionStateEnum.error;
    return CoconutOptionStateEnum.normal;
  }

  String? get errorTextAboutFee {
    if (_isFeeExceedsUtxoAmount) return t.split_utxo_screen.fee_error;
    return null;
  }

  String get feePickerDisplayText {
    if (_errorEstimatedFee != null && _errorEstimatedFee! > 0) {
      return currentUnit.displayBitcoinAmount(
        _errorEstimatedFee!.ceil(),
        withUnit: true,
        forceEightDecimals: currentUnit.isBtcUnit,
      );
    }

    if (usePreview && _splitPreview != null && _splitPreview!.estimatedFee > 0) {
      return currentUnit.displayBitcoinAmount(
        _splitPreview!.estimatedFee.ceil(),
        withUnit: true,
        forceEightDecimals: currentUnit.isBtcUnit,
      );
    }
    if (!usePreview && _splitResult != null && _splitResult!.estimatedFee > 0) {
      return currentUnit.displayBitcoinAmount(
        _splitResult!.estimatedFee.ceil(),
        withUnit: true,
        forceEightDecimals: currentUnit.isBtcUnit,
      );
    }
    return '-';
  }

  /// ---------------- estimated fee option picker ----------------

  void incrementSplitCount() {
    splitCountFocusNode.unfocus();
    final current = splitCountController.text.toIntSafe() ?? 0;
    splitCountController.text = (current + 1).toString();
  }

  void decrementSplitCount() {
    splitCountFocusNode.unfocus();
    final current = splitCountController.text.toIntSafe() ?? 0;
    if (current > 1) {
      splitCountController.text = (current - 1).toString();
    }
  }

  /// -------------------------------------------------
  void addManualSplitItem() {
    final item = ManualSplitItem();
    item.setupListeners(_onInputChanged);
    manualSplitItems.add(item);
    notifyIfNotDisposed();
  }

  void removeManualSplitItem(int index) {
    if (manualSplitItems.length > 1) {
      final wasValid = manualSplitItems[index].isInputValid;
      final item = manualSplitItems.removeAt(index);
      item.dispose();
      if (wasValid) {
        _onInputChanged();
      }
      notifyIfNotDisposed();
    }
  }

  void incrementManualSplitCount(int index) {
    manualSplitItems[index].countFocusNode.unfocus();
    final current = manualSplitItems[index].countController.text.toIntSafe() ?? 0;
    manualSplitItems[index].countController.text = (current + 1).toString();
  }

  void decrementManualSplitCount(int index) {
    manualSplitItems[index].countFocusNode.unfocus();
    final current = manualSplitItems[index].countController.text.toIntSafe() ?? 0;
    if (current > 1) {
      manualSplitItems[index].countController.text = (current - 1).toString();
    }
  }

  /// -------------------------------------------------

  void onRecommendedCountTapped(int count) {
    splitCountFocusNode.unfocus();
    splitCountController.text = count.toString();
  }

  void onRecommendedAmountTapped(double btc) {
    amountFocusNode.unfocus();
    if (currentUnit.isBasedOnSatoshi) {
      amountController.text = (btc * 1e8).toInt().toString();
    } else {
      amountController.text = btc
          .toStringAsFixed(8)
          .replaceAll(RegExp(r'0*$'), '')
          .replaceAll(RegExp(r'\.$'), '')
          .replaceAll('.', NumberFormatConfig.instance.decimalSeparator);
    }
  }

  /// 수수료율 입력 텍스트(canonical, '.' 소수점)를 검증·포맷팅하고 유효한 경우
  /// [_splitBuilder.feeRate]를 갱신한 뒤 추정 수수료 재계산을 예약한다.
  ///
  /// 반환값: 입력된 수수료율이 최소 수수료율 미만이면 `true`
  /// (호출부에서 "수수료율이 너무 낮습니다" 토스트 표시에 사용).
  bool onFeeRateChanged(String text) {
    String? updatedText;
    final isTooLow = handleFeeRateChanged(text, (formattedUpdatedText) {
      updatedText = formattedUpdatedText;
    });

    if (!isTooLow && updatedText != null) {
      // updatedText는 handleFeeRateChanged가 반환한 canonical 텍스트('.' 소수점)이므로
      // 로케일 정규화 없이 바로 파싱한다. (comma-decimal에서 재정규화 시 값이 왜곡됨)
      final parsed = double.tryParse(updatedText!);
      if (parsed != null && parsed > 0 && parsed != _splitBuilder.feeRate) {
        _splitBuilder.feeRate = parsed;
        _updateRecommendedSplitCountsIfNeeded();
        _onInputChanged();
      }
    }

    return isTooLow;
  }

  void removeTrailingDotInFeeRate() {
    feeRateController.text = removeTrailingDotInFeeRateText(feeRateController.text);
  }

  void restoreFeeRateIfZero() {
    if (feeRate != 0) {
      return;
    }

    feeRateController.text = _splitBuilder.feeRate.toString().replaceAll(
      '.',
      NumberFormatConfig.instance.decimalSeparator,
    );
  }

  void setFeeRateFromRecommendation(double sats) {
    feeRateController.text = sats.toStringAsFixed(1).replaceAll('.', NumberFormatConfig.instance.decimalSeparator);
  }

  void _updateRecommendedSplitCountsIfNeeded() {
    if (_selectedMethod != SplitMethod.evenly) {
      return;
    }

    _updateRecommendedSplitCounts();
  }

  Future<void> _updateRecommendedSplitCounts() async {
    if (_selectedUtxoList.isEmpty || hasSelectedUtxoAmountError) {
      _recommendedSplitCounts = [];
      notifyIfNotDisposed();
      return;
    }
    try {
      _recommendedSplitCounts = await _splitBuilder.getNiceSplitCounts();
      notifyIfNotDisposed();
    } catch (e) {
      Logger.log('Error getting recommended split counts: $e');
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _walletSyncWatcher.dispose();
    _cancelActiveBuild();
    amountController.dispose();
    amountFocusNode.dispose();
    feeRateController.dispose();
    feeRateFocusNode.dispose();
    splitCountController.dispose();
    splitCountFocusNode.dispose();
    for (var item in manualSplitItems) {
      item.dispose();
    }
    _debounceTimer?.cancel();
    super.dispose();
  }
}

class ManualSplitItem {
  final TextEditingController amountController = TextEditingController();
  final FocusNode amountFocusNode = FocusNode();
  final TextEditingController countController = TextEditingController(text: '1');
  final FocusNode countFocusNode = FocusNode();

  String _lastAmountText = '';
  String _lastCountText = '1';
  VoidCallback? _amountListener;
  VoidCallback? _countListener;

  bool get isInputValid {
    final amount = amountController.text.toNumSafe();
    final count = countController.text.toNumSafe();

    return amount != null && amount != 0 && count != null && count != 0;
  }

  void setupListeners(VoidCallback onInputChanged) {
    _amountListener = () {
      if (_lastAmountText != amountController.text) {
        _lastAmountText = amountController.text;
        onInputChanged();
      }
    };
    amountController.addListener(_amountListener!);

    _countListener = () {
      if (_lastCountText != countController.text) {
        _lastCountText = countController.text;
        onInputChanged();
      }
    };
    countController.addListener(_countListener!);
  }

  void teardownListeners() {
    if (_amountListener != null) {
      amountController.removeListener(_amountListener!);
    }
    if (_countListener != null) {
      countController.removeListener(_countListener!);
    }
  }

  void dispose() {
    teardownListeners();
    amountController.dispose();
    amountFocusNode.dispose();
    countController.dispose();
    countFocusNode.dispose();
  }
}
