import 'dart:async';
import 'dart:convert';

import 'package:bark_bitcoin/bark_bitcoin.dart' as bark;
import 'package:coconut_wallet/ccos/features/ark/ark_balance.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_board.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_background_sync.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_expiry_reminder.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_backend.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_vtxo.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_store.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_secret.dart';
import 'package:coconut_wallet/repository/secure_storage/hot_wallet_secret_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/model/wallet/wallet_address.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeArkSecrets extends Fake implements HotWalletSecretRepository {
  final Map<String, Uint8List> stored = {};
  var _next = 0;

  @override
  String newSecretStorageKey() => 'hot_wallet_secret_${_next++}';

  @override
  Future<void> create({required String storageKey, required Uint8List mnemonic, required Uint8List passphrase}) async =>
      stored[storageKey] = Uint8List.fromList(mnemonic);

  @override
  Future<HotWalletPlaintext> unlockAfterAuthentication(String storageKey) async =>
      HotWalletPlaintext(mnemonic: Uint8List.fromList(stored[storageKey]!), passphrase: Uint8List(0));

  @override
  Future<void> delete(String storageKey) async => stored.remove(storageKey);

  @override
  Future<List<String>> getSecretStorageKeys() async => stored.keys.toList();
}

const testArkLightningInvoice =
    'lnbcrt300u1p4dtlwusp5nptqcasatxvy082yctgkamwtewxfdnuh3eemk48utk2cp6zz9umspp50rc6tq4889yrpqt5tlmssthes5qxrfzh3qh93fqm8h00j3sav27sdqqxqy9gcqcqzgq9qyysgqcjnlnm5mwfsf09uvnjraxzwj04c2l9gtduntevk95pec3vvkglv9wqu57rnw3mz8t37add2fsrs44llju7ncaty67ay3d2x9kayxxcsqertrwr';

bark.Movement fakePaymentMovement(
  int id, {
  String subsystem = 'bark.lightning_send',
  String kind = 'send',
  String status = 'pending',
  int intendedSats = -30000,
  int effectiveSats = 0,
  String? paymentHash,
  String? invoice,
  List<String> sentTo = const [],
}) => bark.Movement(
  id: id,
  status: status,
  subsystemName: subsystem,
  subsystemKind: kind,
  metadataJson: '{}',
  intendedBalanceSats: intendedSats,
  effectiveBalanceSats: effectiveSats,
  offchainFeeSats: 0,
  sentToAddresses: sentTo,
  receivedOnAddresses: const [],
  inputVtxoIds: const [],
  outputVtxoIds: const [],
  exitedVtxoIds: const [],
  createdAt: '2026-11-19T00:00:00Z',
  updatedAt: '2026-11-19T00:00:00Z',
  paymentHash: paymentHash,
  lightningInvoice: invoice,
);

class FakeBarkSendWallet extends Fake implements bark.WalletInterface {
  final movements = <bark.Movement>[];
  final createdDuringSend = <bark.Movement>[];
  Object? sendError;
  bool historyFailsAfterSend = false;
  bool _sendStarted = false;
  int arkMovementId = 5;
  bark.LightningSendStatus lightningResult = bark.UnknownLightningSendStatus();

  @override
  Future<List<bark.Movement>> history() async {
    if (_sendStarted && historyFailsAfterSend) throw StateError('history unavailable');
    return List.of(movements);
  }

  void _recordSend() {
    _sendStarted = true;
    movements.addAll(createdDuringSend);
    if (sendError case final error?) throw error;
  }

  @override
  Future<int> sendArkoorPayment({required String arkAddress, required int amountSats}) async {
    _recordSend();
    return arkMovementId;
  }

  @override
  Future<bark.LightningSendStatus> payLightningInvoice({
    required String invoice,
    required int? amountSats,
    required bool wait,
    required int? retryForSecs,
  }) async {
    _recordSend();
    return lightningResult;
  }

  @override
  Future<bark.LightningSendStatus> payLightningAddress({
    required String lightningAddress,
    required int amountSats,
    required String? comment,
    required bool wait,
    required int? retryForSecs,
  }) async {
    _recordSend();
    return lightningResult;
  }
}

