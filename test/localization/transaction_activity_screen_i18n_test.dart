import 'dart:io';

import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:flutter_test/flutter_test.dart';

/// 거래 활동 상세 화면 문구가 6개 언어에 같은 구조로 있는지 확인한다.
Map<String, String> _section(String locale) {
  final lines = File('assets/i18n/$locale.i18n.yaml').readAsLinesSync();
  final start = lines.indexOf('transaction_activity_screen:');
  if (start < 0) throw StateError('$locale: transaction_activity_screen 섹션이 없다');
  final result = <String, String>{};
  for (final line in lines.skip(start + 1)) {
    if (!line.startsWith('  ')) break;
    final match = RegExp(r'^  (\w+): "(.*)"$').firstMatch(line);
    if (match == null) throw StateError('$locale: 해석할 수 없는 줄 "$line"');
    result[match.group(1)!] = match.group(2)!;
  }
  return result;
}

Set<String> _params(String text) => RegExp(r'\$\{(\w+)\}').allMatches(text).map((m) => m.group(1)!).toSet();

void main() {
  final ko = _section('ko');

  for (final locale in ['en', 'de', 'es', 'ja', 'th']) {
    group(locale, () {
      final other = _section(locale);

      test('ko와 같은 키 집합이다', () {
        expect(other.keys.toSet(), ko.keys.toSet());
        expect(other.length, ko.length);
      });

      test('매개변수·줄바꿈 구조가 ko와 같다', () {
        for (final key in ko.keys) {
          expect(_params(other[key]!), _params(ko[key]!), reason: '$locale.$key 매개변수');
          expect(r'\n'.allMatches(other[key]!).length, r'\n'.allMatches(ko[key]!).length, reason: '$locale.$key 줄바꿈');
        }
      });

      test("'·' 구분 표기가 ko와 같다", () {
        for (final key in ko.keys) {
          expect(other[key]!.contains('·'), ko[key]!.contains('·'), reason: '$locale.$key');
        }
      });

      test('금고 대응어를 쓰지 않는다', () {
        for (final entry in other.entries) {
          expect(entry.value.toLowerCase(), isNot(contains('vault')), reason: '$locale.${entry.key}');
          expect(entry.value, isNot(contains('금고')), reason: '$locale.${entry.key}');
        }
      });
    });
  }

  test('생성된 번역이 언어별로 한국어로 대체되지 않고 표시된다', () {
    final koText = AppLocale.ko.buildSync().transaction_activity_screen;
    for (final locale in AppLocale.values.where((l) => l != AppLocale.ko)) {
      final text = locale.buildSync().transaction_activity_screen;
      expect(text.summary_title, isNot(koText.summary_title), reason: locale.name);
      expect(text.amount_unknown, isNot(koText.amount_unknown), reason: locale.name);
      expect(text.organized_unknown_note(count: 2), contains('2'), reason: locale.name);
      expect(text.empty_filter(type: text.filter_sent), contains(text.filter_sent), reason: locale.name);
    }
  });
}
