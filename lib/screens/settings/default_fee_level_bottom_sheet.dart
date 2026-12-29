import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/widgets/common/bottom_sheet/selection_bottom_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';

class DefaultFeeLevelBottomSheet extends StatelessWidget {
  const DefaultFeeLevelBottomSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final selectedLevel = context.select((PreferenceProvider provider) => provider.defaultFeeLevel);
    return SelectionBottomSheet<TransactionFeeLevel>(
      fitContent: true,
      title: t.settings_screen.default_fee_priority,
      selectedValue: selectedLevel,
      items: [
        for (final level in TransactionFeeLevel.values.reversed)
          SelectionItem(
            // 세 아이콘을 같은 높이로 그린다. 가로가 조금 넓은 자동차는 칸 가운데로 넘치게 두어 제목 위치를 맞춘다.
            leading: SizedBox.square(
              dimension: 22,
              child: OverflowBox(
                maxWidth: double.infinity,
                child: SvgPicture.asset(
                  level.iconPath,
                  height: 22,
                  colorFilter: ColorFilter.mode(context.coconutColors.primaryText, BlendMode.srcIn),
                ),
              ),
            ),
            title: level.text,
            subtitle: level.expectedTime,
            value: level,
            onTap: () async {
              try {
                await context.read<PreferenceProvider>().setDefaultFeeLevel(level);
              } catch (_) {
                if (context.mounted) {
                  CoconutToast.showToast(
                    context: context,
                    text: t.errors.storage_write_error,
                    level: CoconutToastLevel.error,
                  );
                }
              }
            },
          ),
      ],
    );
  }
}
