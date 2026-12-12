import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/wallet/watch_only_wallet.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_secret.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/repository/secure_storage/hot_wallet_secret_repository.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/screens/common/hot_wallet_secret_view.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/passphrase_hint/passphrase_hint_flows.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_crypto.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_wallet/utils/nfkd_util.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/model/node/wallet_update_info.dart';
import 'package:coconut_wallet/model/utxo/utxo_tag.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/utxo_tag_provider.dart';
import 'package:coconut_wallet/providers/view_model/wallet_add/hot_wallet_restore_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/screens/home/wallet_add/hot_wallet/hot_wallet_restore_screen.dart';
import 'package:coconut_wallet/screens/home/wallet_add/hot_wallet/widgets/passphrase_options_section.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_info/wallet_info_screen.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../../fixtures/thai_test_font.dart';
import '../../fixtures/yubikey/yubikey_render.dart';
import '../../services/passphrase_hint/fake_passphrase_hint_api.dart';
import '../safety/safety_test_harness.dart' show findText, useLocale;

/// Max에게 보일 그림(ko, 390×844)을 둘 폴더. 비어 있으면 그림 없이 맞춤만 본다.
const _renderDir = String.fromEnvironment('PASSPHRASE_HINT_RENDER_DIR');

/// 모든 언어·배율의 그림을 `<언어>-<배율>/`에 두고 눈으로 볼 때만 쓴다.
const _probeDir = String.fromEnvironment('PASSPHRASE_HINT_PROBE_DIR');

const _words = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
const _answer = 'haenyeo 1987 ';
const _flows = PassphraseHintFlows();

/// 언어별로 사용자가 쓸 법한 힌트 둘(내 글, 다른 휴대폰의 글). 태국어에는 위아래 기호가 들어 있어 글꼴을 가린다.
const _samples = <AppLocale, (String, String)>{
  AppLocale.ko: ('첫 자취방 창밖으로 보이던 간판에서 고른 단어 셋', '제주에서 할머니가 불러 주던 내 별명과 그해'),
  AppLocale.en: ('Three words from the sign outside my first flat', 'The nickname grandma used for me, plus that year'),
  AppLocale.de: (
    'Drei Wörter vom Schild vor meiner ersten Wohnung',
    'Der Spitzname, den Oma mir gab, und das Jahr dazu',
  ),
  AppLocale.es: ('Tres palabras del cartel frente a mi primer piso', 'El apodo que me puso la abuela y aquel año'),
  AppLocale.id: ('Tiga kata dari papan nama di depan kos pertamaku', 'Nama panggilan dari nenek dan tahun itu'),
  AppLocale.ja: ('初めての一人暮らしの窓から見えた看板の言葉を三つ', '祖母が呼んでくれたあだ名とその年'),
  AppLocale.th: ('สามคำจากป้ายหน้าห้องเช่าห้องแรกของฉัน', 'ชื่อเล่นที่คุณย่าเรียกฉันกับปีนั้น'),
};

class _Auth extends Fake with ChangeNotifier implements AuthProvider {
  @override
  bool get isAuthEnabled => false;
}

class _Lock extends Fake implements YubikeyLockService {
  @override
  Future<YubikeyLockState> read() async => const YubikeyLockState.disabled();
}

class _Secrets extends Fake implements HotWalletSecretRepository {
  @override
  Future<HotWalletPlaintext> unlockAfterAuthentication(String storageKey) async =>
      HotWalletPlaintext(mnemonic: utf8.encode(_words), passphrase: Uint8List(0));
}

class _Routes extends NavigatorObserver {
  int pushed = 0;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) pushed++;
  }
}

// 니모닉에서 지갑을 만드는 계산이 길어, 모든 경우가 같은 지갑을 쓴다(regtest에서 만든다).
final _made = <String, SinglesigWalletItem>{};

SinglesigWalletItem _wallet(String passphrase, {int account = 0}) => _made.putIfAbsent('$passphrase/$account', () {
  final seed = Seed.fromMnemonic(utf8.encode(_words), passphrase: NfkdUtil.encodeNfkd(passphrase));
  try {
    final vault = SingleSignatureVault.fromSeed(seed, accountIndex: account);
    return SinglesigWalletItem(
      id: 1,
      name: 'test',
      colorIndex: 0,
      iconIndex: 0,
      descriptor: vault.descriptor,
      hotWalletMetadata: HotWalletMetadata(
        walletId: 1,
        secureStorageKey: 'hot',
        masterFingerprint: vault.keyStore.masterFingerprint,
        derivationPath: vault.derivationPath,
        accountIndex: account,
        backupVerified: false,
        enterPassphraseWhenSigning: passphrase.isNotEmpty,
        createdAt: DateTime(2026),
      ),
    );
  } finally {
    seed.wipe();
  }
});

