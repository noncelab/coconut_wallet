import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_payment_request.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_balance.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_movement.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_service.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/view_model/ccos/ark/ark_send_view_model.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_send_confirm_screen.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_info_row.dart';
import 'package:coconut_wallet/widgets/features/ccos/ark/ark_send_icon.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_move_parts.dart';
import 'package:coconut_wallet/widgets/common/amount/fiat_price.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../ccos/ccos_store_test_fakes.dart';
import '../../../ccos/features/ark/ark_test_fakes.dart';

const _ark =
    'tark1pqma5v23zqqp5z47f6anpx0lp5vu757p3cnxzqx887t8zl3wacuvdgyeyee2puh3zqypf2680f7z8zau5ukptjaa7suxu0vadk0ncdyw4qdeazs9u29fddycffu4m9';
const _invoice = testArkLightningInvoice;

class _Auth extends Fake implements AuthProvider {
  @override
  bool get isAuthEnabled => false;
}

class _BarkSendBackend extends FakeArkBackend {
  final native = FakeBarkSendWallet();

  @override
  Future<int?> send(
    String fingerprint,
    ArkPaymentRail rail,
    String destination,
    int amountSats, {
    bool invoiceHasAmount = false,
  }) => sendArkPayment(native, rail, destination, amountSats, invoiceHasAmount: invoiceHasAmount);

  @override
  Future<List<ArkMovement>> history(String fingerprint) async => native.movements.map(ArkMovement.fromBark).toList();
}

ArkMovement _pending(int id, {String status = 'pending', bool ark = false}) => ArkMovement.fromBark(
  fakePaymentMovement(
    id,
    subsystem: ark ? 'bark.arkoor' : 'bark.lightning_send',
    status: status,
    intendedSats: ark ? -1000 : -30000,
    effectiveSats: ark ? -1000 : -30000,
  ),
);

