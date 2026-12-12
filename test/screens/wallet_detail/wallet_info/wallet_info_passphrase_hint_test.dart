import 'dart:async';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/node/wallet_update_info.dart';
import 'package:coconut_wallet/model/utxo/utxo_tag.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/screens/passphrase_hint/passphrase_hint_flows.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_info/wallet_info_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_crypto.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/utils/result.dart';
import 'package:coconut_wallet/widgets/features/safety/care_plus_badge.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../fixtures/thai_test_font.dart';
import '../../../fixtures/yubikey/yubikey_render.dart';
import '../../../mock/wallet_mock.dart';
import '../../../services/passphrase_hint/fake_passphrase_hint_api.dart';

class _WalletProvider extends ChangeNotifier implements WalletProvider {
  _WalletProvider(this.wallet);

  final WalletItemBase wallet;

  /// 지갑을 지우는 중(목록에서 빠짐)
  bool gone = false;

  @override
  List<WalletItemBase> get walletItemList => [if (!gone) wallet];
  // 실제 구현처럼 없으면 던진다
  @override
  WalletItemBase getWalletById(int id) => walletItemList.firstWhere((wallet) => wallet.id == id);
  @override
  Future<void> deleteWallet(int walletId) async => gone = true;
  @override
  int getWatchedAddressCount(int id) => 0;
  @override
  List<TransactionRecord> getTransactionRecordList(int walletId) => [];
  @override
  Balance getWalletBalance(int walletId) => Balance(0, 0);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AuthProvider extends Fake implements AuthProvider {
  @override
  bool get isAuthEnabled => false;
}

class _NodeProvider extends Fake implements NodeProvider {
  @override
  Stream<WalletUpdateInfo> getWalletStateStream(int id) => const Stream.empty();
  // 지갑 삭제가 부르고 기다리지 않는다
  @override
  Future<Result<bool>> reconnect() => Completer<Result<bool>>().future;
}

class _PreferenceProvider extends Fake implements PreferenceProvider {
  @override
  BitcoinUnit get currentUnit => BitcoinUnit.btc;
  @override
  String get language => 'ko';
}

class _UtxoTagProvider extends Fake implements UtxoTagProvider {
  @override
  List<UtxoTag> getUtxoTagList(int id) => [];
}

/// 화면 없이 진입만 기록한다. [onOpen]은 흐름 안에서 일어난 일(저장·삭제)을 흉내 낸다
class _Flows extends PassphraseHintFlows {
  final calls = <String>[];
  Future<void> Function()? onOpen;

  /// 있으면 찾기가 이것이 끝날 때까지 돈다(테스트 본문에서 만든다)
  Completer<void>? findGate;

  /// 화면이 넘긴 "아직 같은 결과를 원하는가"
  bool Function()? stillValid;

  /// 화면이 넘긴 "기다림이 끝났다"
  VoidCallback? onSettled;

  @override
  Future<void> openSave(BuildContext context, {required WalletItemBase wallet}) async {
    calls.add('save:${wallet.id}');
    await onOpen?.call();
  }

  @override
  Future<void> openFind(
    BuildContext context, {
    required WalletItemBase wallet,
    bool Function()? stillValid,
    VoidCallback? onSettled,
  }) async {
    calls.add('find:${wallet.id}');
    this.stillValid = stillValid;
    this.onSettled = onSettled;
    await findGate?.future;
    await onOpen?.call();
  }
}

SinglesigWalletItem _hotWallet({required bool enterPassphraseWhenSigning}) => SinglesigWalletItem(
  id: 1,
  name: 'Hot',
  colorIndex: 0,
  iconIndex: 0,
  descriptor:
      "wpkh([D45AA182/84'/1'/0']vpub5YtEovN9MqeUZxWqdpUKngsiaLCPFY34KpWGQVk9Tjq8G5SYcRFj9s5aCKeAQYGunG7LrFkA5obtH8kPJiv92JtWHfRvnir6PDvhd4p93Pp/<0;1>/*)#rcn2hj6y",
  hotWalletMetadata: HotWalletMetadata(
    walletId: 1,
    secureStorageKey: 'key',
    masterFingerprint: 'D45AA182',
    derivationPath: "m/84'/1'/0'",
    accountIndex: 0,
    backupVerified: true,
    enterPassphraseWhenSigning: enterPassphraseWhenSigning,
    createdAt: DateTime(2026),
  ),
);

/// 사본 읽기만 쥔 서비스. 암호 연산도 실제 시간 대기도 없다
class _Service extends PassphraseHintService {
  _Service({this.saved = false})
    : super(api: FakePassphraseHintApi(), storage: SecureStorageRepository.withStorage(MemorySecureStorage()));

