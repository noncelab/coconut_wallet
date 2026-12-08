import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_feature.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_feature_copy.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:flutter/material.dart';
import 'package:coconut_wallet/analytics/analytics_parameter_values.dart';
import 'package:coconut_wallet/constants/external_links.dart';
import 'package:coconut_wallet/utils/uri_launcher.dart';
import 'package:coconut_wallet/widgets/common/buttons/button_group.dart';
import 'package:coconut_wallet/widgets/common/buttons/single_button.dart';

/// Bark Wallet을 만든 사람. Second와 Bark 소개
class ArkCreatorScreen extends StatelessWidget {
  const ArkCreatorScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      settings: const RouteSettings(name: AnalyticsScreenNames.ccosArkWalletCreator),
      builder: (_) => const ArkCreatorScreen(),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    return Scaffold(
      backgroundColor: colors.background,
      appBar: CoconutAppBar.build(
        context: context,
        backgroundColor: colors.background,
        title: t.ark_wallet.creator_row,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
        children: [
          Text(ArkFeature.listing.author, style: CoconutTypography.heading4_18_Bold.setColor(colors.primaryText)),
          CoconutLayout.spacing_100h,
          Text(t.ark_wallet.creator_tagline, style: CoconutTypography.body2_14.setColor(colors.secondaryText)),
          CoconutLayout.spacing_600h,
          for (final paragraph in ArkFeatureCopySource.current.companyParagraphs) ...[
            Text(paragraph, style: CoconutTypography.body2_14.setColor(colors.secondaryTextStrong)),
            CoconutLayout.spacing_300h,
          ],
          CoconutLayout.spacing_300h,
          ButtonGroup(
            buttons: [
              SingleButton(
                key: const Key('ark-creator-source'),
                enableShrinkAnim: true,
                buttonPosition: SingleButtonPosition.top,
                title: t.ark_wallet.creator_source,
                onPressed: () => launchURL(context, BARK_SOURCE_URL, destination: ExternalLinkDestination.sourceCode),
              ),
              SingleButton(
                key: const Key('ark-creator-community'),
                enableShrinkAnim: true,
                buttonPosition: SingleButtonPosition.middle,
                title: t.ark_wallet.creator_community,
                onPressed:
                    () => launchURL(context, SECOND_COMMUNITY_URL, destination: ExternalLinkDestination.community),
              ),
              SingleButton(
                key: const Key('ark-creator-website'),
                enableShrinkAnim: true,
                buttonPosition: SingleButtonPosition.bottom,
                title: t.ark_wallet.creator_website,
                onPressed: () => launchURL(context, SECOND_WEBSITE_URL, destination: ExternalLinkDestination.website),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
