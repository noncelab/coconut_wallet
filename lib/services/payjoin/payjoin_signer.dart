import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_config.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// Who signs a wallet's side of a payjoin.
enum PayjoinSigner {
  /// The app, with the wallet's own key, without asking the user again.
  hotWallet,

  /// Coconut Vault, over QR. Each signature is a round trip the user makes,
  /// and the counterparty waits for it.
  coconutVault,
}

/// Why a wallet cannot take part in a payjoin.
enum PayjoinUnavailableReason { notMainnet, multisig, inheritance, passphraseWhenSigning, unsupportedSigner }

@visibleForTesting
bool? payjoinNetworkAllowedOverride;

bool get isPayjoinNetworkAllowed =>
    payjoinNetworkAllowedOverride ??
    (NetworkType.currentNetworkType == NetworkType.mainnet || PayjoinConfig.enabledOffMainnet);

/// Null when [wallet] can take part in a payjoin.
PayjoinUnavailableReason? payjoinUnavailableReason(WalletItemBase wallet) {
  if (!isPayjoinNetworkAllowed) return PayjoinUnavailableReason.notMainnet;
  if (wallet.walletType == WalletType.multiSignature) return PayjoinUnavailableReason.multisig;
  if (wallet.walletType == WalletType.taproot) return PayjoinUnavailableReason.inheritance;
  final metadata = wallet.hotWalletMetadata;
  if (metadata != null) {
    return metadata.enterPassphraseWhenSigning ? PayjoinUnavailableReason.passphraseWhenSigning : null;
  }
  if (wallet.walletImportSource == WalletImportSource.coconutVault &&
      wallet.walletBase.addressType == AddressType.p2wpkh) {
    return null;
  }
  return PayjoinUnavailableReason.unsupportedSigner;
}

/// How [wallet] signs its side of a payjoin, or null if it cannot take part.
///
/// Payjoin here is limited to single-signature wallets. A hot wallet must
/// sign without asking for a passphrase, since the counterparty's proposal
/// arrives while the session runs. A watch-only wallet signs with Coconut
/// Vault, which accepts payjoin PSBTs for single-signature P2WPKH wallets.
PayjoinSigner? payjoinSignerOf(WalletItemBase wallet) {
  if (payjoinUnavailableReason(wallet) != null) return null;
  return wallet.hotWalletMetadata != null ? PayjoinSigner.hotWallet : PayjoinSigner.coconutVault;
}
