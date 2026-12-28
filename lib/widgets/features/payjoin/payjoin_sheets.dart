import 'dart:io';

import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/repository/realm/payjoin_session_repository.dart';
import 'package:coconut_wallet/screens/payjoin/payjoin_about_screen.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_config.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_signer.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:coconut_wallet/widgets/common/about/about_article.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/dialogs/dialog.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

String payjoinUnavailableText(PayjoinUnavailableReason reason) => switch (reason) {
  PayjoinUnavailableReason.notMainnet => t.payjoin.unavailable.not_mainnet,
  PayjoinUnavailableReason.multisig => t.payjoin.unavailable.multisig,
  PayjoinUnavailableReason.inheritance => t.payjoin.unavailable.inheritance,
  PayjoinUnavailableReason.unsupportedSigner => t.payjoin.unavailable.signer,
};

/// 페이조인에 쓰고 있는 코인의 잠금을 풀려 할 때, 페이조인을 그만두면 true
///
/// [roles]는 그 코인을 쓰고 있는 페이조인이 보내기인지 받기인지
Future<bool> confirmStopPayjoin(BuildContext context, Set<PayjoinRole> roles) async {
  var stop = false;
  await showConfirmDialog(
    context,
    context.read<PreferenceProvider>().language,
    t.payjoin.utxo.stop_title,
    roles.contains(PayjoinRole.receive) ? t.payjoin.utxo.stop_description : t.payjoin.utxo.stop_send_description,
    rightButtonText: t.payjoin.utxo.stop_button,
    onTapRight: () {
      stop = true;
      Navigator.pop(context);
    },
  );
  return stop;
}

/// 페이조인으로 받기를 켜기 전 동의, 동의하면 true
Future<bool> showPayjoinConsentSheet(BuildContext context, {required bool needsSignature}) async {
  final mediaQuery = MediaQuery.of(context);
  final agreed = await CommonBottomSheets.showDraggableBottomSheet<bool>(
    context: context,
    screenName: AnalyticsScreenNames.payjoinConsentSheet,
    title: t.payjoin.info.receive_with,
    minChildSize: 0.7,
    initialChildSize: 0.7,
    maxChildSize: 1 - mediaQuery.padding.top / mediaQuery.size.height,
    adjustForKeyboardInset: false,
    childBuilder:
        (scrollController) => _PayjoinConsentBody(
          scrollController: scrollController,
          needsSignature: needsSignature,
          onAgree: () => Navigator.pop(context, true),
        ),
  );
  return agreed ?? false;
}

class _PayjoinConsentBody extends StatelessWidget {
  const _PayjoinConsentBody({required this.scrollController, required this.needsSignature, required this.onAgree});

  final ScrollController scrollController;
  final bool needsSignature;
  final VoidCallback onAgree;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final c = t.payjoin.consent;
    final buttonHeight = FixedBottomButton.fixedBottomButtonDefaultHeight + (Platform.isAndroid ? 0 : 3);
    return Stack(
      children: [
        SingleChildScrollView(
          controller: scrollController,
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            buttonHeight +
                FixedBottomButton.fixedBottomButtonDefaultBottomPadding +
                MediaQuery.paddingOf(context).bottom +
                80,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final text in [c.what, c.coin, c.fee, c.server, c.stay, if (needsSignature) c.sign])
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Container(
                          width: 4,
                          height: 4,
                          decoration: BoxDecoration(color: colors.secondaryText, shape: BoxShape.circle),
                        ),
                      ),
                      CoconutLayout.spacing_200w,
                      Expanded(
                        child: Text(
                          TextUtils.preventLineBreakInsideWords(text),
                          style: CoconutTypography.body2_14.setColor(colors.primaryText),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        FixedBottomButton(
          buttonKey: const ValueKey('payjoin-consent-agree'),
          isVisibleAboveKeyboard: false,
          horizontalPadding: 16,
          showSurroundings: true,
          surroundingsColor: colors.surfaceBottomSheet,
          text: c.agree,
          onButtonClicked: onAgree,
          subWidget: CoconutUnderlinedButton(
            key: const ValueKey('payjoin-consent-about'),
            onTap: () => PayjoinAboutScreen.open(context),
            text: t.payjoin.info.about,
            defaultColor: colors.secondaryTextStrong,
          ),
        ),
      ],
    );
  }
}

/// 페이조인 서버 주소
Future<void> showPayjoinServersSheet(BuildContext context) {
  return CommonBottomSheets.showDraggableBottomSheet<void>(
    context: context,
    screenName: AnalyticsScreenNames.payjoinServersSheet,
    title: t.payjoin.servers_sheet.title,
    minChildSize: 0.45,
    initialChildSize: 0.45,
    childBuilder: (scrollController) {
      final colors = context.coconutColors;
      return ListView(
        controller: scrollController,
        padding: EdgeInsets.fromLTRB(20, 0, 20, 40 + MediaQuery.paddingOf(context).bottom),
        children: [
          Text(
            TextUtils.preventLineBreakInsideWords(t.payjoin.servers_sheet.description),
            style: CoconutTypography.body2_14.setColor(colors.secondaryTextStrong),
          ),
          CoconutLayout.spacing_400h,
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(12)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, url) in PayjoinConfig.current.directoryUrls.indexed) ...[
                  if (index > 0) CoconutLayout.spacing_200h,
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Container(
                          width: 4,
                          height: 4,
                          decoration: BoxDecoration(color: colors.secondaryText, shape: BoxShape.circle),
                        ),
                      ),
                      CoconutLayout.spacing_200w,
                      Expanded(
                        child: SelectableText(url, style: CoconutTypography.body2_14.setColor(colors.primaryText)),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    },
  );
}

/// 페이조인이 무엇인지 짧게, 받는 쪽과 보내는 쪽 설명이 다르다
Future<void> showPayjoinInfoSheet(BuildContext context, {required bool isReceive}) {
  final paragraphs =
      isReceive
          ? [t.payjoin.consent.what, t.payjoin.consent.coin, t.payjoin.consent.fee]
          : [t.payjoin.info.send_what, t.payjoin.info.send_coin, t.payjoin.info.send_fee];
  return CommonBottomSheets.showBottomSheet<void>(
    context: context,
    screenName: AnalyticsScreenNames.payjoinInfoSheet,
    title: t.payjoin.label,
    showCloseButton: true,
    showDragHandle: true,
    adjustForKeyboardInset: false,
    child: Builder(
      builder: (context) {
        final colors = context.coconutColors;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, text) in paragraphs.indexed) ...[
                      if (index > 0) CoconutLayout.spacing_300h,
                      aboutRichText(text, colors),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                32,
                16,
                FixedBottomButton.fixedBottomButtonDefaultBottomPadding + MediaQuery.paddingOf(context).bottom,
              ),
              child: InlineActionButton(
                key: const ValueKey('payjoin-info-sheet-more'),
                text: t.payjoin.info.more,
                onPressed: () => PayjoinAboutScreen.open(context),
              ),
            ),
          ],
        );
      },
    ),
  );
}