  bool saved;

  /// 있으면 읽기가 이것이 끝날 때까지 기다린다(테스트 본문에서 만든다)
  Completer<void>? gate;

  /// 지갑을 지우며 사본을 지우라고 받은 지갑 번호
  final forgotten = <int>[];

  @override
  Future<void> forgetLocal(int walletId) async => forgotten.add(walletId);

  @override
  Future<HintCache?> load(int walletId, {required Uint8List protectedKey}) async {
    await gate?.future;
    if (!saved) return null;
    final empty = Uint8List(0);
    return HintCache(
      keys: PassphraseHintKeys(lockerId: empty, boxKey: empty, checkKey: empty, editKey: empty),
      box: empty,
      etag: '',
      record: const PassphraseHintRecord(hint: 'q', path: [], checkHex: '', day: 0, revision: 1),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 높이를 잡는 보이지 않는 행에도 같은 글이 있어, 보이는 행은 키로 찾는다
  final rowSave = find.byKey(const Key('wallet-info-hint-save'));
  final rowFind = find.byKey(const Key('wallet-info-hint-find'));

  late _Flows flows;
  late _WalletProvider walletProvider;
  late Finder savedStatus;

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.ko);
    NetworkType.setNetworkType(NetworkType.testnet);
    SharedPreferences.setMockInitialValues({});
    await SharedPrefsRepository().init();
    flows = _Flows();
    PassphraseHintFlows.instance = flows;
    savedStatus = find.descendant(of: rowSave, matching: find.text(t.passphrase_hint.row_saved_status));
  });

  tearDown(() => PassphraseHintFlows.instance = const PassphraseHintFlows());

