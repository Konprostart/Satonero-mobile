import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/settings/settings.dart';

/// Bitcoin Mode is the app's third, fully separate theme — the "Bitcoin
/// night" identity from the Satonero Bitcoin artwork: a warm near-black
/// canvas, intense Bitcoin orange, gold, and pure white type.
///
/// These tests pin the contract the feature is built on:
///
/// * `AppColors.bitcoin` / `AppTheme.bitcoinTheme` exist and are distinct
///   from light and dark;
/// * every surface is fully opaque and every text pair clears WCAG AA;
/// * the light and dark palettes are untouched (a regression guard);
/// * the `ThemeExtension` round-trips through `copyWith` / `lerp`;
/// * QR tokens stay white-on-black in every palette so codes remain
///   scannable;
/// * the persisted preference round-trips.
void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  // WCAG 2.x contrast ratio from Flutter's relative luminance.
  double contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final hi = la > lb ? la : lb;
    final lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  group('AppColors.bitcoin', () {
    const bitcoin = AppColors.bitcoin;

    test('is a distinct palette from light and dark', () {
      expect(identical(bitcoin, AppColors.light), isFalse);
      expect(identical(bitcoin, AppColors.dark), isFalse);
      expect(bitcoin.scaffoldBackground, isNot(AppColors.light.scaffoldBackground));
      expect(bitcoin.scaffoldBackground, isNot(AppColors.dark.scaffoldBackground));
      expect(bitcoin.accent, isNot(AppColors.light.accent));
      expect(bitcoin.accent, isNot(AppColors.dark.accent));
    });

    test('carries the Bitcoin identity from the reference artwork', () {
      // The OLED black canvas is painted by the BitcoinBackdrop; the scaffold
      // itself is transparent so the artwork shows through.
      expect(bitcoin.scaffoldBackground, const Color(0x00000000));
      // Opaque dark cards and fields, OLED-black chrome.
      expect(bitcoin.cardBackground, const Color(0xFF14110C));
      expect(bitcoin.inputBackground, const Color(0xFF1C180F));
      expect(bitcoin.navBarBackground, const Color(0xFF0A0A0A));
      expect(bitcoin.appBarBackground, const Color(0xFF0A0A0A));
      expect(bitcoin.appBarForeground, const Color(0xFFFFD24A));
      // White type on the black, warm secondary.
      expect(bitcoin.textPrimary, const Color(0xFFFFFFFF));
      expect(bitcoin.textSecondary, const Color(0xFFEAD8BC));
      // Vivid Bitcoin orange (BUY) and gold (SELL), both with ink labels.
      expect(bitcoin.accent, const Color(0xFFF7931A));
      expect(bitcoin.sell, const Color(0xFFF2C230));
      expect(bitcoin.onAccent, const Color(0xFF1A1000));
      expect(bitcoin.onSell, const Color(0xFF1A1000));
      expect(bitcoin.accentText, const Color(0xFFFFB257));
    });

    test('every content surface is fully opaque', () {
      // The scaffold is transparent by design (the backdrop paints the OLED
      // black); every surface that holds text is opaque.
      expect(bitcoin.cardBackground, const Color(0xFF14110C));
      expect(bitcoin.inputBackground, const Color(0xFF1C180F));
      expect(bitcoin.navBarBackground, const Color(0xFF0A0A0A));
      expect(bitcoin.appBarBackground, const Color(0xFF0A0A0A));
      expect(bitcoin.statusPendingBackground, const Color(0xFF1C180F));
      expect(bitcoin.statusWaitingBackground, const Color(0xFF1C180F));
      expect(bitcoin.statusInactiveBackground, const Color(0xFF241E14));
      expect(bitcoin.subtleFillBackground, const Color(0xFF1C180F));
    });

    test('keeps every QR token white-on-black', () {
      // Scannability is non-negotiable: all three palettes must agree.
      for (final palette in [AppColors.light, AppColors.dark, AppColors.bitcoin]) {
        expect(palette.qrBackground, const Color(0xFFFFFFFF));
        expect(palette.qrForeground, const Color(0xFF000000));
      }
    });

    test('copyWith keeps the palette when nothing is passed', () {
      final same = bitcoin.copyWith();
      expect(same.scaffoldBackground, bitcoin.scaffoldBackground);
      expect(same.accent, bitcoin.accent);
      expect(same.textPrimary, bitcoin.textPrimary);
      expect(same.qrBackground, bitcoin.qrBackground);
    });

    test('copyWith overrides only the requested token', () {
      final changed = bitcoin.copyWith(accent: const Color(0xFF000000));
      expect(changed.accent, const Color(0xFF000000));
      expect(changed.scaffoldBackground, bitcoin.scaffoldBackground);
      expect(changed.textPrimary, bitcoin.textPrimary);
    });

    test('lerp is a no-op at t=0 and reaches the other palette at t=1', () {
      const dark = AppColors.dark;
      expect(bitcoin.lerp(dark, 0).accent, bitcoin.accent);
      expect(bitcoin.lerp(dark, 1).accent, dark.accent);
      final mid = bitcoin.lerp(dark, 0.5);
      expect(mid.accent, isNot(bitcoin.accent));
      expect(mid.accent, isNot(dark.accent));
    });

    test('lerp with a non-AppColors other returns this palette', () {
      expect(identical(bitcoin.lerp(null, 0.5), bitcoin), isTrue);
    });
  });

  group('AppTheme.bitcoinTheme', () {
    test('is built once and reused', () {
      expect(identical(AppTheme.bitcoinTheme, AppTheme.bitcoinTheme), isTrue);
    });

    test('registers the bitcoin extension and differs from light/dark', () {
      final bitcoin = AppTheme.bitcoinTheme;
      expect(identical(bitcoin.extension<AppColors>(), AppColors.bitcoin), isTrue);
      expect(identical(bitcoin, AppTheme.lightTheme), isFalse);
      expect(identical(bitcoin, AppTheme.darkTheme), isFalse);
    });

    test('is a dark OLED theme', () {
      expect(AppTheme.bitcoinTheme.brightness, Brightness.dark);
      // Transparent scaffold: the BitcoinBackdrop supplies the black.
      expect(AppTheme.bitcoinTheme.scaffoldBackgroundColor,
          const Color(0x00000000));
    });

    test('keeps the light and dark themes untouched', () {
      expect(
        identical(AppTheme.lightTheme.extension<AppColors>(), AppColors.light),
        isTrue,
      );
      expect(
        identical(AppTheme.darkTheme.extension<AppColors>(), AppColors.dark),
        isTrue,
      );
      expect(AppTheme.lightTheme.brightness, Brightness.light);
      expect(AppTheme.darkTheme.brightness, Brightness.dark);
      // `AppTheme.theme` remains the dark alias.
      expect(identical(AppTheme.theme, AppTheme.darkTheme), isTrue);
    });

    test('dark and light palettes are unchanged by the Bitcoin work', () {
      // Light carries the light twin of the Zingo identity (white canvas, dark
      // navy ink, emerald accent); the Bitcoin work still touches neither
      // palette, which the null overrides below keep proving.
      expect(AppColors.light.scaffoldBackground, const Color(0xFFFFFFFF));
      expect(AppColors.light.textPrimary, const Color(0xFF0A1522));
      expect(AppColors.light.accent, const Color(0xFF0E8A04));
      expect(AppColors.light.subtleFillBackground, const Color(0xFFE3EBF3));
      expect(AppColors.light.subtleBorder, const Color(0xFFC3CFDD));

      // The dark palette carries the Zingo identity now: navy canvas, card and
      // status colours with an emerald accent. The Bitcoin work still touches
      // neither palette, which the null overrides below keep proving.
      expect(AppColors.dark.scaffoldBackground, const Color(0xFF060A12));
      expect(AppColors.dark.cardBackground, const Color(0xFF031124));
      expect(AppColors.dark.textPrimary, const Color(0xFFF2F6FB));
      expect(AppColors.dark.accent, const Color(0xFF149D05));
      expect(AppColors.dark.subtleFillBackground, const Color(0xFF16202B));
      expect(AppColors.dark.subtleBorder, const Color(0xFF22364F));

      // No overrides in the two existing palettes, so they render unchanged.
      expect(AppColors.light.accentTextOverride, isNull);
      expect(AppColors.dark.accentTextOverride, isNull);
      expect(AppColors.light.onSellOverride, isNull);
      expect(AppColors.dark.onSellOverride, isNull);
      expect(AppColors.light.hintTextOverride, isNull);
      expect(AppColors.dark.hintTextOverride, isNull);
      // The brand app-bar tokens are Bitcoin-only; light and dark fall back.
      expect(AppColors.light.appBarBackground, isNull);
      expect(AppColors.dark.appBarBackground, isNull);
      expect(AppColors.light.appBarForeground, isNull);
      expect(AppColors.dark.appBarForeground, isNull);
      expect(AppColors.light.appBarColor, AppColors.light.scaffoldBackground);
      expect(AppColors.dark.appBarColor, AppColors.dark.scaffoldBackground);
      expect(AppColors.light.appBarInk, AppColors.light.textPrimary);
      expect(AppColors.dark.appBarInk, AppColors.dark.textPrimary);
    });
  });

  group('Bitcoin contrast', () {
    const bitcoin = AppColors.bitcoin;

    test('body and secondary text clear 4.5:1 on every surface', () {
      for (final surface in [
        bitcoin.scaffoldBackground,
        bitcoin.cardBackground,
        bitcoin.inputBackground,
        bitcoin.navBarBackground,
      ]) {
        expect(contrast(bitcoin.textPrimary, surface),
            greaterThanOrEqualTo(4.5));
        expect(contrast(bitcoin.textSecondary, surface),
            greaterThanOrEqualTo(4.5));
      }
    });

    test('accentText clears 4.5:1 on every Bitcoin surface', () {
      for (final surface in [
        bitcoin.scaffoldBackground,
        bitcoin.cardBackground,
        bitcoin.inputBackground,
        bitcoin.navBarBackground,
      ]) {
        expect(contrast(bitcoin.accentText, surface),
            greaterThanOrEqualTo(4.5));
      }
    });

    test('the gold SELL fill keeps its label readable', () {
      expect(contrast(bitcoin.onSell, bitcoin.sell), greaterThanOrEqualTo(4.5));
      expect(bitcoin.sell, const Color(0xFFF2C230));
      // On the OLED surfaces gold reads as text too, so sellText resolves to
      // the same gold — the important part is that it clears 4.5:1.
      expect(bitcoin.sellText, bitcoin.sell);
      expect(contrast(bitcoin.sellText, bitcoin.cardBackground),
          greaterThanOrEqualTo(4.5));
      expect(contrast(bitcoin.sellText, bitcoin.scaffoldBackground),
          greaterThanOrEqualTo(4.5));
    });

    test('the orange BUY fill keeps its label readable', () {
      expect(contrast(bitcoin.onAccent, bitcoin.accent),
          greaterThanOrEqualTo(4.5));
    });

    test('BUY and SELL stay clearly distinguishable', () {
      int distance(Color a, Color b) {
        int ch(double v) => (v * 255).round();
        return (ch(a.r) - ch(b.r)).abs() +
            (ch(a.g) - ch(b.g)).abs() +
            (ch(a.b) - ch(b.b)).abs();
      }

      expect(distance(bitcoin.accent, bitcoin.sell), greaterThan(60),
          reason: 'orange vs gold must be distinguishable at a glance');
    });

    test('hintText clears 4.5:1 on the input fill and card', () {
      expect(contrast(bitcoin.hintText, bitcoin.inputBackground),
          greaterThanOrEqualTo(4.5));
      expect(contrast(bitcoin.hintText, bitcoin.cardBackground),
          greaterThanOrEqualTo(4.5));
      expect(contrast(bitcoin.hintText, bitcoin.scaffoldBackground),
          greaterThanOrEqualTo(4.5));
    });

    test('hintText falls back to textInactive in light & dark', () {
      expect(AppColors.light.hintText, AppColors.light.textInactive);
      expect(AppColors.dark.hintText, AppColors.dark.textInactive);
    });

    test('the focused input border meets 3:1 against the input fill', () {
      expect(contrast(bitcoin.accentText, bitcoin.inputBackground),
          greaterThanOrEqualTo(3.0));
      expect(contrast(bitcoin.accentText, bitcoin.cardBackground),
          greaterThanOrEqualTo(3.0));
    });

    test('the SELL arrow reads on the sell fill', () {
      expect(contrast(bitcoin.onSell, bitcoin.sell), greaterThanOrEqualTo(4.5));
    });

    test('the accent icon reads on its own 10% tint', () {
      Color onTint(Color fg, Color surface) =>
          Color.alphaBlend(fg.withValues(alpha: 0.1), surface);
      final tint = onTint(bitcoin.accentText, bitcoin.cardBackground);
      expect(contrast(bitcoin.accentText, tint), greaterThanOrEqualTo(4.5));
    });

    test('status chip text keeps the 4.5 bar on its own fill', () {
      expect(
        contrast(bitcoin.statusPendingText, bitcoin.statusPendingBackground),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(bitcoin.statusWaitingText, bitcoin.statusWaitingBackground),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(bitcoin.statusActiveText, bitcoin.statusActiveBackground),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(bitcoin.statusSuccessText, bitcoin.statusSuccessBackground),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(bitcoin.statusDisputeText, bitcoin.statusDisputeBackground),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(bitcoin.statusSettledText, bitcoin.statusSettledBackground),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(bitcoin.statusInactiveText, bitcoin.statusInactiveBackground),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('chip labels stay readable on their fills', () {
      // The role/premium chips draw their label in textPrimary.
      expect(contrast(bitcoin.textPrimary, bitcoin.createdByYouChip),
          greaterThanOrEqualTo(4.5));
      expect(contrast(bitcoin.textPrimary, bitcoin.takenByYouChip),
          greaterThanOrEqualTo(4.5));
      expect(contrast(bitcoin.textPrimary, bitcoin.premiumPositiveChip),
          greaterThanOrEqualTo(4.5));
      expect(contrast(bitcoin.textPrimary, bitcoin.premiumNegativeChip),
          greaterThanOrEqualTo(4.5));
    });

    test('accentText and onSell fall back to accent/onAccent in light & dark', () {
      expect(AppColors.light.accentText, AppColors.light.accent);
      expect(AppColors.dark.accentText, AppColors.dark.accent);
      expect(AppColors.light.onSell, AppColors.light.onAccent);
      expect(AppColors.dark.onSell, AppColors.dark.onAccent);
      // sellText falls back to sell, so light/dark labels are unchanged.
      expect(AppColors.light.sellText, AppColors.light.sell);
      expect(AppColors.dark.sellText, AppColors.dark.sell);
      expect(contrast(AppColors.light.onSell, AppColors.light.sell),
          greaterThanOrEqualTo(4.5));
      expect(contrast(AppColors.dark.onSell, AppColors.dark.sell),
          greaterThanOrEqualTo(4.5));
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
