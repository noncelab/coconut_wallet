import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_signer.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_wallet_adapter.dart';
import 'package:coconut_wallet/services/security/hot_wallet_signing_service.dart';

/// 보낸 사람의 거래에 내 입력을 서명해 받기 세션에 넘긴다, 받기 화면과 지갑 상세가 같이 쓴다
mixin PayjoinReceiveSigning {
  WalletItemBase? get signingWallet;

  /// 서명할 PSBT, 서명할 때가 아니면 null
  String? get psbtToSign;

  HotWalletSigningService get signingService;

  Future<void> submitSigned(String signedPsbt);

  void notifySigningChanged();

  bool _signing = false;

  /// 서명을 넘기는 동안 서명 버튼을 다시 누를 수 없다
  bool get isSigning => _signing;

  bool get signsWithPassphrase =>
      signingWallet != null && payjoinSignerOf(signingWallet!) == PayjoinSigner.hotWalletWithPassphrase;

  /// [sign]이 끝날 때까지 서명 중으로 표시한다, 이미 서명 중이면 false
  Future<bool> runSigning(Future<void> Function() sign) async {
    if (_signing) return false;
    _signing = true;
    notifySigningChanged();
    try {
      await sign();
      return true;
    } finally {
      _signing = false;
      notifySigningChanged();
    }
  }

  bool get signsWithAppLock => signingWallet != null && payjoinSignerOf(signingWallet!) == PayjoinSigner.hotWallet;

  Future<bool> validatePassphrase(Uint8List passphrase) {
    final metadata = signingWallet?.hotWalletMetadata;
    final wallet = signingWallet?.walletBase;
    if (metadata == null || wallet is! SingleSignatureWallet) return Future.value(false);
    return signingService.validatePassphrase(
      storageKey: metadata.secureStorageKey,
      passphrase: passphrase,
      addressTypeName: wallet.addressType.name,
      accountIndex: metadata.accountIndex,
      expectedExtendedPublicKey: wallet.keyStore.extendedPublicKey.serialize(),
    );
  }

  /// 입력받은 패스프레이즈로 보낸 사람의 거래에 서명해 세션에 넘긴다
  Future<void> signWithPassphrase(Uint8List passphrase) => _signWithHotWallet(passphrase: passphrase);

  Future<void> signWithStoredKey() => _signWithHotWallet();

  Future<void> _signWithHotWallet({Uint8List? passphrase}) async {
    final wallet = signingWallet;
    final psbt = psbtToSign;
    if (wallet == null || psbt == null) return;
    final signed = await signReceiverProposal(wallet, psbt, passphrase: passphrase, signer: signingService);
    await submitSigned(signed);
  }
}
