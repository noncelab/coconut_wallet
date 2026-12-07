import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/widgets/features/wallet/taproot/taproot_spend_type_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 역할 카드에서 굵게 그린 글자 조각들
Future<List<String>> _boldParts(WidgetTester tester, {required bool isParent, required bool hasSingleParent}) async {
  await tester.pumpWidget(
    MaterialApp(home: Scaffold(body: TaprootRoleDescriptionCard(isParent: isParent, hasSingleParent: hasSingleParent))),
  );
  final root = tester.widget<RichText>(find.byType(RichText)).text as TextSpan;
  return [
    for (final span in root.children!.cast<TextSpan>())
      if (span.style?.fontWeight == CoconutTypography.body3_12_Bold.fontWeight) span.text!,
  ];
}

// 카드 첫 줄에서 내 역할 이름 전체를 굵게 그린다. 공동 서명자 이름이 서명자 이름으로 시작하는 언어(id)에서도
// 앞부분(서명자)에서 끊기지 않아야 한다
void main() {
  tearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  for (final locale in AppLocale.values) {
    testWidgets('${locale.languageCode}: role cards make the whole role name bold', (tester) async {
      LocaleSettings.setLocaleSync(locale);
      final roles = t.taproot.role_description_card;

      for (final (isParent, hasSingleParent, role) in [
        (true, true, roles.signer),
        (true, false, roles.co_signer),
        (false, false, roles.heir),
      ]) {
        final bold = await _boldParts(tester, isParent: isParent, hasSingleParent: hasSingleParent);
        expect(bold, isNotEmpty, reason: role);
        for (final part in bold) {
          expect(part.toLowerCase(), role.toLowerCase(), reason: '$isParent/$hasSingleParent');
        }
      }
    });
  }
}
