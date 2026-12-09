import 'dart:ui' show FragmentShader;

import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/screens/premium/premium_intro.dart';
import 'package:coconut_wallet/widgets/features/safety/care_plus_coconut.dart';
import 'package:coconut_wallet/widgets/features/safety/care_plus_mark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('제품 번들에서 홀로그램 셰이더를 읽고 생성할 수 있다', () async {
    final shader = (await CarePlusAura.program)!.fragmentShader();
    shader.dispose();
  });

  testWidgets('움직임 줄이기는 첫 프레임에 준비된 셰이더로 그리고 그대로 유지한다', (tester) async {
    await tester.runAsync(() => CarePlusAura.program);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
        home: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(body: PremiumIntroHero()),
        ),
      ),
    );
    final aura = find.descendant(of: find.byType(CarePlusAura), matching: find.byType(CustomPaint));
    final shaderFrame =
        paints
          ..something((method, arguments) => method == #drawRect && (arguments.last as Paint).shader is FragmentShader);
    expect(aura, shaderFrame);
    final mark = tester.widget<CarePlusHeroMark>(find.byType(CarePlusHeroMark));
    expect(mark.motion.value, 1);
    expect(mark.phase.value, 0);
    await tester.pump(const Duration(seconds: 7));
    expect(aura, shaderFrame);
    expect(mark.phase.value, 0);
  });

  testWidgets('화면을 벗어나면 첫 등장은 완성되고 후광은 보이는 동안만 이어진다', (tester) async {
    final scroll = ScrollController();
    final reduced = ValueNotifier(false);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
      scroll.dispose();
      reduced.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
        builder:
            (context, child) => ValueListenableBuilder<bool>(
              valueListenable: reduced,
              builder:
                  (_, value, _) =>
                      MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: value), child: child!),
            ),
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            child: const Column(children: [PremiumIntroHero(), SizedBox(height: 2200)]),
          ),
        ),
      ),
    );
    await tester.pump();
    final mark = tester.widget<CarePlusHeroMark>(find.byType(CarePlusHeroMark));
    await tester.pump(const Duration(milliseconds: 200));
    expect(mark.motion.value, closeTo(.25, .001));
    scroll.jumpTo(1500);
    await tester.pumpAndSettle();
    expect(mark.motion.value, 1);
    await tester.pump(const Duration(seconds: 10));
    expect(mark.phase.value, 0);
    expect(tester.binding.transientCallbackCount, 0);
    scroll.jumpTo(0);
    await tester.pump();
    expect(mark.motion.value, 1);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(mark.phase.value, closeTo(.25, .001));

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();
    final covered = mark.phase.value;
    await tester.pump(const Duration(seconds: 2));
    expect(mark.phase.value, covered);
    expect(tester.binding.transientCallbackCount, 0);
    navigator.pop();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(mark.phase.value, greaterThan(covered));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final background = mark.phase.value;
    await tester.pump(const Duration(seconds: 7));
    expect(mark.phase.value, background);
    expect(tester.binding.transientCallbackCount, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(mark.phase.value, greaterThan(background));
    reduced.value = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 7));
    expect(mark.phase.value, 0);
    expect(mark.motion.value, 1);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox());
  });
}