/// 같은 키의 보기 전용 지갑(기기에서 가져온 것)
SinglesigWalletItem _watchOnly(SinglesigWalletItem wallet, WalletImportSource source) => SinglesigWalletItem(
  id: 1,
  name: 'test',
  colorIndex: 0,
  iconIndex: 0,
  descriptor: wallet.descriptor,
  walletImportSource: source,
);

WatchOnlyWallet _export(SinglesigWalletItem wallet, WalletImportSource source) =>
    WatchOnlyWallet('device', 0, 0, wallet.descriptor, null, null, source.name);

Uint8List _key(SinglesigWalletItem wallet) =>
    PassphraseHintCrypto.accountKey((wallet.walletBase as SingleSignatureWallet).keyStore.extendedPublicKey);

// 지갑 정보와 복구 화면은 진입점 그림에만 쓴다. 화면이 읽는 것만 채운 가짜들이다.
class _WalletProvider extends ChangeNotifier implements WalletProvider {
  _WalletProvider(this.wallet);
  final WalletItemBase wallet;
  @override
  List<WalletItemBase> get walletItemList => [wallet];
  @override
  WalletItemBase getWalletById(int id) => wallet;
  @override
  int getWatchedAddressCount(int id) => 0;
  @override
  List<TransactionRecord> getTransactionRecordList(int walletId) => [];
  @override
  Balance getWalletBalance(int walletId) => Balance(0, 0);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoAuth extends Fake implements AuthProvider {}

class _NodeProvider extends Fake implements NodeProvider {
  @override
  Stream<WalletUpdateInfo> getWalletStateStream(int id) => const Stream.empty();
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

class _NoWallets extends Fake implements WalletProvider {
  @override
  List<WalletItemBase> get walletItemList => const [];
}

/// 휴대폰 사본이 있는지만 답하는 서비스
class _CopyOnly extends PassphraseHintService {
  _CopyOnly(this.saved)
    : super(api: FakePassphraseHintApi(), storage: SecureStorageRepository.withStorage(MemorySecureStorage()));
  final bool saved;

  @override
  Future<HintCache?> load(int walletId, {required Uint8List protectedKey}) async {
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

/// 진행 문구 그림에 쓴다. 찾기가 끝나지 않는다
class _Pending extends PassphraseHintFlows {
  final _never = Completer<String?>();
  @override
  Future<void> openFind(
    BuildContext context, {
    required WalletItemBase wallet,
    bool Function()? stillValid,
    VoidCallback? onSettled,
  }) => _never.future;
  @override
  Future<String?> findForRestore(
    BuildContext context, {
    required String mnemonic,
    bool Function()? stillValid,
    VoidCallback? onSettled,
  }) => _never.future;
}

void _holdFind() {
  PassphraseHintFlows.instance = _Pending();
  addTearDown(() => PassphraseHintFlows.instance = const PassphraseHintFlows());
}

Future<void> _pumpEntry(
  WidgetTester tester,
  GlobalKey boundary,
  List<InheritedProvider<dynamic>> providers,
  Widget home, {
  AppLocale locale = AppLocale.ko,
  Size size = const Size(390, 844),
}) {
  useLocale(locale);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  return tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: MultiProvider(
        providers: [Provider<AnalyticsService>.value(value: AnalyticsService(null, true)), ...providers],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
          home: home,
        ),
      ),
    ),
  );
}

class _Fit {
  _Fit(this.tester, this.locale, this.scale, this.size);
  final WidgetTester tester;
  final AppLocale locale;
  final double scale;
  final Size size;

  final server = FakePassphraseHintApi();
  final storage = MemorySecureStorage();
  final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
  final routes = _Routes();
  final boundary = GlobalKey();
  late final service = PassphraseHintService(api: server, storage: SecureStorageRepository.withStorage(storage));
  late final base = _wallet('');
  late final wallet = _wallet(_answer);
  late final keys = service.keysFor(_key(base));
  late BuildContext home;
  String? restored;
  bool returned = false;

  String get mine => _samples[locale]!.$1;
  String get remote => _samples[locale]!.$2;

