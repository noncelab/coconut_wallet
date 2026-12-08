import 'dart:ui' as ui;

import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:flutter/rendering.dart';
import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/extensions/widget_animation_extensions.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/cjk_test_font.dart';
import '../fixtures/thai_test_font.dart';

double _paintedFontSize(RenderParagraph paragraph) {
  final scaled = paragraph.textScaler.scale(paragraph.text.style!.fontSize!);
  return (paragraph.localToGlobal(Offset(0, scaled)) - paragraph.localToGlobal(Offset.zero)).distance;
}

void main() {
  setUpAll(() async {
    for (final family in ['Pretendard', 'SpaceGrotesk']) {
      final loader = FontLoader(family);
      for (final weight in ['Regular', 'Bold']) {
        loader.addFont(rootBundle.load('assets/fonts/$family-$weight.ttf'));
      }
      await loader.load();
    }
    await loadCjkTestFont();
    await loadThaiTestFont();
  });

  final style = CoconutTypography.heading4_18_Bold.copyWith(
    fontFamilyFallback: const [cjkTestFontFamily, thaiTestFontFamily],
  );
  for (final locale in AppLocale.values) {
    for (final (width, scale) in [(240.0, 1.0), (320.0, 1.0), (240.0, 1.5)]) {
      testWidgets(
        '${locale.languageCode} at ${width}dp ${scale}x matches native title lines and font size',
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          LocaleSettings.setLocaleSync(locale);
          addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));
          final tr = locale.translations;
          for (final text in [
            tr.merge_utxos_screen.select_amount_range,
            tr.merge_utxos_screen.select_merge_method,
            tr.merge_utxos_screen.select_tag,
            tr.split_utxo_screen.question_select_utxo,
            tr.split_utxo_screen.question_select_method,
            tr.split_utxo_screen.question_split_by_amount,
            tr.split_utxo_screen.question_split_evenly,
          ]) {
            final native = locale == AppLocale.ko ? TextUtils.preventLineBreakInsideWords(text) : text;
            await tester.pumpWidget(
              MaterialApp(
                home: Center(
                  child: SizedBox(
                    width: width,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(native, key: const Key('reference'), style: style),
                        KeyedSubtree(
                          key: const Key('animated'),
                          child: text.characterFadeInAnimation(textStyle: style),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final p = tester.renderObject<RenderParagraph>(find.byKey(const Key('reference')));
            final nativeFontSize = _paintedFontSize(p);
            final glyphs =
                tester
                    .elementList(
                      find.descendant(
                        of: find.byKey(const Key('animated')),
                        matching: find.byWidgetPredicate((w) => w is Text && w.data != null),
                      ),
                    )
                    .toList();
            for (final glyph in glyphs) {
              final paragraph = glyph.findRenderObject()! as RenderParagraph;
              expect(
                _paintedFontSize(paragraph),
                closeTo(nativeFontSize, .01),
                reason: '$text / ${paragraph.text.toPlainText()}',
              );
            }
            final actual = glyphs.where((glyph) => (glyph.widget as Text).data!.trim().isNotEmpty).iterator;
            final origin = tester.getTopLeft(find.byKey(const Key('animated')));
            int offset = 0;
            double? firstNative, firstActual;
            for (final c in text.characters) {
              offset = native.indexOf(c, offset);
              final start = offset;
              offset += c.length;
              if (c.trim().isEmpty) continue;
              expect(actual.moveNext(), isTrue);
              final box = actual.current.findRenderObject()! as RenderParagraph;
              expect((actual.current.widget as Text).data, c);
              expect(
                (box.localToGlobal(const Offset(1, 0)) - box.localToGlobal(Offset.zero)).distance,
                closeTo(1, .001),
                reason: '$text / $c',
              );
              final painted = box.localToGlobal(Offset.zero).dy - origin.dy;
              final nativeBox =
                  p
                      .getBoxesForSelection(
                        TextSelection(baseOffset: start, extentOffset: offset),
                        boxHeightStyle: ui.BoxHeightStyle.strut,
                      )
                      .first;
              firstNative ??= nativeBox.bottom;
              firstActual ??= painted;
              expect(
                painted - firstActual,
                closeTo(nativeBox.bottom - firstNative, 1.5),
                reason: '$text / $c • ${locale.name}',
              );
            }
            expect(actual.moveNext(), isFalse);
            expect(tester.takeException(), isNull);
          }
        },
        skip: (locale == AppLocale.ja && !hasCjkTestFont) || (locale == AppLocale.th && !hasThaiTestFont),
      );
    }
  }

  testWidgets('a fitting Korean title keeps the original painted glyph positions', (tester) async {
    const title = '금액 기준을 선택하세요.';
    final reference = CoconutCharacterFadeInAnimation(text: title, textStyle: style);
    final animated = title.characterFadeInAnimation(textStyle: style);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              KeyedSubtree(key: const Key('reference'), child: reference),
              KeyedSubtree(key: const Key('animated'), child: animated),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final c in ['금', '기', '선', '요']) {
      Rect glyph(String key) => tester.getRect(find.descendant(of: find.byKey(Key(key)), matching: find.text(c)));
      final point = glyph('animated').topLeft;
      final original = glyph('reference').topLeft;
      expect(point.dx, closeTo(original.dx, .01), reason: c);
      expect(point.dy, closeTo(original.dy, .01), reason: c);
    }
  });

  for (final outgoing in [false, true]) {
    testWidgets('character opacity and slide match the original at each frame (outgoing=$outgoing)', (tester) async {
      const text = '글 A👩🏽‍💻 B';
      const duration = Duration(milliseconds: 800);
      const delay = Duration(milliseconds: 300);
      const direction = CoconutCharacterFadeSlideDirection.slideDown;
      const curve = Curves.easeOut;
      final reference =
          outgoing
              ? const CoconutCharacterFadeOutAnimation(
                text: text,
                duration: duration,
                delay: delay,
                curve: curve,
                slideDirection: direction,
              )
              : const CoconutCharacterFadeInAnimation(
                text: text,
                duration: duration,
                delay: delay,
                curve: curve,
                slideDirection: direction,
              );
      final animated =
          outgoing
              ? text.characterFadeOutAnimation(
                duration: duration,
                delay: delay,
                curve: curve,
                slideDirection: direction,
              )
              : text.characterFadeInAnimation(
                duration: duration,
                delay: delay,
                curve: curve,
                slideDirection: direction,
              );
      await tester.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              KeyedSubtree(key: const Key('reference'), child: reference),
              KeyedSubtree(key: const Key('animated'), child: animated),
            ],
          ),
        ),
      );
      for (var ms = 0; ms <= 1120; ms += 16) {
        for (final c in ['글', 'A', '👩🏽‍💻', 'B']) {
          (double, double) values(String key) {
            final glyph = find.descendant(of: find.byKey(Key(key)), matching: find.text(c));
            final opacity = tester.widget<Opacity>(find.ancestor(of: glyph, matching: find.byType(Opacity)).first);
            final slide = tester.widget<Transform>(find.ancestor(of: glyph, matching: find.byType(Transform)).first);
            return (opacity.opacity, slide.transform.getTranslation().y);
          }

          final old = values('reference'), current = values('animated');
          expect(current.$1, closeTo(old.$1, 0.000001), reason: 'opacity $ms $c');
          expect(current.$2, closeTo(old.$2, 0.000001), reason: 'slide $ms $c');
        }
        await tester.pump(const Duration(milliseconds: 16));
      }
    });
  }
}
