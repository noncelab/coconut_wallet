import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/watch_only_wallet.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/screens/passphrase_hint/passphrase_hint_flows.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/services/analytics_service.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_api.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_crypto.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_wallet/utils/nfkd_util.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../../services/passphrase_hint/fake_passphrase_hint_api.dart';
import '../safety/safety_test_harness.dart' show findText, useLocale;

const _words = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
const _answer = '바다 é ';
const _hint = '우리만 아는 힌트';
const _draft = '작성하던 힌트';
const _remote = '다른 휴대폰의 힌트';
const _flows = PassphraseHintFlows();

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

/// 기기에서 가져온 보기 전용 지갑. 힌트 보관은 보기 전용 지갑에만 있다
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

List<int> _path(SinglesigWalletItem wallet) => PassphraseHintService.pathOf(_single(wallet).derivationPath);

class _Flow {
  _Flow(this.tester);
  final WidgetTester tester;
  final server = _Server();
  final storage = MemorySecureStorage();
  final premium = FakeEntitlementService(initial: const PremiumState(PremiumStatus.active));
  final routes = _Routes();
  late final service = _Service(api: server, storage: SecureStorageRepository.withStorage(storage));
  late final base = _wallet('');
  late final wallet = _wallet(_answer);
  late final keys = service.keysFor(_key(base));
  late final path = _path(wallet);
  late BuildContext home;
  bool returned = false;

  /// 기기를 읽은 횟수. 읽으면 늘 패스프레이즈 없이 연 기본 지갑이 나온다
  int deviceReads = 0;

