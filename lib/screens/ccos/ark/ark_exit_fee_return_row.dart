import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/ccos/features/ark/ark_exit.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_move_parts.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_txid_row.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_info_row.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

/// 출금 후 남은 금액과 그 아래 반환 수수료·반환 주소. 돌려줄 금액이 없으면 없음
Widget? arkExitFeeReturnGroup(BuildContext context, ArkExitSession session, String Function(int sats) sats) {
  if (session.isActive) return null;
  final returned = session.returnedSats;
  final left = session.feeLeftSats;
  final kept = session.keptLeftoverSats;
  if (kept != null) {
    return Column(
      key: const Key('ark-exit-fee-return'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ArkInfoRow(label: t.ark_wallet.exit_fee_left, value: sats(kept), isNumber: true),
        Padding(
          padding: const EdgeInsets.only(left: 16),
          child: ArkInfoRow(label: t.ark_wallet.exit_fee_return_status, value: t.ark_wallet.exit_fee_kept),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 0, 12),
          child: Text(
            arkWrapWords(t.ark_wallet.exit_fee_kept_note(amount: sats(kept))),
            key: const Key('ark-exit-fee-kept'),
            style: CoconutTypography.body3_12.setColor(context.coconutColors.secondaryText),
          ),
        ),
      ],
    );
  }
  if (session.feeReturned && (returned == null || returned <= 0)) return null;
  final delayed = !session.feeReturned && session.feeReturnDelayed;
  final sending = returned != null && returned > 0;
  final failed = session.phase == ArkExitPhase.failed;
  final amount = failed && sending ? returned : left ?? (sending ? returned : null);
  final address = session.feeReturnAddress ?? session.destination;
  final wallets = context.read<WalletProvider>();
  final walletId = wallets.findWalletIdContainingAddress(address);
  final colors = context.coconutColors;
  return Column(
    key: const Key('ark-exit-fee-return'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ArkInfoRow(
        label:
            !failed
                ? t.ark_wallet.exit_fee_left
                : session.feeReturned
                ? t.ark_wallet.exit_fee_returned_amount
                : t.ark_wallet.exit_fee_to_return,
        value: amount == null ? t.ark_wallet.exit_fee_return_waiting : sats(amount),
        isNumber: amount != null,
      ),
      Padding(
        padding: const EdgeInsets.only(left: 16),
        child: ArkInfoRow(
          key: const Key('ark-exit-fee-return-status'),
          label: t.ark_wallet.exit_fee_return_status,
          value:
              session.feeReturned
                  ? t.ark_wallet.exit_fee_returned
                  : sending
                  ? t.ark_wallet.exit_fee_returning
                  : t.ark_wallet.exit_fee_return_waiting,
        ),
      ),
      if (delayed)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 0, 12),
          child: Text(
            arkWrapWords(t.ark_wallet.exit_step_return_delayed(amount: sats(arkDustLimit(address)))),
            key: const Key('ark-exit-return-delayed'),
            style: CoconutTypography.body3_12.setColor(colors.secondaryText),
          ),
        ),
      if (left != null && sending)
        Padding(
          padding: const EdgeInsets.only(left: 16),
          child: ArkInfoRow(
            key: const Key('ark-exit-fee-return-fee'),
            label: t.ark_wallet.exit_fee_return_fee,
            value: sats(left - returned),
            isNumber: true,
          ),
        ),
      Padding(
        padding: const EdgeInsets.only(left: 16),
        child: ArkCopyRow(
          key: const Key('ark-exit-fee-return-address'),
          label: t.ark_wallet.exit_fee_return_to,
          value: address,
          detail:
              (session.feeReturnAddress == null ? session.destinationPath : session.feeReturnPath) ??
              (walletId == null ? null : wallets.getWalletById(walletId).name),
        ),
      ),
      if (session.feeReturnTxid case final txid? when sending)
        Padding(
          padding: const EdgeInsets.only(left: 16),
          child: arkTxidRow(context, txid, key: const Key('ark-exit-fee-return-txid')),
        ),
    ],
  );
}
