import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'hodl_c_board_test.dart' show CBoardData, CBoardVm, cKey, openCBoard, tapC;

void main() {
  final back = find.byKey(const Key('hodl-back'));

  testWidgets('the header fits the four reference chips and the animated alert stops at the health card', (
    tester,
  ) async {
    await openCBoard(tester, reduced: false);
    expect(tester.getRect(cKey('wallet-all')).width, lessThan(155));
    expect(tester.getRect(cKey('wallet-3')).right, lessThanOrEqualTo(390));
    final start = tester.getTopLeft(cKey('health')).dy;
    await tester.tap(cKey('coconut'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    final halfway = tester.getTopLeft(cKey('health')).dy;
    expect(halfway, lessThan(start));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getTopLeft(cKey('health')).dy, lessThan(halfway));
    expect(tester.getTopLeft(cKey('health')).dy, greaterThanOrEqualTo(tester.getBottomLeft(cKey('wallet-all')).dy));
    await tester.tap(find.byKey(const ValueKey('c-health-header')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('c-health-action-0')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('the alert reveals checks outside a single-wallet filter before scrolling', (tester) async {
    final mark = sha256.convert(utf8.encode('wallet1'));
    final vm = await openCBoard(
      tester,
      prefs: {
        'hodl.board.v1.marks': ['$mark:checked'],
      },
    );
    await tapC(tester, cKey('wallet-1'));
    expect(find.byKey(const ValueKey('c-health-clear')), findsOneWidget);
    expect(find.descendant(of: cKey('coconut'), matching: find.text('!')), findsOneWidget);
    await tapC(tester, cKey('coconut'));
    expect(vm.walletIds, isNull);
    expect(find.byKey(const ValueKey('c-health-header')).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('single-wallet pockets, address estimate, and board editing keep their scope', (tester) async {
    final vm = await openCBoard(tester);
    await tapC(tester, cKey('wallet-1'));
    expect(find.text(t.hodl_c.where), findsNothing);
    await tapC(tester, cKey('rank'));
    expect(find.textContaining('0.25 BTC'), findsOneWidget);
    await tapC(tester, find.text(t.hodl_c.manual));
    await tester.enterText(find.byType(TextFormField), '0.42');
    await tester.pumpAndSettle();
    expect(find.textContaining('3%'), findsOneWidget);
    await tapC(tester, back);
    await tapC(tester, cKey('pocket-card'));
    expect(find.text('0.25'), findsWidgets);
    expect(find.text('0.12'), findsNothing);
    expect(find.text('0.05'), findsNothing);
    await tapC(tester, back);
    await tapC(tester, cKey('edit'));
    await tapC(tester, find.text(t.hodl_c.styles[2]));
    await tester.enterText(find.byType(TextFormField), '테스트');
    await tapC(tester, find.text(t.hodl_board.save));
    expect(vm.walletIds, [1]);
    expect(cKey('calendar'), findsNothing);
    expect(tester.getTopLeft(cKey('pocket-card')).dy, lessThan(tester.getTopLeft(cKey('report')).dy));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('hodl.board.v1.nickname'), '테스트');
    expect(prefs.getInt('hodl.board.v1.c.order'), 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('report uses calendar months and selecting a day filters the confirmed transactions', (tester) async {
    await openCBoard(tester, brightness: Brightness.dark);
    await tapC(tester, cKey('report'));
    expect(find.text('0.0065 BTC'), findsOneWidget);
    expect(find.text('-0.004495 BTC'), findsOneWidget);
    expect(find.text('-0.000005 BTC'), findsOneWidget);
    expect(find.text('0.42 BTC'), findsOneWidget);
    await tapC(tester, cKey('previous'));
    expect(find.text('0.05 BTC'), findsOneWidget);
    await tapC(tester, cKey('next'));
    await tapC(tester, find.text(t.hodl_board.transactions));
    await tapC(tester, cKey('day-29'));
    expect(find.text('+0.0065 BTC'), findsOneWidget);
    expect(find.text('-0.0045 BTC'), findsNothing);
    await tapC(tester, cKey('day-23'));
    expect(find.text('+0.0065 BTC'), findsNothing);
    expect(find.text('-0.0045 BTC'), findsOneWidget);
    await tapC(tester, back);
    expect(cKey('print'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tree retains its stage after spending and recalculates for an edited goal', (tester) async {
    final data = CBoardData();
    data.targets[1] = 60000000;
    await openCBoard(tester, vm: CBoardVm(data: data));
    final palm = t.hodl_c.growth(name: t.hodl_c.stages[3]);
    expect(find.text(palm), findsOneWidget);
    data.balances[1] = 0;
    data.refresh();
    await tester.pumpAndSettle();
    expect(find.text(palm), findsOneWidget);
    await tapC(tester, cKey('goal'));
    await tapC(tester, cKey('set-goal'));
    await tester.enterText(find.byType(TextFormField), '1');
    await tester.pumpAndSettle();
    await tapC(tester, find.text(t.hodl_board.goal_detail.save));
    expect(find.text(t.hodl_c.growth(name: t.hodl_c.stages[1])), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  for (final locale in AppLocale.values) {
    testWidgets('narrow board has no layout errors in ${locale.languageCode}', (tester) async {
      await openCBoard(tester, size: const Size(320, 670), locale: locale);
      expect(tester.takeException(), isNull);
      await tapC(tester, cKey('coconut'));
      await tapC(tester, find.byKey(const ValueKey('c-health-header')));
      expect(tester.takeException(), isNull);
      await tapC(tester, back);
      await tapC(tester, cKey('pocket-card'));
      expect(tester.takeException(), isNull);
    });
  }
}
