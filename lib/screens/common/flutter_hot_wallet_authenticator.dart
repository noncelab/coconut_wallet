import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/screens/common/pin_check_screen.dart';
import 'package:coconut_wallet/services/security/hot_wallet_authenticator.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class FlutterHotWalletAuthenticator implements HotWalletAuthenticator {
  const FlutterHotWalletAuthenticator(this.context, {this.isCurrent, this.onPinSheetOpened});

  final BuildContext context;

  /// 생체 인증의 답을 받은 뒤 PIN을 띄우기 전에 묻는다: 이 인증을 아직 이어 가도 되는가. 없으면 화면이 살아 있는지만 본다.
  final bool Function()? isCurrent;

  /// PIN 시트를 올린 바로 그 자리에서 부른다. 호출자가 자기 인증의 시트를 구별할 수 있다.
  final VoidCallback? onPinSheetOpened;

  @override
  Future<bool> authenticate() async {
    final authProvider = context.read<AuthProvider>();
    if (!authProvider.isAuthEnabled) return true;

    if (await authProvider.isBiometricsAuthValid()) return true;
    if (!context.mounted || isCurrent?.call() == false) return false;

    final pinVerified = CommonBottomSheets.showCustomHeightBottomSheet<bool>(
      context: context,
      screenName: AnalyticsScreenNames.hotWalletAuthSheet,
      heightRatio: 0.9,
      child: const PinCheckScreen(allowBiometrics: false),
    );
    onPinSheetOpened?.call();
    return await pinVerified == true;
  }
}
