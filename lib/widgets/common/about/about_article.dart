import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/design_system/tokens/coconut_colors.dart' as tokens;
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:flutter/material.dart';

/// 개념 설명 화면의 한 단락 묶음
class AboutSection extends StatelessWidget {
  const AboutSection({
    super.key,
    required this.title,
    required this.paragraphs,
    this.diagramsAfter = const {},
    this.last = false,
  });

  final String title;
  final List<String> paragraphs;

  /// 문단 번호 뒤에 넣는 그림
  final Map<int, Widget> diagramsAfter;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: CoconutTypography.body1_16_Bold.setColor(colors.primaryText)),
          CoconutLayout.spacing_300h,
          for (final (index, paragraph) in paragraphs.indexed) ...[
            if (index > 0) CoconutLayout.spacing_300h,
            aboutRichText(paragraph, colors),
            if (diagramsAfter[index] case final diagram?) ...[CoconutLayout.spacing_600h, diagram],
          ],
        ],
      ),
    );
  }
}

/// `**`로 감싼 부분은 굵게
Widget aboutRichText(String text, tokens.CoconutColors colors) => Text.rich(
  TextSpan(
    children: [
      for (final (index, part) in text.split('**').indexed)
        TextSpan(
          text: TextUtils.preventLineBreakInsideWords(part),
          style: index.isOdd ? CoconutTypography.body2_14_Bold.setColor(colors.primaryText) : null,
        ),
    ],
  ),
  style: CoconutTypography.body2_14.setColor(colors.secondaryTextStrong),
);

/// 그림을 담는 칸
class AboutDiagramCard extends StatelessWidget {
  const AboutDiagramCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: context.coconutColors.surface, borderRadius: BorderRadius.circular(16)),
      child: child,
    );
  }
}

/// 읽은 만큼 차는 막대와 스크롤 본문
class AboutArticleBody extends StatefulWidget {
  const AboutArticleBody({super.key, required this.children, this.progressKey});

  final List<Widget> children;
  final Key? progressKey;

  @override
  State<AboutArticleBody> createState() => _AboutArticleBodyState();
}

class _AboutArticleBodyState extends State<AboutArticleBody> {
  final _readProgress = ValueNotifier<double>(0);

  void _updateProgress(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return;
    _readProgress.value = metrics.maxScrollExtent <= 0 ? 1 : (metrics.pixels / metrics.maxScrollExtent).clamp(0.0, 1.0);
  }

  @override
  void dispose() {
    _readProgress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Column(
      children: [
        ValueListenableBuilder<double>(
          valueListenable: _readProgress,
          builder:
              (context, progress, _) => LinearProgressIndicator(
                key: widget.progressKey,
                value: progress,
                minHeight: 2,
                backgroundColor: colors.divider,
                color: colors.primaryText,
              ),
        ),
        Expanded(
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (notification) {
              _updateProgress(notification.metrics);
              return false;
            },
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                _updateProgress(notification.metrics);
                return false;
              },
              child: ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 100), children: widget.children),
            ),
          ),
        ),
      ],
    );
  }
}
