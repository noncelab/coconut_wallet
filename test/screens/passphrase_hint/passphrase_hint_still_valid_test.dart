import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/screens/passphrase_hint/passphrase_hint_flows.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_api.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_crypto.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/utils/nfkd_util.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../services/passphrase_hint/fake_passphrase_hint_api.dart';

const _words = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';

class _Api extends FakePassphraseHintApi {
  VoidCallback? onRead;

  @override
  Future<HintServerResult> read(String lockerId) {
    onRead?.call();
    return super.read(lockerId);
  }
}

/// 팝업과 힌트 보관 화면은 모두 이 이름으로 올라온다
class _Pushed extends NavigatorObserver {
  int count = 0;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings.name == PassphraseHintFlows.routeName) count++;
  }
}

/// 기기에서 가져온 보기 전용 지갑
SinglesigWalletItem _wallet(String passphrase) {
  final seed = Seed.fromMnemonic(utf8.encode(_words), passphrase: NfkdUtil.encodeNfkd(passphrase));
  try {
    return SinglesigWalletItem(
      id: 1,
      name: 'test',
      colorIndex: 0,
      iconIndex: 0,
      descriptor: SingleSignatureVault.fromSeed(seed, accountIndex: 0).descriptor,
      walletImportSource: WalletImportSource.keystone,
    );
  } finally {
    seed.wipe();
  }
}

SingleSignatureWallet _single(SinglesigWalletItem wallet) => wallet.walletBase as SingleSignatureWallet;

Uint8List _key(SinglesigWalletItem wallet) =>
    PassphraseHintCrypto.accountKey(_single(wallet).keyStore.extendedPublicKey);

class _Home {
  _Home(this.tester);
  final WidgetTester tester;
  final api = _Api();
  final pushed = _Pushed();
  final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
  late final service = PassphraseHintService(
    api: api,
    storage: SecureStorageRepository.withStorage(MemorySecureStorage()),
  );
  late final base = _wallet('');
  late BuildContext context;
  final popup = find.byType(CoconutPopup);

  Future<void> start() async {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    NetworkType.setNetworkType(NetworkType.testnet);
    addTearDown(premium.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<PassphraseHintService?>.value(value: service),
          Provider<EntitlementService>.value(value: premium),
          Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
        ],
        child: MaterialApp(
          navigatorObservers: [pushed],
          theme: buildCoconutThemeData(),
          home: Builder(
            builder: (context) {
              this.context = context;
              return const Scaffold(body: Text('home'));
            },
          ),
        ),
      ),
    );
  }

  /// 서버에 이 니모닉의 힌트를 올려 둔다(조회 결과 = 찾음)
  Future<void> seed() => tester.runAsync(() async {
    final keys = service.keysFor(_key(base));
    final owner = _wallet('바다');
    final proof = PassphraseHintCrypto.proof(keys, _key(owner));
    final box = await PassphraseHintCrypto.seal(
      keys,
      PassphraseHintRecord(
        hint: '우리만 아는 힌트',
        path: PassphraseHintService.pathOf(_single(owner).derivationPath),
        checkHex: proof.checkHex,
        day: 20434,
        revision: 1,
      ),
    );
    api.put(keys.lockerIdHex, box, proof.token);
  });

  /// 암호 계산은 실제 비동기로 끝난다. 시간이 아니라 결과가 나올 때까지 돈다
  Future<void> until(bool Function() ready) async {
    for (var turn = 0; turn < 1000 && !ready(); turn++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(ready(), isTrue);
  }
}

/// 부른 화면이 더는 같은 결과를 원하지 않으면(지갑 삭제) 늦게 온 조회 결과를 띄우지 않는다
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final changesAt in ['never', 'server']) {
    testWidgets('조회 결과 팝업: 무효가 되는 때 = $changesAt', (tester) async {
      final h = _Home(tester);
      await h.start();
      var valid = true;
      h.api.onRead = () => valid = changesAt == 'never';
      var done = false;
      var settledBeforePopup = 0;
      unawaited(
        PassphraseHintFlows.instance
            .openFind(
              h.context,
              wallet: h.base,
              stillValid: () => valid,
              onSettled: () => settledBeforePopup += h.pushed.count == 0 ? 1 : 0,
            )
            .then((_) => done = true),
      );
      await h.until(() => done || h.popup.evaluate().isNotEmpty);

      if (changesAt == 'never') {
        expect(tester.widget<CoconutPopup>(h.popup).title, t.passphrase_hint.scan.not_found_title);
        expect(settledBeforePopup, 1, reason: '팝업보다 먼저 부른 화면의 진행 문구를 내린다');
        return;
      }
      expect(done, isTrue);
      expect(h.popup, findsNothing);
      expect(h.api.calls, ['GET']);
    });
  }

  testWidgets('지갑에서 찾기: 찾았다는 답 뒤에 무효가 되면 힌트 화면도 팝업도 열지 않는다', (tester) async {
    final h = _Home(tester);
    await h.start();
    await h.seed();
    var valid = true;
    h.api.onRead = () => valid = false;
    var done = false;
    var settled = 0;
    unawaited(
      PassphraseHintFlows.instance
          .openFind(h.context, wallet: h.base, stillValid: () => valid, onSettled: () => settled++)
          .then((_) => done = true),
    );
    await h.until(() => done || h.pushed.count > 0);

    expect(done, isTrue);
    expect(h.api.calls, ['GET']);
    expect(h.pushed.count, 0);
    expect(settled, 1);
  });

  testWidgets('지갑에서 찾기: 찾았다는 팝업이 떠 있는 동안 무효가 되면 Care+가 켜져도 힌트 화면을 열지 않는다', (tester) async {
    final h = _Home(tester);
    await h.start();
    await h.seed();
    h.premium.emit(const PremiumState(PremiumStatus.none));
    var valid = true;
    var done = false;
    unawaited(
      PassphraseHintFlows.instance
          .openFind(h.context, wallet: h.base, stillValid: () => valid)
          .then((_) => done = true),
    );
    await h.until(() => done || h.popup.evaluate().isNotEmpty);
    expect(tester.widget<CoconutPopup>(h.popup).title, t.passphrase_hint.find.found_locked_title);

    valid = false;
    h.premium.emit(const PremiumState(PremiumStatus.active));
    await tester.tap(find.text(t.passphrase_hint.find.care_view));
    await h.until(() => done || h.pushed.count > 1);

    expect(done, isTrue);
    expect(h.pushed.count, 1, reason: '팝업 하나뿐이다');
  });

  for (final valid in [true, false]) {
    testWidgets('지갑에서 찾기: 조회가 예외로 끝났을 때 알림은 아직 유효할 때만 띄운다 (유효 $valid)', (tester) async {
      final h = _Home(tester);
      await h.start();
      h.api.onRead = () => throw StateError('read failed');
      var done = false;
      var settledBeforePopup = 0;
      unawaited(
        PassphraseHintFlows.instance
            .openFind(
              h.context,
              wallet: h.base,
              stillValid: () => valid,
              onSettled: () => settledBeforePopup += h.pushed.count == 0 ? 1 : 0,
            )
            .then((_) => done = true),
      );
      await h.until(() => done || h.popup.evaluate().isNotEmpty);

      expect(settledBeforePopup, 1);
      if (valid) {
        expect(tester.widget<CoconutPopup>(h.popup).title, t.passphrase_hint.notice.unavailable_title);
      } else {
        expect(done, isTrue);
        expect(h.popup, findsNothing);
      }
    });
  }
}
