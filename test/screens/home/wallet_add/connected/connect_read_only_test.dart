import 'dart:async';
import 'dart:convert';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/analytics/analytics_screen_observer.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/theme/app_cupertino_theme.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/model/wallet/watch_only_wallet.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/view_model/wallet_add/connected/bitbox02_connect_viewmodel.dart';
import 'package:coconut_wallet/providers/view_model/wallet_add/connected/trezor_ble_connect_view_model.dart';
import 'package:coconut_wallet/providers/view_model/wallet_add/connected/trezor_usb_connect_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/home/wallet_add/connected/bitbox02_connect_screen.dart';
import 'package:coconut_wallet/screens/home/wallet_add/connected/trezor_ble_connect_screen.dart';
import 'package:coconut_wallet/screens/home/wallet_add/connected/trezor_transport_select_screen.dart';
import 'package:coconut_wallet/screens/home/wallet_add/connected/trezor_usb_connect_screen.dart';
import 'package:coconut_wallet/screens/passphrase_hint/passphrase_hint_flows.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/hardware_wallet/bitbox02_device.dart';
import 'package:coconut_wallet/services/hardware_wallet/trezor_device.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const _words = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  final items = <WalletItemBase>[];
  final synced = <WatchOnlyWallet>[];

  @override
  List<WalletItemBase> get walletItemList => items;

  @override
  Future<ResultOfSyncFromVault> syncFromThirdParty(
    WatchOnlyWallet wallet, {
    bool allowExistingHotWallet = false,
  }) async {
    synced.add(wallet);
    return ResultOfSyncFromVault(result: WalletSyncResult.newWalletAdded, walletId: 7);
  }
}

class _Preferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  String get language => 'ko';
}

enum _Device { bitbox02, trezorUsb, trezorBle }

