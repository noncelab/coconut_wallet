import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/view_model/ccos/ark/ark_send_view_model.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_outdated_balance.dart';
import 'package:coconut_wallet/screens/common/flutter_hot_wallet_authenticator.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_result_layout.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_send_icon.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_info_row.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';

/// 보내기 최종 확인과 결과. 보내면 같은 화면에서 위쪽은 그대로 두고 상태만 바뀜
class ArkSendConfirmScreen extends StatefulWidget {
  const ArkSendConfirmScreen({super.key});

  static Future<void> open(BuildContext context, ArkSendViewModel viewModel) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      settings: const RouteSettings(name: AnalyticsScreenNames.ccosArkWalletSendConfirm),
      builder: (_) => ChangeNotifierProvider.value(value: viewModel, child: const ArkSendConfirmScreen()),
    ),
  );

  @override
  State<ArkSendConfirmScreen> createState() => _ArkSendConfirmScreenState();
}

class _ArkSendConfirmScreenState extends State<ArkSendConfirmScreen> {
  bool _sending = false;
  ArkSendResult? _result;

  bool get _started => _sending || _result != null;

  Future<void> _send(ArkSendViewModel viewModel) async {
    if (_started) return;
    if (!await AppGuard.runWithoutPrivacyScreen(() => FlutterHotWalletAuthenticator(context).authenticate())) return;
    setState(() => _sending = true);
    final result = await viewModel.send();
    if (!mounted) return;
    setState(() {
      _sending = false;
      _result = result;
    });
    if (ArkSendViewModel.failureOf(result.error) != ArkSendFailure.outdatedBalance) return;
    if (await showArkOutdatedBalancePopup(context) && mounted) _done();
  }

  void _done() => Navigator.of(
    context,
  ).popUntil((route) => route.settings.name == AnalyticsScreenNames.ccosArkWalletHome || route.isFirst);

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final viewModel = context.watch<ArkSendViewModel>();
    final unit = context.select<ArkWalletProvider, BitcoinUnit>((wallet) => wallet.unit);
    final isArk = viewModel.rail == ArkPaymentRail.ark;
    final amount = viewModel.amountSats ?? 0;
    final fee = viewModel.fee ?? 0;
    String sats(int value) => unit.displayBitcoinAmount(value, withUnit: true);
    final movementId = _result?.movementId;
    final status = context.select<ArkWalletProvider, ArkMovementStatus?>((wallet) => wallet.statusOf(movementId));
    final outcome = _sending ? ArkSendOutcome.pending : ArkSendViewModel.settledOutcome(_result?.outcome, status);
    final failed = outcome == ArkSendOutcome.failed;
    final (title, description) = switch (outcome) {
      null => (isArk ? t.ark_wallet.confirm_ark : t.ark_wallet.confirm_lightning, null),
      ArkSendOutcome.pending => (t.ark_wallet.result_pending, isArk ? null : t.ark_wallet.result_pending_desc),
      ArkSendOutcome.sent => (t.ark_wallet.result_sent, null),
      ArkSendOutcome.failed => (
        t.ark_wallet.result_failed,
        switch (ArkSendViewModel.failureOf(_result?.error)) {
          ArkSendFailure.alreadyPaid => t.ark_wallet.send_failed_paid,
          ArkSendFailure.expired => t.ark_wallet.send_failed_expired,
          ArkSendFailure.insufficientFunds => t.ark_wallet.send_failed_balance,
          ArkSendFailure.noRoute => t.ark_wallet.send_failed_route,
          ArkSendFailure.serverDown => t.ark_wallet.send_failed_server,
          ArkSendFailure.outdatedBalance => t.ark_wallet.outdated_title,
          null => null,
        },
      ),
    };
    final descriptionStyle = CoconutTypography.body2_14.setColor(colors.secondaryText);
    return PopScope(
      canPop: !_started,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _result != null) _done();
      },
      child: ArkResultLayout(
        showBack: !_started,
        icon: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child:
              failed
                  ? SvgPicture.asset(
                    CommonStateIconPath.circleWarning,
                    key: const Key('ark-send-result-failed'),
                    width: 56,
                    height: 56,
                    colorFilter: ColorFilter.mode(colors.danger, BlendMode.srcIn),
                  )
                  : ArkSendIcon(key: ValueKey(outcome), lightning: !isArk, sending: outcome != ArkSendOutcome.sent),
        ),
        title: title,
        titleColor: failed ? colors.danger : null,
        amountSats: amount,
        description: AnimatedSize(
          duration: const Duration(milliseconds: 250),
          alignment: Alignment.topCenter,
          child:
              description == null
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      description,
                      key: ValueKey<String>(description),
                      textAlign: TextAlign.center,
                      style: descriptionStyle,
                    ),
                  ),
        ),
        box: ArkInfoBox(
          children: [
            ArkInfoRow(label: t.ark_wallet.route, value: isArk ? t.ark_wallet.route_ark : t.ark_wallet.route_lightning),
            ArkInfoRow(
              label: viewModel.rail == ArkPaymentRail.lightningInvoice ? t.ark_wallet.invoice : t.ark_wallet.recipient,
              value: viewModel.destination ?? '',
              isNumber: true,
            ),
            if (outcome == null || outcome == ArkSendOutcome.pending)
              ArkInfoRow(
                label: t.ark_wallet.arrives,
                value: isArk ? t.ark_wallet.arrives_now : t.ark_wallet.arrives_seconds,
              ),
            ArkInfoRow(label: t.fee, value: sats(fee), isNumber: true),
            ArkInfoRow(label: t.ark_wallet.total, value: sats(amount + fee), isNumber: true),
            if (viewModel.memo.trim().isNotEmpty) ArkInfoRow(label: t.ark_wallet.memo, value: viewModel.memo.trim()),
          ],
        ),
        buttonText:
            _result == null
                ? t.send
                : outcome == ArkSendOutcome.pending
                ? t.close
                : t.done,
        isButtonActive: !_sending,
        onButtonClicked: _result == null ? () => _send(viewModel) : _done,
      ),
    );
  }
}
