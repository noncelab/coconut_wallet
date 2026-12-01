import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:flutter/material.dart';

/// 보내기 직전 확인 화면의 페이조인 체크, 해제하면 이번 송금만 일반 송금
class PayjoinSendRow extends StatelessWidget {
  const PayjoinSendRow({super.key, required this.isOn, required this.signsTwice, required this.onChanged});

  final bool isOn;
  final bool signsTwice;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return GestureDetector(
      key: const ValueKey('send-payjoin-row'),
      behavior: HitTestBehavior.opaque,
      onTap: () => onChanged(!isOn),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(CoconutStyles.radius_400)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CoconutCheckbox(
              key: const ValueKey('send-payjoin-check'),
              isSelected: isOn,
              onChanged: onChanged,
              color: colors.iconPrimary,
              unSelectedColor: colors.iconPrimary,
              inactiveColor: colors.iconDisabled,
            ),
            CoconutLayout.spacing_300w,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.payjoin.label, style: CoconutTypography.body2_14_Bold.setColor(colors.primaryText)),
                  CoconutLayout.spacing_100h,
                  Text(
                    signsTwice ? t.payjoin.send.row_description_sign : t.payjoin.send.row_description,
                    style: CoconutTypography.body3_12.setColor(colors.secondaryTextStrong),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
