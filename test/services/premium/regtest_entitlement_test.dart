import 'dart:io';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/premium/iap_entitlement_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/m14_entitlement.dart';

void main() {
  for (final network in [NetworkType.regtest, NetworkType.mainnet, NetworkType.testnet]) {
    testWidgets('M14 $network uses the expected entitlement and store', (tester) async {
      final (:service, :storeCalls) = await m14Entitlement(tester, network);
      final training = m14Training(network);
      expect(service.showsPremium, !training);
      expect(service.canShowDebugOverride, !training);
      if (training) {
        expect(service.state.value.isActive, isTrue);
        expect(service, isNot(isA<InAppPurchaseEntitlementService>()));
        expect(service.isAvailable, isFalse);
        expect(service.checkout.value, isNull);
        final product = PremiumProduct(config: kAppStorePremiumProducts.first, price: '₩1');
        expect(await service.loadProducts(), isEmpty);
        expect(await service.purchase(product), PurchaseOutcome.unavailable);
        await service.restore();
        await service.openManageSubscriptions();
        await service.setDebugOverride(true);
        expect(service.debugOverride, isFalse);
        expect(service.state.value.isActive, isTrue);
        expect(storeCalls, isEmpty);
      } else {
        expect(service, isA<InAppPurchaseEntitlementService>());
        expect(service.state.value.isActive, isFalse);
        expect(storeCalls, containsAllInOrder(['purchaseStream', 'isAvailable', 'restorePurchases']));
        expect(await service.loadProducts(), isEmpty);
        expect(storeCalls, contains('queryProductDetails'));
      }
    });
  }

  test('M14 store lanes use the default QA setting', () {
    for (final path in [
      'android/fastlane/Fastfile',
      'android/fastlane_production/fastlane/Fastfile',
      'ios/fastlane/Fastfile',
      'ios/fastlane_production/fastlane/Fastfile',
    ]) {
      expect(File(path).readAsStringSync(), isNot(contains('REGTEST_PREMIUM_QA')));
    }
  });
}
