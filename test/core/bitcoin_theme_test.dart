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
      // Deepened from #D95103 so the SELL label clears 4.5:1.
      expect(bitcoin.sell, const Color(0xFFC04600));
      expect(bitcoin.lightningBlue, const Color(0xFFEEAB01));
      // Readable accent for text; the bright accent stays a fill.
      expect(bitcoin.accentText, const Color(0xFFA84E00));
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

  group('Bitcoin contrast', () {
    // WCAG 2.x contrast ratio from Flutter's relative luminance.
    double contrast(Color a, Color b) {
      final la = a.computeLuminance();
      final lb = b.computeLuminance();
      final hi = la > lb ? la : lb;
      final lo = la > lb ? lb : la;
      return (hi + 0.05) / (lo + 0.05);
    }

    test('accentText reads at least 4.5:1 on every Bitcoin surface', () {
      const bitcoin = AppColors.bitcoin;
      expect(contrast(bitcoin.accentText, bitcoin.scaffoldBackground),
          greaterThanOrEqualTo(4.5));
      expect(contrast(bitcoin.accentText, bitcoin.cardBackground),
          greaterThanOrEqualTo(4.5));
      expect(contrast(bitcoin.accentText, bitcoin.inputBackground),
          greaterThanOrEqualTo(4.5));
      expect(contrast(bitcoin.accentText, bitcoin.navBarBackground),
          greaterThanOrEqualTo(4.5));
    });

    test('accentText is a readable orange, not the fill accent', () {
      const bitcoin = AppColors.bitcoin;
      // The fill accent (#FD8402) is far too light as text; accentText must
      // be a different, darker colour that still reads as Bitcoin orange.
      expect(bitcoin.accentText, isNot(bitcoin.accent));
      expect(
        contrast(bitcoin.accent, bitcoin.cardBackground),
        lessThan(4.5),
        reason: 'the fill accent is kept for surfaces, not text',
      );
      expect(bitcoin.accent, const Color(0xFFFD8402));
    });

    test('the SELL button label clears 4.5:1 on the sell fill', () {
      const bitcoin = AppColors.bitcoin;
      expect(contrast(bitcoin.onSell, bitcoin.sell),
          greaterThanOrEqualTo(4.5));
      expect(bitcoin.onSell, const Color(0xFFFFFFFF));
    });

    test('sale colour still reads as text on the Bitcoin surfaces', () {
      const bitcoin = AppColors.bitcoin;
      expect(contrast(bitcoin.sell, bitcoin.scaffoldBackground),
          greaterThanOrEqualTo(4.5));
      expect(contrast(bitcoin.sell, bitcoin.cardBackground),
          greaterThanOrEqualTo(4.5));
    });

    test('BUY and SELL stay visually distinct', () {
      const bitcoin = AppColors.bitcoin;
      // BUY uses the bright accent, SELL the deeper sell fill.
      expect(bitcoin.accent, isNot(bitcoin.sell));
      expect(contrast(bitcoin.onAccent, bitcoin.accent),
          greaterThanOrEqualTo(4.5));
    });

    test('accentText and onSell fall back to accent/onAccent in light & dark', () {
      // No overrides in the two existing palettes, so they render unchanged.
      expect(AppColors.light.accentText, AppColors.light.accent);
      expect(AppColors.dark.accentText, AppColors.dark.accent);
      expect(AppColors.light.onSell, AppColors.light.onAccent);
      expect(AppColors.dark.onSell, AppColors.dark.onAccent);
      // And they still meet the bar they always did.
      expect(contrast(AppColors.light.accentText, AppColors.light.cardBackground),
          greaterThanOrEqualTo(4.5));
      expect(contrast(AppColors.dark.accentText, AppColors.dark.cardBackground),
          greaterThanOrEqualTo(4.5));
      expect(contrast(AppColors.light.onSell, AppColors.light.sell),
          greaterThanOrEqualTo(4.5));
      expect(contrast(AppColors.dark.onSell, AppColors.dark.sell),
          greaterThanOrEqualTo(4.5));
    });

    test('hintText clears 4.5:1 on the Bitcoin input fill and card', () {
      const bitcoin = AppColors.bitcoin;
      expect(contrast(bitcoin.hintText, bitcoin.inputBackground),
          greaterThanOrEqualTo(4.5));
      expect(contrast(bitcoin.hintText, bitcoin.cardBackground),
          greaterThanOrEqualTo(4.5));
      expect(contrast(bitcoin.hintText, bitcoin.scaffoldBackground),
          greaterThanOrEqualTo(4.5));
      // Deeper than the old placeholder tone, which fell short.
      expect(bitcoin.hintText, isNot(bitcoin.textInactive));
      expect(contrast(bitcoin.textInactive, bitcoin.inputBackground),
          lessThan(4.5),
          reason: 'the old textInactive placeholder was too faint');
    });

    test('hintText falls back to textInactive in light & dark', () {
      expect(AppColors.light.hintText, AppColors.light.textInactive);
      expect(AppColors.dark.hintText, AppColors.dark.textInactive);
    });

    test('the focused input border meets 3:1 against the input fill', () {
      const bitcoin = AppColors.bitcoin;
      // focusedBorder uses accentText; a UI component boundary needs 3:1.
      expect(contrast(bitcoin.accentText, bitcoin.inputBackground),
          greaterThanOrEqualTo(3.0));
      expect(contrast(bitcoin.accentText, bitcoin.cardBackground),
          greaterThanOrEqualTo(3.0));
    });

    test('the SELL arrow reads on the sell fill', () {
      const bitcoin = AppColors.bitcoin;
      // add_order_button draws the arrow in onSell (not a hardcoded black).
      expect(contrast(bitcoin.onSell, bitcoin.sell), greaterThanOrEqualTo(4.5));
    });

    test('the accent icon reads on its own 10% tint', () {
      const bitcoin = AppColors.bitcoin;
      // The notification icon and send button draw accentText on a 10% tint
      // of that same colour.
      Color onTint(Color fg, Color surface) =>
          Color.alphaBlend(fg.withValues(alpha: 0.1), surface);
      final tint = onTint(bitcoin.accentText, bitcoin.cardBackground);
      expect(contrast(bitcoin.accentText, tint), greaterThanOrEqualTo(4.5));
    });

    test('status chip text keeps the 4.5 bar on its own fill', () {
      // Status text on its own status fill stays readable.
      const bitcoin = AppColors.bitcoin;
      expect(
        contrast(bitcoin.statusPendingText, bitcoin.statusPendingBackground),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(bitcoin.statusWaitingText, bitcoin.statusWaitingBackground),
        greaterThanOrEqualTo(4.5),
      );
      expect(contrast(bitcoin.statusActiveText, bitcoin.statusActiveBackground),
          greaterThanOrEqualTo(4.5));
      expect(
        contrast(bitcoin.statusSuccessText, bitcoin.statusSuccessBackground),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(bitcoin.statusSettledText, bitcoin.statusSettledBackground),
        greaterThanOrEqualTo(4.5),
      );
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
