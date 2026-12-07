import 'dart:async';
import 'dart:convert';

import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/premium/iap_entitlement_service.dart';
import 'package:coconut_wallet/services/security/yubikey_subscription.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Store extends Fake implements InAppPurchase {
  final _purchases = StreamController<List<PurchaseDetails>>.broadcast();
  final replies = <Future<List<PurchaseDetails>>>[];
  int restores = 0;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => _purchases.stream;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<void> restorePurchases({String? applicationUserName}) async {
    _purchases.add(await replies[restores++]);
  }

  Future<void> dispose() => _purchases.close();
}

PurchaseDetails _active() => PurchaseDetails(
  purchaseID: 'test-transaction',
  productID: 'coconut_premium_yearly',
  verificationData: PurchaseVerificationData(
    localVerificationData: jsonEncode({
      'expiresDate': DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch,
    }),
    serverVerificationData: 'fixture',
    source: 'app_store',
  ),
  transactionDate: '0',
  status: PurchaseStatus.restored,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('legacy Premium state and Wallet Health eligibility update as each store response arrives', () => _trace());

  test('YubiKey observation keeps the same Premium state and Wallet Health eligibility timing', () {
    return _trace((premium) {
      final subscription = YubikeySubscription(premium);
      addTearDown(subscription.dispose);
    });
  });
}

Future<void> _trace([void Function(EntitlementService)? observe]) async {
  final previousPlatform = debugDefaultTargetPlatformOverride;
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  addTearDown(() => debugDefaultTargetPlatformOverride = previousPlatform);
  SharedPreferences.setMockInitialValues({});
  await SharedPrefsRepository().init();
  final expired = Completer<List<PurchaseDetails>>();
  final renewed = Completer<List<PurchaseDetails>>();
  final failed = Completer<List<PurchaseDetails>>();
  final store =
      _Store()
        ..replies.addAll([
          Future.value([_active()]),
          expired.future,
          renewed.future,
          failed.future,
        ]);
  final EntitlementService premium = InAppPurchaseEntitlementService(iap: store, restoreSettle: Duration.zero);
  addTearDown(store.dispose);
  addTearDown(premium.dispose);
  observe?.call(premium);
  final trace = <(PremiumStatus, bool)>[];
  // Wallet Health reads this isActive value from the same public state as the paywall.
  premium.state.addListener(() => trace.add((premium.state.value.status, premium.state.value.isActive)));
  await pumpEventQueue();
  expect(trace, [(PremiumStatus.active, true)]);

  var queuedCompleted = false;
  final first = premium.restore();
  final queued = premium.restore().then((_) => queuedCompleted = true);
  await pumpEventQueue();
  expect(store.restores, 2);
  expect(trace, [(PremiumStatus.active, true)]);
  expired.complete([]);
  await first;
  await pumpEventQueue();
  expect(store.restores, 3);
  expect(queuedCompleted, isFalse);
  expect(trace, [(PremiumStatus.active, true), (PremiumStatus.expired, false)]);

  renewed.complete([_active()]);
  await queued;
  expect(trace, [(PremiumStatus.active, true), (PremiumStatus.expired, false), (PremiumStatus.active, true)]);
  final failure = expectLater(premium.restore(), throwsStateError);
  failed.completeError(StateError('store offline'));
  await failure;
  expect(store.restores, 4);
  expect(trace, [
    (PremiumStatus.active, true),
    (PremiumStatus.expired, false),
    (PremiumStatus.active, true),
    (PremiumStatus.verifying, false),
  ]);
}
