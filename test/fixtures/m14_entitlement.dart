import 'dart:io';
import 'dart:ui' as ui;

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

const m14Qa = bool.fromEnvironment('REGTEST_PREMIUM_QA', defaultValue: false);
const _destination = String.fromEnvironment('M14_RENDER_DIR');

class _Store extends InAppPurchasePlatform {
  final calls = <String>[];

  @override
  Stream<List<PurchaseDetails>> get purchaseStream {
    calls.add('purchaseStream');
    return const Stream.empty();
  }

  @override
  Future<bool> isAvailable() async {
    calls.add('isAvailable');
    return true;
  }

  @override
  Future<void> restorePurchases({String? applicationUserName}) async => calls.add('restorePurchases');

  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> identifiers) async {
    calls.add('queryProductDetails');
    return ProductDetailsResponse(productDetails: [], notFoundIDs: identifiers.toList());
  }
}

Future<({EntitlementService service, List<String> storeCalls})> m14Entitlement(
  WidgetTester tester,
  NetworkType network,
) async {
  SharedPreferences.setMockInitialValues({});
  await SharedPrefsRepository().init();
  final previousNetwork = NetworkType.currentNetworkType;
  NetworkType.setNetworkType(network);
  // Initialize the wrapper without instantiating a native billing client.
  final previousPlatform = debugDefaultTargetPlatformOverride;
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  InAppPurchase.instance;
  debugDefaultTargetPlatformOverride = previousPlatform;
  final store = InAppPurchasePlatform.instance = _Store();
  final service = createEntitlementService();
  addTearDown(() {
    service.dispose();
    NetworkType.setNetworkType(previousNetwork);
  });
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  return (service: service, storeCalls: store.calls);
}

bool m14Training(NetworkType network) => network == NetworkType.regtest && !m14Qa;

Future<void> loadM14Fonts() async {
  if (_destination.isEmpty) return;
  for (final (family, assets) in [
    ('Pretendard', ['assets/fonts/Pretendard-Regular.ttf', 'assets/fonts/Pretendard-Bold.ttf']),
    ('SpaceGrotesk', ['assets/fonts/SpaceGrotesk-Regular.ttf', 'assets/fonts/SpaceGrotesk-Bold.ttf']),
    ('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']),
  ]) {
    final loader = FontLoader(family);
    for (final path in assets) {
      loader.addFont(rootBundle.load(path));
    }
    await loader.load();
  }
}

Future<void> saveM14Render(WidgetTester tester, GlobalKey repaintKey, NetworkType network, String screen) async {
  if (_destination.isEmpty) return;
  await tester.runAsync(() async {
    final boundary = repaintKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final picture = await boundary.toImage(pixelRatio: 2);
    try {
      final bytes = (await picture.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      final flavor = network == NetworkType.regtest ? 'regtest' : 'mainnet';
      final file = File('$_destination/$flavor-$screen.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
    } finally {
      picture.dispose();
    }
  });
}

void expectNoPremiumCopy() {
  final commercial = RegExp(
    r'(?:coconut\s+)?care\+|\b(?:premium|subscriptions?|subscribe|abonnement|abo)\b|프리미엄|구독|suscripci[oó]n|サブスクリプション|購読|定期購入',
    caseSensitive: false,
  );
  expect(
    find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          commercial.hasMatch((widget.data ?? widget.textSpan?.toPlainText() ?? '').replaceAll('\u2060', '')),
      description: 'Coconut Care+ or subscription text',
    ),
    findsNothing,
  );
}
