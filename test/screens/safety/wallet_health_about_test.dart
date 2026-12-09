import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/safety/safety_check.dart';
import 'package:coconut_wallet/model/safety/safety_inputs.dart';
import 'package:coconut_wallet/model/safety/safety_state.dart';
import 'package:coconut_wallet/model/safety/wallet_health_report.dart';
import 'package:coconut_wallet/screens/safety/wallet_health_screen.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/safety/safety_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../mock/wallet_mock.dart';
import '../../model/safety/safety_fixtures.dart' as f;
import 'wallet_health_fixtures.dart' as wh;

/// 핫(백업 확인) + 보기 전용(QR 검증), 둘 다 받은 거래 있음. 새 버전이 있으면 앱 보호 80, 나머지 100
WalletHealthReport _twoWallets({
  required int hotSats,
  required int watchSats,
  bool appLock = true,
  bool yubikeyLockOn = false,
  AppUpdateStatus update = AppUpdateStatus.available,
}) {
  final received = f.tx('r', type: TransactionType.received, height: 900);
  return SafetyEngine.evaluate(
    f.inputs(
      wallets: [
        f.wallet(1, balance: hotSats, backupVerified: true, txs: [received]),
        f.wallet(2, kind: SafetyWalletKind.watchOnly, balance: watchSats, txs: [received]),
      ],
      state: SafetyState(
        baselines: {1: f.baseline(), 2: f.baseline()},
        watchOnlyVerifications: {
          2: WatchOnlyVerification(
            method: VerificationMethod.qr,
            result: VerificationResult.match,
            descriptorHash: 'descriptor-2',
            at: f.testNow,
          ),
        },
      ),
      appLock: appLock,
      yubikeyLockOn: yubikeyLockOn,
      update: update,
    ),
  );
}

Future<void> _openFormula(
  WidgetTester tester,
  WalletHealthReport report, {
  double width = 390,
  double textScale = 1,
  AppLocale locale = AppLocale.ko,
}) async {
  await wh.pumpWalletHealthApp(
    tester,
    const WalletHealthScreen(),
    report: report,
    width: width,
    textScale: textScale,
    locale: locale,
    premium: const PremiumState(PremiumStatus.none),
    rescue: wh.FakeRescueReady(),
    wallets: [WalletMock.createSingleSigWalletItem(id: 1), WalletMock.createSingleSigWalletItem(id: 2)],
  );
  await tester.tap(find.byKey(const Key('wallet-health-info')));
  await tester.pumpAndSettle();
}

/// About 시트는 필요한 줄만 그리는 목록이라, [target]이 화면에 들 때까지(없으면 끝까지) 조금씩 내린다
Future<void> _scrollAboutTo(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 40 && target.hitTestable().evaluate().isEmpty; i++) {
    await tester.drag(find.byKey(const Key('wallet-health-about-sheet')), const Offset(0, -120));
    await tester.pumpAndSettle();
  }
}

Finder _inAbout(String text) =>
    find.descendant(of: find.byKey(const Key('wallet-health-about-sheet')), matching: find.text(text));

/// 계산식 줄의 값(상한·최종 점수). 그 줄이 없으면 null
String? _resultOf(WidgetTester tester, String key) {
  final value = find.byKey(Key(key));
  return value.evaluate().isEmpty ? null : tester.widget<Text>(value).data;
}

/// 화면 글에서 한국어 이음 문자(U+2060)를 뺀 것
String _plain(Text text) =>
    String.fromCharCodes((text.data ?? text.textSpan?.toPlainText() ?? '').runes.where((r) => r != 0x2060));

/// 계산식 줄(값에 [key])의 이름·값 글
List<Text> _rowTexts(WidgetTester tester, String key) => [
  ...tester.widgetList<Text>(
    find.descendant(
      of: find.ancestor(of: find.byKey(Key(key)), matching: find.byType(Row)).first,
      matching: find.byType(Text),
    ),
  ),
];

