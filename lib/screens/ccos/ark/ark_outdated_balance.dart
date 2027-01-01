import 'dart:async';

import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// 다른 지갑이 잔액을 써서 보이는 잔액이 최신이 아님을 알리고, 원하면 업데이트까지 함. 업데이트했으면 true
Future<bool> showArkOutdatedBalancePopup(BuildContext context, {String? title, String? body}) async {
  final wallet = context.read<ArkWalletProvider>();
  final language = context.read<PreferenceProvider>().language;
  final copy = t.ark_wallet;
  final confirmed = await showDialog<bool>(
    context: context,
    builder:
        (dialogContext) => CoconutPopup(
          languageCode: language,
          title: title ?? copy.outdated_title,
          description: body ?? copy.outdated_body,
          leftButtonText: t.close,
          rightButtonText: copy.outdated_update,
          onTapLeft: () => Navigator.of(dialogContext).pop(false),
          onTapRight: () => Navigator.of(dialogContext).pop(true),
        ),
  );
  if (confirmed != true || !context.mounted) return false;
  final navigator = Navigator.of(context, rootNavigator: true);
  final progress = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: context.coconutColors.loadingOverlay,
    builder:
        (_) => const PopScope(
          canPop: false,
          child: Center(child: FullscreenLoadingIndicator(padding: EdgeInsets.zero, size: 48)),
        ),
  );
  unawaited(navigator.push(progress));
  final ArkBalanceUpdate result;
  try {
    result = await wallet.updateOutdatedBalance();
  } finally {
    if (progress.isActive) navigator.removeRoute(progress);
  }
  if (!context.mounted) return false;
  CoconutToast.showToast(
    context: context,
    text: switch (result) {
      ArkBalanceUpdate.done => copy.outdated_done,
      ArkBalanceUpdate.busy => copy.outdated_busy,
      ArkBalanceUpdate.failed => copy.outdated_failed,
    },
    isVisibleIcon: true,
  );
  return result == ArkBalanceUpdate.done;
}
