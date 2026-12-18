import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/feature/feature_registry.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  for (final locale in AppLocale.values) {
    testWidgets('${locale.languageCode}: tutorial opens the localized tutorial page', (tester) async {
      LocaleSettings.setLocaleSync(locale);
      addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = tester.binding.defaultBinaryMessenger;
      final urls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'launch') urls.add(call.arguments['url'] as String);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(Provider.value(value: AnalyticsService(null, true), child: const SizedBox()));
      await FeatureRegistry.builtin().byId(FeatureIds.tutorial)!.launch!(tester.element(find.byType(SizedBox)), null);
      expect(urls, [locale == AppLocale.ko ? 'https://tutorial.coconut.onl/ko/' : 'https://tutorial.coconut.onl/en/']);
    });
  }
}