  Future<void> start({bool enabled = true}) async {
    useLocale(AppLocale.ko);
    final cursor = EditableText.debugDeterministicCursor;
    EditableText.debugDeterministicCursor = true;
    addTearDown(() => EditableText.debugDeterministicCursor = cursor);
    final network = NetworkType.currentNetworkType;
    NetworkType.setNetworkType(NetworkType.regtest);
    final reader = PassphraseHintFlows.readWallet;
    PassphraseHintFlows.readWallet = (context, source, {required base}) async {
      deviceReads++;
      return WatchOnlyWallet('scanned', 0, 0, this.base.descriptor, null, null, source.name);
    };
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.reset();
      NetworkType.setNetworkType(network);
      PassphraseHintFlows.readWallet = reader;
      premium.dispose();
      // 결제 화면과 그 화면이 띄우는 구독 완료 화면만 다른 이름을 쓴다
      expect(
        routes.names.where((name) => name != AppRouteNames.premiumPaywall && name != '/premium/purchased'),
        everyElement('/passphrase-hint'),
      );
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<PassphraseHintService?>.value(value: enabled ? service : null),
          Provider<EntitlementService>.value(value: premium),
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
      path: _path(target),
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

  /// 보관은 [wallet]에서, 찾기([findWallet])는 기본 지갑 [base]에서 연다.
  /// 사본이 없는 첫 보관은 기본 지갑을 읽고 확인해 소개까지 간다. [link]가 false면 그 앞 화면에서 멈춘다
  Future<void> open({bool findWallet = false, bool link = true}) async {
    await tester.runAsync(() async {
      final future = findWallet ? _flows.openFind(home, wallet: base) : _flows.openSave(home, wallet: wallet);
      unawaited(future.then((_) => returned = true));
    });
    await until(() => routes.names.isNotEmpty || returned);
    await settle();
    final copy = t.passphrase_hint;
    if (findWallet || !link || findText(copy.base.title).evaluate().isEmpty) return;
    await tap(copy.read.scan);
    await tap(copy.base.check_confirm, wait: false);
    await until(() => findText(copy.base.check_title).evaluate().isEmpty);
    await settle();
    // 시나리오는 소개부터의 서버 호출만 센다
    server.calls.clear();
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

  /// 누를 수 있는 힌트 카드. 잠겨 있고 서버 일이 없을 때만 있다
  Finder get card =>
      find.ancestor(of: findText(t.passphrase_hint.card.label), matching: find.byType(ShrinkAnimationButton));

  /// 진짜 힌트 글은 화면 구성 어디에도 없다(가려진 채로도, 아래 화면에도)
  void expectHidden(String hint, {String? reason}) {
    expect(findText(hint, skipOffstage: false), findsNothing, reason: reason);
    expect(find.textContaining(hint.substring(0, 4), skipOffstage: false), findsNothing, reason: reason);
  }

  Future<void> press(Finder target) async {
    await tester.runAsync(() => tester.tap(target));
    await tester.pump();
    await settle();
  }

  /// [target]을 누르면 힌트에서 온 Care+ 결제 화면이 열린다. 사지 않고 닫는다
  Future<void> expectPaywall(Finder target) async {
    await press(target);
    expect(tester.widget<PremiumPaywallScreen>(find.byType(PremiumPaywallScreen)).source, PaywallSource.passphraseHint);
    Navigator.pop(tester.element(find.byType(PremiumPaywallScreen)), false);
    await settle();
    expect(find.byType(PremiumPaywallScreen), findsNothing);
  }

  /// 결제 화면에서 구독을 마치고 구독 완료 화면까지 닫는다. 그 아래에서는 힌트 [hidden]이 미리 풀리지 않는다
  Future<void> subscribe({required String hidden}) async {
    status(PremiumStatus.active);
    final welcome = find.byKey(const Key('premium-result-purchased'));
    await until(() => welcome.evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 2));
    expectHidden(hidden, reason: '결제 화면 아래에서 먼저 풀렸다');
    Navigator.of(tester.element(welcome)).pop();
    await until(() => findText(hidden).evaluate().isNotEmpty);
    await settle();
    expect(find.byType(PremiumPaywallScreen), findsNothing);
  }

  /// 서버 확인이 끝났고 알림이 없다
  void expectChecked() {
    expect(find.byType(SafetyStatusBanner), findsNothing);
    expect(button.isActive, isTrue);
  }

  /// 알림 [title]은 카드 위 같은 자리의 노란 박스다
  void expectNotice(String title) {
    final banner = find.byType(SafetyStatusBanner);
    expect(tester.widget<SafetyStatusBanner>(banner).title, title);
    expect(tester.widget<SafetyStatusBanner>(banner).background, home.coconutColors.warningSurface);
    expect(tester.getBottomLeft(banner).dy, lessThan(tester.getTopLeft(findText(t.passphrase_hint.card.label)).dy));
  }

  void expectManageIdle(String label) {
    expect(findText(t.passphrase_hint.intro.checking, skipOffstage: false), findsNothing);
    expect(findText(t.passphrase_hint.editor.saving, skipOffstage: false), findsNothing);
    final buttons = tester.widgetList<FixedBottomButton>(find.byType(FixedBottomButton, skipOffstage: false));
    expect(buttons.singleWhere((button) => button.text == label).isActive, isTrue);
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
    f.expectChecked();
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
    expect(f.deviceReads, 1, reason: '구독한 뒤 기기를 다시 읽지 않는다');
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
    await f.open(findWallet: true);
    expect(f.popup.title, notice.unavailable_title);
  });

  scenario('미구독 소개에서 내 힌트를 찾으면 결제 없이 관리하고 삭제한다', (f) async {
    f.status(PremiumStatus.expired);
    await f.open();
    expect(find.byType(PremiumChip), findsOneWidget);
    // 소개를 연 뒤 다른 휴대폰에서 이 지갑의 힌트를 저장했다
    await f.seed(local: false);
    await f.write();
    expect(findText(intro.found_mine_toast), findsOneWidget);
    expect(f.button.text, manage.care_view);
    f.expectHidden(_hint);
    expect(f.routes.names, ['/passphrase-hint']);
    await f.tap(manage.delete);
    await f.tap(manage.delete_action);
    await f.until(() => f.returned);
    expect(f.server.calls, ['GET', 'DELETE']);
  });

