import 'dart:async';

import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/repository/secure_storage/hot_wallet_secret_repository.dart';
import 'package:coconut_wallet/screens/home/wallet_add/wallet_add_actions.dart';
import 'package:coconut_wallet/widgets/common/dialogs/dialog.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// [error]가 이 기기에 니모닉이 없다는 오류일 때만 복원 안내를 띄우고 true 반환
/// 복원하기는 [walletId] 지갑의 니모닉만 받는 복원 화면을 엶
Future<bool> showHotWalletSecretUnavailableDialogIfNeeded(BuildContext context, Object error, int walletId) async {
  if (error is! HotWalletSecretUnavailableError) return false;

  var shouldRestore = false;
  await showConfirmDialog(
    context,
    context.read<PreferenceProvider>().language,
    t.wallet_home_screen.hot_wallet_restore.secret_unavailable_title,
    t.wallet_home_screen.hot_wallet_restore.secret_unavailable_description,
    leftButtonText: t.close,
    rightButtonText: t.wallet_home_screen.hot_wallet_restore.secret_unavailable_restore,
    onTapRight: () {
      shouldRestore = true;
      Navigator.pop(context);
    },
  );
  // 호출부가 서명용 비밀값을 바로 지울 수 있도록 복원 화면 진입을 기다리지 않음
  if (shouldRestore && context.mounted) unawaited(_openRestore(context, walletId));
  return true;
}

Future<void> _openRestore(BuildContext context, int walletId) async {
  if (!await WalletAddActions.ensureDevicePasscode(context) || !context.mounted) return;
  await Navigator.pushNamed(
    context,
    AppRouteNames.hotWalletRestore,
    arguments: HotWalletRestoreRouteArgs(hotWalletIdToReplaceSecret: walletId),
  );
}
