import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/utxo/utxo_tag.dart';
import 'package:coconut_wallet/screens/wallet_detail/utxo_overview/utxo_chart_bubble.dart';
import 'package:coconut_wallet/screens/wallet_detail/utxo_overview/utxo_tag_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (name, expected) in [
    ('여행저축용태그😀', '여행저축용태그😀'),
    ('여행저축용태그👩‍💻봄', '여행저축용태그👩‍💻...'),
    ('123456789', '12345678...'),
  ]) {
    testWidgets('태그 차트 말풍선에서 $name 이름을 여덟 글자까지 표시한다', (tester) async {
      final utxo = UtxoState(
        transactionHash: '11' * 32,
        index: 0,
        amount: 10000,
        derivationPath: 'm/0/0',
        blockHeight: 1,
        to: 'fixture',
        timestamp: DateTime(2026),
      );
      final tag = UtxoTag(id: 'tag', walletId: 1, name: name, colorIndex: 0, utxoIdList: [utxo.utxoId]);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCoconutThemeData(),
          home: Scaffold(
            body: UtxoTagChart(
              utxoList: [utxo],
              utxoTagList: [tag],
              currentUnit: BitcoinUnit.btc,
              dustThreshold: 546,
              showBalanceHeader: false,
            ),
          ),
        ),
      );
      final ring = find.descendant(of: find.byType(UtxoTagChart), matching: find.byType(GestureDetector));
      await tester.tapAt(tester.getRect(ring).centerRight - const Offset(20, 0));
      await tester.pump();
      expect(
        tester.widget<UtxoChartBubble>(find.byType(UtxoChartBubble)).text,
        t.utxo_overview_screen.tag_bubble_with_count(name: expected, count: 1),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
}
