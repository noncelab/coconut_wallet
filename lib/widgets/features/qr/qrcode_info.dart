import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/widgets/features/qr/adaptive_qr_image.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/view_data_handler/i_qr_view_data_handler.dart';
import 'package:coconut_wallet/widgets/features/qr/input_and_share_overlay.dart';
import 'package:coconut_wallet/widgets/common/buttons/copy_text_container.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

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

  /// QR 위를 덮는 위젯, 준비 중 표시용
  final Widget? qrOverlay;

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
    this.qrOverlay,
  });

  @override
  State<QrCodeInfo> createState() => _QrCodeInfoState();
}

enum _CopiedSpot { qr, text }

class _QrCodeInfoState extends State<QrCodeInfo> {
  static const _amountTransitionDuration = Duration(milliseconds: 300);
  static const _copiedNoticeDuration = Duration(seconds: 3);
  static const _copyRevealDuration = Duration(milliseconds: 300);

  _CopiedSpot? _copiedSpot;
  Timer? _copiedTimer;
  bool _isQrPressed = false;
  final _copyBoxKey = GlobalKey();
  final _qrNoticeKey = GlobalKey();
  final _boxNoticeKey = GlobalKey();

  // 사라지는 블록은 높이 계산에서 빼야 영역이 바로 줄기 시작한다. 줄어드는 동안 영역 밖으로 나온 부분은 아래 주소 박스가 덮는다.
  static Widget _layoutAmountSlot(Widget? current, List<Widget> previous) => Stack(
    clipBehavior: Clip.none,
    children: [
      for (final child in previous) Positioned(top: 0, left: 0, right: 0, child: child),
      if (current != null) current,
    ],
  );

