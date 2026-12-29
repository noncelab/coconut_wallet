import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutUnderlinedButton;
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// 서버 없이 출금을 시작하기 전 알림이 왜 필요한지 알리고 시스템 권한 창으로 넘김.
/// 출금을 이어서 시작하면 true. 알림을 거절해도 출금은 막지 않음
Future<bool> showArkExitReminderSheet(BuildContext context) async =>
    await CommonBottomSheets.showBottomSheet<bool>(
      context: context,
      title:
          context.read<ArkWalletProvider>().remindersBlocked
              ? t.ark_wallet.exit_reminder_blocked_title
              : t.ark_wallet.exit_reminder_title,
      screenName: AnalyticsScreenNames.ccosArkWalletExitReminders,
      showDragHandle: true,
      adjustForKeyboardInset: false,
      child: const _ArkExitReminderContent(),
    ) ??
    false;

class _ArkExitReminderContent extends StatelessWidget {
  const _ArkExitReminderContent();

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final wallet = context.read<ArkWalletProvider>();
    final blocked = wallet.remindersBlocked;
    final navigator = Navigator.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        CoconutLayout.defaultPadding,
        0,
        CoconutLayout.defaultPadding,
        FixedBottomButton.fixedBottomButtonDefaultBottomPadding + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            TextUtils.preventLineBreakInsideWords(
              blocked ? t.ark_wallet.exit_reminder_blocked : t.ark_wallet.exit_reminder_line,
            ),
            style: CoconutTypography.body2_14.setColor(colors.primaryText),
          ),
          CoconutLayout.spacing_800h,
          if (blocked) ...[
            Center(
              child: CoconutUnderlinedButton(
                key: const Key('ark-exit-reminder-skip'),
                text: t.ark_wallet.exit_reminder_skip,
                onTap: () => navigator.pop(true),
              ),
            ),
            CoconutLayout.spacing_400h,
          ],
          InlineActionButton(
            key: const Key('ark-exit-reminder-confirm'),
            text: blocked ? t.ark_wallet.exit_reminder_settings : t.ark_wallet.exit_reminder_continue,
            onPressed: () async {
              await wallet.allowReminders();
              navigator.pop(!blocked);
            },
            backgroundColor: colors.primaryText,
            textColor: colors.background,
          ),
        ],
      ),
    );
  }
}