  /// 한도에서 [over]바이트 넘치게(음수면 모자라게) 채운 힌트
  String long({required int over}) {
    final empty = PassphraseHintRecord(
      hint: '',
      path: PassphraseHintService.pathOf(wallet.hotWalletMetadata!.derivationPath),
      checkHex: '0' * 64,
      day: PassphraseHintRecord.today(),
      revision: 1,
    );
    final room = PassphraseHintCrypto.recordRoom - PassphraseHintCrypto.recordBytes(empty) + over;
    final text = StringBuffer();
    var bytes = 0;
    for (final rune in ('$mine. ' * 40).runes) {
      final char = String.fromCharCode(rune);
      final size = utf8.encode(char).length;
      if (over < 0 && bytes + size > room) break;
      text.write(char);
      bytes += size;
      if (over >= 0 && bytes >= room) break;
    }
    return text.toString();
  }

  Future<void> start() async {
    useLocale(locale);
    final cursor = EditableText.debugDeterministicCursor;
    EditableText.debugDeterministicCursor = true;
    final lock = YubikeyGate.service;
    final repository = HotWalletSecretView.repository;
    YubikeyGate.service = _Lock();
    HotWalletSecretView.repository = _Secrets();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      EditableText.debugDeterministicCursor = cursor;
      HotWalletSecretView.repository = repository;
      YubikeyGate.service = lock;
      premium.dispose();
    });
    var theme = buildCoconutThemeData(variant: CoconutThemeVariant.dark).copyWith(platform: TargetPlatform.iOS);
    if (locale == AppLocale.th) theme = withThaiFontFallback(theme);
    if (locale == AppLocale.ja) {
      theme = theme.copyWith(textTheme: theme.textTheme.apply(fontFamilyFallback: const ['YubikeyRenderJapanese']));
    }
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MultiProvider(
          providers: [
            Provider<PassphraseHintService?>.value(value: service),
            Provider<EntitlementService>.value(value: premium),
            ChangeNotifierProvider<AuthProvider>.value(value: _Auth()),
            Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            navigatorObservers: [routes],
            theme: theme,
            home: Builder(
              builder: (context) {
                home = context;
                return const Scaffold(body: SizedBox.expand());
              },
            ),
          ),
        ),
      ),
    );
  }

  Future<void> seed(String hint, {SinglesigWalletItem? owner, int revision = 1}) async {
    final target = owner ?? wallet;
    final proof = PassphraseHintCrypto.proof(keys, _key(target));
    final record = PassphraseHintRecord(
      hint: hint,
      path: PassphraseHintService.pathOf(target.hotWalletMetadata!.derivationPath),
      checkHex: proof.checkHex,
      day: 20799,
      revision: revision,
    );
    await tester.runAsync(() async {
      server.put(keys.lockerIdHex, await PassphraseHintCrypto.seal(keys, record), proof.token);
    });
  }

  void status(PremiumStatus status) => premium.emit(PremiumState(status));

  Future<void> until(bool Function() ready) async {
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (ready()) return;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    fail('기다리던 화면이 오지 않았다 ($locale ${scale}x)');
  }

  Future<void> settle() async {
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// 흐름을 열고 [ready]가 될 때까지(또는 흐름이 끝날 때까지) 기다린다
  Future<void> open({bool findWallet = false, bool restore = false, bool Function()? ready}) async {
    returned = false;
    final before = routes.pushed;
    await tester.runAsync(() async {
      final future =
          restore
              ? _flows.findForRestore(home, mnemonic: _words).then((found) => restored = found)
              : findWallet
              ? _flows.openFind(home, wallet: base)
              : _flows.openSave(home, wallet: wallet);
      unawaited(future.then((_) => returned = true));
    });
    await until(() => returned || (routes.pushed > before && (ready?.call() ?? true)));
    await settle();
  }

  /// 보기 전용 지갑의 흐름을 연다
  Future<void> openWatchOnly(SinglesigWalletItem wallet, {bool find = false}) async {
    returned = false;
    final before = routes.pushed;
    await tester.runAsync(() async {
      final future = find ? _flows.openFind(home, wallet: wallet) : _flows.openSave(home, wallet: wallet);
      unawaited(future.then((_) => returned = true));
    });
    await until(() => returned || routes.pushed > before);
    await settle();
  }

  /// 맨 위 화면을 닫고 흐름이 끝나기를 기다린다
  Future<void> close() async {
    Navigator.of(home).pop();
    await until(() => returned);
    await settle();
  }

  bool shows(String text) => findText(text).evaluate().isNotEmpty;
  bool get hasPopup => find.byType(CoconutPopup).evaluate().isNotEmpty;
  bool get hasField => find.byType(CoconutTextField).evaluate().isNotEmpty;
  CoconutTextField get field => tester.widget<CoconutTextField>(find.byType(CoconutTextField));
  Finder get footer => find.byType(FixedBottomButton).last;
  Finder get primary => find.descendant(of: footer, matching: find.byType(ShrinkAnimationButton));

  /// 화면에 실제로 닿는 탭. 누른 뒤의 계산이 실제 시간에서 돌므로 runAsync 안에서 누른다.
  Future<void> tap(Finder target, {bool wait = true}) async {
    expect(target.hitTestable(), findsOneWidget, reason: '$locale ${scale}x: 누를 곳이 가려졌다 $target');
    await tester.runAsync(() => tester.tap(target));
    await tester.pump();
    if (wait) await settle();
  }

  Future<void> type(String text) async {
    await tester.enterText(find.byType(EditableText), text);
    await tester.pump();
  }

  Future<void> save() async {
    await tap(primary, wait: false);
    await until(() => hasPopup || !shows(t.passphrase_hint.editor.saving));
    await settle();
  }

  Future<void> check(String guess) async {
    await type(guess);
    await tap(primary, wait: false);
    expect(field.enabled, isFalse);
    await until(() => field.enabled);
    await settle();
  }

  Future<void> _capture(String name) async {
    if (locale == AppLocale.th) expectThaiGlyphs(tester, find.byType(MaterialApp));
    final ko = locale == AppLocale.ko && scale == 1 && size.width == 390;
    if (_renderDir.isNotEmpty && ko) await saveYubikeyRender(tester, boundary, name, destination: _renderDir);
    if (_probeDir.isNotEmpty && !ko) {
      final folder = '$_probeDir/${locale.languageCode}-${scale.toStringAsFixed(0)}';
      await saveYubikeyRender(tester, boundary, name, destination: folder, pixelRatio: 1);
    }
  }

  /// 화면 한 장: 넘침이 없고, 끝까지 내리면 마지막 줄이 바닥 버튼 묶음 위에 있고, 주 버튼(과 보조 줄)에 탭이 닿는다.
  Future<void> page(String name, {String? link, bool toast = false}) async {
    final where = '$name ($locale ${scale}x)';
    // 토스트는 3초 뒤 사라진다. 그림에 남길 때가 아니면 넘긴다.
    if (!toast) {
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(tester.takeException(), isNull, reason: where);
    await _capture(name);

    final scroll = find.descendant(
      of: find.byType(SafetyFooterScope).last,
      matching: find.byType(SingleChildScrollView),
    );
    final position =
        tester.state<ScrollableState>(find.descendant(of: scroll, matching: find.byType(Scrollable)).first).position;
    // 바닥 묶음 높이를 잰 뒤에 아래 여백이 정해지므로, 두 번 내린다.
    for (var i = 0; i < 2; i++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      await tester.pump();
    }
    expect(tester.takeException(), isNull, reason: where);
    final column = tester.renderObject<RenderFlex>(find.descendant(of: scroll, matching: find.byType(Column)).first);
    RenderBox? last;
    for (var child = column.lastChild; child != null && last == null; child = column.childBefore(child)) {
      if (child.size.height > 0) last = child;
    }
    final bottom = last!.localToGlobal(Offset(0, last.size.height)).dy;
    final group = tester.getTopLeft(find.descendant(of: footer, matching: find.byType(Column)).first).dy;
    expect(bottom, lessThanOrEqualTo(group + 0.5), reason: '$where: 마지막 줄이 바닥 버튼 묶음에 가려진다');
    expect(primary.hitTestable(), findsOneWidget, reason: '$where: 주 버튼에 탭이 닿지 않는다');
    final buttonRect = tester.getRect(primary);
    expect(buttonRect.bottom, lessThanOrEqualTo(size.height), reason: '$where: 주 버튼이 화면 밖이다');
    if (link != null) expect(findText(link).hitTestable(), findsOneWidget, reason: '$where: 보조 줄에 탭이 닿지 않는다');
    position.jumpTo(0);
    await tester.pump();
  }

  // 제목은 낱말마다 Text라 버튼과 같은 글이 있을 수 있다(en "Discard"). 버튼이 뒤에 온다.
  Finder _action(String label) => find.descendant(of: find.byType(CoconutPopup), matching: findText(label)).last;

  /// 팝업 한 장: 화면 안에 있고, 1.0×에서는 스크롤 없이 다 보이고, 버튼마다 탭이 닿는다.
  Future<void> popup(String name) async {
    final where = '$name ($locale ${scale}x)';
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull, reason: where);
    final dialog = find.byType(CoconutPopup);
    expect(dialog, findsOneWidget, reason: where);
    await _capture(name);
    final rect = tester.getRect(find.descendant(of: dialog, matching: find.byType(ClipRRect)).first);
    expect(
      rect.top >= 0 && rect.left >= 0 && rect.bottom <= size.height && rect.right <= size.width,
      isTrue,
      reason: '$where: 팝업이 화면을 벗어난다 $rect',
    );
    if (scale == 1) {
      for (final scrollable in tester.stateList<ScrollableState>(
        find.descendant(of: dialog, matching: find.byType(Scrollable)),
      )) {
        expect(scrollable.position.maxScrollExtent, 0, reason: '$where: 1.0×에서 팝업 글이 스크롤된다');
      }
    }
    final widget = tester.widget<CoconutPopup>(dialog);
    for (final label in [widget.leftButtonText, widget.rightButtonText].nonNulls) {
      expect(_action(label).hitTestable(), findsOneWidget, reason: '$where: "$label" 버튼에 탭이 닿지 않는다');
    }
  }

  /// 팝업의 [label] 버튼을 실제로 눌러 닫는다
  Future<void> answer(String label) async {
    await tap(_action(label));
    expect(hasPopup, isFalse, reason: '$locale ${scale}x: "$label"을 눌러도 팝업이 닫히지 않았다');
  }
}

