import 'package:coconut_wallet/analytics/analytics_parameter_values.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/block_explorer_provider.dart';
import 'package:coconut_wallet/utils/uri_launcher.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_info_row.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

/// 온체인 거래 ID와 멤풀 보기
Widget arkTxidRow(BuildContext context, String txid, {Key key = const Key('ark-movement-txid')}) => ArkCopyRow(
  key: key,
  label: t.tx_id,
  value: txid,
  actionLabel: t.view_mempool,
  onAction:
      () => launchURL(
        context,
        context.read<BlockExplorerProvider>().explorerUrlFor(BlockExplorerPathType.tx, txid),
        openInApp: true,
        destination: ExternalLinkDestination.explorerTx,
      ),
);
