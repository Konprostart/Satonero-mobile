import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:satonero_mobile/data/models/currency.dart';
import 'package:satonero_mobile/data/models/enums/action.dart' as actions;
import 'package:satonero_mobile/data/models/enums/status.dart';
import 'package:satonero_mobile/data/models/mostro_message.dart';
import 'package:satonero_mobile/features/order/models/order_state.dart';
import 'package:satonero_mobile/features/order/notifiers/order_notifier.dart';
import 'package:satonero_mobile/features/order/providers/order_notifier_provider.dart';
import 'package:satonero_mobile/features/order/providers/payment_methods_provider.dart';
import 'package:satonero_mobile/features/order/screens/add_order_screen.dart';
import 'package:satonero_mobile/services/mostro_service.dart';
import 'package:satonero_mobile/shared/notifiers/session_notifier.dart';
import 'package:satonero_mobile/shared/providers/mostro_service_provider.dart';
import 'package:satonero_mobile/shared/providers/mostro_storage_provider.dart';
import 'package:satonero_mobile/shared/providers/session_notifier_provider.dart';
import 'package:satonero_mobile/shared/widgets/mostro_reactive_button.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/settings/settings_notifier.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/exchange_service.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
import 'package:satonero_mobile/shared/providers/order_repository_provider.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../mocks.mocks.dart';

/// Regression for the BUY/SELL form: the amount validation read
/// `mostroInstance` once, and only re-ran on a user edit. When the user
/// typed an amount before the node's kind-38385 info event arrived, the
/// form kept "Satonero node information is not available yet" and Submit
/// stayed disabled even after the node answered.
///
/// The fix listens to `mostroInstanceStream` and re-runs the validation when
/// the node info arrives (or a newer one replaces it).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final currencies = {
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

  const paymentMethods = <String, dynamic>{
    'USD': ['Bank Transfer', 'Cash in person', 'Other'],
  };

  /// The node's kind-38385 info event with the order limits the amount
  /// validation depends on. 1 USD = 100 sats in this test, so 50 USD is
  /// 5,000 sats — inside [100, 100000].
  NostrEvent infoEvent({required int minSats, required int maxSats}) =>
      NostrEvent(
        id: 'info-event',
        kind: 38385,
        content: '',
        sig: 'sig',
        pubkey: 'a' * 64,
        createdAt: DateTime.utc(2026),
        tags: [
          ['d', 'a' * 64],
          ['mostro_version', '1.2.3'],
          ['mostro_commit_hash', 'abc1234'],
          ['max_order_amount', '$maxSats'],
          ['min_order_amount', '$minSats'],
          ['expiration_hours', '24'],
          ['expiration_seconds', '86400'],
          ['fee', '0.006'],
          ['pow', '0'],
          ['hold_invoice_expiration_window', '120'],
          ['hold_invoice_cltv_delta', '144'],
          ['invoice_expiration_window', '3600'],
          ['lnd_version', 'v0.17.0'],
          ['lnd_node_pubkey', 'b' * 66],
          ['lnd_commit_hash', 'def5678'],
          ['lnd_node_alias', 'mostro-node'],
          ['lnd_chains', 'bitcoin'],
          ['lnd_networks', 'mainnet'],
          ['lnd_uris', 'lnd-node-uri'],
          ['fiat_currencies_accepted', 'USD'],
          ['max_orders_per_response', '50'],
          ['protocol_version', '2'],
        ],
      );

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets(
      'validation refreshes when node info arrives after the user typed an amount',
      (tester) async {
    final repository = MockOpenOrdersRepository();
    final info = StreamController<NostrEvent>.broadcast();
    when(repository.mostroInstanceStream).thenAnswer((_) => info.stream);
    // The node info has NOT arrived yet when the screen opens. The real
    // repository sets its cached instance before emitting on the stream, so
    // the mock does the same: empty until the event below.
    NostrEvent? currentInstance;
    when(repository.mostroInstance).thenAnswer((_) => currentInstance);
    // The submit button's notifier reads the public order book; an empty
    // stream keeps the button's `_subscribeToPublicEvents` harmless.
    when(repository.eventsStream).thenAnswer(
      (_) => Stream<List<NostrEvent>>.value(const <NostrEvent>[]),
    );

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, __) => const Scaffold(body: Text('home')),
        ),
        GoRoute(
          path: '/add_order',
          builder: (_, __) => const AddOrderScreen(),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orderRepositoryProvider.overrideWithValue(repository),
          settingsProvider.overrideWith((ref) => _FixedSettingsNotifier()),
          currencyCodesProvider.overrideWith((ref) async => currencies),
          paymentMethodsDataProvider
              .overrideWith((ref) async => paymentMethods),
          selectedFiatCodeProvider.overrideWith((ref) => 'USD'),
          exchangeRateProvider.overrideWith((ref, currency) =>
              _FixedExchangeRateNotifier(100.0)),
          sharedPreferencesProvider
              .overrideWithValue(SharedPreferencesAsync()),
          // The submit button (`MostroReactiveButton`) watches these; stub
          // them so the screen renders without a live Mostro service/DB.
          mostroServiceProvider
              .overrideWith((ref) => _IdleMostroService(ref)),
          sessionNotifierProvider
              .overrideWith((ref) => _FixedSessionNotifier(ref)),
          orderNotifierProvider.overrideWith(
            (ref, id) => _FixedOrderNotifier(id, ref),
          ),
          mostroMessageStreamProvider.overrideWith(
            (ref, id) => Stream<MostroMessage?>.value(null),
          ),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: S.localizationsDelegates,
          supportedLocales: S.supportedLocales,
        ),
      ),
    );

    await tester.pump();
    router.push('/add_order');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // The user types an amount while the node's info is still missing.
    final amountField = find.byKey(const Key('fiatAmountField'));
    expect(amountField, findsOneWidget);
    await tester.enterText(amountField, '50');
    await tester.pump();

    // The form explains the node is not available yet, and Submit is disabled.
    expect(find.textContaining('node information is not available'), findsOneWidget);
    expect(
      tester
          .widget<MostroReactiveButton>(find.byKey(const Key('submitOrderButton')))
          .onPressed,
      isNull,
      reason: 'no node info: limits unknown, Submit must stay disabled',
    );

    // The node info arrives: the validation must refresh on its own. The
    // limits make 50 USD (50,000,000 sats at 100 USD/BTC) valid, so the stale
    // "not available" error must be replaced by the passing validation.
    final instance = infoEvent(minSats: 100, maxSats: 100000000);
    currentInstance = instance;
    info.add(instance);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.textContaining('node information is not available'),
      findsNothing,
      reason: 'the node info arrived, the stale error must clear',
    );

    await info.close();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });
  // BUY and SELL go through the same gate: the form cannot submit until the
  // node's kind-38385 info event arrives. After a relay outage that event only
  // lands once the repository re-issues its REQ (see
  // open_orders_relay_recovery_test.dart) - this pins that the form of BOTH
  // order types is unblocked by the event arriving late.
  for (final type in ['sell', 'buy']) {
    testWidgets(
        'a $type create unblocks when the node info arrives after an outage',
        (tester) async {
      final repository = MockOpenOrdersRepository();
      final info = StreamController<NostrEvent>.broadcast();
      when(repository.mostroInstanceStream).thenAnswer((_) => info.stream);
      NostrEvent? currentInstance;
      when(repository.mostroInstance).thenAnswer((_) => currentInstance);
      when(repository.eventsStream).thenAnswer(
        (_) => Stream<List<NostrEvent>>.value(const <NostrEvent>[]),
      );

      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, __) => const Scaffold(body: Text('home')),
          ),
          GoRoute(
            path: '/add_order',
            builder: (_, __) => const AddOrderScreen(),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orderRepositoryProvider.overrideWithValue(repository),
            settingsProvider.overrideWith((ref) => _FixedSettingsNotifier()),
            currencyCodesProvider.overrideWith((ref) async => currencies),
            paymentMethodsDataProvider
                .overrideWith((ref) async => paymentMethods),
            selectedFiatCodeProvider.overrideWith((ref) => 'USD'),
            exchangeRateProvider.overrideWith((ref, currency) =>
                _FixedExchangeRateNotifier(100.0)),
            sharedPreferencesProvider
                .overrideWithValue(SharedPreferencesAsync()),
            mostroServiceProvider
                .overrideWith((ref) => _IdleMostroService(ref)),
            sessionNotifierProvider
                .overrideWith((ref) => _FixedSessionNotifier(ref)),
            orderNotifierProvider.overrideWith(
              (ref, id) => _FixedOrderNotifier(id, ref),
            ),
            mostroMessageStreamProvider.overrideWith(
              (ref, id) => Stream<MostroMessage?>.value(null),
            ),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
          ),
        ),
      );

      await tester.pump();
      router.push('/add_order',
          extra: type == 'buy' ? {'orderType': 'buy'} : null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.enterText(find.byKey(const Key('fiatAmountField')), '50');
      await tester.pump();

      // Blocked while the node info is missing.
      expect(find.textContaining('node information is not available'),
          findsOneWidget);
      expect(
        tester
            .widget<MostroReactiveButton>(
                find.byKey(const Key('submitOrderButton')))
            .onPressed,
        isNull,
      );

      // The relay recovers and the info event lands: the gate clears for both
      // BUY and SELL.
      final instance = infoEvent(minSats: 100, maxSats: 100000000);
      currentInstance = instance;
      info.add(instance);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.textContaining('node information is not available'),
        findsNothing,
        reason: '$type form must not stay blocked once the node answers',
      );

      await info.close();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    });
  }
}

