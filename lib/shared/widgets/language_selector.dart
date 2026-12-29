import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/generated/l10n.dart';

class LanguageSelector extends ConsumerWidget {
  const LanguageSelector({super.key});

  static const Map<String?, String> _languageKeys = {
    null: 'systemDefault',
    'en': 'english',
    'es': 'spanish',
    'it': 'italian',
    'fr': 'french',
    'de': 'german',
    'pt': 'portuguese',
    'nl': 'dutch',
    'sr_Latn': 'serbianLatin',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final currentLanguage = settings.selectedLanguage;

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.colors(context).cardBackground,
        borderRadius: BorderRadius.circular(8),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String?>(
          // Fall back to system default when the stored language is unknown
          // (e.g. preferences written by a build that supported more languages)
          value: _languageKeys.containsKey(currentLanguage)
              ? currentLanguage
              : null,
          isExpanded: true,
          dropdownColor: AppTheme.colors(context).cardBackground,
          style: TextStyle(color: AppTheme.colors(context).textPrimary),
          icon: Icon(Icons.arrow_drop_down, color: AppTheme.colors(context).textPrimary),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          items: _languageKeys.entries.map((entry) {
            final languageCode = entry.key;
            final languageKey = entry.value;

            final displayName = _getLocalizedLanguageName(context, languageKey);

            return DropdownMenuItem<String?>(
              value: languageCode,
              child: Row(
                children: [
                  Icon(
                    languageCode == null ? Icons.phone_android : Icons.language,
                    color: AppTheme.colors(context).accent,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    displayName,
                    style: TextStyle(
                      color: AppTheme.colors(context).textPrimary,
                      fontSize: 16,
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
          onChanged: (String? newLanguage) {
            ref
                .read(settingsProvider.notifier)
                .updateSelectedLanguage(newLanguage);
          },
        ),
      ),
    );
  }

  String _getLocalizedLanguageName(BuildContext context, String key) {
    switch (key) {
      case 'systemDefault':
        return S.of(context)!.systemDefault;
      case 'english':
        return S.of(context)!.english;
      case 'spanish':
        return S.of(context)!.spanish;
      case 'italian':
        return S.of(context)!.italian;
      case 'french':
        return S.of(context)!.french;
      case 'german':
        return S.of(context)!.german;
      case 'portuguese':
        return S.of(context)!.portuguese;
      case 'dutch':
        return S.of(context)!.dutch;
      default:
        return key;
    }
  }
}
