import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_outdated_balance.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_info_row.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_result_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

enum ArkMoveStage { confirm, running, done, pending, failed }

/// 단계마다 바뀌는 제목과 설명
class ArkMoveCopy {
  const ArkMoveCopy({
    required this.confirm,
    required this.running,
    required this.failed,
    required this.button,
    this.doneDescription,
    this.pendingDescription,
  });

  final String confirm;
  final String running;
  final String failed;
  final String button;
  final String? doneDescription;
  final String? pendingDescription;
}

/// 채우기·내보내기 최종 확인과 결과. 실행하면 같은 화면에서 위쪽은 그대로 두고 상태만 바뀜
class ArkMoveConfirmScreen extends StatefulWidget {
  const ArkMoveConfirmScreen({
    super.key,
    required this.copy,
    required this.icon,
    required this.amountSats,
    required this.rows,
    required this.arrivalRow,
    required this.authenticate,
    required this.run,
    this.failedForOutdatedBalance,
    this.afterDone,
  });

  static Future<void> open(BuildContext context, {required String routeName, required ArkMoveConfirmScreen screen}) =>
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(settings: RouteSettings(name: routeName), builder: (_) => screen));

  final ArkMoveCopy copy;

  /// 블록이 확정돼야 끝나므로 보낸 뒤에도 진행 중 아이콘
  final String icon;
  final int amountSats;
  final List<Widget> rows;

  /// 끝나기 전까지만 보이는 도착 예상
  final Widget arrivalRow;
  final Future<bool> Function(BuildContext context) authenticate;

  /// 끝까지 했으면 true, 미뤄져 이어서 진행되면 false
  final Future<bool> Function() run;

  /// [run]이 실패한 뒤, 최신이 아닌 잔액 때문이었는지
  final bool Function()? failedForOutdatedBalance;

  /// 끝까지 한 뒤 닫기 전에 한 번
  final Future<void> Function(BuildContext context)? afterDone;

  @override
  State<ArkMoveConfirmScreen> createState() => _ArkMoveConfirmScreenState();
}

class _ArkMoveConfirmScreenState extends State<ArkMoveConfirmScreen> {
  ArkMoveStage _stage = ArkMoveStage.confirm;
  bool _outdated = false;

  bool get _started => _stage != ArkMoveStage.confirm;

  Future<void> _run() async {
    if (_started) return;
    if (!await widget.authenticate(context) || !mounted) return;
    setState(() => _stage = ArkMoveStage.running);
    ArkMoveStage next;
    var outdated = false;
    try {
      next = await widget.run() ? ArkMoveStage.done : ArkMoveStage.pending;
    } catch (error) {
      Logger.error('ArkMoveConfirmScreen: failed: $error');
      next = ArkMoveStage.failed;
      outdated = widget.failedForOutdatedBalance?.call() ?? false;
    }
    if (!mounted) return;
    setState(() {
      _stage = next;
      _outdated = outdated;
    });
    if (outdated && await showArkOutdatedBalancePopup(context) && mounted) await _close();
  }

  Future<void> _close() async {
    final afterDone = widget.afterDone;
    if (_stage == ArkMoveStage.done && afterDone != null) await afterDone(context);
    if (!mounted) return;
    Navigator.of(
      context,
    ).popUntil((route) => route.settings.name == AnalyticsScreenNames.ccosArkWalletHome || route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final copy = widget.copy;
    final failed = _stage == ArkMoveStage.failed;
    final (title, description) = switch (_stage) {
      ArkMoveStage.confirm => (copy.confirm, null),
      ArkMoveStage.running => (copy.running, null),
      ArkMoveStage.pending => (copy.running, copy.pendingDescription),
      ArkMoveStage.done => (copy.running, copy.doneDescription),
      ArkMoveStage.failed => (copy.failed, _outdated ? t.ark_wallet.outdated_title : null),
    };
    final settled = _stage == ArkMoveStage.done || _stage == ArkMoveStage.failed;
    return PopScope(
      canPop: !_started,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _stage != ArkMoveStage.running) _close();
      },
      child: ArkResultLayout(
        showBack: !_started,
        icon: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child:
              failed
                  ? SvgPicture.asset(
                    CommonStateIconPath.circleWarning,
                    key: const Key('ark-move-result-failed'),
                    width: ArkResultLayout.iconSize,
                    height: ArkResultLayout.iconSize,
                    colorFilter: ColorFilter.mode(colors.danger, BlendMode.srcIn),
                  )
                  : SvgPicture.asset(widget.icon, key: const Key('ark-move-icon'), width: 48, height: 48),
        ),
        title: title,
        titleColor: failed ? colors.danger : null,
        amountSats: widget.amountSats,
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
                      style: CoconutTypography.body2_14.setColor(colors.secondaryText),
                    ),
                  ),
        ),
        box: ArkInfoBox(children: [...widget.rows, if (!settled) widget.arrivalRow]),
        buttonKey: const Key('ark-move-confirm-button'),
        buttonText: switch (_stage) {
          ArkMoveStage.confirm || ArkMoveStage.running => copy.button,
          ArkMoveStage.pending => t.close,
          ArkMoveStage.done || ArkMoveStage.failed => t.done,
        },
        isButtonActive: _stage != ArkMoveStage.running,
        onButtonClicked: _stage == ArkMoveStage.confirm ? _run : _close,
      ),
    );
  }
}
