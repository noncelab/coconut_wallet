import 'dart:async';

import 'package:coconut_design_system/coconut_design_system.dart' show CoconutSwitch;
import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/app.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/number_format_preset.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/common/pin_check_screen.dart';
import 'package:coconut_wallet/screens/settings/app_settings/app_settings_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutPopup;
import 'package:coconut_wallet/widgets/common/buttons/single_button.dart';
import 'package:coconut_wallet/widgets/features/auth/pin/pin_input_pad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../fixtures/yubikey/yubikey_fakes.dart';

class _Auth extends Fake with ChangeNotifier implements AuthProvider {
  @override
  bool isSetPin = true;
  @override
  bool get canCheckBiometrics => false;
  @override
  bool get isSetBiometrics => false;
  @override
  int get pinLength => 4;

  final calls = <String>[];
  Completer<bool>? biometricReply;
  Completer<bool>? verificationReply;

  @override
  List<String> getShuffledNumberPad({bool isSettings = false}) => [for (var n = 0; n < 10; n++) '$n'];

  @override
  Future<bool> isBiometricsAuthValid() async {
    calls.add('biometrics');
    return await biometricReply?.future ?? false;
  }

  @override
  Future<bool> verifyPin(String pin) async {
    calls.add('verify');
    return await verificationReply?.future ?? pin == '1234';
  }

  @override
  Future<void> deletePin() async {
    calls.add('delete');
    isSetPin = false;
    notifyListeners();
  }

  @override
  Future<void> resetPassword() async => calls.add('reset');
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  BitcoinUnit get currentUnit => BitcoinUnit.btc;
  @override
  TransactionFeeLevel get defaultFeeLevel => TransactionFeeLevel.halfhour;
  @override
  FiatCode get selectedFiat => FiatCode.USD;
  @override
  String get language => LocaleSettings.currentLocale.languageCode;
  @override
  NumberFormatPreset get numberFormatPreset => NumberFormatPreset.dotDecimal;
  @override
  bool get isManualUtxoSelectionMode => false;
}

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  @override
  bool get hasHotWalletWithBalance => true;
}

Future<_Auth> _show(WidgetTester tester, Widget home) async {
  useGateWithLockOff();
  final auth = _Auth();
  final preferences = _Preferences();
  final wallets = _Wallets();
  addTearDown(auth.dispose);
  addTearDown(preferences.dispose);
  addTearDown(wallets.dispose);
  CoconutWalletApp.kIsFirebaseAnalyticsUsed = false;
  final network = NetworkType.currentNetworkType;
  NetworkType.setNetworkType(NetworkType.regtest);
  addTearDown(() => NetworkType.setNetworkType(network));
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<PreferenceProvider>.value(value: preferences),
        ChangeNotifierProvider<WalletProvider>.value(value: wallets),
        Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
      ],
      child: MaterialApp(theme: buildCoconutThemeData(), home: home),
    ),
  );
  await tester.pumpAndSettle();
  return auth;
}

Finder _passwordSwitch() {
  final row = find.ancestor(of: find.text(t.settings_screen.set_password), matching: find.byType(SingleButton));
  return find.descendant(of: row, matching: find.byType(CoconutSwitch));
}

Future<void> _backgroundAndResume(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await tester.pumpAndSettle();
}

