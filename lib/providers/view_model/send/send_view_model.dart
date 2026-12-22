import 'dart:async';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_sender.dart'
    show payjoinSenderDustLimit, payjoinSenderFeeContribution;
import 'package:coconut_wallet/services/payjoin/payjoin_signer.dart';
import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/constants/dust_constants.dart';
import 'package:coconut_wallet/core/transaction/transaction_builder.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/extensions/double_extensions.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/taproot_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/transaction_draft.dart';
import 'package:coconut_wallet/model/wallet/wallet_address.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/node_provider/wallet_sync_watcher.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/utils/address_util.dart';
import 'package:coconut_wallet/utils/balance_format_util.dart';
import 'package:coconut_wallet/utils/fee_rate_mixin.dart';
import 'package:coconut_wallet/utils/fiat_input_quote.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/utils/wallet_util.dart';
import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';

typedef WalletInfoUpdateCallback =
    void Function(WalletItemBase walletItem, List<UtxoState> selectedUtxoList, bool isUtxoSelectionAuto);

enum AddressError {
  none,
  invalid,
  invalidNetworkAddress,
  duplicated,

  /// 라이트닝 인보이스·아크 주소. 온체인으로 못 보냄
  offchainPayment,

  /// 코코넛이 보낼 수 없는 형식(라이트닝 주소)
  unsupported;

  bool get isError => this != AddressError.none;
  bool get isNotError => this == AddressError.none;

  String getMessage() {
    switch (this) {
      case AddressError.invalid:
        return t.errors.address_error.invalid;
      case AddressError.duplicated:
        return t.errors.address_error.duplicated;
      case AddressError.offchainPayment:
        return t.errors.address_error.offchain_payment;
      case AddressError.unsupported:
        return t.errors.address_error.unsupported;
      case AddressError.invalidNetworkAddress:
        {
          if (NetworkType.currentNetworkType == NetworkType.testnet) {
            return t.errors.address_error.not_for_testnet;
          } else if (NetworkType.currentNetworkType == NetworkType.mainnet) {
            return t.errors.address_error.not_for_mainnet;
          } else if (NetworkType.currentNetworkType == NetworkType.regtest) {
            return t.errors.address_error.not_for_regtest;
          } else {
            throw "Unknown network type";
          }
        }
      case AddressError.none:
        return "";
    }
  }
}

/// 온체인 보내기에서 본 아크 지갑 상태
typedef SendArkWalletStatus = ({bool isUsable, bool isAdded, bool hasWallet, int spendableSats});

const SendArkWalletStatus _noArkWallet = (isUsable: true, isAdded: false, hasWallet: false, spendableSats: 0);

/// 라이트닝·아크 결제를 받았을 때 할 일
enum SendArkHandoffKind {
  /// 아크 지갑에서 보냄
  send,

  /// 잔액이 모자람. 아크 지갑을 열어 채우기
  lowBalance,

  /// 아크를 추가하지 않음. 오픈 스토어 아크 상세로
  addArk,

  /// 추가했지만 지갑이 없음. 지갑 만들기로
  createWallet,
}

/// 온체인 보내기에 들어온 라이트닝·아크 결제를 아크 지갑으로 넘길 때 띄울 팝업
class SendArkHandoff {
  const SendArkHandoff({
    required this.kind,
    required this.input,
    this.bitcoinAddress,
    this.bitcoinAmountSats,
    this.arkAmountSats,
    this.arkBalanceSats,
    this.showsAmounts = false,
    this.isInvoice = false,
  });

  final SendArkHandoffKind kind;

  /// 아크 보내기에 그대로 넘길 원래 값
  final String input;

  /// 비트코인 주소도 들어 있으면 비트코인으로 보내기와 고르기
  final String? bitcoinAddress;
  final int? bitcoinAmountSats;
  final int? arkAmountSats;

  /// 잔액이 모자랄 때 보여 줄 아크 잔액
  final int? arkBalanceSats;

  /// 두 길의 금액이 달라 금액을 함께 보여 줌
  final bool showsAmounts;

  /// 만료가 있는 라이트닝 인보이스
  final bool isInvoice;

  bool get offersBitcoin => bitcoinAddress != null;
}

enum AmountError {
  none,
  insufficientBalance,
  minimumAmount;

  bool get isError => this != AmountError.none;
  bool get isNotError => this == AmountError.none;

  String getMessage(BitcoinUnit currentUnit, {required int dustThreshold}) {
    switch (this) {
      case AmountError.insufficientBalance:
        return t.errors.insufficient_balance;
      case AmountError.minimumAmount:
        return t.alert.error_send.minimum_amount(
          amount: currentUnit.displayBitcoinAmount(dustThreshold + 1, withUnit: true),
        );
      case AmountError.none:
        return "";
    }
  }
}

class SendViewModel extends ChangeNotifier with FeeRateMixin {
  final WalletProvider _walletProvider;
  final SendInfoProvider _sendInfoProvider;
  final PreferenceProvider _preferenceProvider;
  final TransactionDraftRepository _transactionDraftRepository;
  final UtxoRepository _utxoRepository;
  final NodeProvider _nodeProvider;

  late final WalletSyncWatcher _walletSyncWatcher;
  bool _isDisposed = false;

  /// 선택한 지갑이 업데이트 중이면 UTXO 선택과 거래 생성을 기다림 (다른 지갑의 업데이트와는 무관)
  bool get isWalletSyncing => _walletSyncWatcher.isSyncing;

  int _excludedUtxoNonce = 0;
  SelectedUtxoExcludedStatus? _lastExcludedUtxoStatus;

  /// 업데이트 후 직접 고른 UTXO가 빠질 때마다 증가
  int get excludedUtxoNonce => _excludedUtxoNonce;
  SelectedUtxoExcludedStatus? get lastExcludedUtxoStatus => _lastExcludedUtxoStatus;

  // send_screen: _amountController, _feeRateController, _recipientPageController
  final Function(String) _onAmountTextUpdate;
  final Function(String) _onFeeRateTextUpdate;
  final Function(int) _onRecipientPageDeleted;

  late List<UtxoState> _allUtxos; // unspent, outgoing, incoming, locked 다 포함

  bool _isMaxMode = false;
  bool get isMaxMode => _isMaxMode;
  bool get isBatchMode => recipientList.length >= 2;

  // 수신자 정보
  List<RecipientInfo> _recipientList = [];
  List<RecipientInfo> get recipientList => _recipientList;

  int _currentIndex = 0;
  int get currentIndex => _currentIndex;
  int get lastIndex => _recipientList.length - 1;
  int get addRecipientCardIndex => _recipientList.length;

  bool _showAddressBoard = false;
  bool get showAddressBoard => _showAddressBoard;

  int _amountSum = 0;
  String get amountSumText => _currentUnit.displayBitcoinAmount(_amountSum, withUnit: true);

  WalletItemBase? _selectedWalletItem;
  bool _isUtxoSelectionAuto = true;

  /// 이번 송금에 대한 spend 경로 override. null = wallet 의 defaultSpendType 사용.
  /// 둘 다 가능한 지갑에 한해 send_screen 토글(미구현)에서 setter 호출.
  TaprootSpendType? _taprootSpendType;
  TaprootSpendType? get taprootSpendType => _taprootSpendType;
  bool get canChooseTaprootSpendType {
    final w = _selectedWalletItem;
    return w is TaprootWalletItem && w.canSpendBothPaths;
  }

  void setTaprootSpendType(TaprootSpendType type) {
    if (_taprootSpendType == type) return;
    _taprootSpendType = type;
    _buildTransaction();
    notifyListeners();
  }

  bool _isFeeSubtractedFromSendAmount = false;
  bool _previousIsFeeSubtractedFromSendAmount = false;
  bool get isFeeSubtractedFromSendAmount => _isFeeSubtractedFromSendAmount;