/// 모든 상태를 한 번씩 지난다. 이름 앞 번호는 Max에게 보일 순서다.
Future<void> _walk(_Fit f) async {
  final hint = t.passphrase_hint;
  final manage = hint.manage;
  final other = _wallet('other');

  // 소개 → 새 힌트
  await f.open();
  await f.page('10-intro');
  await f.tap(f.primary, wait: false);
  await f.until(() => f.hasField);
  await f.settle();
  await f.page('20-editor-new-empty');
  await f.type(f.long(over: -6));
  await f.page('21-editor-new-long');
  await f.type(f.long(over: 7));
  await f.page('22-editor-over-limit');

  // 쓰던 글을 두고 뒤로 → 버리기 확인
  await f.tester.binding.handlePopRoute();
  await f.settle();
  await f.popup('25-popup-discard');
  await f.answer(hint.editor.keep_writing);

  // 다른 휴대폰이 먼저 저장 → 그 뒤 또 고침
  await f.type(f.mine);
  await f.seed(f.remote);
  await f.save();
  expect(f.shows(hint.editor.saved_elsewhere_banner), isTrue);
  await f.page('23-editor-saved-elsewhere');
  await f.seed('${f.remote} 2', revision: 3);
  await f.save();
  expect(f.shows(hint.editor.conflict_banner), isTrue);
  await f.page('24-editor-conflict');
  await f.save();

  // 관리
  expect(f.shows(manage.checked_line), isTrue);
  await f.page('30-manage-checked', link: manage.delete, toast: true);
  await f.tap(findText(manage.delete));
  await f.popup('35-popup-delete');
  await f.answer(t.cancel);
  f.status(PremiumStatus.verifying);
  await f.settle();
  await f.page('34-manage-verifying', link: manage.delete);
  f.status(PremiumStatus.none);
  await f.settle();
  await f.page('33-manage-locked', link: manage.delete);
  f.status(PremiumStatus.active);
  await f.close();

  f.server.lockers.clear();
  await f.open(ready: () => f.shows(manage.server_missing_line));
  await f.page('31-manage-server-missing', link: manage.delete);
  await f.tap(f.primary, wait: false);
  await f.until(() => f.shows(manage.checked_line));
  await f.close();

  f.server.readFails = true;
  await f.open(ready: () => f.shows(manage.unchecked_line));
  await f.page('32-manage-unchecked', link: manage.delete);
  f.server.readFails = false;
  await f.close();

  // 다른 소유자
  await f.seed(f.remote, owner: other);
  await f.open(ready: () => f.shows(hint.other_owner.heading));
  await f.page('50-other-owner');
  f.status(PremiumStatus.none);
  await f.settle();
  await f.page('51-other-owner-locked');
  f.status(PremiumStatus.active);
  await f.settle();
  await f.tap(f.primary, wait: false);
  await f.until(() => f.returned);
  await f.settle();

  // 찾기
  await f.seed(f.mine);
  f.status(PremiumStatus.none);
  await f.open(restore: true, ready: () => f.hasPopup);
  await f.popup('40-popup-find-locked');
  await f.answer(hint.find.close);
  await f.until(() => f.returned);
  f.status(PremiumStatus.active);

  await f.open(restore: true, ready: () => f.hasField);
  await f.page('41-find-empty');
  await f.check('wrong guess');
  expect(f.shows(hint.find.miss), isTrue);
  await f.page('44-find-miss');
  await f.check(_answer);
  expect(f.shows(hint.find.match_restore), isTrue);
  await f.page('42-find-match-restore');
  await f.tap(f.primary, wait: false);
  await f.until(() => f.returned);
  await f.settle();
  expect(f.restored, _answer);

  await f.open(findWallet: true, ready: () => f.hasField);
  await f.check(_answer);
  expect(f.shows(hint.find.match_wallet), isTrue);
  await f.page('43-find-match-wallet');
  await f.close();

  await f.seed(f.mine, owner: _wallet(_answer, account: 2));
  await f.open(restore: true, ready: () => f.hasField);
  await f.check(_answer);
  await f.page('45-find-other-account');
  await f.close();

  // 안내
  f.server.lockers.clear();
  await f.open(restore: true, ready: () => f.hasPopup);
  await f.popup('60-notice-not-found');
  await f.answer(t.confirm);
  await f.until(() => f.returned);

  f.server.put(
    f.keys.lockerIdHex,
    Uint8List(PassphraseHintCrypto.boxLength)..first = PassphraseHintCrypto.version + 1,
    PassphraseHintCrypto.proof(f.keys, _key(f.wallet)).token,
  );
  await f.open(restore: true, ready: () => f.hasPopup);
  await f.popup('61-notice-update');
  await f.answer(t.close);
  await f.until(() => f.returned);

  f.server.readFails = true;
  await f.open(restore: true, ready: () => f.hasPopup);
  await f.popup('62-notice-unavailable');
  await f.answer(t.confirm);
  await f.until(() => f.returned);
}

