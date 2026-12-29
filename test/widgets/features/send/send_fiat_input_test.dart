import 'dart:convert';
import 'dart:ui' show SemanticsAction;

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/constants/consensus_constants.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/screens/send/hot_wallet_passphrase_input_sheet.dart';
import 'package:coconut_wallet/screens/send/send_confirm_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/web_socket_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_pulldown_menu.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_swap_line.dart';
import 'package:coconut_wallet/widgets/common/buttons/coconut_icon_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/features/send/send_amount_header.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../fixtures/analytics_sink.dart';
import '../../../fixtures/fiat_quote_providers.dart';
import '../../../fixtures/receive_amount_app.dart';
import '../../../fixtures/send_fiat_amount_app.dart';

Finder get _amount => find.byWidgetPredicate((w) => w is TextField && w.showCursor == false);
TextEditingController _controller(WidgetTester t) => t.widget<TextField>(_amount).controller!;
Finder get _line => find.byType(FiatSwapLine);
Finder get _button => find.byType(FiatSwapButton).hitTestable();
Finder get _addressField => find.byWidgetPredicate((w) => w is EditableText && w.keyboardType == TextInputType.text);
Finder get _draftMenuButton => find.byType(CoconutAppBarActionButton).last;

Sink _analyticsSink() {
  PackageInfo.setMockInitialValues(
    appName: 'qa',
    packageName: 'qa',
    version: '1',
    buildNumber: '1',
    buildSignature: '',
  );
  return Sink();
}

Future<CoconutPulldownMenuItem> _openDraftMenu(WidgetTester tester, String title) async {
  await tester.tap(_draftMenuButton);
  await pumpSendTransition(tester);
  return tester
      .widget<CoconutPulldownMenu>(find.byType(CoconutPulldownMenu))
      .entries
      .whereType<CoconutPulldownMenuItem>()
      .singleWhere((item) => item.title == title);
}

Future<void> _swap(WidgetTester tester) async {
  await tester.tap(_button);
  await pumpSendTransition(tester);
}

Future<void> _closeKeyboard(WidgetTester tester) async {
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await pumpSendTransition(tester);
}

Future<void> _edit(WidgetTester tester, String text) async {
  await tester.enterText(_amount, text);
  await tester.pump();
}

