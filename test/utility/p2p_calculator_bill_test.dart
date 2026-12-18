import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/settings/tools/p2p_calculator_screen.dart';
import 'package:coconut_wallet/widgets/common/buttons/coconut_icon_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../fixtures/thai_test_font.dart';
import 'p2p_calculator_test.dart'
    show FakePreferenceProvider, FakeConnectivityProvider, FakePriceProvider, FakeWalletProvider;

class _LivePrices extends ChangeNotifier implements PriceProvider {
  _LivePrices(this.price);

  int price;

  @override
  int getBitcoinPriceForFiat(FiatCode fiatCode) => price;

  @override
  DateTime priceReceivedAt(FiatCode fiatCode) => DateTime.now();

  @override
  bool isPriceStale(FiatCode fiatCode) => false;

  @override
  void setCalculatorFiat(Object owner, FiatCode? fiat) {}

  @override
  void refreshCoinGeckoNow() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  void update(int value) {
    price = value;
    notifyListeners();
  }
}

/// 계산기에 [input]을 넣고 거래 계산서를 연다(시세는 [price] 하나)
Future<void> _openBill(
  WidgetTester tester, {
  required FiatCode fiat,
  required int price,
  PriceProvider? prices,
  required String input,
  Size size = const Size(390, 844),
  double scale = 1,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<PreferenceProvider>.value(value: FakePreferenceProvider(selectedFiat: fiat)),
        ChangeNotifierProvider<ConnectivityProvider>.value(value: FakeConnectivityProvider()),
        ChangeNotifierProvider<PriceProvider>.value(value: prices ?? FakePriceProvider.withPrices({fiat: price})),
        ChangeNotifierProvider<WalletProvider>.value(value: FakeWalletProvider()),
      ],
      child: MaterialApp(
        // 숫자 글꼴(SpaceGrotesk)에 없는 한글은 대체 글꼴로 그린다. 기기는 시스템 글꼴(iPhone Apple SD Gothic Neo 등)로
        // 대신 그리고, 여기서는 폭이 비슷한 앱 한글 글꼴 Pretendard로 대신한다. 태국 글자는 앱 글꼴에 없어 태국 글꼴로 대신한다
        theme: withThaiFontFallback(buildCoconutThemeData(), before: const ['Pretendard']),
        builder:
            (context, child) =>
                MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: const P2PCalculatorScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final field = find.descendant(
    of: find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('input_textfield_'),
    ),
    matching: find.byType(EditableText),
  );
  await tester.enterText(field, input);
  tester.widget<EditableText>(field).focusNode.unfocus();
  await tester.pumpAndSettle();
  await tester.tap(find.byWidgetPredicate((w) => w is CoconutAppBarActionButton && w.tooltip == null).last);
  await tester.pumpAndSettle();
}

/// 계산서 대화상자(제목 위의 Stack). 계산기 화면의 다른 글자와 섞이지 않게 찾을 때 이 안으로 좁힌다
Finder _bill() =>
    find.ancestor(of: find.text(t.utility.p2p_calculator.transaction_bill).last, matching: find.byType(Stack)).first;

Future<void> _loadAppFonts() async {
  for (final family in ['Pretendard', 'SpaceGrotesk']) {
    await (FontLoader(family)
          ..addFont(rootBundle.load('assets/fonts/$family-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/$family-Bold.ttf')))
        .load();
  }
  await loadThaiTestFont();
}

