import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:satonero_mobile/data/models/currency.dart';
import 'package:satonero_mobile/data/models/enums/action.dart' as actions;
import 'package:satonero_mobile/data/models/enums/role.dart';
import 'package:satonero_mobile/data/models/enums/status.dart';
import 'package:satonero_mobile/data/models/mostro_message.dart';
import 'package:satonero_mobile/data/models/session.dart';
import 'package:satonero_mobile/features/mostro/transport.dart';
import 'package:satonero_mobile/features/order/models/order_state.dart';
import 'package:satonero_mobile/features/order/notifiers/order_notifier.dart';
import 'package:satonero_mobile/features/order/providers/order_notifier_provider.dart';
import 'package:satonero_mobile/features/order/providers/payment_methods_provider.dart';
import 'package:satonero_mobile/features/order/screens/add_order_screen.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/settings/settings_notifier.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/features/subscriptions/subscription_manager_provider.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/exchange_service.dart';
import 'package:satonero_mobile/data/repositories/open_orders_repository.dart';
import 'package:satonero_mobile/services/mostro_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';
import 'package:satonero_mobile/shared/notifiers/session_notifier.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
import 'package:satonero_mobile/shared/providers/mostro_service_provider.dart';
import 'package:satonero_mobile/shared/providers/mostro_storage_provider.dart';
import 'package:satonero_mobile/shared/providers/order_repository_provider.dart';
import 'package:satonero_mobile/shared/providers/session_notifier_provider.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';
import 'package:satonero_mobile/shared/widgets/mostro_reactive_button.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../mocks.mocks.dart';

/// A failed publish must reach the user as a publish error and must not
/// surface as the create-answer timeout ("No response received..."): the
/// request never left the device, so no answer is expected.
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

  NostrEvent infoEvent() => NostrEvent(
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
          ['max_order_amount', '100000000'],
          ['min_order_amount', '100'],
          ['expiration_hours', '24'],
          ['expiration_seconds', '86400'],
          ['fee', '0.006'],
          ['pow', '0'],
          ['fiat_currencies_accepted', 'USD'],
          ['protocol_version', '2'],
        ],
      );

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  for (final type in ['sell', 'buy']) {
    testWidgets(
        'a failed publish shows a publish error, not a timeout ($type)',
        (tester) async {
      final instance = infoEvent();
      final repository = _FixedOrdersRepository(instance);
      addTearDown(repository.dispose);

      final subscriptionManager = MockSubscriptionManagerSpy();
      when(subscriptionManager.ensureOrdersSubscription())
          .thenAnswer((_) async => true);
      when(subscriptionManager.subscribeCreateOrderAnswer(any))
          .thenAnswer((_) async => true);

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
                .overrideWith((ref) => _FailingMostroService(ref)),
            subscriptionManagerProvider.overrideWithValue(subscriptionManager),
            sessionNotifierProvider
                .overrideWith((ref) => _FixedSessionNotifier(ref)),
            orderNotifierProvider.overrideWith(
              (ref, id) => _FixedOrderNotifier(id, ref),
            ),
            mostroMessageStreamProvider.overrideWith(
              (ref, id) => Stream<MostroMessage?>.value(null),
            ),
            addOrderEventsProvider.overrideWith(
              (ref, requestId) => Stream<MostroMessage?>.value(null),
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
      await tester.enterText(
          find.byKey(const Key('paymentMethodField')), 'SEPA');
      await tester.pump();

      final button = tester.widget<MostroReactiveButton>(
          find.byKey(const Key('submitOrderButton')));
      final submitButton = find.byKey(const Key('submitOrderButton'));
      expect(button.onPressed, isNotNull,
          reason: 'a valid form must be submittable');

      await tester.ensureVisible(submitButton);
      await tester.tap(submitButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // The publish failure reaches the UI as a publish error...
      expect(
        find.textContaining('Could not publish your order'),
        findsOneWidget,
        reason: 'the screen must report the failed publish to the user',
      );
      expect(find.textContaining('No response received'), findsNothing,
          reason: 'a publish failure is not a response timeout');

      // ...and no answer deadline fires later either: the request never went
      // out, so there is no reply to wait for.
      await tester.pump(const Duration(seconds: 12));

      expect(find.textContaining('No response received'), findsNothing,
          reason: 'the timeout must not fire for a request never published');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 30));
    });
  }

  // A publish timeout is not a definite failure: the delivery outcome is
  // unknown, so the screen must say so — never "try again" as if nothing was
  // sent — and the ephemeral session has to survive for a late node answer.
  for (final type in ['sell', 'buy']) {
    testWidgets(
        'an unacknowledged publish tells the user the outcome is unknown '
        '($type)', (tester) async {
      final instance = infoEvent();
      final repository = _FixedOrdersRepository(instance);
      addTearDown(repository.dispose);

      final subscriptionManager = MockSubscriptionManagerSpy();
      when(subscriptionManager.ensureOrdersSubscription())
          .thenAnswer((_) async => true);
      when(subscriptionManager.subscribeCreateOrderAnswer(any))
          .thenAnswer((_) async => true);

      late _FixedSessionNotifier sessionNotifier;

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
                .overrideWith((ref) => _UnknownOutcomeMostroService(ref)),
            subscriptionManagerProvider.overrideWithValue(subscriptionManager),
            sessionNotifierProvider.overrideWith(
              (ref) => sessionNotifier = _FixedSessionNotifier(ref),
            ),
            orderNotifierProvider.overrideWith(
              (ref, id) => _FixedOrderNotifier(id, ref),
            ),
            mostroMessageStreamProvider.overrideWith(
              (ref, id) => Stream<MostroMessage?>.value(null),
            ),
            addOrderEventsProvider.overrideWith(
              (ref, requestId) => Stream<MostroMessage?>.value(null),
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
      await tester.enterText(
          find.byKey(const Key('paymentMethodField')), 'SEPA');
      await tester.pump();

      final submitButton = find.byKey(const Key('submitOrderButton'));
      await tester.ensureVisible(submitButton);
      await tester.tap(submitButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Publishing not confirmed'), findsOneWidget);
      expect(find.textContaining('may already exist'), findsOneWidget,
          reason: 'the user must be told not to simply repost');
      expect(find.textContaining('Could not publish your order'), findsNothing,
          reason: 'an unknown outcome is not a definite publish failure');
      expect(sessionNotifier.deletedRequestIds, isEmpty,
          reason: 'the session is kept for a late node answer');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 30));
    });
  }
}

