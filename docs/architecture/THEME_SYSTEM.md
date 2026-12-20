# Theme System (Light / Dark / Bitcoin + OLED + Lightning identity)

**Status:** Active
**Scope:** `lib/core/app_theme.dart`, `lib/core/app.dart`, `lib/features/settings/settings.dart`

Satonero ships three full `ThemeData` instances — a deep **OLED dark** theme, a
**high-contrast light** theme, and **Bitcoin Mode** — switched through a
persisted `ThemeModePreference` (`system` / `light` / `dark` / `bitcoin`).
The visual identity is built from Bitcoin orange and Lightning electric
blue/yellow accents.

## Brand palette

| Token | Hex | Role |
|---|---|---|
| `AppTheme.bitcoinOrange` / `AppTheme.satoneroOrange` | `#F7931A` | Primary accent, buy/active states, buttons |
| `AppTheme.lightningBlue` | `#2979FF` | Lightning electric-blue accent |
| `AppTheme.lightningYellow` / `AppTheme.yellow` | `#F3CA29` | Lightning yellow accent |
| dark `scaffoldBackground` | `#000000` | Deep OLED black |
| dark `cardBackground` | `#121212` | Elevated surface |
| light `scaffoldBackground` | `#F7F7F8` | High-contrast light background |
| light `cardBackground` | `#FFFFFF` | Elevated surface |

`AppTheme.satoneroOrange` is kept as an alias of `AppTheme.bitcoinOrange` so the
existing ~100 references resolve to the Bitcoin-orange identity without a
mechanical rename.

## Architecture

### `AppTheme` (three `ThemeData` instances)

- `AppTheme.darkTheme` — OLED black scaffold, built once (`static final`).
- `AppTheme.lightTheme` — high-contrast light scaffold, built once.
- `AppTheme.bitcoinTheme` — **Bitcoin Mode**, built once: the "Bitcoin night"
  identity from the Satonero artwork. Its brightness is `Brightness.dark` and
  it supplies its own warm `ColorScheme` through the `colorSchemeOverride`
  hook on `_buildThemeData`.
  - canvas: the logo's black, warmed — scaffold `#16110B`, cards `#211809`,
    inputs `#2C1F0F`, warm-bronze hairlines `#5F462B` (~2:1, clearly visible
    where light/dark sit at ~1.3:1)
  - primary accent: the intense Bitcoin orange `#F7931A` (fills); text and
    icons use the lighter `accentText` `#FFB257`
  - secondary accent: the coin gold `#F2C230` — the SELL fill, with the
    near-black ink `#171002` as its label so BUY (orange) and SELL (gold) stay
    clearly distinguishable
  - type: pure white `textPrimary`, warm `#EBD9BF` secondary
  - every surface is fully opaque and every text pair clears WCAG AA
    (≥ 4.5:1; focus borders ≥ 3:1), and the QR tokens stay pure white/black
- `AppTheme.theme` — backward-compatible alias of `AppTheme.darkTheme`.

All three are memoized; the old test (`test/core/app_theme_test.dart`) still
asserts the shared-instance invariant via `AppTheme.theme`, and
`test/core/bitcoin_theme_test.dart` pins the Bitcoin palette, the
`copyWith` / `lerp` round-trips, the QR tokens and the untouched light/dark
values.

Flutter has only two theme slots, so `SatoneroApp` puts `bitcoinTheme` in the
`darkTheme` slot and forces `ThemeMode.dark` while the preference is
`bitcoin`; light and dark keep using the slots exactly as before.

### Widgets that read theme styles

Use the live `Theme.of(context)` for `textTheme` and the button theme styles —
never the static `AppTheme.theme` alias, which is the dark theme and would
paint dark-mode colours in Bitcoin Mode. The reactive buttons, the Take Order
close button and the drawer list tiles follow this rule.

### `AppColors` (`ThemeExtension`)

Semantic tokens live in `AppColors` with `AppColors.dark`, `AppColors.light`
and `AppColors.bitcoin` variants, registered on the themes via
`ThemeData.extensions`. A widget resolves the active palette with:

```dart
final colors = AppTheme.colors(context);
```

This is the recommended pattern for new widgets (the Cashu mint selector uses
it). The legacy `AppTheme.*` constants remain as the dark palette values and
stay correct in the default dark mode.

`subtleFillBackground` and `subtleBorder` were added for Bitcoin Mode; they
default to the exact greys the dark/light UI already hardcoded (`#303030`,
`#616161`), so the light and dark palettes are unchanged and only Bitcoin
overrides them with warm tints.

`accentText` and `onSell` are getters that fall back to `accent` / `onAccent`
when the palette sets no override, so the light and dark palettes — and every
widget that reads them — are unchanged. Use `accentText` for text and icons and
`onSell` for a label on a `sell` fill.

### `ThemeMode` persistence

`Settings` gains a `ThemeModePreference` field (a `material`-free enum:
`system` / `light` / `dark` / `bitcoin`), serialized as `themeMode` in the
settings JSON. `SettingsNotifier.updateThemeMode` persists it, and
`SatoneroApp` maps the preference to Flutter's `ThemeMode` on the root
`MaterialApp.router`:

```dart
theme: AppTheme.lightTheme,
darkTheme: isBitcoinMode ? AppTheme.bitcoinTheme : AppTheme.darkTheme,
themeMode: isBitcoinMode ? ThemeMode.dark : switch (themePreference) { ... },
```

The default is `ThemeModePreference.dark`, preserving the app's historical
dark-only appearance for existing installs.

## Light-mode migration status

The app originally shipped dark-only. All `AppTheme.*` colour references have
now been migrated to `AppTheme.colors(context).<token>`, so every screen reads
the semantic palette and renders correctly in light, dark and Bitcoin Mode:

- **Migrated** — all `AppTheme.*` colour constants, plus the muted text colours
  (`Colors.white` / `Colors.white70` / `Colors.white60` / `Colors.white38` /
  `Colors.white30` / `Colors.white24`) are resolved through `AppColors`.
- **Migrated (case-by-case)** — the button foregrounds, status indicators and
  QR backgrounds moved onto dedicated semantic tokens:
  `onAccent` (black on the orange accent), `onDanger` (white on danger fills),
  `success` (green indicator), and `qrBackground`/`qrForeground` (fixed white/
  black so QR codes stay scannable in every mode). Raw `Colors.red`/`green`/
  `amber`/`blue`/`orange` indicators map to `danger`/`success`/`warning`/
  `info`/`accent`, and `Colors.white.withValues(...)` hairlines/fills resolve
  through `textPrimary` so they read correctly on light surfaces.
- **Remaining** — intentionally fixed raw values only: `Colors.transparent`,
  `Colors.black`/`Colors.white` scrims and overlays (`.withValues(alpha: …)`)
  on images, hoisted static `BoxShadow` lists (no `context` at top level), and
  the fixed amber `StarRatingRow` default. These are theme-neutral or are the
  documented "dark-only detail" cases and need no further migration.

Migration rule: replace `AppTheme.<token>` with the matching `AppColors` token
and drop `const` where the expression is no longer compile-time constant.

## Settings UI

The Settings screen exposes an **Appearance** card with a `SegmentedButton`
(System / Light / Dark / Bitcoin). New user-facing strings live in
`lib/l10n/` (`appearance`, `appearanceDescription`, `themeSystem`,
`themeLight`, `themeDark`, `themeBitcoin`). With four segments the button
sits inside a horizontal `SingleChildScrollView`, so it scrolls instead of
overflowing on narrow phones.

## License note

This theme is a pure Flutter colour system written from scratch; it uses no
third-party design assets or code.
