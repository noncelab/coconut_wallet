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
  final Widget? amountInfo;
  final bool isAddress;
  final Widget? embedWidget;
  final GlobalKey? qrCaptureKey;
  final TextStyle? textStyle;
  final double? qrInternalPadding;
  final EdgeInsets qrPadding;
  final IQrViewDataHandler? qrViewDataHandler;

  const QrCodeInfo({
    super.key,
    required this.qrData,
    this.displayText,
    this.qrcodeTopWidget,
    this.amountInfo,
    this.isAddress = false,
    this.embedWidget,
    this.qrCaptureKey,
    this.textStyle,
    this.qrInternalPadding,
    this.qrViewDataHandler,
    this.qrPadding = const EdgeInsets.all(12),
  });

  @override
  State<QrCodeInfo> createState() => _QrCodeInfoState();
}

class _QrCodeInfoState extends State<QrCodeInfo> {
  static const _amountTransitionDuration = Duration(milliseconds: 300);

  // 사라지는 블록은 높이 계산에서 빼야 영역이 바로 줄기 시작한다. 줄어드는 동안 영역 밖으로 나온 부분은 아래 주소 박스가 덮는다.
  static Widget _layoutAmountSlot(Widget? current, List<Widget> previous) => Stack(
    clipBehavior: Clip.none,
    children: [
      for (final child in previous) Positioned(top: 0, left: 0, right: 0, child: child),
      if (current != null) current,
    ],
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (widget.qrcodeTopWidget != null) ...[widget.qrcodeTopWidget!, CoconutLayout.spacing_400h],
        RepaintBoundary(
          key: widget.qrCaptureKey,
          child: AdaptiveQrImage(
            key: ValueKey(widget.qrViewDataHandler == null ? 'static-${widget.qrData}' : 'animated-${widget.qrData}'),
            qrData: widget.qrViewDataHandler == null ? widget.qrData : null,
            qrViewDataHandler: widget.qrViewDataHandler,
            embedWidget: widget.embedWidget,
            qrInternalPadding: widget.qrInternalPadding,
            qrPadding: widget.qrPadding,
          ),
        ),
        AnimatedSize(
          duration: _amountTransitionDuration,
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: _amountTransitionDuration,
            switchInCurve: Curves.easeInOut,
            switchOutCurve: Curves.easeInOut,
            layoutBuilder: _layoutAmountSlot,
            child:
                widget.amountInfo == null
                    ? const SizedBox(key: ValueKey('no-amount'), width: double.infinity, height: 32)
                    : SizedBox(
                      key: const ValueKey('amount'),
                      width: double.infinity,
                      child: Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: widget.amountInfo),
                    ),
          ),
        ),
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
