import 'dart:math' as math;

import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutUnderlinedButton;
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_guide.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_layout.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

enum _ConnectionStage { waiting, nfc, usb, nfcRetry, verified }

class YubikeyConnectSheet extends StatelessWidget {
  const YubikeyConnectSheet({
    super.key,
    required this.nfc,
    required this.usb,
    this.nfcDisabled = false,
    required this.event,
    required this.onCancel,
    this.onRetryNfc,
    this.verified = false,
    this.onVerifiedShown,
  });

  final bool nfc;
  final bool usb;
  final bool nfcDisabled;
  final YubikeyEvent? event;
  final VoidCallback onCancel;
  final VoidCallback? onRetryNfc;
  final bool verified;
  final VoidCallback? onVerifiedShown;

  /// Outer modal height in logical pixels at the default text size, including its chrome.
  static const height = 512.0;
  static const _largeTextHeight = 720.0;
  static const _phaseFade = Duration(milliseconds: 360);
  static const _artPadding = EdgeInsets.symmetric(horizontal: 6, vertical: 12);
  static const _minimumPanel = 56.0;
  static const _titleGap = 16.0;

  /// Space to reserve for the modal at the current text size, before the viewport cap.
  static double heightFor(BuildContext context) => height + (_largeTextHeight - height) * (_textScale(context) - 1);

