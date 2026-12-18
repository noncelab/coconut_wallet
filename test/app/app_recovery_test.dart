import 'dart:io';

import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/app.dart';
import 'package:coconut_wallet/main.dart' show openAppRealm;
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/realm_manager.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:realm/realm.dart';

// Mount the real app State and providers with a probe in place of the splash screen.
class _LifecycleApp extends CoconutWalletApp {
  const _LifecycleApp({required super.realmManager});

  @override
  StatefulElement createElement() => _LifecycleElement(this);
}

class _LifecycleElement extends StatefulElement {
  _LifecycleElement(super.widget);

  @override
  Widget build() => MultiProvider(providers: [super.build() as MultiProvider], child: const SizedBox.shrink());
}

void main() {
  testWidgets('mounting the app leaves a live broadcast note untouched', (tester) async {
    final directory = Directory.systemTemp.createTempSync('app-lifecycle-');
    final previousPath = Configuration.defaultRealmPath;
    Configuration.defaultRealmPath = '${directory.path}/wallet.realm';
    final manager = (await tester.runAsync(openAppRealm))!;
    addTearDown(() {
      manager.dispose();
      Configuration.defaultRealmPath = previousPath;
      directory.deleteSync(recursive: true);
    });
    for (final channel in ['bitbox02/connectivity', 'trezor/connectivity']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(channel), (_) async => null);
    }

    CoconutWalletApp.kIsFirebaseAnalyticsUsed = false;
    CoconutWalletApp.kNetworkType = NetworkType.testnet;
    const key = 'Inflight:1:pending:input';
    manager.realm.write(() => manager.realm.add(RealmIntegerId(key, 7)));
    await tester.pumpWidget(_LifecycleApp(realmManager: manager));
    expect(tester.element(find.byType(SizedBox)).read<RealmManager>(), same(manager));
    await tester.runAsync(() => manager.realm.writeAsync(() {}));
    manager.realm.refresh();
    expect(manager.realm.find<RealmIntegerId>(key)?.value, 7);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
