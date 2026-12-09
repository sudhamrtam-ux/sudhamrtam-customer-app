import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sudhamrtam_customer_app/core/name_case.dart';

/// Names are saved as "D Lokesh Kumar" however they are typed (owner
/// request 2026-12-09).
void main() {
  test('each word capitalised, the rest small', () {
    expect(nameCase('d lokesh KUMAR'), 'D Lokesh Kumar');
    expect(nameCase('k.v. rao'), 'K.V. Rao');
    expect(nameCase('mary-ann'), 'Mary-Ann');
    expect(nameCase(''), '');
  });

  test('saved: trimmed, single spaces', () {
    expect(cleanName('  asha   RANI '), 'Asha Rani');
  });

  test('as it is typed, the cursor stays put', () {
    const formatter = NameCaseFormatter();
    final typed = formatter.formatEditUpdate(
      TextEditingValue.empty,
      const TextEditingValue(
        text: 'ravi k',
        selection: TextSelection.collapsed(offset: 6),
      ),
    );
    expect(typed.text, 'Ravi K');
    expect(typed.selection.baseOffset, 6);
  });
}
