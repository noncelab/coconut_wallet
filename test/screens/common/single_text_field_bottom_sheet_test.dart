import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/screens/common/single_text_field_bottom_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the same sheet falls back to its original text when the external controller is removed', (tester) async {
    final external = TextEditingController(text: 'external');
    addTearDown(external.dispose);
    Widget sheet(TextEditingController? controller) => MaterialApp(
      theme: buildCoconutThemeData(),
      home: Scaffold(
        body: SingleTextFieldBottomSheet(controller: controller, originalText: 'original', onComplete: (_) {}),
      ),
    );

    try {
      await tester.pumpWidget(sheet(external));
      await tester.pumpAndSettle();
      final sheetFinder = find.byType(SingleTextFieldBottomSheet);
      final originalState = tester.state(sheetFinder);
      final field = find.byType(EditableText);
      expect(tester.widget<EditableText>(field).controller.text, 'external');

      await tester.pumpWidget(sheet(null));
      expect(tester.takeException(), isNull);
      expect(tester.state(sheetFinder), same(originalState));
      expect(tester.widget<EditableText>(field).controller.text, 'original');
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(text: 'original!', selection: TextSelection.collapsed(offset: 9)),
      );
      await tester.pump();
      expect(tester.widget<EditableText>(field).controller.text, 'original!');
      expect(external.text, 'external');
    } finally {
      await tester.pumpWidget(const SizedBox());
    }
  });
}