class _FixedExchangeRateNotifier extends ExchangeRateNotifier {
  _FixedExchangeRateNotifier(double rate) : super(_NoopExchangeService()) {
    state = AsyncValue.data(rate);
  }

  @override
  Future<void> fetchExchangeRate(String currency) async {}
}

class _NoopExchangeService extends ExchangeService {
  _NoopExchangeService() : super('https://example.invalid');

  @override
  Future<double> getExchangeRate(String fromCurrency, String toCurrency) async =>
      100.0;

  @override
  Future<Map<String, String>> getCurrencyCodes() async => const {};
}

class _FixedSettingsNotifier extends SettingsNotifier {
  _FixedSettingsNotifier() : super(MockSharedPreferencesAsync()) {
    state = Settings(
      relays: const [],
      fullPrivacyMode: false,
      mostroPublicKey: 'a' * 64,
      defaultFiatCode: 'USD',
    );
  }
}

/// The order notifier the button reads: its constructor side effects are
/// stubbed so no DB/relay is needed for a form-level test.
class _FixedOrderNotifier extends OrderNotifier {
  _FixedOrderNotifier(super.orderId, super.ref) {
    state = OrderState(
      status: Status.pending,
      action: actions.Action.newOrder,
      order: null,
    );
  }

  @override
  Future<void> sync() async {}

  @override
  void subscribe() {}
}

class _IdleMostroService extends MostroService {
  _IdleMostroService(super.ref);
}

class _FixedSessionNotifier extends SessionNotifier {
  _FixedSessionNotifier(Ref ref)
      : super(
          ref,
          MockSessionStorage(),
          Settings(
            relays: const [],
            fullPrivacyMode: false,
            mostroPublicKey: 'a' * 64,
          ),
        ) {
    state = const [];
  }
}
