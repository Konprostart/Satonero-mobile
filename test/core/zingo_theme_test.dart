import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/settings/settings.dart';

/// Zingo is the fourth theme identity. It was added beside the other three
/// without touching them: its palette, its `ThemeData` and its component styles
/// are its own, and light, dark and Bitcoin Mode keep the exact themes and
/// palette values they had before it existed.
void main() {
  // Reading a built ThemeData registers its GoogleFonts faces, so the binding
  // has to exist and runtime fetching stays off, exactly as in the other theme
  // tests.
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  group('AppColors.zingo', () {
    test('carries the approved Zingo tokens', () {
      expect(AppColors.zingo.scaffoldBackground, const Color(0xFF060A12));
      expect(AppColors.zingo.cardBackground, const Color(0xFF031124));
      expect(AppColors.zingo.accent, const Color(0xFF149D05));
      expect(AppColors.zingo.onAccent, const Color(0xFF04120A));
      expect(AppColors.zingo.textSecondary, const Color(0xFF9FB0C6));
    });

    test('carries the approved tokens instead of another palette', () {
      // Note: Dark already wears this navy/emerald palette (that is what the
      // earlier redesign put there), so the two palettes are value-equal by
      // design of this commit - it does not change either of them. Light and
      // Bitcoin are plainly different.
      expect(AppColors.zingo.scaffoldBackground,
          isNot(AppColors.light.scaffoldBackground));
      expect(AppColors.zingo.scaffoldBackground,
          isNot(AppColors.bitcoin.scaffoldBackground));
      expect(AppColors.zingo.accent, isNot(AppColors.bitcoin.accent));
      expect(AppColors.zingo.sell, isNot(AppColors.bitcoin.sell));
      expect(AppColors.zingo.cardBackground, const Color(0xFF031124));
    });

    test('keeps every QR token white-on-black', () {
      expect(AppColors.zingo.qrBackground, const Color(0xFFFFFFFF));
      expect(AppColors.zingo.qrForeground, const Color(0xFF000000));
    });
  });

  group('AppTheme.zingoTheme', () {
    test('is built once and reused', () {
      expect(identical(AppTheme.zingoTheme, AppTheme.zingoTheme), isTrue);
    });

    test('registers the zingo palette and differs from the other themes', () {
      final zingo = AppTheme.zingoTheme;
      expect(identical(zingo.extension<AppColors>(), AppColors.zingo), isTrue);
      expect(identical(zingo, AppTheme.lightTheme), isFalse);
      expect(identical(zingo, AppTheme.darkTheme), isFalse);
      expect(identical(zingo, AppTheme.bitcoinTheme), isFalse);
    });

    test('is a dark navy theme on the emerald accent', () {
      expect(AppTheme.zingoTheme.brightness, Brightness.dark);
      expect(AppTheme.zingoTheme.scaffoldBackgroundColor,
          const Color(0xFF060A12));
      expect(AppTheme.zingoTheme.colorScheme.primary, const Color(0xFF149D05));
      expect(AppTheme.zingoTheme.colorScheme.surface, const Color(0xFF060A12));
    });

    test('carries its own component styles', () {
      final style = AppTheme.zingoTheme.elevatedButtonTheme.style!;
      expect(style.backgroundColor!.resolve({}), const Color(0xFF149D05));
      expect(style.foregroundColor!.resolve({}), const Color(0xFF04120A));
      expect(style.shape!.resolve({}), isA<StadiumBorder>());
      expect(style.fixedSize!.resolve({}), const Size.fromHeight(52));

      final input = AppTheme.zingoTheme.inputDecorationTheme;
      expect(input.filled, isTrue);
      expect(input.fillColor, const Color(0xFF0A1626));

      final card = AppTheme.zingoTheme.cardTheme;
      expect(card.color, const Color(0xFF031124));
      expect(
        (card.shape! as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(20),
      );
    });

    test('keeps its surfaces in the Zingo palette', () {
      final theme = AppTheme.zingoTheme;
      expect(theme.snackBarTheme.backgroundColor, const Color(0xFF0A1626));
      expect(theme.popupMenuTheme.color, const Color(0xFF0A1626));
      expect(theme.chipTheme.backgroundColor, const Color(0xFF16202B));
      expect(theme.bottomSheetTheme.backgroundColor, const Color(0xFF031124));
      expect(theme.dividerTheme.color, const Color(0xFF14263C));
      expect(theme.navigationBarTheme.backgroundColor,
          const Color(0xFF040C16));
      expect(theme.navigationBarTheme.indicatorColor,
          const Color(0xFF16202B));
    });
  });

  group('the other themes are untouched', () {
    test('each still carries its own palette', () {
      expect(
        identical(AppTheme.lightTheme.extension<AppColors>(), AppColors.light),
        isTrue,
      );
      expect(
        identical(AppTheme.darkTheme.extension<AppColors>(), AppColors.dark),
        isTrue,
      );
      expect(
        identical(
            AppTheme.bitcoinTheme.extension<AppColors>(), AppColors.bitcoin),
        isTrue,
      );
      // `AppTheme.theme` remains the dark alias.
      expect(identical(AppTheme.theme, AppTheme.darkTheme), isTrue);
    });

    test('their palette values are exactly what they were', () {
      expect(AppColors.light.scaffoldBackground, const Color(0xFFFFFFFF));
      expect(AppColors.light.accent, const Color(0xFF000000));
      expect(AppColors.light.textPrimary, const Color(0xFF000000));
      expect(AppColors.dark.scaffoldBackground, const Color(0xFF060A12));
      expect(AppColors.dark.cardBackground, const Color(0xFF031124));
      expect(AppColors.dark.accent, const Color(0xFF149D05));
      expect(AppColors.bitcoin.accent, const Color(0xFFF7931A));
      expect(AppColors.bitcoin.scaffoldBackground, const Color(0x00000000));
      expect(AppColors.bitcoin.subtleFillBackground, const Color(0xFF1C180F));
      expect(AppColors.bitcoin.subtleBorder, const Color(0xFF3A2A14));
    });

    test('adding Zingo left their themes and palettes in place', () {
      // Zingo is its own ThemeData object, and every theme still answers with
      // its own registered palette.
      expect(identical(AppTheme.zingoTheme, AppTheme.darkTheme), isFalse);
      expect(
        identical(AppTheme.lightTheme.extension<AppColors>(), AppColors.light),
        isTrue,
      );
      expect(
        identical(AppTheme.darkTheme.extension<AppColors>(), AppColors.dark),
        isTrue,
      );
      expect(
        identical(
            AppTheme.bitcoinTheme.extension<AppColors>(), AppColors.bitcoin),
        isTrue,
      );
      expect(AppTheme.zingoTheme.brightness, Brightness.dark);
      expect(AppTheme.lightTheme.brightness, Brightness.light);
      expect(AppTheme.bitcoinTheme.brightness, Brightness.dark);
    });
  });

  group('ThemeModePreference.zingo', () {
    test('round-trips through its persisted name', () {
      expect(themeModePreferenceFromName('zingo'), ThemeModePreference.zingo);
      expect(ThemeModePreference.zingo.name, 'zingo');
    });

    test('keeps every existing value and the dark fallback', () {
      expect(themeModePreferenceFromName('system'), ThemeModePreference.system);
      expect(themeModePreferenceFromName('light'), ThemeModePreference.light);
      expect(themeModePreferenceFromName('dark'), ThemeModePreference.dark);
      expect(
        themeModePreferenceFromName('bitcoin'),
        ThemeModePreference.bitcoin,
      );
      expect(themeModePreferenceFromName(null), ThemeModePreference.dark);
      expect(themeModePreferenceFromName('nope'), ThemeModePreference.dark);
    });

    test('Settings JSON persists and restores the zingo choice', () {
      final settings = Settings(
        relays: const [],
        fullPrivacyMode: false,
        mostroPublicKey: 'pk',
        themeMode: ThemeModePreference.zingo,
      );

      final encoded = settings.toJson();
      expect(encoded['themeMode'], 'zingo');

      final decoded = Settings.fromJson(Map<String, dynamic>.from(encoded));
      expect(decoded.themeMode, ThemeModePreference.zingo);
    });
  });
}
