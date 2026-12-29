import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/payjoin_receive_view_model.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/features/payjoin/payjoin_status_mark.dart';
import 'package:flutter/material.dart';

String formatPayjoinWait(Duration d) {
  final minutes = d.inMinutes;
  final seconds = d.inSeconds % 60;
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

const payjoinTimeSlot = '\u0000';
const _titleLineHeight = 14 * 1.4;

/// 받기 화면 페이조인 탭의 상태 줄
class PayjoinReceiveStatusPanel extends StatelessWidget {
  const PayjoinReceiveStatusPanel({
    super.key,
    required this.phase,
    required this.signRemaining,
    this.signing = false,
    required this.onSign,
    required this.onRetry,
    required this.onStop,
    this.framed = true,
    this.leadingWidth = PayjoinStatusMark.box,
  });

  final PayjoinReceivePhase phase;
  final Duration signRemaining;

  /// 서명을 넘기는 중
  final bool signing;
  final VoidCallback onSign;
  final VoidCallback onRetry;
  final VoidCallback onStop;
  final bool framed;
  final double leadingWidth;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final r = t.payjoin.receive;
    final (String title, String? hint, Widget leading) = switch (phase) {
      PayjoinReceivePhase.opening => (r.opening, null, PayjoinStatusMark.loading(color: colors.secondaryText)),
      PayjoinReceivePhase.waiting => (r.waiting, r.waiting_hint, PayjoinStatusMark.live(color: colors.receivingColor)),
      PayjoinReceivePhase.needsSignature => (
        r.needs_sign,
        signing ? r.signing_hint : r.needs_sign_hint(time: payjoinTimeSlot),
        signing ? PayjoinStatusMark.loading(color: colors.warning) : PayjoinStatusMark.live(color: colors.warning),
      ),
      PayjoinReceivePhase.processing => (r.processing, null, PayjoinStatusMark.loading(color: colors.iconPrimary)),
      PayjoinReceivePhase.done => (r.done, null, const PayjoinStatusMark.done()),
      PayjoinReceivePhase.fallback => (
        r.fallback,
        null,
        PayjoinStatusMark.icon(Icons.info_outline_rounded, color: colors.secondaryText),
      ),
      PayjoinReceivePhase.closed => (
        r.closed,
        null,
        PayjoinStatusMark.icon(Icons.info_outline_rounded, color: colors.secondaryText),
      ),
      PayjoinReceivePhase.failed => (
        r.failed,
        null,
        PayjoinStatusMark.icon(Icons.error_outline_rounded, color: colors.warning),
      ),
      PayjoinReceivePhase.offline => (
        r.offline,
        null,
        PayjoinStatusMark.icon(Icons.wifi_off_rounded, color: colors.secondaryText),
      ),
      PayjoinReceivePhase.noCoin => (
        r.no_coin,
        null,
        PayjoinStatusMark.icon(Icons.info_outline_rounded, color: colors.secondaryText),
      ),
    };
    final action = switch (phase) {
      PayjoinReceivePhase.failed => PayjoinStatusPanelAction(
        key: const ValueKey('payjoin-receive-retry'),
        text: r.retry,
        onPressed: onRetry,
      ),
      PayjoinReceivePhase.processing => PayjoinStatusPanelAction(
        key: const ValueKey('payjoin-receive-stop'),
        text: r.stop,
        onPressed: onStop,
      ),
      PayjoinReceivePhase.needsSignature when !signing => PayjoinStatusPanelAction(
        key: const ValueKey('payjoin-receive-sign'),
        text: r.sign,
        onPressed: onSign,
        primary: true,
      ),
      _ => null,
    };
    return PayjoinStatusPanel(
      key: const ValueKey('payjoin-receive-status'),
      leading: leading,
      title: title,
      hint: hint,
      hintTime: phase == PayjoinReceivePhase.needsSignature ? formatPayjoinWait(signRemaining) : null,
      action: action,
      framed: framed,
      leadingWidth: leadingWidth,
    );
  }
}

