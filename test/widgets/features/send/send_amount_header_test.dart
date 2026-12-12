import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/widgets/common/amount/last_price_fiat_text.dart';
import 'package:coconut_wallet/widgets/features/send/send_amount_header.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../fixtures/fiat_quote_providers.dart';
import '../../../fixtures/receive_amount_app.dart';

void main() {
  for (final (fiat, price, sats, expected) in [
    (FiatCode.KRW, 150000000, 1, '₩ 2'),
    (FiatCode.USD, 100000, 1235, r'$ 1.24'),
  ]) {
    testWidgets('header rounds ${fiat.code} at the minor-unit boundary', (tester) async {
      final prices = QuotePrices(fiat: fiat, price: price)..stale = true;
      final connectivity = QuoteConnectivity();
      await tester.pumpWidget(
        receiveAmountApp(
          fiat: fiat,
          prices: prices,
          connectivity: connectivity,
          home: Scaffold(
            body: SendAmountHeader(
              amountText: sats.toString(),
              unit: BitcoinUnit.sats,
              satoshiAmount: sats,
              totalCostAmountText: '10000',
            ),
          ),
        ),
      );
      expect(find.descendant(of: find.byType(LastPriceFiatText), matching: find.text(expected)), findsOneWidget);
      connectivity.setOnline(false);
      await tester.pump();
      expect(find.text(expected), findsNothing);
      connectivity.setOnline(true);
      for (final missing in [0, null]) {
        prices.publish(missing);
        await tester.pump();
        expect(find.textContaining(fiat.symbol), findsNothing);
      }
      prices.publish(price);
      await tester.pump();
      expect(find.text(expected), findsOneWidget);
    });
  }
}
