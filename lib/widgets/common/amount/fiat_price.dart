import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/utils/fiat_input_quote.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class FiatPrice extends StatefulWidget {
  const FiatPrice({
    super.key,
    required this.satoshiAmount,
    this.textStyle,
    this.textColor,
    this.sign,
    this.roundToMinorUnit = false,
    this.showApproximationSign = false,
    this.topSpacing = 0,
  });

  final int satoshiAmount;

  /// 금액 앞에 붙일 부호(+, -), 거래 금액처럼 방향이 있을 때
  final String? sign;
  final TextStyle? textStyle;
  final Color? textColor;

  /// 입력한 금액을 다시 보여 줄 때 입력과 같은 통화 최소 단위(1원, 1센트)에서 반올림한다. 기본값은 정수 단위에서 반올림한다.
  final bool roundToMinorUnit;
  final bool showApproximationSign;

  /// 금액이 보일 때만 위에 두는 간격
  final double topSpacing;

  @override
  State<FiatPrice> createState() => _FiatPriceState();
}

class _FiatPriceState extends State<FiatPrice> {
  @override
  Widget build(BuildContext context) {
    final roundingFiat =
        widget.roundToMinorUnit ? context.select((PreferenceProvider prefs) => prefs.selectedFiat) : null;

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
          final priceText =
              roundingFiat == null
                  ? priceProvider.getFiatPrice(widget.satoshiAmount)
                  : _roundedPriceText(priceProvider, roundingFiat);

          // 가격 정보가 없으면 빈 공간으로 표시
          if (priceText.isEmpty) {
            return const SizedBox.shrink();
          }

          final sign = widget.sign;
          final approx = widget.showApproximationSign ? '≈ $priceText' : priceText;
          final text = sign == null ? approx : '$sign $approx';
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

  String _roundedPriceText(PriceProvider priceProvider, FiatCode fiat) {
    final price = priceProvider.getBitcoinPriceForFiat(fiat);
    if (price == null || price <= 0) return '';
    return FiatInputQuote(fiat, price).formatFiat(widget.satoshiAmount);
  }
}
