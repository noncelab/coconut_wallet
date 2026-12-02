import 'dart:async';

import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_send_attempt.dart';
import 'package:coconut_wallet/widgets/features/payjoin/payjoin_receive_status.dart' show formatPayjoinWait;
import 'package:coconut_wallet/widgets/features/payjoin/payjoin_status_mark.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

/// 보내기 화면 안에서 받는 사람과 거래를 만드는 동안 보이는 단계와 남은 시간
class PayjoinSendProgressView extends StatefulWidget {
  const PayjoinSendProgressView({
    super.key,
    required this.stage,
    required this.deadline,
    required this.signsAgain,
    required this.onSendWithoutPayjoin,
  });

  final ValueListenable<PayjoinSendStage> stage;
  final ValueListenable<DateTime?> deadline;

  /// 서명 기기로 한 번 더 서명하는 지갑
  final bool signsAgain;
  final VoidCallback onSendWithoutPayjoin;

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
      child: Container(
        key: const ValueKey('payjoin-send-progress'),
        color: colors.background,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 40, 20, 16),
            child: ValueListenableBuilder<PayjoinSendStage>(
              valueListenable: widget.stage,
              builder: (context, stage, _) {
                final added = stage == PayjoinSendStage.receiverAddedInput;
                final current = switch (stage) {
                  PayjoinSendStage.contactingReceiver => 0,
                  PayjoinSendStage.waitingForReceiver => 1,
                  PayjoinSendStage.receiverAddedInput => 2,
                };
                final steps = [s.step_contacting, s.step_waiting, if (widget.signsAgain) s.step_sign, s.step_broadcast];
                final deadline = widget.deadline.value;
                final left = deadline?.difference(DateTime.now());
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(s.progress_title, style: CoconutTypography.heading4_18_Bold.setColor(colors.primaryText)),
                    CoconutLayout.spacing_200h,
                    Text(
                      t.payjoin.send.row_description,
                      style: CoconutTypography.body2_14.setColor(colors.secondaryTextStrong),
                    ),
                    CoconutLayout.spacing_600h,
                    for (final (index, label) in steps.indexed) _step(context, label, index, current),
                    const Spacer(),
                    if (!added && left != null && !left.isNegative)
                      Text(
                        s.fallback_in(time: formatPayjoinWait(left)),
                        key: const ValueKey('payjoin-send-countdown'),
                        textAlign: TextAlign.center,
                        style: CoconutTypography.body2_14
                            .setColor(colors.secondaryText)
                            .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                      ),
                    CoconutLayout.spacing_300h,
                    CoconutButton(
                      key: const ValueKey('payjoin-send-without'),
                      text: t.payjoin.send_without_payjoin,
                      height: 52,
                      onPressed: added ? () {} : widget.onSendWithoutPayjoin,
                      backgroundColor: colors.surface,
                      foregroundColor: added ? colors.secondaryText : colors.primaryText,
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

  Widget _step(BuildContext context, String label, int index, int current) {
    final colors = context.coconutColors;
    final done = index < current;
    final active = index == current;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 24),
        child: Row(
          children: [
            done
                ? const PayjoinStatusMark.done(diameter: 16)
                : active
                ? const PayjoinStatusMark.loading(diameter: 16)
                : const PayjoinStatusMark.pending(diameter: 16),
            CoconutLayout.spacing_200w,
            Flexible(
              child: Text(
                label,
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
