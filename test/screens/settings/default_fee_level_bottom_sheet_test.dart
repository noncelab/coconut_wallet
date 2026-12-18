import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/enums/transaction_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/screens/settings/default_fee_level_bottom_sheet.dart';
import 'package:coconut_wallet/widgets/common/bottom_sheet/selectable_settings_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _FailingPreferences extends Fake with ChangeNotifier implements PreferenceProvider {
  @override
  TransactionFeeLevel get defaultFeeLevel => TransactionFeeLevel.halfhour;

  @override
  Future<void> setDefaultFeeLevel(TransactionFeeLevel level) async => throw StateError('rejected');
}

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  testWidgets('수수료 우선순위 시트: 저장에 실패하면 선택을 그대로 두고 오류 토스트를 띄운다', (tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<PreferenceProvider>.value(
        value: _FailingPreferences(),
        child: MaterialApp(
          theme: buildCoconutThemeData(),
          home: const Scaffold(body: Align(alignment: Alignment.bottomCenter, child: DefaultFeeLevelBottomSheet())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(TransactionFeeLevel.hour.text));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text(t.errors.storage_write_error), findsOneWidget);
    final rows = tester.widgetList<SelectableSettingsRow>(find.byType(SelectableSettingsRow));
    expect(rows.where((row) => row.isSelected).map((row) => row.title), [TransactionFeeLevel.halfhour.text]);
    expect(tester.takeException(), isNull);

    // 토스트 타이머가 끝날 때까지 기다린다.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });
}
