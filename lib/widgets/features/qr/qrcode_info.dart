import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/widgets/features/qr/adaptive_qr_image.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/view_data_handler/i_qr_view_data_handler.dart';
import 'package:coconut_wallet/widgets/common/buttons/copy_text_container.dart';
import 'package:flutter/material.dart';

class QrCodeInfo extends StatefulWidget {
  final String qrData;
  final String? displayText;
  final Widget? qrcodeTopWidget;
  final bool isAddress;
  final Widget? embedWidget;
  final GlobalKey? qrCaptureKey;
  final TextStyle? textStyle;
  final double? qrInternalPadding;
  final EdgeInsets qrPadding;
  final IQrViewDataHandler? qrViewDataHandler;

  /// QR 위를 덮는 위젯, 준비 중 표시용
  final Widget? qrOverlay;

  const QrCodeInfo({
    super.key,
    required this.qrData,
    this.displayText,
    this.qrcodeTopWidget,
    this.isAddress = false,
    this.embedWidget,
    this.qrCaptureKey,
    this.textStyle,
    this.qrInternalPadding,
    this.qrViewDataHandler,
    this.qrPadding = const EdgeInsets.all(12),
    this.qrOverlay,
  });

  @override
  State<QrCodeInfo> createState() => _QrCodeInfoState();
}

class _QrCodeInfoState extends State<QrCodeInfo> {
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (widget.qrcodeTopWidget != null) ...[widget.qrcodeTopWidget!, CoconutLayout.spacing_400h],
        RepaintBoundary(
          key: widget.qrCaptureKey,
          child: Stack(
            children: [
              AdaptiveQrImage(
                key: ValueKey(
                  widget.qrViewDataHandler == null ? 'static-${widget.qrData}' : 'animated-${widget.qrData}',
                ),
                qrData: widget.qrViewDataHandler == null ? widget.qrData : null,
                qrViewDataHandler: widget.qrViewDataHandler,
                embedWidget: widget.embedWidget,
                qrInternalPadding: widget.qrInternalPadding,
                qrPadding: widget.qrPadding,
              ),
              if (widget.qrOverlay != null) Positioned.fill(child: widget.qrOverlay!),
            ],
          ),
        ),
        const SizedBox(height: 32),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: CopyTextContainer(
            text: widget.displayText ?? widget.qrData,
            copyText: widget.qrData,
            textStyle: widget.textStyle ?? CoconutTypography.body2_14.setColor(context.coconutColors.secondaryText),
            isAddress: widget.isAddress,
            padding: const EdgeInsets.all(20),
          ),
        ),
      ],
    );
  }
}
