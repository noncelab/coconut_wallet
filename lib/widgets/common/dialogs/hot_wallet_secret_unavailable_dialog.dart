import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/repository/secure_storage/hot_wallet_secret_repository.dart';
import 'package:coconut_wallet/widgets/common/dialogs/dialog.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// [error]가 이 기기에 니모닉이 없다는 오류일 때만 복원 안내를 띄우고 true 반환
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
  if (shouldRestore && context.mounted) {
    await Navigator.pushNamed(
      context,
      AppRouteNames.hotWalletRestore,
      arguments: HotWalletRestoreRouteArgs(hotWalletIdToReplaceSecret: walletId),
    );
  }
  return true;
}
