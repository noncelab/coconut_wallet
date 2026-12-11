import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_vtxo_detail_screen.dart';
import 'package:coconut_wallet/screens/ccos/ark/ark_vtxo_list_screen.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../ccos/features/ark/ark_test_fakes.dart';
import '../../../fixtures/cjk_test_font.dart';
import '../../../fixtures/thai_test_font.dart';
import '../../../fixtures/wallet_layout.dart';

void main() {
  setUpAll(() async {
    await loadWalletLayoutFonts();
    await loadCjkTestFont();
  });
  tearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  for (final (locale, detail) in [(AppLocale.id, true), (AppLocale.ja, false)]) {
    testWidgets('the renewal warning leaves the last ${detail ? "VTXO ID" : "selected-list row"} readable', (
      tester,
    ) async {
      LocaleSettings.setLocaleSync(locale);
      setWalletLayoutViewport(tester, scale: 1.3);
      final small = fakeVtxo('${'0123456789abcdef' * 4}:0', sats: 100, expiry: 1024);
      final backend =
          FakeArkBackend()
            ..lifetime = 1440
            ..expiring = [small.id]
            ..vtxoList = [small, for (var i = 0; i < 4; i++) fakeVtxo('other-$i', sats: 123456, expiry: 2440)];
      final wallet = await fakeArkWalletProvider(backend: backend);
      await wallet.createNew();
      await wallet.syncNow();
      await tester.pumpWidget(
        MultiProvider(
          providers: [ChangeNotifierProvider<ArkWalletProvider>.value(value: wallet), ...fakeArkPriceProviders()],
          child: MaterialApp(
            theme: withThaiFontFallback(buildCoconutThemeData(), before: const [cjkTestFontFamily]),
            home: detail ? ArkVtxoDetailScreen(vtxo: small) : const ArkVtxoListScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (!detail) {
        await tester.tap(find.byKey(const Key('ark-vtxo-select')));
        await tester.pumpAndSettle();
      }
      final warning = tester.widget<FixedBottomButton>(find.byType(FixedBottomButton)).subWidget!;
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable)).position;
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      final last = detail ? find.text(small.id) : find.byType(ArkVtxoRow).last;
      expect(tester.getRect(last).bottom, lessThanOrEqualTo(tester.getRect(find.byWidget(warning)).top));
      expect(tester.takeException(), isNull);
    });
  }
}