/// 화면을 열고, 이미 연결된 기기 세션으로 뷰 모델을 '연결됨' 단계에 올린다
Future<({_Wallets wallets, List<Object?> popped, List<String?> pushed})> _openConnected(
  WidgetTester tester,
  _Device kind, {
  required bool readOnly,
}) async {
  final network = NetworkType.currentNetworkType;
  NetworkType.setNetworkType(NetworkType.regtest);
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channels = [MethodChannel('bitbox02'), MethodChannel('trezor')];
  for (final channel in channels) {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'connect' ? jsonEncode({'device_id': 'device', 'label': 'My device'}) : null,
    );
  }
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.reset();
    NetworkType.setNetworkType(network);
    for (final channel in channels) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    BitBox02Device.lastConnected = null;
    TrezorDevice.lastConnected = null;
  });

  final seed = Seed.fromMnemonic(utf8.encode(_words));
  final xpub = SingleSignatureVault.fromSeed(seed).keyStore.extendedPublicKey.serialize();
  if (kind == _Device.bitbox02) {
    BitBox02Device.lastConnected =
        (await BitBox02Device.connect(transport: 'usb'))
          ..cachedXpub = xpub
          ..cachedFingerprint = '73c5da0a';
  } else {
    TrezorDevice.lastConnected =
        (await TrezorDevice.connect(transport: kind == _Device.trezorUsb ? TrezorTransport.usb : TrezorTransport.ble))
          ..cachedXpub = xpub
          ..cachedFingerprint = '73c5da0a';
  }

  final wallets = _Wallets();
  final popped = <Object?>[];
  final pushed = <String?>[];
  final Widget screen = switch (kind) {
    _Device.bitbox02 => BitBox02ConnectScreen(importSource: WalletImportSource.bitbox02, readOnly: readOnly),
    _Device.trezorUsb => TrezorUsbConnectScreen(readOnly: readOnly),
    _Device.trezorBle => TrezorBleConnectScreen(readOnly: readOnly),
  };
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<WalletProvider>.value(value: wallets),
        ChangeNotifierProvider<PreferenceProvider>.value(value: _Preferences()),
        Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
      ],
      child: CupertinoApp(
        theme: buildAppCupertinoTheme(),
        localizationsDelegates: const [
          DefaultMaterialLocalizations.delegate,
          DefaultWidgetsLocalizations.delegate,
          DefaultCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => Theme(data: buildCoconutThemeData(), child: child!),
        onGenerateRoute: (settings) {
          pushed.add(settings.name);
          return CupertinoPageRoute<void>(settings: settings, builder: (_) => const Scaffold(body: Text('detail')));
        },
        home: Builder(
          builder:
              (context) => Scaffold(
                body: TextButton(
                  onPressed:
                      () => Navigator.of(
                        context,
                      ).push(CupertinoPageRoute<Object>(builder: (_) => screen)).then(popped.add),
                  child: const Text('open'),
                ),
              ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();

  final context = tester.element(find.byType(FixedBottomButton));
  final resumed = switch (kind) {
    _Device.bitbox02 => context.read<BitBox02ConnectViewModel>().resumeFromExistingSession(),
    _Device.trezorUsb => context.read<TrezorUsbConnectViewModel>().resumeFromExistingSession(),
    _Device.trezorBle => context.read<TrezorBleConnectViewModel>().resumeFromExistingSession(),
  };
  expect(resumed, isTrue);
  await tester.pumpAndSettle();
  return (wallets: wallets, popped: popped, pushed: pushed);
}

void main() {
  for (final kind in _Device.values) {
    testWidgets('${kind.name} 읽기 전용: 연결된 지갑을 들고 닫기만 하고 지갑 목록에 추가하지 않는다', (tester) async {
      final f = await _openConnected(tester, kind, readOnly: true);
      await tester.tap(find.text(t.next));
      await tester.pumpAndSettle();

      final wallet = f.popped.single as WatchOnlyWallet;
      expect(
        wallet.walletImportSource,
        kind == _Device.bitbox02 ? WalletImportSource.bitbox02 : WalletImportSource.trezor,
      );
      expect(f.wallets.synced, isEmpty);
      expect(f.wallets.items, isEmpty);
      expect(f.pushed, isEmpty);
    });
  }

  testWidgets('trezorUsb 지갑 추가: 평소처럼 한 번만 추가하고 지갑 화면으로 간다', (tester) async {
    final f = await _openConnected(tester, _Device.trezorUsb, readOnly: false);
    expect(find.text(t.next), findsNothing);
    await tester.tap(find.text(t.wallet_connect_screen.guide_trezor.btn.add_wallet));
    await tester.pumpAndSettle();

    expect(f.wallets.synced, hasLength(1));
    expect(f.pushed, [AppRouteNames.walletDetail]);
  });

  for (final hint in [true, false]) {
    testWidgets('Trezor 연결 방식 시트: ${hint ? '힌트 보관에서 읽을 때는 힌트 화면 이름만' : '평소에는 원래 화면 이름'}', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final screens = <String>[];
      late BuildContext home;
      Object? read;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<WalletProvider>.value(value: _Wallets()),
            ChangeNotifierProvider<PreferenceProvider>.value(value: _Preferences()),
          ],
          child: MaterialApp(
            theme: buildCoconutThemeData(),
            navigatorObservers: [
              AnalyticsScreenObserver(logScreenView: (name) => name == '/' ? null : screens.add(name)),
            ],
            home: Builder(
              builder: (context) {
                home = context;
                return const Scaffold(body: Text('home'));
              },
            ),
          ),
        ),
      );
      final sheet = t.wallet_connect_screen.guide_trezor.transport_select;
      if (hint) {
        unawaited(
          PassphraseHintFlows.readWallet(home, WalletImportSource.trezor, base: true).then((wallet) => read = wallet),
        );
      } else {
        unawaited(TrezorTransportSelectScreen.showSelectionSheet(home));
      }
      await tester.pumpAndSettle();
      expect(find.text(sheet.btn.usb), findsOneWidget);
      expect(screens, [hint ? PassphraseHintFlows.routeName : 'trezor-reconnect-transport-selection']);

      await tester.tap(find.text(sheet.btn.usb));
      await tester.pumpAndSettle();
      if (hint) {
        expect(find.byType(TrezorUsbConnectScreen), findsOneWidget);
        expect(screens.toSet(), {PassphraseHintFlows.routeName});
        expect(read, isNull);
      }
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