void main() {
  void sendTest(String name, WidgetTesterCallback body) => testWidgets(name, (tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    }
  });

  sendTest('with fiat input off the amount is bitcoin only, shown with its unit and no button or conversion', (
    tester,
  ) async {
    final app = SendFiatFixture(unit: BitcoinUnit.btc, preselected: false, fiatInput: false);
    await app.open(tester);
    await _edit(tester, '0.001');
    await pumpSendTransition(tester);
    expect(find.byType(FiatSwapButton), findsNothing);
    expect(_line, findsNothing);
    expect(tester.getSize(find.byType(PageView)).height, 226); // develop's height, with no room for the line
    final number = find.descendant(of: find.byType(PageView), matching: find.text('0.001'));
    final row = find.ancestor(of: number, matching: find.byType(Row)).first;
    expect(find.descendant(of: row, matching: find.text('BTC')), findsOneWidget);
    expect(app.vm(tester).isFiatMode, isFalse);
    expect(app.vm(tester).recipientList.single.amount, '0.001');
  });

  sendTest('one unit button stays anchored to the fading numbers and follows typing on the first frame', (
    tester,
  ) async {
    final app = SendFiatFixture(unit: BitcoinUnit.btc, preselected: false);
    await app.open(tester);
    await _edit(tester, '0.001');
    await pumpSendTransition(tester);
    final button = find.byType(FiatSwapButton);
    final chip = find.descendant(of: button, matching: find.byType(ShrinkAnimationButton));
    final number = find.descendant(of: find.byType(PageView), matching: find.text('0.001'));
    final before = tester.getTopLeft(button).dx;
    final state = tester.state(chip);
    final semantics = tester.getSemantics(find.bySemanticsLabel(t.swap_input_unit)).getSemanticsData();
    expect(semantics.value, 'BTC');
    expect(semantics.flagsCollection.isEnabled.toBoolOrNull(), isTrue);
    expect(semantics.hasAction(SemanticsAction.tap), isTrue);
    await tester.tapAt(tester.getCenter(find.text('≈ ₩ 145,000')));
    await tester.pump();
    expect(app.vm(tester).isFiatMode, isFalse);

    await tester.tap(find.descendant(of: button, matching: find.text('BTC')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(button, findsOneWidget);
    expect(tester.state(chip), same(state));
    expect(find.bySemanticsLabel(t.swap_input_unit), findsOneWidget);
    expect(find.descendant(of: button, matching: find.text('BTC')), findsOneWidget);
    expect(find.descendant(of: button, matching: find.text('KRW')), findsOneWidget);
    final during = tester.getTopLeft(button).dx;
    expect(tester.getTopRight(number).dx, closeTo(during, 0.01));
    expect(find.text('≈ ₩ 145,000'), findsOneWidget);
    expect(find.text('≈ 0.001 BTC'), findsOneWidget);
    await pumpSendTransition(tester);
    final after = tester.getTopLeft(button).dx;
    expect(during, greaterThan(before));
    expect(during, lessThan(after));
    expect(find.text('₩'), findsNothing);
    expect(tester.widget<TextField>(_amount).focusNode!.hasFocus, isTrue);

    await _edit(tester, '15000000');
    final firstFrame = tester.getRect(button);
    expect(firstFrame.left, greaterThan(after));
    final typed = find.descendant(of: find.byType(PageView), matching: find.text('15,000,000'));
    expect(
      (tester.getTopLeft(typed).dx + firstFrame.right) / 2,
      closeTo(tester.getCenter(find.byType(PageView)).dx, 0.01),
    );
    await pumpSendTransition(tester);
    expect(tester.getRect(button), firstFrame);
  });

  sendTest('the toolbar cycles the bitcoin unit while the input stays in KRW', (tester) async {
    final app = SendFiatFixture(unit: BitcoinUnit.btc, preselected: false);
    await app.open(tester);
    await _swap(tester);
    await _edit(tester, '150000');
    tester.view.viewInsets = FakeViewPadding(bottom: 240 * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await pumpSendTransition(tester);
    final toolbar = find.byKey(const ValueKey('send-keyboard-toolbar'));
    for (final unit in [BitcoinUnit.btc, BitcoinUnit.sats, BitcoinUnit.bip177]) {
      await tester.tap(find.descendant(of: toolbar, matching: find.text(unit.symbol)));
      await pumpSendTransition(tester);
      final next = unit.next;
      expect(app.vm(tester).currentUnit, next);
      expect(app.vm(tester).isFiatMode, isTrue);
      expect(_controller(tester).text, '150,000');
      expect(find.descendant(of: _button, matching: find.text('KRW')), findsOneWidget);
      if (!next.isBip177Unit) {
        expect(find.text(next.isBtcUnit ? '≈ 0.0010 3448 BTC' : '≈ 103,448 sats'), findsOneWidget);
      }
      expect(tester.widget<TextField>(_amount).focusNode!.hasFocus, isTrue);
    }
  });

  sendTest('₿ shows its button before a bitcoin amount and after a fiat amount', (tester) async {
    final app = SendFiatFixture(unit: BitcoinUnit.bip177, preselected: false);
    await app.open(tester);
    await _edit(tester, '100000');
    await pumpSendTransition(tester);
    final bitcoin = find.descendant(of: find.byType(PageView), matching: find.text('100,000'));
    final fiat = find.descendant(of: find.byType(PageView), matching: find.text('145,000'));
    final node = find.semantics.byLabel(t.swap_input_unit);
    final id = node.evaluate().single.id;
    for (final toFiat in [false, true, false]) {
      if (toFiat != app.vm(tester).isFiatMode) {
        await tester.tap(_button);
        await tester.pump();
        // A screen reader stays on the one unit button while it moves sides.
        expect(node.evaluate().single.id, id);
        // The moving button shows its new label at once. Only the side fading out keeps the old one.
        await tester.pump(const Duration(milliseconds: 150));
        final oldLabel = find.text(toFiat ? '₿' : 'KRW');
        expect(find.descendant(of: find.byType(FiatSwapButton), matching: oldLabel), findsOneWidget);
        await pumpSendTransition(tester);
      }
      expect(node.evaluate().single.id, id);
      expect(find.byType(FiatSwapButton), findsOneWidget);
      expect(find.descendant(of: _button, matching: find.text(toFiat ? 'KRW' : '₿')), findsOneWidget);
      final buttonX = tester.getCenter(_button).dx;
      final amountX = tester.getCenter(toFiat ? fiat : bitcoin).dx;
      expect(buttonX < amountX, !toFiat);
    }
  });

  sendTest('₿ keeps keyboard focus on the unit button while it moves sides', (tester) async {
    final app = SendFiatFixture(unit: BitcoinUnit.bip177, preselected: false);
    await app.open(tester);
    await _edit(tester, '100000');
    await pumpSendTransition(tester);
    final node = Focus.of(tester.element(find.descendant(of: _button, matching: find.text('₿'))));
    node.requestFocus();
    await tester.pump();
    for (final toFiat in [true, false]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await pumpSendTransition(tester);
      expect(node.hasPrimaryFocus, isTrue);
      expect(app.vm(tester).isFiatMode, toFiat);
    }
  });

  sendTest('the incoming fiat amount rises into place like the conversion line', (tester) async {
    final app = SendFiatFixture(unit: BitcoinUnit.btc, preselected: false);
    await app.open(tester);
    await _edit(tester, '0.001');
    await tester.tap(_button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    final incoming = find.descendant(of: find.byType(PageView), matching: find.text('145,000'));
    final during = tester.getTopLeft(incoming).dy;
    await pumpSendTransition(tester);
    expect(during, greaterThan(tester.getTopLeft(incoming).dy));
  });

  sendTest('a toolbar unit change switches the button label on the same frame as the number', (tester) async {
    final app = SendFiatFixture(unit: BitcoinUnit.btc, preselected: false);
    await app.open(tester);
    await _edit(tester, '0.001');
    tester.view.viewInsets = FakeViewPadding(bottom: 240 * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await pumpSendTransition(tester);
    final toolbar = find.byKey(const ValueKey('send-keyboard-toolbar'));
    await tester.tap(find.descendant(of: toolbar, matching: find.text(BitcoinUnit.btc.symbol)));
    await tester.pump();
    expect(find.descendant(of: find.byType(PageView), matching: find.text('100,000')), findsOneWidget);
    expect(find.descendant(of: _button, matching: find.text(BitcoinUnit.sats.symbol)), findsOneWidget);
    expect(find.descendant(of: _button, matching: find.text(BitcoinUnit.btc.symbol)), findsNothing);
    await pumpSendTransition(tester);
  });

  sendTest('P2P prefill, fiat typing and a draft round trip preserve integer sats and unit', (tester) async {
    final app = SendFiatFixture(unit: BitcoinUnit.btc, initialSatsFromP2P: 99, preselected: false);
    await app.open(tester);
    final vm = app.vm(tester);
    expect(tester.widget<FiatSwapLine>(_line).fiatMode, isFalse);
    expect(vm.recipientList.single.amount, '0.00000099');
    await _swap(tester);
    await _edit(tester, '150000');
    await _closeKeyboard(tester);
    expect(tester.widget<FiatSwapLine>(_line).fiatMode, isTrue);
    expect(_controller(tester).text, '150,000');
    vm.setAddressText(app.address(), 0);
    vm.setFeeRateText('1');
    vm.validateAllFieldsOnFocusLost();
    final draft = await vm.saveNewDraft();
    final stored = app.manager.realm.find<RealmTransactionDraft>(draft.id)!;
    final recipient = jsonDecode(stored.recipientJsons.single) as Map<String, dynamic>;
    expect(recipient, {'address': app.address(), 'amount': 103448});
    expect(recipient['amount'], isA<int>());
    expect(stored.bitcoinUnit, BitcoinUnit.btc.symbol);
    await _edit(tester, '290000');
    vm.loadTransactionDraft(draft.id);
    await pumpSendTransition(tester);
    expect(tester.widget<FiatSwapLine>(_line).fiatMode, isFalse);
    expect(_controller(tester).text, '0.00103448');
    expect(vm.recipientMap, {app.address(): 103448});
    expect(vm.canGoNext, isTrue);
  });

  sendTest('a BIP21 paste preserves the fiat edit until it supplies a parsed amount', (tester) async {
    final app = SendFiatFixture(unit: BitcoinUnit.btc);
    await app.open(tester);
    await _swap(tester);
    await _edit(tester, '150000');
    final fiatText = _controller(tester).text;
    for (final (query, fiat) in [('', true), ('?amount=abc', true), ('?amount=0.00000099', false)]) {
      await tester.enterText(_addressField, 'bitcoin:${app.address()}$query');
      await _closeKeyboard(tester);
      expect(tester.widget<FiatSwapLine>(_line).fiatMode, fiat);
      expect(app.vm(tester).recipientList.single.amount, fiat ? '0.00103448' : '0.00000099');
      if (fiat) expect(_controller(tester).text, fiatText);
    }
  });

  for (final hot in [false, true]) {
    sendTest('an out-of-range BIP21 amount clears the previous sats and blocks ${hot ? "Sign" : "Next"}', (
      tester,
    ) async {
      final app = SendFiatFixture(unit: BitcoinUnit.btc, hotWallet: hot);
      await app.open(tester);
      final vm = app.vm(tester);
      vm.setFeeRateText('1');
      await tester.enterText(_addressField, app.address());
      await _closeKeyboard(tester);
      for (final (query, sendMax) in [('amount=-0.001', false), ('amount=21000000.00000001', true)]) {
        await _swap(tester);
        await _edit(tester, '150000');
        await _closeKeyboard(tester);
        expect(vm.canGoNext, isTrue);
        if (sendMax) {
          await tester.tap(find.text(t.send_screen.input_maximum_amount).hitTestable());
          await pumpSendTransition(tester);
          expect(vm.isMaxMode, isTrue);
        }
        await tester.enterText(_addressField, 'bitcoin:${app.address()}?$query');
        await _closeKeyboard(tester);
        expect(vm.recipientList.single.amount, isEmpty, reason: query);
        expect(_controller(tester).text, isEmpty);
        expect(tester.widget<FixedBottomButton>(find.byType(FixedBottomButton)).isActive, isFalse);
        await tester.tap(find.text(hot ? t.sign : t.next));
        expect(vm.prepareToSend(), isFalse);
        expect(app.sendInfo.transaction, isNull);
        await _edit(tester, '0.002');
        await _closeKeyboard(tester);
        expect(vm.canGoNext, isTrue);
      }
    });
  }

  for (final invalid in [-100000, kMaxSupplySats + 1]) {
    sendTest('a draft with amount $invalid clears and blocks its recipient until edited', (tester) async {
      final app = SendFiatFixture(unit: BitcoinUnit.btc, preselected: false);
      await app.open(tester);
      final vm = app.vm(tester);
      vm.setAddressText(app.address(), 0);
      vm.setFeeRateText('1');
      vm.setAmountText(100000, 0);
      final draft = await vm.saveNewDraft();
      final stored = app.manager.realm.find<RealmTransactionDraft>(draft.id)!;
      for (final max in [false, true]) {
        app.manager.realm.write(() {
          stored.recipientJsons[0] = jsonEncode({'address': app.address(), 'amount': invalid});
          stored.isMaxMode = max;
        });
        vm.loadTransactionDraft(draft.id);
        await pumpSendTransition(tester);
        expect(vm.recipientList.single.amount, isEmpty);
        expect(_controller(tester).text, isEmpty);
        expect(vm.prepareToSend(), isFalse);
        expect(app.sendInfo.transaction, isNull);
        await _edit(tester, '0.002');
        await _closeKeyboard(tester);
        expect(vm.canGoNext, isTrue);
      }
    });
  }

  for (final (unit, invalid) in [(BitcoinUnit.btc, -100000), (BitcoinUnit.sats, kMaxSupplySats + 1)]) {
    sendTest('invalid ${unit.name} P2P prefill is cleared before formatting', (tester) async {
      final app = SendFiatFixture(unit: unit, initialSatsFromP2P: invalid);
      await app.open(tester);
      final vm = app.vm(tester);
      vm.setAddressText(app.address(), 0);
      vm.setFeeRateText('1');
      vm.validateAllFieldsOnFocusLost();
      expect(vm.recipientList.single.amount, isEmpty);
      expect(vm.amountInputsValid, isFalse);
      expect(vm.prepareToSend(), isFalse);
      expect(app.sendInfo.transaction, isNull);
      vm.setAmountText(kMaxSupplySats, 0);
      expect(vm.amountInputsValid, isTrue);
      expect(vm.recipientList.single.amount, unit.isBasedOnSatoshi ? '$kMaxSupplySats' : '21000000');
    });
  }

  for (final offline in [false, true]) {
    sendTest('draft save and update preserve fixed sats while ${offline ? "offline" : "stale"}', (tester) async {
      final app = SendFiatFixture(preselected: false);
      await app.open(tester);
      final vm = app.vm(tester);
      await tester.enterText(_addressField, app.address());
      await _closeKeyboard(tester);
      vm.setFeeRateText('1');
      await _swap(tester);
      await _edit(tester, '150000');
      await _closeKeyboard(tester);
      if (offline) {
        app.connectivity.setOnline(false);
      } else {
        app.prices.publish(145000000, isStale: true);
      }
      expect(vm.canGoNext, isFalse);
      for (final title in [t.transaction_draft.save, t.transaction_draft.update]) {
        expect((await _openDraftMenu(tester, title)).isDisabled, isFalse);
        await tester.tap(find.text(title).hitTestable());
        await pumpSendTransition(tester);
        final stored = app.manager.realm.all<RealmTransactionDraft>().single;
        expect(jsonDecode(stored.recipientJsons.single), {'address': app.address(), 'amount': 103448});
        expect(stored.bitcoinUnit, BitcoinUnit.sats.symbol);
        await tester.tap(find.text(t.transaction_draft.dialog.cancel));
        await pumpSendTransition(tester);
      }

      await _edit(tester, '290000');
      await _closeKeyboard(tester);
      expect(vm.recipientList.single.amount, isEmpty);
      expect((await _openDraftMenu(tester, t.transaction_draft.update)).isDisabled, isTrue);
      await tester.tap(_draftMenuButton);
      await pumpSendTransition(tester);
      app.connectivity.setOnline(true);
      app.prices.publish(145000000);
      await _edit(tester, '0');
      await _closeKeyboard(tester);
      expect((await _openDraftMenu(tester, t.transaction_draft.update)).isDisabled, isTrue);
    });
  }

  sendTest('a new draft is disabled for a pending fiat edit', (tester) async {
    final app = SendFiatFixture();
    await app.open(tester);
    final vm = app.vm(tester);
    vm.setAddressText(app.address(), 0);
    vm.setFeeRateText('1');
    await _swap(tester);
    app.prices.publish(null);
    await _edit(tester, '150000');
    await _closeKeyboard(tester);
    expect((await _openDraftMenu(tester, t.transaction_draft.save)).isDisabled, isTrue);
  });

  sendTest('draft writes revalidate address, UTXOs, amount and fee while saving fixed sats', (tester) async {
    final app = SendFiatFixture();
    await app.open(tester);
    final vm = app.vm(tester);
    vm.setAddressText(app.address(), 0);
    vm.setFeeRateText('1');
    vm.setAmountText(103448, 0);
    final draft = await vm.saveNewDraft();
    final stored = app.manager.realm.find<RealmTransactionDraft>(draft.id)!;
    Future<void> expectBlocked() async {
      expect(vm.canSaveDraft, isFalse);
      await expectLater(vm.saveNewDraft(), throwsStateError);
      await expectLater(vm.updateDraft(), throwsStateError);
      expect(app.manager.realm.all<RealmTransactionDraft>(), hasLength(1));
      expect(jsonDecode(stored.recipientJsons.single), {'address': app.address(), 'amount': 103448});
    }

    vm.setAddressText('invalid', 0);
    vm.validateAllFieldsOnFocusLost();
    await expectBlocked();
    vm.setAddressText(app.address(), 0);
    vm.validateAllFieldsOnFocusLost();
    final selected = vm.selectedUtxoList.toList();
    vm.setSelectedUtxoList([]);
    await expectBlocked();
    vm.setSelectedUtxoList(selected);
    vm.setAmountText(0, 0);
    await expectBlocked();
    vm.setAmountText(103448, 0);
    vm.setFeeRateText('0');
    await expectBlocked();
    vm.setFeeRateText('1');
    expect(vm.canSaveDraft, isTrue);
  });

  for (final unit in [BitcoinUnit.sats, BitcoinUnit.bip177]) {
    for (final locale in [AppLocale.ko, AppLocale.de]) {
      sendTest('${locale.name} ${unit.name} rejects a multi-character replacement of a selected digit', (tester) async {
        final app = SendFiatFixture(unit: unit, locale: locale);
        await app.open(tester);
        await _edit(tester, '1234');
        const selected = TextEditingValue(text: '1234', selection: TextSelection(baseOffset: 1, extentOffset: 2));
        tester.testTextInput.updateEditingValue(selected);
        await tester.pump();
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(text: '1..34', selection: TextSelection.collapsed(offset: 3)),
        );
        await tester.pump();
        expect(_controller(tester).value, selected);
        expect(app.vm(tester).recipientList.single.amount, '1234');
      });
    }

    sendTest('${unit.name} keeps the field and amount in sync through a leading zero and backspace', (tester) async {
      final app = SendFiatFixture(unit: unit);
      await app.open(tester);
      await tester.showKeyboard(_amount);
      Future<void> input(String value) async {
        tester.testTextInput.updateEditingValue(
          TextEditingValue(text: value, selection: TextSelection.collapsed(offset: value.length)),
        );
        await tester.pump();
      }

      for (final digit in ['0', '5']) {
        await input(_controller(tester).text + digit);
        expect(_controller(tester).text, digit);
        expect(app.vm(tester).recipientList.single.amount, digit);
      }
      final text = _controller(tester).text;
      await input(text.substring(0, text.length - 1));
      expect(_controller(tester).text, isEmpty);
      expect(app.vm(tester).recipientList.single.amount, isEmpty);
    });
  }

  sendTest('blurring German USD 12, drops the separator and keeps the original sats', (tester) async {
    final app = SendFiatFixture(
      fiat: FiatCode.USD,
      prices: QuotePrices(fiat: FiatCode.USD, price: 100000),
      locale: AppLocale.de,
    );
    await app.open(tester);
    await _swap(tester);
    await _edit(tester, '12,');
    expect(_controller(tester).text, '12,');
    expect(app.vm(tester).recipientList.single.amount, '12000');
    app.prices.publish(200000);
    await _closeKeyboard(tester);
    expect(_controller(tester).text, '12');
    expect(app.vm(tester).recipientList.single.amount, '12000');
  });

  sendTest('swapping from recipient two preserves both amounts and send-max is read only', (tester) async {
    final app = SendFiatFixture();
    await app.open(tester);
    final vm = app.vm(tester);
    await _swap(tester);
    await _edit(tester, '150000');
    await _closeKeyboard(tester);
    final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
    pages.jumpToPage(1);
    await tester.pump();
    await tester.tap(find.text(t.send_screen.add_recipient));
    await tester.pump();
    await _edit(tester, '290000');
    await _closeKeyboard(tester);
    await _swap(tester);
    expect(vm.recipientList.map((r) => r.amount), ['103448', '200000']);
    await _swap(tester);
    pages.jumpToPage(0);
    await pumpSendTransition(tester);
    expect(_controller(tester).text, '150,000');
    pages.jumpToPage(1);
    await pumpSendTransition(tester);
    expect(_controller(tester).text, '290,000');
    vm.setAddressText(app.address(5), 0);
    vm.setAddressText(app.address(6), 1);
    vm.setFeeRateText('1');
    vm.validateAllFieldsOnFocusLost();
    app.prices.publish(200000000);
    expect(vm.amountSumText, BitcoinUnit.sats.displayBitcoinAmount(303448, withUnit: true));
    expect(vm.prepareToSend(), isTrue);
    expect(app.sendInfo.getRecipientMap(), {app.address(5): 103448, app.address(6): 200000});
    await pumpSendTransition(tester);
    expect((vm.isFiatMode, _controller(tester).text), (true, '290,000'));
    await tester.tap(find.text(t.send_screen.input_maximum_amount).hitTestable());
    await pumpSendTransition(tester);
    expect(vm.isMaxMode, isTrue);
    expect(tester.widget<FiatSwapLine>(_line).fiatMode, isFalse);
    expect(find.bySemanticsLabel(t.swap_input_unit).hitTestable(), findsNothing);
    expect(_button, findsNothing);
    // Without the unit button the read-only amount still names its unit.
    expect(find.descendant(of: find.byType(PageView), matching: find.text(vm.currentUnit.symbol)), findsOneWidget);
    final maxAmount = vm.recipientList.last.amount;
    pages.jumpToPage(0);
    await pumpSendTransition(tester);
    await _swap(tester);
    pages.jumpToPage(1);
    await pumpSendTransition(tester);
    expect(tester.widget<FiatSwapLine>(_line).fiatMode, isFalse);
    expect(vm.recipientList.last.amount, maxAmount);
  });

  for (final hot in [false, true]) {
    for (final offline in [false, true]) {
      sendTest('${hot ? "Sign" : "Next"} rechecks ${offline ? "disconnect" : "90 s expiry"} at the tap', (
        tester,
      ) async {
        var now = DateTime.utc(2026);
        final connection = QuoteConnectivity()..isInternetOn = false;
        final prices = PriceProvider(connection, AmountPreferences(FiatCode.KRW, BitcoinUnit.sats), now: () => now);
        addTearDown(prices.dispose);
        connection.isInternetOn = true;
        prices.updatePriceForFiat(FiatCode.KRW, UpbitResponse(tradePrice: 145000000));
        final app = SendFiatFixture(hotWallet: hot, priceOverride: prices, connectivity: connection);
        await app.open(tester);
        final vm = app.vm(tester);
        vm.setFeeRateText('1');
        vm.setAddressText(app.address(), 0);
        await _swap(tester);
        now = now.add(PriceProvider.staleAfter);
        await _edit(tester, '150000');
        await _closeKeyboard(tester);
        final action = find.text(hot ? t.sign : t.next);
        expect(tester.widget<FixedBottomButton>(find.byType(FixedBottomButton)).isActive, isTrue);
        if (offline) {
          connection.isInternetOn = false;
        } else {
          now = now.add(const Duration(microseconds: 1));
        }
        await tester.tap(action);
        expect(app.sendInfo.transaction, isNull);
        await tester.pump(const Duration(seconds: 1));
        expect(tester.widget<FiatSwapLine>(_line).fiatMode, isTrue);
        expect(tester.widget<FixedBottomButton>(find.byType(FixedBottomButton)).isActive, isFalse);
        connection.isInternetOn = true;
        prices.updatePriceForFiat(FiatCode.KRW, UpbitResponse(tradePrice: 290000000));
        await pumpSendTransition(tester);
        await tester.tap(action);
        expect(vm.isFiatMode, isTrue);
        expect(app.sendInfo.transaction!.outputs.where((o) => o.isChangeOutput != true).single.amount, 103448);
        expect(app.pushes.contains(AppRouteNames.sendConfirm), !hot);
        if (hot) {
          await pumpUntilSigningShows(tester, find.byType(HotWalletPassphraseInputSheet));
          expect(find.byType(HotWalletPassphraseInputSheet), findsOneWidget);
        }
      });
    }
  }

  for (final hot in [false, true]) {
    sendTest('back from ${hot ? "signing" : "the confirm screen"} keeps the fiat input and its sats', (tester) async {
      final app = SendFiatFixture(hotWallet: hot);
      await app.open(tester);
      final vm = app.vm(tester);
      vm.setFeeRateText('1');
      vm.setAddressText(app.address(), 0);
      await _swap(tester);
      await _edit(tester, '150000');
      await _closeKeyboard(tester);
      final action = find.text(hot ? t.sign : t.next);
      final next = find.byType(hot ? HotWalletPassphraseInputSheet : SendConfirmScreen);
      await tester.tap(action);
      if (hot) {
        await pumpUntilSigningShows(tester, next);
      } else {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
      }
      expect(next, findsOneWidget);
      // The app bar back arrow and the sheet's close button both pop their route.
      Navigator.of(tester.element(next)).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(next, findsNothing);
      app.prices.publish(290000000);
      await pumpSendTransition(tester);
      expect(tester.widget<FiatSwapLine>(_line).fiatMode, isTrue);
      expect(_controller(tester).text, '150,000');
      expect(vm.recipientList.single.amount, '103448');
      await tester.tap(action);
      if (hot) {
        await pumpUntilSigningShows(tester, next);
      } else {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(app.pushes.where((name) => name == AppRouteNames.sendConfirm), hasLength(2));
      }
      expect(next, findsOneWidget);
      expect(app.sendInfo.getRecipientMap(), {app.address(): 103448});
    });
  }

  for (final hot in [false, true]) {
    for (final offline in [false, true]) {
      sendTest('back from ${hot ? "signing" : "the confirm screen"} after ${offline ? "a disconnect" : "90 s expiry"} '
          'goes on with the same sats, and a new amount waits for a fresh price', (tester) async {
        var now = DateTime.utc(2026);
        final connection = QuoteConnectivity()..isInternetOn = false;
        final prices = PriceProvider(connection, AmountPreferences(FiatCode.KRW, BitcoinUnit.sats), now: () => now);
        addTearDown(prices.dispose);
        connection.isInternetOn = true; // Without a notification, so no real price sockets open.
        prices.updatePriceForFiat(FiatCode.KRW, UpbitResponse(tradePrice: 145000000));
        final app = SendFiatFixture(hotWallet: hot, priceOverride: prices, connectivity: connection);
        await app.open(tester);
        final vm = app.vm(tester);
        vm.setFeeRateText('1');
        vm.setAddressText(app.address(), 0);
        await _swap(tester);
        await _edit(tester, '150000');
        await _closeKeyboard(tester);
        final action = find.text(hot ? t.sign : t.next);
        final next = find.byType(hot ? HotWalletPassphraseInputSheet : SendConfirmScreen);
        bool isActive() => tester.widget<FixedBottomButton>(find.byType(FixedBottomButton)).isActive;
        Future<void> priceGoesOut() async {
          if (offline) {
            connection.isInternetOn = false;
          } else {
            now = now.add(PriceProvider.staleAfter + const Duration(microseconds: 1));
          }
          await tester.pump(const Duration(seconds: 1));
        }

        Future<void> goAndComeBack() async {
          await tester.tap(action);
          if (hot) {
            await pumpUntilSigningShows(tester, next);
          } else {
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 600));
          }
          expect(next, findsOneWidget);
          await priceGoesOut();
          Navigator.of(tester.element(next)).pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 600));
          expect(next, findsNothing);
        }

        await goAndComeBack();
        expect(vm.readQuote(), isNull);
        expect((vm.isFiatMode, _controller(tester).text, isActive()), (true, '150,000', true));
        await goAndComeBack();
        expect(app.sendInfo.getRecipientMap(), {app.address(): 103448});

        connection.isInternetOn = true;
        prices.updatePriceForFiat(FiatCode.KRW, UpbitResponse(tradePrice: 145000000));
        await pumpSendTransition(tester);
        await _edit(tester, '160000');
        await _closeKeyboard(tester);
        expect(isActive(), isTrue);
        await priceGoesOut();
        expect(isActive(), isFalse);
        expect(vm.prepareToSend(), isFalse);
      });
    }
  }

  sendTest('taps on the hidden button and conversion keep the amount keyboard closed during hot-wallet signing', (
    tester,
  ) async {
    final sink = _analyticsSink();
    final app = SendFiatFixture(
      hotWallet: true,
      enterPassphraseWhenSigning: false,
      preselected: false,
      analytics: AnalyticsService(sink, false),
    );
    await app.open(tester);
    final vm = app.vm(tester);
    await _swap(tester);
    await _edit(tester, '150000');
    await _closeKeyboard(tester);
    await _swap(tester);
    vm.setAddressText(app.address(), 0);
    vm.setFeeRateText('1');
    vm.validateAllFieldsOnFocusLost();
    await pumpSendTransition(tester);
    final swaps = sink.calls.where((call) => call.namedArguments[#name] == 'amount_input_unit_swapped');
    expect((vm.isFiatMode, swaps.length), (false, 2));
    final amountBeforeSigning = vm.recipientList.single.amount;
    final line = find.byType(FiatSwapLine);
    final button = find.byType(FiatSwapButton);
    final centre = tester.getCenter(button.hitTestable());
    final nearBottom = Offset(centre.dx, tester.getRect(line).bottom - 2);
    await tester.tap(find.text(t.sign));
    final header = find.byType(SendAmountHeader);
    await pumpUntilSigningShows(tester, header);
    await pumpSendTransition(tester);
    expect(header, findsOneWidget);
    expect(tester.getCenter(button), centre);
    expect((vm.isFiatMode, swaps.length), (false, 2));
    final amountFocus = tester.widget<TextField>(_amount).focusNode!;
    expect(amountFocus.hasFocus, isFalse);
    for (final point in [centre, nearBottom]) {
      tester.testTextInput.log.clear();
      await tester.tapAt(point);
      await pumpSendTransition(tester);
      final inputCalls = tester.testTextInput.log.map((call) => call.method);
      expect(amountFocus.hasFocus, isFalse, reason: 'Tap at $point sent $inputCalls');
      expect(inputCalls, isNot(contains('TextInput.show')));
      expect((vm.isFiatMode, swaps.length), (false, 2));
      expect(vm.recipientList.single.amount, amountBeforeSigning);
    }
  });

  sendTest('enabled and refused swaps preserve focus, and only successful button taps log', (tester) async {
    NetworkType.setNetworkType(NetworkType.regtest);
    final sink = _analyticsSink();
    final app = SendFiatFixture(analytics: AnalyticsService(sink, false));
    await app.open(tester);
    bool focused() => tester.widget<TextField>(_amount).focusNode!.hasFocus;
    expect(focused(), isFalse);
    await _swap(tester);
    expect(focused(), isFalse);
    await _edit(tester, '150000');
    tester.view.viewInsets = FakeViewPadding(bottom: 240 * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    await _swap(tester);
    expect(focused(), isTrue);
    await _swap(tester);
    expect(tester.widget<FiatSwapLine>(_line).fiatMode, isTrue);
    app.connectivity.setOnline(false);
    await pumpSendTransition(tester);
    await _swap(tester);
    expect(tester.widget<FiatSwapLine>(_line).fiatMode, isFalse);
    expect(focused(), isTrue);
    final disabled = tester.getSemantics(find.bySemanticsLabel(t.swap_input_unit)).getSemanticsData();
    expect(disabled.flagsCollection.isEnabled.toBoolOrNull(), isFalse);
    expect(disabled.hasAction(SemanticsAction.tap), isFalse);
    await _swap(tester);
    await tester.tapAt(tester.getCenter(find.text(t.utility.p2p_calculator.offline_price_unavailable)));
    await tester.pump();
    expect(focused(), isTrue);
    expect(tester.widget<FiatSwapLine>(_line).fiatMode, isFalse);
    app.connectivity.setOnline(true);
    await pumpSendTransition(tester);
    await _swap(tester);
    await _closeKeyboard(tester);
    tester.view.resetViewInsets();
    await tester.pump();
    await tester.tap(find.text(t.send_screen.input_maximum_amount));
    await pumpSendTransition(tester);
    final events = sink.calls.where((call) => call.namedArguments[#name] == 'amount_input_unit_swapped');
    expect(events.map((call) => call.namedArguments[#parameters]), [
      for (final mode in ['fiat', 'bitcoin', 'fiat', 'bitcoin', 'fiat']) {'source': 'send', 'input_mode': mode},
    ]);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final (unit, fiat, decimal) in [
      (BitcoinUnit.btc, FiatCode.KRW, true),
      (BitcoinUnit.sats, FiatCode.KRW, false),
      (BitcoinUnit.sats, FiatCode.USD, true),
      (BitcoinUnit.bip177, FiatCode.USD, true),
    ]) {
      sendTest('${platform.name} ${unit.name}/${fiat.code} keeps its keyboard and ignores integer separators', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          final app = SendFiatFixture(unit: unit, fiat: fiat, locale: AppLocale.de);
          await app.open(tester);
          await _edit(tester, '12');
          expect(find.descendant(of: _button, matching: find.text(unit.symbol)), findsOneWidget);
          expect(find.descendant(of: find.byType(PageView), matching: find.text(unit.symbol)), findsOneWidget);
          final channel = tester.testTextInput;
          expect(channel.setClientArgs!['inputType']['decimal'], decimal);
          Future<void> checkKeys() async {
            final before = _controller(tester).value;
            final fixed = app.vm(tester).recipientList.single.amount;
            for (final key in ['.', ',']) {
              channel.updateEditingValue(
                TextEditingValue(
                  text: '${before.text}$key',
                  selection: TextSelection.collapsed(offset: before.text.length + 1),
                ),
              );
              await tester.pump();
              expect(_controller(tester).value, before);
              expect(app.vm(tester).recipientList.single.amount, fixed);
            }
          }

          if (unit.isBasedOnSatoshi) await checkKeys();
          final previousClients = channel.log.where((m) => m.method == 'TextInput.setClient').length;
          await _swap(tester);
          expect(find.descendant(of: _button, matching: find.text(fiat.code)), findsOneWidget);
          expect(find.text(fiat.symbol), findsNothing);
          expect(channel.setClientArgs!['inputType']['decimal'], decimal);
          expect(channel.log.where((m) => m.method == 'TextInput.setClient'), hasLength(previousClients));
          if (fiat == FiatCode.KRW) {
            await _edit(tester, '12');
            await checkKeys();
          }
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }
  }

  for (final locale in [AppLocale.de, AppLocale.es]) {
    sendTest('${locale.name} USD cents and grouping survive focus changes', (tester) async {
      final app = SendFiatFixture(
        fiat: FiatCode.USD,
        prices: QuotePrices(fiat: FiatCode.USD, price: 100000),
        locale: locale,
      );
      await app.open(tester);
      await _swap(tester);
      await _edit(tester, '1.234,56');
      await _closeKeyboard(tester);
      expect(_controller(tester).text, '1.234,56');
      expect(app.vm(tester).recipientList.single.amount, '1234560');
      await _swap(tester);
      await _swap(tester);
      expect(_controller(tester).text, '1.234,56');
    });
  }

  sendTest('a pending edit after the keyboard closes resolves once and enables Next', (tester) async {
    final app = SendFiatFixture();
    await app.open(tester);
    final vm = app.vm(tester);
    vm.setAddressText(app.address(), 0);
    vm.setFeeRateText('1');
    await _swap(tester);
    await _edit(tester, '150000');
    app.prices.publish(145000000, isStale: true);
    await _edit(tester, '290000');
    await _closeKeyboard(tester);
    expect(vm.recipientList.single.amount, isEmpty);
    expect(vm.canGoNext, isFalse);
    app.prices.publish(145000000);
    await tester.pump();
    expect(vm.canGoNext, isTrue);
    app.prices.publish(100000000);
    await tester.pump();
    expect(vm.recipientMap, {app.address(): 200000});
    await tester.tap(find.text(t.next));
    expect(app.sendInfo.getRecipientMap(), {app.address(): 200000});
  });

  for (final unit in [BitcoinUnit.sats, BitcoinUnit.bip177]) {
    sendTest('a selected digit in ${unit.name} survives a decimal key from the USD keyboard', (tester) async {
      final app = SendFiatFixture(fiat: FiatCode.USD, unit: unit);
      await app.open(tester);
      await _edit(tester, '123');
      const selected = TextEditingValue(text: '123', selection: TextSelection(baseOffset: 1, extentOffset: 2));
      tester.testTextInput.updateEditingValue(selected);
      await tester.pump();
      for (final key in [',', '.']) {
        tester.testTextInput.updateEditingValue(
          TextEditingValue(text: '1${key}3', selection: const TextSelection.collapsed(offset: 2)),
        );
        await tester.pump();
        expect(_controller(tester).value, selected);
        expect(app.vm(tester).recipientList.single.amount, '123');
      }
    });
  }
  sendTest('the BTC field keeps a 0.001 P2P prefill editable after swapping twice', (tester) async {
    final app = SendFiatFixture(unit: BitcoinUnit.btc, initialSatsFromP2P: 100000);
    await app.open(tester);
    await _swap(tester);
    await _swap(tester);
    await tester.showKeyboard(_amount);
    final text = '${_controller(tester).text}2';
    tester.testTextInput.updateEditingValue(
      TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length)),
    );
    await tester.pump();
    expect(app.vm(tester).recipientList.single.amount, '0.0012');
  });

  sendTest('immediate supply-cap rejection retains the text and fixed sats', (tester) async {
    final app = SendFiatFixture(prices: QuotePrices(price: 100000000));
    await app.open(tester);
    await _swap(tester);
    await _edit(tester, '2100000000000000');
    final before = _controller(tester).text;
    expect(app.vm(tester).recipientList.single.amount, '2100000000000000');
    await _edit(tester, '2100000000000001');
    expect(_controller(tester).text, before);
    expect(app.vm(tester).recipientList.single.amount, '2100000000000000');
  });

  sendTest('a short invalid bitcoin replacement cannot confirm the previous transaction', (tester) async {
    final app = SendFiatFixture(unit: BitcoinUnit.btc);
    await app.open(tester);
    final vm = app.vm(tester);
    vm.setAddressText(app.address(), 0);
    vm.setFeeRateText('1');
    await _edit(tester, '0.001');
    await _closeKeyboard(tester);
    expect(vm.canGoNext, isTrue);
    await _edit(tester, 'X');
    await _closeKeyboard(tester);
    expect(vm.recipientList.single.amount, isEmpty);
    expect(vm.prepareToSend(), isFalse);
    await _swap(tester);
    await _swap(tester);
    expect(vm.prepareToSend(), isFalse);
    expect(app.sendInfo.transaction, isNull);
    await _edit(tester, '0.002');
    await _closeKeyboard(tester);
    expect(vm.prepareToSend(), isTrue);
    expect(app.sendInfo.getRecipientMap(), {app.address(): 200000});
  });
}
