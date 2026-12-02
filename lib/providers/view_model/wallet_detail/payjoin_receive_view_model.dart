import 'dart:async';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';

import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_receiver.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_signer.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_wallet_adapter.dart';
import 'package:coconut_wallet/services/security/hot_wallet_signing_service.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:flutter/foundation.dart';

enum ReceiveQrTab { standard, payjoin }

/// 받기 화면 페이조인 탭에 보이는 상태
enum PayjoinReceivePhase {
  offline,
  noCoin,
  opening,
  failed,
  waiting,
  needsSignature,
  processing,
  done,
  fallback,
  closed,
}

/// 받기 화면의 페이조인 세션, 화면에 있는 동안만 연다
class PayjoinReceiveViewModel extends ChangeNotifier {
  PayjoinReceiveViewModel({
    required PayjoinSessionManager sessions,
    required WalletProvider wallets,
    required ConnectivityProvider connectivity,
    SharedPrefsRepository? prefs,
    HotWalletSigningService? signer,
  }) : _sessions = sessions,
       _wallets = wallets,
       _connectivity = connectivity,
       _prefs = prefs ?? SharedPrefsRepository(),
       _signer = signer ?? HotWalletSigningService() {
    _sessions.addListener(_onSessionsChanged);
    _connectivity.addListener(_onConnectivityChanged);
  }

  final PayjoinSessionManager _sessions;
  final WalletProvider _wallets;
  final ConnectivityProvider _connectivity;
  final SharedPrefsRepository _prefs;
  final HotWalletSigningService _signer;

  WalletItemBase? _wallet;
  String? _address;
  ReceiveQrTab _tab = ReceiveQrTab.standard;
  String? _sessionId;
  String? _pjUri;
  bool _opening = false;
  bool _signing = false;
  bool _failed = false;
  DateTime? _signRequestedAt;
  DateTime? _errorSince;

  /// 열린 세션의 우편함 확인이 이만큼 계속 실패해야 연결 실패로 본다
  static const errorGrace = Duration(seconds: 30);
  Timer? _ticker;
  bool _disposed = false;

  bool get isAvailable =>
      _wallet != null && payjoinUnavailableReason(_wallet!) == null && _prefs.isPayjoinReceiveEnabled(_wallet!.id);

  ReceiveQrTab get tab => isAvailable ? _tab : ReceiveQrTab.standard;

  bool get showsPayjoin => tab == ReceiveQrTab.payjoin;

  bool get signsWithPassphrase => _wallet != null && payjoinSignerOf(_wallet!) == PayjoinSigner.hotWalletWithPassphrase;

  /// 페이조인 탭에서 QR에 쓸 URI, 준비 전이면 null
  String? get pjUri => showsPayjoin && phase != PayjoinReceivePhase.failed ? _pjUri : null;

  bool get isQrPending => showsPayjoin && _pjUri == null && phase == PayjoinReceivePhase.opening;

  PayjoinReceiveProgress? get _progress => _sessionId == null ? null : _sessions.receiveProgress(_sessionId!);

  String? get psbtToSign => switch (_progress) {
    PayjoinReceiveNeedsSignature(:final psbtToSign) => psbtToSign,
    _ => null,
  };

  String? get sessionId => _sessionId;

  Duration get signWaited => _signRequestedAt == null ? Duration.zero : DateTime.now().difference(_signRequestedAt!);

  PayjoinReceivePhase get phase {
    final progress = _progress;
    switch (progress) {
      case PayjoinReceiveNeedsSignature():
        return PayjoinReceivePhase.needsSignature;
      case PayjoinReceiveProposalSent():
        return PayjoinReceivePhase.processing;
      case PayjoinReceiveClosed(:final payjoinTxid, :final fallbackBroadcast):
        if (payjoinTxid != null && payjoinTxid.isNotEmpty) return PayjoinReceivePhase.done;
        return fallbackBroadcast ? PayjoinReceivePhase.fallback : PayjoinReceivePhase.closed;
      case PayjoinReceiveWaiting():
        return _isErrorLasting ? PayjoinReceivePhase.failed : PayjoinReceivePhase.waiting;
      case null:
        if (_sessionId != null) {
          return _isErrorLasting ? PayjoinReceivePhase.failed : PayjoinReceivePhase.waiting;
        }
        if (_connectivity.isInternetOff) return PayjoinReceivePhase.offline;
        if (!_hasConfirmedCoin) return PayjoinReceivePhase.noCoin;
        if (_failed) return PayjoinReceivePhase.failed;
        return PayjoinReceivePhase.opening;
    }
  }

  bool get _isErrorLasting => _errorSince != null && DateTime.now().difference(_errorSince!) >= errorGrace;

  bool get _hasConfirmedCoin =>
      _wallet != null && _wallets.getUtxoListByStatus(_wallet!.id, UtxoStatus.unspent).any((u) => u.blockHeight > 0);

  /// 지갑이나 주소가 바뀌면 이전 세션을 정리하고 다시 연다
  Future<void> attach(WalletItemBase wallet, String address) async {
    if (_wallet?.id == wallet.id && _address == address) return;
    await _leaveSession();
    _wallet = wallet;
    _address = address;
    _tab = isAvailable ? ReceiveQrTab.payjoin : ReceiveQrTab.standard;
    _notify();
    await _ensureSession();
  }

