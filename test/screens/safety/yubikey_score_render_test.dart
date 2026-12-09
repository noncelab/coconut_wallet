import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/safety/safety_inputs.dart';
import 'package:coconut_wallet/model/safety/safety_state.dart';
import 'package:coconut_wallet/model/safety/wallet_health_report.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/screens/safety/wallet_health_screen.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/safety/safety_engine.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_score_gauge.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OffsetLayer, RenderParagraph, RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../../fixtures/thai_test_font.dart';
import '../../fixtures/yubikey/yubikey_render.dart';
import '../../model/safety/safety_fixtures.dart' as f;
import '../../services/safety/safety_fakes.dart' show safetyWallet;
import 'wallet_health_fixtures.dart' as wh;

const _destination = String.fromEnvironment('YUBIKEY_PR63_RENDER_DIR');
const _frames = String.fromEnvironment('YUBIKEY_PR63_FRAME_DIR');
const _m15Renders = String.fromEnvironment('YUBIKEY_M15_RENDER_DIR');
const _japaneseFallback = yubikeyRenderJapaneseFont == '' ? null : ['YubikeyRenderJapanese'];
const _sheet = Key('wallet-health-about-sheet');

WalletHealthReport _report(bool lockOn, {bool perfect = true, bool subscriptionExpired = false}) =>
    SafetyEngine.evaluate(
      f.inputs(
        wallets: [
          f.wallet(
            1,
            balance: f.btc,
            backupVerified: true,
            txs: [f.tx('received', type: TransactionType.received, height: 900)],
            reused: perfect ? [] : ['a', 'b', 'c'],
            dust: perfect ? [] : ['1', '2', '3'],
          ),
        ],
        state: SafetyState(baselines: {1: f.baseline()}),
        now: DateTime.now(),
        yubikeyLockOn: lockOn,
        yubikeySubscriptionExpired: subscriptionExpired,
        update: perfect ? AppUpdateStatus.upToDate : AppUpdateStatus.available,
      ),
    );

Finder _text(String value) =>
    find.byWidgetPredicate((widget) => widget is Text && widget.data?.replaceAll('\u2060', '') == value);

Future<void> _openScore(
  WidgetTester tester,
  WalletHealthReport report,
  GlobalKey renderKey, {
  bool reduceMotion = false,
  AppLocale locale = AppLocale.ko,
  double width = 390,
  double textScale = 1,
  PremiumState premium = const PremiumState(PremiumStatus.none),
}) async {
  await wh.pumpWalletHealthApp(
    tester,
    Builder(
      builder:
          (context) => Scaffold(
            body: TextButton(
              onPressed: () => WalletHealthScreen.open(context, source: WalletHealthEntry.homeChip),
              child: const Text('Open Wallet Health'),
            ),
          ),
    ),
    report: report,
    variant: CoconutThemeVariant.dark,
    locale: locale,
    width: width,
    height: 844,
    textScale: textScale,
    fontFamilyFallback: locale == AppLocale.ja ? _japaneseFallback : null,
    reduceMotion: reduceMotion,
    premium: premium,
    wallets: [safetyWallet(hot: true, backedUp: true)],
    rescue: wh.FakeRescueReady(),
    renderKey: renderKey,
    settle: false,
  );
  await tester.tap(find.text('Open Wallet Health'));
  await tester.pumpAndSettle();
}

Future<Uint8List> _gaugePixels(WidgetTester tester, GlobalKey key, Rect bounds) async {
  final capture = await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
    final layer = boundary.debugLayer! as OffsetLayer;
    final image = await layer.toImage(bounds);
    try {
      return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  });
  return capture!;
}

