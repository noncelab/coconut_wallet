import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:flutter/material.dart';

/// 거래 상세 금액 아래 안내 카드
class TransactionNoteCard extends StatelessWidget {
  const TransactionNoteCard({super.key, required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: CoconutTypography.body2_14_Bold.setColor(colors.primaryText)),
          CoconutLayout.spacing_100h,
          Text(text, style: CoconutTypography.body3_12.setColor(colors.secondaryTextStrong)),
        ],
      ),
    );
  }
}
