import 'dart:async';

import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_send_attempt.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/features/payjoin/payjoin_receive_status.dart' show formatPayjoinWait;
import 'package:coconut_wallet/widgets/features/payjoin/payjoin_status_mark.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// 보내기 화면 안에서 받는 사람과 거래를 만드는 동안 보이는 단계와 남은 시간
class PayjoinSendProgressView extends StatefulWidget {
  const PayjoinSendProgressView({
    super.key,
    required this.stage,
    required this.deadline,
    required this.signsAgain,
    required this.onSendWithoutPayjoin,
    required this.onRetry,
    required this.onClose,
  });

  final ValueListenable<PayjoinSendStage> stage;
  final ValueListenable<DateTime?> deadline;

  /// 서명 기기로 한 번 더 서명하는 지갑
  final bool signsAgain;
  final VoidCallback onSendWithoutPayjoin;

  /// 서버에 닿지 못해 멈춘 뒤 다시 연결한다
  final VoidCallback onRetry;

  /// 멈춘 단계에서 보내지 않고 닫는다
  final VoidCallback onClose;

  @override
  State<PayjoinSendProgressView> createState() => _PayjoinSendProgressViewState();
}

class _PayjoinSendProgressViewState extends State<PayjoinSendProgressView> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final s = t.payjoin.send;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _closable(widget.stage.value)) widget.onClose();
      },
      child: Container(
        key: const ValueKey('payjoin-send-progress'),
        color: colors.background,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              MediaQuery.paddingOf(context).bottom + FixedBottomButton.fixedBottomButtonDefaultBottomPadding,
            ),
            child: ValueListenableBuilder<PayjoinSendStage>(
              valueListenable: widget.stage,
              builder: (context, stage, _) {
                final added = stage == PayjoinSendStage.receiverAddedInput;
                final current = switch (stage) {
                  PayjoinSendStage.contactingReceiver || PayjoinSendStage.serverUnreachable => 0,
                  PayjoinSendStage.waitingForReceiver ||
                  PayjoinSendStage.receiverSilent ||
                  PayjoinSendStage.cannotJoin => 1,
                  PayjoinSendStage.receiverAddedInput => 2,
                };
                final notice = switch (stage) {
                  PayjoinSendStage.receiverSilent => s.no_answer,
                  PayjoinSendStage.serverUnreachable => t.payjoin.receive.failed,
                  PayjoinSendStage.cannotJoin => s.cannot_join,
                  _ => null,
                };
                final paused = stage == PayjoinSendStage.serverUnreachable || stage == PayjoinSendStage.cannotJoin;
                final steps = [s.step_contacting, s.step_waiting, if (widget.signsAgain) s.step_sign, s.step_broadcast];
                final deadline = widget.deadline.value;
                final left = deadline?.difference(DateTime.now());
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: 40,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child:
                            _closable(stage)
                                ? Transform.translate(
                                  offset: const Offset(-16, 0),
                                  child: IconButton(
                                    key: const ValueKey('payjoin-send-close'),
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints.tightFor(width: 40, height: 40),
                                    onPressed: widget.onClose,
                                    icon: SvgPicture.asset(
                                      CommonActionIconPath.close,
                                      width: 24,
                                      colorFilter: ColorFilter.mode(colors.primaryText, BlendMode.srcIn),
                                    ),
                                  ),
                                )
                                : null,
                      ),
                    ),
                    CoconutLayout.spacing_400h,
                    Text(s.progress_title, style: CoconutTypography.heading4_18_Bold.setColor(colors.primaryText)),
                    CoconutLayout.spacing_200h,
                    Text(
                      t.payjoin.send.row_description,
                      style: CoconutTypography.body2_14.setColor(colors.secondaryTextStrong),
                    ),
                    CoconutLayout.spacing_600h,
                    for (final (index, label) in steps.indexed)
                      _step(
                        context,
                        label,
                        index,
                        current,
                        paused: paused,
                        failed: stage == PayjoinSendStage.cannotJoin || stage == PayjoinSendStage.receiverSilent,
                      ),
                    const Spacer(),
                    if (notice != null)
                      Text(
                        notice,
                        key: const ValueKey('payjoin-send-notice'),
                        textAlign: TextAlign.center,
                        style: CoconutTypography.body2_14.setColor(colors.secondaryText),
                      )
                    else if (!added && left != null && !left.isNegative)
                      Text(
                        s.fallback_in(time: formatPayjoinWait(left)),
                        key: const ValueKey('payjoin-send-countdown'),
                        textAlign: TextAlign.center,
                        style: CoconutTypography.body2_14
                            .setColor(colors.secondaryText)
                            .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                      ),
                    CoconutLayout.spacing_300h,
                    Row(
                      children: [
                        if (stage == PayjoinSendStage.serverUnreachable) ...[
                          Expanded(
                            flex: 2,
                            child: InlineActionButton(
                              key: const ValueKey('payjoin-send-retry'),
                              text: t.payjoin.receive.retry,
                              onPressed: widget.onRetry,
                              backgroundColor: colors.surface,
                              textColor: colors.primaryText,
                            ),
                          ),
                          CoconutLayout.spacing_200w,
                        ],
                        Expanded(
                          flex: 3,
                          child: InlineActionButton(
                            key: const ValueKey('payjoin-send-without'),
                            text: t.payjoin.send_without_payjoin,
                            onPressed: added ? () {} : widget.onSendWithoutPayjoin,
                            backgroundColor: colors.surface,
                            textColor: added ? colors.secondaryText : colors.primaryText,
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  static bool _closable(PayjoinSendStage stage) => stage != PayjoinSendStage.receiverAddedInput;

  Widget _step(
    BuildContext context,
    String label,
    int index,
    int current, {
    required bool paused,
    required bool failed,
  }) {
    final colors = context.coconutColors;
    final done = index < current;
    final active = index == current;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 24),
        child: Row(
          children: [
            active && failed
                ? const PayjoinStatusMark.failed(diameter: 16)
                : done
                ? const PayjoinStatusMark.done(diameter: 16)
                : active && !paused
                ? const PayjoinStatusMark.loading(diameter: 16)
                : const PayjoinStatusMark.pending(diameter: 16),
            CoconutLayout.spacing_200w,
            Flexible(
              child: Text(
                label,
                textHeightBehavior: const TextHeightBehavior(
                  applyHeightToFirstAscent: false,
                  applyHeightToLastDescent: false,
                ),
                style: (active ? CoconutTypography.body1_16_Bold : CoconutTypography.body1_16).setColor(
                  done || active ? colors.primaryText : colors.tertiaryText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
