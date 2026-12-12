import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/screens/common/pin_check_screen.dart';
import 'package:coconut_wallet/services/security/hot_wallet_authenticator.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class FlutterHotWalletAuthenticator implements HotWalletAuthenticator {
  const FlutterHotWalletAuthenticator(
    this.context, {
    this.isCurrent,
    this.onPinSheetOpened,
    this.onPinSheetCancelled,
    this.requireStoredPin = false,
    this.screenName = AnalyticsScreenNames.hotWalletAuthSheet,
  });

  final BuildContext context;

  /// 생체 인증의 답을 받은 뒤 PIN을 띄우기 전에 묻는다: 이 인증을 아직 이어 가도 되는가. 없으면 화면이 살아 있는지만 본다.
  final bool Function()? isCurrent;

  /// PIN 시트를 올린 바로 그 자리에서 부른다. 호출자가 자기 인증의 시트를 구별할 수 있다.
  final VoidCallback? onPinSheetOpened;
  final VoidCallback? onPinSheetCancelled;
  final bool requireStoredPin;

  /// PIN 시트의 분석 화면 이름
  final String screenName;

  @override
  Future<bool> authenticate() async {
    final authProvider = context.read<AuthProvider>();
    if (requireStoredPin) {
      if (await authProvider.readYubikeyPin() != YubikeyPinAccess.ready ||
          !context.mounted ||
          isCurrent?.call() == false) {
        return false;
      }
    } else if (!authProvider.isAuthEnabled) {
      return true;
    }

    if (await authProvider.isBiometricsAuthValid()) return true;
    if (!context.mounted || isCurrent?.call() == false) return false;

    ModalRoute<dynamic>? pinRoute;
    final pinVerified = CommonBottomSheets.showCustomHeightBottomSheet<bool>(
      context: context,
      screenName: screenName,
      heightRatio: 0.9,
      child:
          requireStoredPin
              ? Builder(
                builder: (context) {
                  pinRoute = ModalRoute.of(context);
                  return const PinCheckScreen(allowBiometrics: false, requireCurrentRoute: true);
                },
              )
              : const PinCheckScreen(allowBiometrics: false),
    );
    onPinSheetOpened?.call();
    final result = await pinVerified;
    if (result == null) onPinSheetCancelled?.call();
    if (result == true && requireStoredPin) await pinRoute?.completed;
    return result == true;
  }
}
