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

/// 첫 채우기를 마친 뒤, 갱신된 VTXO를 받으러 앱을 열어야 할 때 알려도 될지 물음
Future<void> showArkOpenReminderSheet(BuildContext context) => CommonBottomSheets.showBottomSheet<void>(
  context: context,
  title: t.ark_wallet.open_reminder_title,
  screenName: AnalyticsScreenNames.ccosArkWalletOpenReminder,
  showDragHandle: true,
  adjustForKeyboardInset: false,
  child: const _ArkOpenReminderContent(),
);

class _ArkOpenReminderContent extends StatelessWidget {
  const _ArkOpenReminderContent();

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final wallet = context.read<ArkWalletProvider>();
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
            TextUtils.preventLineBreakInsideWords(t.ark_wallet.open_reminder_line),
            style: CoconutTypography.body2_14.setColor(colors.primaryText),
          ),
          CoconutLayout.spacing_800h,
          Center(
            child: CoconutUnderlinedButton(
              key: const Key('ark-open-reminder-later'),
              text: t.ark_wallet.open_reminder_later,
              onTap: navigator.pop,
            ),
          ),
          CoconutLayout.spacing_400h,
          InlineActionButton(
            key: const Key('ark-open-reminder-continue'),
            text: t.ark_wallet.exit_reminder_continue,
            onPressed: () async {
              await wallet.askOpenReminder();
              navigator.pop();
            },
            backgroundColor: colors.primaryText,
            textColor: colors.background,
          ),
        ],
      ),
    );
  }
}
