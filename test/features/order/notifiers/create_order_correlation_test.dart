import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:satonero_mobile/data/models/cant_do.dart';
import 'package:satonero_mobile/data/models/enums/action.dart';
import 'package:satonero_mobile/data/models/enums/cant_do_reason.dart';
import 'package:satonero_mobile/data/models/enums/order_type.dart';
import 'package:satonero_mobile/data/models/enums/status.dart';
import 'package:satonero_mobile/data/models/mostro_message.dart';
import 'package:satonero_mobile/data/models/order.dart';
import 'package:satonero_mobile/data/models/session.dart';
import 'package:satonero_mobile/features/key_manager/key_manager_provider.dart';
import 'package:satonero_mobile/features/mostro/transport.dart';
import 'package:satonero_mobile/features/order/models/create_order_attempt.dart';
import 'package:satonero_mobile/features/order/notifiers/abstract_mostro_notifier.dart';
import 'package:satonero_mobile/features/order/notifiers/add_order_notifier.dart';
import 'package:satonero_mobile/features/order/providers/order_notifier_provider.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/shared/providers/mostro_database_provider.dart';
import 'package:satonero_mobile/shared/providers/mostro_service_provider.dart';
import 'package:satonero_mobile/shared/providers/mostro_storage_provider.dart';
import 'package:satonero_mobile/shared/providers/navigation_notifier_provider.dart';
import 'package:satonero_mobile/shared/providers/order_repository_provider.dart';
import 'package:satonero_mobile/shared/providers/session_notifier_provider.dart';
import 'package:satonero_mobile/shared/providers/session_storage_provider.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../../mocks.dart';
import '../../../mocks.mocks.dart';

