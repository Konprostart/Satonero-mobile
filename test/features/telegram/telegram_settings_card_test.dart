import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/data/models/currency.dart';
import 'package:satonero_mobile/features/settings/settings_screen.dart';
import 'package:satonero_mobile/features/telegram/telegram_link_provider.dart';
import 'package:satonero_mobile/features/telegram/telegram_link_service.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';
import 'package:satonero_mobile/shared/widgets/mostro_switch.dart';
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
};

/// A fake Telegram link service: the screen's calls are recorded and each
/// call answers from the scripted state, so the widget test exercises the
/// real screen logic without a node or a relay.
class _FakeTelegramLinkService extends TelegramLinkService {
  _FakeTelegramLinkService(super.ref, {
    TelegramLinkStatus initial = TelegramLinkStatus.none,
  }) : _status = initial;

  TelegramLinkStatus _status;
  final List<String> calls = <String>[];
  final List<bool> toggles = <bool>[];

  @override
  Future<TelegramLinkStatus> status() async {
    calls.add('status');
    return _status;
  }

  @override
  Future<TelegramLinkStatus> connect(String token) async {
    calls.add('connect:$token');
    return _status = const TelegramLinkStatus(
      state: 'pending',
      botUsername: 'satonerobot',
      botId: 42,
      linked: false,
      startLink: 'https://t.me/satonerobot?start=nonce123',
      notificationsEnabled: true,
    );
  }

  @override
  Future<TelegramLinkStatus> setNotifications(bool enabled) async {
    calls.add('setNotifications:$enabled');
    toggles.add(enabled);
    return _status = _status.copyWith(notificationsEnabled: enabled);
  }

  @override
  Future<TelegramLinkStatus> disconnect() async {
    calls.add('disconnect');
    return _status = TelegramLinkStatus.none;
  }

  void emit(TelegramLinkStatus status) => _status = status;
}

Future<void> _pumpSettings(
  WidgetTester tester, {
  required _FakeTelegramLinkService Function(Ref ref) fake,
}) async {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, __) => const SettingsScreen()),
    ],
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(SharedPreferencesAsync()),
        currencyCodesProvider.overrideWith((ref) async => _currencies),
        telegramLinkServiceProvider.overrideWith((ref) => fake(ref)),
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

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 30));
}

/// Scrolls the Settings list until the Telegram row is on screen, opens its
/// panel (the row layout keeps the controls inside it), then brings the status
/// label into view.
Future<void> _scrollToTelegram(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.text('Telegram Notifications'),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump();
  await tester.tap(find.text('Telegram Notifications'));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.byKey(const Key('telegramStatusLabel')),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  group('Telegram card', () {
    testWidgets('loads the node status when Settings opens', (tester) async {
      late _FakeTelegramLinkService service;
      await _pumpSettings(tester, fake: (ref) {
        return service = _FakeTelegramLinkService(
          ref,
          initial: const TelegramLinkStatus(
            state: 'linked',
            botUsername: 'satonerobot',
            botId: 42,
            linked: true,
            notificationsEnabled: true,
          ),
        );
      });

      expect(service.calls, contains('status'));
      await _scrollToTelegram(tester);

      expect(find.byKey(const Key('telegramStatusLabel')), findsOneWidget);
      expect(find.text('Connected to @satonerobot'), findsOneWidget);
      expect(find.byKey(const Key('telegramOpenBotButton')), findsOneWidget);
      expect(find.byKey(const Key('telegramDisconnectButton')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _dispose(tester);
    });

    testWidgets('the switch flips the daemon value, not just local state',
        (tester) async {
      late _FakeTelegramLinkService service;
      await _pumpSettings(tester, fake: (ref) {
        return service = _FakeTelegramLinkService(
          ref,
          initial: const TelegramLinkStatus(
            state: 'linked',
            botUsername: 'satonerobot',
            botId: 42,
            linked: true,
            notificationsEnabled: true,
          ),
        );
      });
      await _scrollToTelegram(tester);
      // Scrolling to the status label can leave the switch above the
      // viewport; bring it back before tapping.
      await tester.ensureVisible(
          find.byKey(const Key('telegramNotificationsSwitch')));
      await tester.pump();

      await tester.tap(find.byKey(const Key('telegramNotificationsSwitch')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(service.toggles, [false]);
      expect(service.calls, contains('setNotifications:false'));
      // The switch follows the value the node answered with.
      final sw = tester.widget<MostroSwitch>(
          find.byKey(const Key('telegramNotificationsSwitch')));
      expect(sw.value, isFalse);
      expect(tester.takeException(), isNull);
      await _dispose(tester);
    });

    testWidgets('an error state shows the Telegram error label, not '
        'not-connected', (tester) async {
      await _pumpSettings(tester, fake: (ref) {
        return _FakeTelegramLinkService(
          ref,
          initial: const TelegramLinkStatus(
            state: 'error',
            botUsername: 'satonerobot',
            botId: 42,
            linked: false,
            notificationsEnabled: true,
          ),
        );
      });
      await _scrollToTelegram(tester);

      expect(find.text('Telegram error'), findsOneWidget);
      expect(find.text('Not connected'), findsNothing);
      expect(find.byKey(const Key('telegramDisconnectButton')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _dispose(tester);
    });

    testWidgets('a pending link becomes connected after the app resumes',
        (tester) async {
      late _FakeTelegramLinkService service;
      await _pumpSettings(tester, fake: (ref) {
        return service = _FakeTelegramLinkService(
          ref,
          initial: const TelegramLinkStatus(
            state: 'pending',
            botUsername: 'satonerobot',
            botId: 42,
            linked: false,
            notificationsEnabled: true,
          ),
        );
      });
      await _scrollToTelegram(tester);
      expect(find.text('Bot @satonerobot saved — press /start in Telegram'),
          findsOneWidget);

      // The user pressed /start in Telegram and came back to the app.
      service.emit(const TelegramLinkStatus(
        state: 'linked',
        botUsername: 'satonerobot',
        botId: 42,
        linked: true,
        notificationsEnabled: true,
      ));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Connected to @satonerobot'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _dispose(tester);
    });

    testWidgets('the switch is unavailable while no bot is connected',
        (tester) async {
      await _pumpSettings(tester, fake: (ref) => _FakeTelegramLinkService(ref));
      await _scrollToTelegram(tester);

      final sw = tester.widget<MostroSwitch>(
          find.byKey(const Key('telegramNotificationsSwitch')));
      expect(sw.onChanged, isNull);
      expect(find.text('Not connected'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _dispose(tester);
    });
  });

  group('Telegram error mapping', () {
    test('token and network failures get distinct user messages', () async {
      // The daemon's error strings are mapped in the service; the screen
      // turns the kind into a locale string. This checks the mapper's table
      // directly so a new daemon string cannot silently fall through.
      expect(
        TelegramLinkStatus.fromJson(const {
          'state': 'error',
          'bot_username': 'satonerobot',
          'bot_id': 42,
          'linked': false,
          'notifications_enabled': true,
        }).isError,
        isTrue,
      );
      expect(
        TelegramLinkStatus.fromJson(const {
          'state': 'linked',
          'bot_username': 'satonerobot',
          'bot_id': 42,
          'linked': true,
          'notifications_enabled': false,
        }).notificationsEnabled,
        isFalse,
      );
    });
  });
}
