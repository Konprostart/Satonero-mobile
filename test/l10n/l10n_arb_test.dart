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


  test('Serbian Latin ARB translates every English key', () {
    final sr = jsonDecode(File('lib/l10n/intl_sr_Latn.arb').readAsStringSync())
        as Map<String, dynamic>;
    expect(sr['@@locale'], 'sr_Latn');
    final missing = <String>[];
    final englishLeftovers = <String>[];
    for (final k in en.keys) {
      if (k.startsWith('@')) continue;
      final v = sr[k];
      if (v is! String || v.trim().isEmpty) {
        missing.add(k);
      } else if (v == en[k] && k != 'mitLicenseText') {
        englishLeftovers.add(k);
      }
    }
    expect(missing, isEmpty, reason: 'Serbian ARB is missing keys');
    expect(englishLeftovers, isEmpty,
        reason: 'Serbian ARB still has untranslated English values');
  });

  test('localeFromCode handles plain and script-tagged codes', () {
    expect(localeFromCode('en'), const Locale('en'));
    expect(localeFromCode('de'), const Locale('de'));
    final sr = localeFromCode('sr_Latn');
    expect(sr.languageCode, 'sr');
    expect(sr.scriptCode, 'Latn');
  });
}