  List<UtxoState> _selectedUtxoList = [];
  List<UtxoState> get selectedUtxoList => _selectedUtxoList;
  int get selectedUtxoListLength => _selectedUtxoList.length;
  int get selectedUtxoAmountSum => _selectedUtxoList.fold<int>(0, (totalAmount, utxo) => totalAmount + utxo.amount);

  /// 사용자가 설정한 순서대로 정렬한 지갑 목록
  late List<WalletItemBase> _orderedRegisteredWallets;
  List<WalletItemBase> get orderedRegisteredWallets => _orderedRegisteredWallets;

  List<bool> _walletAddressNeedsUpdate = [];
  Map<int, WalletAddressInfo> _registeredWalletAddressMap = {};
  Map<int, WalletAddressInfo> get registeredWalletAddressMap => _registeredWalletAddressMap;

  WalletItemBase? get selectedWalletItem => _selectedWalletItem;

  int get selectedWalletId => _selectedWalletItem != null ? _selectedWalletItem!.id : -1;
  bool get isUtxoSelectionAuto => _isUtxoSelectionAuto;

  TransactionBuilder? _txBuilder;
  String _feeRateText = "";
  bool _hasSetFeeRate = false;
  String _changeAddressDerivationPath = "";

  int? _estimatedFee;
  int? get estimatedFeeInSats => _estimatedFee;
  double get _estimatedFeeByUnit {
    int estimatedFeeInInt = _estimatedFee ?? 0;
    return _currentUnit.fromSatoshi(estimatedFeeInInt);
  }

  bool _isFeeRateLowerThanMin = false;
  bool get isFeeRateLowerThanMin => _isFeeRateLowerThanMin;

  late bool? _isNetworkOn;
  late BitcoinUnit _currentUnit;
  final FiatInputQuoteNotifier _quotes;
  bool _isFiatMode = false;
  bool get isFiatMode => _isFiatMode;
  FiatCode get fiat => _quotes.fiat;
  FiatInputQuote? readQuote() => _quotes.readCurrent();
  int _confirmedBalance = 0;
  int _incomingBalance = 0;

  int get balance {
    return _isUtxoSelectionAuto ? _confirmedBalance : selectedUtxoAmountSum;
  }

  int get incomingBalance => _incomingBalance;

  AmountError _isAmountSumExceedsBalance = AmountError.none;
  AmountError _isLastAmountInsufficient = AmountError.none;

  String _finalErrorMessage = "";
  String get finalErrorMessage => _finalErrorMessage;

  bool get isTotalSendAmountExceedsBalance => _isAmountSumExceedsBalance.isError;
  bool get isLastAmountInsufficient => _isLastAmountInsufficient.isError;

  bool _showFeeBoard = false;
  bool get showFeeBoard => _showFeeBoard;

  bool get isBtcUnit => _currentUnit.isBtcUnit;
  BitcoinUnit get currentUnit => _currentUnit;
  bool get isSatsUnit => _currentUnit.isSatsUnit;

  bool get isNetworkOn => _isNetworkOn == true;
  num get _dustLimitDenominator => (_currentUnit.isBasedOnSatoshi ? 1 : 1e8);
  int get _dustThreshold =>
      _selectedWalletItem != null ? _selectedWalletItem!.walletType.addressType.dustThreshold : DustThresholds.p2wsh;
  bool get isAmountDisabled => _isMaxMode && _currentIndex == lastIndex;
  bool get isEstimatedFeeGreaterThanBalance => balance < (_estimatedFee ?? 0);
  bool get hasValidRecipient => validRecipientList.isNotEmpty;

  int? _unintendedDustFee;
  int? get unintendedDustFee => _unintendedDustFee;

  TransactionBuildResult? _txBuildResult;
  int? _transactionDraftId;

  List<RecipientInfo> get validRecipientList {
    return _recipientList
        .where(
          (e) =>
              e.address.isNotEmpty &&
              e.amount.isNotEmpty &&
              e.addressError.isNotError &&
              e.minimumAmountError.isNotError,
        )
        .toList();
  }

  Map<String, int> get recipientMap {
    final Map<String, int> recipientMap = {};
    for (final recipient in validRecipientList) {
      recipientMap[recipient.address] = _currentUnit.toSatoshi(double.parse(recipient.amount));
    }
    return recipientMap;
  }

  double get _amountSumExceptLast {
    double sumExceptLast = 0;
    for (int i = 0; i < lastIndex; ++i) {
      if (_recipientList[i].amount.isNotEmpty) {
        sumExceptLast += double.parse(_recipientList[i].amount);
      }
    }
    return sumExceptLast.roundTo8Digits();
  }

  bool _hasUnvalidatedInput = false;

  bool get isReadyToSend => amountInputsValid && _hasValidTransactionInputs;

  bool get _hasValidTransactionInputs {
    if (isWalletSyncing || _hasUnvalidatedInput) return false;
    if (_isAmountSumExceedsBalance.isError || _isLastAmountInsufficient.isError) {
      return false;
    }

    for (final recipient in _recipientList) {
      if (!recipient.isInputValid) {
        return false;
      }
    }

    if (_estimatedFee == null) {
      return false;
    }

    if ((double.tryParse(_feeRateText) ?? 0) < 0.1) {
      return false;
    }

    return true;
  }

  bool get isSelectedWalletNull => _selectedWalletItem == null;

  bool get _hasNoBlockingErrors => !isWalletWithoutMfp(_selectedWalletItem) && _finalErrorMessage.isEmpty;
  bool get canGoNext => _hasNoBlockingErrors && isReadyToSend;
  bool get canSaveDraft =>
      canUseTransactionDrafts && _hasNoBlockingErrors && _hasFixedAmounts && _hasValidTransactionInputs;

  /// 초기화를 비동기로 진행하므로 null이면 아직 초기화 완료 안된 것으로 판단.
  List<TransactionDraft>? _drafts;
  List<TransactionDraft>? get drafts => _drafts;
  bool? get hasDrafts => _drafts?.isNotEmpty;
  bool get isSaved => _transactionDraftId != null;
  bool get canUseTransactionDrafts => selectedWalletItem != null && !selectedWalletItem!.hasLocalKey;

  bool isMaxModeLastIndex(int index) {
    return _isMaxMode && index == lastIndex;
  }

  bool isAmountInsufficient(int index) {
    if (index != lastIndex) return false;
    return _isMaxMode && _recipientList[index].amount == '0';
  }

  final SendArkWalletStatus Function() _arkWalletStatus;

  bool isOwnAddress(String address) {
    for (WalletItemBase walletItem in _walletProvider.walletItemList) {
      if (_walletProvider.containsAddress(walletItem.id, address)) return true;
    }
    return false;
  }

  /// 라이트닝·아크 결제면 띄울 팝업을 돌려준다. 받는 사람이 여럿이거나, 온체인으로 보낼 수 있거나, 아크 지갑을 쓸 수 없는 빌드면 null
  SendArkHandoff? arkHandoffFor(String input) => SendViewModel.arkHandoff(
    input,
    NetworkType.currentNetworkType,
    isBatchMode: isBatchMode,
    ark: _arkWalletStatus(),
  );

