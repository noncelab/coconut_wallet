import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_config.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_signer.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../mock/wallet_mock.dart';

void main() {
  setUp(() {
    NetworkType.setNetworkType(NetworkType.regtest);
    payjoinNetworkAllowedOverride = true;
  });
  tearDown(() {
    NetworkType.setNetworkType(NetworkType.testnet);
    payjoinNetworkAllowedOverride = null;
  });

  const wpkh =
      "wpkh([D45AA182/84'/1'/0']vpub5YtEovN9MqeUZxWqdpUKngsiaLCPFY34KpWGQVk9Tjq8G5SYcRFj9s5aCKeAQYGunG7LrFkA5obtH8kPJiv92JtWHfRvnir6PDvhd4p93Pp/<0;1>/*)#rcn2hj6y";

  SinglesigWalletItem singleSig({
    WalletImportSource source = WalletImportSource.coconutVault,
    bool? passphraseAtSigning,
  }) => SinglesigWalletItem(
    id: 1,
    name: 'w',
    colorIndex: 0,
    iconIndex: 0,
    descriptor: wpkh,
    walletImportSource: source,
    hotWalletMetadata:
        passphraseAtSigning == null
            ? null
            : HotWalletMetadata(
              walletId: 1,
              secureStorageKey: 'k',
              masterFingerprint: 'D45AA182',
              derivationPath: "m/84'/1'/0'",
              accountIndex: 0,
              backupVerified: true,
              enterPassphraseWhenSigning: passphraseAtSigning,
              createdAt: DateTime(2026),
            ),
  );

  test('a hot wallet signs itself, with a typed passphrase when it keeps none', () {
    expect(payjoinSignerOf(singleSig(passphraseAtSigning: false)), PayjoinSigner.hotWallet);
    expect(payjoinSignerOf(singleSig(passphraseAtSigning: true)), PayjoinSigner.hotWalletWithPassphrase);
  });

  test('only a hot wallet that keeps its passphrase signs without the user', () {
    expect(payjoinWaitsForUserSignature(singleSig(passphraseAtSigning: false)), isFalse);
    expect(payjoinWaitsForUserSignature(singleSig(passphraseAtSigning: true)), isTrue);
    expect(payjoinWaitsForUserSignature(singleSig()), isTrue);
  });

  test('the app lock makes every receiver signature wait for the user', () {
    expect(payjoinReceiveWaitsForUser(singleSig(passphraseAtSigning: false), isAppLocked: false), isFalse);
    expect(payjoinReceiveWaitsForUser(singleSig(passphraseAtSigning: false), isAppLocked: true), isTrue);
    expect(payjoinReceiveWaitsForUser(singleSig(passphraseAtSigning: true), isAppLocked: false), isTrue);
    expect(payjoinReceiveWaitsForUser(singleSig(), isAppLocked: false), isTrue);
  });

  test('a watch-only wallet from Coconut Vault signs with the vault', () {
    expect(payjoinSignerOf(singleSig()), PayjoinSigner.airGapped);
  });

  test('air-gapped signers that read PSBTs sign over QR', () {
    for (final source in [
      WalletImportSource.keystone,
      WalletImportSource.jade,
      WalletImportSource.seedSigner,
      WalletImportSource.coldCard,
      WalletImportSource.krux,
      WalletImportSource.passport,
    ]) {
      expect(payjoinSignerOf(singleSig(source: source)), PayjoinSigner.airGapped, reason: '$source');
    }
  });

  test('other signers and multisig wallets take no part', () {
    expect(payjoinSignerOf(singleSig(source: WalletImportSource.trezor)), isNull);
    expect(payjoinSignerOf(singleSig(source: WalletImportSource.bitbox02)), isNull);
    expect(payjoinSignerOf(singleSig(source: WalletImportSource.extendedPublicKey)), isNull);
    expect(payjoinSignerOf(WalletMock.createMultiSigWalletItem()), isNull);
  });

  test('off the main network no wallet takes part, and the reason says so', () {
    payjoinNetworkAllowedOverride = false;
    expect(payjoinSignerOf(singleSig(passphraseAtSigning: false)), isNull);
    expect(payjoinUnavailableReason(singleSig()), PayjoinUnavailableReason.notMainnet);
  });

  test('payjoin is open on mainnet and regtest, and closed on testnet', () {
    payjoinNetworkAllowedOverride = null;
    NetworkType.setNetworkType(NetworkType.mainnet);
    expect(isPayjoinNetworkAllowed, isTrue);
    NetworkType.setNetworkType(NetworkType.regtest);
    expect(isPayjoinNetworkAllowed, isTrue);
    expect(payjoinUnavailableReason(singleSig()), isNull);
    NetworkType.setNetworkType(NetworkType.testnet);
    expect(isPayjoinNetworkAllowed, PayjoinConfig.enabledOffMainnet);
  });

  test('each excluded wallet carries its reason', () {
    expect(payjoinUnavailableReason(singleSig(passphraseAtSigning: true)), isNull);
    expect(
      payjoinUnavailableReason(singleSig(source: WalletImportSource.trezor)),
      PayjoinUnavailableReason.unsupportedSigner,
    );
    expect(payjoinUnavailableReason(WalletMock.createMultiSigWalletItem()), PayjoinUnavailableReason.multisig);
    expect(payjoinUnavailableReason(singleSig()), isNull);
  });
}
