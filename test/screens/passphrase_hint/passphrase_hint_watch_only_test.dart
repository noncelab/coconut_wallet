import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/analytics/analytics_screen_observer.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/model/wallet/watch_only_wallet.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/screens/common/pin_check_screen.dart';
import 'package:coconut_wallet/screens/passphrase_hint/passphrase_hint_flows.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_crypto.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_wallet/utils/nfkd_util.dart';
import 'package:coconut_wallet/utils/wallet_sync_result_util.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../services/passphrase_hint/fake_passphrase_hint_api.dart';
import '../safety/safety_test_harness.dart' show findText, useLocale;

const _words = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
const _answer = '바다 é ';
const _hint = '우리만 아는 힌트';
const _flows = PassphraseHintFlows();

String _descriptor(String passphrase, {int account = 0}) {
  final seed = Seed.fromMnemonic(utf8.encode(_words), passphrase: NfkdUtil.encodeNfkd(passphrase));
  try {
    return SingleSignatureVault.fromSeed(seed, accountIndex: account).descriptor;
  } finally {
    seed.wipe();
  }
}

SinglesigWalletItem _item(
  String descriptor, {
  int id = 1,
  WalletImportSource source = WalletImportSource.keystone,
  bool hot = false,
}) => SinglesigWalletItem(
  id: id,
  name: 'wallet $id',
  colorIndex: 0,
  iconIndex: 0,
  descriptor: descriptor,
  walletImportSource: source,
  hotWalletMetadata:
      hot
          ? HotWalletMetadata(
            walletId: id,
            secureStorageKey: 'hot',
            masterFingerprint: '00000000',
            derivationPath: "m/84'/1'/0'",
            accountIndex: 0,
            backupVerified: false,
            enterPassphraseWhenSigning: true,
            createdAt: DateTime(2026),
          )
          : null,
);

/// coconut_lib의 fromCryptoAccountPayload 출력 그대로(자식 번호 0)인 지갑의 디스크립터
String _legacy(String descriptor) {
  final source = SingleSignatureWallet.fromDescriptor(descriptor);
  final key = source.keyStore.extendedPublicKey;
  final path = PassphraseHintService.pathOf(source.derivationPath);
  return SingleSignatureWallet.fromCryptoAccountPayload({
    '1': int.parse(source.keyStore.masterFingerprint, radix: 16),
    '2': [
      {
        '3': key.publicKey,
        '4': key.chainCode,
        '6': {
          '1': [
            for (final index in path) ...[index & 0x7fffffff, true],
          ],
        },
        '8': int.parse(key.parentFingerprint, radix: 16),
      },
    ],
  }).descriptor;
}

WatchOnlyWallet _export(String descriptor, {WalletImportSource source = WalletImportSource.keystone}) =>
    WatchOnlyWallet('scanned', 0, 0, descriptor, null, null, source.name);

Uint8List _key(String descriptor) =>
    PassphraseHintCrypto.accountKey(SingleSignatureWallet.fromDescriptor(descriptor).keyStore.extendedPublicKey);

class _Wallets extends Fake with ChangeNotifier implements WalletProvider {
  final items = <WalletItemBase>[];
  final synced = <WatchOnlyWallet>[];
  ResultOfSyncFromVault? next;

  @override
  List<WalletItemBase> get walletItemList => items;

  @override
  SinglesigWalletItem? findSameSinglesigWallet(String descriptor, {required bool hasLocalKey}) {
    final address = SingleSignatureWallet.fromDescriptor(descriptor).getAddress(0);
    return items
        .whereType<SinglesigWalletItem>()
        .where((wallet) => wallet.hasLocalKey == hasLocalKey && wallet.walletBase.getAddress(0) == address)
        .firstOrNull;
  }

  @override
  Future<ResultOfSyncFromVault> syncFromThirdParty(
    WatchOnlyWallet wallet, {
    bool allowExistingHotWallet = false,
  }) async {
    synced.add(wallet);
    return next ?? ResultOfSyncFromVault(result: WalletSyncResult.newWalletAdded, walletId: 77);
  }

