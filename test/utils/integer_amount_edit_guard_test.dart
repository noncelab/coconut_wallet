import 'package:coconut_wallet/utils/integer_amount_edit_guard.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final edits = <(TextEditingValue, TextEditingValue)>[];
  const formatted = TextEditingValue(text: 'formatted by the inner formatter');
  final guard = IntegerAmountEditGuard(
    inner: TextInputFormatter.withFunction((oldValue, newValue) {
      edits.add((oldValue, newValue));
      return formatted;
    }),
  );

  setUp(edits.clear);

  const selected = TextEditingValue(
    text: '1,234',
    selection: TextSelection(baseOffset: 3, extentOffset: 2, isDirectional: true),
    composing: TextRange(start: 1, end: 4),
  );

  for (final inserted in ['..', ',.', 'abc']) {
    test('rejects "$inserted" over a selected digit without touching the inner formatter', () {
      final replacement = selected.replaced(const TextRange(start: 2, end: 3), inserted);
      expect(guard.formatEditUpdate(selected, replacement), same(selected));
      expect(edits, isEmpty);
    });
  }

  test('identifies a repeated grouping mark from the selection before comparing shared edges', () {
    final oldValue = selected.copyWith(selection: const TextSelection(baseOffset: 3, extentOffset: 1));
    final replacement = oldValue.replaced(oldValue.selection, ',');
    expect(replacement.text, '1,34');
    expect(guard.formatEditUpdate(oldValue, replacement), same(oldValue));
    expect(edits, isEmpty);
  });

  test('detects a digitless keyboard rewrite outside the old selection', () {
    final oldValue = selected.copyWith(selection: const TextSelection.collapsed(offset: 5));
    final replacement = oldValue.replaced(const TextRange(start: 2, end: 3), '..');
    expect(guard.formatEditUpdate(oldValue, replacement), same(oldValue));
    expect(edits, isEmpty);
  });

  test('passes the full digit edit, grouped paste, selection deletion and backspace to the inner formatter', () {
    final atEnd = selected.copyWith(selection: const TextSelection.collapsed(offset: 5));
    for (final (oldValue, newValue) in [
      (selected, selected.replaced(selected.selection, '7')),
      (selected, selected.replaced(selected.selection, '5,000')),
      (selected, selected.replaced(selected.selection, '')),
      (atEnd, atEnd.replaced(const TextRange(start: 4, end: 5), '')),
    ]) {
      expect(guard.formatEditUpdate(oldValue, newValue), same(formatted));
      expect(edits.single.$1, same(oldValue));
      expect(edits.single.$2, same(newValue));
      edits.clear();
    }
  });
}
