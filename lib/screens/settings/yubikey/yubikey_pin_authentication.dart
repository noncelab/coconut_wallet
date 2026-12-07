import 'dart:async';

import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/screens/common/flutter_hot_wallet_authenticator.dart';
import 'package:coconut_wallet/screens/common/pin_check_screen.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_route_attempt.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

Future<bool> requireYubikeyLocalAuth(
  BuildContext context,
  YubikeyLocalStep step, {
  required VoidCallback onPinSheetOpened,
  required VoidCallback onPinSheetCancelled,
}) =>
    FlutterHotWalletAuthenticator(
      context,
      requireStoredPin: true,
      isCurrent: step.isCurrent,
      onPinSheetOpened: () {
        step.openedSheet();
        onPinSheetOpened();
      },
      onPinSheetCancelled: onPinSheetCancelled,
    ).authenticate();

Future<bool> restoreYubikeyPinFlag(BuildContext context) async {
  final auth = context.read<AuthProvider>();
  final attempt = YubikeyRouteAttempt(context);
  try {
    if (!attempt.canOpenRoute()) return false;
    final sheet = CommonBottomSheets.showCustomHeightBottomSheet<bool>(
      context: context,
      screenName: AnalyticsScreenNames.hotWalletAuthSheet,
      heightRatio: 0.9,
      child: PinCheckScreen(
        allowBiometrics: false,
        verifyExistingPin: (pin) => auth.verifyExistingPinAndRestoreFlag(pin, isCurrent: attempt.isCurrent),
      ),
    );
    attempt.ownTopRoute();
    return await Future.any([sheet, attempt.cancelled.then((_) => false)]) == true && attempt.isCurrent();
  } finally {
    attempt.dispose();
  }
}
