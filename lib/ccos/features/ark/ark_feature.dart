import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/app/router/feature_entry_routes.dart';
import 'package:coconut_wallet/ccos/ccos_feature_registry.dart';
import 'package:coconut_wallet/ccos/ccos_feature_status.dart';
import 'package:coconut_wallet/ccos/ccos_home_entry.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_feature_copy.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_server_config.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_home_widget.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_send_screen.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_wallet_home_screen.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_wallet_entrance.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_exit_screen.dart';
import 'package:flutter/material.dart';

/// 함께 빌드한 bark_bitcoin의 bark 버전. 아크 서버와 맞아야 함
const arkBarkVersion = '0.9.0';

class ArkFeature {
  static const String id = 'ccos-feature-ark';

  static const _screenshotNames = ['1_splash', '2_home', '3_receive', '4_fill', '5_send', '6_vtxo'];

  static CcosFeatureListing get listing {
    final copy = ArkFeatureCopySource.current;
    return CcosFeatureListing(
      id: id,
      category: CcosFeatureCategory.payment,
      title: copy.title,
      description: copy.description,
      author: copy.author,
      authorBio: copy.authorBio,
      authorIntent: copy.authorIntent,
      whyItBelongs: copy.whyItBelongs,
      featureHelp: copy.featureHelp,
      priceType: CcosListingPriceType.free,
      tags: copy.tags,
      subtitle: copy.subtitle,
      iconPath: FeatureArkIconPath.barkWalletLogo,
      screenshots: [
        for (var i = 0; i < _screenshotNames.length; i++)
          CcosFeatureScreenshot(
            koAssetPath: 'assets/images/ccos/ark/ko/${_screenshotNames[i]}.png',
            enAssetPath: 'assets/images/ccos/ark/en/${_screenshotNames[i]}.png',
            caption: copy.screenshotCaptions[i],
          ),
      ],
      creatorStory: CcosCreatorStory(paragraphs: copy.creatorParagraphs, belief: copy.belief),
      isListed: () => ArkServerConfig.isConfigured || ArkServerConfig.isMainnetOnlyPreview,
      unavailableNotice: () => ArkServerConfig.isMainnetOnlyPreview ? t.ark_wallet.store_mainnet_only : null,
      thumbnailImagePath: 'assets/images/ccos/bark_wallet_listing.png',
      homeShortcut: CcosHomeShortcut(
        id: 'ark_wallet',
        label: () => ArkFeatureCopySource.current.title,
        iconPath: FeatureArkIconPath.barkWalletLogo,
        launch: openWallet,
        addToHomeOnActivate: true,
      ),
      homeWidget: CcosHomeWidget(definition: ArkWalletHomeWidget.new),
    );
  }

  static CcosFeatureStatus status(ArkWalletProvider wallet, {required bool isActivated}) =>
      wallet.hasWallet
          ? CcosFeatureStatus(inUse: true, removeBlockedReason: t.ark_wallet.remove_blocked)
          : const CcosFeatureStatus();

  /// 지갑이 있는데 기능이 꺼져 있으면 켬. 스토어는 "사용 중"인데 홈에서 잠기는 상태 방지
  static void keepActivatedWhileInUse(PreferenceProvider preferences, ArkWalletProvider wallet) {
    void sync() {
      if (!preferences.isCcosRuntimeReady || !wallet.hasWallet) return;
      if (preferences.getCcosFeatureAvailability(id).isActivated) return;
      preferences.activateCcosFeature(id);
    }

    preferences.addListener(sync);
    wallet.addListener(sync);
    sync();
  }

  /// 아크 지갑 홈이 쌓여 있으면 그 화면으로 돌아가고, 없으면 새로 염. [sendInput]이 있으면 그 값으로 보내기까지
  static void openWalletFrom(NavigatorState navigator, {String? sendInput, bool showExit = false}) {
    var found = false;
    navigator.popUntil((route) {
      found = route.settings.name == AnalyticsScreenNames.ccosArkWalletHome;
      return found || route.isFirst;
    });
    if (!found) openWallet(navigator.context);
    if (sendInput != null) ArkSendScreen.open(navigator.context, initialInput: sendInput);
    if (showExit) ArkExitScreen.open(navigator.context);
  }

  static void openWallet(BuildContext context) {
    final navigator = Navigator.of(context);
    final origin = ArkWalletEntrance.originIn(context, {
      const ValueKey('shortcut-icon-ark_wallet'),
      ArkWalletHomeWidget.iconKey,
    });
    FeatureEntryRoutes.instance.launching(
      () => navigator.push(ArkWalletEntrance.route(const ArkWalletHomeScreen(), origin: origin)),
    );
  }
}
