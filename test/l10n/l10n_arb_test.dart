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


  // Keys that are deliberately kept identical to English: protocol names,
  // product names, unit names, placeholders/identifiers and the MIT license.
  const sameInEnglish = <String>{
    'pin',
    'filter',
    'statusFilter',
    'filterWithCount',
    'mostro',
    'proofOfWork',
    'enterAmountBetween',
    'sats',
    'relayUrl',
    'addRelayDialogPlaceholder',
    'min',
    'notificationToken',
    'info',
    'debug',
    'serverNode',
    'nwcPreimageLabel',
    'communityFormatSats',
    'addBondInvoiceInputLabel',
    'bondStatusLabel',
    'themeBitcoin',
    'cashuMint',
    'escrowLightning',
    'escrowCashu',
    'cashuWalletP2pkTitle',
    'cashuWalletInvoiceFieldLabel',
    'cashuWalletInvoiceFieldHint',
    'cashuWalletTokenLabel',
    'cashuWalletTokenHint',
    'marketplace',
    'mitLicenseText',
  };

  test('Serbian Latin ARB translates every English key', () {
    final sr = jsonDecode(File('lib/l10n/intl_sr_Latn.arb').readAsStringSync())
        as Map<String, dynamic>;
    expect(sr['@@locale'], 'sr_Latn');

    final missing = <String>[];
    final empty = <String>[];
    final englishLeftovers = <String>[];
    final placeholderMismatch = <String>[];
    final icuMismatch = <String>[];

    // ICU block keywords (plural/select) present in the English value.
    Set<String> icuBlocks(String value) {
      final out = <String>{};
      for (final m in RegExp(r',\s*(plural|select|selectordinal)\s*,')
          .allMatches(value)) {
        out.add(m.group(1)!);
      }
      return out;
    }

    for (final k in en.keys) {
      if (k.startsWith('@')) continue;
      final v = sr[k];
      if (v is! String) {
        missing.add(k);
        continue;
      }
      if (v.trim().isEmpty) {
        empty.add(k);
        continue;
      }
      final enValue = en[k];
      if (enValue is! String) continue;
      // Dart Sets compare by identity with `==`, so compare their contents.
      final srPlaceholders = placeholdersOf(v);
      final enPlaceholders = placeholdersOf(enValue);
      if (srPlaceholders.length != enPlaceholders.length ||
          !enPlaceholders.containsAll(srPlaceholders)) {
        placeholderMismatch.add(k);
      }
      if (icuBlocks(v).length != icuBlocks(enValue).length ||
          !icuBlocks(enValue).containsAll(icuBlocks(v))) {
        icuMismatch.add(k);
      }
      if (v == enValue && !sameInEnglish.contains(k)) {
        englishLeftovers.add(k);
      }
    }

    expect(missing, isEmpty, reason: 'Serbian ARB is missing keys');
    expect(empty, isEmpty, reason: 'Serbian ARB has empty values');
    expect(placeholderMismatch, isEmpty,
        reason: 'Serbian ARB placeholder mismatch');
    expect(icuMismatch, isEmpty, reason: 'Serbian ARB ICU plural mismatch');
    expect(englishLeftovers, isEmpty,
        reason: 'Serbian ARB still has untranslated English values');
  });

  test('Serbian base ARB is a complete fallback for sr_Latn', () {
    final sr = jsonDecode(File('lib/l10n/intl_sr_Latn.arb').readAsStringSync())
        as Map<String, dynamic>;
    final srBase = jsonDecode(File('lib/l10n/intl_sr.arb').readAsStringSync())
        as Map<String, dynamic>;
    expect(srBase['@@locale'], 'sr');
    for (final k in en.keys) {
      if (k.startsWith('@')) continue;
      expect(srBase[k], sr[k], reason: 'sr fallback differs on $k');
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