/// VTXO·갱신 쪽 가짜 bark
mixin FakeArkVtxos implements ArkWalletBackend {
  List<ArkVtxo> vtxoList = [];
  int? tip = 1000;
  Set<String> renewing = {};
  int? lifetime;
  bool failServerInfoRead = false;

  @override
  Future<List<ArkVtxo>> vtxos(String fingerprint) async => vtxoList;

  @override
  Future<int?> tipHeight() async => tip;

  /// 서버가 응답 없이 멈춤. 서버를 거치는 가짜 호출이 시간 초과로 끝남
  bool serverTimesOut = false;

  void throwIfServerTimesOut() {
    if (serverTimesOut) throw const ArkServerTimeoutException();
  }

  @override
  Future<Set<String>> renewingVtxoIds(String fingerprint) async => renewing;

  @override
  Future<int?> vtxoLifetime(String fingerprint) async {
    if (failServerInfoRead) throw StateError('cached server info unavailable');
    return lifetime;
  }
}

class FakeArkReminder implements ArkExpiryReminder {
  ArkNotificationAccess access_ = ArkNotificationAccess.allowed;
  bool grantOnAsk = false;
  int asked = 0;
  int settingsOpened = 0;

  final List<(List<DateTime>, bool)> exitCalls = [];

  @override
  Future<void> remindExitAt(List<DateTime> times, {required bool claimable}) async => exitCalls.add((times, claimable));

  @override
  Future<ArkNotificationAccess> access() async => access_;

  @override
  Future<bool> askToAllow() async {
    asked++;
    access_ = grantOnAsk ? ArkNotificationAccess.allowed : ArkNotificationAccess.blocked;
    return grantOnAsk;
  }

  @override
  Future<void> openSettings() async => settingsOpened++;

  final List<DateTime?> openCalls = [];

  @override
  Future<void> remindToOpenAt(DateTime? at) async => openCalls.add(at);
}

class FakeArkBackgroundSync implements ArkBackgroundSync {
  int scheduled = 0;
  int cancelled = 0;

  @override
  Future<void> schedule() async => scheduled++;

  @override
  Future<void> cancel() async => cancelled++;
}

/// 채우기·내보내기 쪽 가짜 bark
mixin FakeArkMoves implements ArkWalletBackend {
  final settledInvoices = <String>{};
  @override
  Future<bool> isLightningReceiveSettled(String fingerprint, String paymentHash) async =>
      settledInvoices.contains(paymentHash);

  ArkBoardTerms terms = const ArkBoardTerms(minAmountSats: 1000, maxAmountSats: null, requiredConfirmations: 2);
  int fundingCalls = 0;
  int boardFee = 100;
  int exportFee = 50;
  Object? exportError;

  /// 오류를 던지면서 bark가 내보내기를 붙잡아 둔 금액
  int exportParkedSats = 0;

  /// 서버 점검 결과
  bool serverReachable = true;
  int serverChecks = 0;

  @override
  Future<bool> canReachServer() async {
    serverChecks++;
    return serverReachable;
  }

  void parkExport(int sats) {}

  /// 오류를 던지면서 bark가 진행 중인 내보내기 항목을 남김
  bool exportLeavesMovement = false;

  void leaveExportMovement() {}
  final List<(String, ArkBoardFunding)> boarded = [];
  final List<String> broadcasted = [];
  final List<(String, int?)> exported = [];

  int termsFailures = 0;

  @override
  Future<ArkBoardTerms> boardTerms(String fingerprint) async {
    if (termsFailures > 0) {
      termsFailures--;
      throw StateError('terms unavailable');
    }
    return terms;
  }

  @override
  Future<ArkBoardFunding> boardFunding(String fingerprint) async {
    fundingCalls++;
    return ArkBoardFunding(address: 'bcrt1pboard$fundingCalls', expiryHeight: 5000, userPubkey: 'pubkey$fundingCalls');
  }

  @override
  Future<int> estimateBoardFee(String fingerprint, int amountSats) async => boardFee;

  @override
  Future<void> board(
    String fingerprint, {
    required String unsignedPsbtBase64,
    required ArkBoardFunding funding,
  }) async => boarded.add((unsignedPsbtBase64, funding));

  @override
  Future<String> broadcastTx(String fingerprint, String txHex) async {
    broadcasted.add(txHex);
    return 'txid-bark';
  }

  @override
  Future<int> estimateExportFee(String fingerprint, String address, {int? amountSats}) async => exportFee;

  @override
  Future<String> export(String fingerprint, String address, {int? amountSats}) async {
    if (exportError != null) {
      if (exportParkedSats > 0) parkExport(exportParkedSats);
      if (exportLeavesMovement) leaveExportMovement();
      throw exportError!;
    }
    exported.add((address, amountSats));
    return 'txid-export';
  }
}