  @visibleForTesting
  static SendArkHandoff? arkHandoff(
    String input,
    NetworkType network, {
    required bool isBatchMode,
    required SendArkWalletStatus ark,
  }) {
    final request = ArkPaymentRequest.parse(input, network);
    if (!request.isPayable || !request.hasArkOrLightning || isBatchMode || !ark.isUsable) return null;
    final bitcoinAmount = request.kind == ArkPaymentRequestKind.bip321 ? request.amountSats : null;
    final arkAmount = request.invoiceAmountSats ?? bitcoinAmount;
    final isInvoice = request.lightningInvoice != null;
    final lowBalance = ark.hasWallet && isInvoice && arkAmount != null && ark.spendableSats < arkAmount;
    final kind =
        !ark.isAdded
            ? SendArkHandoffKind.addArk
            : !ark.hasWallet
            ? SendArkHandoffKind.createWallet
            : lowBalance
            ? SendArkHandoffKind.lowBalance
            : SendArkHandoffKind.send;
    if (kind != SendArkHandoffKind.send && request.bitcoinAddress != null) return null;
    return SendArkHandoff(
      kind: kind,
      input: request.raw,
      bitcoinAddress: request.bitcoinAddress,
      bitcoinAmountSats: bitcoinAmount,
      arkAmountSats: arkAmount,
      arkBalanceSats: lowBalance ? ark.spendableSats : null,
      showsAmounts: request.bitcoinAddress != null && bitcoinAmount != null && arkAmount != bitcoinAmount,
      isInvoice: isInvoice,
    );
  }

  /// 온체인으로 못 보내는 라이트닝·아크 값이면 그 오류. 온체인 주소로 검사할 값이면 null
  @visibleForTesting
  static AddressError? offchainPaymentError(String input, NetworkType network) {
    final request = ArkPaymentRequest.parse(input, network);
    if (request.bitcoinAddress != null) return null;
    if (request.problem == ArkPaymentRequestProblem.lightningAddress) return AddressError.unsupported;
    final isOffchain = request.hasArkOrLightning || _offchainProblems.contains(request.problem);
    return isOffchain ? AddressError.offchainPayment : null;
  }

  static const _offchainProblems = {
    ArkPaymentRequestProblem.invoiceExpired,
    ArkPaymentRequestProblem.invoiceNetwork,
    ArkPaymentRequestProblem.arkNetwork,
    ArkPaymentRequestProblem.bolt12,
    ArkPaymentRequestProblem.lnurl,
  };

  static SendArkWalletStatus _noArkWalletStatus() => _noArkWallet;

  SendViewModel(
    this._walletProvider,
    this._sendInfoProvider,
    this._preferenceProvider,
    this._transactionDraftRepository,
    this._utxoRepository,
    this._nodeProvider,
    this._isNetworkOn,
    this._onAmountTextUpdate,
    this._onFeeRateTextUpdate,
    this._onRecipientPageDeleted,
    int? walletId,
    SendEntryPoint sendEntryPoint,
    this._transactionDraftId,
    List<UtxoState>? selectedUtxoList,
    this._quotes, {
    SendArkWalletStatus Function() arkWalletStatus = _noArkWalletStatus,
  }) : _arkWalletStatus = arkWalletStatus {
    _sendInfoProvider.clear();
    _sendInfoProvider.setSendEntryPoint(sendEntryPoint);
    _currentUnit = _preferenceProvider.currentUnit;
    _walletSyncWatcher = WalletSyncWatcher(_nodeProvider, _onWalletSyncChanged);

    if (walletId != null) {
      final walletIndex = _walletProvider.walletItemList.indexWhere((e) => e.id == walletId);
      if (walletIndex != -1) {
        _initializeWithSelectedWallet(walletIndex);
      }
    }

    _recipientList = [RecipientInfo()];
    _quotes.addListener(_onQuoteChanged);

    if (walletId != null && selectedUtxoList != null) {
      final hasSelectedUtxos = selectedUtxoList.isNotEmpty;

      _isUtxoSelectionAuto = !hasSelectedUtxos;
      if (hasSelectedUtxos) {
        _selectedUtxoList = List<UtxoState>.from(selectedUtxoList);
        _buildTransaction();
      }
    }

    _setRecommendedFees();

    _loadDrafts();
  }

  List<WalletItemBase> _getOrderedRegisteredWallets() {
    final walletList = _walletProvider.walletItemList;
    final order = _preferenceProvider.walletOrder;

    if (order.isEmpty) {
      return walletList;
    }

    final validOrder = order.where((id) => walletList.any((e) => e.id == id)).toList();
    final ordered = validOrder.map((id) => walletList.firstWhere((e) => e.id == id)).toList();
    final remaining = walletList.where((e) => !validOrder.contains(e.id)).toList();
    return [...ordered, ...remaining];
  }

  void _initRegisteredWalletsAddress() {
    if (_selectedWalletItem == null) {
      return;
    }

    final selectedWallet = _selectedWalletItem!;
    final walletAddressMap = _walletProvider.getReceiveAddressMap();
    // The bulk lookup omits wallets whose first receive address is not generated yet.
    // Use the individual lookup to initialize those addresses, and ignore stale order IDs.
    final wallets = [selectedWallet, ..._orderedRegisteredWallets.where((wallet) => wallet.id != selectedWallet.id)];
    _registeredWalletAddressMap = {
      for (final wallet in wallets)
        wallet.id: WalletAddressInfo(
          walletAddress: walletAddressMap[wallet.id] ?? _walletProvider.getReceiveAddress(wallet.id),
          name: wallet.name,
        ),
    };

    _walletAddressNeedsUpdate = List.filled(_registeredWalletAddressMap.length, false);
  }

  void _initializeWithSelectedWallet(int index) {
    if (index == -1) return;
    if (_selectedWalletItem != null && _selectedWalletItem!.id == _walletProvider.walletItemList[index].id) return;

    _orderedRegisteredWallets = _getOrderedRegisteredWallets();
    _selectedWalletItem = _walletProvider.walletItemList[index];
    if (_selectedWalletItem!.hasLocalKey) {
      _transactionDraftId = null;
      _sendInfoProvider.setUnsignedDraftId(null);
      _drafts = [];
    }
    _initRegisteredWalletsAddress();
    _sendInfoProvider.setWalletId(_selectedWalletItem!.id);
    _changeAddressDerivationPath = _walletProvider.getChangeAddress(_selectedWalletItem!.id).derivationPath;

    _allUtxos = _walletProvider.getUtxoList(_selectedWalletItem!.id);
    _walletSyncWatcher.watch(_selectedWalletItem!.id);

    _isUtxoSelectionAuto = !_preferenceProvider.isManualUtxoSelectionMode;
    _initBalances(_allUtxos);

    // per-send override 리셋. Builder 가 wallet 의 defaultSpendType 으로 자동 해석함.
    if (_selectedWalletItem is TaprootWalletItem) {
      _taprootSpendType = (_selectedWalletItem! as TaprootWalletItem).defaultSpendType;
    }
  }

  void _onWalletSyncChanged(bool isSyncing) {
    if (_isDisposed) return;
    if (!isSyncing) _reloadUtxos();
    notifyListeners();
  }

  /// 업데이트가 끝난 UTXO 상태로 잔액과 선택을 다시 맞추고 거래를 다시 만듦
  void _reloadUtxos() {
    final wallet = _selectedWalletItem;
    if (wallet == null) return;
    _allUtxos = _walletProvider.getUtxoList(wallet.id);
    _initBalances(_allUtxos);
    if (!_isUtxoSelectionAuto && _selectedUtxoList.isNotEmpty) {
      final (validatedUtxoList, excludedStatus) = _utxoRepository.getValidatedSelectedUtxoList(
        wallet.id,
        _selectedUtxoList.map((utxo) => utxo.utxoId).toList(),
      );
      _selectedUtxoList = validatedUtxoList;
      if (excludedStatus != null) {
        _lastExcludedUtxoStatus = excludedStatus;
        _excludedUtxoNonce++;
      }
    }
    _buildTransaction();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _quotes.dispose();
    _walletSyncWatcher.dispose();
    super.dispose();
  }

  void setIsUtxoSelectionAuto(bool value) {
    _isUtxoSelectionAuto = value;
    _buildTransaction();
  }

  void setSelectedUtxoList(List<UtxoState> list) {
    _isUtxoSelectionAuto = false;
    _selectedUtxoList = list;
    _buildTransaction();
  }

