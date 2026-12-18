import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/widgets/features/qr/body/address_qr_scanner_body.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:coconut_wallet/constants/icon_path.dart';

Future<String?> showAddressScannerBottomSheet(BuildContext context, {required String title}) async {
  MobileScannerController? qrViewController;
  ModalRoute<dynamic>? sheetRoute;
  final qrKey = GlobalKey(debugLabel: 'QR');

  // 스캔 시트가 맨 위에 있을 때만 그 시트를 닫는다. 이미 닫히는 중에 QR이 또 읽히거나 뒤로 가기가 눌리면
  // 아래의 보내기 화면까지 닫혀 지갑 상세로 돌아가던 문제를 막는다.
  void closeSheet(String? result) {
    final route = sheetRoute;
    if (route == null || !route.isCurrent) return;

    route.navigator!.pop(result);
  }

  void onDetect(BarcodeCapture capture) {
    final codes = capture.barcodes;
    if (codes.isEmpty) return;

    final rawValue = codes.first.rawValue;
    if (rawValue == null || rawValue.isEmpty) return;

    closeSheet(rawValue);
  }

  final scannedData = await CommonBottomSheets.showBottomSheet_100<String?>(
    context: context,
    screenName: AnalyticsScreenNames.addressScanQrSheet,
    backgroundColor: Colors.transparent,
    child: Builder(
      builder: (sheetContext) {
        sheetRoute = ModalRoute.of(sheetContext);
        return ClipRRect(
          borderRadius: const BorderRadius.only(topLeft: Radius.circular(32), topRight: Radius.circular(32)),
          child: Material(
            color: sheetContext.coconutColors.surfaceBottomSheet,
            child: Scaffold(
              backgroundColor: Colors.transparent,
              extendBodyBehindAppBar: true,
              // 앱바까지 투명하게 만든 후 아이콘, 화면 이름은 가독성을 위해 white로 색 고정
              appBar: AppBar(
                backgroundColor: Colors.transparent,
                elevation: 0,
                scrolledUnderElevation: 0,
                surfaceTintColor: Colors.transparent,
                centerTitle: true,
                leading: Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    icon: SvgPicture.asset(
                      CommonNavigationIconPath.arrowBack,
                      width: 24,
                      height: 24,
                      colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn),
                    ),
                    onPressed: () {
                      qrViewController = null;
                      closeSheet(null);
                    },
                  ),
                ),
                title: title.isEmpty ? null : Text(title, style: CoconutTypography.body1_16.setColor(Colors.white)),
                actions: [
                  IconButton(
                    icon: SvgPicture.asset(
                      CommonActionIconPath.arrowReload,
                      width: 20,
                      height: 20,
                      colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn),
                    ),
                    onPressed: () {
                      qrViewController?.switchCamera();
                    },
                  ),
                  CoconutLayout.spacing_100w,
                ],
              ),
              body: AddressQrScannerBody(
                qrKey: qrKey,
                onDetect: onDetect,
                setMobileScannerController: (controller) {
                  qrViewController = controller;
                },
              ),
            ),
          ),
        );
      },
    ),
  );

  qrViewController = null;
  return scannedData;
}
