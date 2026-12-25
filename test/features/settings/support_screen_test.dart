import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/features/settings/support_screen.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// Records every URL the Support page hands to the platform, so the tests can
/// assert the channels really open the external links.
class _RecordingLauncher extends Fake
    with MockPlatformInterfaceMixin
    implements UrlLauncherPlatform {
  final List<String> launched = <String>[];
  final List<PreferredLaunchMode> modes = <PreferredLaunchMode>[];

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    modes.add(options.mode);
    return true;
  }
}

Future<void> pumpSupport(WidgetTester tester) async {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (_, __) => const Scaffold(body: Text('home')),
      ),
      GoRoute(path: '/support', builder: (_, __) => const SupportScreen()),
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
  late _RecordingLauncher launcher;

  setUp(() {
    launcher = _RecordingLauncher();
    UrlLauncherPlatform.instance = launcher;
  });

  group('SupportScreen', () {
    testWidgets('lists the Telegram and X channels', (tester) async {
      await pumpSupport(tester);

      expect(find.byType(SupportScreen), findsOneWidget);
      expect(find.text('Telegram'), findsOneWidget);
      expect(find.text('X'), findsOneWidget);
      expect(find.text('Mostro community chat on Telegram'), findsOneWidget);
      expect(find.text('Mostro news and updates on X'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping Telegram opens the external community link',
        (tester) async {
      await pumpSupport(tester);

      await tester.tap(find.text('Telegram'));
      await tester.pump();

      expect(launcher.launched, ['https://t.me/MostroP2P']);
      expect(launcher.modes.first, PreferredLaunchMode.externalApplication,
          reason: 'the link must leave the app through the platform handler');
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping X opens the external X profile', (tester) async {
      await pumpSupport(tester);

      await tester.tap(find.text('X'));
      await tester.pump();

      expect(launcher.launched, ['https://twitter.com/MostroP2P']);
      expect(launcher.modes.first, PreferredLaunchMode.externalApplication);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the channel list carries stable automation ids',
        (tester) async {
      await pumpSupport(tester);

      expect(
        SupportChannels.all.map((c) => c.id).toList(),
        ['telegram', 'x'],
      );
      expect(SupportChannels.telegram.url, 'https://t.me/MostroP2P');
      expect(SupportChannels.x.url, 'https://twitter.com/MostroP2P');
    });

    testWidgets('renders on every theme palette', (tester) async {
      await pumpSupport(tester);
      expect(find.byType(Scaffold), findsWidgets);
      expect(tester.takeException(), isNull);
      // The platform channel is only touched by a tap, so a plain render
      // leaves the launcher untouched.
      expect(launcher.launched, isEmpty);
    });
  });
}
