import 'dart:async';
import 'dart:math';

import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/screens/common/flutter_hot_wallet_authenticator.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_enable_screen.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_enabled_screen.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_recovery_code_screen.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/services/security/yubikey_recovery_code.dart';
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/bottom_action_bar.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_guide.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_sheet.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_recovery_reveal.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_registration_guide.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:provider/provider.dart';

import '../../../fixtures/yubikey/yubikey_fakes.dart';
import '../../../fixtures/yubikey/yubikey_render.dart';

part 'yubikey_pr4c_visuals.dart';
part 'yubikey_connection_visuals.dart';
part 'yubikey_registration_visuals.dart';
part 'yubikey_completion_visuals.dart';

const _output = String.fromEnvironment('YUBIKEY_PR4_RENDER_DIR');
const _connectionStep = Duration(milliseconds: 60);
const _waitingFrames = 112;
const _activeFrames = 24;
const _themes = [CoconutThemeVariant.dark, CoconutThemeVariant.light];

double _paintedOpacity(Finder finder) {
  var highest = 0.0;
  for (final element in finder.evaluate()) {
    var opacity = 1.0;
    element.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is FadeTransition) opacity *= widget.opacity.value;
      if (widget is Opacity) opacity *= widget.opacity;
      return opacity > 0;
    });
    highest = max(highest, opacity);
  }
  return highest;
}

const _groups = ['A0B1', '2C3D', '4E5F', '6071', '82A3', 'B4C5', 'D6E7', 'F809'];

class _RenderDraft extends Fake implements YubikeyRecoveryCode {
  @override
  String get display => _groups.join('-');
  @override
  void dispose() {}
}

Future<GlobalKey> _mount(
  WidgetTester tester,
  Widget page, {
  AppLocale locale = AppLocale.ko,
  CoconutThemeVariant variant = CoconutThemeVariant.dark,
  double width = 390,
  double height = 844,
  double scale = 1,
  bool disabledAnimations = false,
  bool screenReader = false,
  AuthProvider? auth,
}) async {
  await tester.runAsync(loadYubikeyRenderFonts);
  LocaleSettings.setLocaleSync(locale);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final boundary = GlobalKey();
  final navigator = GlobalKey<NavigatorState>();
  final theme = buildCoconutThemeData(variant: variant);
  final app = MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme.copyWith(
      textTheme: theme.textTheme.apply(
        fontFamily: 'Pretendard',
        fontFamilyFallback: yubikeyRenderJapaneseFont.isEmpty ? null : const ['YubikeyRenderJapanese'],
      ),
    ),
    locale: locale.flutterLocale,
    supportedLocales: AppLocaleUtils.supportedLocales,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    navigatorKey: navigator,
    home: const SizedBox.shrink(),
    builder:
        (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: disabledAnimations,
            accessibleNavigation: screenReader,
            padding: const EdgeInsets.only(top: 25, bottom: 20),
          ),
          child: child!,
        ),
  );
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: auth == null ? app : ChangeNotifierProvider<AuthProvider>.value(value: auth, child: app),
    ),
  );
  unawaited(
    navigator.currentState!.push<void>(
      PageRouteBuilder<void>(transitionDuration: Duration.zero, pageBuilder: (_, _, _) => page),
    ),
  );
  await tester.pump();
  return boundary;
}

Future<void> _save(WidgetTester tester, GlobalKey key, String name, {String destination = _output}) =>
    saveYubikeyRender(tester, key, name, destination: destination);

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pump();
}

YubikeyEnableScreen _setup({bool blocked = false}) => YubikeyEnableScreen(
  service: YubikeyLockService.forTesting(
    repository: YubikeyLockRepository(storage: FakeLockStorage()),
    platform: YubikeyPlatform.withRandom(Random(4)),
  ),
  requirements: () => (subscriptionIsActive: true, hasPin: !blocked, allHotWalletsBackedUp: !blocked),
  authenticateLocal: (_) async => true,
);

