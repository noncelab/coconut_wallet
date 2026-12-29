import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/common/qr_with_copy_text_screen.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_detail_receive_address_screen.dart';
import 'package:coconut_wallet/utils/fiat_input_quote.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_swap_line.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_price.dart';
import 'package:coconut_wallet/widgets/common/buttons/copy_text_container.dart';
import 'package:coconut_wallet/widgets/features/qr/adaptive_qr_image.dart';
import 'package:coconut_wallet/widgets/features/qr/qrcode_info.dart';
import 'package:coconut_wallet/widgets/features/qr/receive_amount_info.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../fixtures/fiat_quote_providers.dart';
import '../../../fixtures/receive_amount_app.dart';
import '../../../fixtures/receive_amount_wallet.dart';

void main() {
  setUp(() {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    NetworkType.setNetworkType(NetworkType.regtest);
  });

  Future<void> block(
    WidgetTester tester, {
    BitcoinUnit unit = BitcoinUnit.btc,
    QuotePrices? prices,
    QuoteConnectivity? connectivity,
  }) => tester.pumpWidget(
    receiveAmountApp(
      home: const Scaffold(body: ReceiveAmountInfo(amountSats: 103448)),
      prices: prices ?? QuotePrices(),
      connectivity: connectivity,
      unit: unit,
    ),
  );

  testWidgets('103,448 sats: 받을 금액 / 0.0010 3448 BTC / ≈ ₩ 150,000', (tester) async {
    await block(tester);
    expect(find.text('받을 금액'), findsOneWidget);
    final bitcoin = find.text('0.0010 3448 BTC');
    final fiat = find.text('≈ ₩ 150,000');
    final fiatPrice = find.byType(FiatPrice);
    expect(find.descendant(of: fiatPrice, matching: fiat), findsOneWidget);
    expect(tester.getTopLeft(fiat).dy - tester.getBottomLeft(bitcoin).dy, 4);
  });

  testWidgets('typed 10.50 USD shows cents, same as the amount input line', (tester) async {
    const quote = FiatInputQuote(FiatCode.USD, 100000);
    final sats = quote.satsFromFiatText('10.50')!;
    await tester.pumpWidget(
      receiveAmountApp(
        home: Scaffold(body: ReceiveAmountInfo(amountSats: sats)),
        prices: QuotePrices(fiat: FiatCode.USD, price: 100000),
        fiat: FiatCode.USD,
      ),
    );
    expect('≈ ${quote.formatFiat(sats)}', r'≈ $ 10.50');
    expect(find.descendant(of: find.byType(FiatPrice), matching: find.text(r'≈ $ 10.50')), findsOneWidget);
  });

  testWidgets('stale price keeps the fiat line; offline or no price hides it', (tester) async {
    final prices = QuotePrices();
    final connectivity = QuoteConnectivity();
    await block(tester, prices: prices, connectivity: connectivity);
    prices.publish(150000000, isStale: true);
    await tester.pump();
    expect(find.text('≈ ₩ 155,172'), findsOneWidget);
    connectivity.setOnline(false);
    await tester.pump();
    expect(find.textContaining('≈'), findsNothing);
    expect(
      tester.getBottomLeft(find.byType(ReceiveAmountInfo)).dy,
      tester.getBottomLeft(find.text('0.0010 3448 BTC')).dy,
    );
    connectivity.setOnline(true);
    prices.publish(null);
    await tester.pump();
    expect(find.textContaining('≈'), findsNothing);
    prices.publish(0);
    await tester.pump();
    expect(find.textContaining('≈'), findsNothing);
  });

  testWidgets('sats unit "103,448 sats", BIP-177 "₿ 103,448"', (tester) async {
    await block(tester, unit: BitcoinUnit.sats);
    expect(find.text('103,448 sats'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await block(tester, unit: BitcoinUnit.bip177);
    expect(find.text('₿ 103,448'), findsOneWidget);
  });

  testWidgets('QrCodeInfo: 16 px above and below the block; 32 px without it', (tester) async {
    final captureKey = GlobalKey();
    Future<void> qr(Widget? info) => tester.pumpWidget(
      receiveAmountApp(
        home: Scaffold(body: QrCodeInfo(qrData: receiveAmountTestAddress, amountInfo: info, qrCaptureKey: captureKey)),
        prices: QuotePrices(),
      ),
    );
    final image = find.byType(AdaptiveQrImage);
    final info = find.byType(ReceiveAmountInfo);
    final copy = find.byType(CopyTextContainer);
    await qr(const ReceiveAmountInfo(amountSats: 103448));
    expect(find.descendant(of: find.byKey(captureKey), matching: image), findsOneWidget);
    expect(find.descendant(of: find.byKey(captureKey), matching: info), findsNothing);
    expect(tester.getTopLeft(info).dy - tester.getBottomLeft(image).dy, 16);
    expect(tester.getTopLeft(copy).dy - tester.getBottomLeft(info).dy, 16);
    await qr(null);
    await tester.pumpAndSettle();
    expect(info, findsNothing);
    expect(tester.getTopLeft(copy).dy - tester.getBottomLeft(image).dy, 32);
  });

  testWidgets('QrCodeInfo: the block fades in and out while the copy box slides', (tester) async {
    Future<void> qr(Widget? info) => tester.pumpWidget(
      receiveAmountApp(
        home: Scaffold(body: QrCodeInfo(qrData: receiveAmountTestAddress, amountInfo: info)),
        prices: QuotePrices(),
      ),
    );
    final info = find.byType(ReceiveAmountInfo);
    final copy = find.byType(CopyTextContainer);
    double copyTop() => tester.getTopLeft(copy).dy;
    double infoOpacity() =>
        tester
            .widget<FadeTransition>(find.ancestor(of: info, matching: find.byType(FadeTransition)).first)
            .opacity
            .value;

    await qr(null);
    final closed = copyTop();
    await qr(const ReceiveAmountInfo(amountSats: 103448));
    await tester.pump(const Duration(milliseconds: 150));
    final opening = copyTop();
    expect(infoOpacity(), inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    final open = copyTop();
    expect(opening, inExclusiveRange(closed, open));

    await qr(null);
    await tester.pump(const Duration(milliseconds: 150));
    expect(info, findsOneWidget);
    expect(infoOpacity(), inExclusiveRange(0, 1));
    expect(copyTop(), inExclusiveRange(closed, open));
    await tester.pumpAndSettle();
    expect(info, findsNothing);
    expect(copyTop(), closed);
  });

  for (final walletDetail in [true, false]) {
    testWidgets(
      'with fiat input off ${walletDetail ? "wallet-detail receive" : "QrWithCopyTextScreen"} shows no amount block, as before',
      (tester) async {
        try {
          await tester.pumpWidget(
            receiveAmountApp(
              prices: QuotePrices(),
              fiatInput: false,
              home:
                  walletDetail
                      ? ChangeNotifierProvider<WalletProvider>(
                        create: (_) => ReceiveAmountWalletProvider(),
                        child: const ReceiveAddressScreen(id: 1),
                      )
                      : const QrWithCopyTextScreen(
                        title: 'QR',
                        qrData: receiveAmountTestAddress,
                        isAddress: true,
                        showPulldownMenu: false,
                        showBottomActions: true,
                      ),
            ),
          );
          for (var i = 0; i < 4; i++) {
            await tester.pump(const Duration(milliseconds: 250));
          }
          await tester.tap(find.text(t.address_list_screen.set_amount));
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(EditableText), '0.001');
          await tester.pump();
          await tester.tap(find.text(t.done));
          await tester.pumpAndSettle();
          expect(find.byType(ReceiveAmountInfo), findsNothing);
          const uri = 'bitcoin:$receiveAmountTestAddress?amount=0.001';
          expect(tester.widget<AdaptiveQrImage>(find.byType(AdaptiveQrImage)).qrData, uri);
          expect(tester.widget<CopyTextContainer>(find.byType(CopyTextContainer)).copyText, uri);
        } finally {
          await tester.pumpWidget(const SizedBox());
        }
      },
    );
  }

  testWidgets('wallet-detail receive confirms fiat in the amount block, QR and copy text', (tester) async {
    try {
      await tester.pumpWidget(
        receiveAmountApp(
          prices: QuotePrices(),
          home: ChangeNotifierProvider<WalletProvider>(
            create: (_) => ReceiveAmountWalletProvider(),
            child: const ReceiveAddressScreen(id: 1),
          ),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      await tester.tap(find.text(t.address_list_screen.set_amount));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FiatSwapButton));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), '150000');
      await tester.pump();
      await tester.tap(find.text(t.done));
      await tester.pumpAndSettle();

      final block = find.byType(ReceiveAmountInfo);
      for (final text in ['받을 금액', '0.0010 3448 BTC', '≈ ₩ 150,000']) {
        expect(find.descendant(of: block, matching: find.text(text)), findsOneWidget);
      }
      const uri = 'bitcoin:$receiveAmountTestAddress?amount=0.00103448';
      expect(tester.widget<AdaptiveQrImage>(find.byType(AdaptiveQrImage)).qrData, uri);
      expect(tester.widget<CopyTextContainer>(find.byType(CopyTextContainer)).copyText, uri);

      // Reopening to edit keeps the unit and the amount as typed.
      await tester.tap(find.text(t.address_list_screen.set_amount));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(FiatSwapButton), matching: find.text('KRW')), findsOneWidget);
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, '150,000');
    } finally {
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('QrWithCopyTextScreen(isAddress: true): reopening after a fiat amount keeps ₩ 150,000', (tester) async {
    try {
      await tester.pumpWidget(
        receiveAmountApp(
          prices: QuotePrices(),
          home: const QrWithCopyTextScreen(
            title: 'QR',
            qrData: receiveAmountTestAddress,
            isAddress: true,
            showPulldownMenu: false,
            showBottomActions: true,
          ),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      await tester.tap(find.text(t.address_list_screen.set_amount));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FiatSwapButton));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), '150000');
      await tester.pump();
      await tester.tap(find.text(t.done));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.address_list_screen.set_amount));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(FiatSwapButton), matching: find.text('KRW')), findsOneWidget);
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, '150,000');
    } finally {
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets(
    'QrWithCopyTextScreen(isAddress: true): setting 0.001 through the sheet shows the block and the QR data ends with amount=0.001',
    (tester) async {
      try {
        await tester.pumpWidget(
          receiveAmountApp(
            prices: QuotePrices(),
            home: const QrWithCopyTextScreen(
              title: 'QR',
              qrData: receiveAmountTestAddress,
              isAddress: true,
              showPulldownMenu: false,
              showBottomActions: true,
            ),
          ),
        );
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 250));
        }
        expect(find.byType(ReceiveAmountInfo), findsNothing);
        await tester.tap(find.text(t.address_list_screen.set_amount));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(EditableText), '0.001');
        await tester.pump();
        await tester.tap(find.text(t.done));
        await tester.pumpAndSettle();
        expect(find.text('0.001 BTC'), findsOneWidget);
        expect(find.text('≈ ₩ 145,000'), findsOneWidget);
        const uri = 'bitcoin:$receiveAmountTestAddress?amount=0.001';
        expect(tester.widget<AdaptiveQrImage>(find.byType(AdaptiveQrImage)).qrData, uri);
        expect(tester.widget<CopyTextContainer>(find.byType(CopyTextContainer)).copyText, uri);
      } finally {
        await tester.pumpWidget(const SizedBox());
      }
    },
  );
}