  TransactionDraft _getDraft(int draftId) {
    final draft = _transactionDraftRepository.getUnsignedTransactionDraft(draftId);
    if (draft == null) {
      throw StateError('Transaction draft not found: $draftId');
    }
    return draft;
  }

  /// TransactionDraft를 로드하여 SendViewModel 상태에 반영
  /// 사용불가 UTXO가 제외된 경우 해당 상태를 반환 (토스트 표시용)
  SelectedUtxoExcludedStatus? loadTransactionDraft(int draftId) {
    final draft = _getDraft(draftId);

    // 1. 지갑 선택 및 초기화
    final walletIndex = _walletProvider.walletItemList.indexWhere((e) => e.id == draft.walletId);
    if (walletIndex == -1) return null;
    if (_walletProvider.walletItemList[walletIndex].hasLocalKey) {
      throw StateError('Transaction drafts are not supported for hot wallets');
    }
    _initializeWithSelectedWallet(walletIndex);

    final (validatedUtxoList, excludedUtxoStatus) = _utxoRepository.getValidatedSelectedUtxoList(
      _selectedWalletItem!.id,
      draft.selectedUtxoIds.toList(),
    );

    // 2. Draft ID 설정
    _sendInfoProvider.setUnsignedDraftId(draft.id);

    _isFiatMode = false; // The draft replaces all recipients and their transient input.

    // 3. 비트코인 단위 설정 (수신자 금액 변환 전에 먼저 설정)
    if (draft.bitcoinUnit != null && draft.bitcoinUnit != _currentUnit) {
      _currentUnit = draft.bitcoinUnit!;
    }

    // 4. 수신자 목록 설정 (sats → 현재 단위 문자열로 변환)
    _recipientList =
        draft.recipients.map((r) {
          final recipient = RecipientInfo(address: r.address);
          _setExternalAmount(recipient, r.amount);
          return recipient;
        }).toList();

    // 5. 수수료율 설정 (setFeeRateText 대신 직접 설정하여 _buildTransaction 중복 호출 방지)
    _feeRateText = draft.feeRate.toString();
    try {
      final feeRateValue = double.parse(_feeRateText);
      _isFeeRateLowerThanMin = minimumFeeRate != null && feeRateValue < minimumFeeRate!;
    } catch (e) {
      Logger.error(e);
      _isFeeRateLowerThanMin = false;
    }

    // 6. UTXO 선택 모드 및 목록 설정 (_getDraft에서 검증된 목록 활용)
    if (validatedUtxoList.isNotEmpty) {
      _isUtxoSelectionAuto = false;
      _selectedUtxoList = validatedUtxoList;
    } else if (excludedUtxoStatus != null) {
      _isUtxoSelectionAuto = false;
      _selectedUtxoList.clear();
    } else {
      _isUtxoSelectionAuto = true;
    }

    // 7. 수수료 차감 설정
    _isFeeSubtractedFromSendAmount = draft.isFeeSubtractedFromSendAmount == true;

    // 8. 모두 보내기 모드 설정 (setMaxMode 대신 직접 설정하여 _buildTransaction 중복 호출 방지)
    _isMaxMode = draft.isMaxMode && _recipientList.isNotEmpty && !_recipientList.last._blockedUntilEdit;
    if (_isMaxMode) {
      _previousIsFeeSubtractedFromSendAmount = _isFeeSubtractedFromSendAmount;
      _isFeeSubtractedFromSendAmount = true;
    }

    // 9. 모두 보내기 모드면 마지막 수신자 금액 재계산
    if (_isMaxMode) {
      _adjustLastReceiverAmount(recipientIndex: lastIndex);
    }
    // 불러온 초안은 이전 수동 입력의 검증 대기 상태를 대체한다.
    _hasUnvalidatedInput = false;
    // 10. 트랜잭션 빌드 (딱 1번만 호출)
    _buildTransaction();
    _transactionDraftId = draftId;

    // 11. 유효성 검증 상태 업데이트
    _updateAmountValidationState();

    // 12. UI 상태 업데이트
    _showAddressBoard = false;
    _showFeeBoard = recipientList.length > 1 || recipientList.any((r) => r.amount.isNotEmpty && r.address.isNotEmpty);

    // 13. 페이지 초기화 및 컨트롤러 동기화
    _currentIndex = 0;
    _onRecipientPageDeleted(0);
    _syncAmountInput();
    _onFeeRateTextUpdate(_feeRateText);

    notifyListeners();

    return excludedUtxoStatus;
  }

  void _setEstimatedFee(int? estimatedFee) {
    _estimatedFee = estimatedFee;

    if (_isMaxMode) {
      _adjustLastReceiverAmount();
    } else {
      _updateAmountValidationState();
    }
  }

  void _buildTransaction() {
    if (_hasUnvalidatedInput) return;
    if (_selectedWalletItem == null ||
        !hasValidRecipient ||
        _feeRateText.isEmpty ||
        _feeRateText == "0" ||
        _changeAddressDerivationPath.isEmpty) {
      _setEstimatedFee(null);
      notifyListeners();
      return;
    }

    final feeRate = double.parse(_feeRateText);
    _txBuilder = TransactionBuilder(
      availableUtxos:
          _isUtxoSelectionAuto
              ? _allUtxos.where((utxo) => utxo.status == UtxoStatus.unspent).toList()
              : _selectedUtxoList,
      recipients: _getRecipientMapForTx(recipientMap),
      feeRate: feeRate,
      changeDerivationPath: _changeAddressDerivationPath,
      walletItemBase: _selectedWalletItem!,
      isFeeSubtractedFromAmount: _isFeeSubtractedFromSendAmount,
      isUtxoFixed: !_isUtxoSelectionAuto,
      scriptPathPolicy:
          (_taprootSpendType == TaprootSpendType.scriptPath)
              ? (_selectedWalletItem! as TaprootWalletItem).defaultPolicy!
              : null,
    );

    _txBuildResult = _txBuilder!.build();
    _setEstimatedFee(_txBuildResult!.estimatedFee - (_txBuildResult!.unintendedDustFee ?? 0));
    _setUnintendedDustFee((_txBuildResult!.unintendedDustFee ?? 0) == 0 ? null : _txBuildResult!.unintendedDustFee);
    _updateFinalErrorMessage();
    Logger.log(_txBuilder.toString());
  }

  void _setUnintendedDustFee(int? unintendedDustFee) {
    if (_unintendedDustFee == unintendedDustFee) return;
    _unintendedDustFee = unintendedDustFee;
    notifyListeners();
  }

  void _updateWalletAddressList() {
    for (int i = 0; i < _walletAddressNeedsUpdate.length; ++i) {
      if (!_walletAddressNeedsUpdate[i]) continue;
      final walletId = _registeredWalletAddressMap.keys.toList()[i];
      final nextAddressIndex = _registeredWalletAddressMap.entries.toList()[i].value.walletAddress.index + 1;
      final walletListItem = _walletProvider.getWalletById(walletId);
      final walletAddress = _walletProvider.generateAddress(walletListItem.walletBase, nextAddressIndex, false);
      _registeredWalletAddressMap[walletListItem.id] = WalletAddressInfo(
        walletAddress: walletAddress,
        name: _registeredWalletAddressMap[walletListItem.id]!.name,
      );

      _walletAddressNeedsUpdate[i] = false;
    }

    notifyListeners();
  }

  void markWalletAddressForUpdate(int index) {
    _walletAddressNeedsUpdate[index] = true;
  }

  Future<void> refreshRecommendedFees() async {
    if (recommendedFeeFetchStatus == RecommendedFeeFetchStatus.fetching) return;
    await _setRecommendedFees();
  }