void main() {
  for (final confirm in [false, true]) {
    testWidgets('Round 7: ordinary PIN removal keeps its confirmation across background | confirm $confirm', (
      tester,
    ) async {
      final auth = await _show(tester, const AppSettingsScreen());
      final toggle = _passwordSwitch();
      final popup = find.byWidgetPredicate(
        (widget) => widget is CoconutPopup && widget.title == t.settings_screen.disable_app_lock_title,
      );
      await tester.tap(toggle.hitTestable());
      await tester.pumpAndSettle();
      expect(popup, findsOneWidget);
      final originalDialog = tester.element(popup);
      await _backgroundAndResume(tester);
      expect(popup, findsOneWidget);
      expect(tester.element(popup), same(originalDialog));
      expect(auth.calls, isEmpty);
      await tester.tap(find.text(confirm ? t.settings_screen.disable_app_lock_confirm : t.cancel));
      await tester.pumpAndSettle();
      if (confirm) {
        final pad = tester.widget<PinInputPad>(find.byType(PinInputPad));
        for (final digit in '1234'.split('')) {
          pad.onKeyTap(digit);
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }
      expect(auth.calls, confirm ? ['biometrics', 'verify', 'delete'] : isEmpty);
      expect(tester.widget<CoconutSwitch>(toggle).isOn, !confirm);
      expect(find.byType(PinCheckScreen), findsNothing);
    });
  }

  for (final background in [false, true]) {
    testWidgets('Round 7: ordinary PIN removal accepts late biometrics after ${background ? 'resume' : 'navigation'}', (
      tester,
    ) async {
      final auth = await _show(tester, const AppSettingsScreen());
      final reply = auth.biometricReply = Completer<bool>();
      await tester.tap(_passwordSwitch().hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.settings_screen.disable_app_lock_confirm));
      await tester.pumpAndSettle();
      expect(auth.calls, ['biometrics']);
      if (background) {
        await _backgroundAndResume(tester);
      } else {
        final navigator = Navigator.of(tester.element(find.byType(AppSettingsScreen)));
        unawaited(navigator.push<void>(MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Other route')))));
        await tester.pumpAndSettle();
      }
      reply.complete(true);
      await tester.pumpAndSettle();
      expect(auth.calls, ['biometrics', 'delete']);
      expect(auth.isSetPin, isFalse);
      if (!background) expect(find.text('Other route'), findsOneWidget);
    });
  }

  for (final background in [false, true]) {
    testWidgets('Round 9: ordinary PIN fallback matches the legacy sheet | background $background', (tester) async {
      final auth = await _show(tester, const AppSettingsScreen());
      final reply = auth.biometricReply = Completer<bool>();
      await tester.tap(_passwordSwitch().hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.settings_screen.disable_app_lock_confirm));
      await tester.pumpAndSettle();
      expect(auth.calls, ['biometrics']);
      final navigator = Navigator.of(tester.element(find.byType(AppSettingsScreen)));
      if (background) {
        for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
          tester.binding.handleAppLifecycleStateChanged(state);
          await tester.pump(const Duration(milliseconds: 16));
        }
        reply.complete(false);
        await tester.pump(const Duration(milliseconds: 16));
        for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
          tester.binding.handleAppLifecycleStateChanged(state);
          await tester.pump(const Duration(milliseconds: 16));
        }
      } else {
        unawaited(navigator.push<void>(MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Other route')))));
        await tester.pumpAndSettle();
        reply.complete(false);
      }
      await tester.pumpAndSettle();
      expect(find.byType(PinCheckScreen).hitTestable(), findsOneWidget);
      final pad = tester.widget<PinInputPad>(find.byType(PinInputPad));
      for (final digit in '1234'.split('')) {
        pad.onKeyTap(digit);
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(auth.calls, ['biometrics', 'verify', 'delete']);
      expect(auth.isSetPin, isFalse);
      expect(find.byType(PinCheckScreen), findsNothing);
      if (!background) expect(find.text('Other route'), findsOneWidget);
    });
  }

  testWidgets('Round 7: entry PIN with old arguments reports a successful reset through onComplete', (tester) async {
    var completions = 0;
    final auth = await _show(
      tester,
      Scaffold(body: PinCheckScreen(appEntrance: true, onComplete: () => completions++)),
    );
    await tester.tap(find.text(t.forgot_password));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.alert.forgot_password.btn_reset));
    await tester.pumpAndSettle();
    expect(auth.calls, ['reset']);
    expect(completions, 1);
  });

  testWidgets('Round 9: an old PIN validation cannot change the next startup attempt', (tester) async {
    final scope = ValueNotifier<Object>(Object());
    addTearDown(scope.dispose);
    var completions = 0;
    final auth = await _show(
      tester,
      Scaffold(
        body: ValueListenableBuilder<Object>(
          valueListenable: scope,
          builder:
              (_, value, _) => PinCheckScreen(appEntrance: true, inputScope: value, onComplete: () => completions++),
        ),
      ),
    );
    PinInputPad pad() => tester.widget<PinInputPad>(find.byType(PinInputPad));
    final oldReply = auth.verificationReply = Completer<bool>();
    for (final digit in '0000'.split('')) {
      pad().onKeyTap(digit);
      await tester.pump();
    }
    expect(auth.calls, ['verify']);
    scope.value = Object();
    await tester.pump();
    oldReply.complete(false);
    await tester.pumpAndSettle();
    expect(pad().errorMessage, isEmpty);
    expect(completions, 0);
    auth.verificationReply = null;
    for (final digit in '1234'.split('')) {
      pad().onKeyTap(digit);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(auth.calls, ['verify', 'verify']);
    expect(completions, 1);
  });

  testWidgets('Round 9: a covered PIN repair cannot close the covering route', (tester) async {
    final reply = Completer<bool>();
    var validates = 0;
    await _show(
      tester,
      Scaffold(
        body: PinCheckScreen(
          allowBiometrics: false,
          verifyExistingPin: (_) {
            validates++;
            return reply.future;
          },
        ),
      ),
    );
    final pin = find.byType(PinCheckScreen);
    final pad = tester.widget<PinInputPad>(find.byType(PinInputPad));
    for (final digit in '1234'.split('')) {
      pad.onKeyTap(digit);
      await tester.pump();
    }
    expect(validates, 1);
    final navigator = Navigator.of(tester.element(pin));
    final covering = MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Other route')));
    unawaited(navigator.push(covering));
    await tester.pumpAndSettle();
    reply.complete(true);
    await tester.pumpAndSettle();
    expect(covering.isCurrent, isTrue);
    expect(find.text('Other route'), findsOneWidget);
  });
}