/// Create-order (BUY/SELL) correlation, end to end through the notifier.
///
/// Every create of the account shares one trade key, so a relay replaying the
/// stored kind-14 history into the per-trade subscription delivers answers to
/// *older* creates on the channel the current attempt listens on. These tests
/// pin the behaviour the fix guarantees: only this attempt's own answer may
/// confirm it, refuse it, trigger a retry or move the user off the screen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('create-order answer correlation', () {
    const orderA = '11111111-1111-1111-1111-111111111111';
    const orderB = '22222222-2222-2222-2222-222222222222';

    late ProviderContainer container;
    late MockMostroService mostroService;
    late MockOpenOrdersRepository ordersRepository;
    late MockSharedPreferencesAsync prefs;
    late MockDatabase database;
    late MockSessionStorage sessionStorage;
    late MockKeyManager keyManager;
    late MockSessionNotifier sessionNotifier;
    late MockMostroStorage mostroStorage;

    final published = <MostroMessage>[];
    final answers = <int, StreamController<MostroMessage?>>{};

    Session buildSession() => Session(
          masterKey: NostrKeyPairs(private: '1' * 64),
          tradeKey: NostrKeyPairs(private: '2' * 64),
          keyIndex: 0,
          fullPrivacy: false,
          startTime: DateTime.now(),
        );

    /// The channel the notifier for [requestId] listens on: one stream per
    /// attempt, so a test can deliver both this attempt's answer and a replayed
    /// one on the same channel.
    Stream<MostroMessage?> answersFor(int requestId) =>
        (answers[requestId] ??= StreamController<MostroMessage?>.broadcast())
            .stream;

    setUp(() {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();

      mostroService = MockMostroService();
      ordersRepository = MockOpenOrdersRepository();
      prefs = MockSharedPreferencesAsync();
      database = MockDatabase();
      sessionStorage = MockSessionStorage();
      keyManager = MockKeyManager();
      mostroStorage = MockMostroStorage();
      published.clear();
      answers.clear();

      when(keyManager.masterKeyPair)
          .thenReturn(NostrKeyPairs(private: '1' * 64));
      when(keyManager.getCurrentKeyIndex()).thenAnswer((_) async => 0);
      when(keyManager.deriveTradeKey())
          .thenAnswer((_) async => NostrKeyPairs(private: '2' * 64));
      when(mostroStorage.getAllMessagesForOrderId(any))
          .thenAnswer((_) async => <MostroMessage>[]);
      // The order repository is read by the notifier base class while it wires
      // its listeners; empty streams keep that wiring inert here.
      when(ordersRepository.mostroInstanceStream)
          .thenAnswer((_) => const Stream<NostrEvent>.empty());
      when(ordersRepository.relayGenerationStream)
          .thenAnswer((_) => const Stream<int>.empty());
      when(ordersRepository.liveRelayCount).thenReturn(1);
      when(mostroService.submitOrder(any)).thenAnswer((invocation) async {
        published.add(invocation.positionalArguments.first as MostroMessage);
        // The Satonero node speaks v2, whose kind-14 answers carry a real
        // created_at (the create window's replay bound).
        return Transport.nip44;
      });

      container = ProviderContainer(
        overrides: [
          mostroServiceProvider.overrideWithValue(mostroService),
          orderRepositoryProvider.overrideWithValue(ordersRepository),
          sharedPreferencesProvider.overrideWithValue(prefs),
          mostroDatabaseProvider.overrideWithValue(database),
          eventDatabaseProvider.overrideWithValue(database),
          sessionStorageProvider.overrideWithValue(sessionStorage),
          keyManagerProvider.overrideWithValue(keyManager),
          sessionNotifierProvider.overrideWith((ref) {
            // Built with the container's own ref, which the notifier reads
            // through. The stubs go through the mock's dynamic interface:
            // mockito's matchers are statically `Null` while these parameters
            // are non-nullable, so a statically typed matcher would not
            // compile for `flutter test`.
            final mock = MockSessionNotifier(
              ref,
              keyManager,
              sessionStorage,
              MockSettings(),
            );
            final dynamic sessions = mock;
            when(sessions.deleteSessionByRequestId(any))
                .thenAnswer((_) async {});
            when(sessions.cleanupRequestSession(any)).thenAnswer((_) {});
            when(sessions.registerSessionInMemory(any)).thenAnswer((_) {});
            when(sessions.saveSession(any)).thenAnswer((_) async {});
            when(mock.newSession(
              orderId: anyNamed('orderId'),
              requestId: anyNamed('requestId'),
              role: anyNamed('role'),
            )).thenAnswer((_) async => buildSession());
            sessionNotifier = mock;
            return mock;
          }),
          settingsProvider.overrideWith((ref) {
            final mockSettings = MockSettingsNotifier();
            mockSettings.state = MockSettings();
            return mockSettings;
          }),
          mostroStorageProvider.overrideWithValue(mostroStorage),
          addOrderEventsProvider
              .overrideWith((ref, requestId) => answersFor(requestId)),
        ],
      );
    });

    tearDown(() async {
      for (final controller in answers.values) {
        await controller.close();
      }
      // setUp may have failed before the container existed.
      try {
        container.dispose();
      } catch (_) {}
    });

    MostroMessage<Order> confirmation(
      int? requestId, {
      String id = 'mostro-new',
    }) =>
        MostroMessage<Order>(
          action: Action.newOrder,
          requestId: requestId,
          id: id,
          payload: Order(
            kind: OrderType.sell,
            status: Status.pending,
            amount: 0,
            fiatCode: 'USD',
            fiatAmount: 100,
            paymentMethod: 'SEPA',
            premium: 0,
          ),
        );

    MostroMessage<CantDo> refusal(
      int? requestId, {
      CantDoReason reason = CantDoReason.invalidFiatCurrency,
    }) =>
        MostroMessage<CantDo>(
          action: Action.cantDo,
          requestId: requestId,
          payload: CantDo(cantDoReason: reason),
        );

    Order order(OrderType kind) => Order(
          kind: kind,
          status: Status.pending,
          amount: 0,
          fiatCode: 'USD',
          fiatAmount: 100,
          paymentMethod: 'SEPA',
          premium: 0,
        );

    AddOrderNotifier notifierFor(String orderId) =>
        container.read(addOrderNotifierProvider(orderId).notifier);

    /// Delivers [message] on [requestId]'s channel and lets the notifier react.
    Future<void> emit(int requestId, MostroMessage message) async {
      (answers[requestId] ??= StreamController<MostroMessage?>.broadcast())
          .add(message);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
    }

    test('a BUY create is confirmed only by its own answer', () async {
      final notifier = notifierFor(orderA);
      await notifier.submitOrder(order(OrderType.buy));
      final id = notifier.requestId;
      expect(published, hasLength(1));

      // Relay replays of older creates on the same trade key: one carrying
      // another attempt's id, one carrying none at all.
      await emit(id, refusal(id + 1));
      await emit(id, refusal(null));

      expect(notifier.attempt.state, CreateOrderAttemptState.awaitingAnswer);
      expect(container.read(navigationProvider).path, '/');
      expect(published, hasLength(1),
          reason: 'a stale refusal must not trigger a retry');
      verifyNever(
          sessionNotifier.deleteSessionByRequestId(notifier.requestId));

      await emit(id, confirmation(id, id: 'mostro-buy-1'));

      expect(notifier.attempt.state, CreateOrderAttemptState.confirmed);
      expect(container.read(navigationProvider).path,
          '/order_confirmed/mostro-buy-1');
      expect(published, hasLength(1), reason: 'one ad per attempt');
    });

    test('a SELL create refuses only on its own answer', () async {
      final notifier = notifierFor(orderB);
      await notifier.submitOrder(order(OrderType.sell));
      final id = notifier.requestId;

      // A replayed confirmation of an older create must not report success.
      await emit(id, confirmation(id + 7, id: 'mostro-old'));

      expect(notifier.attempt.state, CreateOrderAttemptState.awaitingAnswer);
      expect(container.read(navigationProvider).path, '/',
          reason: 'a replayed confirmation must not show a created order');

      await emit(id, refusal(id, reason: CantDoReason.invalidFiatCurrency));

      expect(notifier.attempt.state, CreateOrderAttemptState.refused);
      verify(sessionNotifier.deleteSessionByRequestId(id)).called(1);
      expect(container.read(navigationProvider).path, '/');
    });

    test('a stale refusal cannot retry, and a retry does not duplicate the ad',
        () async {
      final notifier = notifierFor(orderA);
      await notifier.submitOrder(order(OrderType.sell));
      final first = notifier.requestId;

      await emit(first,
          refusal(first + 3, reason: CantDoReason.outOfRangeSatsAmount));

      expect(published, hasLength(1),
          reason: 'a stale refusal must not republish the ad');
      expect(notifier.requestId, first);
      expect(notifier.attempt.state, CreateOrderAttemptState.awaitingAnswer);

      // The node's own refusal of this attempt is what may retry it.
      await emit(first, refusal(first, reason: CantDoReason.outOfRangeSatsAmount));

      expect(notifier.attempt.state, CreateOrderAttemptState.refused);
      expect(notifier.requestId, isNot(first),
          reason: 'the retry is a new request with a fresh id');

      // The screen resubmits after a retryable refusal: exactly one publish per
      // attempt, so no duplicate ad.
      await notifier.submitOrder(order(OrderType.sell));

      expect(published, hasLength(2));
      expect(published[0].requestId, first);
      expect(published[1].requestId, notifier.requestId);
    });

    test('two concurrent creates never mix their answers', () async {
      final a = notifierFor(orderA);
      final b = notifierFor(orderB);

      await a.submitOrder(order(OrderType.buy));
      await b.submitOrder(order(OrderType.sell));
      expect(a.requestId, isNot(b.requestId));

      // A's channel delivers B's answer: nothing on A may settle.
      await emit(a.requestId, confirmation(b.requestId, id: 'mostro-b'));
      expect(a.attempt.state, CreateOrderAttemptState.awaitingAnswer);
      expect(b.attempt.state, CreateOrderAttemptState.awaitingAnswer);

      await emit(b.requestId, confirmation(b.requestId, id: 'mostro-b'));
      expect(b.attempt.state, CreateOrderAttemptState.confirmed);
      expect(a.attempt.state, CreateOrderAttemptState.awaitingAnswer);
      expect(container.read(navigationProvider).path,
          '/order_confirmed/mostro-b');

      await emit(a.requestId, refusal(a.requestId));
      expect(a.attempt.state, CreateOrderAttemptState.refused);
    });

    test('the deadline reports an unconfirmed create, never a success',
        () async {
      final previous = AbstractMostroNotifier.createAnswerTimeout;
      AbstractMostroNotifier.createAnswerTimeout =
          const Duration(milliseconds: 30);
      addTearDown(() => AbstractMostroNotifier.createAnswerTimeout = previous);

      final notifier = notifierFor(orderA);
      await notifier.submitOrder(order(OrderType.sell));
      final id = notifier.requestId;
      expect(AbstractMostroNotifier.hasRequestTimeout(id), isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(notifier.attempt.state, CreateOrderAttemptState.timedOut);
      expect(container.read(navigationProvider).path, '/',
          reason: 'a timeout lands on the book, never on a success screen');
      verify(sessionNotifier.deleteSessionByRequestId(id)).called(1);

      // A refusal after the deadline cannot reopen the reported outcome...
      await emit(id, refusal(id));
      expect(notifier.attempt.state, CreateOrderAttemptState.timedOut);

      // ...while a real confirmation still counts: the ad does exist.
      await emit(id, confirmation(id, id: 'mostro-late'));
      expect(notifier.attempt.state, CreateOrderAttemptState.confirmed);
    });
  });
}