  Future<void> pumpInfo(
    WidgetTester tester,
    WalletItemBase wallet, {
    PassphraseHintService? service,
    EntitlementService? entitlement,
    Size viewport = const Size(430, 1600),
    double textScale = 1,
    ThemeData? theme,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    walletProvider = _WalletProvider(wallet);
    addTearDown(walletProvider.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          InheritedProvider<AuthProvider>.value(value: _AuthProvider()),
          InheritedProvider<WalletProvider>.value(value: walletProvider),
          InheritedProvider<NodeProvider>.value(value: _NodeProvider()),
          InheritedProvider<PreferenceProvider>.value(value: _PreferenceProvider()),
          InheritedProvider<UtxoTagProvider>.value(value: _UtxoTagProvider()),
          Provider<AnalyticsService>.value(value: AnalyticsService(null, true)),
          Provider<PassphraseHintService?>.value(value: service),
          if (entitlement != null) Provider<EntitlementService>.value(value: entitlement),
        ],
        child: MaterialApp(
          theme: theme ?? buildCoconutThemeData(),
          scrollBehavior: const CupertinoScrollBehavior(),
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
                child: child!,
              ),
          home: LoaderOverlay(child: WalletInfoScreen(id: wallet.id, walletType: wallet.walletType)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('서버 주소가 없으면(서비스 null) 핫월렛에도 행이 없다', (tester) async {
    await pumpInfo(tester, _hotWallet(enterPassphraseWhenSigning: true));
    expect(find.text(t.passphrase_hint.row_save), findsNothing);
    expect(find.text(t.passphrase_hint.row_find), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('보기 전용 싱글시그는 두 행을 함께 보이고(패스프레이즈를 썼는지 앱이 모른다), 멀티시그에는 행이 없다', (tester) async {
    final hot = _hotWallet(enterPassphraseWhenSigning: false);
    final watchOnly = SinglesigWalletItem(
      id: 1,
      name: 'Keystone',
      colorIndex: 0,
      iconIndex: 0,
      descriptor: hot.descriptor,
      walletImportSource: WalletImportSource.keystone,
    );
    await pumpInfo(tester, watchOnly, service: _Service());
    expect(find.text(t.wallet_info_screen.section_security), findsOneWidget);
    expect(rowSave, findsOneWidget);
    expect(rowFind, findsOneWidget);
    expect(savedStatus, findsNothing);
    await tester.tap(rowSave);
    await tester.pumpAndSettle();
    await tester.tap(rowFind);
    await tester.pumpAndSettle();
    expect(flows.calls, ['save:1', 'find:1']);

    // 사본이 있어도 찾기 행은 남는다
    await tester.pumpWidget(const SizedBox());
    await pumpInfo(tester, watchOnly, service: _Service(saved: true));
    expect(savedStatus, findsOneWidget);
    expect(rowFind, findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await pumpInfo(tester, watchOnly);
    expect(find.text(t.passphrase_hint.row_save), findsNothing);
    expect(find.text(t.passphrase_hint.row_find), findsNothing);
    expect(find.text(t.wallet_info_screen.section_security), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await pumpInfo(tester, WalletMock.createMultiSigWalletItem(), service: _Service(saved: true));
    expect(find.text(t.wallet_info_screen.multisig_setup), findsOneWidget);
    expect(find.text(t.passphrase_hint.row_save), findsNothing);
    expect(find.text(t.passphrase_hint.row_find), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('서명할 때 패스프레이즈를 넣는 지갑은 행 S를 보이고, 저장하고 돌아오면 보관 중이 된다', (tester) async {
    final service = _Service();
    await pumpInfo(tester, _hotWallet(enterPassphraseWhenSigning: true), service: service);
    expect(rowSave, findsOneWidget);
    expect(rowFind, findsNothing);
    expect(savedStatus, findsNothing);

    flows.onOpen = () async => service.saved = true;
    await tester.tap(rowSave);
    await tester.pumpAndSettle();
    expect(flows.calls, ['save:1']);
    expect(savedStatus, findsOneWidget);
  });

  testWidgets('그 밖의 핫월렛은 행 F를 보이고, 찾기에서 힌트를 저장하고 돌아오면 행 S로 바뀐다', (tester) async {
    final service = _Service();
    await pumpInfo(tester, _hotWallet(enterPassphraseWhenSigning: false), service: service);
    expect(rowFind, findsOneWidget);
    expect(rowSave, findsNothing);

    flows.onOpen = () async => service.saved = true;
    await tester.tap(rowFind);
    await tester.pumpAndSettle();
    expect(flows.calls, ['find:1']);
    expect(rowFind, findsNothing);
    expect(savedStatus, findsOneWidget);
  });

  testWidgets('사본이 있으면 처음부터 행 S이고, 힌트를 지우고 돌아오면 행 F로 돌아간다', (tester) async {
    final service = _Service(saved: true);
    await pumpInfo(tester, _hotWallet(enterPassphraseWhenSigning: false), service: service);
    expect(savedStatus, findsOneWidget);
    expect(rowFind, findsNothing);

    flows.onOpen = () async => service.saved = false;
    await tester.tap(rowSave);
    await tester.pumpAndSettle();
    expect(flows.calls, ['save:1']);
    expect(rowSave, findsNothing);
    expect(rowFind, findsOneWidget);
  });

  testWidgets('행 F는 찾는 동안 진행 문구를 보이고 다시 눌리지 않는다', (tester) async {
    await pumpInfo(tester, _hotWallet(enterPassphraseWhenSigning: false), service: _Service());
    final checking = find.descendant(of: rowFind, matching: find.text(t.passphrase_hint.find.checking));
    expect(checking, findsNothing);
    flows.findGate = Completer<void>();

    await tester.tap(rowFind);
    await tester.pump();
    expect(checking, findsOneWidget);
    await tester.tap(rowFind, warnIfMissed: false);
    await tester.pump();
    expect(flows.calls, ['find:1']);

    // 삭제 오버레이가 떠 있으면 늦은 결과를 열지 않는다
    expect(flows.stillValid!(), isTrue);
    final overlay = tester.element(find.byType(WalletInfoScreen)).loaderOverlay;
    overlay.show();
    expect(flows.stillValid!(), isFalse);
    overlay.hide();
    expect(flows.stillValid!(), isTrue);

    flows.findGate!.complete();
    await tester.pumpAndSettle();
    expect(checking, findsNothing);
    expect(rowFind, findsOneWidget);
  });

  testWidgets('행 F는 조회가 끝나면 결과 팝업이나 다음 화면이 떠 있어도 진행 문구를 내린다', (tester) async {
    await pumpInfo(tester, _hotWallet(enterPassphraseWhenSigning: false), service: _Service());
    final checking = find.descendant(of: rowFind, matching: find.text(t.passphrase_hint.find.checking));
    flows.findGate = Completer<void>();
    await tester.tap(rowFind);
    await tester.pump();
    expect(checking, findsOneWidget);

    // 찾기는 아직 돌아오지 않았다(팝업이나 Found가 열려 있는 동안)
    flows.onSettled!();
    await tester.pump();
    expect(checking, findsNothing);

    flows.findGate!.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('지갑을 지우면 돌고 있던 확인 뒤에 사본을 지우도록 서비스에 알린다', (tester) async {
    final service = _Service(saved: true);
    await pumpInfo(tester, _hotWallet(enterPassphraseWhenSigning: true), service: service);
    final delete = find.text(t.wallet_info_screen.delete_wallet);
    await tester.ensureVisible(delete);
    await tester.pumpAndSettle();
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(service.forgotten, isEmpty);
    await tester.tap(find.text(t.delete));
    await tester.pumpAndSettle();
    expect(walletProvider.gone, isTrue);
    expect(service.forgotten, [1]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('찾는 중에 지갑이 지워지면 늦은 결과를 열지 않고, 돌아와서도 던지지 않는다', (tester) async {
    await pumpInfo(tester, _hotWallet(enterPassphraseWhenSigning: false), service: _Service());
    flows.onOpen = () async => walletProvider.gone = true;

    await tester.tap(rowFind);
    await tester.pumpAndSettle();
    expect(flows.calls, ['find:1']);
    expect(flows.stillValid!(), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('높이만 잡는 보이지 않는 행은 포커스를 받지 않는다', (tester) async {
    await pumpInfo(tester, _hotWallet(enterPassphraseWhenSigning: false), service: _Service());
    // 행 F가 보이는 지갑에서 "힌트 보관" 글은 숨은 행에만 있다
    final hidden = find.text(t.passphrase_hint.row_save);
    expect(hidden, findsOneWidget);
    expect(
      find.ancestor(of: hidden, matching: find.byWidgetPredicate((w) => w is ExcludeFocus && w.excluding)),
      findsWidgets,
    );
  });

  testWidgets('행 S의 Care+ 배지는 구독 전에만 보인다', (tester) async {
    final premium = FakeEntitlementService();
    await pumpInfo(tester, _hotWallet(enterPassphraseWhenSigning: true), service: _Service(), entitlement: premium);
    final badge = find.descendant(of: rowSave, matching: find.byType(CarePlusBadge));
    final title = find.descendant(of: rowSave, matching: find.text(t.passphrase_hint.row_save));
    expect(badge, findsOneWidget);
    expect(tester.getRect(badge).left, greaterThan(tester.getRect(title).right));

    premium.emit(const PremiumState(PremiumStatus.active));
    await tester.pumpAndSettle();
    expect(find.byType(CarePlusBadge), findsNothing);
    expect(rowSave, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('행 상태는 휴대폰 사본에서만 읽고 서버를 부르지 않는다(실제 서비스)', (tester) async {
    final api = FakePassphraseHintApi();
    final service = PassphraseHintService(
      api: api,
      storage: SecureStorageRepository.withStorage(MemorySecureStorage()),
    );
    final wallet = _hotWallet(enterPassphraseWhenSigning: false);
    await tester.runAsync(() async {
      final result = await service.create(
        walletId: wallet.id,
        keys: service.keysFor(Uint8List(PassphraseHintCrypto.accountKeyLength)..fillRange(0, 65, 2)),
        protectedKey: PassphraseHintCrypto.accountKey(
          (wallet.walletBase as SingleSignatureWallet).keyStore.extendedPublicKey,
        ),
        hint: '처음 고른 단어',
        path: PassphraseHintService.pathOf("m/84'/1'/0'"),
      );
      expect(result, isA<HintSaved>());
    });
    api.calls.clear();

    await pumpInfo(tester, wallet, service: service);
    // 사본을 여는 암호 연산은 가짜 시계 밖에서 끝난다. 시간이 아니라 결과가 보일 때까지 돈다
    for (var turn = 0; turn < 200 && savedStatus.evaluate().isEmpty; turn++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    expect(savedStatus, findsOneWidget);
    expect(api.calls, isEmpty);
  });

  // 320×568, 글자 2배, 실제 글꼴: 사본을 읽기 전과 후에 다음 섹션의 자리가 같다
  for (final locale in [AppLocale.ko, AppLocale.en]) {
    for (final (needsPassphrase, saved) in [(true, true), (true, false), (false, true), (false, false)]) {
      testWidgets('사본을 읽은 뒤에도 아래 섹션이 밀리지 않는다 ($locale, 서명 때 입력 $needsPassphrase, 사본 $saved)', (tester) async {
        await tester.runAsync(loadYubikeyRenderFonts);
        LocaleSettings.setLocaleSync(locale);
        savedStatus = find.descendant(of: rowSave, matching: find.text(t.passphrase_hint.row_saved_status));
        final service = _Service(saved: saved)..gate = Completer<void>();
        await pumpInfo(
          tester,
          _hotWallet(enterPassphraseWhenSigning: needsPassphrase),
          service: service,
          entitlement: FakeEntitlementService(),
          viewport: const Size(320, 568),
          textScale: 2,
        );
        final nextSection = find.text(t.wallet_info_screen.section_details);
        final before = tester.getTopLeft(nextSection).dy;
        expect(needsPassphrase ? rowSave : rowFind, needsPassphrase ? findsOneWidget : findsNothing);

        service.gate!.complete();
        await tester.pumpAndSettle();
        expect(saved || needsPassphrase ? rowSave : rowFind, findsOneWidget);
        expect(savedStatus, saved ? findsOneWidget : findsNothing);
        expect(tester.getTopLeft(nextSection).dy, before);

        // 돌아와 행이 바뀌어도 그대로다
        flows.onOpen = () async => service.saved = !saved;
        await tester.ensureVisible(saved || needsPassphrase ? rowSave : rowFind);
        final scrolled = tester.getTopLeft(nextSection).dy;
        if (!saved && !needsPassphrase) {
          // 찾는 중 문구가 붙어도 그대로다
          flows.findGate = Completer<void>();
          await tester.tap(rowFind);
          await tester.pump();
          expect(find.descendant(of: rowFind, matching: find.text(t.passphrase_hint.find.checking)), findsOneWidget);
          expect(tester.getTopLeft(nextSection).dy, scrolled);
          flows.findGate!.complete();
          await tester.pumpAndSettle();
          expect(flows.calls, ['find:1']);
          expect(savedStatus, findsOneWidget);
          expect(tester.getTopLeft(nextSection).dy, scrolled);
          return;
        }
        await tester.tap(saved || needsPassphrase ? rowSave : rowFind);
        await tester.pumpAndSettle();
        expect(savedStatus, saved ? findsNothing : findsOneWidget);
        expect(tester.getTopLeft(nextSection).dy, scrolled);
        // 이 크기에서 행은 52보다 높다(52로 고정한 자리로는 이 테스트가 통과하지 못한다)
        final shown = rowSave.evaluate().isNotEmpty ? rowSave : rowFind;
        expect(tester.getSize(find.ancestor(of: shown, matching: find.byType(Stack)).first).height, greaterThan(52));
        expect(tester.takeException(), isNull);
      });
    }
  }

  // 320×568, 글자 1배, 실제 글꼴: 배지가 있든(구독 전) 없든(구독 중) "보관 중"이 줄어들지 않는다
  for (final (locale, subscribed) in [
    for (final locale in AppLocale.values) ...[(locale, false), (locale, true)],
  ]) {
    final skip =
        (locale == AppLocale.ja && yubikeyRenderJapaneseFont.isEmpty) || (locale == AppLocale.th && !hasThaiTestFont);
    testWidgets('보관 중은 제 크기로 보인다 (${locale.languageCode}, 구독 $subscribed)', skip: skip, (tester) async {
      await tester.runAsync(loadYubikeyRenderFonts);
      await tester.runAsync(loadThaiTestFont);
      LocaleSettings.setLocaleSync(locale);
      savedStatus = find.descendant(of: rowSave, matching: find.text(t.passphrase_hint.row_saved_status));
      var theme = buildCoconutThemeData();
      if (locale == AppLocale.th) theme = withThaiFontFallback(theme);
      if (locale == AppLocale.ja) {
        theme = theme.copyWith(textTheme: theme.textTheme.apply(fontFamilyFallback: const ['YubikeyRenderJapanese']));
      }
      await pumpInfo(
        tester,
        _hotWallet(enterPassphraseWhenSigning: true),
        service: _Service(saved: true),
        entitlement: FakeEntitlementService(initial: subscribed ? const PremiumState(PremiumStatus.active) : null),
        viewport: const Size(320, 568),
        theme: theme,
      );
      expect(
        find.descendant(of: rowSave, matching: find.byType(CarePlusBadge)),
        subscribed ? findsNothing : findsOneWidget,
      );
      // 화면에 그려진 폭과 글 자체의 폭이 같으면 줄어들지 않은 것이다
      final drawn = tester.getRect(savedStatus);
      final laidOut = tester.getSize(savedStatus);
      expect(drawn.width / laidOut.width, closeTo(1, 0.001));
      final row = tester.getRect(rowSave);
      expect(drawn.left, greaterThanOrEqualTo(row.left));
      expect(drawn.right, lessThanOrEqualTo(row.right));
      expect(tester.takeException(), isNull);
    });
  }
}