class PayjoinStatusPanelAction {
  const PayjoinStatusPanelAction({
    required this.key,
    required this.text,
    required this.onPressed,
    this.primary = false,
  });

  final Key key;
  final String text;
  final VoidCallback onPressed;
  final bool primary;
}

/// 페이조인 진행 상태 한 줄, 받기 화면과 지갑 상세에서 같이 쓴다
class PayjoinStatusPanel extends StatelessWidget {
  const PayjoinStatusPanel({
    super.key,
    required this.leading,
    required this.title,
    this.hint,
    this.hintTime,
    this.action,
    this.framed = true,
    this.leadingWidth = PayjoinStatusMark.box,
  });

  final Widget leading;
  final String title;

  /// [hintTime]이 들어갈 자리는 [payjoinTimeSlot]으로 표시한다
  final String? hint;
  final String? hintTime;
  final PayjoinStatusPanelAction? action;

  /// false면 바탕 없이 줄만 그린다, 목록 카드 안에 넣을 때
  final bool framed;

  /// 상태 표시 자리 폭, 목록 카드에서는 거래 아이콘 폭에 맞춘다
  final double leadingWidth;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final hint = this.hint;
    final action = this.action;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: framed ? BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(12)) : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: leadingWidth,
                        height: MediaQuery.textScalerOf(context).scale(_titleLineHeight),
                        child: OverflowBox(
                          minHeight: PayjoinStatusMark.box,
                          maxHeight: PayjoinStatusMark.box,
                          child: leading,
                        ),
                      ),
                      CoconutLayout.spacing_200w,
                      Expanded(child: Text(title, style: CoconutTypography.body2_14_Bold.setColor(colors.primaryText))),
                    ],
                  ),
                  if (hint != null)
                    Padding(
                      padding: EdgeInsets.only(left: leadingWidth + 8),
                      child: _HintText(
                        hint,
                        time: hintTime,
                        style: CoconutTypography.body3_12
                            .setColor(colors.secondaryTextStrong)
                            .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                      ),
                    ),
                ],
              ),
            ),
            if (action != null) ...[
              CoconutLayout.spacing_200w,
              _smallButton(
                key: action.key,
                text: action.text,
                onPressed: action.onPressed,
                // 바탕 없이 홈 카드 위에 놓이면 카드와 같은 색이 되지 않도록 홈 카드용 버튼색을 쓴다
                background:
                    action.primary
                        ? colors.primaryText
                        : framed
                        ? colors.surfaceInset
                        : colors.homeSurfaceButton,
                foreground: action.primary ? colors.background : colors.primaryText,
                pressedOverlay: framed ? colors.surfacePressOverlay : colors.homeSurfacePressOverlay,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Widget _smallButton({
  required Key key,
  required String text,
  required VoidCallback onPressed,
  required Color background,
  required Color foreground,
  required Color pressedOverlay,
}) {
  return ShrinkAnimationButton(
    key: key,
    onPressed: onPressed,
    defaultColor: background,
    pressedOverlayColor: pressedOverlay,
    borderRadius: 8,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Text(text, style: CoconutTypography.body3_12_Bold.setColor(foreground)),
    ),
  );
}

/// 경과 시간 자리를 고정 폭으로 두어 뒤 글자가 흔들리지 않게
class _HintText extends StatelessWidget {
  const _HintText(this.text, {required this.time, required this.style});

  final String text;
  final String? time;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final time = this.time;
    final slot = text.indexOf(payjoinTimeSlot);
    if (time == null || slot < 0) return Text(text, style: style);
    final painter = TextPainter(
      text: TextSpan(text: time.replaceAll(RegExp(r'[0-9]'), '0'), style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width.ceilToDouble() + 1;
    painter.dispose();
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          TextSpan(text: text.substring(0, slot)),
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: SizedBox(
              width: width,
              child: Text.rich(
                TextSpan(text: time, style: style),
                textScaler: TextScaler.noScaling,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
              ),
            ),
          ),
          TextSpan(text: text.substring(slot + 1)),
        ],
      ),
    );
  }
}