  scenario('소개에서 다른 지갑의 힌트는 덮어쓰지 않고 구독 상태에 따라 가린다', (f) async {
    f.status(PremiumStatus.none);
    await f.open();
    // 소개를 연 뒤 같은 니모닉의 다른 패스프레이즈 지갑이 먼저 저장했다
    await f.seed(local: false, owner: _wallet('other'));
    await f.write();
    expect(findText(hint.other_owner.heading), findsOneWidget);
    expect(f.button.text, manage.care_view);
    expect(find.byType(PremiumPaywallScreen), findsNothing);
    f.expectHidden(_hint);
    await f.expectPaywall(f.card);
    await f.expectPaywall(findText(manage.care_view));
    f.status(PremiumStatus.active);
    await f.tester.pump();
    expect(findText(_hint), findsOneWidget);
    expect(f.button.text, t.confirm);
    // 확인 중에는 같은 카드가 반짝이고 큰 버튼은 꺼진다
    f.status(PremiumStatus.verifying);
    await f.tester.pump();
    f.expectHidden(_hint);
    expect(find.byType(Shimmer), findsOneWidget);
    expect(f.button.isActive, isFalse);
    f.status(PremiumStatus.active);
    await f.settle();
    await f.tap(t.confirm);
    await f.until(() => f.returned);
  });

