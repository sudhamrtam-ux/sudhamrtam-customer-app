import 'package:flutter/services.dart';

/// A person's name with each word capitalised and the rest small (owner
/// request 2026-12-09): "d lokesh KUMAR" -> "D Lokesh Kumar",
/// "k.v. rao" -> "K.V. Rao". A word starts after a space, "." or "-".
/// Same length as [text], so the cursor stays where it was.
String nameCase(String text) {
  final out = StringBuffer();
  var start = true;
  for (final ch in text.split('')) {
    out.write(start ? ch.toUpperCase() : ch.toLowerCase());
    start = ch == ' ' || ch == '.' || ch == '-';
  }
  return out.toString();
}

/// [nameCase] and single spaces, trimmed: what is saved.
String cleanName(String text) =>
    nameCase(text.trim().replaceAll(RegExp(r'\s+'), ' '));

/// Shows the name in [nameCase] as it is typed.
class NameCaseFormatter extends TextInputFormatter {
  const NameCaseFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = nameCase(newValue.text);
    return text == newValue.text ? newValue : newValue.copyWith(text: text);
  }
}