  Future<bool> _setRecommendedFees() async {
    return fetchRecommendedFees(
      currentFeeRateText: _feeRateText,
      defaultLevel: _preferenceProvider.defaultFeeLevel,
      onDefaultFeeRateSet: (text) {
        if (_transactionDraftId != null) return;
        // 추천값이 오기 전에 직접 입력한 값은 그대로 두고, 새로 받은 최소 추천값으로 다시 계산한다.
        if (_hasSetFeeRate) {
          setFeeRateText(_feeRateText);
          return;
        }
        _onFeeRateTextUpdate(text);
        setFeeRateText(text);
      },
    );
  }

  void setCurrentPage(int index) {
    _currentIndex = index;

    // 수신자 추가가 표시되어 있으면 주소 보드를 닫는다.
    if (index == recipientList.length) {
      setShowAddressBoard(false);
    }
    _syncAmountInput();
    notifyListeners();
  }

  void setShowAddressBoard(bool isEnabled) {
    if (_showAddressBoard == isEnabled) return;
    _showAddressBoard = isEnabled;
    if (_showAddressBoard) _updateWalletAddressList();
    notifyListeners();
  }

  void _adjustLastReceiverAmount({int? recipientIndex}) {
    assert(_isMaxMode);
    double amountSumExceptLast = _amountSumExceptLast;
    int estimatedFeeInSats = _estimatedFee ?? 0;
    int maxBalanceInSats = balance - _currentUnit.toSatoshi(amountSumExceptLast) - estimatedFeeInSats;
    _recipientList[lastIndex].amount =
        maxBalanceInSats > _dustThreshold
            ? (_currentUnit.isBasedOnSatoshi
                    ? maxBalanceInSats
                    : UnitUtil.convertSatoshiToBitcoinString(maxBalanceInSats))
                .toString()
            : "0";

    if (_currentIndex == lastIndex) {
      _syncAmountInput();
    }

    _updateAmountValidationState(recipientIndex: recipientIndex);
  }

  void setMaxMode(bool isEnabled, {bool skipAmountReset = false}) {
    if (_isMaxMode == isEnabled) return;

    if (isEnabled) {
      _leaveFiatMode();
      _recipientList[lastIndex]._blockedUntilEdit = false;
    }
    _isMaxMode = isEnabled;
    if (_isMaxMode) {
      _adjustLastReceiverAmount(recipientIndex: lastIndex);
      _previousIsFeeSubtractedFromSendAmount = _isFeeSubtractedFromSendAmount;
      _isFeeSubtractedFromSendAmount = true;
    } else {
      /// maxMode 꺼지면 마지막 수신자 금액 초기화 (skipAmountReset이 true면 스킵)
      if (!skipAmountReset) {
        if (_recipientList.isNotEmpty && lastIndex >= 0) {
          _recipientList[lastIndex].amount = "";
          if (_currentIndex == lastIndex) {
            _syncAmountInput();
          }
        }
      }
      _isFeeSubtractedFromSendAmount = _previousIsFeeSubtractedFromSendAmount;
    }

    _validateRecipientInputs();
    vibrateLight();
    notifyListeners();
  }

  void addRecipient() {
    final newList = [..._recipientList, RecipientInfo(address: '', amount: '')];
    _recipientList = newList;
    _updateFinalErrorMessage();
    vibrateLight();
    notifyListeners();
  }

  void deleteRecipient() {
    _recipientList.removeAt(_currentIndex);
    _recipientList = [..._recipientList];
    if (lastIndex >= 0) _currentIndex = lastIndex;
    if (_isMaxMode && _recipientList.isNotEmpty) {
      final maxRecipient = _recipientList.last;
      maxRecipient._fiatText = '';
      maxRecipient._pendingFiat = false;
      maxRecipient._blockedUntilEdit = false;
      if (_recipientList.length == 1) _leaveFiatMode();
    }
    setCurrentPage(_currentIndex);
    _onRecipientPageDeleted(_currentIndex);

    _validateRecipientInputs();
    vibrateLight();
    notifyListeners();
  }

  void updateFeeBoardVisibility() {
    if (_showFeeBoard) return;

    _showFeeBoard = hasValidRecipient;
    if (_showFeeBoard) _buildTransaction();
    notifyListeners();
  }

  void _updateFinalErrorMessage() {
    String message = "";
    // [전체] 충분하지 않은 Balance 입력 > [수신자] dust 보다 적은 금액을 입력 > [마지막 수신자] 전송 금액 - 예상 수수료가 dustLimit보다 크지 않음 > [수신자] 주소에 에러가 있는 경우 > 최소값보다 낮은 수수료 입력
    if (_isAmountSumExceedsBalance.isError) {
      message = _isAmountSumExceedsBalance.getMessage(currentUnit, dustThreshold: _dustThreshold);
    } else if (_recipientList.any((r) => r.minimumAmountError.isError)) {
      message = AmountError.minimumAmount.getMessage(currentUnit, dustThreshold: _dustThreshold);
    } else if (_isLastAmountInsufficient.isError) {
      message = _isLastAmountInsufficient.getMessage(currentUnit, dustThreshold: _dustThreshold);
    } else if (_recipientList.any((r) => r.addressError.isError)) {
      int addressErrorIndex = _recipientList.indexWhere((r) => r.addressError.isError);
      if (addressErrorIndex != -1) {
        message = _recipientList[addressErrorIndex].addressError.getMessage();
      }
    } else if (_txBuildResult?.exception != null && _recipientList.every((r) => r.isInputValid)) {
      // 모든 수신자 카드 amount, address가 유효한 경우에만 메시지 보여주기
      message = _txBuildResult!.exception.toString();
    }

    _finalErrorMessage = message;
    notifyListeners();
  }

  void checkAndSetDuplicationError() {
    // 주소별 갯수 집계
    final Map<String, int> addressCount = {};
    for (final recipient in _recipientList) {
      if (recipient.address.isEmpty) continue;
      addressCount[recipient.address] = (addressCount[recipient.address] ?? 0) + 1;
    }

    for (int i = 0; i < _recipientList.length; i++) {
      final recipient = _recipientList[i];
      if (recipient.address.isEmpty) continue;
      if (recipient.addressError != AddressError.none && recipient.addressError != AddressError.duplicated) {
        // 중복 오류가 아닌 다른 오류는 건드리지 않음
        continue;
      }

      if (addressCount[recipient.address]! >= 2) {
        // 중복인 경우 duplicated 오류 설정
        _setAddressError(AddressError.duplicated, i);
      } else {
        // 더 이상 중복이 아니면 오류 해제
        _setAddressError(AddressError.none, i);
      }
    }
  }

  /// recipientIndex 유효성 검사
  bool _isValidRecipientIndex(int recipientIndex, String methodName) {
    if (recipientIndex < 0 || recipientIndex >= _recipientList.length) {
      debugPrint(
        '$methodName: Invalid recipientIndex $recipientIndex, _recipientList.length: ${_recipientList.length}',
      );
      return false;
    }
    return true;
  }

  void setPayjoinUri(String? bip21, int recipientIndex) {
    if (recipientIndex < 0 || recipientIndex >= _recipientList.length) return;
    _recipientList[recipientIndex].payjoinUri = bip21;
  }

  /// 받는 주소가 페이조인을 지원할 때 이 지갑이 쓸 수 있는지, 지원하지 않으면 null
  bool? payjoinUsableFor(int recipientIndex) {
    if (recipientIndex < 0 || recipientIndex >= _recipientList.length) return null;
    final recipient = _recipientList[recipientIndex];
    final uri = recipient.payjoinUri;
    if (uri == null || parseBip21Uri(uri).address != recipient.address) return null;
    if (isPayjoinToSendingWallet(recipientIndex)) return null;
    final wallet = _selectedWalletItem;
    return _recipientList.length == 1 && wallet != null && payjoinSignerOf(wallet) != null;
  }

