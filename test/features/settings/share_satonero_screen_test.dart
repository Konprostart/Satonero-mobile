import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/settings/share_satonero_screen.dart';
import 'package:satonero_mobile/generated/l10n.dart';

/// The Share screen always points at one stable URL, so the QR never has to
/// change when a new release ships.
void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  Future<void> pump(WidgetTester tester, {ThemeData? theme}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        home: const ShareSatoneroScreen(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('shares the stable latest-release URL', (tester) async {
    await pump(tester);

    // One link that GitHub always resolves to the newest release.
    expect(
      ShareSatoneroScreen.downloadUrl,
      'https://github.com/Konprostart/Satonero-mobile/releases/latest',
    );
    final url = tester.widget<SelectableText>(
      find.byKey(const Key('shareSatoneroUrl')),
    );
    expect(url.data, ShareSatoneroScreen.downloadUrl);
  });

  testWidgets('renders the QR, the share button and the copy action',
      (tester) async {
    await pump(tester);

    // The QR widget is present; the URL it encodes is shown next to it and
    // asserted in the first test.
    expect(find.byType(QrImageView), findsOneWidget);

    expect(find.byKey(const Key('shareSatoneroButton')), findsOneWidget);
    expect(find.byKey(const Key('shareSatoneroCopy')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the QR readable in every theme', (tester) async {
    // The QR keeps its own white/black tokens in all palettes so scanners can
    // always read it; only the surrounding card follows the theme.
    for (final palette in [
      AppColors.light,
      AppColors.dark,
      AppColors.bitcoin,
    ]) {
      expect(palette.qrBackground, const Color(0xFFFFFFFF));
      expect(palette.qrForeground, const Color(0xFF000000));
    }
  });

  testWidgets('renders in Light, Dark and Bitcoin themes', (tester) async {
    for (final theme in [
      AppTheme.lightTheme,
      AppTheme.darkTheme,
      AppTheme.bitcoinTheme,
    ]) {
      await pump(tester, theme: theme);
      expect(find.byType(ShareSatoneroScreen), findsOneWidget);
      expect(find.byKey(const Key('shareSatoneroButton')), findsOneWidget);
      expect(tester.takeException(), isNull);
      // Unmount so the next theme starts clean.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });
}