/// 보기 전용 지갑(하드웨어, 볼트)의 화면을 한 번씩 지난다. [prefix]는 그림 이름 앞에 붙는다.
Future<void> _walkWatchOnly(_Fit f, WalletImportSource source, String prefix) async {
  final hint = t.passphrase_hint;
  final device = <WatchOnlyWallet>[];
  final reader = PassphraseHintFlows.readWallet;
  PassphraseHintFlows.readWallet = (_, _, {required base}) async => device.removeAt(0);
  addTearDown(() => PassphraseHintFlows.readWallet = reader);
  final base = _watchOnly(f.base, source);
  final protected = _watchOnly(f.wallet, source);

  // 찾기: 서버에 없음
  await f.openWatchOnly(base, find: true);
  await f.popup('${prefix}40-popup-not-found');
  await f.answer(t.confirm);
  await f.until(() => f.returned);

  // 저장: 기본 지갑 연결 → 같은 지갑 거절 → 읽은 지갑 확인 → 소개
  device.addAll([_export(f.wallet, source), _export(f.base, source)]);
  await f.openWatchOnly(protected);
  await f.page('${prefix}10-need-base');
  await f.tap(f.primary);
  expect(f.shows(hint.base.same_wallet), isTrue);
  await f.page('${prefix}11-need-base-same-wallet');
  await f.tap(f.primary);
  expect(f.shows(hint.base.check_differs), isTrue);
  await f.page('${prefix}12-base-check', link: hint.base.check_retry);
  await f.tap(f.primary, wait: false);
  await f.until(() => f.shows(hint.intro.heading));
  await f.settle();
  await f.page('${prefix}13-intro-after-base');
  await f.close();

  // 찾기: 힌트와 경로 → 빗나감 → 일치
  await f.seed(f.mine);
  device.addAll([_export(_wallet('other'), source), _export(f.wallet, source)]);
  await f.openWatchOnly(base, find: true);
  await f.page('${prefix}20-found');
  await f.tap(f.primary);
  await f.page('${prefix}21-found-miss');
  await f.tap(f.primary);
  await f.page('${prefix}22-found-match');
  await f.close();
  f.server.lockers.clear();
}