  bool get payjoinNeedsFallbackConfirm {
    final transaction = _txBuildResult?.transaction;
    if (_payjoinUriForSend == null || transaction == null) return false;
    final cap = payjoinSenderFeeContribution(double.tryParse(_feeRateText) ?? 1);
    return !transaction.outputs.any(
      (output) => output.isChangeOutput == true && output.amount >= cap + payjoinSenderDustLimit,
    );
  }

  void sendWithoutPayjoin() {
    for (final recipient in _recipientList) {
      recipient.payjoinUri = null;
    }
    notifyListeners();
  }

  bool isPayjoinToSendingWallet(int recipientIndex) {
    if (recipientIndex < 0 || recipientIndex >= _recipientList.length) return false;
    final recipient = _recipientList[recipientIndex];
    final wallet = selectedWalletItem;
    if (recipient.payjoinUri == null || wallet == null) return false;
    return _walletProvider.containsAddress(wallet.id, recipient.address);
  }

  String? get _payjoinUriForSend {
    final wallet = _selectedWalletItem;
    return payjoinUriForSend(
      recipients: _recipientList,
      canSignPayjoin:
          wallet != null &&
          payjoinSignerOf(wallet) != null &&
          !_recipientList.indexed.any((e) => isPayjoinToSendingWallet(e.$1)),
    );
  }

  void setAddressText(String text, int recipientIndex) {
    if (!_isValidRecipientIndex(recipientIndex, 'setAddressText')) return;
    if (_recipientList[recipientIndex].address == text) return;
    _recipientList[recipientIndex].address = text;
    if (text.isEmpty) {
      _txBuildResult = null;
    }
    _invalidateRecipientCalculation();
  }

  String _bitcoinAmount(int sats) =>
      _currentUnit.isBasedOnSatoshi
          ? sats.toString()
          : normalizeNumTextForNumParsing(BalanceFormatUtil.formatSatoshiToBtcInputText(sats));

  int? _sats(RecipientInfo recipient) {
    if (recipient.amount.isEmpty) return null;
    return _currentUnit.isBasedOnSatoshi
        ? int.tryParse(recipient.amount)
        : UnitUtil.convertBitcoinStringToSatoshi(recipient.amount);
  }

  bool usesFiatInput(int index) => _isFiatMode && !isMaxModeLastIndex(index);

  String amountInputText(int index) {
    final recipient = _recipientList[index];
    if (usesFiatInput(index)) return recipient._fiatText;
    return recipient.amount.replaceAll('.', NumberFormatConfig.instance.decimalSeparator);
  }

  String? amountLineText(int index) {
    final quote = _quotes.value;
    if (quote == null) return null;
    final sats = _sats(_recipientList[index]) ?? 0;
    return usesFiatInput(index)
        ? '≈ ${_currentUnit.displayBitcoinAmount(sats, withUnit: true)}'
        : '≈ ${quote.formatFiat(sats)}';
  }

  /// Sats at the last Next or Sign tap. Coming back with the same sats goes on even while the price is out.
  List<int?>? _sentSats;

  bool get amountInputsValid =>
      (!_isFiatMode || readQuote() != null || listEquals(_sentSats, _recipientList.map(_sats).toList())) &&
      _hasFixedAmounts;

  bool get _hasFixedAmounts {
    for (final recipient in _recipientList) {
      if (recipient._blockedUntilEdit || recipient._pendingFiat) return false;
      if (_isFiatMode && (_sats(recipient) ?? 0) <= 0) return false;
    }
    return true;
  }

  void _syncAmountInput() {
    _onAmountTextUpdate(_currentIndex < _recipientList.length ? amountInputText(_currentIndex) : '');
  }

  bool swapAmountUnit() {
    if (_currentIndex >= _recipientList.length || isAmountDisabled) return false;
    if (_isFiatMode) {
      _leaveFiatMode();
    } else {
      final quote = _quotes.refresh();
      if (quote == null) return false;
      _isFiatMode = true;
      for (var i = 0; i < _recipientList.length; i++) {
        if (isMaxModeLastIndex(i)) continue;
        final recipient = _recipientList[i];
        final sats = _sats(recipient);
        recipient._fiatText = sats == null ? '' : quote.fiatInputText(sats);
      }
      _syncAmountInput();
    }
    notifyListeners();
    return true;
  }

  void _leaveFiatMode() {
    if (!_isFiatMode) return;
    _isFiatMode = false;
    for (final recipient in _recipientList) {
      if (recipient._pendingFiat || (recipient._fiatText.isNotEmpty && (_sats(recipient) ?? 0) <= 0)) {
        recipient.amount = '';
        recipient._blockedUntilEdit = true;
      }
      recipient._pendingFiat = false;
      recipient._fiatText = '';
    }
    _syncAmountInput();
  }

  void editAmount(String text) {
    if (_currentIndex >= _recipientList.length || isAmountDisabled) return;
    final recipient = _recipientList[_currentIndex];
    if (_isFiatMode) {
      final quote = _quotes.refresh();
      final sats = quote?.satsFromFiatText(text);
      if (quote != null && text.isNotEmpty && sats == null) {
        _syncAmountInput();
        return;
      }
      recipient._fiatText = text;
      recipient._pendingFiat = text.isNotEmpty && quote == null;
      recipient._blockedUntilEdit = false;
      _setFiatSats(recipient, sats);
      _syncAmountInput();
    } else {
      _editBitcoin(recipient, normalizeNumTextForNumParsing(text));
    }
    _invalidateRecipientCalculation();
    if (recipient.amount.isEmpty) _updateAmountValidationState(recipientIndex: _currentIndex);
  }

  void finishAmountEditing() {
    if (_currentIndex >= _recipientList.length) return;
    final recipient = _recipientList[_currentIndex];
    if (usesFiatInput(_currentIndex)) {
      if (!recipient._fiatText.endsWith(NumberFormatConfig.instance.decimalSeparator)) return;
      recipient._fiatText = recipient._fiatText.substring(0, recipient._fiatText.length - 1);
    } else if (recipient.amount.endsWith('.')) {
      recipient.amount = recipient.amount.substring(0, recipient.amount.length - 1);
    } else {
      return;
    }
    _syncAmountInput();
  }

  void _setFiatSats(RecipientInfo recipient, int? sats) {
    recipient.amount = sats == null || sats == 0 ? '' : _bitcoinAmount(sats);
  }

  void _onQuoteChanged() {
    final quote = _quotes.value;
    var converted = false;
    if (_isFiatMode && quote != null) {
      for (final recipient in _recipientList.where((r) => r._pendingFiat)) {
        recipient._pendingFiat = false;
        final sats = quote.satsFromFiatText(recipient._fiatText);
        _setFiatSats(recipient, sats);
        if (sats == null) {
          recipient._fiatText = '';
          recipient._blockedUntilEdit = true;
          if (_currentIndex < _recipientList.length && identical(recipient, _recipientList[_currentIndex])) {
            _syncAmountInput();
          }
        }
        converted = true;
      }
    }
    if (converted) {
      final alreadyValidated = !_hasUnvalidatedInput;
      _invalidateRecipientCalculation();
      if (alreadyValidated) _validateRecipientInputs();
    } else {
      notifyListeners();
    }
  }

  void _setExternalAmount(RecipientInfo recipient, int satoshi) {
    final sats = UnitUtil.satsInRange(satoshi);
    recipient._blockedUntilEdit = sats == null;
    recipient.amount = sats == null ? '' : _bitcoinAmount(sats);
  }

