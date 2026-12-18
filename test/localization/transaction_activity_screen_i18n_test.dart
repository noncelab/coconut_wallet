import 'dart:io';

import 'package:coconut_wallet/app/bootstrap/localization_bootstrap.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/services/home/goal_plan_math.dart';
import 'package:flutter_test/flutter_test.dart';

/// slang.yaml에 선언된 지원 언어 전체(기준 언어 제외)를 읽는다. 언어를 하드코딩하지 않는다.
List<String> _supportedLocales() {
  final text = File('slang.yaml').readAsStringSync();
  final match = RegExp(r'locales:\s*\[(.*?)\]').firstMatch(text)!;
  final base = RegExp(r'base_locale:\s*(\w+)').firstMatch(text)!.group(1)!;
  return match.group(1)!.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty && e != base).toList();
}

/// 거래 활동 상세 화면 문구가 지원 언어 전체에 같은 구조로 있는지 확인한다.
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

/// hodl_insights 안의 goal_* 문자열 키(배열 값 포함)를 읽는다.
Map<String, String> _goalKeys(String locale) {
  final lines = File('assets/i18n/$locale.i18n.yaml').readAsLinesSync();
  final start = lines.indexOf('hodl_insights:');
  if (start < 0) throw StateError('$locale: hodl_insights 섹션이 없다');
  final result = <String, String>{};
  for (final line in lines.skip(start + 1)) {
    if (!line.startsWith('  ')) break;
    final match = RegExp(r'^  (goal_\w+): (.*)$').firstMatch(line);
    if (match != null) result[match.group(1)!] = match.group(2)!;
  }
  return result;
}

Set<String> _params(String text) => RegExp(r'\$\{(\w+)\}').allMatches(text).map((m) => m.group(1)!).toSet();

void main() {
  final ko = _section('ko');

  for (final locale in _supportedLocales()) {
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

  test('지원 언어가 slang.yaml 선언과 생성 코드에서 일치한다', () {
    expect(AppLocale.values.map((l) => l.languageTag).toSet(), {'ko', ..._supportedLocales()});
  });

  test('목표일과 남은 일수의 단수·복수 및 만료 문구를 언어별로 표시한다', () {
    setupPluralResolvers();
    final original = LocaleSettings.currentLocale;
    addTearDown(() => LocaleSettings.setLocaleSync(original));
    final expected = {
      AppLocale.ko: ('D-Day', 'D-1', 'D-60'),
      AppLocale.en: ('Today', '1 day left', '60 days left'),
      AppLocale.ja: ('今日', 'あと1日', 'あと60日'),
      AppLocale.de: ('Heute', 'Noch 1 Tag', 'Noch 60 Tage'),
      AppLocale.es: ('Hoy', 'Queda 1 día', 'Quedan 60 días'),
      AppLocale.id: ('Hari ini', '1 hari lagi', '60 hari lagi'),
      AppLocale.th: ('วันนี้', 'อีก 1 วัน', 'อีก 60 วัน'),
    };
    for (final locale in AppLocale.values) {
      LocaleSettings.setLocaleSync(locale);
      final (today, one, many) = expected[locale]!;
      expect(goalPlanDeadlineLabel(-1), locale.buildSync().hodl_insights.goal_plan_expired);
      expect(goalPlanDeadlineLabel(0), today);
      expect(goalPlanDeadlineLabel(1), one);
      expect(goalPlanDeadlineLabel(60), many);
    }
  });

  test('모으기 횟수 1회와 여러 회를 언어별로 구분한다', () {
    setupPluralResolvers();
    final original = LocaleSettings.currentLocale;
    addTearDown(() => LocaleSettings.setLocaleSync(original));
    final expected = {
      AppLocale.ko: ('총 1회', '총 2회'),
      AppLocale.en: ('1 time in total', '2 times in total'),
      AppLocale.es: ('1 vez en total', '2 veces en total'),
      AppLocale.de: ('Insgesamt 1-mal', 'Insgesamt 2-mal'),
      AppLocale.ja: ('合計1回', '合計2回'),
      AppLocale.th: ('รวม 1 ครั้ง', 'รวม 2 ครั้ง'),
      AppLocale.id: ('Total 1 kali', 'Total 2 kali'),
    };
    for (final locale in AppLocale.values) {
      LocaleSettings.setLocaleSync(locale);
      final (one, many) = expected[locale]!;
      expect(t.hodl_insights.goal_plan_count(n: 1), one);
      expect(t.hodl_insights.goal_plan_count(n: 2), many);
    }
  });

  group('hodl_insights goal_* 키', () {
    final ko = _goalKeys('ko');
    for (final locale in _supportedLocales()) {
      test('$locale: ko와 같은 키 집합이고 매개변수 구조가 같다', () {
        final other = _goalKeys(locale);
        expect(other.keys.toSet(), ko.keys.toSet());
        for (final key in ko.keys) {
          expect(_params(other[key]!), _params(ko[key]!), reason: '$locale.$key 매개변수');
        }
      });
    }
  });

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
