import 'package:coconut_wallet/app.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/screens/wallet_detail/wallet_detail_faucet_request_bottom_sheet.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Wallets extends Fake implements WalletProvider {}

class _Wallet extends Fake implements WalletItemBase {
  @override
  int get id => 1;
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPrefsRepository().init();
    // 상태 조회는 테스트 HTTP 클라이언트가 실패로 돌려준다. 경고 문구까지 보이는 가장 긴 상태다.
    CoconutWalletApp.kFaucetHost = 'http://127.0.0.1:9';
    LocaleSettings.setLocaleSync(AppLocale.ko);
  });

  /// 지갑 상세와 같은 방식(화면 높이의 절반)으로 시트를 연다. 기본 화면 크기는 iPhone 11(414x896).
  Future<void> openSheet(WidgetTester tester, {Size size = const Size(414, 896)}) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCoconutThemeData(variant: CoconutThemeVariant.dark),
        home: Builder(
          builder:
              (context) => Scaffold(
                body: TextButton(
                  onPressed:
                      () => CommonBottomSheets.showCustomHeightBottomSheet(
                        context: context,
                        screenName: 'faucet-test',
                        heightRatio: 0.5,
                        child: FaucetRequestBottomSheet(
                          walletData: const {
                            'wallet_id': 1,
                            'wallet_address': 'bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080',
                            'wallet_name': 'Demo',
                            'wallet_index': '0',
                          },
                          isRequesting: false,
                          onRequest: (_, __) {},
                          walletProvider: _Wallets(),
                          walletItem: _Wallet(),
                        ),
                      ),
                  child: const Text('open'),
                ),
              ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  final title = find.text(t.faucet_request_bottom_sheet.title);
  // 앱바는 제목을 가운데 두려고 보이지 않는 닫기 버튼을 오른쪽에 하나 더 둔다.
  final close = find.byTooltip('Close').hitTestable();

  // 첫 Scrollable이 본문 SingleChildScrollView다(주소 입력칸 안에도 Scrollable이 있다).
  ScrollPosition bodyScroll(WidgetTester tester) =>
      tester
          .state<ScrollableState>(
            find.descendant(of: find.byType(SingleChildScrollView), matching: find.byType(Scrollable)).first,
          )
          .position;

  testWidgets('작은 화면에서 본문을 끌면 본문만 스크롤되고 닫기 버튼과 제목은 그 자리에 있다', (tester) async {
    await openSheet(tester, size: const Size(320, 568));
    final titleY = tester.getTopLeft(title).dy;
    final closeY = tester.getTopLeft(close).dy;

    await tester.drag(find.text(t.faucet_request_bottom_sheet.recipient), const Offset(0, -300));
    await tester.pumpAndSettle();

    expect(bodyScroll(tester).pixels, greaterThan(0));
    expect(tester.getTopLeft(title).dy, titleY);
    expect(tester.getTopLeft(close).dy, closeY);
  });

  testWidgets('아이폰 11 크기에서는 내용이 다 들어가 스크롤되지 않는다', (tester) async {
    await openSheet(tester);
    expect(bodyScroll(tester).maxScrollExtent, 0);
  });

  testWidgets('주소를 입력하다 제목을 누르면 키보드가 내려간다', (tester) async {
    await openSheet(tester);
    await tester.tap(find.byType(EditableText));
    await tester.pump();
    final focusNode = tester.widget<EditableText>(find.byType(EditableText)).focusNode;
    expect(focusNode.hasFocus, isTrue);

    await tester.tap(title);
    await tester.pump();
    expect(focusNode.hasFocus, isFalse);
  });

  testWidgets('닫기 버튼을 누르면 시트가 닫힌다', (tester) async {
    await openSheet(tester);
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(find.byType(FaucetRequestBottomSheet), findsNothing);
  });
}