/// 서버 없이 출금 쪽 가짜 bark
class FakeArkExitSteps implements ArkExitSteps {
  final fundingBroadcasts = <String>[];
  Set<String> seenFunding = {};
  Object? fundingBroadcastError;

  @override
  Future<bool> fundingSeen(String txid) async => seenFunding.contains(txid);

  @override
  Future<void> broadcastFunding(String txHex) async {
    fundingBroadcasts.add(txHex);
    if (fundingBroadcastError case final error?) throw error;
  }

  int confirmed = 0;
  bool hasUnconfirmedTransaction = false;
  ArkExitProgress progress = const ArkExitProgress(
    spent: false,
    onChain: false,
    allClaimable: false,
    claimableHeight: null,
    txDone: 0,
    txTotal: 2,
  );
  final List<String> calls = [];

  @override
  Future<int> exitFeeConfirmedSats() async => confirmed;

  @override
  Future<void> startExit(List<String> vtxoIds) async => calls.add('start');

  @override
  Future<ArkExitProgress> progressExit(List<String> vtxoIds, int feeRateSatPerVb) async {
    calls.add('progress');
    return progress;
  }

  @override
  Future<({String txid, int feeSats})> claimExit(String address, int feeRateSatPerVb) async {
    calls.add('claim');
    return (txid: 'claimtx', feeSats: 300);
  }

  bool claimConfirmed = true;

  @override
  Future<bool> exitClaimed(List<String> vtxoIds) async => claimConfirmed;

  @override
  Future<ArkExitSession> returnExitFee(ArkExitSession session) async {
    if (hasUnconfirmedTransaction) return session;
    calls.add('return');
    return session.copyWith(feeReturned: true);
  }

  bool? swept = false;

  @override
  Future<bool?> exitSwept(List<String> vtxoIds) async {
    calls.add('swept?');
    return swept;
  }
}

mixin FakeArkExit implements ArkWalletBackend {
  final FakeArkExitSteps steps = FakeArkExitSteps();
  bool? unconfirmedFeeTransactions = false;

  @override
  Future<bool> hasUnconfirmedExitFeeTransactions(String fingerprint, {required bool syncFirst}) async =>
      unconfirmedFeeTransactions ?? (throw StateError('fee wallet history unavailable'));

  int feeWalletBalanceSats = 0;

  @override
  Future<int> exitFeeBalanceSats(String fingerprint) async => feeWalletBalanceSats;

  int feeWalletScans = 0;
  Object? feeWalletScanError;
  Completer<void>? feeWalletScanGate;

  @override
  Future<void> scanExitFeeWallet(String fingerprint) async {
    feeWalletScans++;
    await feeWalletScanGate?.future;
    if (feeWalletScanError case final error?) throw error;
  }

  Completer<ArkExitQuote>? quoteGate;
  ArkExitQuote quote = const ArkExitQuote(
    vtxoIds: ['a'],
    amountSats: 30000,
    feeSats: 2000,
    broadcastFeeSats: 2000,
    txCount: 2,
    feeRateSatPerVb: 2,
    firstExpiryHeight: 5000,
    exitDelta: 144,
  );

  @override
  Future<ArkExitQuote> estimateExit(String fingerprint) => quoteGate?.future ?? Future.value(quote);

  @override
  Future<String> exitFeeAddress(String fingerprint) async => 'bcrt1q7kcrvjzszlxme7fgs2euvv6lkgf99jdu8zjnus';

  @override
  ArkExitSteps exitSteps(String fingerprint) => steps;
}