  /// A BIP21 amount or P2P prefill is already fixed in sats.
  void setAmountText(int satoshi, int recipientIndex, {bool validate = true}) {
    if (!_isValidRecipientIndex(recipientIndex, 'setAmountText')) return;
    _leaveFiatMode();
    final recipient = _recipientList[recipientIndex];
    _setExternalAmount(recipient, satoshi);
    if (recipient._blockedUntilEdit && isMaxModeLastIndex(recipientIndex)) {
      setMaxMode(false, skipAmountReset: true);
    }
    if (_currentIndex == recipientIndex) _syncAmountInput();
    _invalidateRecipientCalculation();
    if (validate) _validateRecipientInputs();
  }

  void setFeeRateText(String feeRate) {
    _hasSetFeeRate = true;
    _feeRateText = feeRate;

    try {
      var feeRateValue = double.parse(feeRate);
      _isFeeRateLowerThanMin = minimumFeeRate != null && feeRateValue < minimumFeeRate!;
    } catch (e) {
      Logger.error(e);
      _isFeeRateLowerThanMin = false;
    }

    _buildTransaction();
    notifyListeners();
  }

  void toggleUnit() {
    // The toolbar cycles the bitcoin unit, also in fiat mode. Only swapAmountUnit changes the input currency.
    try {
      final prevUnit = _currentUnit;
      _currentUnit = _currentUnit.next;
      for (RecipientInfo recipient in recipientList) {
        if (recipient.amount.isNotEmpty && recipient.amount != '0') {
          final satoshi = prevUnit.toSatoshi(double.parse(recipient.amount));
          final converted = _currentUnit.fromSatoshi(satoshi);
          recipient.amount = _currentUnit.isBasedOnSatoshi ? converted.toInt().toString() : converted.toString();

          if (recipient.amount.contains('e')) {
            recipient.amount = double.parse(recipient.amount).toStringAsFixed(8);
          }
        }
      }

      if (currentIndex != recipientList.length) {
        _syncAmountInput();
      }

      vibrateLight();
      notifyListeners();
    } catch (e) {
      Logger.error(e);
    }
  }

  void setIsFeeSubtractedFromSendAmount(bool isEnabled) {
    if (_isFeeSubtractedFromSendAmount == isEnabled) return;
    _isFeeSubtractedFromSendAmount = isEnabled;
    _buildTransaction();
    _updateAmountValidationState();
    notifyListeners();
  }

  void _editBitcoin(RecipientInfo recipient, String text) {
    if (text.startsWith('.')) text = '0$text';
    final normalized = text.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    final valid =
        text.isEmpty ||
        (_currentUnit.isBasedOnSatoshi ? RegExp(r'^\d+$').hasMatch(text) : RegExp(r'^\d+(\.\d*)?$').hasMatch(text));
    final parts = (_currentUnit.isBasedOnSatoshi ? normalized : text).split('.');
    if (valid &&
        (parts.first.length > (_currentUnit.isBasedOnSatoshi ? 16 : 8) ||
            (parts.length == 2 && parts.last.length > 8))) {
      _syncAmountInput();
      return;
    }
    recipient._blockedUntilEdit = !valid;
    recipient.amount = valid ? normalized : '';
    if (valid && _currentUnit.isBasedOnSatoshi && normalized != text) _syncAmountInput();
  }

  void _invalidateRecipientCalculation() {
    _hasUnvalidatedInput = true;
    _txBuildResult = null;
    _estimatedFee = null;
    _unintendedDustFee = null;
    _finalErrorMessage = '';
    notifyListeners();
  }

  void validateAllFieldsOnFocusLost() => _validateRecipientInputs();

  // 입력 방식과 포커스 이동 여부에 관계없이 검증 및 수수료 상태를 갱신한다.
  void _validateRecipientInputs() {
    _hasUnvalidatedInput = false;
    if (_isMaxMode) _adjustLastReceiverAmount();
    for (int i = 0; i < _recipientList.length; ++i) {
      _updateAmountValidationState(recipientIndex: i);
      validateAddress(_recipientList[i].address, i);
    }
    checkAndSetDuplicationError();
    _showFeeBoard = _showFeeBoard || hasValidRecipient;
    _buildTransaction();
  }

  void setIsNetworkOn(bool? isNetworkOn) {
    _isNetworkOn = isNetworkOn;
    if (isNetworkOn == true && recommendedFeeFetchStatus == RecommendedFeeFetchStatus.failed) {
      refreshRecommendedFees();
    }
    notifyListeners();
  }

  void _initBalances(List<UtxoState> allUtxos) {
    if (_selectedWalletItem == null) {
      return;
    }

    int unspentBalance = 0, incomingBalance = 0;
    for (UtxoState utxo in allUtxos) {
      if (utxo.status == UtxoStatus.unspent) {
        unspentBalance += utxo.amount;
      } else if (utxo.status == UtxoStatus.incoming) {
        incomingBalance += utxo.amount;
      }
    }

    _confirmedBalance = unspentBalance;
    _incomingBalance = incomingBalance;
  }

  void _updateAmountSum() {
    double amountSum = recipientList
        .where((r) => r.amount.isNotEmpty)
        .fold(0, (sum, r) => sum + double.parse(r.amount));
    amountSum = amountSum.roundTo8Digits();
    _amountSum = _currentUnit.toSatoshi(amountSum);

    _updateIsAmountSumExceedsBalance(amountSum);
    notifyListeners();
  }

  void _updateIsAmountSumExceedsBalance(double amountSum) {
    double total = _isFeeSubtractedFromSendAmount ? amountSum : amountSum + _estimatedFeeByUnit;
    double balanceInUnit = balance / _dustLimitDenominator;
    _isAmountSumExceedsBalance =
        total > 0 && total > balanceInUnit ? AmountError.insufficientBalance : AmountError.none;
  }

  void _validateOneAmount(int recipientIndex) {
    assert(recipientIndex != -1);
    final recipient = recipientList[recipientIndex];
    if (recipient.amount.isNotEmpty && double.parse(recipient.amount) > 0) {
      if (double.parse(recipient.amount) <= _dustThreshold / _dustLimitDenominator) {
        recipient.minimumAmountError = AmountError.minimumAmount;
      } else {
        recipient.minimumAmountError = AmountError.none;
      }
    } else {
      recipient.minimumAmountError = AmountError.none;
    }
  }

  // 마지막 수신자의 전송 금액을 확인한다. (전송 금액 - 예상 수수료 <= dust)
  // _isFeeSubtractedFromSendAmount가 true일 때만 체크되어야 함
  void _updateLastAmountErrorIfInsufficient() {
    // 모두 보내기는 금액 계산 단계에서 수수료와 dust 검사를 완료한다.
    if (_isMaxMode || !_isFeeSubtractedFromSendAmount) {
      _isLastAmountInsufficient = AmountError.none;
      return;
    }

    if (_recipientList[lastIndex].amount.isNotEmpty) {
      double amount = double.parse(_recipientList[lastIndex].amount);
      int estimatedFeeInSats = _estimatedFee ?? 0;
      bool isAmountInsufficientForFee = _currentUnit.toSatoshi(amount) - estimatedFeeInSats <= _dustThreshold;

      _isLastAmountInsufficient = isAmountInsufficientForFee ? AmountError.insufficientBalance : AmountError.none;
      Logger.log("_insufficientBalanceErrorOfLastRecipient: $_isLastAmountInsufficient");
    }
  }

  void _updateAmountValidationState({int? recipientIndex}) {
    _updateAmountSum();
    if (recipientIndex != null) {
      _validateOneAmount(recipientIndex);
    }
    _updateLastAmountErrorIfInsufficient();

    _updateFinalErrorMessage();
    notifyListeners();
  }

  void _setAddressError(AddressError error, int index) {
    debugPrint('setAddressError: $error, $index');
    if (!_isValidRecipientIndex(index, '_setAddressError')) return;
    if (_recipientList[index].addressError != error) {
      _recipientList[index].addressError = error;
      _updateFinalErrorMessage();
      notifyListeners();
    }
  }

