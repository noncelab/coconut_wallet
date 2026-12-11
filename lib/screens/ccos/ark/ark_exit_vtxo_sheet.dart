import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_vtxo.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_expiry_text.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_vtxo_detail_screen.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_vtxo_list_screen.dart';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// 서버 없이 출금에 들어가는 VTXO와 뺀 VTXO, 뺀 이유를 바텀시트로
Future<void> showArkExitVtxoSheet(BuildContext context, ArkExitQuote quote) {
  final wallet = context.read<ArkWalletProvider>();
  return CommonBottomSheets.showBottomSheet<void>(
    context: context,
    title: 'VTXO',
    screenName: AnalyticsScreenNames.ccosArkWalletExitVtxos,
    showDragHandle: true,
    child: ChangeNotifierProvider.value(value: wallet, child: ArkExitVtxoList(quote: quote)),
  );
}

class ArkExitVtxoList extends StatelessWidget {
  const ArkExitVtxoList({super.key, required this.quote});

  final ArkExitQuote quote;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final wallet = context.watch<ArkWalletProvider>();
    final unit = context.select<ArkWalletProvider, BitcoinUnit>((wallet) => wallet.unit);
    final byId = {for (final vtxo in wallet.vtxos) vtxo.id: vtxo};
    final included = [
      for (final id in quote.vtxoIds)
        if (byId[id] case final vtxo?) vtxo,
    ];
    final excluded = [
      for (final id in quote.excluded.keys)
        if (byId[id] case final vtxo?) vtxo,
    ];
    String line(ArkVtxo vtxo) {
      if (wallet.isRenewing(vtxo.id)) return t.ark_wallet.vtxo_renewing;
      final left = vtxo.blocksLeft(wallet.tipHeight);
      if (left != null && left <= 0) return t.ark_wallet.expiry_expired;
      return t.ark_wallet.expires(time: arkExpiryText(left));
    }

    Widget section(String title, List<ArkVtxoRow> rows) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 0, 8),
          child: Text(title, style: CoconutTypography.body2_14_Bold.setColor(colors.secondaryText)),
        ),
        ArkVtxoCard(rows: rows),
      ],
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (included.isNotEmpty)
              section(t.ark_wallet.exit_vtxo_included(n: included.length), [
                for (final vtxo in included)
                  ArkVtxoRow(
                    vtxo: vtxo,
                    amount: unit.displayBitcoinAmount(vtxo.amountSats, withUnit: true),
                    line: line(vtxo),
                    urgent: false,
                    selected: null,
                    onTap: () => ArkVtxoDetailScreen.open(context, vtxo),
                  ),
              ]),
            if (included.isNotEmpty && excluded.isNotEmpty) CoconutLayout.spacing_600h,
            if (excluded.isNotEmpty)
              section(t.ark_wallet.exit_vtxo_excluded(n: excluded.length), [
                for (final vtxo in excluded)
                  ArkVtxoRow(
                    key: ValueKey('ark-exit-excluded-${vtxo.id}'),
                    vtxo: vtxo,
                    amount: unit.displayBitcoinAmount(vtxo.amountSats, withUnit: true),
                    line: line(vtxo),
                    note: switch (quote.excluded[vtxo.id]!) {
                      ArkExitExclusion.tooSmall => t.ark_wallet.exit_excluded_too_small,
                      ArkExitExclusion.uneconomic => t.ark_wallet.exit_excluded_uneconomic,
                      ArkExitExclusion.locked => t.ark_wallet.exit_excluded_locked,
                      ArkExitExclusion.expired => t.ark_wallet.exit_excluded_expired,
                    },
                    urgent: false,
                    selected: null,
                    onTap: () => ArkVtxoDetailScreen.open(context, vtxo),
                  ),
              ]),
          ],
        ),
      ),
    );
  }
}
