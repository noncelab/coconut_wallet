import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/payjoin_receive_signing.dart';
import 'package:coconut_wallet/screens/common/flutter_hot_wallet_authenticator.dart';
import 'package:coconut_wallet/screens/payjoin/payjoin_vault_sign_screen.dart';
import 'package:coconut_wallet/screens/send/hot_wallet_passphrase_input_sheet.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_psbt.dart' show finalizeDeviceSignedPsbt;
import 'package:coconut_wallet/utils/logger.dart';
import 'package:flutter/material.dart';

/// 보낸 사람의 거래에 서명받아 받기 세션에 넘긴다
Future<void> signPayjoinReceive(BuildContext context, PayjoinReceiveSigning payjoin) async {
  final psbtToSign = payjoin.psbtToSign;
  final wallet = payjoin.signingWallet;
  if (psbtToSign == null || wallet == null || payjoin.isSigning) return;
  if (payjoin.signsWithPassphrase) {
    await _signWithPassphrase(context, payjoin);
    return;
  }
  if (payjoin.signsWithAppLock) {
    await _signWithAppLock(context, payjoin);
    return;
  }
  final signed = await Navigator.push<String>(
    context,
    MaterialPageRoute(
      settings: const RouteSettings(name: AnalyticsScreenNames.payjoinVaultSign),
      builder:
          (_) => PayjoinVaultSignScreen(
            psbtBase64: psbtToSign,
            walletImportSource: wallet.walletImportSource,
            instruction:
                wallet.walletImportSource == WalletImportSource.coconutVault
                    ? t.payjoin.vault_sign_receive(name: wallet.name)
                    : t.payjoin.device_sign_receive(device: wallet.walletImportSource.displayName),
            accept: (answer) => finalizeDeviceSignedPsbt(answer, shownPsbtBase64: psbtToSign),
          ),
    ),
  );
  if (signed == null || !context.mounted) return;
  await _runSigning(context, payjoin, () => payjoin.submitSigned(signed));
}

Future<void> _runSigning(BuildContext context, PayjoinReceiveSigning payjoin, Future<void> Function() sign) async {
  try {
    await payjoin.runSigning(sign);
  } catch (e) {
    Logger.error('Payjoin receive signing failed: $e');
    if (!context.mounted) return;
    CoconutToast.showToast(
      context: context,
      isVisibleIcon: true,
      iconPath: CommonStateIconPath.triangleWarning,
      text: t.send_confirm_screen.signing_failed_title,
      level: CoconutToastLevel.warning,
    );
  }
}

Future<void> _signWithAppLock(BuildContext context, PayjoinReceiveSigning payjoin) async {
  final authenticated = await AppGuard.runWithoutPrivacyScreen(
    () => FlutterHotWalletAuthenticator(context).authenticate(),
  );
  if (!authenticated || !context.mounted) return;
  await _runSigning(context, payjoin, () => AppGuard.runWithoutPrivacyScreen(payjoin.signWithStoredKey));
}

Future<void> _signWithPassphrase(BuildContext context, PayjoinReceiveSigning payjoin) async {
  final passphrase = await promptHotWalletPassphrase(
    context,
    screenName: AnalyticsScreenNames.payjoinPassphraseSheet,
    validate: payjoin.validatePassphrase,
  );
  if (passphrase == null || !context.mounted) return;
  try {
    await _runSigning(
      context,
      payjoin,
      () => AppGuard.runWithoutPrivacyScreen(() => payjoin.signWithPassphrase(passphrase)),
    );
  } finally {
    passphrase.fillRange(0, passphrase.length, 0);
  }
}
