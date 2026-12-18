import 'package:coconut_design_system/coconut_design_system.dart' show CoconutChip, CoconutToast;
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/model/home/home_widget_data.dart';
import 'package:coconut_wallet/providers/wallet_appearance_provider.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/wallet_widget_views.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:flutter/material.dart';

/// 지갑 선택 칩 묶음. 눌러서 합산에서 잠시 빼거나 다시 넣는다(지갑별 잔액·목표 수량 화면 공용).
/// 칩 색은 지갑별 잔액 도넛과 같은 지갑 색이다.
class WalletSelectChips extends StatelessWidget {
  /// 칩으로 보일 지갑들(순서 그대로).
  final List<HomeBalanceShare> shares;

  /// 지금 뺀 지갑 id
  final Set<int> excluded;

  /// 마지막 지갑이라 선택을 해제할 수 없으면 false.
  final bool Function(int walletId) onToggle;

  /// 묶음 키
  final Key wrapKey;

  /// 칩 키 앞부분. 칩 키는 `<chipKeyPrefix><walletId>`다.
  final String chipKeyPrefix;

  const WalletSelectChips({
    super.key,
    required this.shares,
    required this.excluded,
    required this.onToggle,
    required this.wrapKey,
    required this.chipKeyPrefix,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final appearances = context.watchWalletAppearance();
    return Wrap(
      key: wrapKey,
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final share in shares)
          Builder(
            builder: (context) {
              final active = !excluded.contains(share.walletId);
              final walletColor = BalanceByWalletView.colorOf(context, share, appearances: appearances);
              return CoconutChip(
                key: ValueKey('$chipKeyPrefix${share.walletId}'),
                color: colors.homeSurface,
                borderColor: active ? walletColor : colors.border,
                labelColor: active ? colors.primaryText : colors.tertiaryText,
                label: share.name,
                labelSize: 13,
                isSelected: active,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                onTap: () {
                  if (onToggle(share.walletId!)) return;
                  vibrateExtraLight();
                  CoconutToast.showToast(
                    context: context,
                    text: t.hodl_insights.select_at_least_one_wallet,
                    seconds: 2,
                  );
                },
              );
            },
          ),
      ],
    );
  }
}