void main() {
  late NetworkType network;

  setUpAll(() async {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    network = NetworkType.currentNetworkType;
    NetworkType.setNetworkType(NetworkType.regtest);
    await loadYubikeyRenderFonts();
    await loadThaiTestFont();
  });
  tearDownAll(() {
    VisibilityDetectorController.instance.updateInterval = const Duration(milliseconds: 500);
    NetworkType.setNetworkType(network);
  });

  for (final locale in AppLocale.values) {
    final skip =
        locale == AppLocale.ja && yubikeyRenderJapaneseFont.isEmpty
            ? 'YUBIKEY_PR4_JAPANESE_FONT로 일본어 글꼴을 주어야 한다'
            : locale == AppLocale.th && !hasThaiTestFont
            ? '태국어 글꼴(Thonburi)이 없다'
            : null;
    for (final scale in [1.0, 2.0]) {
      testWidgets('320×568 ${locale.languageCode} ${scale}x: 모든 상태가 넘치지 않고 버튼에 탭이 닿는다', skip: skip != null, (
        tester,
      ) async {
        final f = _Fit(tester, locale, scale, const Size(320, 568));
        await f.start();
        await _walk(f);
      });
    }
  }

  for (final locale in AppLocale.values) {
    final skip =
        (locale == AppLocale.ja && yubikeyRenderJapaneseFont.isEmpty) || (locale == AppLocale.th && !hasThaiTestFont);
    for (final scale in [1.0, 2.0]) {
      testWidgets('보기 전용 320×568 ${locale.languageCode} ${scale}x: 모든 상태가 넘치지 않고 버튼에 탭이 닿는다', skip: skip, (
        tester,
      ) async {
        final f = _Fit(tester, locale, scale, const Size(320, 568));
        await f.start();
        await _walkWatchOnly(f, WalletImportSource.keystone, '');
        await _walkWatchOnly(f, WalletImportSource.trezor, 'connected-');
      });
    }
  }

  testWidgets('보기 전용: Max에게 보일 그림 (ko, 390×844)', skip: _renderDir.isEmpty, (tester) async {
    final f = _Fit(tester, AppLocale.ko, 1, const Size(390, 844));
    await f.start();
    await _walkWatchOnly(f, WalletImportSource.keystone, '');
    await _walkWatchOnly(f, WalletImportSource.trezor, 'connected-');
  });

  testWidgets('보기 전용: Max에게 보일 그림, 지갑 정보의 두 행', skip: _renderDir.isEmpty, (tester) async {
    SharedPreferences.setMockInitialValues({});
    await SharedPrefsRepository().init();
    // 패스프레이즈 지갑이라 뒤 그림의 읽은 지갑(기본 지갑)과 마스터 핑거프린트가 다르다
    final wallet = _watchOnly(_wallet(_answer), WalletImportSource.keystone);
    final wallets = _WalletProvider(wallet);
    final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.none));
    addTearDown(wallets.dispose);
    addTearDown(premium.dispose);
    final boundary = GlobalKey();
    await _pumpEntry(tester, boundary, [
      InheritedProvider<AuthProvider>.value(value: _NoAuth()),
      InheritedProvider<WalletProvider>.value(value: wallets),
      InheritedProvider<NodeProvider>.value(value: _NodeProvider()),
      InheritedProvider<PreferenceProvider>.value(value: _PreferenceProvider()),
      InheritedProvider<UtxoTagProvider>.value(value: _UtxoTagProvider()),
      Provider<PassphraseHintService?>.value(value: _CopyOnly(false)),
      Provider<EntitlementService>.value(value: premium),
    ], LoaderOverlay(child: WalletInfoScreen(id: wallet.id, walletType: wallet.walletType)));
    await tester.pumpAndSettle();
    for (final key in ['wallet-info-hint-save', 'wallet-info-hint-find']) {
      expect(find.byKey(Key(key)).hitTestable(), findsOneWidget);
    }
    await saveYubikeyRender(tester, boundary, '00-wallet-info-rows', destination: _renderDir);
  });

  testWidgets('Max에게 보일 그림 (ko, 390×844)', skip: _renderDir.isEmpty, (tester) async {
    final f = _Fit(tester, AppLocale.ko, 1, const Size(390, 844));
    await f.start();
    await _walk(f);
  });

  // busy: 행 F를 눌러 찾는 중. narrow: 320×568 스페인어(보관 중이 두 줄로 내려간다)
  for (final (name, passphrase, saved, status, busy, narrow) in [
    ('01-wallet-info-row-saved', _answer, true, PremiumStatus.active, false, false),
    ('02-wallet-info-row-find', '', false, PremiumStatus.active, false, false),
    ('02b-wallet-info-row-find-busy', '', false, PremiumStatus.active, true, false),
    ('03-wallet-info-row-save-badge', _answer, false, PremiumStatus.none, false, false),
    ('05-wallet-info-row-saved-narrow-es', _answer, true, PremiumStatus.active, false, true),
  ]) {
    testWidgets('Max에게 보일 그림: 지갑 정보 $name', skip: _renderDir.isEmpty, (tester) async {
      SharedPreferences.setMockInitialValues({});
      await SharedPrefsRepository().init();
      final wallet = _wallet(passphrase);
      final wallets = _WalletProvider(wallet);
      final premium = FakeEntitlementService(initial: PremiumState(status));
      addTearDown(wallets.dispose);
      addTearDown(premium.dispose);
      final boundary = GlobalKey();
      await _pumpEntry(
        tester,
        boundary,
        [
          InheritedProvider<AuthProvider>.value(value: _NoAuth()),
          InheritedProvider<WalletProvider>.value(value: wallets),
          InheritedProvider<NodeProvider>.value(value: _NodeProvider()),
          InheritedProvider<PreferenceProvider>.value(value: _PreferenceProvider()),
          InheritedProvider<UtxoTagProvider>.value(value: _UtxoTagProvider()),
          Provider<PassphraseHintService?>.value(value: _CopyOnly(saved)),
          Provider<EntitlementService>.value(value: premium),
        ],
        LoaderOverlay(child: WalletInfoScreen(id: wallet.id, walletType: wallet.walletType)),
        locale: narrow ? AppLocale.es : AppLocale.ko,
        size: narrow ? const Size(320, 568) : const Size(390, 844),
      );
      await tester.pumpAndSettle();
      final row = find.byKey(Key(passphrase.isEmpty ? 'wallet-info-hint-find' : 'wallet-info-hint-save'));
      await Scrollable.ensureVisible(tester.element(row), alignment: 0.4);
      await tester.pumpAndSettle();
      expect(row.hitTestable(), findsOneWidget);
      if (busy) {
        _holdFind();
        await tester.tap(row);
        await tester.pump();
        expect(find.text(t.passphrase_hint.find.checking).hitTestable(), findsOneWidget);
      }
      if (narrow) {
        // 제목 아래 줄에 제 크기로 보인다
        final status = find.descendant(of: row, matching: find.text(t.passphrase_hint.row_saved_status));
        expect(tester.getRect(status).width, closeTo(tester.getSize(status).width, 0.01));
        expect(
          tester.getTopLeft(status).dy,
          greaterThan(
            tester.getBottomLeft(find.descendant(of: row, matching: find.text(t.passphrase_hint.row_save))).dy - 1,
          ),
        );
      }
      await saveYubikeyRender(tester, boundary, name, destination: _renderDir);
    });
  }

  testWidgets('Max에게 보일 그림: 복구 화면의 힌트 찾기 링크', skip: _renderDir.isEmpty, (tester) async {
    final boundary = GlobalKey();
    await _pumpEntry(tester, boundary, [
      InheritedProvider<WalletProvider>.value(value: _NoWallets()),
      InheritedProvider<PreferenceProvider>.value(value: _PreferenceProvider()),
      Provider<PassphraseHintService?>.value(value: _CopyOnly(false)),
    ], const HotWalletRestoreScreen());
    await tester.pump(const Duration(milliseconds: 500));
    final viewModel = tester.element(find.byType(PassphraseOptionsSection)).read<HotWalletRestoreViewModel>();
    viewModel.setUsePassphrase(true);
    // 붙여넣기 경로를 거쳐 뷰 모델과 실제 입력칸을 함께 채운다.
    await tester.enterText(find.byType(EditableText).first, _words);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final link = find.byKey(const ValueKey('hot-wallet-restore-find-hint'));
    Scrollable.of(tester.element(link)).position.jumpTo(0);
    await tester.pump(const Duration(milliseconds: 500));
    expect(link.hitTestable(), findsOneWidget);
    final cells = tester.widgetList<EditableText>(find.byType(EditableText).hitTestable()).take(12);
    expect(cells.map((cell) => cell.controller.text), _words.split(' '));
    await saveYubikeyRender(tester, boundary, '04-restore-find-link', destination: _renderDir);

    _holdFind();
    await tester.tap(link);
    await tester.pump();
    expect(find.text(t.passphrase_hint.intro.checking).hitTestable(), findsOneWidget);
    await saveYubikeyRender(tester, boundary, '04b-restore-find-link-busy', destination: _renderDir);
  });
}
