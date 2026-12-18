import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_move_parts.dart';
import 'package:coconut_wallet/widgets/features/home/widgets/home_widget_parts.dart' show measureHomeText;
import 'package:flutter/material.dart';

/// 아크 지갑 홈의 안내 카드 하나. 제목, 설명, 동작 버튼
class ArkNudgeCard extends StatelessWidget {
  const ArkNudgeCard({
    super.key,
    required this.title,
    this.line,
    required this.buttonText,
    required this.onPressed,
    this.isActive = true,
  });

  final String title;
  final String? line;
  final String buttonText;
  final VoidCallback onPressed;

  /// 누른 일이 끝나기 전에는 다시 누를 수 없게
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final titleText = arkWrapWords(title);
    final bodyText = line == null ? null : arkWrapWords(line!);
    final titleStyle = CoconutTypography.body1_16_Bold.setColor(colors.primaryText);
    final bodyStyle = CoconutTypography.body3_12.setColor(colors.secondaryText);
    final copy = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(titleText, style: titleStyle),
        if (bodyText != null) ...[CoconutLayout.spacing_100h, Text(bodyText, style: bodyStyle)],
      ],
    );
    const buttonPadding = EdgeInsets.symmetric(horizontal: 16);
    final button = CoconutButton(
      text: buttonText,
      height: 36,
      textStyle: CoconutTypography.body2_14_Bold,
      padding: buttonPadding,
      onPressed: onPressed,
      isActive: isActive,
      backgroundColor: colors.primaryText,
      foregroundColor: colors.background,
    );
    return DecoratedBox(
      decoration: BoxDecoration(color: colors.homeSurface, borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final buttonWidth =
                measureHomeText(context, buttonText, CoconutTypography.body2_14_Bold) +
                buttonPadding.horizontal +
                2 * button.borderWidth;
            final textWidth = constraints.maxWidth - buttonWidth - CoconutLayout.spacing_300w.width!;
            bool exceedsLines(String text, TextStyle style, int lines) {
              final effectiveStyle = DefaultTextStyle.of(context).style.merge(style);
              final painter = TextPainter(
                text: TextSpan(
                  text: text,
                  style:
                      MediaQuery.boldTextOf(context)
                          ? effectiveStyle.copyWith(fontWeight: FontWeight.bold)
                          : effectiveStyle,
                ),
                textScaler: MediaQuery.textScalerOf(context),
                textDirection: Directionality.of(context),
                locale: Localizations.maybeLocaleOf(context),
                maxLines: lines,
              )..layout(maxWidth: textWidth);
              final exceeds = painter.didExceedMaxLines;
              painter.dispose();
              return exceeds;
            }

            if (textWidth <= 0 ||
                exceedsLines(titleText, titleStyle, 2) ||
                (bodyText != null && exceedsLines(bodyText, bodyStyle, 3))) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  copy,
                  CoconutLayout.spacing_300h,
                  Align(alignment: AlignmentDirectional.centerEnd, child: SizedBox(width: buttonWidth, child: button)),
                ],
              );
            }
            return Row(children: [Expanded(child: copy), CoconutLayout.spacing_300w, button]);
          },
        ),
      ),
    );
  }
}

/// 새로 만든 아크 지갑의 백업 안내. 백업을 마칠 때까지 보임
class ArkBackupNudge extends StatelessWidget {
  const ArkBackupNudge({super.key, required this.onBackup});

  final VoidCallback onBackup;

  @override
  Widget build(BuildContext context) => ArkNudgeCard(
    title: t.ark_wallet.backup_title,
    line: t.ark_wallet.backup_line,
    buttonText: t.ark_wallet.backup_button,
    onPressed: onBackup,
  );
}
