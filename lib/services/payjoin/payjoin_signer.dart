import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_config.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// Who signs a wallet's side of a payjoin.
enum PayjoinSigner {
  /// The app, with the wallet's own key, without asking the user again while
  /// the app has no lock.
  hotWallet,

  /// The app, with the wallet's own key and a passphrase the user types for
  /// each signature, since it is never stored. The counterparty waits for it.
  hotWalletWithPassphrase,

  /// Coconut Vault or another air-gapped signing device, over QR. Each
  /// signature is a round trip the user makes, and the counterparty waits
  /// for it.
  airGapped,
}

/// Why a wallet cannot take part in a payjoin.
enum PayjoinUnavailableReason { notMainnet, multisig, inheritance, unsupportedSigner }

@visibleForTesting
bool? payjoinNetworkAllowedOverride;

/// Mainnet for real payments and regtest for trying payjoin out; other
/// networks only in development builds.
bool get isPayjoinNetworkAllowed =>
    payjoinNetworkAllowedOverride ??
    (NetworkType.currentNetworkType == NetworkType.mainnet ||
        NetworkType.currentNetworkType == NetworkType.regtest ||
        PayjoinConfig.enabledOffMainnet);

/// Null when [wallet] can take part in a payjoin.
PayjoinUnavailableReason? payjoinUnavailableReason(WalletItemBase wallet) {
  if (!isPayjoinNetworkAllowed) return PayjoinUnavailableReason.notMainnet;
  if (wallet.walletType == WalletType.multiSignature) return PayjoinUnavailableReason.multisig;
  if (wallet.walletType == WalletType.taproot) return PayjoinUnavailableReason.inheritance;
  if (wallet.hotWalletMetadata != null) return null;
  if (_airGappedSigners.contains(wallet.walletImportSource) && wallet.walletBase.addressType == AddressType.p2wpkh) {
    return null;
  }
  return PayjoinUnavailableReason.unsupportedSigner;
}

/// QR signers that skip the counterparty's finalized inputs and sign their
/// own. Trezor and BitBox02 take no PSBT, and their bridges send every input
/// as one of the device's own.
const _airGappedSigners = {
  WalletImportSource.coconutVault,
  WalletImportSource.keystone,
  WalletImportSource.jade,
  WalletImportSource.seedSigner,
  WalletImportSource.coldCard,
  WalletImportSource.krux,
  WalletImportSource.passport,
};

/// How [wallet] signs its side of a payjoin, or null if it cannot take part.
///
/// Payjoin here is limited to single-signature wallets. A hot wallet that
/// keeps its passphrase signs as soon as the counterparty's proposal arrives,
/// unless the app is locked; one that asks for its passphrase waits for the
/// user, as a watch-only wallet waits for its air-gapped signer.
PayjoinSigner? payjoinSignerOf(WalletItemBase wallet) {
  if (payjoinUnavailableReason(wallet) != null) return null;
  final metadata = wallet.hotWalletMetadata;
  if (metadata == null) return PayjoinSigner.airGapped;
  return metadata.enterPassphraseWhenSigning ? PayjoinSigner.hotWalletWithPassphrase : PayjoinSigner.hotWallet;
}

/// Whether each payjoin signature of [wallet] waits for the user.
bool payjoinWaitsForUserSignature(WalletItemBase wallet) {
  final metadata = wallet.hotWalletMetadata;
  return metadata == null || metadata.enterPassphraseWhenSigning;
}

bool payjoinReceiveWaitsForUser(WalletItemBase wallet, {required bool isAppLocked}) =>
    isAppLocked || payjoinWaitsForUserSignature(wallet);
