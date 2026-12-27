import 'package:flutter/foundation.dart';

import '../database/milk_database_service.dart';

import 'telugu.dart';

/// English or Telugu (owner request 2026-12-26): a switch on the sign-in
/// screen and on the Account page. Milk bill PDFs and order invoices stay English. The English words are the keys; a word with
/// no Telugu yet stays English. Words from the server stay as they are.
enum AppLanguage { english, telugu }

/// Where the choice is kept on the phone or in the browser.
abstract class LanguageStore {
  Future<String?> read();

  /// null removes it.
  Future<void> write(String? value);
}

/// Kept in the app's settings table, so it works in the app and on the
/// website alike.
class DbLanguageStore implements LanguageStore {
  static const _key = 'app_language';

  @override
  Future<String?> read() async {
    final db = await MilkDatabaseService.instance.database;
    final rows = await db.query(
      MilkDatabaseService.appSettingsTable,
      where: 'key = ?',
      whereArgs: [_key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  @override
  Future<void> write(String? value) async {
    final db = await MilkDatabaseService.instance.database;
    if (value == null) {
      await db.delete(
        MilkDatabaseService.appSettingsTable,
        where: 'key = ?',
        whereArgs: [_key],
      );
    } else {
      await db.rawInsert(
        'INSERT OR REPLACE INTO ${MilkDatabaseService.appSettingsTable} '
        '(key, value) VALUES (?, ?)',
        [_key, value],
      );
    }
  }
}

/// For tests.
class MemoryLanguageStore implements LanguageStore {
  String? saved;

  @override
  Future<String?> read() async => saved;

  @override
  Future<void> write(String? value) async => saved = value;
}

class LanguageSetting extends ChangeNotifier {
  AppLanguage _value = AppLanguage.english;
  LanguageStore? _store;

  AppLanguage get value => _value;
  bool get isTelugu => _value == AppLanguage.telugu;

  /// Starts in English, then reads the saved choice from [store].
  Future<void> useStore(LanguageStore store) async {
    _store = store;
    _value = AppLanguage.english;
    final saved = await store.read();
    if (!identical(_store, store)) return;
    final next = saved == 'te' ? AppLanguage.telugu : AppLanguage.english;
    if (next != _value) {
      _value = next;
      notifyListeners();
    }
  }

  Future<void> set(AppLanguage next) async {
    if (next == _value) return;
    _value = next;
    notifyListeners();
    await _store?.write(next == AppLanguage.telugu ? 'te' : null);
  }
}

/// The app's language, for every screen.
final appLanguage = LanguageSetting();

/// [english] in the chosen language, with each {name} filled from [args].
String tr(String english, [Map<String, Object?> args = const {}]) {
  var text = appLanguage.isTelugu ? (teluguWords[english] ?? english) : english;
  args.forEach((name, value) {
    text = text.replaceAll('{$name}', '${value ?? ''}');
  });
  return text;
}
