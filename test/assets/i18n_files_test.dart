import 'dart:convert';
import 'dart:io';

import 'package:coconut_wallet/ccos/features/coconut_theme/coconut_theme_feature_copy.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/constants/app_language.dart';
import 'package:flutter_test/flutter_test.dart';

/// 번역 파일의 키 경로(묶음 포함)를 모은다. 파일은 한 줄에 키 하나, 들여쓰기로 묶는 단순한 YAML이다.
Set<String> _keyPaths(AppLanguage language) {
  final paths = <String>{};
  final parents = <(int, String)>[];
  for (final line in LineSplitter.split(File('assets/i18n/${language.code}.i18n.yaml').readAsStringSync())) {
    final match = RegExp(r'^( *)([^\s#:-][^:]*?):(\s|$)').firstMatch(line);
    if (match == null) continue;
    final indent = match.group(1)!.length;
    parents.removeWhere((parent) => parent.$1 >= indent);
    final key = match.group(2)!;
    // 한국어에는 없는 단수형은 같은 slang 복수 키의 언어별 선택지다. 공통 기본형(other)은 계속 검사한다.
    if (parents.isNotEmpty && parents.last.$2.endsWith('(param=count)') && key == 'one') continue;
    parents.add((indent, key));
    paths.add(parents.map((parent) => parent.$2).join('.'));
  }
  return paths;
}

void main() {
  test('Indonesian receive amount describes the amount the user wants to receive', () {
    LocaleSettings.setLocaleSync(AppLocale.id);
    addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
    expect(t.address_list_screen.receive_amount, 'Jumlah yang ingin diterima');
  });

  test('German theme introduction uses German spelling', () {
    LocaleSettings.setLocaleSync(AppLocale.de);
    addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
    final copy = CoconutThemeFeatureCopySource.current;
    expect(copy.description, contains('für'));
    expect(copy.authorIntent, contains('über den Open Store natürlich'));
    expect(copy.authorIntent, contains('können'));
    expect(copy.whyItBelongs, contains('können'));
    expect(copy.featureHelp, contains('lässt'));
    expect(copy.featureHelp, contains('später'));
  });

  // slang은 빠진 키를 기준 언어(ko)로 보여 준다.
  for (final language in AppLanguage.values) {
    test('${language.code} has exactly the keys of ko', () {
      final ko = _keyPaths(AppLanguage.ko);
      final keys = _keyPaths(language);

      expect(ko.length, greaterThan(1000));
      expect(ko.difference(keys), isEmpty, reason: 'missing in ${language.code}');
      expect(keys.difference(ko), isEmpty, reason: 'not in ko');
    });
  }
}
