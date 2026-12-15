import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class FiatPrice extends StatefulWidget {
  const FiatPrice({
    super.key,
    required this.satoshiAmount,
    this.textStyle,
    this.textColor,
    this.showApproximationSign = false,
    this.topSpacing = 0,
  });

  final int satoshiAmount;
  final TextStyle? textStyle;
  final Color? textColor;

  final bool showApproximationSign;

  /// 금액이 보일 때만 위에 두는 간격
  final double topSpacing;

  @override
  State<FiatPrice> createState() => _FiatPriceState();
}

class _FiatPriceState extends State<FiatPrice> {
  @override
  Widget build(BuildContext context) {
    return Consumer2<PriceProvider, ConnectivityProvider>(
      builder: (context, priceProvider, connectivityProvider, child) {
        // 네트워크 연결이 없으면 가격 정보를 표시하지 않음
        if (!connectivityProvider.isInternetOn) {
          return const SizedBox.shrink();
        }

        final defaultStyle = CoconutTypography.body2_14_Number.copyWith(
          color: context.coconutColors.secondaryTextStrong,
        );
        final appliedStyle = (widget.textStyle ?? defaultStyle).copyWith(
          color: widget.textColor ?? widget.textStyle?.color ?? defaultStyle.color,
        );

        try {
          final priceText = priceProvider.getFiatPrice(widget.satoshiAmount);

          // 가격 정보가 없으면 빈 공간으로 표시
          if (priceText.isEmpty) {
            return const SizedBox.shrink();
          }

          final text = widget.showApproximationSign ? '≈ $priceText' : priceText;
          final price = FittedBox(fit: BoxFit.scaleDown, child: Text(text, style: appliedStyle));
          return widget.topSpacing > 0
              ? Padding(padding: EdgeInsets.only(top: widget.topSpacing), child: price)
              : price;
        } catch (e) {
          // 오류 발생 시 빈 공간으로 표시
          return const SizedBox.shrink();
        }
      },
    );
  }
}