  static double _textScale(BuildContext context) => (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(1.0, 2.0);

  _ConnectionStage get _stage {
    if (verified) return _ConnectionStage.verified;
    if (onRetryNfc != null) return _ConnectionStage.nfcRetry;
    return switch (event?.phase) {
      YubikeyPhase.reading => _ConnectionStage.nfc,
      YubikeyPhase.touchRequired => _ConnectionStage.usb,
      YubikeyPhase.connected => switch (event?.transport) {
        YubikeyTransport.nfc => _ConnectionStage.nfc,
        YubikeyTransport.usb => _ConnectionStage.usb,
        null when nfc && !usb => _ConnectionStage.nfc,
        null when usb && !nfc => _ConnectionStage.usb,
        null => _ConnectionStage.waiting,
      },
      _ => _ConnectionStage.waiting,
    };
  }

  @override
  Widget build(BuildContext context) {
    final animate = !yubikeyReduceMotion(context) && TickerMode.of(context);
    final duration = animate ? _phaseFade : Duration.zero;
    if (verified && !animate && onVerifiedShown != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => onVerifiedShown!());
    }
    final compact = MediaQuery.sizeOf(context).width <= 320 && _textScale(context) >= 2;
    final horizontal = compact ? 16.0 : 24.0;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 16),
        child: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, viewport) => _content(context, viewport, duration, compact: compact),
              ),
            ),
            const SizedBox(height: 8),
            CoconutUnderlinedButton(
              text: t.cancel,
              wrapLabel: true,
              onTap: onCancel,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
            ),
          ],
        ),
      ),
    );
  }

  Widget _content(BuildContext context, BoxConstraints viewport, Duration duration, {required bool compact}) {
    final copy = t.yubikey_lock;
    final colors = context.coconutColors;
    final stage = _stage;
    final isIos = defaultTargetPlatform == TargetPlatform.iOS;
    final showRetry = isIos && usb;
    final title = switch (stage) {
      _ConnectionStage.waiting => copy.connect,
      _ConnectionStage.nfc => copy.nfc_reading,
      _ConnectionStage.usb => event?.phase == YubikeyPhase.touchRequired ? copy.usb_touch : copy.key_checking,
      _ConnectionStage.nfcRetry => copy.ios_usb_use_nfc,
      _ConnectionStage.verified => copy.key_verified,
    };
    final headings = [
      copy.connect,
      if (nfc) copy.nfc_reading,
      if (usb) ...[copy.key_checking, copy.usb_touch],
      copy.key_verified,
    ];
    final width = viewport.maxWidth;
    final titleGap = compact ? 12.0 : _titleGap;
    double lines(String text, TextStyle style, [double? maxWidth]) =>
        measureYubikeyText(context, text, style, maxWidth ?? width).height;

    final bodyTitle = CoconutTypography.body1_16_Bold.setColor(colors.primaryText);
    var titleStyle = CoconutTypography.heading3_21_Bold.setColor(colors.primaryText);
    double titleHeight() => [
      for (final heading in headings) lines(heading, titleStyle),
      if (showRetry) lines(copy.ios_usb_use_nfc, bodyTitle),
    ].reduce(math.max);

    final captionWidth = _choiceWidth(width);
    final smallCaption = CoconutTypography.body3_12_Bold.setColor(colors.primaryText);
    var captionStyle = compact ? smallCaption : CoconutTypography.body2_14_Bold.setColor(colors.primaryText);
    final nfcCaption = isIos ? copy.ios_nfc_guide : copy.nfc_placement;
    String fitCaption(String label) => compact ? _wrapAtSpaces(context, label, smallCaption, captionWidth) : label;
    final captions = (nfc: fitCaption(nfcCaption), usb: fitCaption(copy.usb_c_guide));
    double footerHeight() {
      final captionsHeight = math.max(
        nfc ? lines(captions.nfc, captionStyle, captionWidth) : 0.0,
        usb ? lines(captions.usb, captionStyle, captionWidth) : 0.0,
      );
      final helpHeight = nfcDisabled ? 12 + lines(copy.nfc_enable_guide, CoconutTypography.body2_14) : 0.0;
      final retryHeight =
          showRetry ? 16 + _retryPadding.vertical + 2 + lines(copy.retry, CoconutTypography.body2_14_Bold) : 0.0;
      return math.max(12 + captionsHeight + helpHeight, retryHeight);
    }

    double remaining() => viewport.maxHeight - titleHeight() - titleGap - footerHeight();
    if (remaining() < _minimumPanel) titleStyle = bodyTitle;
    if (remaining() < _minimumPanel) captionStyle = smallCaption;
    final idealPanelHeight = 210.0 - 58.0 * (_textScale(context) - 1);
    final panelHeight = remaining().floorToDouble().clamp(_minimumPanel, idealPanelHeight);

    return SingleChildScrollView(
      primary: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: titleHeight(),
            child: YubikeyFadeSwap(
              duration: duration,
              child: Semantics(
                key: ValueKey(title),
                liveRegion: true,
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  style: stage == _ConnectionStage.nfcRetry ? bodyTitle : titleStyle,
                ),
              ),
            ),
          ),
          SizedBox(height: titleGap),
          _panel(context, width, panelHeight, duration, isIos: isIos),
          SizedBox(
            height: footerHeight(),
            child: Align(
              alignment: Alignment.topCenter,
              child: YubikeyFadeSwap(
                duration: duration,
                child: switch (stage) {
                  _ConnectionStage.waiting => Padding(
                    key: const ValueKey(_ConnectionStage.waiting),
                    padding: const EdgeInsets.only(top: 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Semantics(
                          container: nfc && usb,
                          excludeSemantics: nfc && usb,
                          label: nfc && usb ? '$nfcCaption ${copy.connection_or} ${copy.usb_c_guide}' : null,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (nfc)
                                Expanded(child: Text(captions.nfc, textAlign: TextAlign.center, style: captionStyle)),
                              if (nfc && usb) const SizedBox(width: Sizes.size16),
                              if (usb)
                                Expanded(child: Text(captions.usb, textAlign: TextAlign.center, style: captionStyle)),
                            ],
                          ),
                        ),
                        if (nfcDisabled)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              copy.nfc_enable_guide,
                              textAlign: TextAlign.center,
                              style: CoconutTypography.body2_14.setColor(colors.secondaryText),
                            ),
                          ),
                      ],
                    ),
                  ),
                  _ConnectionStage.nfcRetry => Padding(
                    key: const ValueKey(_ConnectionStage.nfcRetry),
                    padding: const EdgeInsets.only(top: 16),
                    child: CoconutButton(
                      isExpand: true,
                      padding: _retryPadding,
                      text: copy.retry,
                      textStyle: CoconutTypography.body2_14_Bold,
                      backgroundColor: colors.buttonPrimaryBackground,
                      foregroundColor: colors.buttonPrimaryForeground,
                      pressedBackgroundColor: colors.buttonPrimaryPressOverlay,
                      onPressed: onRetryNfc!,
                    ),
                  ),
                  _ => const SizedBox.shrink(),
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  static const _retryPadding = EdgeInsets.symmetric(horizontal: 16, vertical: 15);

  double _choiceWidth(double width) => nfc && usb ? (width - Sizes.size16) / 2 : width;

  Widget _panel(BuildContext context, double width, double height, Duration duration, {required bool isIos}) {
    final colors = context.coconutColors;
    final stage = _stage;
    final waiting = stage == _ConnectionStage.waiting;
    final both = nfc && usb;
    final replacingArt = verified || stage == _ConnectionStage.nfcRetry;
    Widget drawing({required bool isNfc, required bool visible}) {
      final edge = isNfc ? Alignment.centerLeft : Alignment.centerRight;
      final fade = switch ((replacingArt, visible)) {
        (true, true) => const Interval(.5, 1, curve: Curves.easeOutCubic),
        (true, false) => const Interval(0, .5, curve: Curves.easeInCubic),
        _ => Curves.easeOutCubic,
      };
      return AnimatedAlign(
        alignment: both && (waiting || !visible && !verified) ? edge : Alignment.center,
        duration: duration,
        curve: Curves.easeOutCubic,
        child: SizedBox(
          width: _choiceWidth(width),
          height: height,
          child: Padding(
            padding: _artPadding,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: visible ? 1 : 0),
              duration: duration,
              curve: fade,
              builder:
                  (_, opacity, child) =>
                      opacity == 0 ? const SizedBox.shrink() : YubikeyOpacity(opacity: opacity, child: child!),
              child: Center(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: !isNfc && event?.phase == YubikeyPhase.touchRequired ? 1 : 0),
                  duration: duration,
                  curve: const Interval(.5, 1, curve: Curves.easeOutCubic),
                  builder:
                      (_, highlight, _) => YubikeyConnectionIllustration(
                        nfcNearTop: isIos,
                        contactHighlight: highlight,
                        frame: () => (nfc: isNfc, approach: 1.0),
                      ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: height,
      child: DecoratedBox(
        decoration: BoxDecoration(color: colors.surfaceMuted, borderRadius: BorderRadius.circular(20)),
        child: Stack(
          fit: StackFit.expand,
          children: [
            drawing(
              isNfc: true,
              visible: waiting ? nfc : stage == _ConnectionStage.nfc || stage == _ConnectionStage.nfcRetry,
            ),
            drawing(isNfc: false, visible: waiting ? usb : stage == _ConnectionStage.usb),
            if (both)
              TweenAnimationBuilder<double>(
                tween: Tween(end: waiting ? 1 : 0),
                duration: duration,
                curve: Curves.easeOutCubic,
                builder:
                    (_, opacity, child) =>
                        opacity == 0 ? const SizedBox.shrink() : YubikeyOpacity(opacity: opacity, child: child!),
                child: Center(
                  child: VerticalDivider(
                    width: Sizes.size16,
                    indent: math.min(Sizes.size24, height / 4),
                    endIndent: math.min(Sizes.size24, height / 4),
                    color: colors.dividerStrong,
                  ),
                ),
              ),
            if (verified)
              Center(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: duration,
                  curve: const Interval(.5, 1, curve: Curves.easeOutCubic),
                  onEnd: duration == Duration.zero ? null : onVerifiedShown,
                  builder: (_, opacity, child) => YubikeyOpacity(opacity: opacity, child: child!),
                  child: ExcludeSemantics(
                    child: SvgPicture.asset(
                      CommonFormIconPath.circleCheck,
                      key: const ValueKey('yubikey-connection-verified'),
                      width: 72,
                      height: 72,
                      colorFilter: ColorFilter.mode(colors.success, BlendMode.srcIn),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static String _wrapAtSpaces(BuildContext context, String label, TextStyle style, double width) {
    final words = label.split(' ');
    final lines = <String>[];
    var line = words.first;
    for (final word in words.skip(1)) {
      final candidate = '$line $word';
      if (measureYubikeyText(context, candidate, style, double.infinity).width <= width) {
        line = candidate;
      } else {
        lines.add(line);
        line = word;
      }
    }
    return [...lines, line].join('\n');
  }
}