void main() {
  testWidgets('an open bill keeps its original quote after a price update and resize', (tester) async {
    final prices = _LivePrices(100000000);
    addTearDown(prices.dispose);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await _openBill(
      tester,
      fiat: FiatCode.KRW,
      price: prices.price,
      prices: prices,
      input: '1300',
      size: const Size(430, 932),
    );
    final quote = find.textContaining('100,000,000 / BTC');
    expect(quote, findsOneWidget);
    prices.update(120000000);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(460, 932);
    await tester.pumpAndSettle();
    expect(quote, findsOneWidget);
    await tester.tap(find.text(t.utility.p2p_calculator.copy_all));
    await tester.pump();
    expect(copied, contains('100,000,000 / BTC'));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  // A-C1: 계산서의 프리미엄은 통화의 소수 자리를 따른다. 소수 3자리 통화(KWD·BHD)는 0.013까지 보이고, 괄호 안 sats와 같은
  // 금액을 가리킨다. 화면과 [모두 복사] 문구가 같다. 0·2자리 통화는 지금처럼 2자리까지(원화 "₩ 13", 엔화 10엔의 1%는
  // "¥ 0.10": 소수가 생기는 0자리 통화도 0으로 잘리지 않는다)
  for (final (fiat, price, input, premium) in [
    (FiatCode.KWD, 25000, '1.3', 'KD 0.013 (52 sats)'),
    (FiatCode.BHD, 25000, '1.3', 'BD 0.013 (52 sats)'),
    (FiatCode.KRW, 100000000, '1300', '₩ 13 (13 sats)'),
    (FiatCode.JPY, 100000, '10', '¥ 0.10 (100 sats)'),
  ]) {
    testWidgets('A-C1 ${fiat.code} bill premium reads "$premium" on screen and in the copied text', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      // 프리미엄 글만 보는 테스트라 글꼴과 상관없게 넓은 화면(430)에서 연다. 기본 테스트 글꼴은 글자마다 1em이라 엔화 출처
      // "비트플라이어 · 시각" 줄이 390에서는 한 줄을 넘는다
      await _openBill(tester, fiat: fiat, price: price, input: input, size: const Size(430, 932));
      expect(find.text(premium), findsOneWidget);
      await tester.tap(find.text(t.utility.p2p_calculator.copy_all));
      await tester.pump();
      expect(copied, contains('/ $premium'));
      // 복사 토스트가 사라질 때까지 흘려보낸다
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
  }

  // A-C2: 폭 320 화면에서 글자를 키워도 계산서가 넘치지 않는다. 출처·시각 줄은 남은 폭 안에서 줄을 바꾸고, 계산서 글자는
  // 1.2배까지만 커진다. 앱 글꼴로 모든 언어를 본다(태국어는 태국 글꼴을 대신 올린다)
  group('A-C2 with the app fonts at 320×844', () {
    setUpAll(_loadAppFonts);

    for (final locale in AppLocale.values) {
      for (final (fiat, price, input, scale) in [
        (FiatCode.JPY, 15000000, '10000', 1.5),
        (FiatCode.KRW, 140000000, '100000', 2.0),
        (FiatCode.USD, 100000, '100', 2.0),
        (FiatCode.CHF, 90000, '100', 2.0),
        (FiatCode.JPY, 15000000, '10000', 2.0),
      ]) {
        testWidgets(
          '${locale.languageCode} ${fiat.code} ${(scale * 100).round()}%: the bill fits',
          (tester) async {
            LocaleSettings.setLocaleSync(locale);
            await _openBill(tester, fiat: fiat, price: price, input: input, size: const Size(320, 844), scale: scale);
            expect(tester.takeException(), isNull);
            final source =
                find
                    .descendant(
                      of: _bill(),
                      matching: find.byWidgetPredicate((w) => w is Text && (w.data?.contains(' · ') ?? false)),
                    )
                    .first;
            final row = find.ancestor(of: source, matching: find.byType(Row)).first;
            expect(tester.getRect(source).right, lessThanOrEqualTo(tester.getRect(row).right + 0.5));
            if (locale == AppLocale.th) expectThaiGlyphs(tester, _bill());
            await tester.pumpWidget(const SizedBox());
            await tester.pump(const Duration(seconds: 3));
          },
          skip: locale == AppLocale.th && !hasThaiTestFont,
        );
      }
    }
  });

  // A-C2 리뷰(Codex P3): 키 568 화면에서는 1.2배 상한 안에서도 계산서가 화면보다 길 수 있다(es·de·en). 그때는 계산서
  // 본문이 스크롤되어 넘치지 않고, 끝까지 내리면 공유 버튼이 화면 안에 다 들어온다. 닫기 버튼은 시트 머리에 고정돼
  // 내린 뒤에도 그 자리에서 보이고 눌린다(내용은 머리 아래로 지나간다)
  group('A-C2 with the app fonts at 320×568', () {
    setUpAll(_loadAppFonts);

    for (final locale in AppLocale.values) {
      for (final (fiat, price, input) in [(FiatCode.USD, 100000, '100'), (FiatCode.KRW, 140000000, '100000')]) {
        for (final scale in [1.2, 2.0]) {
          testWidgets(
            '${locale.languageCode} ${fiat.code} ${(scale * 100).round()}%: the bill scrolls instead of overflowing',
            (tester) async {
              final semantics = tester.ensureSemantics();
              LocaleSettings.setLocaleSync(locale);
              await _openBill(tester, fiat: fiat, price: price, input: input, size: const Size(320, 568), scale: scale);
              expect(tester.takeException(), isNull);
              final share = find.descendant(of: _bill(), matching: find.text(t.utility.p2p_calculator.share));
              final close = find.descendant(of: _bill(), matching: find.byType(IconButton));
              final closeAtTop = tester.getRect(close);
              final header = find.byKey(const Key('p2p-bill-close-header'));
              // 내리기 전: 머리는 계산서 위 빈 여백만 덮고 제목을 가리지 않는다
              expect(
                tester.getRect(header).bottom,
                lessThanOrEqualTo(tester.getRect(find.text(t.utility.p2p_calculator.transaction_bill).last).top),
              );
              await tester.ensureVisible(share);
              await tester.pumpAndSettle();
              final button = tester.getRect(
                find.ancestor(of: share, matching: find.byType(ShrinkAnimationButton)).first,
              );
              expect(button.top, greaterThanOrEqualTo(0));
              expect(button.bottom, lessThanOrEqualTo(568));
              // 닫기 버튼은 내려도 제자리. 아이콘은 시트 색으로 칠한 머리 안에 있어 지나가는 내용과 겹치지 않는다
              expect(tester.getRect(close), closeAtTop);
              // 머리는 내용보다 위에 그려져(누르는 순서도 위) 내용이 그 아래로 지나간다
              expect(header.hitTestable(), findsOneWidget);
              final icon = tester.getRect(find.descendant(of: close, matching: find.byType(SvgPicture)));
              expect(tester.getRect(header).top, lessThanOrEqualTo(icon.top));
              expect(tester.getRect(header).bottom, greaterThanOrEqualTo(icon.bottom));
              final sheet = find.ancestor(of: _bill(), matching: find.byType(Container)).first;
              expect(
                tester.widget<ColoredBox>(header).color,
                (tester.widget<Container>(sheet).decoration! as BoxDecoration).color,
              );
              // 화면 읽기에는 "닫기" 버튼으로 읽히고, 내린 채로 눌러 닫힌다
              expect(
                tester.getSemantics(close),
                containsSemantics(tooltip: t.close, isButton: true, hasTapAction: true),
              );
              expect(close.hitTestable(), findsOneWidget);
              await tester.tap(close);
              await tester.pumpAndSettle();
              expect(find.text(t.utility.p2p_calculator.copy_all), findsNothing);
              await tester.pumpWidget(const SizedBox());
              await tester.pump(const Duration(seconds: 3));
              semantics.dispose();
            },
            skip: locale == AppLocale.th && !hasThaiTestFont,
          );
        }
      }
    }
  });
}
