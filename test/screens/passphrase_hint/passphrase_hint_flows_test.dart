import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_secret.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/repository/secure_storage/hot_wallet_secret_repository.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/screens/common/hot_wallet_secret_view.dart';
import 'package:coconut_wallet/screens/common/pin_check_screen.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/passphrase_hint/passphrase_hint_flows.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_api.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_crypto.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_wallet/utils/nfkd_util.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../../services/passphrase_hint/fake_passphrase_hint_api.dart';
import '../safety/safety_test_harness.dart' show findText, useLocale;

const _words = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
const _answer = '바다 é ';
const _hint = '우리만 아는 힌트';
const _draft = '작성하던 힌트';
const _remote = '다른 휴대폰의 힌트';
const _flows = PassphraseHintFlows();

class _Auth extends Fake with ChangeNotifier implements AuthProvider {
  @override
  bool isAuthEnabled = false;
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

class _Lock extends Fake implements YubikeyLockService {
  @override
  Future<YubikeyLockState> read() async => const YubikeyLockState.disabled();
}

class _Secrets extends Fake implements HotWalletSecretRepository {
  String passphrase = '';
  bool broken = false;
  final reads = <HotWalletPlaintext>[];
  @override
  Future<HotWalletPlaintext> unlockAfterAuthentication(String storageKey) async {
    expect(storageKey, 'hot');
    if (broken) throw StateError('locked');
    final plain = HotWalletPlaintext(mnemonic: utf8.encode(_words), passphrase: utf8.encode(passphrase));
    reads.add(plain);
    return plain;
  }
}

class _Server extends FakePassphraseHintApi {
  Completer<void>? hold;
  @override
  Future<HintServerResult> read(String lockerId) async {
    await hold?.future;
    return super.read(lockerId);
  }

  @override
  Future<HintServerResult> delete(String lockerId, Uint8List token) async {
    await hold?.future;
    return super.delete(lockerId, token);
  }
}

class _TrackedKeys extends PassphraseHintKeys {
  _TrackedKeys(PassphraseHintKeys keys)
    : super(lockerId: keys.lockerId, boxKey: keys.boxKey, checkKey: keys.checkKey, editKey: keys.editKey);

  int reads = 0;
  @override
  Uint8List get checkKey {
    reads++;
    return super.checkKey;
  }

  @override
  Uint8List get editKey {
    reads++;
    return super.editKey;
  }
}

// 화면이 사라진 뒤에도 실제 서비스 대기열에서 끝난 소유권 판정을 확인한다.
class _Service extends PassphraseHintService {
  _Service({required super.api, required super.storage});
  Future<HintSetup>? lastPrepare;
  _TrackedKeys? trackedKeys;

  @override
  PassphraseHintKeys keysFor(Uint8List base) => trackedKeys ?? super.keysFor(base);

  @override
  Future<HintSetup> prepare({
    required int walletId,
    required PassphraseHintKeys keys,
    required Uint8List protectedKey,
  }) => lastPrepare = super.prepare(walletId: walletId, keys: keys, protectedKey: protectedKey);
}

class _Routes extends NavigatorObserver {
  final names = <String?>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) names.add(route.settings.name);
  }
}

SinglesigWalletItem _wallet(String passphrase, {int account = 0}) {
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
}

Uint8List _key(SinglesigWalletItem wallet) =>
    PassphraseHintCrypto.accountKey((wallet.walletBase as SingleSignatureWallet).keyStore.extendedPublicKey);

class _Flow {
  _Flow(this.tester);
  final WidgetTester tester;
  final server = _Server();
  final storage = MemorySecureStorage();
  final secrets = _Secrets();
  final auth = _Auth();
  final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
  final routes = _Routes();
  late final service = _Service(api: server, storage: SecureStorageRepository.withStorage(storage));
  late final base = _wallet('');
  late final wallet = _wallet(_answer);
  late final keys = service.keysFor(_key(base));
  late final path = PassphraseHintService.pathOf(wallet.hotWalletMetadata!.derivationPath);
  late BuildContext home;
  String? restored;
  bool returned = false;

  Future<void> start({bool enabled = true}) async {
    useLocale(AppLocale.ko);
    final cursor = EditableText.debugDeterministicCursor;
    EditableText.debugDeterministicCursor = true;
    addTearDown(() => EditableText.debugDeterministicCursor = cursor);
    final network = NetworkType.currentNetworkType;
    NetworkType.setNetworkType(NetworkType.regtest);
    final lock = YubikeyGate.service;
    final repository = HotWalletSecretView.repository;
    YubikeyGate.service = _Lock();
    HotWalletSecretView.repository = secrets;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.reset();
      NetworkType.setNetworkType(network);
      HotWalletSecretView.repository = repository;
      YubikeyGate.service = lock;
      premium.dispose();
      expect(routes.names.where((name) => name != AppRouteNames.premiumPaywall), everyElement('/passphrase-hint'));
      for (final read in secrets.reads) {
        expect(read.mnemonic, everyElement(0));
        expect(read.passphrase, everyElement(0));
      }
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<PassphraseHintService?>.value(value: enabled ? service : null),
          Provider<EntitlementService>.value(value: premium),
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          Provider<AnalyticsService>(create: (_) => AnalyticsService(null, true)),
        ],
        child: MaterialApp(
          navigatorObservers: [routes],
          theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark).copyWith(platform: TargetPlatform.iOS),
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

  Future<void> seed({
    bool local = true,
    String hint = _hint,
    SinglesigWalletItem? owner,
    int revision = 1,
    int day = 20434,
  }) async {
    final target = owner ?? wallet;
    final proof = PassphraseHintCrypto.proof(keys, _key(target));
    final record = PassphraseHintRecord(
      hint: hint,
      path: PassphraseHintService.pathOf(target.hotWalletMetadata!.derivationPath),
      checkHex: proof.checkHex,
      day: day,
      revision: revision,
    );
    await tester.runAsync(() async {
      final box = await PassphraseHintCrypto.seal(keys, record);
      server.put(keys.lockerIdHex, box, proof.token);
      if (local) {
        expect(await service.prepare(walletId: 1, keys: keys, protectedKey: _key(target)), isA<HintSetupMine>());
        server.calls.clear();
      }
    });
  }

