import 'package:coconut_wallet/utils/text_utils.dart';
import 'dart:async';

import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/providers/view_model/wallet_add/hot_wallet_restore_view_model.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/screens/home/wallet_add/hot_wallet/hot_wallet_restore_screen.dart';
import 'package:coconut_wallet/screens/home/wallet_add/hot_wallet/widgets/passphrase_options_section.dart';
import 'package:coconut_wallet/screens/passphrase_hint/passphrase_hint_flows.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/overlays/coconut_loading_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:coconut_wallet/services/analytics_service.dart';

import '../../../../services/passphrase_hint/fake_passphrase_hint_api.dart';

class _FakeWalletProvider extends Fake implements WalletProvider {
  @override
  List<WalletItemBase> get walletItemList => const [];
}

class _FakePreferenceProvider extends Fake implements PreferenceProvider {
  @override
  String get language => 'ko';
}

/// 화면 없이 진입만 기록하고 [result]를 돌려준다
class _Flows extends PassphraseHintFlows {
  final mnemonics = <String>[];
  final result = Completer<String?>();

  /// 화면이 넘긴 "아직 같은 결과를 원하는가"
  bool Function()? stillValid;

  /// 화면이 넘긴 "기다림이 끝났다"
  VoidCallback? onSettled;

  @override
  Future<String?> findForRestore(
    BuildContext context, {
    required String mnemonic,
    bool Function()? stillValid,
    VoidCallback? onSettled,
  }) {
    mnemonics.add(mnemonic);
    this.stillValid = stillValid;
    this.onSettled = onSettled;
    return result.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    LocaleSettings.setLocaleSync(AppLocale.ko);
  });

  Future<void> openRestore(WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          InheritedProvider<WalletProvider>.value(value: _FakeWalletProvider()),
          InheritedProvider<PreferenceProvider>.value(value: _FakePreferenceProvider()),
          Provider<AnalyticsService>.value(value: AnalyticsService(null, true)),
        ],
        child: MaterialApp(
          theme: buildCoconutThemeData(),
          home: Builder(
            builder:
                (context) => TextButton(
                  onPressed:
                      () => Navigator.of(
                        context,
                      ).push(MaterialPageRoute<void>(builder: (_) => const HotWalletRestoreScreen())),
                  child: const Text('open restore'),
                ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open restore'));
    await tester.pumpAndSettle();
  }

  testWidgets('system Back closes an empty restore form when the keyboard is closed', (tester) async {
    await openRestore(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(HotWalletRestoreScreen), findsNothing);
    expect(find.text('open restore'), findsOneWidget);
  });

  testWidgets('repeated system Back closes restore only once', (tester) async {
    await openRestore(tester);
    await tester.binding.handlePopRoute();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(HotWalletRestoreScreen), findsNothing);
    expect(find.text('open restore'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('system Back with a keyboard keeps the restore form until the next Back', (tester) async {
    await openRestore(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(HotWalletRestoreScreen), findsOneWidget);
    expect(
      tester.widgetList<EditableText>(find.byType(EditableText)).any((field) => field.focusNode.hasFocus),
      isFalse,
    );
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(HotWalletRestoreScreen), findsNothing);
  });

  testWidgets('system Back preserves entered words until exit is confirmed', (tester) async {
    await openRestore(tester);
    await tester.enterText(find.byType(EditableText).first, 'abandon');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      find.text(TextUtils.preventLineBreakInsideWords(t.wallet_home_screen.hot_wallet_restore.stop_restore_title)),
      findsOneWidget,
    );
    await tester.tap(find.text(t.no));
    await tester.pumpAndSettle();
    expect(find.byType(HotWalletRestoreScreen), findsOneWidget);
    expect(find.text('abandon'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.yes));
    await tester.pumpAndSettle();
    expect(find.byType(HotWalletRestoreScreen), findsNothing);
  });

  group('보관한 힌트 찾기 링크', () {
    const words = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
    final link = find.byKey(const ValueKey('hot-wallet-restore-find-hint'));
    late _Flows flows;

    tearDown(() => PassphraseHintFlows.instance = const PassphraseHintFlows());

    /// 옵션 칸이 펼쳐지는 애니메이션과 지문 계산 대기 타이머까지 넘긴다
    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    Future<HotWalletRestoreViewModel> pumpRestore(WidgetTester tester, {required bool withService}) async {
      // 가짜는 테스트 본문(가짜 시계 안)에서 만든다. 밖에서 만든 Completer는 pump로 끝나지 않는다
      flows = _Flows();
      PassphraseHintFlows.instance = flows;
      tester.view.physicalSize = const Size(430, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            InheritedProvider<WalletProvider>.value(value: _FakeWalletProvider()),
            InheritedProvider<PreferenceProvider>.value(value: _FakePreferenceProvider()),
            Provider<AnalyticsService>.value(value: AnalyticsService(null, true)),
            Provider<PassphraseHintService?>.value(
              value:
                  withService
                      ? PassphraseHintService(
                        api: FakePassphraseHintApi(),
                        storage: SecureStorageRepository.withStorage(MemorySecureStorage()),
                      )
                      : null,
            ),
          ],
          child: MaterialApp(theme: buildCoconutThemeData(), home: const HotWalletRestoreScreen()),
        ),
      );
      await settle(tester);
      return tester.element(find.byType(PassphraseOptionsSection)).read<HotWalletRestoreViewModel>();
    }

    testWidgets('서비스가 없으면 니모닉이 맞고 옵션이 켜져도 보이지 않는다', (tester) async {
      final viewModel = await pumpRestore(tester, withService: false);
      viewModel.setScannedWords(words.split(' '));
      viewModel.setUsePassphrase(true);
      await settle(tester);
      expect(link, findsNothing);
    });

    testWidgets('니모닉이 맞고 패스프레이즈 옵션이 켜졌을 때만 보인다', (tester) async {
      final viewModel = await pumpRestore(tester, withService: true);
      viewModel.setUsePassphrase(true);
      await settle(tester);
      expect(link, findsNothing, reason: '니모닉이 비어 있다');

      viewModel.setScannedWords(words.split(' '));
      await settle(tester);
      expect(link, findsOneWidget);
      expect(find.text(t.passphrase_hint.find.restore_link), findsOneWidget);

      viewModel.updateWord(11, 'abandon');
      await settle(tester);
      expect(link, findsNothing, reason: '체크섬이 틀리다');

      viewModel.updateWord(11, 'about');
      viewModel.setUsePassphrase(false);
      await settle(tester);
      expect(link, findsNothing, reason: '옵션이 꺼졌다');
    });

    testWidgets('맞힌 패스프레이즈를 입력칸에 넣고 옵션은 켜 둔다', (tester) async {
      final viewModel = await pumpRestore(tester, withService: true);
      viewModel.setScannedWords(words.split(' '));
      viewModel.setUsePassphrase(true);
      await settle(tester);

      await tester.tap(link);
      await tester.pump();
      expect(flows.mnemonics, [words]);

      flows.result.complete('ppoppi2015');
      await settle(tester);
      expect(viewModel.passphrase, 'ppoppi2015');
      expect(viewModel.usePassphrase, isTrue);
      final field = find.descendant(of: find.byType(PassphraseOptionsSection), matching: find.byType(EditableText));
      expect(tester.widget<EditableText>(field).controller.text, 'ppoppi2015');
      expect(tester.takeException(), isNull);
    });

    testWidgets('찾는 동안 단어가 바뀌었거나 맞히지 못했으면 넣지 않는다', (tester) async {
      final viewModel = await pumpRestore(tester, withService: true);
      viewModel.setScannedWords(words.split(' '));
      viewModel.setUsePassphrase(true);
      await settle(tester);

      await tester.tap(link);
      await tester.pump();
      expect(flows.stillValid!(), isTrue);
      viewModel.setScannedWords(words.split(' ').reversed.toList());
      expect(flows.stillValid!(), isFalse, reason: '옛 니모닉의 늦은 결과는 열지 않는다');
      expect(flows.mnemonics, [words]);
      flows.result.complete('ppoppi2015');
      await settle(tester);
      expect(viewModel.passphrase, isEmpty);

      flows = _Flows();
      PassphraseHintFlows.instance = flows;
      viewModel.setScannedWords(words.split(' '));
      await settle(tester);
      await tester.tap(link);
      flows.result.complete(null);
      await settle(tester);
      expect(flows.mnemonics, [words]);
      expect(viewModel.passphrase, isEmpty);
      expect(viewModel.usePassphrase, isTrue);
    });
    Finder passphraseField() =>
        find.descendant(of: find.byType(PassphraseOptionsSection), matching: find.byType(EditableText));

    testWidgets('찾기를 그만두면 이미 넣은 패스프레이즈를 그대로 둔다', (tester) async {
      final viewModel = await pumpRestore(tester, withService: true);
      viewModel.setScannedWords(words.split(' '));
      viewModel.setUsePassphrase(true);
      await settle(tester);
      await tester.enterText(passphraseField(), 'my guess');
      await settle(tester);
      expect(viewModel.passphrase, 'my guess');

      await tester.tap(link);
      flows.result.complete(null);
      await settle(tester);
      expect(flows.mnemonics, [words]);
      expect(viewModel.passphrase, 'my guess');
      expect(tester.widget<EditableText>(passphraseField()).controller.text, 'my guess');
    });

    testWidgets('찾는 동안 SeedQR로 바꾸면 결과를 버려, 돌아온 입력칸과 복구에 쓰는 값이 같다', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (call) async => 1, // 카메라 허용됨
      );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('flutter.baseflow.com/permissions/methods'),
          null,
        ),
      );
      final viewModel = await pumpRestore(tester, withService: true);
      viewModel.setScannedWords(words.split(' '));
      viewModel.setUsePassphrase(true);
      await settle(tester);
      await tester.enterText(passphraseField(), 'wrong guess');
      await settle(tester);

      await tester.tap(link);
      await tester.pump();
      await tester.tap(find.byTooltip(t.wallet_home_screen.hot_wallet_restore.scan_seed_qr));
      await settle(tester);
      expect(find.byType(PassphraseOptionsSection), findsNothing, reason: 'SeedQR 모드에서는 입력칸이 없다');
      expect(flows.stillValid!(), isFalse);

      flows.result.complete('ppoppi2015');
      await settle(tester);
      await tester.tap(find.byTooltip(t.wallet_home_screen.hot_wallet_restore.enter_mnemonic));
      await settle(tester);
      expect(viewModel.passphrase, 'wrong guess');
      expect(tester.widget<EditableText>(passphraseField()).controller.text, viewModel.passphrase);
      expect(tester.takeException(), isNull);
    });
    testWidgets('찾는 동안에는 링크가 진행 문구로 바뀌고 다시 눌리지 않는다', (tester) async {
      final viewModel = await pumpRestore(tester, withService: true);
      viewModel.setScannedWords(words.split(' '));
      viewModel.setUsePassphrase(true);
      await settle(tester);
      final before = tester.getSize(link);

      await tester.tap(link);
      await tester.pump();
      expect(find.descendant(of: link, matching: find.text(t.passphrase_hint.intro.checking)), findsOneWidget);
      expect(find.text(t.passphrase_hint.find.restore_link), findsNothing);
      expect(tester.getSize(link).height, before.height, reason: '문구가 바뀌어도 아래가 밀리지 않는다');
      await tester.tap(link, warnIfMissed: false);
      await tester.pump();
      expect(flows.mnemonics, [words]);

      flows.result.complete(null);
      await settle(tester);
      expect(find.text(t.passphrase_hint.find.restore_link), findsOneWidget);
      expect(find.text(t.passphrase_hint.intro.checking), findsNothing);
    });

    testWidgets('조회가 끝나면 결과 팝업이나 다음 화면이 떠 있어도 링크의 진행 문구를 내린다', (tester) async {
      final viewModel = await pumpRestore(tester, withService: true);
      viewModel.setScannedWords(words.split(' '));
      viewModel.setUsePassphrase(true);
      await settle(tester);
      await tester.tap(link);
      await tester.pump();
      expect(find.text(t.passphrase_hint.intro.checking), findsOneWidget);

      // 찾기는 아직 돌아오지 않았다(팝업이나 Found가 열려 있는 동안)
      flows.onSettled!();
      await tester.pump();
      expect(find.text(t.passphrase_hint.intro.checking), findsNothing);
      expect(find.text(t.passphrase_hint.find.restore_link), findsOneWidget);

      flows.result.complete('ppoppi2015');
      await settle(tester);
      expect(viewModel.passphrase, 'ppoppi2015');
    });

    testWidgets('찾는 동안 패스프레이즈 옵션을 끄면 화면이 다시 그려지기 전에도 늦은 결과를 받지 않는다', (tester) async {
      final viewModel = await pumpRestore(tester, withService: true);
      viewModel.setScannedWords(words.split(' '));
      viewModel.setUsePassphrase(true);
      await settle(tester);
      await tester.tap(link);
      await tester.pump();
      expect(flows.stillValid!(), isTrue);

      viewModel.setUsePassphrase(false);
      expect(passphraseField(), findsOneWidget, reason: '입력칸은 다음 프레임에야 사라진다');
      expect(flows.stillValid!(), isFalse);

      flows.result.complete('ppoppi2015');
      await settle(tester);
      viewModel.setUsePassphrase(true);
      await settle(tester);
      expect(viewModel.passphrase, isEmpty);
      expect(tester.widget<EditableText>(passphraseField()).controller.text, isEmpty);
    });

    testWidgets('찾는 동안 SeedQR로 바꾸려고 카메라 권한을 묻는 중에도 늦은 결과를 받지 않는다', (tester) async {
      final asked = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (call) async {
          await asked.future;
          return 1;
        },
      );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('flutter.baseflow.com/permissions/methods'),
          null,
        ),
      );
      final viewModel = await pumpRestore(tester, withService: true);
      viewModel.setScannedWords(words.split(' '));
      viewModel.setUsePassphrase(true);
      await settle(tester);
      await tester.tap(link);
      await tester.pump();
      expect(flows.stillValid!(), isTrue);

      await tester.tap(find.byTooltip(t.wallet_home_screen.hot_wallet_restore.scan_seed_qr));
      await settle(tester);
      expect(passphraseField(), findsOneWidget, reason: '권한을 묻는 동안 입력칸은 그대로다');
      expect(flows.stillValid!(), isFalse);
      asked.complete();
      await settle(tester);
    });

    testWidgets('기다리며 패스프레이즈를 쳤어도 확인된 답을 넣는다', (tester) async {
      final viewModel = await pumpRestore(tester, withService: true);
      viewModel.setScannedWords(words.split(' '));
      viewModel.setUsePassphrase(true);
      await settle(tester);

      await tester.tap(link);
      await tester.pump();
      await tester.enterText(passphraseField(), 'wrong guess');
      await settle(tester);
      expect(viewModel.passphrase, 'wrong guess');
      expect(flows.stillValid!(), isTrue, reason: '니모닉은 그대로다');

      flows.result.complete('ppoppi2015');
      await settle(tester);
      expect(viewModel.passphrase, 'ppoppi2015');
      expect(tester.widget<EditableText>(passphraseField()).controller.text, 'ppoppi2015');
    });

    testWidgets('복구를 시작하면 늦은 결과를 열지 않는다', (tester) async {
      // 키보드 닫기에서 멈춰 복구가 진행 중인 상태로 둔다
      final hide = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.textInput,
        (call) async {
          if (call.method == 'TextInput.hide') await hide.future;
          return null;
        },
      );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.textInput,
          null,
        ),
      );
      final viewModel = await pumpRestore(tester, withService: true);
      viewModel.setScannedWords(words.split(' '));
      viewModel.setUsePassphrase(true);
      await settle(tester);
      await tester.tap(link);
      await tester.pump();
      expect(flows.stillValid!(), isTrue);

      unawaited(tester.widget<FixedBottomButton>(find.byType(FixedBottomButton)).onButtonClicked() as Future<void>);
      await tester.pump();
      expect(flows.stillValid!(), isFalse);
    });
  });

  testWidgets('복구 진입점은 첫 await 전부터 연속 제출을 차단하고 실패 후 guard를 해제한다', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          InheritedProvider<WalletProvider>.value(value: _FakeWalletProvider()),
          InheritedProvider<PreferenceProvider>.value(value: _FakePreferenceProvider()),
          Provider<AnalyticsService>.value(value: AnalyticsService(null, true)),
        ],
        child: MaterialApp(theme: buildCoconutThemeData(), home: const HotWalletRestoreScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    var hideCallCount = 0;
    final firstHideGate = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.textInput,
      (call) async {
        if (call.method == 'TextInput.hide') {
          hideCallCount++;
          await firstHideGate.future;
        }
        return null;
      },
    );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.textInput,
        null,
      ),
    );

    final button = tester.widget<FixedBottomButton>(find.byType(FixedBottomButton));
    final firstSubmission = button.onButtonClicked() as Future<void>;
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(HotWalletRestoreScreen), findsOneWidget);
    expect(
      find.text(TextUtils.preventLineBreakInsideWords(t.wallet_home_screen.hot_wallet_restore.stop_restore_title)),
      findsNothing,
    );
    final hideCallsAfterFirstSubmission = hideCallCount;
    final duplicateSubmission = button.onButtonClicked() as Future<void>;
    await duplicateSubmission;
    await tester.pump();

    expect(hideCallsAfterFirstSubmission, greaterThan(0));
    expect(hideCallCount, hideCallsAfterFirstSubmission);
    expect(tester.widget<FixedBottomButton>(find.byType(FixedBottomButton)).isActive, isFalse);

    firstHideGate.complete();
    await tester.pumpAndSettle();
    expect(
      find.text(TextUtils.preventLineBreakInsideWords(t.wallet_home_screen.hot_wallet_restore.restore_failed)),
      findsOneWidget,
    );
    Navigator.of(
      tester.element(
        find.text(TextUtils.preventLineBreakInsideWords(t.wallet_home_screen.hot_wallet_restore.restore_failed)),
      ),
    ).pop();
    await tester.pumpAndSettle();
    await firstSubmission;

    expect(find.byType(CoconutLoadingOverlay), findsNothing);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.textInput,
      (call) async {
        if (call.method == 'TextInput.hide') hideCallCount++;
        return null;
      },
    );
    final nextSubmission =
        tester.widget<FixedBottomButton>(find.byType(FixedBottomButton)).onButtonClicked() as Future<void>;
    await tester.pumpAndSettle();
    expect(hideCallCount, greaterThan(hideCallsAfterFirstSubmission));
    Navigator.of(
      tester.element(
        find.text(TextUtils.preventLineBreakInsideWords(t.wallet_home_screen.hot_wallet_restore.restore_failed)),
      ),
    ).pop();
    await tester.pumpAndSettle();
    await nextSubmission;
  });
}
