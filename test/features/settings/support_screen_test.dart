import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/features/settings/support_screen.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:url_launcher/url_launcher.dart';

/// Records every URL the Support page hands to the platform, so the tests can
/// assert the channels really open the external links.
Future<void> pumpSupport(
  WidgetTester tester, {
  required List<String> launched,
  required List<LaunchMode> modes,
  bool allowOpen = true,
}) async {
  Future<bool> launcher(Uri uri, LaunchMode mode) async {
    launched.add(uri.toString());
    modes.add(mode);
    return allowOpen;
  }

  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (_, __) => const Scaffold(body: Text('home')),
      ),
      GoRoute(
        path: '/support',
        builder: (_, __) => SupportScreen(launcher: launcher),
      ),
    ],
  );

  await tester.pumpWidget(
    MaterialApp.router(
      routerConfig: router,
      localizationsDelegates: S.localizationsDelegates,
      supportedLocales: S.supportedLocales,
    ),
  );
  await tester.pump();
  router.push('/support');
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  late List<String> launched;
  late List<LaunchMode> modes;

  setUp(() {
    launched = <String>[];
    modes = <LaunchMode>[];
  });

  group('SupportScreen', () {
    testWidgets('lists the Telegram and X channels', (tester) async {
      await pumpSupport(tester, launched: launched, modes: modes);

      expect(find.byType(SupportScreen), findsOneWidget);
      expect(find.text('Telegram'), findsOneWidget);
      expect(find.text('X'), findsOneWidget);
      expect(find.text('Mostro community chat on Telegram'), findsOneWidget);
      expect(find.text('Mostro news and updates on X'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping Telegram opens the external community link',
        (tester) async {
      await pumpSupport(tester, launched: launched, modes: modes);

      await tester.tap(find.text('Telegram'));
      await tester.pump();

      expect(launched, ['https://t.me/MostroP2P']);
      expect(modes.first, LaunchMode.externalApplication,
          reason: 'the link must leave the app through the platform handler');
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping X opens the external X profile', (tester) async {
      await pumpSupport(tester, launched: launched, modes: modes);

      await tester.tap(find.text('X'));
      await tester.pump();

      expect(launched, ['https://twitter.com/MostroP2P']);
      expect(modes.first, LaunchMode.externalApplication);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the channel list carries stable ids and the official URLs',
        (tester) async {
      expect(
        SupportChannels.all.map((c) => c.id).toList(),
        ['telegram', 'x'],
      );
      expect(SupportChannels.telegram.url, 'https://t.me/MostroP2P');
      expect(SupportChannels.x.url, 'https://twitter.com/MostroP2P');
    });

    testWidgets('a channel that cannot be opened reports the failure',
        (tester) async {
      await pumpSupport(
        tester,
        launched: launched,
        modes: modes,
        allowOpen: false,
      );

      await tester.tap(find.text('Telegram'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Both launch modes were tried before giving up.
      expect(launched, [
        'https://t.me/MostroP2P',
        'https://t.me/MostroP2P',
      ]);
      expect(tester.takeException(), isNull);
      // Let the error snackbar's timer run out so the binding's "no pending
      // timers" invariant holds.
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a plain render does not open anything', (tester) async {
      await pumpSupport(tester, launched: launched, modes: modes);

      expect(find.byType(Scaffold), findsWidgets);
      expect(launched, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}
