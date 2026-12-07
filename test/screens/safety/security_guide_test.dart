import 'dart:async';

import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/safety/safety_incident.dart';
import 'package:coconut_wallet/model/safety/safety_state.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/providers/safety_provider.dart';
import 'package:coconut_wallet/screens/safety/security_guide_screen.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/widgets/features/safety/transaction_safety_banner.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_guide_scaffold.dart';
import 'package:coconut_wallet/widgets/features/transaction/card/transaction_item_card.dart';
import 'package:coconut_wallet/widgets/features/wallet/card/wallet_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../mock/wallet_mock.dart';
import '../../fixtures/m14_entitlement.dart';
import 'safety_test_harness.dart';
import '../../analytics/screen_view_recorder.dart';

double _progress(WidgetTester tester) =>
    tester
        .widget<FractionallySizedBox>(
          find.descendant(of: find.byType(SafetyGuideProgressBar), matching: find.byType(FractionallySizedBox)),
        )
        .widthFactor!;

Future<void> _openGuide(WidgetTester tester, Future<void> Function(BuildContext) open) async {
  unawaited(open(originContext(tester)));
  await tester.pumpAndSettle();
}

void main() {
  final strings = t.safety_guide;

  for (final network in [NetworkType.regtest, NetworkType.mainnet]) {
    for (final linkedResponse in [false, true]) {
      testWidgets('M14 review summarizes only linked responses in training ($network, linked: $linkedResponse)', (
        tester,
      ) async {
        final (:service, :storeCalls) = await m14Entitlement(tester, network);
        useLocale(AppLocale.ko);
        usePhoneSize(tester);
        await tester.runAsync(loadM14Fonts);
        final renderKey = GlobalKey();
        final training = m14Training(network);
        final incident = testIncident(
          state: IncidentState.responding,
          mode: training && !linkedResponse ? IncidentResponseMode.free : IncidentResponseMode.premium,
          guideStep: linkedResponse ? 4 : 2,
        );
        final safety = fixedSafety(incidents: [linkedResponse ? incident.withResponseTxid('recorded-move') : incident]);
        await tester.pumpWidget(
          RepaintBoundary(key: renderKey, child: safetyTestApp(origin(), safety: safety, entitlement: service)),
        );
        await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
        if (!linkedResponse) {
          await tapVisible(tester, findText(strings.step2.moved));
          await tapVisible(tester, findText(strings.step2.moved_confirm));
          await tapVisible(tester, findText(strings.step3.mark));
          await tapVisible(tester, findText(strings.next_step));
        }
        await tapVisible(tester, findText(strings.step4.complete));
        expect(find.byKey(const Key('safety-guide-done')), findsOneWidget);
        await saveM14Render(tester, renderKey, network, linkedResponse ? 'guide-done-linked' : 'guide-done-manual');
        expect(safety.incidentFor(kWalletId, kTxid)?.responseTxid, linkedResponse ? 'recorded-move' : isNull);
        expect(findText(strings.complete.suspicious_tx), findsOneWidget);
        expect(findText(strings.complete.current_wallet), findsOneWidget);
        expect(findText(strings.complete.response_tx), linkedResponse || !training ? findsOneWidget : findsNothing);
        expect(findText(strings.complete.none), !linkedResponse && !training ? findsOneWidget : findsNothing);
        expect(findText(strings.complete.sent), linkedResponse ? findsOneWidget : findsNothing);
        await tapVisible(tester, find.byKey(const Key('safety-guide-help')));
        expect(find.byKey(const Key('help-channel-email')), findsOneWidget);
        if (training) expect(storeCalls, isEmpty);
      });
    }
  }

  testWidgets('M14 learning can open help for an incident started with the old free flow', (tester) async {
    final (:service, :storeCalls) = await m14Entitlement(tester, NetworkType.regtest);
    usePhoneSize(tester);
    final safety = fixedSafety(incidents: [testIncident(state: IncidentState.responding, guideStep: 4)]);
    await tester.pumpWidget(safetyTestApp(origin(), safety: safety, entitlement: service));
    await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
    await tapVisible(tester, findText(strings.step4.complete));
    final help = find.byKey(const Key('safety-guide-help'));
    if (m14Qa) {
      expect(help, findsNothing);
    } else {
      await tapVisible(tester, help);
      expect(find.byKey(const Key('help-channel-email')), findsOneWidget);
      expectNoPremiumCopy();
      expect(storeCalls, isEmpty);
    }
  });

  testWidgets('Free guide: STEP1 → STEP2 → STEP3 → marked → STEP4 → done, then back to where it started', (
    tester,
  ) async {
    usePhoneSize(tester);
    final safety = fixedSafety(incidents: [testIncident(state: IncidentState.responding)]);
    await tester.pumpWidget(
      safetyTestApp(
        origin(),
        safety: safety,
        wallets: FakeWallets([WalletMock.createSingleSigWalletItem(id: kWalletId)], balance: 50000),
      ),
    );
    await _openGuide(tester, (context) => SecurityGuide.start(context, kIncidentId));
    SafetyIncident incident() => safety.incidentFor(kWalletId, kTxid)!;

    expect(find.byKey(const Key('safety-guide-step1')), findsOneWidget);
    expect(_progress(tester), 0.04);
    await tapVisible(tester, find.byKey(const Key('safety-guide-step1-not-found')));

    expect(find.byKey(const Key('safety-guide-step2')), findsOneWidget);
    expect(incident().guideStep, 2);
    expect(_progress(tester), 0.25);
    for (final task in ['create', 'utxo', 'send']) {
      expect(find.byKey(Key('safety-guide-step2-$task')), findsOneWidget);
    }
    await tester.tap(findText(strings.step2.moved));
    await tester.pumpAndSettle();
    await tester.tap(findText(strings.step2.moved_confirm));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('safety-guide-step3')), findsOneWidget);
    expect(incident().guideStep, 3);
    await tester.tap(findText(strings.step3.mark));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('safety-guide-step3-marked')), findsOneWidget);
    expect(safety.isCaution(kWalletId), isTrue);
    expect(incident().guideStep, 4);
    expect(findText(strings.caution.badge), findsOneWidget); // 지갑 카드 배지
    await tester.tap(findText(strings.next_step));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('safety-guide-step4')), findsOneWidget);
    expect(findText(strings.step4.watch_only_title), findsOneWidget); // 보기 전용 지갑
    await tester.tap(findText(strings.step4.complete));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('safety-guide-done')), findsOneWidget);
    expect(incident().state, IncidentState.completed);
    expect(findText(strings.complete.free_body_marked), findsOneWidget);
    expect(findText(strings.help_center.never_asks), findsOneWidget);
    expect(find.byKey(const Key('safety-guide-help')), findsNothing); // 도움 받기 행은 Premium만
    await tester.tap(findText(t.done));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('origin')), findsOneWidget);
    expect(find.byType(SafetyGuidePage), findsNothing);
  });

  testWidgets('resume opens the saved step', (tester) async {
    usePhoneSize(tester);
    final safety = fixedSafety(incidents: [testIncident(state: IncidentState.responding, guideStep: 3)]);
    await tester.pumpWidget(safetyTestApp(origin(), safety: safety));
    await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
    expect(find.byKey(const Key('safety-guide-step3')), findsOneWidget);
    expect(_progress(tester), 0.5);
  });

  testWidgets('"Do it later" closes the guide and keeps the incident responding at its step', (tester) async {
    usePhoneSize(tester);
    final safety = fixedSafety(incidents: [testIncident(state: IncidentState.responding, guideStep: 2)]);
    await tester.pumpWidget(safetyTestApp(origin(), safety: safety));
    await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
    expect(find.byKey(const Key('safety-guide-step2')), findsOneWidget);

    await tester.tap(find.byKey(const Key('safety-guide-later')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('origin')), findsOneWidget);
    expect(safety.incidentFor(kWalletId, kTxid)!.state, IncidentState.responding);
    expect(safety.incidentFor(kWalletId, kTxid)!.guideStep, 2);
  });

  testWidgets('"Yes, it\'s mine" on STEP1 recognizes the incident and closes the guide', (tester) async {
    usePhoneSize(tester);
    final safety = fixedSafety(incidents: [testIncident(state: IncidentState.responding)]);
    await tester.pumpWidget(safetyTestApp(origin(), safety: safety));
    await _openGuide(tester, (context) => SecurityGuide.start(context, kIncidentId));
    await tapVisible(tester, find.byKey(const Key('safety-guide-step1-found')));

    expect(safety.incidentFor(kWalletId, kTxid)!.state, IncidentState.recognized);
    expect(find.byType(SafetyGuidePage), findsNothing);
    await settleToasts(tester);
  });

  testWidgets('STEP4 link opens the exposure sheet without asking to move funds again', (tester) async {
    usePhoneSize(tester);
    final safety = fixedSafety(incidents: [testIncident(state: IncidentState.responding, guideStep: 4)]);
    await tester.pumpWidget(safetyTestApp(origin(), safety: safety));
    await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
    expect(findText(strings.step4.hot_title), findsOneWidget); // 지갑 정보가 없으면 핫월렛 문구

    await tester.tap(find.byKey(const Key('safety-guide-later')));
    await tester.pumpAndSettle();
    // D8: 시트 제목은 짧게, 상황 문장은 본문 머리 제목으로
    expect(findText(strings.exposure.sheet_title), findsOneWidget);
    expect(tester.widget<Text>(findText(strings.exposure.title)).style!.fontSize, 18);
    expect(findText(strings.exposure.no_reuse_title), findsOneWidget);
    expect(findText(strings.help_center.never_asks), findsOneWidget);
    // D21: 줄 → 버튼 → 사기 예방 문장 순서
    expect(
      tester.getRect(findText(strings.help_center.never_asks)).top,
      greaterThan(tester.getRect(find.byKey(const Key('safety-exposure-got-it'))).bottom),
    );
    await tapVisible(tester, find.byKey(const Key('safety-exposure-got-it')));
    expect(findText(strings.exposure.no_reuse_title), findsNothing);
    expect(find.byKey(const Key('safety-guide-step4')), findsOneWidget);
  });

  testWidgets('"Review guide" on a finished incident walks the guide without changing it', (tester) async {
    usePhoneSize(tester);
    final finished = testIncident(state: IncidentState.completed, guideStep: 4);
    final safety = fixedSafety(incidents: [finished]);
    await tester.pumpWidget(
      safetyTestApp(origin(child: const TransactionSafetyBanner(walletId: kWalletId, txHash: kTxid)), safety: safety),
    );
    await tester.pumpAndSettle();
    await tester.tap(findText(strings.tx_banner.review_guide));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('safety-guide-step1')), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('safety-guide-step1-not-found')));
    expect(find.byKey(const Key('safety-guide-step2')), findsOneWidget);
    expect(find.byKey(const Key('safety-guide-step2-premium')), findsNothing);
    expect(safety.incidentFor(kWalletId, kTxid), finished); // 상태·단계 그대로
  });

  testWidgets('a Premium response ends with the summary and the help row', (tester) async {
    usePhoneSize(tester);
    final safety = fixedSafety(
      incidents: [testIncident(state: IncidentState.responding, mode: IncidentResponseMode.premium, guideStep: 4)],
    );
    await tester.pumpWidget(safetyTestApp(origin(), safety: safety));
    await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
    await tester.tap(findText(strings.step4.complete));
    await tester.pumpAndSettle();

    expect(findText(strings.complete.premium_title), findsOneWidget);
    expect(findText(strings.complete.none), findsOneWidget); // 대응 거래 없음
    expect(findText(strings.complete.wallet_normal), findsOneWidget);
    expect(findText(strings.help_center.subtitle), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('safety-guide-help')));
    expect(find.byKey(const Key('help-channel-discord')), findsOneWidget);
    expect(find.byKey(const Key('help-channel-email')), findsOneWidget);
    expect(findText(strings.help_center.never_asks), findsNWidgets(2)); // 완료 화면 + 시트
  });

  // M4: 가이드의 지갑 카드는 홈 지갑 카드 모양이라 홈 타일과 같은 1.2배 상한을 둔다(둘레 글은 시스템 배율 그대로)
  testWidgets('the guide wallet card keeps the home 1.2x cap at 2.0x on 320dp', (tester) async {
    useSmallPhone(tester, 2.0);
    final safety = fixedSafety(incidents: [testIncident(state: IncidentState.responding, guideStep: 2)]);
    await tester.pumpWidget(
      safetyTestApp(
        origin(),
        safety: safety,
        wallets: FakeWallets([WalletMock.createSingleSigWalletItem(id: kWalletId)], balance: 123456),
        preferences: FakePreferences(),
      ),
    );
    await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
    expect(find.byKey(const Key('safety-guide-step2')), findsOneWidget);
    final card = find.byType(WalletCard);
    expect(card, findsOneWidget);
    expect(MediaQuery.textScalerOf(tester.element(card)).scale(10), closeTo(12, 0.001));
    expect(MediaQuery.textScalerOf(tester.element(findText(strings.step2.title))).scale(10), closeTo(20, 0.001));
    expect(tester.takeException(), isNull);
  });

  group('resume after a Premium move was sent', () {
    final assistAt = DateTime(2026, 10, 20, 10);
    SafetyProvider sentAfterAssist() => SafetyProvider.fixed(
      null,
      state: SafetyState(
        incidents: [
          SafetyIncident(
            walletId: kWalletId,
            txid: kTxid,
            detectedAt: DateTime(2026, 10, 20, 9),
            state: IncidentState.responding,
            responseMode: IncidentResponseMode.premium,
            guideStep: 2,
            assistStartedAt: assistAt,
            responseTxid: 'move',
          ),
        ],
        lastBroadcast: (walletId: kWalletId, txid: 'move', at: assistAt.add(const Duration(minutes: 5))),
      ),
    );

    testWidgets('shows "transaction sent" once, records STEP3, then continues to STEP3', (tester) async {
      usePhoneSize(tester);
      final safety = sentAfterAssist();
      await tester.pumpWidget(safetyTestApp(origin(), safety: safety));
      await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));

      expect(find.byKey(const Key('safety-guide-submitted')), findsOneWidget);
      expect(find.byKey(const Key('safety-guide-back-up-now')), findsNothing);
      expect(safety.incidentFor(kWalletId, kTxid)!.guideStep, 3);
      await tester.tap(findText(strings.continue_review));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('safety-guide-step3')), findsOneWidget);
    });

    testWidgets('offers "back up now" for a hot wallet made during the response', (tester) async {
      usePhoneSize(tester);
      final hot = SinglesigWalletItem(
        id: 2,
        name: 'new',
        colorIndex: 0,
        iconIndex: 0,
        descriptor: WalletMock.createSingleSigWalletItem().descriptor,
        hotWalletMetadata: HotWalletMetadata(
          walletId: 2,
          secureStorageKey: 'key',
          masterFingerprint: 'D45AA182',
          derivationPath: "m/84'/1'/0'",
          accountIndex: 0,
          backupVerified: false,
          enterPassphraseWhenSigning: false,
          createdAt: assistAt.add(const Duration(minutes: 1)),
        ),
      );
      // 이동 거래(move)의 받는 주소가 새 핫월렛(2)의 주소
      await tester.pumpWidget(
        safetyTestApp(
          origin(),
          safety: sentAfterAssist(),
          wallets: FakeWallets(
            [hot],
            records: {'move'},
            owned: {
              2: {kRecipient},
            },
          ),
        ),
      );
      await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));

      expect(find.byKey(const Key('safety-guide-back-up-now')), findsOneWidget);
      expect(findText(strings.move.backup_reminder), findsOneWidget);
    });

    // M10/R4: 큰 글자에서 버튼이 두 줄이 되고 "지금 백업하기"가 붙어도 마지막 안내가 버튼과 페이드 위로 스크롤된다
    // 옛 잔액 숨김(가짜 잔액 꺼짐)은 금액 있는 거래 카드가 보여도 카드 글자 1.2배 상한으로 넘치지 않는다(M28).
    // 가짜 잔액은 금액 없는 요약 줄이다
    for (final (label, preferences, showsCard) in [
      ('legacy hidden balance', FakePreferences(isBalanceHidden: true), true),
      ('fake balance', FakePreferences(isFakeBalanceActive: true), false),
    ]) {
      testWidgets('the submitted page scrolls the backup reminder clear of the footer at 2.0x on 320dp: $label', (
        tester,
      ) async {
        useSmallPhone(tester, 2.0);
        useLocale(AppLocale.en);
        final hot = SinglesigWalletItem(
          id: 2,
          name: 'new',
          colorIndex: 0,
          iconIndex: 0,
          descriptor: WalletMock.createSingleSigWalletItem().descriptor,
          hotWalletMetadata: HotWalletMetadata(
            walletId: 2,
            secureStorageKey: 'key',
            masterFingerprint: 'D45AA182',
            derivationPath: "m/84'/1'/0'",
            accountIndex: 0,
            backupVerified: false,
            enterPassphraseWhenSigning: false,
            createdAt: assistAt.add(const Duration(minutes: 1)),
          ),
        );
        await tester.pumpWidget(
          safetyTestApp(
            origin(),
            safety: sentAfterAssist(),
            wallets: FakeWallets(
              [hot],
              records: {'move'},
              owned: {
                2: {kRecipient},
              },
            ),
            preferences: preferences,
          ),
        );
        await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
        expect(find.byKey(const Key('safety-guide-back-up-now')), findsOneWidget);
        expect(find.byType(TransactionItemCard), showsCard ? findsOneWidget : findsNothing);
        expect(findText(BitcoinUnit.btc.displayBitcoinAmount(-50000)), showsCard ? findsOneWidget : findsNothing);
        if (!showsCard) expect(findText(t.wallet_health.critical.sent_transaction), findsOneWidget);
        final scroll = find.descendant(
          of: find.byKey(const Key('safety-guide-submitted')),
          matching: find.byType(SingleChildScrollView),
        );
        await tester.dragFrom(tester.getTopLeft(scroll) + const Offset(40, 24), const Offset(0, -8000)); // 버튼 묶음 위에서 끈다
        await tester.pumpAndSettle();
        final last = tester.getRect(findText(t.safety_guide.move.backup_reminder)).bottom;
        expect(last, lessThanOrEqualTo(tester.getRect(find.byKey(const Key('safety-result-button'))).top));
        final fade = tester.getRect(find.byKey(const Key('safety-result-fade')));
        expect(last, lessThanOrEqualTo(fade.top + fade.height / 2)); // 페이드의 불투명한 절반 위(X1)
        expect(tester.takeException(), isNull);
      });
    }

    // R1-M3: 보낸 거래 요약도 가짜 잔액·설정 없음이면 금액 없이 "보낸 거래 · 지갑 이름". 옛 잔액 숨김은 따르지 않는다(M28)
    final privacy = [
      ('normal', FakePreferences(), true),
      ('legacy hidden balance', FakePreferences(isBalanceHidden: true), true),
      ('fake balance', FakePreferences(isFakeBalanceActive: true), false),
      ('no preference provider', null, false),
    ];
    for (final (label, preferences, showsAmount) in privacy) {
      testWidgets('the sent transaction summary follows the amount privacy rule: $label', (tester) async {
        usePhoneSize(tester);
        await tester.pumpWidget(
          safetyTestApp(
            origin(),
            safety: sentAfterAssist(),
            wallets: FakeWallets(
              [WalletMock.createSingleSigWalletItem(id: kWalletId, name: 'daily')],
              records: {'move'},
            ),
            preferences: preferences,
          ),
        );
        await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));

        expect(find.byKey(const Key('safety-guide-submitted-tx')), findsOneWidget);
        expect(find.byType(TransactionItemCard), showsAmount ? findsOneWidget : findsNothing);
        expect(findText(BitcoinUnit.btc.displayBitcoinAmount(-50000)), showsAmount ? findsOneWidget : findsNothing);
        expect(findText(t.wallet_health.critical.sent_transaction), showsAmount ? findsNothing : findsOneWidget);
        expect(findTextContaining('daily'), showsAmount ? findsNothing : findsOneWidget);
      });
    }
  });

  group('M02: the real guide only uses the incident response transaction', () {
    final assistAt = DateTime(2026, 10, 20, 10);

    SafetyProvider response({String? txid, int otherWallet = kWalletId}) => SafetyProvider.fixed(
      null,
      state: SafetyState(
        incidents: [
          SafetyIncident.fromJson({
            ...SafetyIncident(
              walletId: kWalletId,
              txid: kTxid,
              detectedAt: DateTime(2026, 10, 20, 9),
              state: IncidentState.responding,
              responseMode: IncidentResponseMode.premium,
              guideStep: 2,
              assistStartedAt: assistAt,
            ).toJson(),
            'responseTxid': txid,
          }),
        ],
        lastBroadcast: (walletId: otherWallet, txid: 'unrelated', at: assistAt.add(const Duration(minutes: 5))),
      ),
    );

    Future<void> finish(WidgetTester tester, {required bool sent}) async {
      if (sent) {
        await tapVisible(tester, findText(strings.continue_review));
      } else {
        await tapVisible(tester, findText(strings.step2.moved));
        await tapVisible(tester, findText(strings.step2.moved_confirm));
      }
      await tapVisible(tester, findText(strings.step3.mark));
      await tapVisible(tester, findText(strings.next_step));
      await tapVisible(tester, findText(strings.step4.complete));
      expect(find.byKey(const Key('safety-guide-done')), findsOneWidget);
      expect(findText(strings.complete.sent), sent ? findsOneWidget : findsNothing);
      expect(findText(strings.complete.none), sent ? findsNothing : findsOneWidget);
    }

    for (final wallet in [kWalletId, 2]) {
      testWidgets('cancelled Assist then unrelated send from wallet $wallet keeps STEP2 and response none', (
        tester,
      ) async {
        usePhoneSize(tester);
        final safety = response(otherWallet: wallet);
        await tester.pumpWidget(safetyTestApp(origin(), safety: safety));
        await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
        expect(find.byKey(const Key('safety-guide-step2')), findsOneWidget);
        expect(find.byKey(const Key('safety-guide-submitted')), findsNothing);
        expect(safety.incidentFor(kWalletId, kTxid)!.guideStep, 2);
        await finish(tester, sent: false);
      });

      testWidgets('response survives later unrelated send from wallet $wallet in submitted card and summary', (
        tester,
      ) async {
        usePhoneSize(tester);
        final safety = response(txid: 'response', otherWallet: wallet);
        await tester.pumpWidget(
          safetyTestApp(
            origin(),
            safety: safety,
            wallets: FakeWallets(
              [WalletMock.createSingleSigWalletItem(id: kWalletId)],
              records: {'response', 'unrelated'},
            ),
            preferences: FakePreferences(),
          ),
        );
        await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
        expect(find.byKey(const Key('safety-guide-submitted')), findsOneWidget);
        expect(tester.widget<TransactionItemCard>(find.byType(TransactionItemCard)).tx.transactionHash, 'response');
        await finish(tester, sent: true);
      });
    }

    testWidgets('restarting Assist after a response keeps submitted and summary even with a newer start time', (
      tester,
    ) async {
      usePhoneSize(tester);
      final safety = response(txid: 'response');
      // Same persisted update as SafetyAssistFlow.start (also called by S3 prepare response).
      await safety.setIncidentGuideStep(kIncidentId, 2, assistStartedAt: assistAt.add(const Duration(hours: 1)));
      await tester.pumpWidget(safetyTestApp(origin(), safety: safety));
      await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
      expect(find.byKey(const Key('safety-guide-submitted')), findsOneWidget);
      await finish(tester, sent: true);
    });
  });

  // D4: 끝난 사건 다시 보기는 사용 주의 표시를 포함해 아무것도 바꾸지 않는다
  testWidgets('reviewing a finished incident to the end leaves the whole state unchanged', (tester) async {
    usePhoneSize(tester);
    final safety = fixedSafety(incidents: [testIncident(state: IncidentState.completed, guideStep: 4)]); // 사용 주의는 이미 해제
    final before = safety.state;
    await tester.pumpWidget(
      safetyTestApp(origin(child: const TransactionSafetyBanner(walletId: kWalletId, txHash: kTxid)), safety: safety),
    );
    await tester.pumpAndSettle();
    await tester.tap(findText(strings.tx_banner.review_guide));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.byKey(const Key('safety-guide-step1-not-found')));
    expect(findText(strings.step2.moved), findsNothing); // "완료했어요" 확인 없이
    await tester.tap(findText(strings.next_step));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-guide-step3')), findsOneWidget);
    expect(findText(strings.step3.mark), findsNothing);
    await tester.tap(findText(strings.next_step));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-guide-step3-marked')), findsNothing);
    expect(find.byKey(const Key('safety-guide-step4')), findsOneWidget);
    await tester.tap(findText(strings.step4.complete));
    await tester.pumpAndSettle();
    await tester.tap(findText(t.done));
    await tester.pumpAndSettle();

    expect(safety.state, before);
    expect(safety.isCaution(kWalletId), isFalse);
  });

  testWidgets('cancelling the "other wallets too" notice on STEP1 keeps the guide open', (tester) async {
    usePhoneSize(tester);
    final safety = fixedSafety(
      incidents: [
        testIncident(state: IncidentState.responding),
        SafetyIncident(walletId: 2, txid: kTxid, detectedAt: DateTime(2026, 10, 20, 9)),
      ],
    );
    await tester.pumpWidget(safetyTestApp(origin(), safety: safety));
    await _openGuide(tester, (context) => SecurityGuide.start(context, kIncidentId));
    await tapVisible(tester, find.byKey(const Key('safety-guide-step1-found')));

    expect(findText(strings.recognize.shared_title), findsOneWidget);
    await tester.tap(findText(t.cancel));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('safety-guide-step1')), findsOneWidget);
    expect(safety.incidentFor(kWalletId, kTxid)!.state, IncidentState.responding);
  });

  // D10/M9: 완료 화면 Premium 요약의 값도 폭 안에서 줄을 바꾼다(긴 독일어 "Mit Vorsicht nutzen")
  for (final scale in [1.3, 2.0]) {
    testWidgets('the Premium done summary fits 320dp at ${scale}x in German', (tester) async {
      useSmallPhone(tester, scale);
      useLocale(AppLocale.de);
      final safety = SafetyProvider.fixed(
        null,
        state: SafetyState(
          incidents: [
            SafetyIncident(
              walletId: kWalletId,
              txid: kTxid,
              detectedAt: DateTime(2026, 10, 20, 9),
              state: IncidentState.responding,
              responseMode: IncidentResponseMode.premium,
              guideStep: 4,
              assistStartedAt: DateTime(2026, 10, 20, 10),
            ),
          ],
          cautionWalletIds: const {kWalletId},
        ),
      );
      await tester.pumpWidget(safetyTestApp(origin(), safety: safety));
      await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
      await tapVisible(tester, find.byKey(const Key('safety-guide-button')));
      expect(find.byKey(const Key('safety-guide-done')), findsOneWidget);
      expect(tester.takeException(), isNull);
      final value = findText(t.safety_guide.caution.badge);
      expect(value, findsOneWidget);
      expect(tester.getRect(value).right, lessThanOrEqualTo(320));
    });
  }

  // R33: STEP4의 복구 자료 자가 점검 기록과, 다시 열었을 때의 상태 줄
  group('recovery-material self-review', () {
    SafetyIncident step4({RecoveryReviewStatus review = RecoveryReviewStatus.notChecked, IncidentState? state}) =>
        SafetyIncident(
          walletId: kWalletId,
          txid: kTxid,
          detectedAt: DateTime(2026, 10, 20, 9),
          state: state ?? IncidentState.responding,
          responseMode: IncidentResponseMode.free,
          guideStep: 4,
          recoveryReview: review,
        );

    Future<_ReviewRecorder> openStep4(WidgetTester tester, SafetyIncident incident) async {
      usePhoneSize(tester);
      final safety = _ReviewRecorder(SafetyState(incidents: [incident]));
      await tester.pumpWidget(safetyTestApp(origin(), safety: safety));
      await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
      return safety;
    }

    testWidgets('"Finish the security review" records it as reviewed by the user', (tester) async {
      final safety = await openStep4(tester, step4());
      await tapVisible(tester, find.byKey(const Key('safety-guide-button')));
      expect(safety.reviews, [RecoveryReviewStatus.completedByUser]);
      expect(find.byKey(const Key('safety-guide-done')), findsOneWidget);
    });

    testWidgets('the exposure link records a suspected exposure and opens only the exposure guidance', (tester) async {
      final safety = await openStep4(tester, step4());
      await tapVisible(tester, find.byKey(const Key('safety-guide-later')));
      expect(safety.reviews, [RecoveryReviewStatus.exposureSuspected]);
      expect(find.byKey(const Key('safety-exposure-got-it')), findsOneWidget);
      await tapVisible(tester, find.byKey(const Key('safety-exposure-got-it')));
      expect(find.byKey(const Key('safety-guide-step4')), findsOneWidget); // 자금 이동 단계로 되돌리지 않는다
      expect(find.byKey(const Key('safety-guide-step2')), findsNothing);
    });

    testWidgets('finishing after a suspected exposure keeps that mark', (tester) async {
      final safety = await openStep4(tester, step4(review: RecoveryReviewStatus.exposureSuspected));
      await tapVisible(tester, find.byKey(const Key('safety-guide-button')));
      expect(safety.reviews, isEmpty);
    });

    for (final (review, text) in [
      (RecoveryReviewStatus.notChecked, null),
      (RecoveryReviewStatus.completedByUser, t.safety_guide.step4.status_reviewed),
      (RecoveryReviewStatus.exposureSuspected, t.safety_guide.step4.status_exposure_suspected),
    ]) {
      testWidgets('reopening STEP4 shows the saved status (${review.name})', (tester) async {
        await openStep4(tester, step4(review: review));
        final line = find.byKey(const Key('safety-guide-step4-review-status'));
        expect(line, text == null ? findsNothing : findsOneWidget);
        if (text != null) expect(find.descendant(of: line, matching: findText(text)), findsOneWidget);
      });
    }

    testWidgets('reviewing a finished incident records nothing', (tester) async {
      usePhoneSize(tester);
      final safety = _ReviewRecorder(
        SafetyState(incidents: [step4(state: IncidentState.completed, review: RecoveryReviewStatus.completedByUser)]),
      );
      await tester.pumpWidget(
        safetyTestApp(origin(child: const TransactionSafetyBanner(walletId: kWalletId, txHash: kTxid)), safety: safety),
      );
      await tester.pumpAndSettle();
      await tester.tap(findText(strings.tx_banner.review_guide));
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(const Key('safety-guide-step1-not-found')));
      await tester.tap(findText(strings.next_step));
      await tester.pumpAndSettle();
      await tester.tap(findText(strings.next_step));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('safety-guide-step4')), findsOneWidget);
      expect(find.byKey(const Key('safety-guide-step4-review-status')), findsOneWidget); // 저장된 상태는 보인다
      await tapVisible(tester, find.byKey(const Key('safety-guide-later')));
      await tapVisible(tester, find.byKey(const Key('safety-exposure-got-it')));
      await tapVisible(tester, find.byKey(const Key('safety-guide-button')));
      expect(safety.reviews, isEmpty);
    });
  });
  // X7: STEP2 Premium 줄은 큰 글자(1.3배~)에서 칩을 글 위에, 보통 크기에서는 나란히
  for (final (scale, stacked) in [(1.0, false), (2.0, true)]) {
    testWidgets(
      'the STEP2 Premium row ${stacked ? 'stacks the chip above the text' : 'keeps chip and text side by side'} at ${scale}x',
      (tester) async {
        useSmallPhone(tester, scale);
        final safety = fixedSafety(incidents: [testIncident(state: IncidentState.responding, guideStep: 2)]);
        await tester.pumpWidget(safetyTestApp(origin(), safety: safety, entitlement: FakeEntitlementService()));
        await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
        final row = find.byKey(const Key('safety-guide-step2-premium'));
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        final chip = tester.getRect(find.descendant(of: row, matching: find.byType(PremiumChip)));
        final text = tester.getRect(find.byKey(const Key('safety-guide-step2-premium-text')));
        if (stacked) {
          expect(text.top, greaterThanOrEqualTo(chip.bottom));
        } else {
          expect(text.left, greaterThan(chip.right));
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  // T5-06: STEP2 "완료했어요" 확인 팝업이 화면 기록에 이름으로 남고, 닫으면 STEP2로 돌아온다
  testWidgets('analytics: the STEP2 moved confirm popup is recorded by name', (tester) async {
    usePhoneSize(tester);
    final recorder = ScreenViewRecorder();
    await tester.pumpWidget(
      safetyTestApp(
        origin(),
        safety: fixedSafety(incidents: [testIncident(state: IncidentState.responding)]),
        wallets: FakeWallets([WalletMock.createSingleSigWalletItem(id: kWalletId)], balance: 50000),
        analytics: recorder,
        navigatorObservers: [recorder.observer],
      ),
    );
    await _openGuide(tester, (context) => SecurityGuide.start(context, kIncidentId));
    await tapVisible(tester, find.byKey(const Key('safety-guide-step1-not-found')));
    await tester.tap(findText(strings.step2.moved));
    await tester.pumpAndSettle();
    await tester.tap(findText(t.cancel));
    await tester.pumpAndSettle();

    expect(recorder.names.skipWhile((name) => name != '/safety-guide/step2'), [
      '/safety-guide/step2',
      '/safety-guide/moved-confirm-dialog',
      '/safety-guide/step2',
    ]);
  });
  // T5-05: 가이드 2단계의 Premium 대응에서 연 페이월은 source=guideStep2로 남는다
  testWidgets('analytics: the STEP2 Premium row opens the paywall with source guideStep2', (tester) async {
    usePhoneSize(tester);
    final recorder = ScreenViewRecorder();
    final safety = fixedSafety(incidents: [testIncident(state: IncidentState.responding, guideStep: 2)]);
    await tester.pumpWidget(
      safetyTestApp(
        origin(),
        safety: safety,
        entitlement: FakeEntitlementService(),
        analytics: recorder,
        navigatorObservers: [recorder.observer],
      ),
    );
    await _openGuide(tester, (context) => SecurityGuide.resume(context, kIncidentId));
    final row = find.byKey(const Key('safety-guide-step2-premium'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(
      {
        for (final (name, parameters) in recorder.views)
          if (name == '/premium/paywall') parameters['source'],
      },
      {'guideStep2'},
    );
  });
}

/// 복구 자료 점검 기록만 받아 두는 제공자(고정 제공자에는 지갑 목록이 없어 실제 기록은 지갑 종류를 알 수 없다)
class _ReviewRecorder extends SafetyProvider {
  _ReviewRecorder(SafetyState state) : super.fixed(null, state: state);

  final reviews = <RecoveryReviewStatus>[];

  @override
  Future<void> recordRecoveryReview(String id, RecoveryReviewStatus status) async => reviews.add(status);
}