  @override
  WalletItemBase getWalletById(int id) => items.firstWhere((wallet) => wallet.id == id);
}

class _Auth extends Fake with ChangeNotifier implements AuthProvider {
  @override
  bool get isAuthEnabled => true;
  @override
  int get pinLength => 4;
  @override
  List<String> getShuffledNumberPad({bool isSettings = false}) => [
    ...List.generate(9, (i) => '${i + 1}'),
    'bio',
    '0',
    '<',
  ];
  @override
  Future<bool> isBiometricsAuthValid() async => false;
}

class _Preferences extends Fake implements PreferenceProvider {
  @override
  String get language => 'ko';
}

class _Routes extends NavigatorObserver {
  final live = <String?>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => live.add(route.settings.name);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => live.remove(route.settings.name);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => live.remove(route.settings.name);
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    live.remove(oldRoute?.settings.name);
    live.add(newRoute?.settings.name);
  }
}

class _Flow {
  _Flow(this.tester);
  final WidgetTester tester;
  final server = FakePassphraseHintApi();
  final storage = MemorySecureStorage();
  final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
  final wallets = _Wallets();
  final routes = _Routes();

  /// 실제 분석 관찰자가 남긴 화면 이름
  final screens = <String>[];
  late final service = PassphraseHintService(api: server, storage: SecureStorageRepository.withStorage(storage));

  /// 기기가 차례로 내놓을 지갑. null은 사용자가 스캔을 닫은 것
  final device = <WatchOnlyWallet?>[];
  final reads = <WalletImportSource>[];

  /// 읽을 때마다 기본 지갑 읽기였는지(마스터 핑거프린트를 묻지 않는다)
  final baseReads = <bool>[];
  late final String base = _descriptor('');
  late final String protected = _descriptor(_answer);
  late final keys = service.keysFor(_key(base));
  late BuildContext home;
  int? detailId;
  bool returned = false;