  AddressValidationError? validateScannedAddress(String address) {
    return AddressValidator.validateAddress(address, NetworkType.currentNetworkType);
  }

  bool validateAddress(String address, int recipientIndex) {
    if (!_isValidRecipientIndex(recipientIndex, 'validateAddress')) return false;

    final offchainError = offchainPaymentError(address, NetworkType.currentNetworkType);
    if (offchainError != null) {
      _setAddressError(offchainError, recipientIndex);
      return false;
    }

    AddressValidationError? error = AddressValidator.validateAddress(address, NetworkType.currentNetworkType);

    switch (error) {
      case AddressValidationError.notTestnetAddress:
      case AddressValidationError.notMainnetAddress:
      case AddressValidationError.notRegtestnetAddress:
        _setAddressError(AddressError.invalidNetworkAddress, recipientIndex);
        return false;
      case AddressValidationError.minimumLength:
      case AddressValidationError.unknown:
        _setAddressError(AddressError.invalid, recipientIndex);
        return false;
      case AddressValidationError.empty:
      default:
        break;
    }

    _setAddressError(AddressError.none, recipientIndex);
    return true;
  }

  Map<String, int> _getRecipientMapForTx(Map<String, int> map) {
    final Map<String, int> normalizedMap = {for (var entry in map.entries) normalizeAddress(entry.key): entry.value};

    if (!_isMaxMode) return normalizedMap;

    final double amountSumExceptLast = _amountSumExceptLast;
    final int maxBalanceInSats = balance - _currentUnit.toSatoshi(amountSumExceptLast);
    final String lastRecipientAddress = normalizeAddress(_recipientList[lastIndex].address);

    normalizedMap[lastRecipientAddress] = maxBalanceInSats;
    return normalizedMap;
  }

  /// Recheck quote freshness and transaction readiness at the tap for both signing paths.
  bool prepareToSend() {
    if (!canGoNext) return false;
    _sentSats = _recipientList.map(_sats).toList();
    saveSendInfo();
    return true;
  }

  void saveSendInfo() {
    assert(_txBuildResult!.isSuccess);

    final recipientMapInBtc = recipientMap.map((key, value) => MapEntry(key, UnitUtil.convertSatoshiToBitcoin(value)));

    // 모두 보내기 모드가 아니고 수수료 수신자 부담 옵션을 활성화한 경우, 마지막 수신자의 amount에서 수수료를 뺀다. (보기용)
    if (!_isMaxMode && _isFeeSubtractedFromSendAmount) {
      String lastRecipientAddress = _recipientList[lastIndex].address;
      recipientMapInBtc[lastRecipientAddress] =
          (recipientMapInBtc[lastRecipientAddress]! - UnitUtil.convertSatoshiToBitcoin(estimatedFeeInSats!))
              .roundTo8Digits();
    }

    _sendInfoProvider.setTransaction(_txBuildResult!.transaction!);
    _sendInfoProvider.setIsMultisig(_selectedWalletItem!.walletType == WalletType.multiSignature);
    _sendInfoProvider.setWalletImportSource(_selectedWalletItem!.walletImportSource);
    _sendInfoProvider.setFeeRate(double.parse(_feeRateText));
    _sendInfoProvider.setIsMaxMode(_isMaxMode);
    _sendInfoProvider.setUnsignedDraftId(canUseTransactionDrafts ? _transactionDraftId : null);
    _sendInfoProvider.setPayjoinUri(_payjoinUriForSend);
  }

  void clearSendInfo() {
    _sendInfoProvider.clear();
  }

  /// --------------- 임시 저장 / 불러오기 --------------- ///
  void _validateDraftForSaving() {
    if (!canUseTransactionDrafts) {
      throw StateError('Transaction drafts are not supported for this wallet');
    }
    if (!canSaveDraft) throw StateError('Transaction draft inputs are invalid');
  }

  Future<TransactionDraft> saveNewDraft() async {
    _validateDraftForSaving();
    final result = await _transactionDraftRepository.saveUnsignedDraft(
      walletId: selectedWalletItem!.id,
      feeRate: double.parse(_feeRateText),
      isMaxMode: _isMaxMode,
      isFeeSubtractedFromSendAmount: _isFeeSubtractedFromSendAmount,
      recipients:
          _recipientList.map((r) => RecipientDraft.fromRecipientInfo(r.address, r.amount, _currentUnit)).toList(),
      bitcoinUnit: _currentUnit,
      selectedUtxoIds: _isUtxoSelectionAuto ? null : _selectedUtxoList.map((utxo) => utxo.utxoId).toList(),
    );

    if (result.isSuccess) {
      _transactionDraftId = result.value.id;
      _loadDrafts();
      return result.value;
    } else {
      throw Exception(result.error.message);
    }
  }

  Future<TransactionDraft> updateDraft() async {
    _validateDraftForSaving();
    assert(_transactionDraftId != null);

    final result = await _transactionDraftRepository.updateUnsignedDraft(
      draftId: _transactionDraftId!,
      feeRate: double.parse(_feeRateText),
      isMaxMode: _isMaxMode,
      isFeeSubtractedFromSendAmount: _isFeeSubtractedFromSendAmount,
      recipients:
          _recipientList.map((r) => RecipientDraft.fromRecipientInfo(r.address, r.amount, _currentUnit)).toList(),
      bitcoinUnit: _currentUnit,
      selectedUtxoIds: _isUtxoSelectionAuto ? null : _selectedUtxoList.map((utxo) => utxo.utxoId).toList(),
    );

    if (result.isSuccess) {
      _loadDrafts();
      return result.value;
    } else {
      throw Exception(result.error.message);
    }
  }

  Future<void> _loadDrafts() async {
    if (_selectedWalletItem == null) return;
    if (!canUseTransactionDrafts) {
      _drafts = [];
      notifyListeners();
      return;
    }
    try {
      _drafts = _transactionDraftRepository.getUnsignedTransactionDraftsByWalletId(_selectedWalletItem!.id);
    } catch (e) {
      // ignore
    }
  }

  Future<void> deleteDraft(int draftId) async {
    final result = await _transactionDraftRepository.deleteUnsignedTransactionDraft(draftId);
    if (result.isSuccess) {
      await _loadDrafts();
    }
  }
}

/// The URI to attempt a payjoin with, if this send can make one.
///
/// Payjoin needs a single recipient whose address is still the one in the
/// URI, and a wallet that can sign the receiver's proposal; see
/// [payjoinSignerOf].
String? payjoinUriForSend({required List<RecipientInfo> recipients, required bool canSignPayjoin}) {
  if (recipients.length != 1 || !canSignPayjoin) return null;
  final recipient = recipients.single;
  final uri = recipient.payjoinUri;
  if (uri == null || parseBip21Uri(uri).address != recipient.address) return null;
  return uri;
}

class RecipientInfo {
  String address;
  String amount;
  // Session-only editor state. Drafts and transactions consume only the bitcoin amount.
  String _fiatText = '';
  bool _pendingFiat = false;
  bool _blockedUntilEdit = false;
  AddressError addressError;
  AmountError minimumAmountError; // 전송량이 적은 경우

  /// The BIP 21 URI this recipient came from when it asks for a payjoin.
  String? payjoinUri;

  RecipientInfo({
    this.address = '',
    this.amount = '',
    this.addressError = AddressError.none,
    this.minimumAmountError = AmountError.none,
  });

  bool get isInputValid {
    final amountDecimal = Decimal.tryParse(amount);
    return address.trim().isNotEmpty &&
        amount.trim().isNotEmpty &&
        amountDecimal != null &&
        amountDecimal != Decimal.zero &&
        addressError.isNotError &&
        minimumAmountError.isNotError;
  }
}

class WalletAddressInfo {
  WalletAddress walletAddress;
  String name;

  WalletAddressInfo({required this.walletAddress, required this.name});
}