  Future<void> selectTab(ReceiveQrTab tab) async {
    if (_tab == tab) return;
    _tab = tab;
    _notify();
    if (tab == ReceiveQrTab.payjoin) {
      await _ensureSession();
    } else {
      await _leaveSession();
    }
  }

  Future<void> retry() async {
    final id = _sessionId;
    if (id != null && _progress is PayjoinReceiveWaiting) {
      await _sessions.cancelReceive(id);
      _sessionId = null;
      _pjUri = null;
    }
    _failed = false;
    _errorSince = null;
    _notify();
    await _ensureSession();
  }

  /// 서명을 넘기는 동안 서명 버튼을 다시 누를 수 없다
  bool get isSigning => _signing;

  /// [sign]이 끝날 때까지 서명 중으로 표시한다, 이미 서명 중이면 false
  Future<bool> runSigning(Future<void> Function() sign) async {
    if (_signing) return false;
    _signing = true;
    _notify();
    try {
      await sign();
      return true;
    } finally {
      _signing = false;
      _notify();
    }
  }

  Future<void> submitSigned(String signedPsbt) async {
    final id = _sessionId;
    if (id == null) return;
    await _sessions.submitSignedProposal(id, signedPsbt);
  }

  /// 페이조인을 그만두고 보낸 사람이 처음 만든 트랜잭션으로 받는다
  Future<void> stop() async {
    final id = _sessionId;
    if (id == null) return;
    await _sessions.stopReceive(id);
  }

  Future<bool> validatePassphrase(Uint8List passphrase) {
    final metadata = _wallet?.hotWalletMetadata;
    final wallet = _wallet?.walletBase;
    if (metadata == null || wallet is! SingleSignatureWallet) return Future.value(false);
    return _signer.validatePassphrase(
      storageKey: metadata.secureStorageKey,
      passphrase: passphrase,
      addressTypeName: wallet.addressType.name,
      accountIndex: metadata.accountIndex,
      expectedExtendedPublicKey: wallet.keyStore.extendedPublicKey.serialize(),
    );
  }

  /// 입력받은 패스프레이즈로 보낸 사람의 거래에 서명해 세션에 넘긴다
  Future<void> signWithPassphrase(Uint8List passphrase) async {
    final wallet = _wallet;
    final psbt = psbtToSign;
    if (wallet == null || psbt == null) return;
    final signed = await signReceiverProposal(wallet, psbt, passphrase: passphrase, signer: _signer);
    await submitSigned(signed);
  }

  Future<void> _ensureSession() async {
    final wallet = _wallet;
    final address = _address;
    if (!showsPayjoin || wallet == null || address == null || _sessionId != null || _opening) return;
    if (_connectivity.isInternetOff || !_hasConfirmedCoin) return;
    final existing = _sessions.openReceiveSession(wallet.id, address);
    if (existing != null) {
      _sessionId = existing;
      _pjUri = _sessions.pjUri(existing);
      _notify();
      return;
    }
    _opening = true;
    _failed = false;
    _notify();
    try {
      final id = await _sessions.startReceive(walletId: wallet.id, address: address);
      if (_disposed || _wallet?.id != wallet.id || _address != address || !showsPayjoin) {
        await _sessions.cancelReceive(id);
        return;
      }
      _sessionId = id;
      _pjUri = _sessions.pjUri(id);
    } catch (e) {
      Logger.error('Payjoin receive could not start: $e');
      _failed = true;
    } finally {
      _opening = false;
      _notify();
    }
  }

  /// 아직 보낸 사람의 거래가 오지 않았으면 닫고, 왔으면 끝날 때까지 둔다
  Future<void> _leaveSession() async {
    final id = _sessionId;
    final progress = _progress;
    _sessionId = null;
    _pjUri = null;
    _failed = false;
    _signRequestedAt = null;
    _errorSince = null;
    if (id != null && (progress == null || progress is PayjoinReceiveWaiting)) {
      await _sessions.cancelReceive(id);
    }
  }

  void _onSessionsChanged() {
    final hasError = _sessionId != null && _sessions.receiveError(_sessionId!) != null;
    if (!hasError) {
      _errorSince = null;
    } else {
      _errorSince ??= DateTime.now();
    }
    final needsSign = _progress is PayjoinReceiveNeedsSignature;
    if (needsSign && _signRequestedAt == null) {
      _signRequestedAt = DateTime.now();
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => _notify());
    } else if (!needsSign && _ticker != null) {
      _ticker?.cancel();
      _ticker = null;
    }
    _notify();
  }

  void _onConnectivityChanged() {
    _notify();
    if (_connectivity.isInternetOn) unawaited(_ensureSession());
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// 화면을 떠날 때
  Future<void> close() => _leaveSession();

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    _sessions.removeListener(_onSessionsChanged);
    _connectivity.removeListener(_onConnectivityChanged);
    unawaited(_leaveSession());
    super.dispose();
  }
}