/// The relay never acknowledges the publish: the delivery outcome is unknown.
class _UnknownOutcomeMostroService extends MostroService {
  _UnknownOutcomeMostroService(super.ref);

  @override
  Future<Transport> submitOrder(MostroMessage order) async {
    throw const PublishOutcomeUnknownException('event-unknown');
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

/// The relay refuses the publish: `submitOrder` throws before any event
/// reaches a relay.
class _FailingMostroService extends MostroService {
  _FailingMostroService(super.ref);

  @override
  Future<Transport> submitOrder(MostroMessage order) async {
    throw Exception('relays unreachable');
  }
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

  final deletedRequestIds = <int>[];

  @override
  Session? getSessionByOrderId(String orderId) => null;

  @override
  Future<Session> newSession({String? orderId, int? requestId, Role? role}) async {
    return Session(
      masterKey: NostrKeyPairs(private: '1' * 64),
      tradeKey: NostrKeyPairs(private: '2' * 64),
      keyIndex: 0,
      fullPrivacy: false,
      startTime: DateTime.now(),
    );
  }

  @override
  Future<void> deleteSessionByRequestId(int requestId) async {
    deletedRequestIds.add(requestId);
  }
}

/// Order repository with the node info already cached, so the form's pre-submit
/// gate passes without a relay.
class _FixedOrdersRepository extends OpenOrdersRepository {
  _FixedOrdersRepository(this._instance)
      : super(
          _SilentNostrService(),
          Settings(
            relays: const [],
            fullPrivacyMode: false,
            mostroPublicKey: 'a' * 64,
          ),
        );

  final NostrEvent _instance;

  @override
  NostrEvent? get mostroInstance => _instance;

  @override
  Future<NostrEvent?> awaitMostroInstance(
          {Duration timeout = mostroInstanceWaitTimeout}) async =>
      _instance;

  @override
  Stream<List<NostrEvent>> get eventsStream =>
      Stream<List<NostrEvent>>.value(const <NostrEvent>[]);
}

class _SilentNostrService extends NostrService {
  @override
  bool get isInitialized => true;

  @override
  Stream<NostrEvent> subscribeToEvents(
    NostrRequest request, {
    void Function(String)? onEose,
  }) =>
      const Stream.empty();
}
