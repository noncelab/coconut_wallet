import 'package:coconut_wallet/widgets/features/ccos/ark/ark_signed_amount.dart';
import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_move_parts.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/amount/bitcoin_amount_unit.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_price.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// 보내기 확인·결과, 받기 완료, 출금 완료가 함께 쓰는 틀. 아이콘·제목·금액·원화 아래에 설명과 박스
class ArkResultLayout extends StatelessWidget {
  const ArkResultLayout({
    super.key,
    required this.icon,
    required this.title,
    required this.amountSats,
    required this.buttonText,
    required this.onButtonClicked,
    this.titleColor,
    this.amountKey,
    this.outgoing = false,
    this.description,
    this.box,
    this.showBack = false,
    this.isButtonActive = true,
    this.buttonKey,
  });

  static const double iconSize = 56;

  final Widget icon;
  final String title;
  final Color? titleColor;
  final int amountSats;
  final Key? amountKey;

  /// 지갑에서 나간 금액이면 금액과 원화 앞에 -
  final bool outgoing;

  /// 원화 아래 설명 자리. 박스와의 간격은 이 틀이 정함
  final Widget? description;
  final Widget? box;

  /// 확인 화면처럼 돌아갈 수 있을 때만 앱바. 없어도 아이콘 위치는 같음
  final bool showBack;
  final String buttonText;
  final VoidCallback onButtonClicked;
  final bool isButtonActive;
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final unit = context.select<ArkWalletProvider, BitcoinUnit>((wallet) => wallet.unit);
    final topInset = showBack ? 0.0 : MediaQuery.paddingOf(context).top + CoconutAppBar.defaultHeight;
    return Scaffold(
      backgroundColor: colors.background,
      appBar: showBack ? CoconutAppBar.build(context: context, backgroundColor: colors.background, title: '') : null,
      body: Stack(
        children: [
          ListView(
            padding: EdgeInsets.fromLTRB(16, topInset + 8, 16, FixedBottomButton.scrollBottomPadding(context)),
            children: [
              Center(child: SizedBox.square(dimension: iconSize, child: Center(child: icon))),
              CoconutLayout.spacing_400h,
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: Text(
                  arkWrapWords(title),
                  key: ValueKey(title),
                  textAlign: TextAlign.center,
                  style: CoconutTypography.body1_16_Bold.setColor(titleColor ?? colors.primaryText),
                ),
              ),
              CoconutLayout.spacing_200h,
              Center(
                child:
                    outgoing
                        ? KeyedSubtree(key: amountKey, child: ArkSignedAmount(unit: unit, sats: -amountSats))
                        : BitcoinAmountUnit(
                          currentUnit: unit,
                          unitStyle: CoconutTypography.heading4_18_Number.setColor(colors.primaryText),
                          spacing: CoconutLayout.spacing_100w,
                          child: Text(
                            unit.displayBitcoinAmount(amountSats),
                            key: amountKey,
                            style: CoconutTypography.heading2_28_NumberBold.setColor(colors.primaryText),
                          ),
                        ),
              ),
              Center(
                child: FiatPrice(satoshiAmount: amountSats, sign: outgoing ? '-' : '', textColor: colors.secondaryText),
              ),
              if (description != null) description!,
              if (box != null) ...[CoconutLayout.spacing_600h, box!],
              CoconutLayout.spacing_300h,
            ],
          ),
          FixedBottomButton(
            buttonKey: buttonKey,
            text: buttonText,
            isActive: isButtonActive,
            onButtonClicked: onButtonClicked,
          ),
        ],
      ),
    );
  }
}