  void newer() {
    final box = Uint8List(PassphraseHintCrypto.boxLength)..first = PassphraseHintCrypto.version + 1;
    server.put(keys.lockerIdHex, box, PassphraseHintCrypto.proof(keys, _key(wallet)).token);
  }

  void status(PremiumStatus status) => premium.emit(PremiumState(status));

  Future<void> open({bool findWallet = false, bool restore = false, SinglesigWalletItem? from}) async {
    await tester.runAsync(() async {
      final future =
          restore
              ? _flows.findForRestore(home, mnemonic: _words).then((s) {
                restored = s;
              })
              : findWallet
              ? _flows.openFind(home, wallet: from ?? base)
              : _flows.openSave(home, wallet: wallet);
      unawaited(future.then((_) => returned = true));
    });
    await until(() => routes.names.isNotEmpty || returned);
    await settle();
  }

  Future<void> until(bool Function() ready) async {
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (ready()) return;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    fail('화면 전환 대기 시간 초과. ${routes.names} ${server.calls}');
  }

  Future<void> settle() async {
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(String label, {bool wait = true}) async {
    await tester.runAsync(() => tester.tap(findText(label).last));
    await tester.pump();
    if (wait) await settle();
  }

  Future<void> write() async {
    await tap(t.passphrase_hint.intro.write, wait: false);
    await until(() => findText(t.passphrase_hint.intro.checking).evaluate().isEmpty || routes.names.length > 1);
    await settle();
  }

  Future<void> editor({bool edit = false}) async {
    if (edit) await seed();
    await open();
    if (edit) {
      await tap(t.passphrase_hint.manage.edit);
    } else {
      await write();
    }
    expect(find.byType(CoconutTextField), findsOneWidget);
  }

  Future<void> type(String text) async {
    await tester.enterText(find.byType(EditableText), text);
    await tester.pump();
  }

  Future<void> save() async {
    await tap(t.passphrase_hint.editor.save, wait: false);
    await until(
      () =>
          find.byType(CoconutPopup).evaluate().isNotEmpty ||
          findText(t.passphrase_hint.editor.saving).evaluate().isEmpty,
    );
    await settle();
  }

  CoconutPopup get popup => tester.widget<CoconutPopup>(find.byType(CoconutPopup));
  FixedBottomButton get button => tester.widget<FixedBottomButton>(find.byType(FixedBottomButton));
  CoconutTextField get field => tester.widget<CoconutTextField>(find.byType(CoconutTextField));
  String get text => field.controller.text;

  void enablePin() {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/local_auth'),
      (_) async => <String>[],
    );
    auth.isAuthEnabled = true;
  }

  void expectManageIdle(String label) {
    expect(findText(t.passphrase_hint.intro.checking, skipOffstage: false), findsNothing);
    expect(findText(t.passphrase_hint.editor.saving, skipOffstage: false), findsNothing);
    final buttons = tester.widgetList<FixedBottomButton>(find.byType(FixedBottomButton, skipOffstage: false));
    expect(buttons.singleWhere((button) => button.text == label).isActive, isTrue);
  }

  Future<void> check(String guess) async {
    await type(guess);
    await tap(t.passphrase_hint.find.check, wait: false);
    // 진행 문구가 틀려도 비밀 사본을 정리하는 확인 절차가 끝난 뒤에 실패시킨다.
    final checking = findText(t.passphrase_hint.find.checking).evaluate().length;
    expect(field.enabled, isFalse);
    expect(button.isActive, isFalse);
    await until(() => field.enabled);
    expect(checking, 1, reason: t.passphrase_hint.find.checking);
    await settle();
  }
}

