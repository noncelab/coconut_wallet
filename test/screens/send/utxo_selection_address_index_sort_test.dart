import 'dart:io';

import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/utxo_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/utxo/utxo_tag.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/send/utxo_selection_screen.dart';
import 'package:coconut_wallet/ui/coconut/coconut_pulldown_menu.dart';
import 'package:coconut_wallet/widgets/features/utxo/card/utxo_selection_card.dart';
import 'package:coconut_wallet/widgets/features/utxo/header/utxo_list_dropdown_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const int _walletId = 7;

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  _Wallets(this.utxos);

  final List<UtxoState> utxos;

  @override
  List<UtxoState> getUtxoList(int walletId) => utxos;
}

class _Tags extends Fake with ChangeNotifier implements UtxoTagProvider {
  @override
  List<UtxoTag> getUtxoTagList(int walletId) => [];

  @override
  List<UtxoTag> getUtxoTagsByUtxoId(int walletId, String utxoId) => [];
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  int? getBitcoinPriceForFiat(FiatCode fiatCode) => null;
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  UtxoOrder order = UtxoOrder.byAmountDesc;

  @override
  UtxoOrder get utxoSortOrder => order;

  @override
  String get language => 'ko';

  @override
  Future<void> setLastUtxoOrder(UtxoOrder utxoOrder) async {
    order = utxoOrder;
  }
}

class _Connectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  @override
  bool get isInternetOn => true;
}

UtxoState _utxo(int addressIndex, int amount, {bool isChange = false, UtxoStatus status = UtxoStatus.unspent}) =>
    UtxoState(
      transactionHash: amount.toRadixString(16).padLeft(64, '0'),
      index: 0,
      amount: amount,
      derivationPath: "m/84'/1'/0'/${isChange ? 1 : 0}/$addressIndex",
      blockHeight: 1,
      to: 'public-fixture',
      timestamp: DateTime(2026, 1, 1).add(Duration(minutes: amount)),
      status: status,
    );

void main() {
  setUpAll(() async {
    final loader = FontLoader('Pretendard');
    for (final filename in ['Pretendard-Regular.ttf', 'Pretendard-Bold.ttf']) {
      loader.addFont(Future.value(ByteData.sublistView(File('assets/fonts/$filename').readAsBytesSync())));
    }
    await loader.load();
  });
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  Future<_Preferences> pump(WidgetTester tester, List<UtxoState> utxos) async {
    final preferences = _Preferences();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<WalletProvider>(create: (_) => _Wallets(utxos)),
          ChangeNotifierProvider<UtxoTagProvider>(create: (_) => _Tags()),
          ChangeNotifierProvider<PriceProvider>(create: (_) => _Prices()),
          ChangeNotifierProvider<PreferenceProvider>.value(value: preferences),
          ChangeNotifierProvider<ConnectivityProvider>(create: (_) => _Connectivity()),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(),
          home: const UtxoSelectionScreen(walletId: _walletId, currentUnit: BitcoinUnit.btc, selectedUtxoList: []),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return preferences;
  }

  List<UtxoSelectionCard> shownCards(WidgetTester tester) =>
      tester.widgetList<UtxoSelectionCard>(find.byType(UtxoSelectionCard)).toList();

  // 정렬 이름은 메뉴 안에도 나오므로, 정렬 버튼 안에서만 찾는다.
  Finder orderButton(String text) =>
      find.descendant(of: find.byType(UtxoListDropdownButton), matching: find.text(text));

  testWidgets('정렬 메뉴에서 주소 순번순을 고르면 입금·잔돈 구분 없이 주소 순번이 작은 순서로 정렬되고 선택이 저장된다', (tester) async {
    final preferences = await pump(tester, [
      _utxo(9, 10000),
      _utxo(2, 20000, isChange: true),
      _utxo(1, 30000),
      _utxo(0, 40000, isChange: true),
      _utxo(5, 50000, status: UtxoStatus.locked),
    ]);

    // 기본은 큰 금액순
    expect(shownCards(tester).map((card) => card.utxo.amount).toList(), [40000, 30000, 20000, 10000, 50000]);

    await tester.tap(orderButton(t.utxo_order_enums.amt_desc));
    await tester.pumpAndSettle();
    final menu = find.byType(CoconutPulldownMenu);
    expect(menu, findsOneWidget);
    expect(find.descendant(of: menu, matching: find.text(t.utxo_order_enums.address_index_asc)), findsOneWidget);

    await tester.tap(find.descendant(of: menu, matching: find.text(t.utxo_order_enums.address_index_asc)));
    await tester.pumpAndSettle();

    // 0(잔돈) → 1(입금) → 2(잔돈) → 9(입금) → 잠긴 UTXO는 맨 뒤
    expect(shownCards(tester).map((card) => card.utxo.derivationPath).toList(), [
      "m/84'/1'/0'/1/0",
      "m/84'/1'/0'/0/1",
      "m/84'/1'/0'/1/2",
      "m/84'/1'/0'/0/9",
      "m/84'/1'/0'/0/5",
    ]);
    expect(preferences.order, UtxoOrder.byAddressIndexAsc);
    expect(orderButton('주소 순번순'), findsOneWidget);
    expect(find.byType(CoconutPulldownMenu), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
