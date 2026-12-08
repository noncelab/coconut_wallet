import 'dart:io';
import 'dart:ui' as ui;

import 'package:coconut_design_system/coconut_design_system.dart' show CoconutButton;

import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/utxo_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/utxo/utxo_filter.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/utxo/utxo_tag.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/view_model/send/utxo_selection_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/send/utxo_selection_screen.dart';
import 'package:coconut_wallet/widgets/features/utxo/card/utxo_selection_card.dart';
import 'package:coconut_wallet/widgets/features/utxo/header/selected_utxo_amount_header.dart';
import 'package:flutter/cupertino.dart' show CupertinoTextThemeData, CupertinoThemeData;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../fixtures/cjk_test_font.dart';
import '../../fixtures/detail_action_layout.dart';
import '../../fixtures/thai_test_font.dart';

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  List<UtxoState> utxos = [];
  bool fails = false;
  int reads = 0;

  @override
  List<UtxoState> getUtxoList(int walletId) {
    expect(walletId, 7);
    reads++;
    if (fails) throw StateError('fixture read failed');
    return utxos;
  }
}

class _Tags extends Fake with ChangeNotifier implements UtxoTagProvider {
  final List<UtxoTag> tags;
  _Tags(this.tags);

  @override
  List<UtxoTag> getUtxoTagList(int walletId) => tags;

  @override
  List<UtxoTag> getUtxoTagsByUtxoId(int walletId, String utxoId) => [];
}

class _Prices extends Fake with ChangeNotifier implements PriceProvider {
  @override
  int? getBitcoinPriceForFiat(FiatCode fiatCode) => null;
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  _Preferences(this.utxoSortOrder);

  @override
  final UtxoOrder utxoSortOrder;

  @override
  String get language => 'ko';

  @override
  Future<void> setLastUtxoOrder(UtxoOrder order) async {}
}

class _Connectivity extends Fake with ChangeNotifier implements ConnectivityProvider {
  @override
  bool get isInternetOn => true;
}

UtxoState _utxo(UtxoStatus status, {int amount = 10000}) => UtxoState(
  transactionHash: 'a' * 64,
  index: 0,
  amount: amount,
  derivationPath: "m/84'/0'/0'/0/0",
  blockHeight: status == UtxoStatus.incoming ? 0 : 1,
  to: 'public-fixture',
  timestamp: DateTime(2026, 1, 1),
  status: status,
);

Future<void> _capture(GlobalKey key, String name) async {
  const directory = String.fromEnvironment('EMPTY_STATE_RENDER_DIR');
  if (directory.isEmpty) return;
  await Directory(directory).create(recursive: true);
  final image = await (key.currentContext!.findRenderObject() as RenderRepaintBoundary).toImage();
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$directory/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
  } finally {
    image.dispose();
  }
}

