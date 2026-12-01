import 'dart:convert';
import 'dart:io';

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
    parents.add((indent, match.group(2)!));
    paths.add(parents.map((parent) => parent.$2).join('.'));
  }
  return paths;
}

void main() {
  // slang은 빠진 키를 기준 언어(ko)로 보여 준다. 새로 넣은 언어는 한국어가 섞여 나오지 않도록 ko와 키가 같아야 한다
  for (final language in [AppLanguage.th, AppLanguage.id]) {
    test('${language.code} has exactly the keys of ko', () {
      final ko = _keyPaths(AppLanguage.ko);
      final keys = _keyPaths(language);

      expect(ko.length, greaterThan(1000));
      expect(ko.difference(keys), isEmpty, reason: 'missing in ${language.code}');
      expect(keys.difference(ko), isEmpty, reason: 'not in ko');
    });
  }
}
