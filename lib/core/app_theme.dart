import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

/// Semantic color tokens for a Satonero theme.
///
/// Exposed through Flutter's `ThemeExtension` mechanism so a widget can resolve
/// the correct color for the active [ThemeMode] via
/// `Theme.of(context).extension<AppColors>()!` instead of hardcoding a palette.
/// Both variants ship in this one file; the design intentionally stays a pure
/// color system (no assets, no icons) so it never depends on third-party
/// design code.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.scaffoldBackground,
    required this.cardBackground,
    required this.inputBackground,
    required this.navBarBackground,
    required this.textPrimary,
    required this.textSecondary,
    required this.textInactive,
    required this.textSubtle,
    required this.divider,
    required this.accent,
    required this.lightningBlue,
    required this.sell,
    required this.danger,
    required this.info,
    required this.purple,
    required this.warning,
    required this.onAccent,
    required this.onDanger,
    required this.success,
    required this.qrBackground,
    required this.qrForeground,
    required this.statusPendingBackground,
    required this.statusPendingText,
    required this.statusWaitingBackground,
    required this.statusWaitingText,
    required this.statusActiveBackground,
    required this.statusActiveText,
    required this.statusSuccessBackground,
    required this.statusSuccessText,
    required this.statusDisputeBackground,
    required this.statusDisputeText,
    required this.statusSettledBackground,
    required this.statusSettledText,
    required this.statusInactiveBackground,
    required this.statusInactiveText,
    required this.createdByYouChip,
    required this.takenByYouChip,
    required this.premiumPositiveChip,
    required this.premiumNegativeChip,
    this.subtleFillBackground = const Color(0xFF303030),
    this.subtleBorder = const Color(0xFF616161),
    this.accentTextOverride,
    this.onSellOverride,
    this.hintTextOverride,
    this.appBarBackground,
    this.appBarForeground,
    this.sellTextOverride,
  });

  /// Main screen background. Deep OLED black in dark mode.
  final Color scaffoldBackground;

  /// Elevated surface color for cards and dialogs.
  final Color cardBackground;

  /// Field / embedded-control background.
  final Color inputBackground;

  /// Bottom navigation bar background.
  final Color navBarBackground;

  final Color textPrimary;
  final Color textSecondary;
  final Color textInactive;

  /// Low-emphasis text (timestamps, hints). White60 / black54.
  final Color textSubtle;

  /// Hairline separators (borders between cards / app bar / nav bar).
  final Color divider;

  /// Primary accent. Pure white on dark, pure black on light (Zen monochrome).
  final Color accent;

  /// [accent] for text and icons, when the accent fill is too light to read
  /// as a foreground (Bitcoin Mode). Unset means "same as [accent]", so the
  /// light and dark palettes render exactly as before.
  final Color? accentTextOverride;

  /// [onAccent] for foregrounds drawn on a [sell] fill, when the accent
  /// foreground does not contrast enough with [sell] (Bitcoin Mode). Unset
  /// means "same as [onAccent]", so light and dark are unchanged.
  final Color? onSellOverride;

  /// [textInactive] for input placeholders, when that tone is too faint on
  /// the input fill (Bitcoin Mode). Unset means "same as [textInactive]", so
  /// light and dark are unchanged.
  final Color? hintTextOverride;

  /// Readable accent for text and icons. Falls back to [accent].
  Color get accentText => accentTextOverride ?? accent;

  /// Readable foreground on a [sell] fill. Falls back to [onAccent].
  Color get onSell => onSellOverride ?? onAccent;

  /// [sell] for text, when the sell fill is too light to read as a colour on
  /// the surfaces (Bitcoin Mode's gold). Null in light and dark, where text
  /// keeps using [sell] as before.
  final Color? sellTextOverride;

  /// Readable sell colour for text and icons. Falls back to [sell].
  Color get sellText => sellTextOverride ?? sell;

  /// Readable placeholder colour for input fields. Falls back to
  /// [textInactive].
  Color get hintText => hintTextOverride ?? textInactive;

  /// Brand app-bar background, when it differs from the scaffold (Bitcoin
  /// Mode's near-black bar that carries the Satonero logo). Null in light and
  /// dark, where the bar keeps using [scaffoldBackground] as before.
  final Color? appBarBackground;

  /// Foreground for the app bar (icons, action buttons) drawn on
  /// [appBarBackground]. Null in light and dark -> falls back to
  /// [textPrimary].
  final Color? appBarForeground;

  /// Resolves the app-bar background.
  Color get appBarColor => appBarBackground ?? scaffoldBackground;

  /// Resolves the app-bar foreground.
  Color get appBarInk => appBarForeground ?? textPrimary;

  /// Lightning accent, unified with [accent] in the monochrome identity.
  final Color lightningBlue;

  /// Sell / negative-action accent.
  final Color sell;

  /// Error and destructive-action accent.
  final Color danger;

  /// Informational accent.
  final Color info;

  /// Decorative / interactive accent.
  final Color purple;

  /// Warning accent.
  final Color warning;

  /// Foreground (text/icon) drawn on the [accent] fill. Flips per mode so the
  /// white-on-black / black-on-white contrast always holds.
  final Color onAccent;

  /// Foreground on danger/sell/error fills. Flips per mode like [onAccent].
  final Color onDanger;

  /// Success accent for positive indicators.
  final Color success;

  /// QR-code quiet zone. Always white regardless of theme so scanners can read
  /// the code (drawn with [qrForeground] modules).
  final Color qrBackground;

  /// QR-code modules. Always near-black regardless of theme for scannability.
  final Color qrForeground;

  // Order status chip pairs (background + foreground).
  final Color statusPendingBackground;
  final Color statusPendingText;
  final Color statusWaitingBackground;
  final Color statusWaitingText;
  final Color statusActiveBackground;
  final Color statusActiveText;
  final Color statusSuccessBackground;
  final Color statusSuccessText;
  final Color statusDisputeBackground;
  final Color statusDisputeText;
  final Color statusSettledBackground;
  final Color statusSettledText;
  final Color statusInactiveBackground;
  final Color statusInactiveText;

  // Role / premium chips (white text on a saturated fill, same in both modes).
  final Color createdByYouChip;
  final Color takenByYouChip;
  final Color premiumPositiveChip;
  final Color premiumNegativeChip;

  /// Subtle fill for embedded inputs (e.g. the dispute composer).
  ///
  /// Defaults to the raw `Colors.grey[850]` the dark UI has always used, so
  /// the dark and light palettes render exactly as before; Bitcoin Mode
  /// overrides it with a warm tint that sits on its cream surface.
  final Color subtleFillBackground;

  /// Hairline border for muted surfaces (e.g. a closed dispute card).
  ///
  /// Defaults to `Colors.grey[700]`, matching the previous hardcoded value.
  final Color subtleBorder;

  /// High-contrast light palette. Strictly monochrome: pure white surfaces,
  /// pure black text and accents, and neutral grey for secondary emphasis.
  /// Light palette — the light twin of the Zingo identity.
  ///
  /// A white canvas with pale blue-grey cards, dark navy text and the emerald
  /// accent. The emerald is the Zingo green deepened a step so white-on-fill
  /// and green-on-white both clear WCAG AA (the dark Zingo palette keeps
  /// `#149D05` on its dark surface).
  static const AppColors light = AppColors(
    scaffoldBackground: Color(0xFFFFFFFF),
    cardBackground: Color(0xFFF3F7FB),
    inputBackground: Color(0xFFEDF2F8),
    navBarBackground: Color(0xFFFFFFFF),
    textPrimary: Color(0xFF0A1522),
    textSecondary: Color(0xFF44566B),
    textInactive: Color(0xFF5B6A7E),
    textSubtle: Color(0x990A1522),
    divider: Color(0xFFD9E2EC),
    accent: Color(0xFF0E8A04),
    lightningBlue: Color(0xFF1565C0),
    sell: Color(0xFFA8620A),
    danger: Color(0xFFC62828),
    info: Color(0xFF1565C0),
    purple: Color(0xFF0E8A04),
    warning: Color(0xFFA8620A),
    onAccent: Color(0xFFFFFFFF),
    onDanger: Color(0xFFFFFFFF),
    success: Color(0xFF0E8A04),
    qrBackground: Color(0xFFFFFFFF),
    qrForeground: Color(0xFF000000),
    statusPendingBackground: Color(0xFFFBF0DC),
    statusPendingText: Color(0xFF8A5200),
    statusWaitingBackground: Color(0xFFE9F0F8),
    statusWaitingText: Color(0xFF44566B),
    statusActiveBackground: Color(0xFFE3F4E1),
    statusActiveText: Color(0xFF0A6B03),
    statusSuccessBackground: Color(0xFFE3F4E1),
    statusSuccessText: Color(0xFF0A6B03),
    statusDisputeBackground: Color(0xFFFBE4E4),
    statusDisputeText: Color(0xFFB71C1C),
    statusSettledBackground: Color(0xFFE9F0F8),
    statusSettledText: Color(0xFF1565C0),
    statusInactiveBackground: Color(0xFFEDF2F8),
    statusInactiveText: Color(0xFF5B6A7E),
    createdByYouChip: Color(0xFFDDF2DA),
    takenByYouChip: Color(0xFFDCE8F6),
    premiumPositiveChip: Color(0xFFDDF2DA),
    premiumNegativeChip: Color(0xFFFBEBD5),
    subtleFillBackground: Color(0xFFE3EBF3),
    subtleBorder: Color(0xFFC3CFDD),
  );

  /// Deep OLED dark palette. Strictly monochrome: pure black surfaces, pure
  /// white text and accents, and neutral grey for secondary emphasis.
  /// Dark palette — the Zingo identity: deep navy surfaces with an emerald
  /// accent.
  ///
  /// The canvas is the near-black navy `#060A12`, cards are the darker blue
  /// `#031124` lifted off it by a hairline border, the accent is the emerald
  /// `#149D05`, and the type is a high-contrast off-white with the blue-grey
  /// `#9FB0C6` for secondary information. Semantic pairs (status chips, sell
  /// lane, danger) keep their own hue inside that palette so a coloured state
  /// still reads as itself.
  static const AppColors dark = AppColors(
    scaffoldBackground: Color(0xFF060A12),
    cardBackground: Color(0xFF031124),
    inputBackground: Color(0xFF0A1626),
    navBarBackground: Color(0xFF040C16),
    textPrimary: Color(0xFFF2F6FB),
    textSecondary: Color(0xFF9FB0C6),
    textInactive: Color(0xFF71829A),
    textSubtle: Color(0xB3F2F6FB),
    divider: Color(0xFF14263C),
    accent: Color(0xFF149D05),
    lightningBlue: Color(0xFF4D9BF0),
    sell: Color(0xFFE0A45C),
    danger: Color(0xFFE5484D),
    info: Color(0xFF4D9BF0),
    purple: Color(0xFF149D05),
    warning: Color(0xFFE0A45C),
    onAccent: Color(0xFF04120A),
    onDanger: Color(0xFFFFFFFF),
    success: Color(0xFF149D05),
    qrBackground: Color(0xFFFFFFFF),
    qrForeground: Color(0xFF000000),
    statusPendingBackground: Color(0xFF2A2213),
    statusPendingText: Color(0xFFE0A45C),
    statusWaitingBackground: Color(0xFF16223A),
    statusWaitingText: Color(0xFF9FB0C6),
    statusActiveBackground: Color(0xFF102B23),
    statusActiveText: Color(0xFF35C46A),
    statusSuccessBackground: Color(0xFF102B1E),
    statusSuccessText: Color(0xFF149D05),
    statusDisputeBackground: Color(0xFF33161A),
    statusDisputeText: Color(0xFFE5484D),
    statusSettledBackground: Color(0xFF16223A),
    statusSettledText: Color(0xFF4D9BF0),
    statusInactiveBackground: Color(0xFF101B2C),
    statusInactiveText: Color(0xFF71829A),
    createdByYouChip: Color(0xFF149D05),
    takenByYouChip: Color(0xFF4D9BF0),
    premiumPositiveChip: Color(0xFF149D05),
    premiumNegativeChip: Color(0xFFE0A45C),
    subtleFillBackground: Color(0xFF16202B),
    subtleBorder: Color(0xFF22364F),
  );

  /// Bitcoin Mode palette.
  ///
  /// The vivid "Bitcoin" identity from the Satonero artwork.
  ///
  /// The canvas is the artwork's intense orange (`#F7931A`), the cards are
  /// its coin gold (`#FFC93D`), the fields are pale gold (`#FFF3D6`), and the
  /// type is the near-black ink (`#1A1000`) used throughout the artwork — the
  /// same black-on-orange contrast as the Bitcoin mark itself. Everything
  /// sits on opaque surfaces and every text pair clears WCAG AA (>= 4.5:1,
  /// focus borders >= 3:1). QR tokens stay pure white/black so codes remain
  /// scannable.
  static const AppColors bitcoin = AppColors(
    // Transparent scaffold: the BitcoinBackdrop paints the OLED black and the
    // artwork behind every screen.
    scaffoldBackground: Color(0x00000000),
    cardBackground: Color(0xFF14110C),
    inputBackground: Color(0xFF1C180F),
    navBarBackground: Color(0xFF0A0A0A),
    textPrimary: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFEAD8BC),
    textInactive: Color(0xFFA6906E),
    textSubtle: Color(0x99FFFFFF),
    divider: Color(0xFF3A2A14),
    accent: Color(0xFFF7931A),
    accentTextOverride: Color(0xFFFFB257),
    lightningBlue: Color(0xFFFFC93D),
    sell: Color(0xFFF2C230),
    onSellOverride: Color(0xFF1A1000),
    sellTextOverride: Color(0xFFF2C230),
    hintTextOverride: Color(0xFFB39A78),
    appBarBackground: Color(0xFF0A0A0A),
    appBarForeground: Color(0xFFFFD24A),
    danger: Color(0xFFFF6B5E),
    info: Color(0xFFFFE0B8),
    purple: Color(0xFFF7931A),
    warning: Color(0xFFFFB257),
    onAccent: Color(0xFF1A1000),
    onDanger: Color(0xFF2A0704),
    success: Color(0xFFFFCB3D),
    qrBackground: Color(0xFFFFFFFF),
    qrForeground: Color(0xFF000000),
    statusPendingBackground: Color(0xFF1C180F),
    statusPendingText: Color(0xFFFFE0B8),
    statusWaitingBackground: Color(0xFF1C180F),
    statusWaitingText: Color(0xFFEAD8BC),
    statusActiveBackground: Color(0xFFF7931A),
    statusActiveText: Color(0xFF1A1000),
    statusSuccessBackground: Color(0xFFF2C230),
    statusSuccessText: Color(0xFF1A1000),
    statusDisputeBackground: Color(0xFFC74A02),
    statusDisputeText: Color(0xFFFFFFFF),
    statusSettledBackground: Color(0xFFFFCB3D),
    statusSettledText: Color(0xFF1A1000),
    statusInactiveBackground: Color(0xFF241E14),
    statusInactiveText: Color(0xFFA6906E),
    createdByYouChip: Color(0xFFC2410C),
    takenByYouChip: Color(0xFF4A3418),
    premiumPositiveChip: Color(0xFFB45309),
    premiumNegativeChip: Color(0xFF9A3412),
    subtleFillBackground: Color(0xFF1C180F),
    subtleBorder: Color(0xFF3A2A14),
  );

  /// Zingo palette.
  ///
  /// The fourth, self-contained identity: a deep navy canvas and cards with an
  /// emerald accent, dark ink on the accent, off-white type and blue-grey
  /// secondary information. Every colour here is its own value — nothing in
  /// this palette is read by, or feeds, the light, dark or Bitcoin palettes.
  static const AppColors zingo = AppColors(
    scaffoldBackground: Color(0xFF060A12),
    cardBackground: Color(0xFF031124),
    inputBackground: Color(0xFF0A1626),
    navBarBackground: Color(0xFF040C16),
    textPrimary: Color(0xFFF2F6FB),
    textSecondary: Color(0xFF9FB0C6),
    textInactive: Color(0xFF71829A),
    textSubtle: Color(0xB3F2F6FB),
    divider: Color(0xFF14263C),
    accent: Color(0xFF149D05),
    lightningBlue: Color(0xFF4D9BF0),
    sell: Color(0xFFE0A45C),
    danger: Color(0xFFE5484D),
    info: Color(0xFF4D9BF0),
    purple: Color(0xFF149D05),
    warning: Color(0xFFE0A45C),
    onAccent: Color(0xFF04120A),
    onDanger: Color(0xFFFFFFFF),
    success: Color(0xFF149D05),
    qrBackground: Color(0xFFFFFFFF),
    qrForeground: Color(0xFF000000),
    statusPendingBackground: Color(0xFF2A2213),
    statusPendingText: Color(0xFFE0A45C),
    statusWaitingBackground: Color(0xFF16223A),
    statusWaitingText: Color(0xFF9FB0C6),
    statusActiveBackground: Color(0xFF102B23),
    statusActiveText: Color(0xFF35C46A),
    statusSuccessBackground: Color(0xFF102B1E),
    statusSuccessText: Color(0xFF149D05),
    statusDisputeBackground: Color(0xFF33161A),
    statusDisputeText: Color(0xFFE5484D),
    statusSettledBackground: Color(0xFF16223A),
    statusSettledText: Color(0xFF4D9BF0),
    statusInactiveBackground: Color(0xFF101B2C),
    statusInactiveText: Color(0xFF71829A),
    createdByYouChip: Color(0xFF149D05),
    takenByYouChip: Color(0xFF4D9BF0),
    premiumPositiveChip: Color(0xFF149D05),
    premiumNegativeChip: Color(0xFFE0A45C),
    subtleFillBackground: Color(0xFF16202B),
    subtleBorder: Color(0xFF22364F),
  );

  @override
  AppColors copyWith({
    Color? scaffoldBackground,
    Color? cardBackground,
    Color? inputBackground,
    Color? navBarBackground,
    Color? textPrimary,
    Color? textSecondary,
    Color? textInactive,
    Color? textSubtle,
    Color? divider,
    Color? accent,
    Color? lightningBlue,
    Color? sell,
    Color? danger,
    Color? info,
    Color? purple,
    Color? warning,
    Color? onAccent,
    Color? onDanger,
    Color? success,
    Color? qrBackground,
    Color? qrForeground,
    Color? statusPendingBackground,
    Color? statusPendingText,
    Color? statusWaitingBackground,
    Color? statusWaitingText,
    Color? statusActiveBackground,
    Color? statusActiveText,
    Color? statusSuccessBackground,
    Color? statusSuccessText,
    Color? statusDisputeBackground,
    Color? statusDisputeText,
    Color? statusSettledBackground,
    Color? statusSettledText,
    Color? statusInactiveBackground,
    Color? statusInactiveText,
    Color? createdByYouChip,
    Color? takenByYouChip,
    Color? premiumPositiveChip,
    Color? premiumNegativeChip,
    Color? subtleFillBackground,
    Color? subtleBorder,
    Color? accentTextOverride,
    Color? onSellOverride,
    Color? hintTextOverride,
    Color? appBarBackground,
    Color? appBarForeground,
    Color? sellTextOverride,
  }) {
    return AppColors(
      scaffoldBackground: scaffoldBackground ?? this.scaffoldBackground,
      cardBackground: cardBackground ?? this.cardBackground,
      inputBackground: inputBackground ?? this.inputBackground,
      navBarBackground: navBarBackground ?? this.navBarBackground,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textInactive: textInactive ?? this.textInactive,
      textSubtle: textSubtle ?? this.textSubtle,
      divider: divider ?? this.divider,
      accent: accent ?? this.accent,
      lightningBlue: lightningBlue ?? this.lightningBlue,
      sell: sell ?? this.sell,
      danger: danger ?? this.danger,
      info: info ?? this.info,
      purple: purple ?? this.purple,
      warning: warning ?? this.warning,
      onAccent: onAccent ?? this.onAccent,
      onDanger: onDanger ?? this.onDanger,
      success: success ?? this.success,
      qrBackground: qrBackground ?? this.qrBackground,
      qrForeground: qrForeground ?? this.qrForeground,
      statusPendingBackground:
          statusPendingBackground ?? this.statusPendingBackground,
      statusPendingText: statusPendingText ?? this.statusPendingText,
      statusWaitingBackground:
          statusWaitingBackground ?? this.statusWaitingBackground,
      statusWaitingText: statusWaitingText ?? this.statusWaitingText,
      statusActiveBackground:
          statusActiveBackground ?? this.statusActiveBackground,
      statusActiveText: statusActiveText ?? this.statusActiveText,
      statusSuccessBackground:
          statusSuccessBackground ?? this.statusSuccessBackground,
      statusSuccessText: statusSuccessText ?? this.statusSuccessText,
      statusDisputeBackground:
          statusDisputeBackground ?? this.statusDisputeBackground,
      statusDisputeText: statusDisputeText ?? this.statusDisputeText,
      statusSettledBackground:
          statusSettledBackground ?? this.statusSettledBackground,
      statusSettledText: statusSettledText ?? this.statusSettledText,
      statusInactiveBackground:
          statusInactiveBackground ?? this.statusInactiveBackground,
      statusInactiveText: statusInactiveText ?? this.statusInactiveText,
      createdByYouChip: createdByYouChip ?? this.createdByYouChip,
      takenByYouChip: takenByYouChip ?? this.takenByYouChip,
      premiumPositiveChip: premiumPositiveChip ?? this.premiumPositiveChip,
      premiumNegativeChip: premiumNegativeChip ?? this.premiumNegativeChip,
      subtleFillBackground:
          subtleFillBackground ?? this.subtleFillBackground,
      subtleBorder: subtleBorder ?? this.subtleBorder,
      accentTextOverride: accentTextOverride ?? this.accentTextOverride,
      onSellOverride: onSellOverride ?? this.onSellOverride,
      hintTextOverride: hintTextOverride ?? this.hintTextOverride,
      appBarBackground: appBarBackground ?? this.appBarBackground,
      appBarForeground: appBarForeground ?? this.appBarForeground,
      sellTextOverride: sellTextOverride ?? this.sellTextOverride,
    );
  }

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      scaffoldBackground:
          Color.lerp(scaffoldBackground, other.scaffoldBackground, t)!,
      cardBackground: Color.lerp(cardBackground, other.cardBackground, t)!,
      inputBackground: Color.lerp(inputBackground, other.inputBackground, t)!,
      navBarBackground:
          Color.lerp(navBarBackground, other.navBarBackground, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textInactive: Color.lerp(textInactive, other.textInactive, t)!,
      textSubtle: Color.lerp(textSubtle, other.textSubtle, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      lightningBlue: Color.lerp(lightningBlue, other.lightningBlue, t)!,
      sell: Color.lerp(sell, other.sell, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      info: Color.lerp(info, other.info, t)!,
      purple: Color.lerp(purple, other.purple, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      onDanger: Color.lerp(onDanger, other.onDanger, t)!,
      success: Color.lerp(success, other.success, t)!,
      qrBackground: Color.lerp(qrBackground, other.qrBackground, t)!,
      qrForeground: Color.lerp(qrForeground, other.qrForeground, t)!,
      statusPendingBackground: Color.lerp(
          statusPendingBackground, other.statusPendingBackground, t)!,
      statusPendingText:
          Color.lerp(statusPendingText, other.statusPendingText, t)!,
      statusWaitingBackground: Color.lerp(
          statusWaitingBackground, other.statusWaitingBackground, t)!,
      statusWaitingText:
          Color.lerp(statusWaitingText, other.statusWaitingText, t)!,
      statusActiveBackground:
          Color.lerp(statusActiveBackground, other.statusActiveBackground, t)!,
      statusActiveText:
          Color.lerp(statusActiveText, other.statusActiveText, t)!,
      statusSuccessBackground: Color.lerp(
          statusSuccessBackground, other.statusSuccessBackground, t)!,
      statusSuccessText:
          Color.lerp(statusSuccessText, other.statusSuccessText, t)!,
      statusDisputeBackground: Color.lerp(
          statusDisputeBackground, other.statusDisputeBackground, t)!,
      statusDisputeText:
          Color.lerp(statusDisputeText, other.statusDisputeText, t)!,
      statusSettledBackground: Color.lerp(
          statusSettledBackground, other.statusSettledBackground, t)!,
      statusSettledText:
          Color.lerp(statusSettledText, other.statusSettledText, t)!,
      statusInactiveBackground: Color.lerp(
          statusInactiveBackground, other.statusInactiveBackground, t)!,
      statusInactiveText:
          Color.lerp(statusInactiveText, other.statusInactiveText, t)!,
      createdByYouChip:
          Color.lerp(createdByYouChip, other.createdByYouChip, t)!,
      takenByYouChip: Color.lerp(takenByYouChip, other.takenByYouChip, t)!,
      premiumPositiveChip:
          Color.lerp(premiumPositiveChip, other.premiumPositiveChip, t)!,
      premiumNegativeChip:
          Color.lerp(premiumNegativeChip, other.premiumNegativeChip, t)!,
      subtleFillBackground:
          Color.lerp(subtleFillBackground, other.subtleFillBackground, t)!,
      subtleBorder: Color.lerp(subtleBorder, other.subtleBorder, t)!,
      // Lerp the resolved colours and store them as overrides, so a
      // mid-animation palette blends towards the other theme's readable
      // accent instead of snapping back to the fill accent.
      accentTextOverride:
          Color.lerp(accentText, other.accentText, t)!,
      onSellOverride: Color.lerp(onSell, other.onSell, t)!,
      hintTextOverride: Color.lerp(hintText, other.hintText, t)!,
      appBarBackground:
          Color.lerp(appBarBackground, other.appBarBackground, t),
      appBarForeground:
          Color.lerp(appBarForeground, other.appBarForeground, t),
      sellTextOverride: Color.lerp(sellText, other.sellText, t),
    );
  }
}

class AppTheme {
  // Brand accents — monochrome (Zen identity): white in dark, black in light.
  /// Primary accent. Legacy alias kept for compatibility; resolves to white so
  /// no coloured tone ever renders.
  static const Color bitcoinOrange = Color(0xFFFFFFFF);

  /// Legacy alias of [bitcoinOrange]; kept so existing references stay valid
  /// without a mechanical rename while still resolving to a monochrome accent.
  static const Color satoneroOrange = bitcoinOrange;

  /// Legacy Lightning accent, unified with the monochrome accent.
  static const Color lightningBlue = Color(0xFFFFFFFF);

  // Original colors (dark palette)
  static const Color grey = Color(0xFFCCCCCC);
  static const Color grey2 = Color(0xFF92949A);

  /// Destructive-action accent (monochrome).
  static const Color red1 = Color(0xFFFFFFFF);

  // Colors for backgrounds — Zingo navy surfaces.
  static const Color dark1 = Color(0xFF0C1A2C);
  static const Color dark2 = Color(0xFF16202B);
  static const Color cream1 = Color(0xFFFFFFFF);

  // New colors

  // Colors for backgrounds
  static const Color backgroundDark = Color(0xFF000000); // OLED main background
  static const Color backgroundCard = Color(0xFF0A0A0A);
  static const Color backgroundInput = Color(0xFF141414);
  static const Color backgroundInactive = Color(0xFF2A2A2A);
  static const Color backgroundNavBar = Color(0xFF000000);

  // Colors for text
  static const Color textPrimary = Colors.white;
  static const Color textSecondary = Color(0xFFCCCCCC);
  static const Color textInactive = Color(0xFF8A8D98);
  static const Color textSubtle = Colors.white60;

  // Colors for actions
  static const Color buyColor = satoneroOrange;
  static const Color sellColor = Color(0xFFFFFFFF);
  static const Color activeColor = satoneroOrange;

  /// Accent for buttons and decorative elements (monochrome).
  static const Color purpleButton = Color(0xFFFFFFFF);

  // Colors for states
  static const Color statusSuccess = satoneroOrange;

  /// Accent for error states, validation failures, and error notifications.
  static const Color statusError = Color(0xFFFFFFFF);

  static const Color statusActive = satoneroOrange;
  static const Color statusInfo = Color(0xFFFFFFFF);

  // Colors for role chips (monochrome).
  static const Color createdByYouChip = Color(0xFFFFFFFF);
  static const Color takenByYouChip = Color(0xFFFFFFFF);
  static const Color premiumPositiveChip = Color(0xFFFFFFFF);
  static const Color premiumNegativeChip = Color(0xFFFFFFFF);

  // Colors for status chips (monochrome).
  static const Color statusPendingBackground = Color(0xFF1A1A1A);
  static const Color statusPendingText = Color(0xFFFFFFFF);
  static const Color statusWaitingBackground = Color(0xFF1A1A1A);
  static const Color statusWaitingText = Color(0xFFCCCCCC);
  static const Color statusActiveBackground = Color(0xFF1A1A1A);
  static const Color statusActiveText = Color(0xFFFFFFFF);
  static const Color statusSuccessBackground = Color(0xFF1A1A1A);
  static const Color statusSuccessText = Color(0xFFFFFFFF);
  static const Color statusDisputeBackground = Color(0xFF1A1A1A);
  static const Color statusDisputeText = Color(0xFFFFFFFF);
  static const Color statusSettledBackground = Color(0xFF1A1A1A);
  static const Color statusSettledText = Color(0xFFFFFFFF);
  static const Color statusInactiveBackground = Color(0xFF1A1A1A);
  static const Color statusInactiveText = Color(0xFF8A8D98);

  // Text colors
  static const Color secondaryText = Color(0xFFBDBDBD); // Colors.grey.shade400

  // Padding  and margin constants
  static const EdgeInsets smallPadding = EdgeInsets.all(8.0);
  static const EdgeInsets mediumPadding =
      EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0);
  static const EdgeInsets largePadding = EdgeInsets.all(24.0);

  static const EdgeInsets smallMargin = EdgeInsets.all(4.0);
  static const EdgeInsets mediumMargin =
      EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0);
  static const EdgeInsets largeMargin = EdgeInsets.all(20.0);

  /// Built once: `ThemeData` is immutable and this is read on every rebuild
  /// of the root `MaterialApp`, the drawer and the reactive buttons. A getter
  /// rebuilt the whole theme (plus ~20 `GoogleFonts` descriptors) per access.
  static final ThemeData darkTheme = _buildDarkTheme();
  static final ThemeData lightTheme = _buildLightTheme();

  /// Bitcoin Mode theme. Built once like the other two; `brightness` stays
  /// [Brightness.light] because the surfaces are warm and light, so text and
  /// icons resolve dark against them. The orange identity comes from
  /// [AppColors.bitcoin] rather than a brightness flip.
  static final ThemeData bitcoinTheme = _buildBitcoinTheme();

  /// Zingo theme. A fully separate [ThemeData] with its own palette and its own
  /// component styles, so choosing Zingo changes nothing about Light, Dark or
  /// Bitcoin Mode and vice versa.
  static final ThemeData zingoTheme = _buildZingoTheme();

  /// Backward-compatible alias: the app's default (dark) theme.
  static final ThemeData theme = darkTheme;

  /// Resolves the semantic palette for the active theme. Falls back to the
  /// dark tokens when the extension is absent (e.g. in a bare test harness).
  static AppColors colors(BuildContext context) =>
      Theme.of(context).extension<AppColors>() ?? AppColors.dark;

  static ThemeData _buildDarkTheme() {
    return _buildThemeData(
      brightness: Brightness.dark,
      colors: AppColors.dark,
      systemOverlayStyle: SystemUiOverlayStyle.light,
    );
  }

  static ThemeData _buildLightTheme() {
    // Light carries the same Zingo component identity as Dark (pill buttons,
    // filled rounded inputs, 20px cards, the same type scale); only the palette
    // is the light one.
    return _buildZingoStyleTheme(
      colors: AppColors.light,
      brightness: Brightness.light,
      systemOverlayStyle: SystemUiOverlayStyle.dark,
    );
  }

  static ThemeData _buildBitcoinTheme() {
    return _buildThemeData(
      brightness: Brightness.dark,
      colors: AppColors.bitcoin,
      systemOverlayStyle: SystemUiOverlayStyle.light,
      colorSchemeOverride: _buildBitcoinColorScheme(),
    );
  }

  /// Warm [ColorScheme] for Bitcoin Mode.
  ///
  /// The shared builder hardcodes neutral greys, so the orange/gold scheme is
  /// supplied instead. No widget branches on `Theme.brightness`, so the
  /// light and dark palettes keep rendering exactly as before.
  static ColorScheme _buildBitcoinColorScheme() {
    const bitcoin = AppColors.bitcoin;
    return ColorScheme.dark(
      primary: bitcoin.accent,
      onPrimary: bitcoin.onAccent,
      primaryContainer: const Color(0xFF2A1C0A),
      onPrimaryContainer: const Color(0xFFFFD9A8),
      secondary: bitcoin.sell,
      onSecondary: bitcoin.onSell,
      secondaryContainer: const Color(0xFF2A1C0A),
      onSecondaryContainer: const Color(0xFFFFE9C2),
      tertiary: bitcoin.textSecondary,
      onTertiary: const Color(0xFF1A1000),
      tertiaryContainer: const Color(0xFF1C180F),
      onTertiaryContainer: const Color(0xFFFFFFFF),
      error: bitcoin.danger,
      onError: bitcoin.onDanger,
      errorContainer: const Color(0xFF3A1512),
      onErrorContainer: const Color(0xFFFFD9D4),
      surface: const Color(0xFF0A0A0A),
      onSurface: bitcoin.textPrimary,
      outline: const Color(0xFF5A3F22),
      outlineVariant: const Color(0xFF3A2A14),
      inversePrimary: const Color(0xFF1A1000),
      inverseSurface: const Color(0xFFFFD9A8),
      onInverseSurface: const Color(0xFF1A1000),
      surfaceTint: Colors.transparent,
    );
  }

  /// Zingo theme — built entirely from its own palette and its own component
  /// styles rather than the shared builder.
  ///
  /// That isolation is the point: selecting Zingo cannot reach Light, Dark or
  /// Bitcoin Mode, and restyling any of those cannot reach Zingo. The four
  /// themes meet only at the `AppColors` interface the widgets already read.
  static ThemeData _buildZingoTheme() => _buildZingoStyleTheme(
        colors: AppColors.zingo,
        brightness: Brightness.dark,
        systemOverlayStyle: SystemUiOverlayStyle.light,
      );

  /// The Zingo component system: pill buttons with the ink on the emerald fill,
  /// filled rounded inputs with a green focus ring, 20px cards, navy chips,
  /// menus, snackbars and sheets, the emerald selection and progress colours
  /// and the pill-navigation styling. Shared by the Zingo theme and by the
  /// light theme, which uses the same components on its light palette.
  static ThemeData _buildZingoStyleTheme({
    required AppColors colors,
    required Brightness brightness,
    required SystemUiOverlayStyle systemOverlayStyle,
  }) {
    return ThemeData(
      brightness: brightness,
      extensions: [colors],
      colorScheme: _buildZingoColorScheme(colors, brightness),
      scaffoldBackgroundColor: colors.scaffoldBackground,
      canvasColor: colors.cardBackground,
      primaryColor: colors.accent,
      dividerColor: colors.divider,
      hoverColor: colors.subtleFillBackground,
      splashColor: colors.accent.withValues(alpha: 0.10),
      highlightColor: colors.accent.withValues(alpha: 0.05),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: colors.accent,
        selectionColor: colors.accent.withValues(alpha: 0.32),
        selectionHandleColor: colors.accent,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        systemOverlayStyle: systemOverlayStyle,
        iconTheme: IconThemeData(color: colors.appBarInk),
        titleTextStyle: GoogleFonts.robotoCondensed(
          fontWeight: FontWeight.w700,
          fontSize: 20.0,
          letterSpacing: 0.2,
          color: colors.appBarInk,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.cardBackground,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: GoogleFonts.robotoCondensed(
          fontWeight: FontWeight.w700,
          fontSize: 20.0,
          color: colors.textPrimary,
        ),
        contentTextStyle: GoogleFonts.robotoCondensed(
          fontWeight: FontWeight.w400,
          fontSize: 15.0,
          color: colors.textSecondary,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: colors.divider),
        ),
      ),
      textTheme: _buildZingoTypography(colors.textPrimary),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          foregroundColor: colors.onAccent,
          backgroundColor: colors.accent,
          disabledBackgroundColor: colors.subtleFillBackground,
          disabledForegroundColor: colors.textInactive,
          elevation: 0,
          textStyle: GoogleFonts.robotoCondensed(
            fontWeight: FontWeight.w600,
            fontSize: 15.0,
            letterSpacing: 0.2,
          ),
          padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 26),
          fixedSize: const Size.fromHeight(52),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const StadiumBorder(),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: colors.accentText,
          disabledForegroundColor: colors.textInactive,
          textStyle: GoogleFonts.robotoCondensed(
            fontWeight: FontWeight.w600,
            fontSize: 15.0,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.textPrimary,
          disabledForegroundColor: colors.textInactive,
          side: BorderSide(color: colors.subtleBorder),
          textStyle: GoogleFonts.robotoCondensed(
            fontWeight: FontWeight.w600,
            fontSize: 15.0,
          ),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 26),
          fixedSize: const Size.fromHeight(48),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.inputBackground,
        labelStyle: TextStyle(color: colors.textSecondary),
        floatingLabelStyle: TextStyle(color: colors.accentText),
        hintStyle: TextStyle(color: colors.hintText),
        prefixIconColor: colors.textInactive,
        suffixIconColor: colors.textInactive,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.divider),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.divider),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.accentText, width: 1.4),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.danger),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.danger, width: 1.4),
        ),
      ),
      cardTheme: CardThemeData(
        color: colors.cardBackground,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: colors.divider),
        ),
      ),
      iconTheme: IconThemeData(
        color: colors.textPrimary,
        size: 24.0,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: colors.textInactive,
        titleTextStyle: TextStyle(
          color: colors.textPrimary,
          fontWeight: FontWeight.w500,
          fontSize: 15.0,
          fontFamily: GoogleFonts.robotoCondensed().fontFamily,
        ),
        subtitleTextStyle: TextStyle(
          color: colors.textSecondary,
          fontSize: 13.0,
          fontFamily: GoogleFonts.robotoCondensed().fontFamily,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colors.divider,
        thickness: 1,
        space: 1,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colors.inputBackground,
        contentTextStyle: TextStyle(
          color: colors.textPrimary,
          fontSize: 14.0,
          fontFamily: GoogleFonts.robotoCondensed().fontFamily,
        ),
        actionTextColor: colors.accentText,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        elevation: 0,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colors.inputBackground,
        surfaceTintColor: Colors.transparent,
        textStyle: TextStyle(
          color: colors.textPrimary,
          fontSize: 14.0,
          fontFamily: GoogleFonts.robotoCondensed().fontFamily,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.divider),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: colors.subtleFillBackground,
        side: BorderSide(color: colors.divider),
        labelStyle: TextStyle(
          color: colors.textSecondary,
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          fontFamily: GoogleFonts.robotoCondensed().fontFamily,
        ),
        shape: const StadiumBorder(),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colors.cardBackground,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: colors.cardBackground,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colors.accent,
        foregroundColor: colors.onAccent,
        elevation: 0,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.selected)) {
            return colors.onAccent;
          }
          return colors.textInactive;
        }),
        trackColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.selected)) {
            return colors.accent;
          }
          return colors.divider;
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
            if (states.contains(WidgetState.selected)) {
              return colors.accent;
            }
            return Colors.transparent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
            if (states.contains(WidgetState.selected)) {
              return colors.onAccent;
            }
            return colors.textPrimary;
          }),
          iconColor: WidgetStateProperty.resolveWith<Color?>((states) {
            if (states.contains(WidgetState.selected)) {
              return colors.onAccent;
            }
            return colors.textSecondary;
          }),
          side: WidgetStateProperty.all(BorderSide(color: colors.divider)),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: colors.accentText,
        unselectedLabelColor: colors.textInactive,
        indicatorColor: colors.accent,
        indicatorSize: TabBarIndicatorSize.tab,
      ),
      toggleButtonsTheme: ToggleButtonsThemeData(
        selectedColor: colors.onAccent,
        fillColor: colors.accent,
        color: colors.textPrimary,
        borderColor: colors.divider,
        selectedBorderColor: colors.accent,
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.selected)) {
            return colors.accent;
          }
          return Colors.transparent;
        }),
        checkColor: WidgetStateProperty.all(colors.onAccent),
        side: BorderSide(color: colors.subtleBorder),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.selected)) {
            return colors.accent;
          }
          return colors.textInactive;
        }),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colors.accent,
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        selectedItemColor: colors.accentText,
        unselectedItemColor: colors.textInactive,
        backgroundColor: colors.navBarBackground,
        elevation: 0,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colors.navBarBackground,
        elevation: 0,
        indicatorColor: colors.subtleFillBackground,
        iconTheme: WidgetStateProperty.resolveWith<IconThemeData?>((states) {
          if (states.contains(WidgetState.selected)) {
            return IconThemeData(color: colors.accentText, size: 24);
          }
          return IconThemeData(color: colors.textInactive, size: 24);
        }),
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle?>((states) {
          return TextStyle(
            color: states.contains(WidgetState.selected)
                ? colors.accentText
                : colors.textInactive,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            fontFamily: GoogleFonts.robotoCondensed().fontFamily,
          );
        }),
      ),
    );
  }

  /// [ColorScheme] for the Zingo component theme.
  ///
  /// The dark branch is the original Zingo navy scheme. The light branch is its
  /// light twin (white surface, soft green/blue containers, a grey outline) and
  /// is what [lightTheme] uses.
  static ColorScheme _buildZingoColorScheme(
    AppColors colors,
    Brightness brightness,
  ) {
    if (brightness == Brightness.light) {
      return ColorScheme.light(
        primary: colors.accent,
        onPrimary: colors.onAccent,
        primaryContainer: const Color(0xFFDDF2DA),
        onPrimaryContainer: colors.textPrimary,
        secondary: colors.sell,
        onSecondary: colors.onSell,
        secondaryContainer: const Color(0xFFE9F0F8),
        onSecondaryContainer: colors.textPrimary,
        tertiary: colors.textSecondary,
        onTertiary: colors.cardBackground,
        tertiaryContainer: const Color(0xFFE9F0F8),
        onTertiaryContainer: colors.textPrimary,
        error: colors.danger,
        onError: colors.onDanger,
        errorContainer: const Color(0xFFFBE4E4),
        onErrorContainer: colors.textPrimary,
        surface: colors.scaffoldBackground,
        onSurface: colors.textPrimary,
        outline: const Color(0xFFB8C4D2),
        outlineVariant: colors.divider,
        inversePrimary: colors.cardBackground,
        inverseSurface: colors.textPrimary,
        onInverseSurface: colors.scaffoldBackground,
        surfaceTint: Colors.transparent,
      );
    }
    return ColorScheme.dark(
      primary: colors.accent,
      onPrimary: colors.onAccent,
      primaryContainer: const Color(0xFF0E1E33),
      onPrimaryContainer: colors.textPrimary,
      secondary: colors.sell,
      onSecondary: colors.onSell,
      secondaryContainer: const Color(0xFF16223A),
      onSecondaryContainer: colors.textPrimary,
      tertiary: colors.textSecondary,
      onTertiary: colors.cardBackground,
      tertiaryContainer: const Color(0xFF16223A),
      onTertiaryContainer: colors.textPrimary,
      error: colors.danger,
      onError: colors.onDanger,
      errorContainer: const Color(0xFF33161A),
      onErrorContainer: colors.textPrimary,
      surface: colors.scaffoldBackground,
      onSurface: colors.textPrimary,
      outline: const Color(0xFF243A55),
      outlineVariant: colors.divider,
      inversePrimary: colors.cardBackground,
      inverseSurface: colors.textPrimary,
      onInverseSurface: colors.scaffoldBackground,
      surfaceTint: Colors.transparent,
    );
  }

  /// Zingo type scale: a clear hierarchy on the off-white ink.
  static TextTheme _buildZingoTypography(Color textColor) {
    return GoogleFonts.robotoCondensedTextTheme(
      const TextTheme(
        displayLarge: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 34.0,
          letterSpacing: -0.5,
        ),
        displayMedium: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 26.0,
          letterSpacing: -0.3,
        ),
        displaySmall: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 20.0,
        ),
        headlineMedium: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 18.0,
        ),
        headlineSmall: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 15.0,
          letterSpacing: 0.2,
        ),
        titleMedium: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 16.0,
        ),
        titleLarge: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 20.0,
          letterSpacing: -0.2,
        ),
        bodyLarge: TextStyle(
          fontWeight: FontWeight.w400,
          fontSize: 16.0,
          height: 1.35,
        ),
        bodyMedium: TextStyle(
          fontWeight: FontWeight.w400,
          fontSize: 14.0,
          height: 1.35,
        ),
        bodySmall: TextStyle(
          fontWeight: FontWeight.w400,
          fontSize: 12.5,
          height: 1.3,
        ),
        labelLarge: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 14.0,
          letterSpacing: 0.2,
        ),
        labelMedium: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 12.0,
          letterSpacing: 0.3,
        ),
      ),
    ).apply(
      bodyColor: textColor,
      displayColor: textColor,
    );
  }

  static ThemeData _buildThemeData({
    required Brightness brightness,
    required AppColors colors,
    required SystemUiOverlayStyle systemOverlayStyle,
    ColorScheme? colorSchemeOverride,
  }) {
    final isDark = brightness == Brightness.dark;
    return ThemeData(
      brightness: brightness,
      extensions: [colors],
      hoverColor: isDark ? dark1 : Colors.black12,
      primaryColor: colors.accent,
      colorScheme: colorSchemeOverride ??
          _buildColorScheme(brightness: brightness, colors: colors),
      scaffoldBackgroundColor: colors.scaffoldBackground,
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        systemOverlayStyle: systemOverlayStyle,
        iconTheme: IconThemeData(color: colors.appBarInk),
        titleTextStyle: GoogleFonts.robotoCondensed(
          fontWeight: FontWeight.w700,
          fontSize: 20.0,
          letterSpacing: 0.2,
          color: colors.appBarInk,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.cardBackground,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: GoogleFonts.robotoCondensed(
          fontWeight: FontWeight.w700,
          fontSize: 20.0,
          color: colors.textPrimary,
        ),
        contentTextStyle: GoogleFonts.robotoCondensed(
          fontWeight: FontWeight.w400,
          fontSize: 15.0,
          color: colors.textSecondary,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: colors.divider),
        ),
      ),
      textTheme: _buildTextTheme(colors.textPrimary),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          foregroundColor: colors.onAccent,
          backgroundColor: colors.accent,
          disabledBackgroundColor: colors.subtleFillBackground,
          disabledForegroundColor: colors.textInactive,
          elevation: 0,
          textStyle: GoogleFonts.robotoCondensed(
            fontWeight: FontWeight.w600,
            fontSize: 15.0,
            letterSpacing: 0.2,
          ),
          padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 26),
          fixedSize: const Size.fromHeight(52),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const StadiumBorder(),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: colors.accentText,
          disabledForegroundColor: colors.textInactive,
          textStyle: GoogleFonts.robotoCondensed(
            fontWeight: FontWeight.w600,
            fontSize: 15.0,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.textPrimary,
          disabledForegroundColor: colors.textInactive,
          side: BorderSide(color: colors.subtleBorder),
          textStyle: GoogleFonts.robotoCondensed(
            fontWeight: FontWeight.w600,
            fontSize: 15.0,
          ),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 26),
          fixedSize: const Size.fromHeight(48),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.inputBackground,
        labelStyle: TextStyle(color: colors.textSecondary),
        floatingLabelStyle: TextStyle(color: colors.accentText),
        hintStyle: TextStyle(color: colors.hintText),
        prefixIconColor: colors.textInactive,
        suffixIconColor: colors.textInactive,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.divider),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.divider),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.accentText, width: 1.4),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.danger),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.danger, width: 1.4),
        ),
      ),
      // Only Bitcoin Mode sets an accentText override; every other palette
      // keeps Flutter's default selection colours untouched.
      textSelectionTheme: (colors.accentTextOverride == null && !isDark)
          ? null
          : TextSelectionThemeData(
              cursorColor: colors.accentText,
              selectionColor: colors.accentText.withValues(alpha: 0.32),
              selectionHandleColor: colors.accentText,
            ),
      cardTheme: CardThemeData(
        color: colors.cardBackground,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: colors.divider),
        ),
      ),
      iconTheme: IconThemeData(
        color: colors.textPrimary,
        size: 24.0,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: colors.textInactive,
        titleTextStyle: TextStyle(
          color: colors.textPrimary,
          fontWeight: FontWeight.w500,
          fontSize: 15.0,
          fontFamily: GoogleFonts.robotoCondensed().fontFamily,
        ),
        subtitleTextStyle: TextStyle(
          color: colors.textSecondary,
          fontSize: 13.0,
          fontFamily: GoogleFonts.robotoCondensed().fontFamily,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      dividerColor: colors.divider,
      dividerTheme: DividerThemeData(
        color: colors.divider,
        thickness: 1,
        space: 1,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: const Color(0xFF0B1A2E),
        contentTextStyle: TextStyle(
          color: colors.textPrimary,
          fontSize: 14.0,
          fontFamily: GoogleFonts.robotoCondensed().fontFamily,
        ),
        actionTextColor: colors.accentText,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        elevation: 0,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: const Color(0xFF0B1A2E),
        surfaceTintColor: Colors.transparent,
        textStyle: TextStyle(
          color: colors.textPrimary,
          fontSize: 14.0,
          fontFamily: GoogleFonts.robotoCondensed().fontFamily,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.divider),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: const Color(0xFF0E1E33),
        side: BorderSide(color: colors.divider),
        labelStyle: TextStyle(
          color: colors.textSecondary,
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          fontFamily: GoogleFonts.robotoCondensed().fontFamily,
        ),
        shape: const StadiumBorder(),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: const Color(0xFF071A2E),
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: const Color(0xFF071A2E),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colors.accent,
        foregroundColor: colors.onAccent,
        elevation: 0,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.selected)) {
            return colors.onAccent;
          }
          return colors.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.selected)) {
            return colors.accent;
          }
          return colors.divider;
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
            if (states.contains(WidgetState.selected)) {
              return colors.accent;
            }
            return Colors.transparent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
            if (states.contains(WidgetState.selected)) {
              return colors.onAccent;
            }
            return colors.textPrimary;
          }),
          iconColor: WidgetStateProperty.resolveWith<Color?>((states) {
            if (states.contains(WidgetState.selected)) {
              return colors.onAccent;
            }
            return colors.textPrimary;
          }),
          side: WidgetStateProperty.all(BorderSide(color: colors.divider)),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: colors.accentText,
        unselectedLabelColor: colors.textInactive,
        indicatorColor: colors.accent,
        indicatorSize: TabBarIndicatorSize.tab,
      ),
      toggleButtonsTheme: ToggleButtonsThemeData(
        selectedColor: colors.onAccent,
        fillColor: colors.accent,
        color: colors.textPrimary,
        borderColor: colors.divider,
        selectedBorderColor: colors.accent,
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.selected)) {
            return colors.accent;
          }
          return Colors.transparent;
        }),
        checkColor: WidgetStateProperty.all(colors.onAccent),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.selected)) {
            return colors.accent;
          }
          return colors.textInactive;
        }),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colors.accent,
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        selectedItemColor: colors.accentText,
        unselectedItemColor: colors.textInactive,
        backgroundColor: colors.navBarBackground,
        elevation: 0,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colors.navBarBackground,
        elevation: 0,
        indicatorColor: colors.subtleFillBackground,
        iconTheme: WidgetStateProperty.resolveWith<IconThemeData?>((states) {
          if (states.contains(WidgetState.selected)) {
            return IconThemeData(color: colors.accentText, size: 24);
          }
          return IconThemeData(color: colors.textInactive, size: 24);
        }),
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle?>((states) {
          return TextStyle(
            color: states.contains(WidgetState.selected)
                ? colors.accentText
                : colors.textInactive,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            fontFamily: GoogleFonts.robotoCondensed().fontFamily,
          );
        }),
      ),
    );
  }

  /// Builds an explicit, fully monochrome [ColorScheme].
  ///
  /// Every hue is eliminated: `primary`/`secondary` resolve to the pure accent
  /// (white on dark, black on light), `tertiary` and the container surfaces to
  /// neutral greys, and `error` to the same accent so no semantic state can
  /// reintroduce a coloured tone. `surfaceTint` is transparent so cards stay
  /// pure black (dark) / pure white (light).
  static ColorScheme _buildColorScheme({
    required Brightness brightness,
    required AppColors colors,
  }) {
    if (brightness == Brightness.dark) {
      return ColorScheme.dark(
        primary: colors.accent,
        onPrimary: colors.onAccent,
        primaryContainer: const Color(0xFF0E1E33),
        onPrimaryContainer: const Color(0xFFF2F6FB),
        secondary: colors.accent,
        onSecondary: colors.onAccent,
        secondaryContainer: const Color(0xFF0E1E33),
        onSecondaryContainer: const Color(0xFFF2F6FB),
        tertiary: colors.textSecondary,
        onTertiary: const Color(0xFF04120A),
        tertiaryContainer: const Color(0xFF16223A),
        onTertiaryContainer: const Color(0xFFF2F6FB),
        error: colors.danger,
        onError: colors.onDanger,
        errorContainer: const Color(0xFF33161A),
        onErrorContainer: const Color(0xFFF2F6FB),
        surface: colors.scaffoldBackground,
        onSurface: colors.textPrimary,
        outline: const Color(0xFF243A55),
        outlineVariant: const Color(0xFF14263C),
        inversePrimary: const Color(0xFF04120A),
        inverseSurface: const Color(0xFFF2F6FB),
        onInverseSurface: const Color(0xFF060A12),
        surfaceTint: Colors.transparent,
      );
    }
    return ColorScheme.light(
      primary: colors.accent,
      onPrimary: colors.onAccent,
      primaryContainer: const Color(0xFFF0F0F0),
      onPrimaryContainer: const Color(0xFF000000),
      secondary: colors.accent,
      onSecondary: colors.onAccent,
      secondaryContainer: const Color(0xFFF0F0F0),
      onSecondaryContainer: const Color(0xFF000000),
      tertiary: colors.textSecondary,
      onTertiary: const Color(0xFFFFFFFF),
      tertiaryContainer: const Color(0xFFF0F0F0),
      onTertiaryContainer: const Color(0xFF000000),
      error: colors.danger,
      onError: colors.onDanger,
      errorContainer: const Color(0xFFF0F0F0),
      onErrorContainer: const Color(0xFF000000),
      surface: colors.scaffoldBackground,
      onSurface: colors.textPrimary,
      outline: const Color(0xFFC0C0C0),
      outlineVariant: const Color(0xFFE5E5E5),
      inversePrimary: const Color(0xFFFFFFFF),
      inverseSurface: const Color(0xFF000000),
      onInverseSurface: const Color(0xFFFFFFFF),
      surfaceTint: Colors.transparent,
    );
  }

  static TextTheme _buildTextTheme(Color textColor) {
    return GoogleFonts.robotoCondensedTextTheme(
      const TextTheme(
        displayLarge: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 34.0,
          letterSpacing: -0.5,
        ),
        displayMedium: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 26.0,
          letterSpacing: -0.3,
        ),
        displaySmall: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 20.0,
        ),
        headlineMedium: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 18.0,
        ),
        headlineSmall: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 15.0,
          letterSpacing: 0.2,
        ),
        titleMedium: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 16.0,
        ),
        titleLarge: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 20.0,
          letterSpacing: -0.2,
        ),
        bodyLarge: TextStyle(
          fontWeight: FontWeight.w400,
          fontSize: 16.0,
          height: 1.35,
        ),
        bodyMedium: TextStyle(
          fontWeight: FontWeight.w400,
          fontSize: 14.0,
          height: 1.35,
        ),
        bodySmall: TextStyle(
          fontWeight: FontWeight.w400,
          fontSize: 12.5,
          height: 1.3,
        ),
        labelLarge: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 14.0,
          letterSpacing: 0.2,
        ),
        labelMedium: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 12.0,
          letterSpacing: 0.3,
        ),
      ),
    ).apply(
      bodyColor: textColor,
      displayColor: textColor,
    );
  }

  // helpers for shadows
  static final List<BoxShadow> cardShadow = List.unmodifiable([
    BoxShadow(
      color: Colors.black.withValues(alpha: 0.7),
      blurRadius: 15,
      offset: const Offset(0, 5),
      spreadRadius: -3,
    ),
    BoxShadow(
      color: Colors.white.withValues(alpha: 0.07),
      blurRadius: 1,
      offset: const Offset(0, -1),
      spreadRadius: 0,
    ),
  ]);

  static final List<BoxShadow> buttonShadow = List.unmodifiable([
    BoxShadow(
      color: Colors.black.withValues(alpha: 0.4),
      blurRadius: 6,
      offset: const Offset(0, 3),
      spreadRadius: -2,
    ),
  ]);
}
