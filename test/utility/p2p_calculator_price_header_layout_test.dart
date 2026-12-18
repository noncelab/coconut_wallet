import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/settings/tools/p2p_calculator_screen.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'p2p_calculator_test.dart'
    show FakePreferenceProvider, FakeConnectivityProvider, FakePriceProvider, FakeWalletProvider;

void main() {
  setUpAll(() async {
    final font =
        FontLoader('Pretendard')
          ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Pretendard-Bold.ttf'));
    await font.load();
    final numberFont = FontLoader('SpaceGrotesk')..addFont(rootBundle.load('assets/fonts/SpaceGrotesk-Regular.ttf'));
    await numberFont.load();
  });

  const longPrices = {FiatCode.KRW: 140000000, FiatCode.VND: 3000000000, FiatCode.IDR: 1600000000};

  for (final entry in longPrices.entries) {
    testWidgets('1 BTC price of ${entry.key.code} fits the price header at 320 width', (tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<PreferenceProvider>.value(value: FakePreferenceProvider(selectedFiat: entry.key)),
            ChangeNotifierProvider<ConnectivityProvider>.value(value: FakeConnectivityProvider()),
            ChangeNotifierProvider<PriceProvider>.value(value: FakePriceProvider(defaultPrice: entry.value)),
            ChangeNotifierProvider<WalletProvider>.value(value: FakeWalletProvider()),
          ],
          child: MaterialApp(theme: buildCoconutThemeData(), home: const P2PCalculatorScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(entry.key.name), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('a pulled-down calculator stays put while the price updates', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prices = _TickingPrices();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PreferenceProvider>.value(value: FakePreferenceProvider(selectedFiat: FiatCode.KRW)),
          ChangeNotifierProvider<ConnectivityProvider>.value(value: FakeConnectivityProvider()),
          ChangeNotifierProvider<PriceProvider>.value(value: prices),
          ChangeNotifierProvider<WalletProvider>.value(value: FakeWalletProvider()),
        ],
        child: MaterialApp(theme: buildCoconutThemeData(), home: const P2PCalculatorScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final scrollable = find.byType(Scrollable).first;
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(0));

    final gesture = await tester.startGesture(tester.getTopLeft(scrollable) + const Offset(160, 40));
    await gesture.moveBy(const Offset(0, 40));
    await gesture.moveBy(const Offset(0, 200));
    await tester.pump();
    final pulled = position.pixels;
    expect(pulled, lessThan(-50));

    // An exchange tick changes the 1 BTC price while the finger holds the bounce.
    prices.tick();
    await tester.pump();
    expect(position.pixels, pulled);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(position.pixels, 0);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
    'closing the keyboard at the bottom keeps the calculator content against the bottom edge',
    (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<PreferenceProvider>.value(value: FakePreferenceProvider(selectedFiat: FiatCode.KRW)),
            ChangeNotifierProvider<ConnectivityProvider>.value(value: FakeConnectivityProvider()),
            ChangeNotifierProvider<PriceProvider>.value(value: _TickingPrices()),
            ChangeNotifierProvider<WalletProvider>.value(value: FakeWalletProvider()),
          ],
          // The app is a CupertinoApp, whose scroll behavior has no range-keeping physics.
          child: MaterialApp(
            scrollBehavior: const CupertinoScrollBehavior(),
            theme: buildCoconutThemeData(),
            home: const P2PCalculatorScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      final keyboardOpenMax = position.maxScrollExtent;

      // The keyboard closes: the viewport grows and the scroll range shrinks under the bottom-aligned content.
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump();
      expect(position.maxScrollExtent, lessThan(keyboardOpenMax));
      expect(position.pixels, position.maxScrollExtent);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'closing the keyboard during a fling toward the bottom leaves no gap under the content',
    (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<PreferenceProvider>.value(value: FakePreferenceProvider(selectedFiat: FiatCode.KRW)),
            ChangeNotifierProvider<ConnectivityProvider>.value(value: FakeConnectivityProvider()),
            ChangeNotifierProvider<PriceProvider>.value(value: _TickingPrices()),
            ChangeNotifierProvider<WalletProvider>.value(value: FakeWalletProvider()),
          ],
          child: MaterialApp(
            scrollBehavior: const CupertinoScrollBehavior(),
            theme: buildCoconutThemeData(),
            home: const P2PCalculatorScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final scrollable = find.byType(Scrollable).first;
      final position = tester.state<ScrollableState>(scrollable).position;

      // Android's back button can close the keyboard while the content still coasts toward the bottom.
      await tester.flingFrom(tester.getTopLeft(scrollable) + const Offset(160, 150), const Offset(0, -60), 1500);
      await tester.pump(const Duration(milliseconds: 16));
      expect(position.pixels, lessThan(position.maxScrollExtent));
      for (var i = 1; i <= 10; i++) {
        tester.view.viewInsets = FakeViewPadding(bottom: 200.0 * (1 - i / 10));
        await tester.pump(const Duration(milliseconds: 16));
        expect(position.pixels, lessThanOrEqualTo(position.maxScrollExtent));
      }
      await tester.pumpAndSettle();
      expect(position.pixels, position.maxScrollExtent);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'closing the keyboard during a bounce past the bottom does not widen the gap under the content',
    (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<PreferenceProvider>.value(value: FakePreferenceProvider(selectedFiat: FiatCode.KRW)),
            ChangeNotifierProvider<ConnectivityProvider>.value(value: FakeConnectivityProvider()),
            ChangeNotifierProvider<PriceProvider>.value(value: _TickingPrices()),
            ChangeNotifierProvider<WalletProvider>.value(value: FakeWalletProvider()),
          ],
          child: MaterialApp(
            scrollBehavior: const CupertinoScrollBehavior(),
            theme: buildCoconutThemeData(),
            home: const P2PCalculatorScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final scrollable = find.byType(Scrollable).first;
      final position = tester.state<ScrollableState>(scrollable).position;

      // A hard fling runs past the bottom and bounces; the keyboard closes during the bounce.
      await tester.flingFrom(tester.getTopLeft(scrollable) + const Offset(160, 150), const Offset(0, -60), 3000);
      for (var frame = 0; frame < 60 && position.pixels <= position.maxScrollExtent; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(position.pixels, greaterThan(position.maxScrollExtent));
      final bounce = position.pixels - position.maxScrollExtent;
      for (var i = 1; i <= 10; i++) {
        tester.view.viewInsets = FakeViewPadding(bottom: 200.0 * (1 - i / 10));
        await tester.pump(const Duration(milliseconds: 16));
        expect(position.pixels - position.maxScrollExtent, lessThanOrEqualTo(bounce + 1));
      }
      await tester.pumpAndSettle();
      expect(position.pixels, position.maxScrollExtent);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  // On iOS the field loses focus as the keyboard closes; Android's back button closes it and keeps the focus.
  for (final keepFocus in [false, true]) {
    testWidgets('closing the keyboard while the premium field scrolls down leaves no gap under the content'
        '${keepFocus ? ' (focus kept)' : ''}', (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<PreferenceProvider>.value(value: FakePreferenceProvider(selectedFiat: FiatCode.KRW)),
            ChangeNotifierProvider<ConnectivityProvider>.value(value: FakeConnectivityProvider()),
            ChangeNotifierProvider<PriceProvider>.value(value: _TickingPrices()),
            ChangeNotifierProvider<WalletProvider>.value(value: FakeWalletProvider()),
          ],
          child: MaterialApp(
            scrollBehavior: const CupertinoScrollBehavior(),
            theme: buildCoconutThemeData(),
            home: const P2PCalculatorScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      final premium = tester.widget<EditableText>(
        find.byWidgetPredicate((w) => w is EditableText && RegExp(r'^1[.,]0$').hasMatch(w.controller.text)),
      );

      // The field asks to scroll down 600 ms after it gets focus; the keyboard closes 100 ms into that scroll.
      premium.focusNode.requestFocus();
      await tester.pump(); // focus moves
      await tester.pump(); // the focus listener's post-frame callback starts the 600 ms wait
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 100));
      expect(position.pixels, greaterThan(0));
      if (!keepFocus) premium.focusNode.unfocus();
      for (var i = 1; i <= 10; i++) {
        tester.view.viewInsets = FakeViewPadding(bottom: 200.0 * (1 - i / 10));
        await tester.pump(const Duration(milliseconds: 16));
        expect(position.pixels, lessThanOrEqualTo(position.maxScrollExtent));
      }
      await tester.pumpAndSettle();
      expect(position.pixels, lessThanOrEqualTo(position.maxScrollExtent));

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }
}

class _TickingPrices extends FakePriceProvider {
  final List<VoidCallback> _listeners = [];
  int _price = 140000000;
  DateTime _receivedAt = DateTime.now();

  _TickingPrices() : super(defaultPrice: 140000000);

  @override
  int? getBitcoinPriceForFiat(FiatCode fiatCode) => _price;

  @override
  DateTime? priceReceivedAt(FiatCode fiatCode) => _receivedAt;

  @override
  void addListener(VoidCallback listener) => _listeners.add(listener);

  @override
  void removeListener(VoidCallback listener) => _listeners.remove(listener);

  void tick() {
    _price += 1000000;
    _receivedAt = _receivedAt.add(const Duration(seconds: 1));
    for (final listener in [..._listeners]) {
      listener();
    }
  }
}
