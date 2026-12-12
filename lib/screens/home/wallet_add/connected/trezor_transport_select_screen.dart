import 'package:coconut_wallet/services/hardware_wallet/trezor_device.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

class TrezorTransportSelectScreen extends StatelessWidget {
  final int? walletId;
  final String? psbtBase64;
  final String? walletName;
  final String? walletFingerprint;

  const TrezorTransportSelectScreen({
    super.key,
    this.walletId,
    this.psbtBase64,
    this.walletName,
    this.walletFingerprint,
  });

  static Future<TrezorTransport?> showSelectionSheet(
    BuildContext context, {
    String screenName = 'trezor-reconnect-transport-selection',
  }) {
    final strings = t.wallet_connect_screen.guide_trezor.transport_select;
    return CommonBottomSheets.showBottomSheet<TrezorTransport>(
      context: context,
      title: strings.title,
      screenName: screenName,
      showDragHandle: true,
      child: Builder(
        builder:
            (sheetContext) => SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _TransportOptionCard(
                      iconPath: ThirdPartyWalletTypeIconPath.trezor,
                      title: strings.btn.ble,
                      subtitle: strings.notice_ble,
                      onTap: () => Navigator.pop(sheetContext, TrezorTransport.ble),
                    ),
                    const SizedBox(height: 12),
                    _TransportOptionCard(
                      iconPath: ThirdPartyWalletTypeIconPath.trezor,
                      title: strings.btn.usb,
                      subtitle: strings.notice_usb,
                      onTap: () => Navigator.pop(sheetContext, TrezorTransport.usb),
                    ),
                  ],
                ),
              ),
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = t.wallet_connect_screen.guide_trezor.transport_select;

    return Scaffold(
      backgroundColor: context.coconutColors.background,
      appBar: CoconutAppBar.build(title: strings.title, context: context, isBottom: true),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 32),
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _TransportOptionCard(
                        iconPath: ThirdPartyWalletTypeIconPath.trezor,
                        title: strings.btn.ble,
                        subtitle: strings.notice_ble,
                        onTap: () => _selectBle(context),
                      ),
                      CoconutLayout.spacing_300h,
                      _TransportOptionCard(
                        iconPath: ThirdPartyWalletTypeIconPath.trezor,
                        title: strings.btn.usb,
                        subtitle: strings.notice_usb,
                        onTap: () => _selectUsb(context),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _selectBle(BuildContext context) {
    Navigator.pop(context);
    Navigator.pushNamed(
      context,
      AppRouteNames.trezorBleConnect,
      arguments: TrezorBleConnectRouteArgs(
        walletId: walletId,
        psbtBase64: psbtBase64,
        walletName: walletName,
        walletFingerprint: walletFingerprint,
      ),
    );
  }

  void _selectUsb(BuildContext context) {
    Navigator.pop(context);
    Navigator.pushNamed(
      context,
      AppRouteNames.trezorUsbConnect,
      arguments: TrezorUsbConnectRouteArgs(
        walletId: walletId,
        psbtBase64: psbtBase64,
        walletName: walletName,
        walletFingerprint: walletFingerprint,
      ),
    );
  }
}

class _TransportOptionCard extends StatelessWidget {
  final String iconPath;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _TransportOptionCard({
    required this.iconPath,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ShrinkAnimationButton(
      defaultColor: context.coconutColors.surface,
      borderRadius: CoconutStyles.radius_200,
      onPressed: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Row(
          children: [
            SvgPicture.asset(
              iconPath,
              width: 40,
              height: 40,
              colorFilter: ColorFilter.mode(context.coconutColors.primaryText, BlendMode.srcIn),
            ),
            CoconutLayout.spacing_400w,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: CoconutTypography.body1_16_Bold.setColor(context.coconutColors.primaryText)),
                  CoconutLayout.spacing_50h,
                  Text(subtitle, style: CoconutTypography.body3_12.setColor(context.coconutColors.secondaryText)),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: context.coconutColors.secondaryText, size: 20),
          ],
        ),
      ),
    );
  }
}