void main() {
  setUpAll(() => VisibilityDetectorController.instance.updateInterval = Duration.zero);
  tearDownAll(() => VisibilityDetectorController.instance.updateInterval = const Duration(milliseconds: 500));
  final hint = t.passphrase_hint;
  final intro = hint.intro;
  final editor = hint.editor;
  final manage = hint.manage;
  final lookup = hint.find;
  final notice = hint.notice;

  void scenario(String name, Future<void> Function(_Flow) run) {
    testWidgets(name, (tester) async {
      final flow = _Flow(tester);
      await flow.start();
      await run(flow);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 500));
    });
  }

  scenario('소개 → 새 힌트 → 관리 → 지우기까지 호출자는 기다린다', (f) async {
    await f.open();
    expect(find.byType(SafetyNumberedRow), findsNWidgets(4));
    await f.write();
    await f.type(_draft);
    await f.save();
    expect(findText(_draft), findsOneWidget);
    expect(findText(editor.saved_toast), findsOneWidget);
    expect(f.returned, isFalse);
    await f.tap(manage.delete);
    expect(f.popup.title, manage.delete_confirm_title);
    await f.tap(manage.delete_action);
    await f.until(() => f.returned);
    await f.settle();
    expect(f.storage.values, isEmpty);
    expect(f.server.lockers, isEmpty);
    expect(findText(manage.deleted_toast), findsOneWidget);
  });

  scenario('관리 → 수정 → 최신 사본', (f) async {
    await f.editor(edit: true);
    expect(f.text, _hint);
    await f.type(_draft);
    await f.save();
    expect(findText(_draft), findsOneWidget);
    expect(findText(editor.edited_toast), findsOneWidget);
    expect(findText(manage.checked_line), findsOneWidget);
  });

  scenario('복구 → 일치 → 원문 반환', (f) async {
    await f.seed(local: false);
    await f.open(restore: true);
    await f.check(_answer);
    expect(findText(lookup.match_restore), findsOneWidget);
    await f.tap(lookup.restore_with);
    expect(f.restored, _answer);
  });

  scenario('지갑 정보에서 일치 후 확인은 재인증 없이 찾기를 닫는다', (f) async {
    await f.seed(local: false);
    await f.open(findWallet: true);
    await f.check(_answer);
    expect(f.button.text, t.confirm);
    final reads = f.secrets.reads.length;
    await f.tap(t.confirm);
    expect(f.returned, isTrue);
    expect(f.secrets.reads, hasLength(reads));
    expect(find.text('home'), findsOneWidget);
  });

  scenario('구독 전 새 힌트만 페이월', (f) async {
    f.status(PremiumStatus.none);
    await f.open();
    await f.write();
    expect(
      f.tester.widget<PremiumPaywallScreen>(find.byType(PremiumPaywallScreen)).source,
      PaywallSource.passphraseHint,
    );
    expect(f.server.calls, ['GET']);
    expect(findText(intro.checking, skipOffstage: false), findsNothing);
    expect(find.byType(CoconutTextField), findsNothing);
    f.status(PremiumStatus.active);
    Navigator.pop(f.tester.element(find.byType(PremiumPaywallScreen)), true);
    await f.until(() => find.byType(CoconutTextField).evaluate().isNotEmpty);
    await f.settle();
    expect(findText(editor.title_new), findsOneWidget);
    expect(f.secrets.reads, hasLength(1));
  });

  scenario('PIN 취소는 오류 안내와 읽기 없이 소개로 돌아간다', (f) async {
    f.enablePin();
    await f.open();
    await f.write();
    expect(find.byType(PinCheckScreen), findsOneWidget);
    await f.tester.binding.handlePopRoute();
    await f.until(() => findText(intro.checking).evaluate().isEmpty);
    await f.settle();
    expect(f.routes.names, ['/passphrase-hint', '/passphrase-hint'], reason: 'PIN 시트도 힌트 화면 이름으로 남는다');
    expect(f.server.calls, isEmpty);
    expect(f.secrets.reads, isEmpty);
    expect(f.button.isActive, isTrue);
    expect(findText(intro.heading), findsOneWidget);
  });

  scenario('iOS에서 초안이 있으면 가장자리 스와이프를 차단하고 편집기를 유지한다', (f) async {
    await f.editor();
    await f.type(_draft);
    await f.tester.dragFrom(const Offset(5, 280), const Offset(220, 0));
    await f.settle();
    expect(find.byType(CoconutPopup), findsNothing);
    expect(f.text, _draft);
  });

  scenario('조회 실패', (f) async {
    f.server.readFails = true;
    await f.open(restore: true);
    expect(f.popup.title, notice.unavailable_title);
  });

  scenario('미구독 소개에서 내 힌트를 찾으면 결제 없이 관리하고 삭제한다', (f) async {
    await f.seed(local: false);
    f.status(PremiumStatus.expired);
    await f.open();
    expect(find.byType(PremiumChip), findsOneWidget);
    await f.write();
    expect(findText(intro.found_mine_toast), findsOneWidget);
    expect(findText(manage.care_off_title), findsOneWidget);
    expect(findText(_hint), findsNothing);
    expect(f.routes.names, ['/passphrase-hint']);
    await f.tap(manage.delete);
    await f.tap(manage.delete_action);
    await f.until(() => f.returned);
    expect(f.server.calls, ['GET', 'DELETE']);
  });

  scenario('소개에서 다른 지갑의 힌트는 덮어쓰지 않고 구독 상태에 따라 가린다', (f) async {
    await f.seed(local: false, owner: _wallet('other'));
    f.status(PremiumStatus.none);
    await f.open();
    await f.write();
    expect(findText(hint.other_owner.heading), findsOneWidget);
    expect(findText(hint.other_owner.care_note), findsOneWidget);
    expect(findText(manage.care_view), findsOneWidget);
    expect(f.button.text, t.confirm);
    expect(find.byType(PremiumPaywallScreen), findsNothing);
    expect(findText(_hint), findsNothing);
    f.status(PremiumStatus.active);
    await f.tester.pump();
    expect(findText(_hint), findsOneWidget);
    f.status(PremiumStatus.verifying);
    await f.tester.pump();
    expect(findText(_hint), findsNothing);
    expect(findText(manage.care_verifying), findsOneWidget);
    await f.tap(t.confirm);
    await f.until(() => f.returned);
  });

  for (final update in [false, true]) {
    scenario('소개 조회 오류 후 소개 유지 (새 버전 $update)', (f) async {
      if (update) {
        f.newer();
      } else {
        f.server.readFails = true;
      }
      await f.open();
      await f.write();
      expect(f.popup.title, update ? notice.update_title : notice.unavailable_title);
      expect(f.popup.rightButtonText, update ? notice.update_action : t.confirm);
      expect(f.popup.leftButtonText, update ? t.close : null);
      expect(f.popup.rightButtonColor, isNull);
      await f.tap(update ? t.close : t.confirm);
      expect(findText(intro.heading), findsOneWidget);
      expect(f.button.isActive, isTrue);
    });
  }

  scenario('저장된 패스프레이즈가 있으면 찾기에서 소개로 이동하고 재인증하지 않는다', (f) async {
    f.secrets.passphrase = _answer;
    await f.open(findWallet: true, from: f.wallet);
    expect(f.server.calls, isEmpty);
    expect(findText(intro.heading), findsOneWidget);
    await f.write();
    expect(find.byType(CoconutTextField), findsOneWidget);
    expect(f.secrets.reads, hasLength(1));
  });

  scenario('보안 저장소 예외는 확인 불가 안내, 서버 요청 없음', (f) async {
    f.secrets.broken = true;
    await f.open(findWallet: true);
    expect(f.popup.title, notice.unavailable_title);
    expect(f.server.calls, isEmpty);
  });

  scenario('확인·수정 키를 읽지 않고 실제 레코드 기준 UTF-8, JSON 이스케이프, 공백과 바이트 경계 계산', (f) async {
    final keys = f.service.trackedKeys = _TrackedKeys(f.keys);
    await f.open();
    // prepare가 소유권 확인값을 만든 뒤부터 편집기가 저장을 요청하기 전까지 센다.
    final hold = f.server.holdNextRead = Completer<void>();
    await f.tap(intro.write, wait: false);
    await f.until(() => f.server.calls.isNotEmpty);
    final reads = keys.reads;
    hold.complete();
    await f.until(() => find.byType(CoconutTextField).evaluate().isNotEmpty);
    await f.settle();
    expect(f.field.minLines, 4);
    expect(f.field.maxLines, 8);
    expect(f.button.isActive, isFalse);
    await f.type(' \n ');
    expect(f.button.isActive, isFalse);
    const text = '첫 "날"\n🌊';
    final record = PassphraseHintRecord(
      hint: text,
      path: f.path,
      checkHex: PassphraseHintCrypto.proof(f.keys, _key(f.wallet)).checkHex,
      day: PassphraseHintRecord.today(),
      revision: 1,
    );
    final room = PassphraseHintCrypto.recordRoom - PassphraseHintCrypto.recordBytes(record);
    await f.type(text);
    expect(findText(editor.room(n: room, m: room ~/ 3)), findsOneWidget);
    final full = text + 'a' * room;
    await f.type(full);
    expect(findText(editor.room(n: 0, m: 0)), findsOneWidget);
    expect(f.button.isActive, isTrue);
    await f.type('$full한');
    expect(findText(editor.over(n: 3)), findsOneWidget);
    expect(f.field.isError, isTrue);
    expect(f.field.errorText, isNull);
    expect(f.button.isActive, isFalse);
    await f.type(full);
    expect(f.field.isError, isFalse);
    expect(keys.reads, reads);
    await f.save();
    expect(findText(full), findsOneWidget);
  });

  for (final edit in [false, true]) {
    scenario('다른 휴대폰이 먼저 저장하면 초안 유지 후 최신 ETag로 수정 (수정 $edit)', (f) async {
      await f.editor(edit: edit);
      await f.type(_draft);
      await f.seed(local: false, hint: _remote, revision: 9);
      await f.save();
      expect(f.text, _draft);
      expect(findText(editor.title_edit), findsOneWidget);
      expect(findText(edit ? editor.conflict_banner : editor.saved_elsewhere_banner), findsOneWidget);
      expect(findText(editor.replace_body), findsOneWidget);
      expect(findText(_remote), findsOneWidget);
      final bytes = PassphraseHintCrypto.recordBytes(
        PassphraseHintRecord(
          hint: _draft,
          path: f.path,
          checkHex: '0' * 64,
          day: PassphraseHintRecord.today(),
          revision: 10,
        ),
      );
      final n = PassphraseHintCrypto.recordRoom - bytes;
      expect(findText(editor.room(n: n, m: n ~/ 3)), findsOneWidget);
      await f.save();
      expect(f.server.calls, ['GET', edit ? 'PUT update' : 'PUT create', 'GET', 'PUT update', 'GET']);
      expect(findText(_draft), findsOneWidget);
      expect(findText(editor.edited_toast), findsOneWidget);
    });

    for (final newer in [true, false]) {
      scenario('저장 확인 실패시 입력 유지 (수정 $edit, 새 버전 $newer)', (f) async {
        await f.editor(edit: edit);
        await f.type(_draft);
        if (newer) {
          f.newer();
        } else {
          f.server.dropNextWrite = true;
        }
        await f.save();
        expect(f.button.text, editor.save);
        expect(f.field.enabled, isTrue);
        expect(
          f.popup.title,
          newer
              ? notice.update_title
              : edit
              ? notice.unconfirmed_title
              : notice.save_failed_title,
        );
        await f.tap(newer ? t.close : t.confirm);
        expect(f.text, _draft);
        expect(f.button.isActive, isTrue);
      });
    }
    scenario('다른 소유자가 먼저 보관함을 사용 (수정 $edit)', (f) async {
      await f.editor(edit: edit);
      await f.type(_draft);
      await f.seed(local: false, owner: _wallet('other'), hint: _remote);
      await f.save();
      if (edit) {
        expect(f.popup.title, notice.forbidden_title);
        expect(f.button.text, editor.save);
        expect(f.field.enabled, isTrue);
        await f.tap(t.confirm);
        expect(f.text, _draft);
        expect(f.storage.values, isNotEmpty);
      } else {
        expect(findText(hint.other_owner.heading), findsOneWidget);
        expect(findText(_remote), findsOneWidget);
        expect(find.byType(CoconutTextField), findsNothing);
      }
    });
  }

  scenario('수정 중 서버 삭제 → 취소하면 초안 유지, 다시 저장하면 새로 생성', (f) async {
    await f.editor(edit: true);
    await f.type(_draft);
    f.server.lockers.clear();
    await f.save();
    expect(f.popup.title, notice.gone_title);
    expect(f.button.text, editor.save);
    expect(f.field.enabled, isTrue);
    await f.tap(t.cancel);
    expect(f.text, _draft);
    await f.save();
    final hold = f.server.holdNextRead = Completer<void>();
    await f.tap(notice.gone_retry);
    await f.until(() => f.server.calls.contains('PUT create'));
    expect(f.button.text, editor.saving);
    expect(f.field.enabled, isFalse);
    hold.complete();
    await f.until(
      () => findText(manage.edit).evaluate().isNotEmpty && find.byType(CoconutTextField).evaluate().isEmpty,
    );
    await f.settle();
    expect(f.server.calls, ['GET', 'PUT update', 'PUT update', 'PUT create', 'GET']);
    expect(findText(_draft), findsOneWidget);
  });

  scenario('다시 저장 전에 구독이 만료되면 저장 중 표시 없이 페이월을 열고 취소하면 초안을 유지한다', (f) async {
    await f.editor(edit: true);
    await f.type(_draft);
    f.server.lockers.clear();
    await f.save();
    f.status(PremiumStatus.expired);
    await f.tester.pump();
    await f.tap(notice.gone_retry);
    expect(find.byType(PremiumPaywallScreen), findsOneWidget);
    expect(findText(editor.saving, skipOffstage: false), findsNothing);
    Navigator.pop(f.tester.element(find.byType(PremiumPaywallScreen)), false);
    await f.settle();
    f.status(PremiumStatus.active);
    await f.tester.pump();
    expect(f.text, _draft);
    expect(f.server.calls, ['GET', 'PUT update']);
  });

  scenario('수정 중 구독 확인과 만료에는 글을 가리고 다시 활성화하면 초안을 복원', (f) async {
    await f.editor(edit: true);
    await f.type(_draft);
    final press = f.button.onButtonClicked;
    f.status(PremiumStatus.verifying);
    press();
    await f.tester.pump();
    expect(findText(manage.care_verifying), findsOneWidget);
    expect(find.byType(CoconutTextField), findsNothing);
    expect(findText(manage.care_off_title), findsNothing);
    f.status(PremiumStatus.expired);
    await f.tester.pump();
    expect(findText(manage.care_off_title), findsOneWidget);
    expect(f.button.isActive, isFalse);
    f.status(PremiumStatus.active);
    await f.tester.pump();
    expect(f.text, _draft);
    expect(f.server.calls, ['GET']);
  });

  scenario('편집기 뒤로 가기에서 키보드, 계속 쓰기, 버리기 순서', (f) async {
    await f.editor();
    await f.type(_draft);
    f.tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await f.tester.pump();
    await f.tester.binding.handlePopRoute();
    await f.tester.pump();
    expect(f.field.focusNode.hasFocus, isFalse);
    expect(find.byType(CoconutPopup), findsNothing);
    f.tester.view.resetViewInsets();
    await f.tester.pump();
    await f.tester.binding.handlePopRoute();
    await f.settle();
    expect(f.popup.title, editor.discard_title);
    expect(f.popup.description, editor.discard_body);
    expect(f.popup.rightButtonColor, f.home.coconutColors.danger);
    await f.tap(editor.keep_writing);
    expect(f.text, _draft);
    await f.tester.tapAt(const Offset(26, 28));
    await f.settle();
    expect(f.popup.title, editor.discard_title);
    await f.tap(editor.discard_action);
    await f.until(() => find.byType(CoconutTextField).evaluate().isEmpty);
    expect(findText(intro.heading), findsOneWidget);
  });

  scenario('저장 응답 대기 중 이중 저장과 뒤로 가기를 막는다', (f) async {
    await f.editor();
    await f.type(_draft);
    f.server.hold = Completer<void>();
    final press = f.button.onButtonClicked;
    await f.tap(editor.save);
    expect(findText(editor.saving), findsOneWidget);
    expect(f.button.isActive, isFalse);
    expect(f.field.enabled, isFalse);
    press();
    await f.tester.binding.handlePopRoute();
    await f.tester.tapAt(const Offset(26, 28));
    await f.settle();
    expect(find.byType(CoconutPopup), findsNothing);
    expect(f.text, _draft);
    f.server.hold!.complete();
    await f.until(() => find.byType(CoconutTextField).evaluate().isEmpty);
    await f.settle();
    expect(f.server.calls.where((call) => call == 'PUT create'), hasLength(1));
  });

  scenario('관리 진입 시 서버 응답을 기다리는 중에도 뒤로 갈 수 있다', (f) async {
    await f.seed();
    final hold = f.server.holdNextRead = Completer<void>();
    await f.open();
    expect(f.server.calls, ['GET']);
    expect(findText(intro.checking), findsOneWidget);
    await f.tester.binding.handlePopRoute();
    await f.settle();
    expect(find.text('home'), findsOneWidget);
    await f.until(() => f.returned);
    hold.complete();
    await f.settle();
  });

  for (final findWallet in [false, true]) {
    scenario('실행 대기 중인 조회를 두고 나가도 내 힌트의 사본을 갱신한다 (찾기 진입 $findWallet)', (f) async {
      await f.seed();
      // 첫 요청은 기존 버전으로 멈추고, 화면에서 시작한 두 번째 요청만 새 버전을 읽는다.
      final hold = f.server.holdNextRead = Completer<void>();
      final first = f.service.prepare(walletId: 1, keys: f.keys, protectedKey: _key(f.wallet));
      await f.until(() => f.server.calls.isNotEmpty);
      await f.seed(local: false, hint: _remote, revision: 2);
      if (findWallet) f.secrets.passphrase = _answer;
      await f.open(findWallet: findWallet, from: f.wallet);
      if (findWallet) await f.tap(intro.write);
      expect(findText(intro.checking), findsOneWidget);
      final queued = f.service.lastPrepare!;
      expect(queued, isNot(same(first)));
      expect(f.server.calls, ['GET']);
      await f.tester.tapAt(const Offset(26, 28));
      await f.settle();
      expect(find.text('home'), findsOneWidget);
      await f.until(() => f.returned);
      HintSetup? result;
      unawaited(queued.then((value) => result = value));
      hold.complete();
      await f.until(() => result != null);
      expect(result, isA<HintSetupMine>());
      expect(f.server.calls, ['GET', 'GET']);
      final saved = await f.tester.runAsync(() => f.service.load(1, protectedKey: _key(f.wallet)));
      expect(saved?.record.hint, _remote);
      expect(find.text('home'), findsOneWidget);
    });
  }

  for (final deleting in [true, false]) {
    scenario('관리 쓰기 중에는 뒤로 가기를 막는다 (삭제 $deleting)', (f) async {
      await f.seed();
      if (!deleting) f.server.lockers.clear();
      await f.open();
      final hold = f.server.hold = Completer<void>();
      if (deleting) {
        await f.tap(manage.delete);
        await f.tap(manage.delete_action);
      } else {
        await f.tap(manage.save_again);
        expect(findText(editor.saving), findsOneWidget);
      }
      expect(f.button.isActive, isFalse);
      await f.tester.binding.handlePopRoute();
      await f.settle();
      expect(f.returned, isFalse);
      expect(findText(manage.delete), findsOneWidget);
      hold.complete();
      await f.until(() => deleting ? f.returned : findText(manage.checked_line).evaluate().isNotEmpty);
      expect(f.server.calls, deleting ? ['GET', 'DELETE'] : ['GET', 'PUT create', 'GET']);
    });
  }

  scenario('편집기를 열고 닫을 때 뒤의 관리 화면은 확인 중 상태로 바뀌지 않는다', (f) async {
    await f.editor(edit: true);
    f.expectManageIdle(manage.edit);
    await f.tester.binding.handlePopRoute();
    await f.tester.pump(const Duration(milliseconds: 100));
    f.expectManageIdle(manage.edit);
    await f.settle();
    expect(findText(_hint), findsOneWidget);
  });

  scenario('삭제 확인 팝업 뒤에는 진행 표시가 없고 취소하면 쓰지 않는다', (f) async {
    await f.seed();
    await f.open();
    await f.tap(manage.delete);
    expect(f.popup.title, manage.delete_confirm_title);
    expect(f.popup.rightButtonColor, f.home.coconutColors.danger);
    f.expectManageIdle(manage.edit);
    await f.tap(t.cancel);
    expect(f.server.calls, ['GET']);
    expect(f.button.isActive, isTrue);
  });

  scenario('다시 저장 직전 만료되면 페이월을 열고 구독 후에도 자동으로 쓰지 않는다', (f) async {
    await f.seed();
    f.server.lockers.clear();
    await f.open();
    final press = f.button.onButtonClicked;
    f.status(PremiumStatus.expired);
    press();
    await f.settle();
    expect(find.byType(PremiumPaywallScreen), findsOneWidget);
    expect(
      f.tester.widget<PremiumPaywallScreen>(find.byType(PremiumPaywallScreen)).source,
      PaywallSource.passphraseHint,
    );
    f.expectManageIdle(manage.care_view);
    expect(f.server.calls, ['GET']);
    Navigator.pop(f.tester.element(find.byType(PremiumPaywallScreen)), false);
    await f.settle();
    expect(findText(manage.care_view), findsOneWidget);
    expect(f.button.text, manage.care_view);
    await f.tap(manage.care_view);
    expect(find.byType(PremiumPaywallScreen), findsOneWidget);
    f.status(PremiumStatus.active);
    Navigator.pop(f.tester.element(find.byType(PremiumPaywallScreen)), true);
    await f.settle();
    expect(f.button.text, manage.save_again);
    expect(f.server.calls, ['GET']);
  });

  scenario('관리에서 휴대폰 사본을 먼저 보이고 인증 없이 서버의 새 버전으로 한 번 갱신', (f) async {
    await f.seed();
    await f.seed(local: false, hint: _remote, revision: 2);
    f.server.hold = Completer<void>();
    await f.open();
    expect(findText(_hint), findsOneWidget);
    expect(findText(manage.copy_line), findsOneWidget);
    expect(f.button.isActive, isFalse);
    f.server.hold!.complete();
    await f.until(() => f.button.isActive);
    await f.settle();
    expect(findText(_hint), findsNothing);
    expect(findText(_remote), findsOneWidget);
    expect(findText(manage.checked_line), findsOneWidget);
    expect(findText(hint.card.meta(date: '2025.12.12', revision: 2)), findsOneWidget);
    expect(f.server.calls, ['GET']);
    expect(f.secrets.reads, isEmpty);
  });

  scenario('관리에서 다른 소유자로 바뀌면 오래된 사본을 걷고 안내로 교체', (f) async {
    await f.seed();
    await f.seed(local: false, hint: _remote, owner: _wallet('different'));
    await f.open();
    expect(findText(hint.other_owner.heading), findsOneWidget);
    expect(findText(_remote), findsOneWidget);
    expect(findText(manage.delete), findsNothing);
    expect(f.storage.values, isEmpty);
    expect(f.secrets.reads, isEmpty);
  });

  scenario('지갑 ID가 재사용되어 사본의 키가 다르면 소개로 시작', (f) async {
    await f.seed(owner: _wallet('old wallet'));
    await f.open();
    expect(findText(intro.heading), findsOneWidget);
    expect(findText(_hint), findsNothing);
    expect(f.server.calls, isEmpty);
  });

  for (final update in [true, false]) {
    scenario('관리 확인 실패 시 사본 보존 (새 버전 $update)', (f) async {
      await f.seed();
      if (update) {
        f.newer();
      } else {
        f.server.readFails = true;
      }
      await f.open();
      if (update) {
        expect(f.popup.title, notice.update_title);
        await f.tap(t.close);
      }
      expect(findText(update ? manage.copy_line : manage.unchecked_line), findsOneWidget);
      expect(findText(_hint), findsOneWidget);
      expect(f.storage.values, isNotEmpty);
    });
  }

  scenario('관리에서 구독 확인과 만료 즉시 힌트를 감추고 만료 시 주 버튼으로 결제창을 연다', (f) async {
    await f.seed();
    await f.open();
    expect(findText(_hint), findsOneWidget);
    f.status(PremiumStatus.verifying);
    await f.tester.pump();
    expect(findText(_hint), findsNothing);
    expect(findText(manage.care_verifying), findsOneWidget);
    expect(findText(manage.care_off_title), findsNothing);
    expect(f.button.isActive, isFalse);
    f.status(PremiumStatus.expired);
    await f.tester.pump();
    expect(findText(manage.care_off_body), findsOneWidget);
    expect(f.button.text, manage.care_view);
    expect(findText(manage.care_view), findsOneWidget);
    expect(findText(_hint), findsNothing);
    await f.tap(manage.care_view);
    expect(find.byType(PremiumPaywallScreen), findsOneWidget);
    expect(f.server.calls, ['GET']);
  });

  scenario('서버에 없으면 사본으로 다시 저장한다', (f) async {
    await f.seed();
    f.server.lockers.clear();
    await f.open();
    final warning = f.tester.widget<SafetyStatusBanner>(find.byType(SafetyStatusBanner));
    expect(warning.title, manage.server_missing_line);
    expect(warning.background, f.home.coconutColors.warningSurface);
    expect(f.button.text, manage.save_again);
    await f.tap(manage.save_again);
    await f.until(() => findText(manage.checked_line).evaluate().isNotEmpty);
    await f.settle();
    expect(findText(manage.edit), findsOneWidget);
    expect(findText(_hint), findsOneWidget);
    expect(f.server.calls, ['GET', 'PUT create', 'GET']);
  });

  scenario('다시 저장 직전에 다른 휴대폰에서 저장하면 사본을 초안으로 보존', (f) async {
    await f.seed();
    f.server.lockers.clear();
    await f.open();
    await f.seed(local: false, hint: _remote);
    await f.tap(manage.save_again);
    await f.until(() => find.byType(CoconutTextField).evaluate().isNotEmpty);
    await f.settle();
    expect(f.text, _hint);
    expect(findText(_remote), findsOneWidget);
    expect(findText(editor.saved_elsewhere_banner), findsOneWidget);
    await f.save();
    expect(f.server.calls.last, 'GET');
    expect(findText(_hint), findsOneWidget);
  });

  scenario('다시 저장할 때 다른 지갑이 선점하면 사본을 지우고 다른 소유자 안내로 전환한다', (f) async {
    await f.seed();
    f.server.lockers.clear();
    await f.open();
    expect(f.button.text, manage.save_again);
    expect(f.storage.values, isNotEmpty);
    await f.seed(local: false, hint: _remote, owner: _wallet('different'));
    await f.tap(manage.save_again);
    await f.until(() => f.server.calls.length == 3 && findText(editor.saving).evaluate().isEmpty);
    await f.settle();
    expect(f.server.calls, ['GET', 'PUT create', 'GET']);
    expect(findText(hint.other_owner.heading), findsOneWidget);
    expect(findText(_remote), findsOneWidget);
    expect(findText(_hint), findsNothing);
    expect(findText(manage.save_again), findsNothing);
    expect(f.storage.values, isEmpty);
  });

  scenario('이미 서버에서 삭제된 사본은 구독 확인 중에도 삭제할 수 있다', (f) async {
    await f.seed();
    f.server.lockers.clear();
    f.status(PremiumStatus.verifying);
    await f.open();
    await f.tap(manage.delete);
    await f.tap(t.cancel);
    expect(f.server.calls, ['GET']);
    await f.tap(manage.delete);
    await f.tap(manage.delete_action);
    await f.until(() => f.returned);
    expect(f.server.calls, ['GET', 'DELETE']);
    expect(f.storage.values, isEmpty);
  });

  scenario('삭제 불확실 시 사본과 관리 화면을 유지한다', (f) async {
    await f.seed();
    await f.open();
    f.server.dropNextWrite = true;
    await f.tap(manage.delete);
    await f.tap(manage.delete_action);
    await f.until(() => find.byType(CoconutPopup).evaluate().isNotEmpty);
    await f.settle();
    expect(f.popup.title, notice.delete_failed_title);
    await f.tap(t.confirm);
    expect(findText(_hint), findsOneWidget);
    expect(f.storage.values, isNotEmpty);
    expect(f.server.lockers, isNotEmpty);
  });

  scenario('지갑 정보에서 찾기를 열 때의 PIN 시트도 힌트 화면 이름으로 남는다', (f) async {
    await f.seed(local: false);
    f.enablePin();
    await f.open(findWallet: true);
    expect(find.byType(PinCheckScreen), findsOneWidget);
    expect(f.routes.names, [PassphraseHintFlows.routeName]);
    await f.tester.binding.handlePopRoute();
    await f.until(() => f.returned);
    expect(f.secrets.reads, isEmpty);
  });

  scenario('지갑 정보에서 찾기 확인 중 PIN 취소는 결과와 오류 없이 입력으로 돌아간다', (f) async {
    await f.seed(local: false);
    await f.open(findWallet: true);
    f.enablePin();
    await f.type(_answer);
    await f.tap(lookup.check);
    expect(find.byType(PinCheckScreen), findsOneWidget);
    await f.tester.binding.handlePopRoute();
    await f.settle();
    await f.until(
      () => findText(lookup.checking).evaluate().isEmpty || find.byType(CoconutPopup).evaluate().isNotEmpty,
    );
    await f.settle();
    expect(f.routes.names, [PassphraseHintFlows.routeName, PassphraseHintFlows.routeName]);
    expect(f.secrets.reads, hasLength(1));
    expect(find.byType(CoconutPopup), findsNothing);
    expect(findText(lookup.miss), findsNothing);
    expect(findText(lookup.match_wallet), findsNothing);
    expect(f.text, _answer);
    expect(f.button.isActive, isTrue);
  });

  scenario('지갑 정보에서 찾기 확인 중 보안 저장소 예외는 확인 불가 팝업을 보인다', (f) async {
    await f.seed(local: false);
    await f.open(findWallet: true);
    f.secrets.broken = true;
    await f.type(_answer);
    await f.tap(lookup.check);
    expect(find.byType(CoconutPopup), findsOneWidget);
    expect(f.popup.title, notice.unavailable_title);
    expect(f.popup.description, notice.unavailable_body);
    // 팝업 뒤 찾기 화면은 이미 진행 상태를 풀었다
    expect(f.field.enabled, isTrue);
    expect(findText(lookup.checking), findsNothing);
    await f.tap(t.confirm);
    expect(findText(lookup.miss), findsNothing);
    expect(findText(lookup.match_wallet), findsNothing);
    expect(f.text, _answer);
    expect(f.button.isActive, isTrue);
  });

  for (final restore in [true, false]) {
    scenario('답 확인 중 구독이 만료된 채 확인이 끝나면 재구독해도 일치를 표시하지 않는다 (복구 $restore)', (f) async {
      await f.seed(local: false);
      final keys = f.service.trackedKeys = _TrackedKeys(f.keys);
      await f.open(restore: restore, findWallet: !restore);
      await f.type(_answer);
      final reads = keys.reads;
      await f.tester.runAsync(() async {
        // 첫 await에서 지갑 정보는 인증을, 복구는 답 비교를 기다린다.
        final checking = f.button.onButtonClicked() as Future<void>;
        f.status(PremiumStatus.expired);
        await checking;
      });
      await f.tester.pump();
      expect(findText(manage.care_off_title), findsOneWidget);
      expect(keys.reads, restore ? greaterThan(reads) : equals(reads));
      f.status(PremiumStatus.active);
      await f.settle();
      expect(find.byType(CoconutPopup), findsNothing);
      expect(f.text, _answer);
      expect(findText(restore ? lookup.match_restore : lookup.match_wallet), findsNothing);
      expect(f.button.text, lookup.check);
      expect(f.button.isActive, isTrue);
    });

    scenario('찾기 오답, 다시 입력, 일치와 구독 변경 (복구 $restore)', (f) async {
      await f.seed(local: false);
      await f.open(restore: restore, findWallet: !restore);
      expect(f.field.obscureText, isTrue);
      expect(f.field.autocorrect, isFalse);
      expect(f.field.enableIMEPersonalizedLearning, isFalse);
      expect(f.field.maxLines, 1);
      expect(f.button.isActive, isFalse);
      f.field.onSuffixPressed!();
      await f.tester.pump();
      expect(f.field.obscureText, isFalse);
      await f.type('a' * 110);
      expect(f.text.length, 100);
      await f.check('wrong');
      expect(findText(lookup.miss), findsOneWidget);
      expect(f.text, 'wrong');
      await f.type('again');
      await f.settle();
      expect(findText(lookup.miss), findsNothing);
      await f.check(_answer);
      final match = restore ? lookup.match_restore : lookup.match_wallet;
      expect(findText(match), findsOneWidget);
      expect(f.button.text, restore ? lookup.restore_with : t.confirm);
      expect(findText(lookup.restore_with), restore ? findsOneWidget : findsNothing);
      expect(findText(lookup.match_note_wallet), restore ? findsNothing : findsOneWidget);
      expect(f.secrets.reads, hasLength(restore ? 0 : 3));
      final press = f.button.onButtonClicked;
      f.status(PremiumStatus.verifying);
      press();
      await f.tester.pump();
      expect(f.returned, isFalse);
      expect(findText(manage.care_verifying), findsOneWidget);
      expect(findText(_hint), findsNothing);
      expect(findText(match), findsNothing);
      expect(find.byType(CoconutTextField), findsNothing);
      f.status(PremiumStatus.expired);
      await f.tester.pump();
      expect(findText(manage.care_off_title), findsOneWidget);
      f.status(PremiumStatus.active);
      await f.tester.pump();
      expect(f.text, _answer);
      await f.type('edited');
      await f.settle();
      expect(findText(match), findsNothing);
      expect(f.button.text, lookup.check);
      expect(findText(lookup.restore_with), findsNothing);
      expect(f.restored, isNull);
    });

    scenario('기본 계정이 아닌 경로에서 맞혀도 직접 복구를 제공하지 않는다 (복구 $restore)', (f) async {
      final other = _wallet(_answer, account: 2);
      await f.seed(local: false, owner: other);
      await f.open(restore: restore, findWallet: !restore, from: restore ? null : _wallet('', account: 1));
      final path = other.hotWalletMetadata!.derivationPath;
      expect(findText(lookup.path(path: path)), findsOneWidget);
      await f.check(_answer);
      expect(findText(lookup.other_account_note(path: path)), findsOneWidget);
      expect(f.button.text, t.confirm);
      await f.type('edited');
      await f.settle();
      expect(findText(lookup.other_account_note(path: path)), findsNothing);
      expect(f.button.text, lookup.check);
      await f.check(_answer);
      final reads = f.secrets.reads.length;
      await f.tap(t.confirm);
      expect(f.returned, isTrue);
      expect(f.secrets.reads, hasLength(reads));
      expect(f.restored, isNull);
    });
  }

  scenario('미구독 찾기는 먼저 안내한 뒤 구매에 성공하면 힌트를 보여준다', (f) async {
    await f.seed(local: false);
    f.status(PremiumStatus.none);
    await f.open(restore: true);
    expect(f.popup.title, lookup.found_locked_title);
    expect(f.popup.description, lookup.found_locked_body);
    expect(findText(_hint), findsNothing);
    await f.tap(lookup.care_view);
    await f.until(() => find.byType(PremiumPaywallScreen).evaluate().isNotEmpty);
    await f.settle();
    expect(
      f.tester.widget<PremiumPaywallScreen>(find.byType(PremiumPaywallScreen)).source,
      PaywallSource.passphraseHint,
    );
    f.status(PremiumStatus.active);
    Navigator.pop(f.tester.element(find.byType(PremiumPaywallScreen)), true);
    await f.until(() => findText(_hint).evaluate().isNotEmpty);
    await f.settle();
    expect(findText(lookup.check), findsOneWidget);
    expect(f.server.calls, ['GET']);
  });

  scenario('구독 확인 중 찾으면 잠금 안내 없이 중립 문구를 보인다', (f) async {
    await f.seed(local: false);
    f.status(PremiumStatus.verifying);
    await f.open(restore: true);
    expect(find.byType(CoconutPopup), findsNothing);
    expect(findText(manage.care_verifying), findsOneWidget);
    expect(findText(_hint), findsNothing);
    f.status(PremiumStatus.active);
    await f.tester.pump();
    expect(findText(_hint), findsOneWidget);
  });

  for (final update in [true, false]) {
    scenario('기본 지갑 찾기 안내에서 닫으면 원래 화면으로 돌아간다 (새 버전 $update)', (f) async {
      if (update) f.newer();
      await f.open(findWallet: true);
      expect(f.popup.title, update ? notice.update_title : notice.not_found_title);
      await f.tap(update ? t.close : t.confirm);
      await f.until(() => f.returned);
      expect(find.text('home'), findsOneWidget);
      expect(f.restored, isNull);
    });
  }

  scenario('서버 조회 대기 중 다시 눌러도 인증과 서버 호출은 한 번뿐이다', (f) async {
    f.server.hold = Completer<void>();
    await f.tester.runAsync(() async {
      unawaited(_flows.openFind(f.home, wallet: f.base).then((_) => f.returned = true));
    });
    await f.until(() => f.secrets.reads.isNotEmpty);
    await _flows.openFind(f.home, wallet: f.base);
    expect(f.returned, isFalse);
    f.server.hold!.complete();
    await f.until(() => find.byType(CoconutPopup).evaluate().isNotEmpty);
    await f.settle();
    expect(f.secrets.reads, hasLength(1));
    expect(f.server.calls, ['GET']);
    await f.tap(t.confirm);
    await f.until(() => f.returned);
    expect(f.routes.names, ['/passphrase-hint']);
  });

  scenario('표시할 수 없는 날짜는 생략하고 힌트는 읽을 수 있다', (f) async {
    await f.seed(day: 100000001);
    await f.open();
    expect(findText(_hint), findsOneWidget);
    expect(findText(manage.checked_line), findsOneWidget);
  });

  scenario('디버그 구독 우회는 실제 구독이 없어도 확인한다', (f) async {
    await f.seed();
    await f.premium.setDebugOverride(true);
    f.status(PremiumStatus.none);
    await f.open();
    expect(findText(_hint), findsOneWidget);
    await f.tap(manage.edit);
    expect(f.text, _hint);
    expect(find.byType(PremiumPaywallScreen), findsNothing);
  });

  testWidgets('서비스가 없으면 세 진입점 모두 인증과 화면 전환 없이 종료', (tester) async {
    final f = _Flow(tester);
    await f.start(enabled: false);
    await _flows.openSave(f.home, wallet: f.wallet);
    await _flows.openFind(f.home, wallet: f.base);
    expect(await _flows.findForRestore(f.home, mnemonic: _words), isNull);
    expect(f.routes.names, isEmpty);
    expect(f.secrets.reads, isEmpty);
    expect(f.server.calls, isEmpty);
  });
}