  @override
  void didUpdateWidget(covariant QrCodeInfo oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 다른 주소나 금액으로 바뀌면 방금 복사한 값과 달라지므로 알림을 거둔다.
    if (oldWidget.qrData != widget.qrData) {
      _copiedTimer?.cancel();
      _copiedSpot = null;
    }
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  void _showCopied(_CopiedSpot spot) {
    if (!mounted) return;
    _copiedTimer?.cancel();
    setState(() => _copiedSpot = spot);
    _copiedTimer = Timer(_copiedNoticeDuration, () {
      if (mounted) setState(() => _copiedSpot = null);
    });
    // 알림 문구는 다음 프레임에 배치되므로 그 뒤에 자리를 잰다.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _copiedSpot == spot) _reveal(spot);
    });
  }

  // 알림 문구가 화면 밖으로 나가 있으면 보일 만큼만 스크롤하고, 이미 여유 있게 보이면 움직이지 않는다.
  // 하단 버튼 영역이 주소 박스를 덮는 화면에서는 합의한 대로 박스 전체를 버튼 위로 올린다.
  void _reveal(_CopiedSpot spot) {
    final covered = spot == _CopiedSpot.text ? InputAndShareOverlay.coveredHeightOf(context) : 0.0;
    final target = covered > 0 ? _copyBoxKey : (spot == _CopiedSpot.qr ? _qrNoticeKey : _boxNoticeKey);
    final box = target.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    // 문구만 보이게 할 때는 화면 가장자리에 붙지 않게 위아래로 16씩 여유를 둔다.
    final margin = covered > 0 ? 0.0 : 16.0;
    box.showOnScreen(
      rect: Rect.fromLTRB(0, -margin, box.size.width, box.size.height + covered + margin),
      duration: _copyRevealDuration,
      curve: Curves.easeInOut,
    );
  }

  Future<void> _copyFromQr() async {
    await Clipboard.setData(ClipboardData(text: widget.qrData));
    _showCopied(_CopiedSpot.qr);
  }

  void _setQrPressed(bool pressed) {
    if (_isQrPressed != pressed) setState(() => _isQrPressed = pressed);
  }

  // 주소 QR은 눌러도 복사한다. 알림은 공유 이미지에 찍히지 않게 캡처 영역 밖에 겹친다.
  // ShrinkAnimationButton은 배경을 잘라 QR 카드 그림자가 잘리므로, 같은 값(0.97, 100ms)으로 크기만 줄인다.
  Widget _copyableQr(Widget qrImage) {
    return GestureDetector(
      excludeFromSemantics: true,
      onTapDown: (_) => _setQrPressed(true),
      onTapUp: (_) => _setQrPressed(false),
      onTapCancel: () => _setQrPressed(false),
      onTap: _copyFromQr,
      child: AnimatedScale(
        scale: _isQrPressed ? 0.97 : 1,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeInOut,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // 화면 읽기 프로그램에는 QR 그림 대신 주소 복사 버튼으로 알린다.
            Semantics(button: true, label: t.copy_address, onTap: _copyFromQr, excludeSemantics: true, child: qrImage),
            // 카드와 같은 모양을 그대로 겹치면 모서리 안티에일리어싱 틈으로 흰 카드가 비쳐서 1px 바깥까지 덮는다.
            Positioned(
              left: AdaptiveQrImage.frameMargin.left - 1,
              right: AdaptiveQrImage.frameMargin.right - 1,
              top: -1,
              bottom: -1,
              child: _CopiedNotice(
                messageKey: _qrNoticeKey,
                visible: _copiedSpot == _CopiedSpot.qr,
                borderRadius: BorderRadius.circular(CoconutStyles.radius_100 + 1),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final qrImage = RepaintBoundary(
      key: widget.qrCaptureKey,
      child: Stack(
        children: [
          AdaptiveQrImage(
            key: ValueKey(widget.qrViewDataHandler == null ? 'static-${widget.qrData}' : 'animated-${widget.qrData}'),
            qrData: widget.qrViewDataHandler == null ? widget.qrData : null,
            qrViewDataHandler: widget.qrViewDataHandler,
            embedWidget: widget.embedWidget,
            qrInternalPadding: widget.qrInternalPadding,
            qrPadding: widget.qrPadding,
          ),
          if (widget.qrOverlay != null) Positioned.fill(child: widget.qrOverlay!),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (widget.qrcodeTopWidget != null) ...[widget.qrcodeTopWidget!, CoconutLayout.spacing_400h],
        widget.isAddress ? _copyableQr(qrImage) : qrImage,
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
          child: Stack(
            key: _copyBoxKey,
            children: [
              CopyTextContainer(
                text: widget.displayText ?? widget.qrData,
                copyText: widget.qrData,
                textStyle: widget.textStyle ?? CoconutTypography.body2_14.setColor(context.coconutColors.secondaryText),
                isAddress: widget.isAddress,
                padding: const EdgeInsets.all(20),
                onCopied: widget.isAddress ? () => _showCopied(_CopiedSpot.text) : null,
              ),
              if (widget.isAddress)
                Positioned.fill(
                  child: _CopiedNotice(
                    messageKey: _boxNoticeKey,
                    visible: _copiedSpot == _CopiedSpot.text,
                    borderRadius: BorderRadius.circular(CoconutStyles.radius_400),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 복사한 자리를 잠깐 불투명 유리처럼 흐리게 덮고 "주소가 복사됐어요"를 보여 준다. 아래 요소를 누르는 데는 끼어들지 않는다.
class _CopiedNotice extends StatelessWidget {
  const _CopiedNotice({required this.messageKey, required this.visible, required this.borderRadius});

  final GlobalKey messageKey;
  final bool visible;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return IgnorePointer(
      // 흐림 필터는 Opacity 안에서 흐려 보이지 않을 수 있어서, 흐림 정도와 유리 색, 글자를 함께 키우고 줄인다.
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: visible ? 1 : 0),
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        builder: (context, progress, child) {
          // 나타나기 시작한 첫 프레임에도 문구를 배치해야 그 자리를 재서 스크롤할 수 있다.
          if (progress == 0 && !visible) return const SizedBox.shrink();
          return ClipRRect(
            borderRadius: borderRadius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 20 * progress, sigmaY: 20 * progress),
              child: ColoredBox(
                color: colors.background.withValues(alpha: 0.6 * progress),
                child: Opacity(opacity: progress, child: child),
              ),
            ),
          );
        },
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Semantics(
              key: messageKey,
              container: true,
              liveRegion: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SvgPicture.asset(
                    CommonActionIconPath.check,
                    width: 16,
                    excludeFromSemantics: true,
                    colorFilter: ColorFilter.mode(colors.primaryText, BlendMode.srcIn),
                  ),
                  CoconutLayout.spacing_200w,
                  Flexible(
                    child: Text(
                      t.address_copied,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: CoconutTypography.body1_16_Bold.setColor(colors.primaryText),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