  for (final update in [false, true]) {
    scenario('소개 조회 오류 후 소개 유지 (새 버전 $update)', (f) async {
      await f.open();
      if (update) {
        f.newer();
      } else {
        f.server.readFails = true;
      }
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
    expect(find.byType(Shimmer), findsOneWidget);
    expect(find.byType(CoconutTextField), findsNothing);
    expect(f.button.isActive, isFalse);
    f.expectHidden(_hint);
    f.expectHidden(_draft);
    f.status(PremiumStatus.expired);
    await f.tester.pump();
    f.expectHidden(_hint);
    f.expectHidden(_draft);
    expect(f.button.text, manage.care_view);
    await f.expectPaywall(f.card);
    await f.expectPaywall(findText(manage.care_view));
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

  scenario('실행 대기 중인 조회를 두고 나가도 내 힌트의 사본을 갱신한다', (f) async {
    await f.seed();
    // 첫 요청은 기존 버전으로 멈추고, 화면에서 시작한 두 번째 요청만 새 버전을 읽는다.
    final hold = f.server.holdNextRead = Completer<void>();
    final first = f.service.prepare(walletId: 1, keys: f.keys, protectedKey: _key(f.wallet));
    await f.until(() => f.server.calls.isNotEmpty);
    await f.seed(local: false, hint: _remote, revision: 2);
    await f.open();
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
      await f.until(() => deleting ? f.returned : findText(manage.edit).evaluate().isNotEmpty);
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

  scenario('관리에서 휴대폰 사본을 먼저 보이고 기기 없이 서버의 새 버전으로 한 번 갱신', (f) async {
    await f.seed();
    await f.seed(local: false, hint: _remote, revision: 2);
    f.server.hold = Completer<void>();
    await f.open();
    expect(findText(_hint), findsOneWidget);
    expect(find.byType(SafetyStatusBanner), findsNothing);
    expect(f.button.isActive, isFalse);
    f.server.hold!.complete();
    await f.until(() => f.button.isActive);
    await f.settle();
    expect(findText(_hint), findsNothing);
    expect(findText(_remote), findsOneWidget);
    f.expectChecked();
    expect(findText(hint.card.meta(date: '2025.12.12', revision: 2)), findsOneWidget);
    expect(f.server.calls, ['GET']);
    expect(f.deviceReads, 0);
  });

  scenario('관리에서 다른 소유자로 바뀌면 오래된 사본을 걷고 안내로 교체', (f) async {
    await f.seed();
    await f.seed(local: false, hint: _remote, owner: _wallet('different'));
    await f.open();
    expect(findText(hint.other_owner.heading), findsOneWidget);
    expect(findText(_remote), findsOneWidget);
    expect(findText(manage.delete), findsNothing);
    expect(f.storage.values, isEmpty);
    expect(f.deviceReads, 0);
  });

  scenario('지갑 ID가 재사용되어 사본의 키가 다르면 기본 지갑 연결부터 시작', (f) async {
    await f.seed(owner: _wallet('old wallet'));
    await f.open(link: false);
    expect(findText(hint.base.title), findsOneWidget);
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
      if (update) {
        f.expectChecked();
      } else {
        f.expectNotice(manage.unchecked_line);
      }
      expect(findText(_hint), findsOneWidget);
      expect(f.storage.values, isNotEmpty);
    });
  }

  scenario('관리에서 구독 확인과 만료 즉시 힌트를 감추고 만료 시 주 버튼으로 결제창을 연다', (f) async {
    await f.seed();
    await f.open();
    expect(findText(_hint), findsOneWidget);
    final place = f.tester.getTopLeft(findText(hint.card.label));
    // 확인 중: 같은 카드가 반짝이고 큰 버튼은 꺼진다. 카드를 눌러도 결제 화면으로 가지 않는다
    f.status(PremiumStatus.verifying);
    await f.tester.pump();
    f.expectHidden(_hint);
    expect(find.byType(Shimmer), findsOneWidget);
    expect(f.button.isActive, isFalse);
    expect(f.card, findsNothing);
    // 동작 줄이기 설정이면 반짝이지 않는다
    f.tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(f.tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await f.tester.pump();
    expect(find.byType(Shimmer), findsNothing);
    f.expectHidden(_hint);
    f.tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await f.tester.pump();
    f.status(PremiumStatus.expired);
    await f.tester.pump();
    f.expectHidden(_hint);
    expect(f.button.text, manage.care_view);
    expect(f.tester.getTopLeft(findText(hint.card.label)), place, reason: '카드 자리가 달라졌다');
    await f.expectPaywall(f.card);
    await f.expectPaywall(findText(manage.care_view));
    expect(f.server.calls, ['GET']);
  });

  scenario('서버에 없으면 사본으로 다시 저장한다', (f) async {
    await f.seed();
    f.server.lockers.clear();
    await f.open();
    f.expectNotice(manage.server_missing_line);
    expect(f.button.text, manage.save_again);
    await f.tap(manage.save_again);
    await f.until(() => findText(manage.edit).evaluate().isNotEmpty);
    await f.settle();
    f.expectChecked();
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

  scenario('미구독 찾기는 팝업 없이 가린 카드 화면을 열고, 구독하면 그 화면에서 이어서 확인한다', (f) async {
    await f.seed(local: false);
    f.status(PremiumStatus.none);
    await f.open(findWallet: true);
    expect(find.byType(CoconutPopup), findsNothing);
    f.expectHidden(_hint);
    expect(f.button.text, manage.care_view);
    expect(findText(lookup.path(path: PassphraseHintService.pathText(f.path))), findsNothing);
    await f.expectPaywall(f.card);
    await f.tap(manage.care_view);
    expect(find.byType(PremiumPaywallScreen), findsOneWidget);
    await f.subscribe(hidden: _hint);
    expect(findText(lookup.path(path: PassphraseHintService.pathText(f.path))), findsOneWidget);
    expect(f.button.text, hint.scan.check_scan);
    expect(f.button.isActive, isTrue);
    expect(f.server.calls, ['GET']);
    expect(f.deviceReads, 0);
  });

  scenario('구독 확인 중 찾으면 같은 카드가 반짝이며 기다리고, 확인되면 글을 보인다', (f) async {
    await f.seed(local: false);
    f.status(PremiumStatus.verifying);
    await f.open(findWallet: true);
    expect(find.byType(CoconutPopup), findsNothing);
    expect(find.byType(Shimmer), findsOneWidget);
    expect(f.button.isActive, isFalse);
    f.expectHidden(_hint);
    f.status(PremiumStatus.active);
    await f.tester.pump();
    expect(findText(_hint), findsOneWidget);
  });

  scenario('잠긴 관리 화면에서 구독하면 결제 화면이 걷힐 때 글이 풀리고, 구독이 끝나면 그 프레임에 가린다', (f) async {
    await f.seed();
    f.status(PremiumStatus.none);
    // 서버 확인이 끝나기 전에는 카드를 눌러도 결제 화면으로 가지 않는다(확인 결과를 잃지 않는다)
    final hold = f.server.holdNextRead = Completer<void>();
    await f.open();
    expect(f.card, findsNothing);
    expect(f.button.isActive, isFalse);
    hold.complete();
    await f.until(() => f.button.isActive);
    await f.settle();
    f.expectHidden(_hint);
    await f.press(f.card);
    expect(find.byType(PremiumPaywallScreen), findsOneWidget);
    await f.subscribe(hidden: _hint);
    expect(f.button.text, manage.edit);
    expect(f.card, findsNothing);
    // 풀린 직후든 풀리는 도중이든, 구독이 끝난 프레임에 글이 남지 않는다
    f.status(PremiumStatus.none);
    await f.tester.pump();
    f.expectHidden(_hint, reason: '구독이 끝난 프레임에 힌트 글이 남았다');
    f.status(PremiumStatus.active);
    await f.tester.pump();
    await f.tester.pump(const Duration(milliseconds: 100));
    f.status(PremiumStatus.none);
    await f.tester.pump();
    f.expectHidden(_hint, reason: '풀리는 도중 구독이 끝났는데 힌트 글이 남았다');
    expect(f.server.calls, ['GET']);
  });

  for (final update in [true, false]) {
    scenario('기본 지갑 찾기 안내에서 닫으면 원래 화면으로 돌아간다 (새 버전 $update)', (f) async {
      if (update) f.newer();
      await f.open(findWallet: true);
      expect(f.popup.title, update ? notice.update_title : hint.scan.not_found_title);
      await f.tap(update ? t.close : t.confirm);
      await f.until(() => f.returned);
      expect(find.text('home'), findsOneWidget);
    });
  }

  scenario('서버 조회 대기 중 다시 눌러도 서버 호출은 한 번뿐이다', (f) async {
    final hold = f.server.holdNextRead = Completer<void>();
    await f.tester.runAsync(() async {
      unawaited(_flows.openFind(f.home, wallet: f.base).then((_) => f.returned = true));
    });
    await f.until(() => f.server.calls.isNotEmpty);
    await _flows.openFind(f.home, wallet: f.base);
    expect(f.returned, isFalse);
    hold.complete();
    await f.until(() => find.byType(CoconutPopup).evaluate().isNotEmpty);
    await f.settle();
    expect(f.server.calls, ['GET']);
    await f.tap(t.confirm);
    await f.until(() => f.returned);
    expect(f.routes.names, ['/passphrase-hint']);
  });

  scenario('표시할 수 없는 날짜는 생략하고 힌트는 읽을 수 있다', (f) async {
    await f.seed(day: 100000001);
    await f.open();
    expect(findText(_hint), findsOneWidget);
    f.expectChecked();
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

  testWidgets('서비스가 없으면 두 진입점 모두 기기 읽기와 화면 전환 없이 종료', (tester) async {
    final f = _Flow(tester);
    await f.start(enabled: false);
    await _flows.openSave(f.home, wallet: f.wallet);
    await _flows.openFind(f.home, wallet: f.base);
    expect(f.routes.names, isEmpty);
    expect(f.deviceReads, 0);
    expect(f.server.calls, isEmpty);
  });
}
