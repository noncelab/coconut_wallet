import 'dart:typed_data';

import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/view_model/ccos/ark/ark_wallet_home_view_model.dart';
import 'package:coconut_wallet/screens/common/flutter_hot_wallet_authenticator.dart';
import 'package:flutter/widgets.dart';

/// 백업 흐름이 진행 중인지. 생체 인증이 뜨기 전에 버튼을 연타해도 백업 화면이 한 번만 열리게 한다
bool _backupInProgress = false;

/// 인증 뒤 코코넛 니모닉 백업 화면(단어 보기 → 확인 퀴즈)을 열고, 확인을 마치면 백업 완료로 기록
Future<void> startArkWalletBackup(BuildContext context, ArkWalletProvider wallet, {bool allowSkip = false}) async {
  if (_backupInProgress) return;
  _backupInProgress = true;
  try {
    await _runArkWalletBackup(context, wallet, allowSkip: allowSkip);
  } finally {
    _backupInProgress = false;
  }
}

Future<void> _runArkWalletBackup(BuildContext context, ArkWalletProvider wallet, {required bool allowSkip}) async {
  final viewModel = ArkWalletHomeViewModel(wallet, FlutterHotWalletAuthenticator(context));
  final mnemonic = await AppGuard.runWithoutPrivacyScreen(viewModel.unlockForBackup);
  if (mnemonic == null || !context.mounted) {
    mnemonic?.fillRange(0, mnemonic.length, 0);
    return;
  }
  try {
    final confirmed = await Navigator.pushNamed(
      context,
      AppRouteNames.hotWalletMnemonicBackup,
      arguments: HotWalletMnemonicBackupRouteArgs(
        mnemonic: mnemonic,
        passphrase: Uint8List(0),
        notice: t.ark_wallet.backup_one_wallet,
        allowSkip: allowSkip,
      ),
    );
    await viewModel.finishBackup(confirmed: confirmed == true);
  } finally {
    mnemonic.fillRange(0, mnemonic.length, 0);
  }
}