ArkVtxo fakeVtxo(String id, {int sats = 1000, int expiry = 2000, bool locked = false, bool depthLimited = false}) =>
    ArkVtxo(
      id: id,
      amountSats: sats,
      expiryHeight: expiry,
      kind: 'Pubkey',
      isLocked: locked,
      isDepthLimited: depthLimited,
    );

class FakeArkBackend with FakeArkVtxos, FakeArkMoves, FakeArkExit implements ArkWalletBackend {
  List<ArkMovement> movements = [];
  String address = 'tark1fakeaddress';
  int sendFee = 0;
  Object? sendFeeError;
  Object? sendError;
  int? sendErrorMovementId;
  int syncCount = 0;
  Completer<void>? syncGate;
  final List<(ArkPaymentRail, String, int)> sent = [];
  final List<int> invoiceAmounts = [];

  @override
  Future<void> sync(String fingerprint) async {
    syncCount++;
    await syncGate?.future;
    throwIfServerTimesOut();
  }

  @override
  Future<List<ArkMovement>> history(String fingerprint) async => movements;

  @override
  Future<String> newArkAddress(String fingerprint) async => address;

  final List<String?> invoiceDescriptions = [];
  String invoiceBody = 'fake';
  int invoiceFeeSats = 0;

  Completer<void>? invoiceGate;

  @override
  Future<ArkLightningInvoice> createLightningInvoice(String fingerprint, int amountSats, {String? description}) async {
    await invoiceGate?.future;
    invoiceAmounts.add(amountSats);
    invoiceDescriptions.add(description);
    return ArkLightningInvoice(
      invoice: 'lnbcrt${amountSats}n1$invoiceBody',
      paymentHash: 'hash-$amountSats',
      amountSats: amountSats,
      feeSats: invoiceFeeSats,
    );
  }

  @override
  Future<int> estimateSendFee(String fingerprint, ArkPaymentRail rail, int amountSats) async {
    if (sendFeeError != null) throw sendFeeError!;
    return sendFee;
  }

  @override
  Future<int?> send(
    String fingerprint,
    ArkPaymentRail rail,
    String destination,
    int amountSats, {
    bool invoiceHasAmount = false,
  }) async {
    if (sendError != null) throw ArkPaymentException(sendError!, movementId: sendErrorMovementId);
    sent.add((rail, destination, amountSats));
    return 99;
  }

  final Set<String> wallets = {};
  final Set<String> opened = {};
  ArkBalance currentBalance = ArkBalance.zero;

  @override
  void leaveExportMovement() {
    movements = [
      ArkMovement(
        id: movements.fold(0, (last, movement) => movement.id > last ? movement.id : last) + 1,
        status: ArkMovementStatus.pending,
        subsystemName: 'bark.offboard',
        subsystemKind: 'send_onchain',
        metadataJson: '{}',
        effectiveBalanceSats: -17505,
        offchainFeeSats: 2505,
        sentTo: const [],
        receivedOn: const [],
        inputVtxoIds: const [],
        outputVtxoIds: const [],
        createdAt: DateTime(2026, 12, 9),
      ),
      ...movements,
    ];
  }

  @override
  void parkExport(int sats) {
    final balance = currentBalance;
    currentBalance = ArkBalance(
      spendable: balance.spendable - sats,
      pendingInRound: balance.pendingInRound,
      pendingBoard: balance.pendingBoard,
      pendingExit: balance.pendingExit,
      pendingLightningSend: balance.pendingLightningSend,
      claimableLightningReceive: balance.claimableLightningReceive,
      needsRefresh: balance.needsRefresh,
      lightningOnly: balance.lightningOnly,
      pendingArkoorSend: balance.pendingArkoorSend,
      pendingOffboard: balance.pendingOffboard + sats,
    );
  }

  /// 주어지면 bark 생성이 이 완료를 기다림
  Completer<void>? createGate;
  bool failOpen = false;

  @override
  Future<String> fingerprintOf(Uint8List mnemonic) async => 'fp-${utf8.decode(mnemonic).split(' ').first}';

