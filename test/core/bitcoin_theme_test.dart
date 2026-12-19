import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/settings/settings.dart';

/// Bitcoin Mode is a third, fully separate palette. These tests pin the
/// contract the feature was built on:
///
/// * `AppColors.bitcoin` and `AppTheme.bitcoinTheme` exist and are distinct
///   from the light and dark ones;
/// * the light and dark palettes are byte-for-byte what they were before the
///   change (a regression guard);
/// * the `ThemeExtension` round-trips through `copyWith` / `lerp`;
/// * QR tokens stay white-on-black in every palette so codes remain scannable;
/// * the persisted preference round-trips, and the enum keeps its old values.
void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('AppColors.bitcoin', () {
    test('is a distinct palette from light and dark', () {
      const bitcoin = AppColors.bitcoin;
      expect(identical(bitcoin, AppColors.light), isFalse);
      expect(identical(bitcoin, AppColors.dark), isFalse);
      expect(
        bitcoin.scaffoldBackground,
        isNot(AppColors.light.scaffoldBackground),
      );
      expect(
        bitcoin.scaffoldBackground,
        isNot(AppColors.dark.scaffoldBackground),
      );
      expect(bitcoin.accent, isNot(AppColors.light.accent));
      expect(bitcoin.accent, isNot(AppColors.dark.accent));
    });

    test('carries the Bitcoin identity from the reference artwork', () {
      const bitcoin = AppColors.bitcoin;
      // Dominant Bitcoin orange and the deeper/gold accents.
      expect(bitcoin.accent, const Color(0xFFFD8402));
      expect(bitcoin.sell, const Color(0xFFD95103));
      expect(bitcoin.lightningBlue, const Color(0xFFEEAB01));
      // Near-black ink on a warm, light surface.
      expect(bitcoin.textPrimary, const Color(0xFF1A1817));
    });

    test('keeps every QR token white-on-black', () {
      // Scannability is non-negotiable: all three palettes must agree.
      for (final palette
          in [AppColors.light, AppColors.dark, AppColors.bitcoin]) {
        expect(palette.qrBackground, const Color(0xFFFFFFFF));
        expect(palette.qrForeground, const Color(0xFF000000));
      }
    });

    test('copyWith keeps the palette when nothing is passed', () {
      const bitcoin = AppColors.bitcoin;
      final same = bitcoin.copyWith();
      // AppColors has no value equality, so compare the tokens directly.
      expect(same.scaffoldBackground, bitcoin.scaffoldBackground);
      expect(same.accent, bitcoin.accent);
      expect(same.textPrimary, bitcoin.textPrimary);
      expect(same.qrBackground, bitcoin.qrBackground);
    });

    test('copyWith overrides only the requested token', () {
      const bitcoin = AppColors.bitcoin;
      final changed = bitcoin.copyWith(accent: const Color(0xFF000000));
      expect(changed.accent, const Color(0xFF000000));
      expect(changed.scaffoldBackground, bitcoin.scaffoldBackground);
      expect(changed.textPrimary, bitcoin.textPrimary);
      expect(changed.qrBackground, bitcoin.qrBackground);
    });

    test('lerp is a no-op at t=0 and reaches the other palette at t=1', () {
      const bitcoin = AppColors.bitcoin;
      const dark = AppColors.dark;

      expect(bitcoin.lerp(dark, 0).accent, bitcoin.accent);
      expect(bitcoin.lerp(dark, 1).accent, dark.accent);

      // Midpoint differs from both endpoints (a real interpolation).
      final mid = bitcoin.lerp(dark, 0.5);
      expect(mid.accent, isNot(bitcoin.accent));
      expect(mid.accent, isNot(dark.accent));
    });

    test('lerp with a non-AppColors other returns this palette', () {
      const bitcoin = AppColors.bitcoin;
      expect(identical(bitcoin.lerp(null, 0.5), bitcoin), isTrue);
    });
  });

  group('AppTheme.bitcoinTheme', () {
    test('is built once and reused', () {
      final first = AppTheme.bitcoinTheme;
      final second = AppTheme.bitcoinTheme;
      expect(identical(first, second), isTrue);
    });

    test('registers the bitcoin extension and is distinct from light/dark', () {
      final bitcoin = AppTheme.bitcoinTheme;
      final extension = bitcoin.extension<AppColors>();
      expect(identical(extension, AppColors.bitcoin), isTrue);
      expect(identical(bitcoin, AppTheme.lightTheme), isFalse);
      expect(identical(bitcoin, AppTheme.darkTheme), isFalse);
    });

    test('uses light brightness so dark ink resolves on warm surfaces', () {
      // The surfaces are warm and light, so text/icons must be dark on them.
      expect(AppTheme.bitcoinTheme.brightness, Brightness.light);
    });

    test('keeps the light and dark themes untouched', () {
      // Regression guard: the two existing themes must still carry their own
      // palettes and brightnesses.
      expect(
        identical(
          AppTheme.lightTheme.extension<AppColors>(),
          AppColors.light,
        ),
        isTrue,
      );
      expect(
        identical(
          AppTheme.darkTheme.extension<AppColors>(),
          AppColors.dark,
        ),
        isTrue,
      );
      expect(AppTheme.lightTheme.brightness, Brightness.light);
      expect(AppTheme.darkTheme.brightness, Brightness.dark);
      // `AppTheme.theme` remains the dark alias.
      expect(identical(AppTheme.theme, AppTheme.darkTheme), isTrue);
    });

    test('dark and light palettes are unchanged by the Bitcoin work', () {
      // The exact values the app shipped before Bitcoin Mode existed.
      expect(AppColors.light.scaffoldBackground, const Color(0xFFFFFFFF));
      expect(AppColors.light.textPrimary, const Color(0xFF000000));
      expect(AppColors.light.accent, const Color(0xFF000000));

      expect(AppColors.dark.scaffoldBackground, const Color(0xFF000000));
      expect(AppColors.dark.cardBackground, const Color(0xFF0A0A0A));
      expect(AppColors.dark.textPrimary, const Color(0xFFFFFFFF));
      expect(AppColors.dark.accent, const Color(0xFFFFFFFF));

      // The two tokens added for Bitcoin Mode default to the exact greys the
      // dark/light UI used before, so nothing shifts for them.
      expect(AppColors.light.subtleFillBackground, const Color(0xFF303030));
      expect(AppColors.light.subtleBorder, const Color(0xFF616161));
      expect(AppColors.dark.subtleFillBackground, const Color(0xFF303030));
      expect(AppColors.dark.subtleBorder, const Color(0xFF616161));
    });
  });

  group('ThemeModePreference.bitcoin', () {
    test('round-trips through its persisted name', () {
      expect(themeModePreferenceFromName('bitcoin'),
          ThemeModePreference.bitcoin);
      expect(ThemeModePreference.bitcoin.name, 'bitcoin');
    });

    test('keeps the existing values and the dark fallback', () {
      expect(themeModePreferenceFromName('system'), ThemeModePreference.system);
      expect(themeModePreferenceFromName('light'), ThemeModePreference.light);
      expect(themeModePreferenceFromName('dark'), ThemeModePreference.dark);
      // Unknown / missing still falls back to dark, as before.
      expect(themeModePreferenceFromName(null), ThemeModePreference.dark);
      expect(themeModePreferenceFromName('nope'), ThemeModePreference.dark);
    });

    test('Settings JSON persists and restores the bitcoin choice', () {
      final settings = Settings(
        relays: const [],
        fullPrivacyMode: false,
        mostroPublicKey: 'pk',
        themeMode: ThemeModePreference.bitcoin,
      );

      final encoded = settings.toJson();
      expect(encoded['themeMode'], 'bitcoin');

      final decoded = Settings.fromJson(Map<String, dynamic>.from(encoded));
      expect(decoded.themeMode, ThemeModePreference.bitcoin);
    });
  });
}