void main() {
  setUpAll(() async {
    for (final family in ['Pretendard', 'SpaceGrotesk']) {
      final loader = FontLoader(family);
      for (final weight in ['Regular', 'Bold']) {
        loader.addFont(rootBundle.load('assets/fonts/$family-$weight.ttf'));
      }
      await loader.load();
    }
    await loadCjkTestFont();
    await loadThaiTestFont();
  });
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  Future<GlobalKey> pump(
    WidgetTester tester,
    _Wallets wallets, {
    CoconutThemeVariant variant = CoconutThemeVariant.dark,
    void Function(RouteSettings)? onRoute,
    List<UtxoState> selected = const [],
    bool split = false,
    Size size = const Size(390, 844),
    UtxoOrder order = UtxoOrder.byAmountDesc,
    List<UtxoTag> tags = const [UtxoTag(id: 'unused', walletId: 7, name: 'unused', colorIndex: 0)],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final boundary = GlobalKey();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<WalletProvider>.value(value: wallets),
          ChangeNotifierProvider<UtxoTagProvider>(create: (_) => _Tags(tags)),
          ChangeNotifierProvider<PriceProvider>(create: (_) => _Prices()),
          ChangeNotifierProvider<PreferenceProvider>(create: (_) => _Preferences(order)),
          ChangeNotifierProvider<ConnectivityProvider>(create: (_) => _Connectivity()),
        ],
        child: MaterialApp(
          theme: withThaiFontFallback(
            buildCoconutThemeData(variant: variant),
            before: const [cjkTestFontFamily],
          ).copyWith(
            cupertinoOverrideTheme: CupertinoThemeData(
              textTheme: CupertinoTextThemeData(
                actionTextStyle: const CupertinoThemeData().textTheme.actionTextStyle.copyWith(
                  fontFamilyFallback: const [cjkTestFontFamily, thaiTestFontFamily],
                ),
              ),
            ),
          ),
          onGenerateRoute: (settings) {
            onRoute?.call(settings);
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => Scaffold(appBar: AppBar(), body: const Text('receive fixture')),
            );
          },
          home: RepaintBoundary(
            key: boundary,
            child: UtxoSelectionScreen(
              walletId: 7,
              currentUnit: BitcoinUnit.btc,
              selectedUtxoList: selected,
              minimumSelectableUtxoAmount: split ? 1000 : null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return boundary;
  }

  for (final locale in AppLocale.values) {
    for (final (size, scale) in [(const Size(390, 844), 1.0), (const Size(320, 568), 2.0)]) {
      testWidgets(
        '${locale.languageCode} ${size.width.toInt()}-$scale: selection header keeps its compact actions',
        (tester) async {
          LocaleSettings.setLocaleSync(locale);
          addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final wallets = _Wallets();
          if (scale == 1) wallets.utxos = [_utxo(UtxoStatus.unspent)];
          await pump(tester, wallets, size: size, order: UtxoOrder.byAddressIndexAsc, tags: const []);
          for (final label in [t.unselect_all, t.select_all]) {
            expectCompactActionHeight(tester, find.text(label));
          }
          if (locale == AppLocale.de && scale == 1) {
            expect(tester.getBottomLeft(find.byType(SelectedUtxoAmountHeader)).dy, 206);
          }
          if (locale == AppLocale.th) expectThaiGlyphs(tester, find.byType(SelectedUtxoAmountHeader));
          if (locale == AppLocale.ja) {
            final sortLabel = tester.renderObject<RenderParagraph>(find.text(UtxoOrder.byAddressIndexAsc.text));
            expect(await glyphsDiffer(tester, sortLabel.text.style!, '選', '択'), isTrue);
          }
        },
        skip: (locale == AppLocale.ja && !hasCjkTestFont) || (locale == AppLocale.th && !hasThaiTestFont),
      );
    }
  }

  for (final variant in CoconutThemeVariant.values) {
    testWidgets('${variant.name}: actual outlined receive button stays readable held, cancelled and released', (
      tester,
    ) async {
      var navigations = 0;
      final boundary = await pump(tester, _Wallets(), variant: variant, onRoute: (_) => navigations++);
      final button = find.byType(CoconutButton);
      final colors = resolveCoconutThemeExtension(variant: variant).colors;
      final expectedHeld = Color.alphaBlend(
        colors.surfacePressOverlay.withValues(alpha: colors.surfacePressOverlayOpacity),
        colors.surface,
      );
      Color fill() =>
          tester
              .widgetList<Container>(find.descendant(of: button, matching: find.byType(Container)))
              .map((widget) => widget.decoration)
              .whereType<BoxDecoration>()
              .first
              .color!;
      void checkContrast() {
        final foreground = tester.widget<Text>(find.text(t.receive)).style!.color!;
        final background = fill();
        final a = foreground.computeLuminance() + .05;
        final b = background.computeLuminance() + .05;
        expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5));
      }

      expect(fill(), colors.background);
      checkContrast();
      var gesture = await tester.startGesture(tester.getCenter(button));
      await tester.pump(const Duration(milliseconds: 150));
      expect(fill(), expectedHeld);
      expect(fill(), isNot(colors.background));
      expect(tester.widget<Text>(find.text(t.receive)).style!.color, colors.primaryText);
      expect(navigations, 0);
      checkContrast();
      await tester.runAsync(() => _capture(boundary, 'utxo-outlined-${variant.name}-held'));
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(fill(), colors.background);
      expect(navigations, 0);
      checkContrast();
      await tester.runAsync(() => _capture(boundary, 'utxo-outlined-${variant.name}-cancelled'));
      gesture = await tester.startGesture(tester.getCenter(button));
      await tester.pump(const Duration(milliseconds: 150));
      expect(fill(), expectedHeld);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(navigations, 1);
      Navigator.of(tester.element(find.text('receive fixture'))).pop();
      await tester.pumpAndSettle();
      expect(fill(), colors.background);
      checkContrast();
      await tester.runAsync(() => _capture(boundary, 'utxo-outlined-${variant.name}-released'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('${variant.name}: unfunded wallet opens receive for same wallet and returns to selection', (
      tester,
    ) async {
      RouteSettings? route;
      final boundary = await pump(tester, _Wallets(), variant: variant, onRoute: (value) => route = value);
      expect(find.text(t.utxo_selection_screen.empty_title), findsOneWidget);
      expect(find.text(t.utxo_selection_screen.reset_filter), findsNothing);
      await tester.runAsync(() => _capture(boundary, 'utxo-empty-${variant.name}'));
      await tester.tap(find.text(t.receive));
      await tester.pumpAndSettle();
      expect(route!.name, AppRouteNames.receiveAddress);
      expect((route!.arguments as ReceiveAddressRouteArgs).id, 7);
      Navigator.of(tester.element(find.text('receive fixture'))).pop();
      await tester.pumpAndSettle();
      expect(find.text(t.utxo_selection_screen.empty_title), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a coin confirmed while receiving appears on return', (tester) async {
    final wallets = _Wallets();
    await pump(tester, wallets);
    await tester.tap(find.text(t.receive));
    await tester.pumpAndSettle();
    wallets.utxos = [_utxo(UtxoStatus.unspent)];
    Navigator.of(tester.element(find.text('receive fixture'))).pop();
    await tester.pumpAndSettle();
    expect(wallets.reads, 2);
    expect(find.byType(UtxoSelectionCard), findsOneWidget);
    expect(find.text(t.utxo_selection_screen.empty_title), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed read on return from receive shows a zero amount for zero selected coins', (tester) async {
    // A previously selected coin is gone (e.g. spent from another signer): the empty state offers receive, and
    // reading the coins again on return fails. The header must not keep the old selection's sum
    final wallets = _Wallets();
    await pump(tester, wallets, selected: [_utxo(UtxoStatus.unspent, amount: 1000)]);
    final header = find.byType(SelectedUtxoAmountHeader);
    expect(tester.widget<SelectedUtxoAmountHeader>(header).selectedUtxoAmountSum, 1000);
    await tester.tap(find.text(t.receive));
    await tester.pumpAndSettle();
    wallets.fails = true;
    Navigator.of(tester.element(find.text('receive fixture'))).pop();
    await tester.pumpAndSettle();
    expect(find.text(t.utxo_selection_screen.load_error_title), findsOneWidget);
    final after = tester.widget<SelectedUtxoAmountHeader>(header);
    expect(after.selectedUtxoCount, 0);
    expect(after.selectedUtxoAmountSum, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pending-only wallet is empty, locked wallet remains visible and unselectable', (tester) async {
    await pump(tester, _Wallets()..utxos = [_utxo(UtxoStatus.incoming)]);
    expect(find.text(t.utxo_selection_screen.empty_description), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, _Wallets()..utxos = [_utxo(UtxoStatus.locked)]);
    expect(find.text(t.utxo_selection_screen.empty_title), findsNothing);
    final card = tester.widget<UtxoSelectionCard>(find.byType(UtxoSelectionCard));
    expect(card.isLocked, isTrue);
    expect(card.onSelected, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty tag resets to all without altering selected coins or amount', (tester) async {
    final coin = _utxo(UtxoStatus.unspent);
    final boundary = await pump(tester, _Wallets()..utxos = [coin], selected: [coin]);
    await tester.tap(find.text('#unused'));
    await tester.pumpAndSettle();
    expect(find.text(t.utxo_selection_screen.empty_filtered_title), findsOneWidget);
    expect(find.text(t.receive), findsNothing);
    await tester.runAsync(() => _capture(boundary, 'utxo-filter-empty'));
    await tester.tap(find.text(t.utxo_selection_screen.reset_filter));
    await tester.pumpAndSettle();
    expect(find.byType(UtxoSelectionCard), findsOneWidget);
    expect(tester.widget<UtxoSelectionCard>(find.byType(UtxoSelectionCard)).isSelected, isTrue);
    final model = tester.element(find.byType(UtxoSelectionCard)).read<UtxoSelectionViewModel>();
    expect(model.selectedUtxoAmountSum, coin.amount);
    expect(model.selectedUtxoFilter, UtxoFilter.all);
    expect(model.hasSelectionChanged, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('real initialization failure shows retry and recovers to actual list', (tester) async {
    final wallets = _Wallets()..fails = true;
    final boundary = await pump(tester, wallets);
    expect(find.text(t.utxo_selection_screen.load_error_title), findsOneWidget);
    expect(find.text(t.utxo_selection_screen.empty_title), findsNothing);
    await tester.runAsync(() => _capture(boundary, 'utxo-read-error'));
    wallets.fails = false;
    wallets.utxos = [_utxo(UtxoStatus.unspent)];
    await tester.tap(find.text(t.retry));
    await tester.pumpAndSettle();
    expect(wallets.reads, 2);
    expect(find.byType(UtxoSelectionCard), findsOneWidget);
    expect(find.text(t.utxo_selection_screen.load_error_title), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('split mode retains small-coin restriction', (tester) async {
    await pump(tester, _Wallets()..utxos = [_utxo(UtxoStatus.unspent, amount: 999)], split: true);
    final ignore = tester.widget<IgnorePointer>(
      find.ancestor(of: find.byType(UtxoSelectionCard), matching: find.byType(IgnorePointer)).first,
    );
    expect(ignore.ignoring, isTrue);
    expect(find.text(t.utxo_selection_screen.empty_title), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
