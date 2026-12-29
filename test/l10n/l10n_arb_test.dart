import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/core/app.dart' show localeFromCode;

/// Localization invariants: every ARB file parses, carries its locale and,
/// for every key it translates, uses the same placeholders as the English
/// template (a dropped `{count}` would break the UI at runtime).
void main() {
  final dir = Directory('lib/l10n');
  final en = jsonDecode(File('lib/l10n/intl_en.arb').readAsStringSync())
      as Map<String, dynamic>;

  Set<String> placeholdersOf(String value) {
    final out = <String>{};
    // Named placeholders: {name} and ICU plural/select arguments.
    for (final m in RegExp(r'\{([a-zA-Z_][a-zA-Z0-9_]*)').allMatches(value)) {
      out.add(m.group(1)!);
    }
    return out;
  }

  test('every ARB file is valid JSON with a locale', () {
    for (final f in dir.listSync().whereType<File>()) {
      if (!f.path.endsWith('.arb')) continue;
      final map = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      expect(map['@@locale'], isNotNull, reason: 'missing @@locale in ${f.path}');
    }
  });

  test('placeholders match the English template', () {
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.arb') && !f.path.endsWith('intl_en.arb'));
    for (final f in files) {
      final map = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      for (final entry in map.entries) {
        if (entry.key.startsWith('@') || entry.value is! String) continue;
        final enValue = en[entry.key];
        if (enValue is! String) continue;
        expect(
          placeholdersOf(entry.value as String),
          placeholdersOf(enValue),
          reason: '${f.path}: placeholder mismatch on ${entry.key}',
        );
      }
    }
  });

  test('localeFromCode handles plain and script-tagged codes', () {
    expect(localeFromCode('en'), const Locale('en'));
    expect(localeFromCode('de'), const Locale('de'));
    final sr = localeFromCode('sr_Latn');
    expect(sr.languageCode, 'sr');
    expect(sr.scriptCode, 'Latn');
  });
}