  @override
  Future<void> create(String fingerprint, Uint8List mnemonic, {required bool restore}) async {
    await createGate?.future;
    wallets.add(fingerprint);
    opened.add(fingerprint);
  }

  Object? rebuildError;
  int rebuilds = 0;

  /// 다시 복원한 뒤의 상태로 바꿈
  void Function()? onRebuild;

  @override
  Future<void> rebuild(String fingerprint, Uint8List mnemonic, {required Future<void> Function() beforeCommit}) async {
    rebuilds++;
    if (rebuildError case final error?) throw error;
    await beforeCommit();
    onRebuild?.call();
  }

  @override
  Future<void> open(String fingerprint, Uint8List mnemonic) async {
    if (failOpen) throw StateError('open failed');
    opened.add(fingerprint);
  }

  @override
  bool isOpen(String fingerprint) => opened.contains(fingerprint);

  @override
  Future<void> close(String fingerprint) async => opened.remove(fingerprint);

  @override
  Future<ArkBalance> balance(String fingerprint) async => currentBalance;

  @override
  Future<bool> isRecoveryPending(String fingerprint) async => false;

  @override
  Future<List<String>> listFingerprints() async => wallets.toList();

  @override
  Future<void> wipeAll() async {
    wallets.clear();
    opened.clear();
  }
}

Future<ArkWalletProvider> fakeArkWalletProvider({
  FakeArkBackend? backend,
  FakeArkSecrets? secrets,
  FakeArkReminder? reminder,
  bool keepPrefs = false,
}) async {
  if (!keepPrefs) SharedPreferences.setMockInitialValues({});
  // ignore: deprecated_member_use_from_same_package
  final prefs = SharedPrefsRepository()..setSharedPreferencesForTest(await SharedPreferences.getInstance());
  return ArkWalletProvider(
    store: ArkWalletStore(prefs, secrets ?? FakeArkSecrets()),
    backend: backend ?? FakeArkBackend(),
    generateMnemonic: () async => Uint8List.fromList(utf8.encode('${'zoo ' * 11}wrong')),
    autoSync: false,
    reminder: reminder,
  );
}

class FakeArkPrice extends Fake with ChangeNotifier implements PriceProvider {
  @override
  String getFiatPrice(int satoshiAmount, {FiatCode? fiatCode, bool showCurrencySymbol = true}) => '₩ 0';
}

class FakeArkConnectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  @override
  bool get isInternetOn => true;
}

/// 코코넛 지갑 목록, 채우기·내보내기 칸이 봄
class FakeArkWallets extends Fake with ChangeNotifier implements WalletProvider {
  List<WalletItemBase> wallets = [];
  final Map<int, WalletAddress> receiveAddresses = {};

  @override
  List<WalletItemBase> get walletItemList => wallets;

  @override
  WalletAddress getReceiveAddress(int walletId) => receiveAddresses[walletId]!;

  /// 주소 → 그 주소를 가진 지갑 id
  final Map<String, int> addressOwners = {};

  @override
  int? findWalletIdContainingAddress(String address) => addressOwners[address];

  @override
  WalletItemBase getWalletById(int id) => wallets.firstWhere((wallet) => wallet.id == id);
}

/// 내 지갑 하나, 내보내기 주소 고르기에서 봄
class FakeArkWalletItem extends Fake implements WalletItemBase {
  FakeArkWalletItem(this.id, this.name);

  @override
  final int id;
  @override
  final String name;
  @override
  WalletType get walletType => WalletType.singleSignature;
  @override
  bool get hasLocalKey => false;
}

/// 아크 지갑 홈에 필요한 코코넛 provider(법정화폐 환산, 지갑 목록)
List<SingleChildWidget> fakeArkPriceProviders({FakeArkWallets? wallets}) => [
  ChangeNotifierProvider<PriceProvider>.value(value: FakeArkPrice()),
  ChangeNotifierProvider<ConnectivityProvider>.value(value: FakeArkConnectivity()),
  ChangeNotifierProvider<WalletProvider>.value(value: wallets ?? FakeArkWallets()),
];
