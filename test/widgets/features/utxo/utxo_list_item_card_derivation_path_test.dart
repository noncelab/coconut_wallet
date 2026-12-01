import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/utxo/utxo_tag.dart';
import 'package:coconut_wallet/widgets/features/utxo/card/utxo_list_item_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _derivationPathKey = ValueKey('utxo_list_item_card_derivation_path');
const _address = 'bcrt1qpublicfixture';

UtxoState _utxo(String derivationPath, {List<UtxoTag>? tags, UtxoStatus status = UtxoStatus.unspent}) => UtxoState(
  transactionHash: derivationPath.hashCode.toRadixString(16).padLeft(64, '0'),
  index: 0,
  amount: 50000,
  derivationPath: derivationPath,
  blockHeight: 1,
  to: _address,
  timestamp: DateTime(2026, 1, 1),
  tags: tags,
  status: status,
);

void main() {
  setUpAll(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  Future<void> pump(WidgetTester tester, UtxoState utxo) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCoconutThemeData(),
        home: Scaffold(body: UtxoListItemCard(utxo: utxo, onPressed: () {}, currentUnit: BitcoinUnit.btc)),
      ),
    );
    await tester.pumpAndSettle();
  }

  // 카드 안의 칩 글자를 화면에 놓인 순서대로 읽는다.
  List<String> chipLabels(WidgetTester tester) =>
      tester
          .widgetList<CoconutChip>(
            find.descendant(of: find.byType(UtxoListItemCard), matching: find.byType(CoconutChip)),
          )
          .map((chip) => chip.label)
          .toList();

  String derivationPathText(WidgetTester tester) => tester.widget<Text>(find.byKey(_derivationPathKey)).data!;

  testWidgets('UTXO 카드의 주소 바로 아래에 파생 경로가 보인다', (tester) async {
    await pump(tester, _utxo("m/84'/1'/0'/0/12"));

    expect(derivationPathText(tester), "m/84'/1'/0'/0/12");
    // 파생 경로는 주소보다 아래에 놓인다.
    expect(
      tester.getTopLeft(find.byKey(_derivationPathKey)).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.text(_address)).dy),
    );
    // 잔돈도 태그도 없으면 칩은 없다.
    expect(chipLabels(tester), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('잔돈 UTXO 카드는 잔돈 경로를 보여 주고 칩은 잔돈, 태그 순서 그대로다', (tester) async {
    const tags = [
      UtxoTag(id: 'tag-1', walletId: 1, name: '거래소', colorIndex: 2),
      UtxoTag(id: 'tag-2', walletId: 1, name: '저축', colorIndex: 4),
    ];
    await pump(tester, _utxo("m/84'/1'/0'/1/3", tags: tags));

    expect(derivationPathText(tester), "m/84'/1'/0'/1/3");
    expect(chipLabels(tester), [t.change, '#거래소', '#저축']);
    // 칩 줄은 파생 경로보다 아래에 놓인다.
    expect(
      tester.getTopLeft(find.byType(CoconutChip).first).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.byKey(_derivationPathKey)).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('잠긴 UTXO 카드에도 파생 경로가 보인다', (tester) async {
    await pump(tester, _utxo("m/84'/1'/0'/0/40", status: UtxoStatus.locked));

    expect(derivationPathText(tester), "m/84'/1'/0'/0/40");
    expect(tester.takeException(), isNull);
  });

  testWidgets('다중 서명 지갑의 긴 경로도 자르지 않고 다 보인다', (tester) async {
    await pump(tester, _utxo("m/48'/1'/0'/2'/0/1234"));

    expect(derivationPathText(tester), "m/48'/1'/0'/2'/0/1234");
    final text = tester.widget<Text>(find.byKey(_derivationPathKey));
    expect(text.maxLines, isNull);
    expect(text.overflow, isNull);
    expect(tester.takeException(), isNull);
  });
}