void main() {
  setUp(() => ArkPaymentRequest.clock = () => DateTime.utc(2026, 10, 19, 12));
  tearDown(() => ArkPaymentRequest.clock = DateTime.now);
  setUp(() {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    NetworkType.setNetworkType(NetworkType.regtest);
  });

  Future<FakeArkBackend> pump(WidgetTester tester, {String input = _ark, FakeArkBackend? sender}) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final backend =
        (sender ?? FakeArkBackend())
          ..currentBalance = const ArkBalance(
            spendable: 100000,
            pendingInRound: 0,
            pendingBoard: 0,
            pendingExit: 0,
            pendingLightningSend: 0,
            claimableLightningReceive: 0,
          );
    final wallet = await fakeArkWalletProvider(backend: backend);
    await wallet.restore(Uint8List.fromList(utf8.encode('${'abandon ' * 11}about')));
    final viewModel = ArkSendViewModel(wallet, network: NetworkType.regtest, feeDelay: Duration.zero)..setInput(input);
    viewModel.setAmount(1000);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PreferenceProvider>.value(value: FakeStorePreferences()),
          ChangeNotifierProvider<ArkWalletProvider>.value(value: wallet),
          InheritedProvider<AuthProvider>.value(value: _Auth()),
          ...fakeArkPriceProviders(),
          ChangeNotifierProvider<ArkSendViewModel>.value(value: viewModel),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          home: const ArkSendConfirmScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    return backend;
  }

  Future<void> send(WidgetTester tester) async {
    await tester.tap(find.text(t.send).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('confirm opens with a moving arrow, then the title and amount in the middle', (tester) async {
    await pump(tester);

    expect(find.byKey(const Key('ark-send-icon-arrow')), findsOneWidget);
    final title = tester.widget<Text>(find.text(arkWrapWords(t.ark_wallet.confirm_ark)));
    expect(title.textAlign, TextAlign.center);
    expect(tester.getCenter(find.text(arkWrapWords(t.ark_wallet.confirm_ark))).dx, 215);
    final firstRow = tester.widgetList<ArkInfoRow>(find.byType(ArkInfoRow)).first;
    expect(firstRow.label, t.ark_wallet.route);
    final feeRow = tester.widgetList<ArkInfoRow>(find.byType(ArkInfoRow)).firstWhere((row) => row.label == t.fee);
    final unit = Provider.of<ArkWalletProvider>(tester.element(find.byType(ArkSendConfirmScreen)), listen: false).unit;
    expect(feeRow.value, unit.displayBitcoinAmount(0, withUnit: true));
  });

  double gapUnderFiat(WidgetTester tester) =>
      tester.getTopLeft(find.byType(ArkInfoBox)).dy - tester.getBottomLeft(find.byType(FiatPrice)).dy;

  testWidgets('once sent, the app bar goes, the icon stays where it was and the box keeps 24 under the fiat price', (
    tester,
  ) async {
    await pump(tester, sender: _BarkSendBackend());
    final iconTop = tester.getTopLeft(find.byKey(const Key('ark-send-icon-arrow'))).dy;
    expect(find.byType(AppBar), findsOneWidget);
    expect(gapUnderFiat(tester), closeTo(24, 0.5));

    await send(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(AppBar), findsNothing);
    expect(tester.getTopLeft(find.byType(ArkSendIcon)).dy, closeTo(iconTop, 1));
    expect(gapUnderFiat(tester), closeTo(24, 0.5));
  });

  testWidgets('the box starts at the same height for Ark and Lightning', (tester) async {
    await pump(tester);
    final arkTop = tester.getTopLeft(find.byType(ArkInfoBox)).dy;
    await pump(tester, input: _invoice);

    expect(tester.getTopLeft(find.byType(ArkInfoBox)).dy, arkTop);
  });

  testWidgets('sending stays on the same screen: the top keeps its place and only the state changes', (tester) async {
    final backend = await pump(tester);
    backend.movements = [_pending(99, ark: true)];
    final iconTop = tester.getTopLeft(find.byKey(const Key('ark-send-icon-arrow')));
    final titleTop = tester.getTopLeft(find.text(arkWrapWords(t.ark_wallet.confirm_ark)));

    await send(tester);

    expect(find.byType(ArkSendConfirmScreen), findsOneWidget);
    expect(find.text(arkWrapWords(t.ark_wallet.result_pending)), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const Key('ark-send-icon-arrow'))), iconTop);
    expect(tester.getTopLeft(find.text(arkWrapWords(t.ark_wallet.result_pending))), titleTop);
    expect(find.byKey(ValueKey(t.ark_wallet.result_pending_desc)), findsNothing);
    expect(find.text(t.close), findsOneWidget);
  });

  testWidgets('while sending over Lightning, a ring turns slowly around the bolt and the note sits above the box', (
    tester,
  ) async {
    final backend = await pump(tester, input: _invoice);
    backend.movements = [_pending(99)];
    await send(tester);

    final note = find.byKey(ValueKey(t.ark_wallet.result_pending_desc));
    expect(tester.getTopLeft(find.byType(ArkInfoBox)).dy - tester.getBottomLeft(note).dy, closeTo(24, 0.5));

    expect(find.byKey(const Key('ark-send-icon-progress')), findsOneWidget);
    expect(find.byKey(ValueKey(t.ark_wallet.result_pending_desc)), findsOneWidget);
    final ring = tester.widget<RotationTransition>(
      find.descendant(of: find.byKey(const Key('ark-send-icon-progress')), matching: find.byType(RotationTransition)),
    );
    final start = ring.turns.value;
    await tester.pump(const Duration(milliseconds: 500));
    expect(ring.turns.value - start, closeTo(0.25, 0.01));
  });

  testWidgets(
    'a Lightning payment that settles later turns into sent on the same screen, the button going from close to done',
    (tester) async {
      final backend = await pump(tester, input: _invoice);
      backend.movements = [_pending(99)];
      await send(tester);
      expect(find.text(arkWrapWords(t.ark_wallet.result_pending)), findsOneWidget);
      expect(find.text(t.close), findsOneWidget);
      expect(find.text(t.done), findsNothing);

      backend.movements = [_pending(99, status: 'successful')];
      await Provider.of<ArkWalletProvider>(tester.element(find.byType(ArkSendConfirmScreen)), listen: false).syncNow();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text(arkWrapWords(t.ark_wallet.result_sent)), findsOneWidget);
      expect(find.byKey(ValueKey(t.ark_wallet.result_pending_desc)), findsNothing);
      expect(find.text(t.done), findsOneWidget);
    },
  );

  final received = fakePaymentMovement(
    6,
    subsystem: 'bark.arkoor',
    kind: 'receive',
    status: 'successful',
    intendedSats: 30000,
    effectiveSats: 30000,
  );

  testWidgets('a successful receive recorded during a failed send cannot mark the payment as sent', (tester) async {
    final backend = _BarkSendBackend();
    backend.native
      ..sendError = StateError('interrupted')
      ..createdDuringSend.add(received);
    await pump(tester, input: _invoice, sender: backend);
    final context = tester.element(find.byType(ArkSendConfirmScreen));
    context.read<ArkSendViewModel>().setMemo('Coffee');
    await send(tester);
    expect(find.text(arkWrapWords(t.ark_wallet.result_failed)), findsOneWidget);
    expect(find.text(arkWrapWords(t.ark_wallet.result_sent)), findsNothing);
    expect(context.read<ArkWalletProvider>().memoOf(6), isNull);
  });

  testWidgets('a send error follows its pending bark payment through to settlement and keeps its memo', (tester) async {
    final backend = _BarkSendBackend();
    backend.native
      ..sendError = StateError('interrupted')
      ..createdDuringSend.addAll([fakePaymentMovement(5, invoice: _invoice), received]);
    await pump(tester, input: _invoice, sender: backend);
    final context = tester.element(find.byType(ArkSendConfirmScreen));
    context.read<ArkSendViewModel>().setMemo(' Coffee ');
    await send(tester);
    expect(find.text(arkWrapWords(t.ark_wallet.result_pending)), findsOneWidget);
    expect(find.byKey(ValueKey(t.ark_wallet.send_failed_route)), findsNothing);

    backend.native.movements[0] = fakePaymentMovement(
      5,
      invoice: _invoice,
      status: 'successful',
      effectiveSats: -30000,
    );
    await context.read<ArkWalletProvider>().syncNow();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(arkWrapWords(t.ark_wallet.result_sent)), findsOneWidget);
    final reopened = await fakeArkWalletProvider(keepPrefs: true);
    addTearDown(reopened.dispose);
    expect(reopened.memoOf(5), 'Coffee');
    expect(reopened.memoOf(6), isNull);
  });

  for (final status in ['successful', 'failed', 'canceled', null]) {
    testWidgets('a send error with movement 5 reflects an initial bark status of $status', (tester) async {
      final backend = await pump(tester, input: _invoice);
      backend
        ..sendError = 'payment interrupted'
        ..sendErrorMovementId = 5
        ..movements = [_pending(6), if (status != null) _pending(5, status: status)];
      await send(tester);
      final success = status == 'successful';
      expect(find.text(arkWrapWords(success ? t.ark_wallet.result_sent : t.ark_wallet.result_failed)), findsOneWidget);
    });
  }

  testWidgets('a sent payment shows the sent icon', (tester) async {
    await pump(tester);
    await send(tester);

    expect(find.text(arkWrapWords(t.ark_wallet.result_sent)), findsOneWidget);
    expect(find.byKey(const Key('ark-send-icon-${FeatureArkIconPath.txSent}')), findsOneWidget);
  });

  testWidgets('a known failure says why above the box', (tester) async {
    final backend = await pump(tester);
    backend.sendError = 'Invoice has already been paid';
    await send(tester);

    final note = find.byKey(ValueKey(t.ark_wallet.send_failed_paid));
    expect(tester.getTopLeft(find.byType(ArkInfoBox)).dy - tester.getBottomLeft(note).dy, closeTo(24, 0.5));
    expect(find.text(arkWrapWords(t.ark_wallet.result_failed)), findsOneWidget);
    expect(find.byKey(const Key('ark-send-result-failed')), findsOneWidget);
  });

  testWidgets('an unknown failure adds no note, so the box keeps 24 under the fiat price', (tester) async {
    final backend = await pump(tester);
    backend.sendError = 'boom';
    await send(tester);
    expect(find.text(arkWrapWords(t.ark_wallet.result_failed)), findsOneWidget);
    expect(
      tester.getTopLeft(find.byType(ArkInfoBox)).dy - tester.getBottomLeft(find.byType(FiatPrice)).dy,
      closeTo(24, 0.5),
    );
  });
}