Future<void> _openScoreExplanation(WidgetTester tester, GlobalKey key, {bool captureTransition = false}) async {
  await tester.tap(find.byKey(const Key('wallet-health-info')));
  await tester.pump();
  if (captureTransition && _frames.isNotEmpty) {
    for (final t in [80, 90, 100]) {
      await tester.pump(Duration(milliseconds: t));
      await saveYubikeyRender(tester, key, 'about-t$t', destination: _frames);
    }
  }
  await tester.pumpAndSettle();
  final note = find.byKey(const Key('wallet-health-formula-note'));
  final scrollable = find.descendant(of: find.byKey(_sheet), matching: find.byType(Scrollable));
  await tester.scrollUntilVisible(note, 120, scrollable: scrollable, maxScrolls: 25);
  await Scrollable.ensureVisible(tester.element(note), alignment: 0.83);
  await tester.pumpAndSettle();
  expect(note.hitTestable(), findsOneWidget);
  expect(find.byKey(const Key('wallet-health-formula-final')).hitTestable(), findsOneWidget);
}

void main() {
  setUpAll(() async {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    await loadYubikeyRenderFonts();
    await loadThaiTestFont();
  });
  tearDownAll(() => VisibilityDetectorController.instance.updateInterval = const Duration(milliseconds: 500));

  setUp(() {
    final previous = NetworkType.currentNetworkType;
    addTearDown(() => NetworkType.setNetworkType(previous));
    NetworkType.setNetworkType(NetworkType.mainnet);
  });

  for (final (network, lockOn, label) in [
    (NetworkType.mainnet, false, '유비키 잠금 +2점 · Coconut Care+'),
    (NetworkType.regtest, false, '유비키 잠금 +2점'),
    (NetworkType.mainnet, true, '유비키 잠금 켜짐 +2점'),
    (NetworkType.regtest, true, '유비키 잠금 켜짐 +2점'),
  ]) {
    testWidgets('Wallet Health shows the approved hint on $network with lock on = $lockOn', (tester) async {
      NetworkType.setNetworkType(network);
      await _openScore(tester, _report(lockOn), GlobalKey(), reduceMotion: true);
      final hint = _text(label);
      expect(hint.hitTestable(), findsOneWidget);
      final checked = _text('지갑 1개 점검 · 1개 자금 보유');
      final category = find.byKey(const Key('wallet-health-category-recovery'));
      expect(tester.getRect(hint).top, greaterThan(tester.getRect(checked).bottom));
      expect(tester.getRect(hint).bottom, lessThan(tester.getRect(category).top));
    });
  }

  for (final (locale, unit) in [
    (AppLocale.ko, '점'),
    (AppLocale.en, 'points'),
    (AppLocale.de, 'Punkte'),
    (AppLocale.ja, '点'),
    (AppLocale.es, 'puntos'),
  ]) {
    for (final lockOn in [false, true]) {
      testWidgets('the bonus and its unit share a line at 320 dp × 2 in ${locale.name}, lock on = $lockOn', (
        tester,
      ) async {
        final key = GlobalKey();
        await _openScore(tester, _report(lockOn), key, locale: locale, width: 320, textScale: 2, reduceMotion: true);
        final hero = t.wallet_health.hero;
        final label = lockOn ? hero.yubikey_bonus_active : '${hero.yubikey_bonus_offer} · ${t.premium.name}';
        final hint = _text(label.replaceAll('\u2060', ''));
        expect(hint.hitTestable(), findsOneWidget);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: hint, matching: find.byType(RichText)),
        );
        final text = paragraph.text.toPlainText();
        final start = text.indexOf('+');
        final end = text.indexOf(unit, start) + unit.length;
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: end),
          boxHeightStyle: ui.BoxHeightStyle.max,
        );
        expect(boxes.map((box) => box.top).toSet(), hasLength(1), reason: text);
        if (locale == AppLocale.de && !lockOn) {
          await saveYubikeyRender(tester, key, 'hint-de-320-2x', destination: _frames);
        }
      });
    }
  }

  for (final reduceMotion in [false, true]) {
    testWidgets('rechecking fades the entry glow, reduced motion = $reduceMotion', (tester) async {
      final key = GlobalKey();
      await _openScore(tester, _report(true), key, reduceMotion: reduceMotion);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 600));

      final gauge = find.byType(HealthGauge);
      final bounds = tester.getRect(gauge);
      dynamic painter() =>
          tester.widget<CustomPaint>(find.descendant(of: gauge, matching: find.byType(CustomPaint)).first).painter;
      expect(painter().glow, reduceMotion ? isNull : isNotNull);
      if (!reduceMotion) await saveYubikeyRender(tester, key, 'recheck-before', destination: _frames);

      await tester.tap(_text(t.wallet_health.summary.check_again));
      await tester.pump();
      expect(_text(t.wallet_health.summary.checking), findsWidgets);
      if (reduceMotion) {
        expect(painter().glow, isNull);
        expect(painter().sweep, isNull);
        final still = await _gaugePixels(tester, key, bounds);
        await tester.pump(const Duration(milliseconds: 220));
        expect(listEquals(still, await _gaugePixels(tester, key, bounds)), isTrue);
      } else {
        expect(painter().glow, isNotNull, reason: 'The first checking frame keeps the active glow.');
        expect(painter().glowOpacity, 1.0);
        await saveYubikeyRender(tester, key, 'recheck-000', destination: _frames);
        await tester.pump();
        var priorOpacity = 1.0;
        for (final elapsed in [55, 110, 165]) {
          await tester.pump(const Duration(milliseconds: 55));
          expect(painter().glow, isNotNull);
          final opacity = painter().glowOpacity as double;
          expect(opacity, allOf(greaterThan(0), lessThan(priorOpacity)));
          expect(tester.getRect(gauge), bounds);
          priorOpacity = opacity;
          await saveYubikeyRender(tester, key, 'recheck-$elapsed', destination: _frames);
        }
        await tester.pump(const Duration(milliseconds: 55));
        expect(painter().glowOpacity, closeTo(0, 1e-9));
        await saveYubikeyRender(tester, key, 'recheck-220', destination: _frames);
        await tester.pump(const Duration(milliseconds: 16));
        expect(painter().glow, isNull);
      }
      await tester.pump(const Duration(milliseconds: 1200));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(painter().glow, isNull);
    });
  }

  for (final (locale, hint) in [
    (AppLocale.ko, '유비키 잠금 켜짐 · 구독 만료'),
    (AppLocale.en, 'YubiKey Lock on · Subscription expired'),
    (AppLocale.de, 'YubiKey-Sperre an · Abo abgelaufen'),
    (AppLocale.ja, 'YubiKeyロック オン · サブスクリプション期限切れ'),
    (AppLocale.es, 'Bloqueo con YubiKey activado · Suscripción vencida'),
  ]) {
    testWidgets('M15 confirmed expiry reaches the score, hint, glow and formula in ${locale.name}', (tester) async {
      final key = GlobalKey();
      await _openScore(
        tester,
        _report(true, subscriptionExpired: true),
        key,
        locale: locale,
        premium: const PremiumState(PremiumStatus.expired),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));

      final gauge = find.byType(HealthGauge);
      final paint = find.descendant(of: gauge, matching: find.byType(CustomPaint)).first;
      final dynamic painter = tester.widget<CustomPaint>(paint).painter;
      final hasGlow = painter.glow != null;
      if (locale == AppLocale.ko) {
        await saveYubikeyRender(tester, key, 'glow-ko', destination: _m15Renders);
      }
      await tester.pumpAndSettle();
      final showsScore = find.descendant(of: gauge, matching: find.text('98')).hitTestable().evaluate().isNotEmpty;
      final showsHint = _text(hint).hitTestable().evaluate().isNotEmpty;
      await saveYubikeyRender(tester, key, 'score-${locale.name}', destination: _m15Renders);

      await _openScoreExplanation(tester, key);
      final total = tester.widget<Text>(find.byKey(const Key('wallet-health-formula-final'))).data;
      final hasBonusRow = find.byKey(const Key('wallet-health-formula-yubikey-bonus')).evaluate().isNotEmpty;
      final formulaNote = tester.widget<Text>(find.byKey(const Key('wallet-health-formula-note'))).data!;
      expect(formulaNote.replaceAll('\u2060', ''), contains(t.wallet_health.about.formula_yubikey_expiry_rule));
      await saveYubikeyRender(tester, key, 'explanation-${locale.name}', destination: _m15Renders);
      expect((showsScore, showsHint, hasGlow, total, hasBonusRow), (true, true, false, '98', false));
    });
  }

  for (final (lockOn, reduceMotion) in [(true, false), (true, true), (false, false)]) {
    final shouldGlow = lockOn && !reduceMotion;
    testWidgets('YubiKey gauge moves once with lock on = $lockOn and reduced motion = $reduceMotion', (tester) async {
      final key = GlobalKey();
      await _openScore(tester, _report(lockOn), key, reduceMotion: reduceMotion);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump();

      final gauge = find.byType(HealthGauge);
      final category = find.byKey(const Key('wallet-health-category-recovery'));
      final bounds = tester.getRect(gauge);
      final categoryBounds = tester.getRect(category);
      final samples = <int, Uint8List>{};
      // The first tick starts the two-second controller. Sample through its next settled frame.
      for (var frame = 0; frame <= 41; frame++) {
        if (frame > 0) await tester.pump(const Duration(milliseconds: 50));
        expect(tester.getRect(gauge), bounds);
        expect(tester.getRect(category), categoryBounds);
        if (frame == 0 || frame == 10 || frame == 25 || frame == 41) {
          samples[frame] = await _gaugePixels(tester, key, bounds);
        }
        if (shouldGlow && _frames.isNotEmpty) {
          await saveYubikeyRender(tester, key, 'glow-${frame.toString().padLeft(3, '0')}', destination: _frames);
        }
      }
      expect(listEquals(samples[0], samples[41]), isTrue);
      expect(listEquals(samples[0], samples[10]), !shouldGlow);
      expect(listEquals(samples[10], samples[25]), !shouldGlow);
      await tester.pump(const Duration(seconds: 3));
      expect(listEquals(await _gaugePixels(tester, key, bounds), samples[41]), isTrue);

      if (shouldGlow) {
        // The sliver may dispose the gauge far offscreen, but this is still the same Wallet Health route.
        final scroll = tester.state<ScrollableState>(find.byType(Scrollable)).position;
        scroll.jumpTo(scroll.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(gauge, findsNothing);
        scroll.jumpTo(0);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1600));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
        expect(listEquals(await _gaugePixels(tester, key, bounds), samples[41]), isTrue);
      }
    });
  }

  for (final (lockOn, score) in [(false, 98), (true, 100)]) {
    testWidgets('Wallet Health displays $score with the YubiKey lock ${lockOn ? 'on' : 'off'}', (tester) async {
      final key = GlobalKey();
      await _openScore(tester, _report(lockOn), key);
      final gauge = find.byType(HealthGauge);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      final bounds = tester.getRect(gauge);
      final readings = <int>[];
      for (final t in [100, 160, 240, 400, 800]) {
        await tester.pump(Duration(milliseconds: t));
        expect(tester.getRect(gauge), bounds);
        final number = find.descendant(
          of: gauge,
          matching: find.byWidgetPredicate((widget) => widget is Text && int.tryParse(widget.data ?? '') != null),
        );
        readings.add(int.parse(tester.widget<Text>(number).data!));
        if (lockOn) await saveYubikeyRender(tester, key, 'score-t$t', destination: _frames);
      }
      expect(readings.toSet().length, greaterThan(1));
      expect(readings, orderedEquals([...readings]..sort()));
      await tester.pumpAndSettle();
      expect(find.descendant(of: gauge, matching: find.text('$score')).hitTestable(), findsOneWidget);
      await saveYubikeyRender(tester, key, lockOn ? 'score-lock-on' : 'score-lock-off', destination: _destination);

      await _openScoreExplanation(tester, key, captureTransition: lockOn);
      await saveYubikeyRender(
        tester,
        key,
        lockOn ? 'score-explanation' : 'score-explanation-lock-off',
        destination: _destination,
      );
    });
  }

  testWidgets('the explanation shows how a weighted score of 88 becomes 90', (tester) async {
    final key = GlobalKey();
    await _openScore(tester, _report(true, perfect: false), key, reduceMotion: true);
    await _openScoreExplanation(tester, key);
    final total = find.byKey(const Key('wallet-health-formula-final'));
    expect(tester.widget<Text>(total).data, '90');
    await saveYubikeyRender(tester, key, 'score-explanation-88-to-90', destination: _destination);
  });

  for (final (locale, width, scale, name) in [
    for (final locale in AppLocale.values)
      (locale, 390.0, 1.0, locale == AppLocale.ko ? 'premium-comparison' : 'premium-comparison-${locale.name}'),
    (AppLocale.de, 320.0, 2.0, 'premium-comparison-de-320-2x'),
  ]) {
    testWidgets('Premium comparison shows the full note in ${locale.name}, ${width.toInt()} dp at ${scale}x', (
      tester,
    ) async {
      if (locale == AppLocale.th && !hasThaiTestFont) {
        markTestSkipped('The macOS Thonburi fixture font is unavailable');
        return;
      }
      final key = GlobalKey();
      final premium = FakeEntitlementService(
        products: [
          PremiumProduct(
            config: kPlayStorePremiumProducts.first,
            price: switch (locale) {
              AppLocale.ko => '₩39,000',
              AppLocale.ja => '￥4,000',
              AppLocale.en => '\$29.99',
              AppLocale.de || AppLocale.es => '29,99 €',
              AppLocale.th => '฿999.00',
              AppLocale.id => 'Rp 499.000',
            },
          ),
        ],
      );
      addTearDown(premium.dispose);
      await wh.pumpWalletHealthApp(
        tester,
        Builder(
          builder:
              (context) => Scaffold(
                body: TextButton(
                  onPressed: () => PremiumPaywallScreen.open(context, source: PaywallSource.subscription),
                  child: const Text('Open Premium'),
                ),
              ),
        ),
        extra: [Provider<EntitlementService>.value(value: premium)],
        variant: CoconutThemeVariant.dark,
        locale: locale,
        width: width,
        height: 844,
        textScale: scale,
        fontFamilyFallback: switch (locale) {
          AppLocale.ja => _japaneseFallback,
          AppLocale.th => const [thaiTestFontFamily],
          _ => null,
        },
        renderKey: key,
      );

      await tester.tap(find.text('Open Premium'));
      await tester.pumpAndSettle();
      final note = _text(t.premium.paywall.compare_note);
      if (locale == AppLocale.th) expectThaiGlyphs(tester, note);
      if (scale == 1) {
        final heading = _text(t.premium.paywall.compare_title);
        await Scrollable.ensureVisible(tester.element(heading));
        await tester.pumpAndSettle();
        expect(heading.hitTestable(), findsOneWidget);
        // 비교표가 Premium 기능을 모두 담아 길어졌다: 안내문은 표 아래로 더 내려가야 보인다
        await Scrollable.ensureVisible(tester.element(note), alignment: 0.78);
        await tester.pumpAndSettle();
      } else {
        await Scrollable.ensureVisible(tester.element(note), alignment: 0.78);
        await tester.pumpAndSettle();
      }
      final scrollable = tester.getRect(find.byType(Scrollable));
      final paragraph = tester.getRect(note);
      expect(paragraph.left, greaterThanOrEqualTo(scrollable.left));
      expect(paragraph.right, lessThanOrEqualTo(scrollable.right));
      expect(paragraph.top, greaterThan(scrollable.top));
      expect(paragraph.bottom, lessThan(scrollable.bottom));
      expect(note.hitTestable(), findsOneWidget);
      await saveYubikeyRender(tester, key, name, destination: _m15Renders.isEmpty ? _destination : _m15Renders);
    });
  }
}
