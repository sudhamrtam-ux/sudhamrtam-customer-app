import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sudhamrtam_customer_app/core/lang.dart';
import 'package:sudhamrtam_customer_app/core/telugu.dart';
import 'package:sudhamrtam_customer_app/core/widgets/period_filter.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/early_morning_note.dart';
import 'package:sudhamrtam_customer_app/services/feedback_api_client.dart';
import 'package:sudhamrtam_customer_app/services/support_api_client.dart';

/// English or Telugu (owner request 2026-12-26). Milk bill PDFs, invoices, product names and dates stay English.
void main() {
  tearDown(() => appLanguage.set(AppLanguage.english));

  test('every word the screens show has its Telugu', () {
    // A sentence may be split over several literals next to each other.
    const literal = r"""(?:'(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*")""";
    final pattern = RegExp('tr\\(\\s*($literal(?:\\s*$literal)*)');
    final piece = RegExp(
      r"'((?:[^'\\]|\\.)*)'"
      '|'
      r'"((?:[^"\\]|\\.)*)"',
    );
    final missing = <String>{};
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      for (final m in pattern.allMatches(f.readAsStringSync())) {
        final key = piece
            .allMatches(m.group(1)!)
            .map((p) => p.group(1) ?? p.group(2)!)
            .join()
            .replaceAll(r"\'", "'")
            .replaceAll(r'\n', '\n');
        // plural() builds its words; they are checked below.
        if (key.contains(r'$')) continue;
        if (!teluguWords.containsKey(key)) missing.add(key);
      }
    }
    expect(missing, isEmpty);
    // Words built at run time, or shown from stored values.
    for (final word in [
      'Home',
      'Office',
      'Other',
      'Early morning',
      'Morning',
      'Evening',
      'MY ACCOUNT',
      'ORDERS & BILLS',
      'SUPPORT',
      'POLICIES',
      'Done',
      // Early morning choices: saved in English, shown translated.
      ...earlyMorningChoices,
      // Topic names: sent as codes, shown translated.
      ...supportTopics.values,
      ...feedbackTopics.values,
      'Query',
      // Status labels: English inside (receipts), shown translated.
      'Delivery pending',
      'Out for delivery',
      'Ready for pickup',
      'Delivered',
      'Picked up',
      'Not delivered',
      'Cancelled',
      'Payment made',
      'Paid by UPI',
      'Payment pending',
      'Not paid',
      'Cash on Delivery',
      'Online payment',
      // Period filter names.
      for (final p in Period.values) p.label,
    ]) {
      expect(teluguWords.containsKey(word), isTrue, reason: word);
    }
  });

  test('the {names} in each Telugu are the same as in its English', () {
    final names = RegExp(r'\{(\w+)\}');
    Set<String> of(String s) => {for (final m in names.allMatches(s)) m[1]!};
    teluguWords.forEach((en, te) => expect(of(te), of(en), reason: en));
  });

  test('tr fills the names; English until Telugu is chosen', () async {
    final store = MemoryLanguageStore();
    await appLanguage.useStore(store);
    expect(
      tr('Minimum order ₹{minimum}', {'minimum': 200}),
      'Minimum order ₹200',
    );

    await appLanguage.set(AppLanguage.telugu);
    expect(store.saved, 'te');
    expect(
      tr('Minimum order ₹{minimum}', {'minimum': 200}),
      'కనీస ఆర్డర్ ₹200',
    );
    // A word with no Telugu stays as it is (for example from the server).
    expect(tr('Order not found'), 'Order not found');

    await appLanguage.useStore(MemoryLanguageStore());
    expect(appLanguage.value, AppLanguage.english);
  });
}
