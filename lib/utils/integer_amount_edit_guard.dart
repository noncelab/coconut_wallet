import 'package:flutter/services.dart';

/// Preserves the selection and composing range when an integer amount receives only non-digit input.
class IntegerAmountEditGuard extends TextInputFormatter {
  const IntegerAmountEditGuard({required this.inner});

  final TextInputFormatter inner;
  static final _digit = RegExp(r'[0-9]');

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final inserted = _insertedText(oldValue, newValue.text);
    if (inserted.isNotEmpty && !_digit.hasMatch(inserted)) return oldValue;
    return inner.formatEditUpdate(oldValue, newValue);
  }

  static String _insertedText(TextEditingValue oldValue, String next) {
    final previous = oldValue.text;
    final selection = oldValue.selection;
    // A replacement can repeat digits or a grouping mark at the edge of the selection.
    if (selection.isValid && selection.end <= previous.length) {
      final end = next.length - (previous.length - selection.end);
      if (end >= selection.start &&
          next.startsWith(selection.textBefore(previous)) &&
          next.endsWith(selection.textAfter(previous))) {
        return next.substring(selection.start, end);
      }
    }

    // Backspace and keyboard rewrites can edit outside the old selection.
    var start = 0;
    var oldEnd = previous.length;
    var end = next.length;
    while (start < oldEnd && start < end && previous[start] == next[start]) {
      start++;
    }
    while (oldEnd > start && end > start && previous[oldEnd - 1] == next[end - 1]) {
      oldEnd--;
      end--;
    }
    return next.substring(start, end);
  }
}
