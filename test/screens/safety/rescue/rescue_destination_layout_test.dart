import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../fixtures/cjk_test_font.dart';
import '../../../fixtures/thai_test_font.dart';
import '../safety_test_harness.dart' show useLocale;
import 'rescue_ready_fixture.dart';

void main() {
  test('영어 목적지 설정과 제외 사유에 같은 목적지 이름을 쓴다', () {
    final copy = AppLocale.en.translations.premium.rescue;
    final name = copy.destination.toLowerCase();
    expect(copy.premium_note, contains('an $name'));
    expect(copy.picker_unavailable, contains('an $name'));
  });

  test('일본어 만료 안내에는 다른 구독 안내와 같은 용어를 쓴다', () {
    final copy = AppLocale.ja.translations.premium.rescue;
    expect(copy.picker_subscription, contains('サブスクリプション'));
    expect(copy.picker_clear_only, contains('サブスクリプション'));
  });

  group('목적지 카드 실제 글꼴', () {
    setUpRescueScreen();
    setUpAll(loadDestinationFonts);

    Finder verticalList(Finder list) => find.descendant(
      of: list,
      matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down),
    );

    Finder expectClearInView(WidgetTester tester, Finder list) {
      final card = find.byKey(const Key('rescue-destination-off'));
      final title = find.descendant(of: card, matching: plainText(t.premium.rescue.picker_clear));
      expect(title.hitTestable(), findsOneWidget);
      expect(tester.getBottomLeft(title).dy, lessThanOrEqualTo(tester.getBottomLeft(list).dy));
      return title;
    }

    void expectWalletName(WidgetTester tester, Finder card, String name, {required bool ellipsized}) {
      final title = find.descendant(of: card, matching: plainText(name));
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: title, matching: find.byType(RichText)),
      );
      if (ellipsized) {
        expect(paragraph.maxLines, 1);
        expect(paragraph.overflow, TextOverflow.ellipsis);
      }
      expect(paragraph.didExceedMaxLines, ellipsized);
      expect(tester.getSemantics(card).label.replaceAll('\u2060', ''), contains(name));
    }

    for (final locale in AppLocale.values) {
      testWidgets('${locale.name} 만료 후 제외된 현재 목적지의 사유와 지우기 카드를 첫 화면에서 읽는다', (tester) async {
        final name = await pumpLongDestination(tester, locale, expired: true, bsmsMismatch: true);
        final excluded = find.byKey(const Key('rescue-excluded-2'));
        expectWalletName(tester, excluded, name, ellipsized: true);
        final reason = plainText(t.wallet_health.check.bsms_backup.issue_mismatch);
        expect(find.descendant(of: excluded, matching: reason).hitTestable(), findsOneWidget);
        final list = find.byKey(const Key('rescue-destination-list'));
        await tester.tap(expectClearInView(tester, list));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('rescue-destination-confirm')));
        await tester.pumpAndSettle();
        expect(rescue.destinationOf(1), isNull);
        expect(store.state.rescue[1]?.draft, isNull);
        await tester.pump(const Duration(seconds: 4));
      }, skip: !hasDestinationFont(locale));
    }

    for (final (locale, repeats) in [(AppLocale.ko, 3), for (final locale in AppLocale.values) (locale, 7)]) {
      for (final expired in [false, true]) {
        testWidgets('긴 지갑 이름 ${locale.name} $repeats회, 만료 $expired: 목록에서 선택하고 저장하거나 지운다', (tester) async {
          final longName = await pumpLongDestination(tester, locale, expired: expired, repeats: repeats);
          final list = find.byKey(const Key('rescue-destination-list'));
          final confirm = find.byKey(const Key('rescue-destination-confirm'));
          final card = find.byKey(const Key('rescue-destination-wallet:2'));
          expectWalletName(tester, card, longName, ellipsized: expired);
          if (expired) {
            expectClearInView(tester, list);
          } else {
            await tester.tapAt(tester.getRect(list).intersect(tester.getRect(card)).topLeft + const Offset(30, 25));
            await tester.pumpAndSettle();
          }
          final controller = tester.widget<DraggableScrollableSheet>(find.byType(DraggableScrollableSheet)).controller!;
          for (final height in [0.9, 0.6]) {
            controller.jumpTo(height);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(controller.size, closeTo(height, 0.011));
            expect(tester.getSize(list).height, greaterThan(kMinInteractiveDimension));
            expect(
              find.descendant(
                of: confirm,
                matching: plainText(
                  expired
                      ? t.premium.rescue.picker_clear
                      : t.premium.rescue.picker_set(name: TextUtils.ellipsisIfLonger(longName)),
                ),
              ),
              findsOneWidget,
            );
            expect(confirm.hitTestable(), findsOneWidget);
            if (!expired) {
              expect(tester.getSemantics(confirm).label, contains(longName));
            }
          }
          if (expired) {
            final off = find.byKey(const Key('rescue-destination-off'));
            final clearTitle = find.descendant(of: off, matching: plainText(t.premium.rescue.picker_clear));
            await tester.scrollUntilVisible(clearTitle, 80, scrollable: verticalList(list));
            await tester.pumpAndSettle();
            await Scrollable.ensureVisible(tester.element(clearTitle), alignment: 0.5);
            await tester.pumpAndSettle();
            expect(clearTitle.hitTestable(), findsOneWidget);
            await tester.tap(clearTitle);
            await tester.pumpAndSettle();
          }
          await tester.tap(confirm);
          await tester.pumpAndSettle();
          expect(rescue.destinationOf(1)?.walletId, expired ? isNull : 2);
          if (expired) expect(store.state.rescue[1]?.draft, isNull);
          await tester.pump(const Duration(seconds: 4));
        }, skip: !hasDestinationFont(locale));
      }
    }

    for (final locale in [AppLocale.en, AppLocale.es, AppLocale.th]) {
      testWidgets('${locale.name} 질문은 시스템 글자 크기를 따른다', (tester) async {
        useLocale(locale);
        await pumpScreen(
          tester,
          CoconutThemeVariant.light,
          walletId: 1,
          size: const Size(320, 568),
          fontFamilyFallback: destinationFontFallback(locale),
        );
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        for (final scale in [1.0, 2.0]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          await tester.pumpAndSettle();
          final question = plainText(t.premium.rescue.picker_question);
          final title = tester.renderObject<RenderParagraph>(question);
          expect(tester.getSemantics(question).getSemanticsData().flagsCollection.isHeader, isTrue);
          if (scale == 2) expect(title.size.height, greaterThan(56));
          final fontSize = title.textScaler.scale(title.text.style!.fontSize!);
          final shown = (title.localToGlobal(Offset(0, fontSize)) - title.localToGlobal(Offset.zero)).distance;
          expect(shown, closeTo(14 * scale, 0.1));
          expect(title.didExceedMaxLines, isFalse);
        }
      }, skip: !hasDestinationFont(locale));
    }

    testWidgets('목적지에서 제외한 이유는 주소 불일치와 사용 주의를 구분한다', (tester) async {
      await pumpExcludedDestinations(tester);
      for (final (id, reason) in [
        (2, t.wallet_health.check.watch_only_verify.issue_mismatch),
        (4, t.premium.rescue.picker_caution),
        (8, t.wallet_health.check.bsms_backup.issue_mismatch),
        (9, t.premium.rescue.picker_unsafe_key),
      ]) {
        final card = find.byKey(Key('rescue-excluded-$id'));
        await tester.scrollUntilVisible(
          card,
          120,
          scrollable: find.descendant(
            of: find.byKey(const Key('rescue-destination-list')),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.descendant(of: card, matching: plainText(reason)), findsOneWidget);
        expect(tester.getSemantics(card).getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
      }
    });

    testWidgets('구독 안내에는 배지와 다른 상품명이 없다', (tester) async {
      await pumpRescueWithoutSubscription(tester);
      expect(find.byType(PremiumChip), findsOneWidget);
      expect(
        textOf(tester, find.byKey(const Key('rescue-premium-note'))).data,
        safetyKoText(t.premium.rescue.premium_note),
      );
      for (final locale in AppLocale.values) {
        final note = locale.translations.premium.rescue.premium_note;
        expect(note, isNot(contains('Coconut Care+')), reason: locale.name);
        expect(note, isNot(contains('Premium')), reason: locale.name);
      }
    });

    for (final locale in AppLocale.values) {
      for (final (size, scale) in [(const Size(393, 852), 1.0), (const Size(320, 568), 2.0)]) {
        final frame = '${locale.name}-${size.width.toInt()}x${size.height.toInt()}';
        testWidgets('$frame 목록 끝까지 읽고 목적지를 고를 수 있다', (tester) async {
          final vault = await pumpLocalizedDestination(tester, locale, size, scale);
          final sheet = find.byType(DraggableScrollableSheet);
          final list = find.byKey(const Key('rescue-destination-list'));
          final confirm = find.byKey(const Key('rescue-destination-confirm'));
          expectFirstWalletBelowTitle(tester);
          if (locale == AppLocale.th) expectThaiGlyphs(tester, sheet);
          if (locale == AppLocale.ja) {
            final title = plainText(t.premium.rescue.picker_question);
            final paragraph = tester.renderObject<RenderParagraph>(title);
            expect(await glyphsDiffer(tester, paragraph.text.style!, '緊', '急'), isTrue);
          }
          void checkText() {
            expect(tester.takeException(), isNull);
            for (final p in tester.renderObjectList<RenderParagraph>(
              find.descendant(of: sheet, matching: find.byType(RichText)),
            )) {
              final text = p.text.toPlainText();
              expect(p.didExceedMaxLines, isFalse, reason: text);
              for (final word in RegExp(r'\S+').allMatches(text)) {
                final boxes = p.getBoxesForSelection(TextSelection(baseOffset: word.start, extentOffset: word.end));
                for (final box in boxes) {
                  expect(box.left, greaterThanOrEqualTo(-1), reason: text);
                  expect(box.right, lessThanOrEqualTo(p.size.width + 1), reason: text);
                }
              }
            }
          }

          checkText();
          expect(tester.widget<InlineActionButton>(confirm).isActive, isFalse);

          final target = find.byKey(const Key('rescue-destination-wallet:2'));
          if (target.hitTestable().evaluate().isEmpty) await tester.ensureVisible(target);
          await tester.tap(target);
          await tester.pumpAndSettle();
          expect(tester.widget<InlineActionButton>(confirm).text, t.premium.rescue.picker_set(name: vault.name));
          expect(rescue.destinationOf(1), isNull);

          final scroll = tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable)));
          while (scroll.position.extentAfter > 0) {
            final position = scroll.position;
            position.jumpTo((position.pixels + position.viewportDimension * 0.8).clamp(0, position.maxScrollExtent));
            await tester.pumpAndSettle();
            checkText();
          }
          final last = find.byKey(const Key('rescue-destination-hot:new'));
          expect(tester.getBottomLeft(last).dy, lessThanOrEqualTo(tester.getBottomLeft(list).dy));
          // 카드 하나가 목록보다 길어도 마지막 경고까지 읽고 누를 수 있다.
          final ink = find.descendant(of: last, matching: find.byType(InkWell));
          expect(ink.hitTestable(at: const Alignment(0, 0.9)), findsOneWidget);
          expect(tester.getBottomRight(confirm).dy, lessThanOrEqualTo(size.height - tester.view.padding.bottom));
          expect(confirm.hitTestable(), findsOneWidget);
          await tester.tap(confirm);
          await tester.pumpAndSettle();
          expect(rescue.destinationOf(1)?.walletId, 2);
          await tester.pump(const Duration(seconds: 4));

          premium.emit(const PremiumState(PremiumStatus.expired));
          await tester.pumpAndSettle();
          final source = find.byKey(const Key('rescue-wallet-1'));
          await tester.ensureVisible(source);
          await tester.tap(source);
          await tester.pumpAndSettle();
          expectFirstWalletBelowTitle(tester);
          expectClearInView(tester, list);
          final note = find.byKey(const Key('rescue-destination-premium-note'));
          await tester.scrollUntilVisible(note, 80, scrollable: verticalList(list));
          await tester.pumpAndSettle();
          expect(plainText(t.premium.rescue.picker_clear_only), findsOneWidget);
          checkText();
        }, skip: !hasDestinationFont(locale));
      }
    }
  });
}
