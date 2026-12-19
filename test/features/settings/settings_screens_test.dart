import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/data/models/currency.dart';
import 'package:satonero_mobile/features/settings/notification_settings_screen.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/settings/settings_screen.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

final _currencies = <String, Currency>{
  'USD': Currency(
    symbol: r'$',
    name: 'US Dollar',
    symbolNative: r'$',
    code: 'USD',
    emoji: '🇺🇸',
    decimalDigits: 2,
    namePlural: 'US dollars',
    price: true,
  ),
  'EUR': Currency(
    symbol: '€',
    name: 'Euro',
    symbolNative: '€',
    code: 'EUR',
    emoji: '🇪🇺',
    decimalDigits: 2,
    namePlural: 'euros',
    price: true,
  ),
};

/// Pumps [screen] behind a router with an in-memory SharedPreferences, so
/// `settingsProvider` and `mostroNodesProvider` build normally.
Future<void> pumpScreen(WidgetTester tester, Widget screen) async {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, __) => screen),
      GoRoute(
        path: '/settings',
        builder: (_, __) => const Scaffold(body: Text('settings')),
      ),
    ],
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(SharedPreferencesAsync()),
        currencyCodesProvider.overrideWith((ref) async => _currencies),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

/// Unmounts the screen and drains any pending timers it scheduled, so the
/// test binding's "timer still pending" invariant holds.
Future<void> disposeScreen(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 30));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  group('SettingsScreen', () {
    testWidgets('renders without throwing', (tester) async {
      await pumpScreen(tester, const SettingsScreen());

      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await disposeScreen(tester);
    });

    testWidgets('scrolls through the full settings list', (tester) async {
      await pumpScreen(tester, const SettingsScreen());

      final scrollables = find.byType(Scrollable);
      if (scrollables.evaluate().isNotEmpty) {
        await tester.drag(scrollables.first, const Offset(0, -2000));
        await tester.pump();
      }

      expect(tester.takeException(), isNull);
      await disposeScreen(tester);
    });

    testWidgets('taps through the tiles it renders', (tester) async {
      await pumpScreen(tester, const SettingsScreen());

      final tiles = find.byType(ListTile);
      if (tiles.evaluate().isNotEmpty) {
        await tester.tap(tiles.first, warnIfMissed: false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      expect(tester.takeException(), isNull);
      await disposeScreen(tester);
    });

    testWidgets('exposes a discoverable "Add your server" npub entry',
        (tester) async {
      await pumpScreen(tester, const SettingsScreen());

      await tester.scrollUntilVisible(
        find.text('Add your server'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();

      expect(find.text('Add your server'), findsOneWidget);

      await tester.tap(find.text('Add your server'));
      await tester.pumpAndSettle();

      // The add-server dialog surfaces the npub input (labelled "Public Key").
      expect(find.text('Public Key'), findsOneWidget);

      await disposeScreen(tester);
    });

    testWidgets('offers Bitcoin as a fourth theme mode', (tester) async {
      await pumpScreen(tester, const SettingsScreen());

      // The Appearance card is the first item in the list, so the selector
      // is already on screen when the screen is pumped.
      final selector = tester.widget<SegmentedButton<ThemeModePreference>>(
        find.byType(SegmentedButton<ThemeModePreference>),
      );
      expect(
        selector.segments.length,
        4,
        reason: 'System, Light, Dark and Bitcoin',
      );

      final values = selector.segments.map((segment) => segment.value).toList();
      expect(values, [
        ThemeModePreference.system,
        ThemeModePreference.light,
        ThemeModePreference.dark,
        ThemeModePreference.bitcoin,
      ]);

      await disposeScreen(tester);
    });

    testWidgets('the four-segment selector does not overflow a 320px phone',
        (tester) async {
      // The narrowest phone the app supports: four labelled segments are
      // wider than the phone, so the selector must sit in a horizontally
      // scrollable view instead of throwing a layout overflow.
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await pumpScreen(tester, const SettingsScreen());

      final selector = find.byType(SegmentedButton<ThemeModePreference>);
      expect(selector, findsOneWidget);

      // The selector is wrapped in a horizontal SingleChildScrollView, which
      // is what keeps it from overflowing the narrow viewport.
      final horizontalScroll = find.ancestor(
        of: selector,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is SingleChildScrollView &&
              widget.scrollDirection == Axis.horizontal,
        ),
      );
      expect(horizontalScroll, findsOneWidget);

      await disposeScreen(tester);
    });
  });

  group('NotificationSettingsScreen', () {
    testWidgets('renders without throwing', (tester) async {
      await pumpScreen(tester, const NotificationSettingsScreen());

      expect(find.byType(NotificationSettingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await disposeScreen(tester);
    });

    testWidgets('toggles every switch it renders', (tester) async {
      await pumpScreen(tester, const NotificationSettingsScreen());

      final count = find.byType(Switch).evaluate().length;
      for (var i = 0; i < count; i++) {
        await tester.tap(find.byType(Switch).at(i), warnIfMissed: false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      expect(tester.takeException(), isNull);
      await disposeScreen(tester);
    });
  });
}