void main() {
  tearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  for (final (locale, comparison) in [
    (AppLocale.ko, "구독 없이도 같은 위험 안내를 받고 앱 정보에서 코코넛 팀에 문의할 수 있어요. 구독 중 유비키 잠금을 켜면 지갑 점검 점수가 2점 올라요."),
    (
      AppLocale.en,
      "You get the same risk alerts without a subscription and can contact the Coconut team from App info. Turning on YubiKey Lock with an active subscription adds 2 points to your wallet health score.",
    ),
    (AppLocale.ja, "無料でも同じリスク通知を受け取れます。アプリ情報からCoconutチームへの問い合わせもできます。登録期間中にYubiKeyロックを有効にすると、ウォレットのスコアが2点上がります。"),
    (
      AppLocale.es,
      "Sin suscripción, recibes los mismos avisos de riesgo y puedes contactar con Coconut desde la información de la app. Si activas el bloqueo con YubiKey mientras estás suscrito, la puntuación de tu billetera sube 2 puntos.",
    ),
    (
      AppLocale.de,
      "Auch ohne Abo bekommst du dieselben Risikohinweise und kannst das Coconut-Team über die App-Info kontaktieren. Aktivierst du die YubiKey-Sperre bei laufendem Abo, steigt dein Wallet-Score um 2 Punkte.",
    ),
    (
      AppLocale.th,
      "แม้ไม่ได้สมัครสมาชิก คุณก็ได้รับการแจ้งเตือนความเสี่ยงแบบเดียวกันและติดต่อทีม Coconut ได้จากหน้าข้อมูลแอป หากเปิดใช้การล็อกด้วย YubiKey ระหว่างที่เป็นสมาชิก คะแนนสุขภาพกระเป๋าเงินจะเพิ่มขึ้น 2 คะแนน",
    ),
    (
      AppLocale.id,
      "Tanpa berlangganan, Anda tetap mendapat peringatan risiko yang sama dan bisa menghubungi tim Coconut dari Info aplikasi. Mengaktifkan Kunci YubiKey selama berlangganan menambah 2 poin pada skor kesehatan dompet.",
    ),
  ]) {
    test('explains which setting earns the bonus in ${locale.name}', () {
      LocaleSettings.setLocaleSync(locale);
      expect(t.premium.paywall.compare_note, startsWith(comparison));
      if (locale == AppLocale.ja) {
        expect(t.wallet_health.about.weight_not_scored, isNot(contains('。 ')));
        expect(t.premium.paywall.compare_note, isNot(contains('。 ')));
      }
    });
  }

  testWidgets('the score explanation omits the retired recommended-checks note', (tester) async {
    await _openFormula(tester, _twoWallets(hotSats: 17040000, watchSats: 82960000));
    final note = find.descendant(
      of: find.byKey(const Key('wallet-health-about-sheet')),
      matching: find.byWidgetPredicate(
        (widget) => widget is Text && _plain(widget) == t.wallet_health.about.weight_not_scored,
      ),
    );
    await _scrollAboutTo(tester, note);
    expect(note, findsNothing);
  });

  for (final (lockOn, perfect, cap, bonus, score) in [
    (false, true, '98', null, '98'),
    (true, true, '98', '+2', '100'),
    (true, false, null, '+2', '90'),
  ]) {
    testWidgets('score explanation itemizes the base cap and lock bonus for $score', (tester) async {
      final report = SafetyEngine.evaluate(
        f.inputs(
          wallets: [
            f.wallet(
              1,
              balance: f.btc,
              backupVerified: true,
              txs: [f.tx('received', type: TransactionType.received, height: 900)],
              reused: perfect ? [] : ['a', 'b', 'c'],
              dust: perfect ? [] : ['1', '2', '3'],
            ),
          ],
          update: perfect ? AppUpdateStatus.upToDate : AppUpdateStatus.available,
          yubikeyLockOn: lockOn,
        ),
      );
      await _openFormula(tester, report);
      const baseKey = 'wallet-health-formula-base-cap';
      const bonusKey = 'wallet-health-formula-yubikey-bonus';
      const finalKey = 'wallet-health-formula-final';
      expect(_resultOf(tester, baseKey), cap);
      expect(_resultOf(tester, bonusKey), bonus);
      expect(_resultOf(tester, finalKey), score);
      double rowTop(String key) => tester.getTopLeft(find.byKey(Key(key))).dy;
      if (cap != null) {
        expect(_plain(_rowTexts(tester, baseKey).first), '기본 점수 최대');
        expect(rowTop(baseKey), lessThan(rowTop(bonus == null ? finalKey : bonusKey)));
      }
      if (bonus != null) {
        expect(_plain(_rowTexts(tester, bonusKey).first), '유비키 잠금');
        expect(rowTop(bonusKey), lessThan(rowTop(finalKey)));
      }
    });
  }

  testWidgets('score explanation applies the 74-point app-lock cap after the YubiKey bonus', (tester) async {
    final report = _twoWallets(hotSats: 17040000, watchSats: 82960000, appLock: false, yubikeyLockOn: true);
    await _openFormula(tester, report);
    expect(_resultOf(tester, 'wallet-health-formula-yubikey-bonus'), '+2');
    expect(_resultOf(tester, 'wallet-health-formula-cap'), '74');
    expect(_resultOf(tester, 'wallet-health-formula-final'), '74');
    double rowTop(String key) => tester.getTopLeft(find.byKey(Key(key))).dy;
    expect(rowTop('wallet-health-formula-yubikey-bonus'), lessThan(rowTop('wallet-health-formula-cap')));
    expect(rowTop('wallet-health-formula-cap'), lessThan(rowTop('wallet-health-formula-final')));
  });

  group('M12 "not enough data" note', () {
    // 자금·사용 기록이 없는 보기 전용 지갑은 점수 있는 영역이 2개여도 총점이 없다(엔진 조건: 활동 && 2개 이상)
    test('a fresh watch-only wallet has two scored categories but no score yet', () {
      final report = SafetyEngine.evaluate(
        f.inputs(
          wallets: [f.wallet(1, kind: SafetyWalletKind.watchOnly)],
          state: const SafetyState(),
          update: AppUpdateStatus.upToDate,
        ),
      );
      expect(report.status, WalletHealthStatus.notEnoughData);
      expect(report.score, isNull);
      expect(report.categories.values.where((c) => c.score != null).length, greaterThanOrEqualTo(2));
    });

    // 그래서 About 안내는 차례로 세 가지를 말한다: 활동(비트코인·잔액이나 거래 기록), 4개 영역 중 2개 이상, 그 전 점검도 영역별로 반영
    for (final (locale, meaning) in [
      (AppLocale.ko, ['비트코인이나 거래 기록이 있고', '4개 영역 중 2개 이상', '그 전에 한 점검도 영역별 결과에 반영']),
      (
        AppLocale.en,
        [
          'bitcoin or transaction history',
          'at least 2 of the 4 categories',
          'before then still count in each category',
        ],
      ),
      (AppLocale.ja, ['残高か取引履歴があり', '4つの分野のうち2つ以上', 'それまでに行ったチェックも分野ごとの結果に反映']),
      (
        AppLocale.es,
        [
          'bitcoin o historial de transacciones',
          'al menos 2 de las 4 categorías',
          'antes también cuentan en cada categoría',
        ],
      ),
      (
        AppLocale.de,
        ['Bitcoin oder einen Transaktionsverlauf', 'mindestens 2 der 4 Bereiche', 'vorher machst, zählen trotzdem'],
      ),
    ]) {
      test('says activity, 2 of 4 categories and earlier checks still count, in ${locale.name}', () {
        LocaleSettings.setLocaleSync(locale);
        expect(t.wallet_health.about.min_coverage, stringContainsInOrder(meaning));
      });
    }
  });

  group('M14 score formula', () {
    final formulaNote = find.byKey(const Key('wallet-health-formula-note'));

    testWidgets('regtest keeps the two-point lock rule without subscription copy', (tester) async {
      final network = NetworkType.currentNetworkType;
      addTearDown(() => NetworkType.setNetworkType(network));
      NetworkType.setNetworkType(NetworkType.regtest);
      await _openFormula(tester, _twoWallets(hotSats: 17040000, watchSats: 82960000, yubikeyLockOn: true));
      expect(_resultOf(tester, 'wallet-health-formula-yubikey-bonus'), '+2');
      await _scrollAboutTo(tester, formulaNote);
      final note = _plain(tester.widget<Text>(formulaNote.hitTestable()));
      expect(note, contains(t.wallet_health.about.formula_yubikey_rule));
      expect(note, isNot(contains(t.wallet_health.about.formula_yubikey_expiry_rule)));
    });

    // Astra 반례: 비중 17.556%는 17.6%, 기여 14.0448은 14.0으로 보이지만 80 × 17.6% = 14.08. 마지막 줄은 엔진의 최종 점수
    testWidgets('shows the weight with one decimal and ends with the final score', (tester) async {
      final report = _twoWallets(hotSats: 17040000, watchSats: 82960000);
      expect(report.categories[SafetyCategory.app]!.weightPercent, closeTo(17.556, 0.001));
      await _openFormula(tester, report);
      final appRow = find.ancestor(of: _inAbout('80 × 17.6%'), matching: find.byType(Row)).first;
      expect(find.descendant(of: appRow, matching: find.text('14.0')), findsOneWidget);
      expect(_resultOf(tester, 'wallet-health-formula-final'), '${report.score}');
      expect(tester.takeException(), isNull);
    });

    // Codex 반례: 화면에 보이는 기여 합계 96.5, 정수 반올림 전 실제 합계 96.4999.
    testWidgets('explains why displayed contributions totaling 96.5 yield 96 with the YubiKey lock off', (
      tester,
    ) async {
      final report = _twoWallets(hotSats: 16670000, watchSats: 83330000, yubikeyLockOn: false);
      expect((report.score, report.baseScoreCap, report.yubikeyBonus, report.scoreCap), (96, null, 0, null));
      await _openFormula(tester, report);
      for (final contribution in ['45.0', '23.4', '14.0', '14.1']) {
        expect(_inAbout(contribution), findsOneWidget);
      }
      expect(_inAbout('96.5'), findsNothing);
      expect(_resultOf(tester, 'wallet-health-formula-final'), '96');
      await _scrollAboutTo(tester, formulaNote);
      expect(
        _plain(tester.widget<Text>(formulaNote.hitTestable())),
        stringContainsInOrder(['반올림해 보여 주는 근삿값', '반올림 전 값으로 계산한 최종 점수']),
      );
    });

    // 앱 잠금이 꺼져 있고 핫월렛에 10만 sats 이상이면 총점은 74로 묶인다: 상한 줄과 최종 점수를 따로 보인다
    testWidgets('a capped score shows the cap as its own row, then the final score', (tester) async {
      final report = _twoWallets(hotSats: 17040000, watchSats: 82960000, appLock: false);
      expect((report.scoreCap, report.score), (74, 74));
      await _openFormula(tester, report);
      expect(_resultOf(tester, 'wallet-health-formula-cap'), '74');
      expect(_resultOf(tester, 'wallet-health-formula-final'), '74');
      expect(_inAbout('74.0'), findsNothing);
    });

    // 상한 줄은 구분선 아래·최종 점수 줄 위에 있고, 굵은 글은 최종 점수 줄(이름·값)뿐
    testWidgets('the cap row sits between the divider and the final row, and only the final row is bold', (
      tester,
    ) async {
      await _openFormula(tester, _twoWallets(hotSats: 17040000, watchSats: 82960000, appLock: false));
      final formula = find.byWidgetPredicate((w) => '${w.runtimeType}' == '_ScoreFormula');
      double top(Finder finder) => tester.getTopLeft(finder).dy;
      final dividerTop = top(find.descendant(of: formula, matching: find.byType(Divider)));
      final capTop = top(find.byKey(const Key('wallet-health-formula-cap')));
      expect(capTop, greaterThan(dividerTop));
      expect(top(find.byKey(const Key('wallet-health-formula-final'))), greaterThan(capTop));

      final cap = _rowTexts(tester, 'wallet-health-formula-cap');
      final last = _rowTexts(tester, 'wallet-health-formula-final');
      expect(_plain(cap.first), t.wallet_health.about.formula_cap);
      final regular = CoconutTypography.body3_12, bold = CoconutTypography.body3_12_Bold;
      expect(bold.fontWeight, isNot(regular.fontWeight));
      expect([cap.first.style?.fontWeight, cap.last.style?.fontWeight], [regular.fontWeight, regular.fontWeight]);
      expect([last.first.style?.fontWeight, last.last.style?.fontWeight], [bold.fontWeight, bold.fontWeight]);
    });

    // Astra N1: 마지막 줄 이름과 표시값이 근삿값이라는 안내를 언어마다 확인한다.
    for (final (locale, last, note) in [
      (AppLocale.ko, '최종 점수', ['최대 98점', '유비키 잠금이 켜져 있으면 2점', '74점', '반올림해 보여 주는 근삿값', '반올림 전 값으로 계산한 최종 점수']),
      (
        AppLocale.en,
        'Final score',
        [
          'The app multiplies each category score',
          'capped at 98',
          'If YubiKey Lock is on, the app adds 2 points',
          '74',
          'rounded for display',
          'final score, which uses the unrounded values',
        ],
      ),
      (AppLocale.ja, '最終スコア', ['上限は98点', 'YubiKeyロックがオンなら2点', '74点', '四捨五入した概算値', '四捨五入前の値で計算する最終スコア']),
      (
        AppLocale.es,
        'Puntuación final',
        [
          'La app multiplica la puntuación',
          'máximo de 98',
          'Si el bloqueo con YubiKey está activado, se suman 2 puntos',
          '74',
          'se muestran redondeados',
          'que usa los valores sin redondear',
        ],
      ),
      (
        AppLocale.de,
        'Endbewertung',
        [
          'Die App multipliziert jede Kategoriebewertung',
          'höchstens 98',
          'Bei aktiver YubiKey-Sperre kommen 2 Punkte dazu',
          '74',
          'gerundet angezeigt',
          'mit den ungerundeten Werten berechnet',
        ],
      ),
    ]) {
      testWidgets('formula note explains the adjustments and displayed approximations in ${locale.name}', (
        tester,
      ) async {
        await _openFormula(tester, _twoWallets(hotSats: 17040000, watchSats: 82960000), locale: locale);
        expect(_plain(_rowTexts(tester, 'wallet-health-formula-final').first), last);
        await _scrollAboutTo(tester, formulaNote);
        expect(_plain(tester.widget<Text>(formulaNote.hitTestable())), stringContainsInOrder(note));
      });
    }

    for (final locale in [AppLocale.ko, AppLocale.de]) {
      testWidgets('fits a 320 dp screen at 2.0× text in ${locale.name}', (tester) async {
        final report = _twoWallets(hotSats: 17040000, watchSats: 82960000, appLock: false);
        await _openFormula(tester, report, width: 320, textScale: 2, locale: locale);
        await _scrollAboutTo(tester, find.byKey(const Key('wallet-health-formula-final')));
        expect(find.byKey(const Key('wallet-health-formula-final')).hitTestable(), findsOneWidget);
        expect(find.byKey(const Key('wallet-health-formula-cap')).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
