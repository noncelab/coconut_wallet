import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/safety/safety_state.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/m14_entitlement.dart';
import '../fixtures/yubikey/yubikey_render.dart' show saveYubikeyRender;
import '../screens/safety/rescue/rescue_ready_fixture.dart';
import '../screens/safety/safety_test_harness.dart' show useLocale;

void main() {
  setUpRescueScreen();
  if (const String.fromEnvironment('M14_RENDER_DIR').isNotEmpty) {
    for (final network in [NetworkType.regtest, NetworkType.mainnet]) {
      testWidgets('M14 $network 비상 이동 진입 렌더', (tester) async {
        final (:service, storeCalls: _) = await m14Entitlement(tester, network);
        useLocale(AppLocale.ko);
        await tester.runAsync(loadM14Fonts);
        final key = GlobalKey();
        await pumpScreen(tester, CoconutThemeVariant.light, entitlement: service, renderKey: key);
        await saveM14Render(tester, key, network, 'rescue');
        await tester.tap(find.byKey(const Key('rescue-wallet-6')));
        await tester.pumpAndSettle();
        await saveM14Render(tester, key, network, 'rescue-entry');
      });
    }
  }
  group('목적지 카드 렌더', () {
    setUpAll(loadDestinationFonts);

    const products = String.fromEnvironment('RESCUE_PREVIEW_DIR');
    if (products.isNotEmpty) {
      for (final mode in ['dark', 'light', 'small', 'empty']) {
        testWidgets('한국어 목적지 시트 $mode 렌더', (tester) async {
          final small = mode == 'small';
          final empty = mode == 'empty';
          final frame = GlobalKey();
          final vault =
              rescueWallet(2, 2, name: '금고')
                ..colorIndex = 6
                ..iconIndex = 4;
          wallets.walletItemListNotifier.value = [
            rescueWallet(1, 1, hot: true, name: '생활비 지갑')..colorIndex = 2,
            if (!empty) ...[
              vault,
              rescueWallet(3, 3, name: '저축 지갑')
                ..colorIndex = 1
                ..iconIndex = 2,
            ],
          ];
          store.state = SafetyState(
            watchOnlyVerifications: {
              if (!empty) 2: verification(vault, VerificationResult.match, at: DateTime(2026, 12, 8)),
            },
          );
          setDestinationViewport(tester, small ? 2 : 1);
          await pumpScreen(
            tester,
            mode == 'light' ? CoconutThemeVariant.light : CoconutThemeVariant.dark,
            size: small ? const Size(320, 568) : const Size(393, 852),
            renderKey: frame,
            safety: store.state,
          );
          Future<void> capture(String scene) =>
              saveYubikeyRender(tester, frame, 'product-$scene', destination: products, pixelRatio: 1);
          final source = find.byKey(const Key('rescue-wallet-1'));
          if (mode == 'dark') await capture('entry');
          await tester.ensureVisible(source);
          await tester.tap(source);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 115));
          if (mode == 'dark') await capture('opening');
          await tester.pumpAndSettle();
          if (mode == 'dark') await capture('before');
          if (small) await capture('small-open');
          if (empty) await capture('empty');
          final card = find.byKey(Key(empty ? 'rescue-destination-vault:new' : 'rescue-destination-wallet:2'));
          if (card.hitTestable().evaluate().isEmpty) await tester.ensureVisible(card);
          await tester.tap(card);
          await tester.pumpAndSettle();
          await capture(
            empty
                ? 'empty-selected'
                : mode == 'dark'
                ? 'selected'
                : mode,
          );
          if (small || empty) return;
          await tester.tap(find.byKey(const Key('rescue-destination-confirm')));
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 4));
          if (mode == 'dark') await capture('saved');
          premium.emit(const PremiumState(PremiumStatus.expired));
          await tester.pumpAndSettle();
          await tester.tap(source);
          await tester.pumpAndSettle();
          await capture(mode == 'dark' ? 'expired' : 'expired-light');
        });
      }
    }

    const locales = String.fromEnvironment('RESCUE_DESTINATION_RENDER_DIR');
    if (locales.isNotEmpty) {
      for (final locale in AppLocale.values) {
        for (final (size, scale) in [(const Size(393, 852), 1.0), (const Size(320, 568), 2.0)]) {
          final name = '${locale.name}-${size.width.toInt()}x${size.height.toInt()}';
          testWidgets('$name 선택 전후 렌더', (tester) async {
            final frame = GlobalKey();
            await pumpLocalizedDestination(tester, locale, size, scale, renderKey: frame);
            await saveYubikeyRender(tester, frame, '$name-open', destination: locales, pixelRatio: 1);
            final card = find.byKey(const Key('rescue-destination-wallet:2'));
            if (card.hitTestable().evaluate().isEmpty) await tester.ensureVisible(card);
            await tester.tap(card);
            await tester.pumpAndSettle();
            await saveYubikeyRender(tester, frame, '$name-selected', destination: locales, pixelRatio: 1);
          }, skip: !hasDestinationFont(locale));
        }
      }
    }

    const details = String.fromEnvironment('RESCUE_REVIEW_RENDER_DIR');
    if (details.isEmpty) return;
    Future<void> capture(WidgetTester tester, GlobalKey frame, String name) =>
        saveYubikeyRender(tester, frame, name, destination: details, pixelRatio: 1);

    testWidgets('제외된 현재 목적지 렌더', (tester) async {
      final frame = GlobalKey();
      await pumpLongDestination(tester, AppLocale.es, expired: true, bsmsMismatch: true, renderKey: frame);
      await capture(tester, frame, 'es-expired-blocked');
    });

    for (final expired in [false, true]) {
      testWidgets('긴 이름 글자 2배 만료 $expired 렌더', (tester) async {
        final frame = GlobalKey();
        await pumpLongDestination(tester, AppLocale.ko, expired: expired, renderKey: frame);
        final list = find.byKey(const Key('rescue-destination-list'));
        if (expired) {
          await capture(tester, frame, 'ko-long-expired-open');
        } else {
          final wallet = find.byKey(const Key('rescue-destination-wallet:2'));
          await tester.tapAt(tester.getRect(list).intersect(tester.getRect(wallet)).topLeft + const Offset(30, 25));
          await tester.pumpAndSettle();
        }
        tester.widget<DraggableScrollableSheet>(find.byType(DraggableScrollableSheet)).controller!.jumpTo(0.6);
        await tester.pumpAndSettle();
        await capture(tester, frame, expired ? 'ko-long-expired' : 'ko-long-active');
        if (expired) {
          final off = find.byKey(const Key('rescue-destination-off'));
          final title = find.descendant(of: off, matching: plainText(t.premium.rescue.picker_clear));
          await tester.scrollUntilVisible(
            title,
            80,
            scrollable: find.descendant(of: list, matching: find.byType(Scrollable)),
          );
          await Scrollable.ensureVisible(tester.element(title), alignment: 0.5);
          await tester.pumpAndSettle();
          await tester.tap(title);
          await tester.pumpAndSettle();
          await capture(tester, frame, 'ko-long-clear');
        }
      });
    }
    testWidgets('목적지 제외 사유 렌더', (tester) async {
      final frame = GlobalKey();
      await pumpExcludedDestinations(tester, renderKey: frame);
      final list = find.byKey(const Key('rescue-destination-list'));
      await tester.scrollUntilVisible(
        find.byKey(const Key('rescue-excluded-2')),
        120,
        scrollable: find.descendant(of: list, matching: find.byType(Scrollable)),
      );
      await tester.pumpAndSettle();
      await capture(tester, frame, 'ko-exclusion-reasons');
    });
    testWidgets('구독 안내 렌더', (tester) async {
      final frame = GlobalKey();
      await pumpRescueWithoutSubscription(tester, renderKey: frame);
      await capture(tester, frame, 'ko-subscription');
    });
  });
}