void _expectSettled(int count) {
  for (var i = 0; i < _groups.length; i++) {
    expect(find.byKey(ValueKey('yubikey-recovery-group-$i')), i < count ? findsOneWidget : findsNothing);
  }
}

void main() {
  testWidgets('each word in the German connection step fits at 320dp and 2x', (tester) async {
    final boundary = await _mount(
      tester,
      _setup(),
      locale: AppLocale.de,
      variant: CoconutThemeVariant.light,
      width: 320,
      scale: 2,
      disabledAnimations: true,
    );
    final copy = t.yubikey_lock.enrollment_flow.step_key;
    final label = find.text(copy);
    final style = tester.widget<Text>(label).style;
    final availableWidth = tester.getSize(label).width;
    for (final word in copy.split(' ')) {
      final painter = TextPainter(
        text: TextSpan(text: word, style: style),
        textDirection: TextDirection.ltr,
        textScaler: const TextScaler.linear(2),
        maxLines: 1,
      )..layout();
      expect(painter.width, lessThanOrEqualTo(availableWidth), reason: word);
      painter.dispose();
    }
    await _save(tester, boundary, 'registration-german-light-320-2x');
  });
  _pr4cVisuals();
  _connectionVisuals();
  _registrationVisuals();
  _completionVisuals();
  testWidgets('H reveal settles groups 01 to 08, with only complete groups in semantics', (tester) async {
    final semantics = tester.ensureSemantics();
    final boundary = await _mount(tester, YubikeyRecoveryCodeScreen(draft: _RenderDraft(), onConfirmed: (_) {}));
    await tester.pump();
    _expectSettled(0);
    expect(find.bySemanticsLabel('A 0 B 1'), findsNothing);
    await _save(tester, boundary, '.frames/recovery/000');
    for (var time = 40; time <= 1240; time += 40) {
      await tester.pump(const Duration(milliseconds: 40));
      _expectSettled(time < 440 ? 0 : (1 + (time - 440) ~/ 80).clamp(1, 8));
      await _save(tester, boundary, '.frames/recovery/${(time ~/ 40).toString().padLeft(3, '0')}');
    }
    expect(find.bySemanticsLabel('A 0 B 1'), findsOneWidget);
    semantics.dispose();
    await _save(tester, boundary, 'recovery-show-ko-dark');
    await _tap(tester, t.yubikey_lock.recovery.new_code);
    await tester.pumpAndSettle();
    await _save(tester, boundary, 'recovery-reroll-ko-dark');
  });

  for (final mode in ['media', 'screen-reader', 'ios-reduce-motion']) {
    testWidgets('shows the entire recovery code on the first frame with $mode', (tester) async {
      if (mode == 'ios-reduce-motion') {
        tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(reduceMotion: true);
        addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      }
      await _mount(
        tester,
        const Scaffold(body: YubikeyRecoveryReveal(groups: _groups)),
        disabledAnimations: mode == 'media',
        screenReader: mode == 'screen-reader',
      );
      _expectSettled(8);
    });
  }

  for (final locale in AppLocale.values) {
    for (final variant in [CoconutThemeVariant.light, CoconutThemeVariant.dark]) {
      for (final scale in [1.0, 2.0]) {
        for (final width in [320.0, 390.0]) {
          testWidgets('${locale.name} ${variant.name} ${width.toInt()} ${scale.toInt()}x real font layout', (
            tester,
          ) async {
            final fixture = _RenderDraft();
            final root = await _mount(
              tester,
              YubikeyRecoveryCodeScreen(draft: fixture, onConfirmed: (_) {}),
              locale: locale,
              width: width,
              scale: scale,
              variant: variant,
              disabledAnimations: true,
            );
            await tester.pumpAndSettle();
            final name = '${locale.name}-${variant.name}-${width.toInt()}-${scale.toInt()}x';
            _expectSettled(8);
            final warning = find.text(t.yubikey_lock.recovery.storage_warning);
            expect(warning, findsOneWidget);
            if (locale == AppLocale.ko && width == 390 && scale == 1) {
              final paragraph = tester.renderObject<RenderParagraph>(
                find.descendant(of: warning, matching: find.byType(RichText)),
              );
              final lineTops =
                  paragraph
                      .getBoxesForSelection(
                        TextSelection(baseOffset: 0, extentOffset: paragraph.text.toPlainText().length),
                      )
                      .map((box) => box.top)
                      .toSet();
              expect(lineTops, hasLength(1));
            }
            await _save(tester, root, 'matrix/$name-reveal');
            await _tap(tester, t.yubikey_lock.recovery.written_down);
            await tester.pumpAndSettle();
            expect(find.byType(YubikeyRecoveryReveal), findsNothing);
            expect(find.text(t.yubikey_lock.recovery.confirm_code), findsOneWidget);
            await _save(tester, root, 'matrix/$name-input');
          });
        }
      }
    }
  }

  testWidgets('registration and prerequisite screens render at application text sizes', (tester) async {
    var root = await _mount(tester, _setup());
    await tester.pumpAndSettle();
    await _save(tester, root, 'setup-ko-dark');
    expect(find.byType(YubikeyRegistrationGuide), findsOneWidget);
    root = await _mount(
      tester,
      _setup(blocked: true),
      locale: AppLocale.de,
      variant: CoconutThemeVariant.light,
      width: 320,
      scale: 2,
    );
    await tester.pumpAndSettle();
    expect(find.text(t.yubikey_lock.pin_required), findsOneWidget);
    expect(find.text(t.yubikey_lock.backup_required), findsOneWidget);
    await _save(tester, root, 'setup-requirements-de-light-320-2x');
  });

  for (final transport in YubikeyTransport.values) {
    testWidgets('actual sheet renders ${transport.name} waiting and in-progress native events', (tester) async {
      final hardware = FakeYubikeyNative()..hold = Completer<void>();
      hardware.install();
      final service = YubikeyLockService.forTesting(
        repository: YubikeyLockRepository(storage: FakeLockStorage()),
        platform: YubikeyPlatform.withRandom(Random(4)),
      );
      final auth = _RenderAuth();
      addTearDown(auth.dispose);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/local_auth'),
        (_) async => <String>[],
      );
      final root = await _mount(
        tester,
        YubikeyEnableScreen(
          service: service,
          requirements: () => (subscriptionIsActive: true, hasPin: true, allHotWalletsBackedUp: true),
          authenticateLocal: (context) => FlutterHotWalletAuthenticator(context).authenticate(),
        ),
        auth: auth,
      );
      final copy = t.yubikey_lock;
      await _tap(tester, copy.enrollment_flow.ready_connect);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final id = service.platform.activeRequestId!;
      final sequence = transport.name;
      for (var i = 0; i < _waitingFrames; i++) {
        await tester.pump(_connectionStep);
        expect(find.text(copy.connect), findsOneWidget);
        expect(find.text(copy.usb_touch), findsNothing);
        expect(find.text(copy.nfc_reading), findsNothing);
        await _save(tester, root, '.frames/$sequence/${i.toString().padLeft(3, '0')}');
        if (i == 19 && transport == YubikeyTransport.nfc) await _save(tester, root, 'connect-waiting-ko-dark');
      }
      final nfc = transport == YubikeyTransport.nfc;
      hardware.emit(id, YubikeyPhase.connected.name, transport: sequence);
      await tester.pump();
      await tester.pump(_connectionStep);
      expect(find.text(nfc ? copy.nfc_reading : copy.key_checking), findsOneWidget);
      expect(find.text(copy.usb_touch), findsNothing);
      hardware.emit(id, nfc ? YubikeyPhase.reading.name : YubikeyPhase.touchRequired.name, transport: sequence);
      for (var i = _waitingFrames; i < _waitingFrames + _activeFrames; i++) {
        await tester.pump(_connectionStep);
        expect(find.text(nfc ? copy.nfc_reading : copy.usb_touch), findsOneWidget);
        await _save(tester, root, '.frames/$sequence/${i.toString().padLeft(3, '0')}');
      }
      await _save(tester, root, 'connect-$sequence-ko-dark');

      if (!nfc) {
        await _tap(tester, t.cancel);
        hardware.hold!.complete();
        await tester.pumpAndSettle();
        await tester.pump();
        expect(find.text(copy.setup_cancelled), findsOneWidget);
        await _save(tester, root, 'setup-cancelled-ko-dark');
        await _save(tester, root, '.frames/usb/${_waitingFrames + _activeFrames}');
        return;
      }

      hardware.hold!.complete();
      final pin = find.text(t.pin_check_screen.text);
      for (var frame = 0; frame < 30 && pin.evaluate().isEmpty; frame++) {
        await tester.pump(_connectionStep);
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(pin, findsOneWidget);
      await _save(tester, root, 'pin-check-ko-dark');
      await _save(tester, root, '.frames/nfc/${_waitingFrames + _activeFrames}');
      for (final digit in ['1', '2', '3', '4']) {
        await _tap(tester, digit);
      }
      await tester.pumpAndSettle();
      final draft = tester.widget<YubikeyRecoveryCodeScreen>(find.byType(YubikeyRecoveryCodeScreen)).draft;
      final input = draft.display;
      await _tap(tester, copy.recovery.written_down);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), input);
      await _tap(tester, t.confirm);
      await tester.pumpAndSettle();
      expect(find.text(copy.enabled), findsOneWidget);
      await _save(tester, root, 'enabled-ko-dark');
    });
  }

  testWidgets('expanded Fold width keeps the recovery page centered and readable at 2x', (tester) async {
    final root = await _mount(
      tester,
      YubikeyRecoveryCodeScreen(draft: _RenderDraft(), onConfirmed: (_) {}),
      locale: AppLocale.de,
      width: 720,
      height: 760,
      variant: CoconutThemeVariant.light,
      scale: 2,
      disabledAnimations: true,
    );
    _expectSettled(8);
    final code = tester.getRect(find.byType(YubikeyRecoveryReveal));
    final button = find.byType(InlineActionButton);
    final footer = tester.getRect(button);
    expect(footer.width, 420);
    expect(footer.center.dx, 360);
    expect(footer.left, code.left);
    expect(footer.right, code.right);
    await _save(
      tester,
      root,
      'recovery-fold-de-light-720-2x',
      destination: yubikeyDeltaRenderDir.isEmpty ? _output : yubikeyDeltaRenderDir,
    );
    await _tap(tester, t.yubikey_lock.recovery.written_down);
    await tester.pumpAndSettle();
    expect(find.text(t.yubikey_lock.recovery.confirm_code), findsOneWidget);
    expect(tester.getRect(button), footer);
  });

  testWidgets('returning from the background shows setup again after code issuance', (tester) async {
    FakeYubikeyNative().install();
    final root = await _mount(tester, _setup());
    final copy = t.yubikey_lock;
    await _tap(tester, copy.enrollment_flow.ready_connect);
    await tester.pumpAndSettle();
    expect(find.byType(YubikeyRecoveryCodeScreen), findsOneWidget);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(find.byType(YubikeyRecoveryCodeScreen), findsNothing);
    expect(find.text(copy.setup_cancelled), findsOneWidget);
    await _save(tester, root, 'recovery-background-cancelled-ko-dark');
  });
}

class _RenderAuth extends ChangeNotifier implements AuthProvider {
  @override
  bool get isAuthEnabled => true;
  @override
  Future<bool> isBiometricsAuthValid() async => false;
  @override
  int get pinLength => 4;
  @override
  List<String> getShuffledNumberPad({bool isSettings = false}) => [
    '1',
    '2',
    '3',
    '4',
    '5',
    '6',
    '7',
    '8',
    '9',
    'bio',
    '0',
    '<',
  ];
  @override
  Future<bool> verifyPin(String pin) async => pin == '1234';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