  Future<void> start() async {
    useLocale(AppLocale.ko);
    final network = NetworkType.currentNetworkType;
    NetworkType.setNetworkType(NetworkType.regtest);
    final reader = PassphraseHintFlows.readWallet;
    PassphraseHintFlows.readWallet = (context, source, {required base}) async {
      reads.add(source);
      baseReads.add(base);
      return device.removeAt(0);
    };
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.reset();
      NetworkType.setNetworkType(network);
      PassphraseHintFlows.readWallet = reader;
      premium.dispose();
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<PassphraseHintService?>.value(value: service),
          Provider<EntitlementService>.value(value: premium),
          ChangeNotifierProvider<WalletProvider>.value(value: wallets),
          InheritedProvider<PreferenceProvider>.value(value: _Preferences()),
          ChangeNotifierProvider<AuthProvider>.value(value: _Auth()),
          Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
        ],
        child: MaterialApp(
          navigatorObservers: [
            routes,
            AnalyticsScreenObserver(logScreenView: (name) => name == '/' ? null : screens.add(name)),
          ],
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark).copyWith(platform: TargetPlatform.iOS),
          onGenerateRoute:
              (settings) =>
                  settings.name == AppRouteNames.walletDetail
                      ? MaterialPageRoute<void>(
                        settings: settings,
                        builder: (_) {
                          detailId = (settings.arguments! as WalletDetailRouteArgs).id;
                          return const Scaffold(body: Text('detail'));
                        },
                      )
                      : null,
          home: Builder(
            builder: (context) {
              home = context;
              return const Scaffold(body: Text('home'));
            },
          ),
        ),
      ),
    );
  }

  /// 서버에 [owner] 지갑의 힌트를 둔다
  Future<void> seed({String? owner}) async {
    final target = _key(owner ?? protected);
    final proof = PassphraseHintCrypto.proof(keys, target);
    final record = PassphraseHintRecord(
      hint: _hint,
      path: PassphraseHintService.pathOf("m/84'/1'/0'"),
      checkHex: proof.checkHex,
      day: 20434,
      revision: 1,
    );
    await tester.runAsync(() async {
      server.put(keys.lockerIdHex, await PassphraseHintCrypto.seal(keys, record), proof.token);
    });
  }

  Future<void> open(SinglesigWalletItem wallet, {bool find = false}) async {
    returned = false;
    final before = routes.live.length;
    await tester.runAsync(() async {
      final future = find ? _flows.openFind(home, wallet: wallet) : _flows.openSave(home, wallet: wallet);
      unawaited(future.then((_) => returned = true));
    });
    await until(() => routes.live.length > before || returned);
    await settle();
  }

  Future<void> until(bool Function() ready) async {
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (ready()) return;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    fail('대기 시간 초과. ${routes.live} ${server.calls}');
  }

  /// 토스트 타이머(3초)를 흘려보낸다
  Future<void> drain() async {
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> settle() async {
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(String label) async {
    await tester.runAsync(() => tester.tap(findText(label).last));
    await tester.pump();
    await settle();
  }

  /// 누른 뒤 서버나 저장소 일이 끝나 [ready]가 될 때까지 기다린다
  Future<void> tapUntil(String label, bool Function() ready) async {
    await tester.runAsync(() => tester.tap(findText(label).last));
    await tester.pump();
    await until(ready);
    await settle();
  }

  CoconutPopup get popup => tester.widget<CoconutPopup>(find.byType(CoconutPopup));
  bool shows(String text) => findText(text).evaluate().isNotEmpty;
  FixedBottomButton get button => tester.widget<FixedBottomButton>(find.byType(FixedBottomButton).last);
  Future<HintCache?> copyOf(int id, String descriptor) =>
      tester.runAsync(() => service.load(id, protectedKey: _key(descriptor))).then((value) => value);
}

void main() {
  final copy = t.passphrase_hint;

  test('규칙 9: 행은 계정 키가 분명한 싱글시그에만, 찾기는 네이티브 세그윗 기본 계정에만', () {
    final network = NetworkType.currentNetworkType;
    NetworkType.setNetworkType(NetworkType.regtest);
    addTearDown(() => NetworkType.setNetworkType(network));
    final base = _item(_descriptor(''));
    final second = _item(_descriptor('', account: 1));
    // 계정 1의 xpub을 붙여 넣으면 앱은 기본 계정 경로로 저장한다. 키의 자식 번호와 어긋난다
    final account1 = SingleSignatureWallet.fromDescriptor(_descriptor('', account: 1));
    final pasted = _item(
      SingleSignatureWallet.fromExtendedPublicKey(
        AddressType.p2wpkh,
        account1.keyStore.extendedPublicKey.serialize(),
        '00000000',
      ).descriptor,
      source: WalletImportSource.extendedPublicKey,
    );
    // 원본 경로를 모르는 기본 계정 xpub은 괜찮다
    final bare = _item(
      SingleSignatureWallet.fromExtendedPublicKey(
        AddressType.p2wpkh,
        (base.walletBase as SingleSignatureWallet).keyStore.extendedPublicKey.serialize(),
        '00000000',
      ).descriptor,
      source: WalletImportSource.extendedPublicKey,
    );
    expect([PassphraseHintFlows.canSave(base), PassphraseHintFlows.canFind(base)], [true, true]);
    expect([PassphraseHintFlows.canSave(second), PassphraseHintFlows.canFind(second)], [true, false]);
    expect([PassphraseHintFlows.canSave(pasted), PassphraseHintFlows.canFind(pasted)], [false, false]);
    expect([PassphraseHintFlows.canSave(bare), PassphraseHintFlows.canFind(bare)], [true, true]);
    // v1.2.0 전에 UR crypto-account로 추가한 지갑: 깊이 3, 자식 번호 0(보정 전 라이브러리 출력 그대로)
    final legacy = _item(_legacy(_descriptor('')));
    expect((legacy.walletBase as SingleSignatureWallet).keyStore.extendedPublicKey.index, 0);
    expect([PassphraseHintFlows.canSave(legacy), PassphraseHintFlows.canFind(legacy)], [true, true]);
    expect(PassphraseHintFlows.canSave(_item(_legacy(_descriptor('', account: 1)))), isTrue);
    // 그 모양은 UR로 가져온 기기 지갑에만 받아 준다. xpub으로 넣은 지갑이면 다른 계정의 키일 수 있다
    for (final account in [0, 1]) {
      final asXpub = _item(_legacy(_descriptor('', account: account)), source: WalletImportSource.extendedPublicKey);
      expect([PassphraseHintFlows.canSave(asXpub), PassphraseHintFlows.canFind(asXpub)], [false, false]);
    }
    // 핫월렛에는 힌트 보관이 없다
    final hot = _item(_descriptor(''), hot: true);
    expect([PassphraseHintFlows.canSave(hot), PassphraseHintFlows.canFind(hot)], [false, false]);
  });

  testWidgets('핫월렛에서는 보관도 찾기도 열리지 않는다', (tester) async {
    final f = _Flow(tester);
    await f.start();
    await f.seed();
    final hot = _item(f.base, hot: true);
    final routes = [...f.routes.live];
    await f.open(hot);
    await f.open(hot, find: true);
    expect(f.routes.live, routes);
    expect(f.server.calls, isEmpty);
    expect(f.reads, isEmpty);
  });

  testWidgets('저장: 같은 지갑과 다른 계정은 거절, 기본 지갑을 읽고 확인하면 소개 → 저장 → 관리, 다음부터는 기기 없이', (tester) async {
    final f = _Flow(tester);
    await f.start();
    final wallet = _item(f.protected);
    f.device.addAll([
      _export(f.protected),
      _export(_descriptor('', account: 1)),
      null,
      _export(f.base),
      _export(f.base),
    ]);
    await f.open(wallet);
    expect(f.shows(copy.base.title), isTrue);
    expect(f.shows(copy.read.step_export), isTrue);

    await f.tap(copy.read.scan);
    expect(f.shows(copy.base.same_wallet), isTrue);
    await f.tap(copy.read.scan);
    expect(f.shows(copy.base.unsupported(path: "m/84'/1'/0'")), isTrue);
    await f.tap(copy.read.scan); // 스캔을 닫음
    expect(f.shows(copy.base.title), isTrue);
    expect(f.server.calls, isEmpty);

    await f.tap(copy.read.scan);
    expect(f.shows(copy.base.check_title), isTrue);
    expect(f.shows(copy.base.check_differs), isTrue);
    expect(f.shows(copy.base.check_fingerprint(mfp: '73C5 DA0A')), isTrue);
    // 다시 읽기는 기기 안내로 돌아간다
    await f.tap(copy.base.check_retry);
    expect(f.shows(copy.base.title), isTrue);
    await f.tap(copy.read.scan);

    await f.tapUntil(copy.base.check_confirm, () => f.shows(copy.intro.heading));
    expect(f.routes.live.where((name) => name == '/passphrase-hint'), hasLength(1));
    expect(f.returned, isFalse, reason: '보관함이 닫힐 때까지 부른 화면이 기다린다');

    await f.tapUntil(copy.intro.write, () => find.byType(CoconutTextField).evaluate().isNotEmpty);
    await tester.enterText(find.byType(EditableText), _hint);
    await tester.pump();
    await f.tapUntil(copy.editor.save, () => f.shows(copy.manage.edit));
    expect(f.shows(_hint), isTrue);

    // 휴대폰에는 보관함 번호, 열쇠, 상자, ETag만 남는다. 읽은 지갑(B)도 지키는 지갑(P)도 없다
    final stored = jsonDecode(f.storage.values.values.single) as Map<String, dynamic>;
    expect(stored.keys.toSet(), {'lockerId', 'boxKey', 'checkKey', 'editKey', 'box', 'etag'});
    for (final descriptor in [f.base, f.protected]) {
      final xpub = SingleSignatureWallet.fromDescriptor(descriptor).keyStore.extendedPublicKey;
      expect(f.storage.values.values.single, isNot(contains(xpub.serialize())));
      expect(f.storage.values.values.single, isNot(contains(base64Encode(_key(descriptor)))));
    }
    // 서버에 저장된 경로는 앱이 이 지갑에 쓰는 경로다
    final found = await tester.runAsync(() => f.service.lookup(f.keys));
    expect((found! as HintFound).record.path, PassphraseHintService.pathOf("m/84'/1'/0'"));

    Navigator.pop(tester.element(find.byType(FixedBottomButton).last));
    await f.until(() => f.returned);
    final reads = f.reads.length;
    await f.open(wallet);
    expect(f.shows(copy.manage.edit), isTrue);
    expect(f.reads, hasLength(reads), reason: '사본이 있으면 스캔 0번');
    await f.drain();
  });

  testWidgets('저장: 마스터 핑거프린트를 모르는 xpub으로 읽은 기본 지갑은 확인 화면에 0000 0000을 보이지 않는다', (tester) async {
    final f = _Flow(tester);
    await f.start();
    final xpub = SingleSignatureWallet.fromDescriptor(f.base).keyStore.extendedPublicKey.serialize();
    f.device.add(
      _export(
        SingleSignatureWallet.fromExtendedPublicKey(AddressType.p2wpkh, xpub, '00000000').descriptor,
        source: WalletImportSource.extendedPublicKey,
      ),
    );
    await f.open(_item(f.protected, source: WalletImportSource.extendedPublicKey));
    await f.tap(copy.read.scan);
    expect(f.shows(copy.base.check_title), isTrue);
    expect(f.shows(xpub), isTrue);
    expect(f.shows(copy.base.check_fingerprint(mfp: '0000 0000')), isFalse);
    expect(find.textContaining('0000'), findsNothing);
  });

  testWidgets('저장: 새로 읽은 지갑은 자식 번호가 0이면 기본 지갑으로 받지 않는다', (tester) async {
    final f = _Flow(tester);
    await f.start();
    await f.seed();
    f.device.add(_export(_legacy(f.base)));
    await f.open(_item(f.protected));
    await f.tap(copy.read.scan);
    expect(f.shows(copy.base.check_title), isFalse);
    expect(f.shows(copy.base.unsupported(path: "m/84'/1'/0'")), isTrue);
    expect(f.server.calls, isEmpty);
  });

  for (final hint in [true, false]) {
    testWidgets('핫월렛을 지우고 바꿀 때의 PIN 시트: ${hint ? '힌트 찾기에서는 힌트 화면 이름만' : '평소에는 원래 화면 이름'}', (tester) async {
      final f = _Flow(tester);
      await f.start();
      await f.seed();
      final base = _item(f.base);
      final scanned = _export(f.protected);
      f.wallets.items.addAll([base, _item(f.protected, id: 6, hot: true)]);
      final duplicate =
          f.wallets.next = ResultOfSyncFromVault(
            result: WalletSyncResult.existingWalletDifferentType,
            walletId: 6,
            pendingWatchOnlyWallet: scanned,
            isCoconutVaultWallet: false,
          );
      final popup = t.wallet_home_screen.hot_wallet_restore;
      if (hint) {
        f.device.add(scanned);
        await f.open(base, find: true);
        await f.tap(copy.scan.check_scan);
        await f.tapUntil(copy.scan.add_wallet, () => f.shows(popup.duplicate_wallet_title));
      } else {
        unawaited(confirmConnectedWatchOnlyWalletAddition(f.home, duplicate));
        await f.settle();
      }
      await f.tap(popup.remove_hot_wallet);
      await f.tapUntil(t.wallet_home_screen.add_wallet_action, () => find.byType(PinCheckScreen).evaluate().isNotEmpty);
      expect(f.screens.toSet(), {hint ? '/passphrase-hint' : AnalyticsScreenNames.hotWalletAuthSheet});
      await tester.binding.handlePopRoute();
      await f.settle();
      if (hint) await f.until(() => f.button.isActive);
      expect(f.wallets.items, hasLength(2));
      await f.drain();
    });
  }

  testWidgets('새 휴대폰: 기본 지갑을 한 번 읽으면 내 힌트를 찾아 바로 관리 화면', (tester) async {
    final f = _Flow(tester);
    await f.start();
    await f.seed();
    f.device.add(_export(f.base));
    await f.open(_item(f.protected));
    await f.tap(copy.read.scan);
    await f.tapUntil(copy.base.check_confirm, () => f.shows(copy.manage.edit));
    expect(f.shows(copy.intro.found_mine_toast), isTrue);
    expect(f.shows(_hint), isTrue);
    expect(f.reads, hasLength(1));
    expect(f.baseReads, [true], reason: '기본 지갑은 열쇠만 만드니 마스터 핑거프린트를 묻지 않는다');
    expect(await f.copyOf(1, f.protected), isNotNull);
    await f.drain();
  });

  testWidgets('다른 패스프레이즈 지갑의 힌트면 덮어쓰지 않고, Care+가 꺼져 있으면 내용을 가린다', (tester) async {
    final f = _Flow(tester);
    await f.start();
    await f.seed(owner: _descriptor('another'));
    f.premium.emit(const PremiumState(PremiumStatus.none));
    f.device.add(_export(f.base));
    await f.open(_item(f.protected));
    await f.tap(copy.read.scan);
    await f.tapUntil(copy.base.check_confirm, () => f.shows(copy.other_owner.heading));
    expect(f.shows(_hint), isFalse);
    expect(f.button.text, copy.manage.care_view);
    f.premium.emit(const PremiumState(PremiumStatus.active));
    await f.settle();
    expect(f.shows(_hint), isTrue);
    await f.drain();
  });

  testWidgets('저장은 Care+가 필요하다: 꺼져 있으면 힌트 쓰기가 구독 화면으로 간다', (tester) async {
    final f = _Flow(tester);
    await f.start();
    f.premium.emit(const PremiumState(PremiumStatus.none));
    f.device.add(_export(f.base));
    await f.open(_item(f.protected));
    await f.tap(copy.read.scan);
    await f.tapUntil(copy.base.check_confirm, () => f.shows(copy.intro.heading));
    await f.tapUntil(copy.intro.write, () => find.byType(PremiumPaywallScreen).evaluate().isNotEmpty);
    expect(find.byType(CoconutTextField), findsNothing);
    expect(f.server.lockers, isEmpty);
    await f.drain();
  });

  testWidgets('찾기: 빗나가면 다시 읽을 수 있고, 맞으면 그 지갑만 보기 전용으로 추가하고 사본을 붙인다', (tester) async {
    final f = _Flow(tester);
    await f.start();
    await f.seed();
    final base = _item(f.base);
    f.wallets.items.add(base);
    f.device.addAll([_export(_descriptor('wrong')), _export(f.protected)]);
    await f.open(base, find: true);
    expect(f.shows(_hint), isTrue);
    expect(f.shows(copy.find.path(path: "m/84'/1'/0'")), isTrue);
    expect(f.shows(copy.scan.step_open), isTrue);
    expect(find.byType(CoconutTextField), findsNothing);

    await f.tap(copy.scan.check_scan);
    expect(f.shows(copy.scan.miss_scan), isTrue);
    expect(f.button.text, copy.scan.check_scan);

    await f.tap(copy.scan.check_scan);
    expect(f.shows(copy.scan.match_scan), isTrue);
    expect(f.wallets.synced, isEmpty, reason: '일치만으로는 추가하지 않는다');
    expect(f.screens.toSet(), {'/passphrase-hint'}, reason: '화면 이름에 결과가 드러나지 않는다');

    await f.tapUntil(copy.scan.add_wallet, () => f.detailId != null);
    expect(f.wallets.synced.single.descriptor, _export(f.protected).descriptor);
    expect(f.detailId, 77);
    expect(f.shows(copy.scan.added_toast), isTrue);
    expect(f.routes.live, isNot(contains('/passphrase-hint')), reason: '뒤로 가도 힌트 화면이 다시 나오지 않는다');
    expect(await f.copyOf(77, f.protected), isNotNull);
    expect(f.reads, [WalletImportSource.keystone, WalletImportSource.keystone]);
    expect(f.baseReads, [false, false], reason: '추가할 지갑은 일반 지갑 추가처럼 마스터 핑거프린트를 묻는다');
    await f.drain();
  });

  testWidgets('찾기: 지갑을 추가하는 동안에는 뒤로 갈 수 없고, 끝나면 사본이 붙은 지갑 화면으로 간다', (tester) async {
    final f = _Flow(tester);
    await f.start();
    await f.seed();
    final base = _item(f.base);
    f.wallets.items.add(base);
    f.device.add(_export(f.protected));
    await f.open(base, find: true);
    await f.tap(copy.scan.check_scan);
    final hold = f.server.holdNextRead = Completer<void>();
    await f.tapUntil(copy.scan.add_wallet, () => f.server.holdNextRead == null);
    expect(f.wallets.synced, hasLength(1));

    await tester.binding.handlePopRoute();
    await Navigator.maybePop(tester.element(find.byType(FixedBottomButton).last));
    await f.settle();
    expect(f.shows(_hint), isTrue, reason: '추가가 끝나기 전에는 화면이 남는다');
    expect(f.routes.live, contains('/passphrase-hint'));
    expect(f.detailId, isNull);

    hold.complete();
    await f.until(() => f.detailId != null);
    expect(f.detailId, 77);
    expect(await f.copyOf(77, f.protected), isNotNull);
    await f.drain();
  });

  testWidgets('찾기: 같은 키의 보기 전용 지갑이 이미 있으면 추가 없이 사본만 붙이고 그 지갑을 연다', (tester) async {
    final f = _Flow(tester);
    await f.start();
    await f.seed();
    final base = _item(f.base);
    f.wallets.items.addAll([base, _item(f.protected, id: 5), _item(f.protected, id: 6, hot: true)]);
    f.device.add(_export(f.protected));
    await f.open(base, find: true);
    await f.tap(copy.scan.check_scan);
    await f.tapUntil(copy.scan.add_wallet, () => f.detailId != null);
    expect(f.wallets.synced, isEmpty);
    expect(f.detailId, 5);
    expect(f.shows(copy.scan.added_toast), isFalse);
    expect(await f.copyOf(5, f.protected), isNotNull);
    await f.drain();
  });

  testWidgets('찾기: 같은 키의 핫월렛만 있으면 앱의 기존 중복 팝업을 띄우고, 닫으면 아무것도 추가하지 않는다', (tester) async {
    final f = _Flow(tester);
    await f.start();
    await f.seed();
    final base = _item(f.base);
    final scanned = _export(f.protected);
    f.wallets.items.addAll([base, _item(f.protected, id: 6, hot: true)]);
    f.wallets.next = ResultOfSyncFromVault(
      result: WalletSyncResult.existingWalletDifferentType,
      walletId: 6,
      pendingWatchOnlyWallet: scanned,
      isCoconutVaultWallet: false,
    );
    f.device.add(scanned);
    await f.open(base, find: true);
    await f.tap(copy.scan.check_scan);
    await f.tapUntil(
      copy.scan.add_wallet,
      () => f.shows(t.wallet_home_screen.hot_wallet_restore.duplicate_wallet_title),
    );
    Navigator.pop(tester.element(findText(t.wallet_home_screen.hot_wallet_restore.duplicate_wallet_title)));
    await f.settle();
    expect(f.screens.toSet(), {'/passphrase-hint'});
    expect(f.detailId, isNull);
    expect(f.storage.values, isEmpty);
    await f.until(() => f.button.isActive);
    expect(f.button.text, copy.scan.add_wallet);
    expect(f.button.isActive, isTrue);
    await f.drain();
  });

  testWidgets('찾기: 사본을 붙이지 못해도 지갑은 추가된 것으로 알린다', (tester) async {
    final f = _Flow(tester);
    await f.start();
    await f.seed();
    final base = _item(f.base);
    f.device.add(_export(f.protected));
    await f.open(base, find: true);
    await f.tap(copy.scan.check_scan);
    f.server.lockers.clear(); // 추가하는 사이 서버에서 사라짐
    await f.tapUntil(copy.scan.add_wallet, () => f.detailId != null);
    expect(f.detailId, 77);
    expect(f.shows(copy.scan.added_only_toast), isTrue);
    expect(f.shows(copy.scan.added_toast), isFalse);
    await f.drain();
  });

  testWidgets('찾기: 404만 없다고 말하고 기기를 패스프레이즈 없이 열었는지 안내한다', (tester) async {
    final f = _Flow(tester);
    await f.start();
    await f.open(_item(f.base), find: true);
    expect(f.popup.title, copy.scan.not_found_title);
    expect(f.popup.description, copy.scan.not_found_body);
    expect(f.reads, isEmpty);
    await f.drain();
  });

  testWidgets('찾기: Care+가 꺼져 있으면 가린 카드만 보여 주고 기기는 읽지 않는다', (tester) async {
    final f = _Flow(tester);
    await f.start();
    await f.seed();
    f.premium.emit(const PremiumState(PremiumStatus.none));
    await f.open(_item(f.base), find: true);
    expect(find.byType(CoconutPopup), findsNothing);
    expect(f.shows(_hint), isFalse);
    expect(f.shows(copy.card.label), isTrue);
    expect(f.button.text, copy.manage.care_view);
    expect(f.shows(copy.read.step_export), isFalse);
    expect(f.reads, isEmpty);
    await f.drain();
  });

  testWidgets('찾기: 화면을 연 뒤 Care+가 꺼지면 힌트를 걷고 확인 버튼이 Care+ 버튼으로 바뀐다', (tester) async {
    final f = _Flow(tester);
    await f.start();
    await f.seed();
    f.device.add(_export(f.protected));
    await f.open(_item(f.base), find: true);
    f.premium.emit(const PremiumState(PremiumStatus.none));
    await f.settle();
    expect(f.shows(_hint), isFalse);
    expect(f.button.text, copy.manage.care_view);
    await f.tap(copy.manage.care_view);
    expect(find.byType(PremiumPaywallScreen), findsOneWidget);
    expect(f.reads, isEmpty);
    await f.drain();
  });

  testWidgets('연결형 기기(Trezor, BitBox02)는 같은 흐름에 연결 문구를 쓴다', (tester) async {
    final f = _Flow(tester);
    await f.start();
    await f.seed();
    f.device.addAll([
      _export(_descriptor('wrong'), source: WalletImportSource.trezor),
      _export(f.protected, source: WalletImportSource.trezor),
    ]);
    await f.open(_item(f.base, source: WalletImportSource.trezor), find: true);
    expect(f.shows(copy.read.step_connect), isTrue);
    expect(f.shows(copy.read.step_export), isFalse);
    await f.tap(copy.scan.check_connect);
    expect(f.shows(copy.scan.miss_connect), isTrue);
    await f.tap(copy.scan.check_connect);
    expect(f.shows(copy.scan.match_connect), isTrue);
    expect(f.reads, [WalletImportSource.trezor, WalletImportSource.trezor]);
    await f.tapUntil(copy.scan.add_wallet, () => f.detailId != null);
    expect(f.wallets.synced.single.walletImportSource, WalletImportSource.trezor);
    await f.drain();
  });

  testWidgets('연결형 기기의 첫 저장도 같은 화면에 연결 문구를 쓴다', (tester) async {
    final g = _Flow(tester);
    await g.start();
    await g.open(_item(g.protected, source: WalletImportSource.bitbox02));
    expect(g.shows(copy.read.step_connect), isTrue);
    expect(g.button.text, copy.read.connect);
    await g.drain();
  });
}
