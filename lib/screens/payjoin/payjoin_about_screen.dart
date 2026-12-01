import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/widgets/common/about/about_article.dart';
import 'package:flutter/material.dart';

/// 페이조인 알아보기
class PayjoinAboutScreen extends StatelessWidget {
  const PayjoinAboutScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      settings: const RouteSettings(name: AnalyticsScreenNames.payjoinAbout),
      builder: (_) => const PayjoinAboutScreen(),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final s = t.payjoin.about_screen;
    return Scaffold(
      backgroundColor: colors.background,
      appBar: CoconutAppBar.build(context: context, backgroundColor: colors.background, title: t.payjoin.info.about),
      body: AboutArticleBody(
        progressKey: const Key('payjoin-about-progress'),
        children: [
          AboutSection(
            title: s.s1_title,
            paragraphs: [s.s1_1, s.s1_2, s.s1_3],
            diagramsAfter: const {2: _PayjoinCompareDiagram()},
          ),
          AboutSection(title: s.s2_title, paragraphs: [s.s2_1, s.s2_2, s.s2_3]),
          AboutSection(title: s.s3_title, paragraphs: [s.s3_1, s.s3_2, s.s3_3]),
          AboutSection(title: s.s4_title, paragraphs: [s.s4_1, s.s4_2, s.s4_3]),
          AboutSection(
            title: s.s5_title,
            paragraphs: [s.s5_1, s.s5_2, s.s5_3],
            diagramsAfter: const {1: _PayjoinServerDiagram()},
          ),
          AboutSection(title: s.s6_title, paragraphs: [s.s6_1, s.s6_2]),
          AboutSection(title: s.s7_title, paragraphs: [s.s7_1]),
          AboutSection(title: s.s8_title, paragraphs: [s.s8_1, s.s8_2], last: true),
        ],
      ),
    );
  }
}

/// 보통 송금과 페이조인의 입력·출력
class _PayjoinCompareDiagram extends StatelessWidget {
  const _PayjoinCompareDiagram();

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final s = t.payjoin.about_screen;
    return AboutDiagramCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _flow(
            context,
            title: s.diagram_normal,
            inputs: [_Coin(s.diagram_sender_coin, '300,000')],
            outputs: [_Coin(s.diagram_to_receiver, '100,000'), _Coin(s.diagram_change, '199,295')],
          ),
          CoconutLayout.spacing_500h,
          _flow(
            context,
            title: s.diagram_payjoin,
            inputs: [_Coin(s.diagram_sender_coin, '300,000'), _Coin(s.diagram_receiver_coin, '50,000', highlight: true)],
            outputs: [
              _Coin(s.diagram_to_receiver, '150,000', highlight: true),
              _Coin(s.diagram_change, '198,955'),
            ],
          ),
          CoconutLayout.spacing_400h,
          Text(s.diagram_caption, style: CoconutTypography.body3_12.setColor(colors.secondaryText)),
        ],
      ),
    );
  }

  Widget _flow(BuildContext context, {required String title, required List<_Coin> inputs, required List<_Coin> outputs}) {
    final colors = context.coconutColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: CoconutTypography.body2_14_Bold.setColor(colors.primaryText)),
        CoconutLayout.spacing_200h,
        Row(
          children: [
            Expanded(child: Column(children: [for (final coin in inputs) _pill(context, coin)])),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Icon(Icons.arrow_forward_rounded, size: 16, color: colors.iconSecondary),
            ),
            Expanded(child: Column(children: [for (final coin in outputs) _pill(context, coin)])),
          ],
        ),
      ],
    );
  }

  Widget _pill(BuildContext context, _Coin coin) {
    final colors = context.coconutColors;
    final color = coin.highlight ? colors.receivingColor : colors.primaryText;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: coin.highlight ? colors.receivingColor : colors.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(coin.label, style: CoconutTypography.caption_10.setColor(colors.secondaryText)),
          ),
          Text(coin.amount, style: CoconutTypography.body2_14_Number.setColor(color)),
        ],
      ),
    );
  }
}

class _Coin {
  const _Coin(this.label, this.amount, {this.highlight = false});

  final String label;
  final String amount;
  final bool highlight;
}

/// 앱, 중계 서버, 우편함 서버가 각자 아는 것
class _PayjoinServerDiagram extends StatelessWidget {
  const _PayjoinServerDiagram();

  @override
  Widget build(BuildContext context) {
    final s = t.payjoin.about_screen;
    return AboutDiagramCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _node(context, s.diagram_app),
          _arrow(context),
          _node(context, s.diagram_relay, knows: s.diagram_relay_knows, notKnows: s.diagram_relay_not),
          _arrow(context),
          _node(context, s.diagram_mailbox, knows: s.diagram_mailbox_knows, notKnows: s.diagram_mailbox_not),
        ],
      ),
    );
  }

  Widget _arrow(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Icon(Icons.arrow_downward_rounded, size: 16, color: context.coconutColors.iconSecondary),
  );

  Widget _node(BuildContext context, String title, {String? knows, String? notKnows}) {
    final colors = context.coconutColors;
    final s = t.payjoin.about_screen;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: colors.borderStrong)),
      child: Row(
        children: [
          Expanded(child: Text(title, style: CoconutTypography.body2_14_Bold.setColor(colors.primaryText))),
          if (knows != null && notKnows != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${s.diagram_knows} · $knows',
                  style: CoconutTypography.body3_12.setColor(colors.primaryText),
                ),
                Text(
                  '${s.diagram_not_knows} · $notKnows',
                  style: CoconutTypography.body3_12.setColor(colors.tertiaryText),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
