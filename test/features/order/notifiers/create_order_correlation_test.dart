import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:satonero_mobile/data/models/cant_do.dart';
import 'package:satonero_mobile/data/models/enums/action.dart';
import 'package:satonero_mobile/data/models/enums/cant_do_reason.dart';
import 'package:satonero_mobile/data/models/enums/order_type.dart';
import 'package:satonero_mobile/data/models/enums/role.dart';
import 'package:satonero_mobile/data/models/enums/status.dart';
import 'package:satonero_mobile/data/models/mostro_message.dart';
import 'package:satonero_mobile/data/models/order.dart';
import 'package:satonero_mobile/data/models/session.dart';
import 'package:satonero_mobile/features/mostro/transport.dart';
import 'package:satonero_mobile/features/order/models/create_order_attempt.dart';
import 'package:satonero_mobile/features/order/notifiers/abstract_mostro_notifier.dart';
import 'package:satonero_mobile/features/order/notifiers/add_order_notifier.dart';
import 'package:satonero_mobile/features/order/providers/order_notifier_provider.dart';
import 'package:satonero_mobile/features/subscriptions/subscription_manager_provider.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/services/mostro_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';
import 'package:satonero_mobile/shared/notifiers/navigation_notifier.dart';
import 'package:satonero_mobile/shared/notifiers/session_notifier.dart';
import 'package:satonero_mobile/shared/providers/mostro_database_provider.dart';
import 'package:satonero_mobile/shared/providers/mostro_service_provider.dart';
import 'package:satonero_mobile/shared/providers/navigation_notifier_provider.dart';
import 'package:satonero_mobile/shared/providers/nostr_service_provider.dart';
import 'package:satonero_mobile/shared/providers/session_notifier_provider.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../../mocks.mocks.dart';

/// Create-order (BUY/SELL) correlation, end to end through the notifier.
///
/// Every create of the account shares one trade key, so a relay replaying the
/// stored kind-14 history into the per-trade subscription delivers answers to
/// *older* creates on the channel the current attempt listens on. These tests
/// pin what the fix guarantees: only this attempt's own answer may confirm it,
/// refuse it, trigger a retry or move the user off the screen.
///
/// Harness notes (following the proven pattern of
/// `test/features/order/notifiers/order_notifier_replay_order_test.dart`): a
/// real in-memory Sembast database backs `mostroStorageProvider` and the
/// notifier's collaborators are hand written doubles, so no mockito matcher is
/// ever passed to a non-nullable parameter (matchers are statically `Null`,
/// which the compiler rejects). Answers are delivered on one channel per
/// attempt, which is how a replayed answer and the real one reach the same
/// listener; the pure `CreateOrderAttempt` tests pin the gate itself.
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

/// Records what the create flow published and reports the transport the node
/// speaks, without touching a relay.
class _RecordingMostroService extends MostroService {
  _RecordingMostroService(super.ref);

  final published = <MostroMessage>[];

  /// When set, `submitOrder` waits on it: models the relay's OK arriving after
  /// the node has already answered.
  Completer<Transport>? publishGate;

  /// When set, `submitOrder` throws it: models a publish that never left the
  /// device.
  Object? publishError;

  /// Publish events in the order they happened, shared with the subscription
  /// manager stub to prove the REQ is issued before the request goes out.
  final calls = <String>[];

  @override
  Future<Transport> submitOrder(MostroMessage order) async {
    published.add(order);
    calls.add('submitOrder');
    final error = publishError;
    if (error != null) throw error;
    final gate = publishGate;
    if (gate != null) return gate.future;
    return Transport.nip44;
  }
}

/// The notifier reads its session through this double. `getSessionByOrderId`
/// answers for every order so the notifier's own `session` field (assigned from
/// it during construction) is never read uninitialised; deletions are recorded
/// so the tests assert on behaviour instead of a mockito verify.
class _TestSessionNotifier extends SessionNotifier {
  _TestSessionNotifier(Ref ref)
      : super(
          ref,
          MockSessionStorage(),
          Settings(
            relays: const [],
            fullPrivacyMode: false,
            mostroPublicKey: 'test',
          ),
        ) {
    state = [];
  }

  final deletedRequestIds = <int>[];
  final _byOrderId = <String, Session>{};

  Session _sessionFor(String orderId) => _byOrderId.putIfAbsent(
        orderId,
        () => Session(
          masterKey: NostrKeyPairs(private: '1' * 64),
          tradeKey: NostrKeyPairs(private: '2' * 64),
          keyIndex: 0,
          fullPrivacy: false,
          startTime: DateTime.now(),
          orderId: orderId,
        ),
      );

  @override
  Session? getSessionByOrderId(String orderId) => _sessionFor(orderId);

  @override
  Future<Session> newSession({String? orderId, int? requestId, Role? role}) async =>
      _sessionFor(orderId ?? 'request:$requestId');

  @override
  Future<void> deleteSessionByRequestId(int requestId) async {
    deletedRequestIds.add(requestId);
  }

  @override
  void cleanupRequestSession(int requestId) {}

  @override
  void registerSessionInMemory(Session session) {}

  @override
  Future<void> saveSession(Session session) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const orderA = '11111111-1111-1111-1111-111111111111';
  const orderB = '22222222-2222-2222-2222-222222222222';

  late Database db;
  late ProviderContainer container;
  late _RecordingMostroService mostroService;
  late _TestSessionNotifier sessionNotifier;
  late MockSubscriptionManagerSpy subscriptionManager;
  final answers = <int, StreamController<MostroMessage?>>{};

  /// The channel an attempt listens on: `true` mirrors the production path,
  /// where the storage query for that attempt's `request_id` is what routes an
  /// answer, while the same controller lets a test push a *replayed* answer at
  /// the live listener.
  Stream<MostroMessage?> answersFor(int requestId) =>
      (answers[requestId] ??= StreamController<MostroMessage?>.broadcast()).stream;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    db = await newDatabaseFactoryMemory()
        .openDatabase('create_order_correlation.db');

    subscriptionManager = MockSubscriptionManagerSpy();
    when(subscriptionManager.ensureOrdersSubscription()).thenAnswer((_) async {
      mostroService.calls.add('ensureOrdersSubscription');
      return true;
    });
    when(subscriptionManager.subscribeCreateOrderAnswer(any))
        .thenAnswer((_) async => true);

    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(SharedPreferencesAsync()),
        mostroDatabaseProvider.overrideWithValue(db),
        nostrServiceProvider.overrideWithValue(_SilentNostrService()),
        mostroServiceProvider.overrideWith(
          (ref) => mostroService = _RecordingMostroService(ref),
        ),
        sessionNotifierProvider
            .overrideWith((ref) => sessionNotifier = _TestSessionNotifier(ref)),
        subscriptionManagerProvider.overrideWithValue(subscriptionManager),
        navigationProvider.overrideWith((ref) => NavigationNotifier()),
        addOrderEventsProvider
            .overrideWith((ref, requestId) => answersFor(requestId)),
      ],
    );
  });

  tearDown(() async {
    for (final controller in answers.values) {
      await controller.close();
    }
    container.dispose();
    await db.close();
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
  Future<void> deliver(int requestId, MostroMessage message) async {
    (answers[requestId] ??= StreamController<MostroMessage?>.broadcast())
        .add(message);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  test('a BUY create is confirmed only by its own answer', () async {
    final notifier = notifierFor(orderA);
    await notifier.submitOrder(order(OrderType.buy));
    final id = notifier.requestId;
    expect(mostroService.published, hasLength(1));
    expect(mostroService.published.single.requestId, id);

    // Relay replays of older creates of the same trade key: one carrying
    // another attempt's id, one carrying none at all.
    await deliver(id, refusal(id + 1));
    await deliver(id, refusal(null));

    expect(notifier.attempt.state, CreateOrderAttemptState.awaitingAnswer);
    expect(container.read(navigationProvider).path, '/');
    expect(mostroService.published, hasLength(1),
        reason: 'a stale refusal must not trigger a retry');
    expect(sessionNotifier.deletedRequestIds, isEmpty);

    await deliver(id, confirmation(id, id: 'mostro-buy-1'));

    expect(notifier.attempt.state, CreateOrderAttemptState.confirmed);
    expect(container.read(navigationProvider).path,
        '/order_confirmed/mostro-buy-1');
    expect(mostroService.published, hasLength(1), reason: 'one ad per attempt');
  });

  test('a SELL create refuses only on its own answer', () async {
    final notifier = notifierFor(orderB);
    await notifier.submitOrder(order(OrderType.sell));
    final id = notifier.requestId;

    // A replayed confirmation of an older create must not report success.
    await deliver(id, confirmation(id + 7, id: 'mostro-old'));

    expect(notifier.attempt.state, CreateOrderAttemptState.awaitingAnswer);
    expect(container.read(navigationProvider).path, '/',
        reason: 'a replayed confirmation must not show a created order');

    await deliver(id, refusal(id, reason: CantDoReason.invalidFiatCurrency));

    expect(notifier.attempt.state, CreateOrderAttemptState.refused);
    expect(sessionNotifier.deletedRequestIds, contains(id));
    expect(container.read(navigationProvider).path, '/');
  });

  test('a stale refusal cannot retry, and a retry does not duplicate the ad',
      () async {
    final notifier = notifierFor(orderA);
    await notifier.submitOrder(order(OrderType.sell));
    final first = notifier.requestId;

    await deliver(first, refusal(first + 3, reason: CantDoReason.outOfRangeSatsAmount));

    expect(mostroService.published, hasLength(1),
        reason: 'a stale refusal must not republish the ad');
    expect(notifier.requestId, first);
    expect(notifier.attempt.state, CreateOrderAttemptState.awaitingAnswer);

    // The node's own refusal of this attempt is what may retry it: the refusal
    // proved the ad was not created, so a retry is safe.
    await deliver(first, refusal(first, reason: CantDoReason.outOfRangeSatsAmount));

    expect(notifier.requestId, isNot(first),
        reason: 'the retry is a new request with a fresh id');
    expect(notifier.attempt.state, CreateOrderAttemptState.awaitingAnswer,
        reason: 'the retry is a fresh attempt awaiting its own answer');

    // The screen resubmits after a retryable refusal: exactly one publish per
    // attempt, so no duplicate ad.
    await notifier.submitOrder(order(OrderType.sell));

    expect(mostroService.published, hasLength(2));
    expect(mostroService.published[0].requestId, first);
    expect(mostroService.published[1].requestId, notifier.requestId);

    // A replayed answer to the *refused* attempt cannot settle the retry.
    await deliver(
      notifier.requestId,
      refusal(first, reason: CantDoReason.outOfRangeSatsAmount),
    );
    expect(notifier.attempt.state, CreateOrderAttemptState.awaitingAnswer);
    expect(mostroService.published, hasLength(2),
        reason: 'a foreign refusal must not retry the retry');

    // The retry's own answer settles it.
    await deliver(
      notifier.requestId,
      confirmation(notifier.requestId, id: 'mostro-retried'),
    );
    expect(notifier.attempt.state, CreateOrderAttemptState.confirmed);
  });

  test('two concurrent creates never mix their answers', () async {
    final a = notifierFor(orderA);
    final b = notifierFor(orderB);

    await a.submitOrder(order(OrderType.buy));
    await b.submitOrder(order(OrderType.sell));
    expect(a.requestId, isNot(b.requestId));

    // B's answer delivered on A's channel: nothing on A may settle.
    await deliver(a.requestId, confirmation(b.requestId, id: 'mostro-b'));
    expect(a.attempt.state, CreateOrderAttemptState.awaitingAnswer);
    expect(b.attempt.state, CreateOrderAttemptState.awaitingAnswer);

    await deliver(b.requestId, confirmation(b.requestId, id: 'mostro-b'));
    expect(b.attempt.state, CreateOrderAttemptState.confirmed);
    expect(a.attempt.state, CreateOrderAttemptState.awaitingAnswer);
    expect(container.read(navigationProvider).path,
        '/order_confirmed/mostro-b');

    await deliver(a.requestId, refusal(a.requestId));
    expect(a.attempt.state, CreateOrderAttemptState.refused);
    expect(b.attempt.state, CreateOrderAttemptState.confirmed);
  });

  test(
      'the deadline reports an unconfirmed create and keeps the pending '
      'session for a late answer', () async {
    final previous = AbstractMostroNotifier.createAnswerTimeout;
    AbstractMostroNotifier.createAnswerTimeout =
        const Duration(milliseconds: 40);
    addTearDown(() => AbstractMostroNotifier.createAnswerTimeout = previous);

    final notifier = notifierFor(orderA);
    await notifier.submitOrder(order(OrderType.sell));
    final id = notifier.requestId;
    expect(AbstractMostroNotifier.hasRequestTimeout(id), isTrue);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(notifier.attempt.state, CreateOrderAttemptState.timedOut);
    expect(container.read(navigationProvider).path, '/',
        reason: 'a timeout lands on the book, never on a success screen');
    expect(sessionNotifier.deletedRequestIds, isNot(contains(id)),
        reason: 'a response timeout does not delete the pending record; a '
            'late answer must still be accepted');

    // A refusal after the deadline cannot reopen the reported outcome...
    await deliver(id, refusal(id));
    expect(notifier.attempt.state, CreateOrderAttemptState.timedOut);

    // ...while a real confirmation still counts: the ad does exist.
    await deliver(id, confirmation(id, id: 'mostro-late'));
    expect(notifier.attempt.state, CreateOrderAttemptState.confirmed);
    expect(sessionNotifier.deletedRequestIds, isNot(contains(id)),
        reason: 'the late confirmation keeps the session and saves the order');
  });

  test('a pending create is dropped after the bounded late-answer retention',
      () async {
    final previousTimeout = AbstractMostroNotifier.createAnswerTimeout;
    final previousRetention = AbstractMostroNotifier.lateAnswerRetention;
    AbstractMostroNotifier.createAnswerTimeout =
        const Duration(milliseconds: 30);
    AbstractMostroNotifier.lateAnswerRetention =
        const Duration(milliseconds: 60);
    addTearDown(() {
      AbstractMostroNotifier.createAnswerTimeout = previousTimeout;
      AbstractMostroNotifier.lateAnswerRetention = previousRetention;
    });

    final notifier = notifierFor(orderA);
    await notifier.submitOrder(order(OrderType.sell));
    final id = notifier.requestId;

    await Future<void>.delayed(const Duration(milliseconds: 250));

    expect(sessionNotifier.deletedRequestIds, contains(id),
        reason: 'the bounded late-answer retention ends with a cleanup');
    expect(notifier.attempt.state, CreateOrderAttemptState.timedOut);
  });

  test('an answer that arrives before the relay OK is accepted', () async {
    final notifier = notifierFor(orderA);
    mostroService.publishGate = Completer<Transport>();

    final pending = notifier.submitOrder(order(OrderType.sell));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final id = notifier.requestId;
    expect(mostroService.published, hasLength(1),
        reason: 'the request is on the wire while the OK is still pending');

    // The node answers as soon as its relay forwards the request; the relay's
    // OK frame has not reached us yet.
    await deliver(id, confirmation(id, id: 'mostro-fast'));

    expect(notifier.attempt.state, CreateOrderAttemptState.confirmed);
    expect(container.read(navigationProvider).path,
        '/order_confirmed/mostro-fast');

    // Now the relay OK finally arrives: the notifier must not overwrite the
    // confirmed outcome or arm a deadline for an answer already handled.
    mostroService.publishGate!.complete(Transport.nip44);
    await pending;

    expect(notifier.attempt.state, CreateOrderAttemptState.confirmed);
    expect(AbstractMostroNotifier.hasRequestTimeout(id), isFalse,
        reason: 'no deadline may be armed for an answer already received');
    expect(container.read(navigationProvider).path,
        '/order_confirmed/mostro-fast');
  });

  test('the kind-14 REQ is issued before the create request is published',
      () async {
    final notifier = notifierFor(orderA);

    await notifier.submitOrder(order(OrderType.buy));

    expect(mostroService.calls,
        ['ensureOrdersSubscription', 'submitOrder'],
        reason: 'the subscription that carries the answer must be in place '
            'before the request goes out');
  });

  test('publish failure is reported, cleans up and arms no deadline', () async {
    final notifier = notifierFor(orderA);
    mostroService.publishError =
        const PublishNotSentException('relays unreachable');

    await expectLater(
      notifier.submitOrder(order(OrderType.sell)),
      throwsA(isA<PublishNotSentException>()),
      reason: 'a definite failure before sending reaches the screen',
    );

    final id = notifier.requestId;
    expect(mostroService.published, hasLength(1),
        reason: 'it did try to publish');
    expect(AbstractMostroNotifier.hasRequestTimeout(id), isFalse,
        reason: 'no answer is coming, so no answer deadline may fire');
    expect(sessionNotifier.deletedRequestIds, contains(id),
        reason: 'the ephemeral session is cleaned up');
    expect(notifier.attempt.state, CreateOrderAttemptState.awaitingAnswer);
  });

  test('an immediate answer after publish confirms both BUY and SELL',
      () async {
    for (final kind in [OrderType.buy, OrderType.sell]) {
      final notifier = notifierFor(kind == OrderType.buy ? orderA : orderB);
      await notifier.submitOrder(order(kind));
      final id = notifier.requestId;

      await deliver(id, confirmation(id, id: 'mostro-${kind.value}'));

      expect(notifier.attempt.state, CreateOrderAttemptState.confirmed,
          reason: '${kind.value} create must settle on its own answer');
      expect(container.read(navigationProvider).path,
          '/order_confirmed/mostro-${kind.value}');
      expect(AbstractMostroNotifier.hasRequestTimeout(id), isFalse,
          reason: 'the confirmation cancels the answer deadline');
    }
  });

  group('publish outcome unknown', () {
    test('a publish timeout keeps the session and arms a bounded window',
        () async {
      final notifier = notifierFor(orderA);
      mostroService.publishError =
          const PublishOutcomeUnknownException('event-1');

      await expectLater(
        notifier.submitOrder(order(OrderType.sell)),
        throwsA(isA<PublishOutcomeUnknownException>()),
        reason: 'a publish that timed out must surface as an unknown outcome',
      );

      final id = notifier.requestId;
      expect(mostroService.published, hasLength(1),
          reason: 'no automatic republishing on an unknown outcome');
      expect(sessionNotifier.deletedRequestIds, isNot(contains(id)),
          reason: 'the session must stay available for a late node answer');
      expect(AbstractMostroNotifier.hasRequestTimeout(id), isTrue,
          reason: 'the bounded cleanup window is armed');
      expect(notifier.attempt.state, CreateOrderAttemptState.awaitingAnswer);
    });

    test('a late answer after a publish timeout still confirms the order',
        () async {
      final notifier = notifierFor(orderA);
      mostroService.publishError = const PublishOutcomeUnknownException();

      await expectLater(
        notifier.submitOrder(order(OrderType.buy)),
        throwsA(isA<PublishOutcomeUnknownException>()),
      );
      final id = notifier.requestId;
      expect(sessionNotifier.deletedRequestIds, isNot(contains(id)));

      // The node did receive the request; only the relay OK was lost.
      await deliver(id, confirmation(id, id: 'mostro-late'));

      expect(notifier.attempt.state, CreateOrderAttemptState.confirmed);
      expect(container.read(navigationProvider).path,
          '/order_confirmed/mostro-late');
      expect(sessionNotifier.deletedRequestIds, isNot(contains(id)),
          reason: 'a confirmed attempt keeps its session');
      expect(AbstractMostroNotifier.hasRequestTimeout(id), isFalse,
          reason: 'the confirmation cancels the unknown-outcome window');
      expect(mostroService.published, hasLength(1),
          reason: 'still no automatic republishing');
    });

    test('no answer within the unknown-outcome window and its retention '
        'cleans the session', () async {
      final previousWindow =
          AbstractMostroNotifier.publishOutcomeUnknownWindow;
      final previousRetention = AbstractMostroNotifier.lateAnswerRetention;
      AbstractMostroNotifier.publishOutcomeUnknownWindow =
          const Duration(milliseconds: 40);
      AbstractMostroNotifier.lateAnswerRetention =
          const Duration(milliseconds: 60);
      addTearDown(() {
        AbstractMostroNotifier.publishOutcomeUnknownWindow = previousWindow;
        AbstractMostroNotifier.lateAnswerRetention = previousRetention;
      });

      final notifier = notifierFor(orderA);
      mostroService.publishError = const PublishOutcomeUnknownException();

      await expectLater(
        notifier.submitOrder(order(OrderType.sell)),
        throwsA(isA<PublishOutcomeUnknownException>()),
      );
      final id = notifier.requestId;
      expect(sessionNotifier.deletedRequestIds, isNot(contains(id)));

      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(sessionNotifier.deletedRequestIds, contains(id),
          reason: 'after the window and its bounded retention the pending '
              'session is dropped');
      expect(notifier.attempt.state, CreateOrderAttemptState.timedOut);
      expect(mostroService.published, hasLength(1),
          reason: 'a timeout never triggers an automatic republish');
    });

    test('an answer that arrives while the publish is unacknowledged is kept',
        () async {
      final notifier = notifierFor(orderA);
      mostroService.publishGate = Completer<Transport>();

      final pending = notifier.submitOrder(order(OrderType.sell));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final id = notifier.requestId;
      expect(mostroService.published, hasLength(1));

      // The node answers before any relay OK arrives.
      await deliver(id, confirmation(id, id: 'mostro-no-ok'));
      expect(notifier.attempt.state, CreateOrderAttemptState.confirmed);

      // The relay never acknowledges: the publish future ends as unknown. It
      // must not turn the confirmed outcome into a failure or a cleanup.
      mostroService.publishGate!
          .completeError(const PublishOutcomeUnknownException('event-x'));
      await pending;

      expect(notifier.attempt.state, CreateOrderAttemptState.confirmed);
      expect(sessionNotifier.deletedRequestIds, isNot(contains(id)));
      expect(AbstractMostroNotifier.hasRequestTimeout(id), isFalse);
      expect(container.read(navigationProvider).path,
          '/order_confirmed/mostro-no-ok');
    });
  });

  test('an ensureOrdersSubscription error cleans up and does not publish',
      () async {
    when(subscriptionManager.ensureOrdersSubscription())
        .thenAnswer((_) async => throw StateError('subscription failed'));
    final notifier = notifierFor(orderA);

    await expectLater(
      notifier.submitOrder(order(OrderType.sell)),
      throwsA(isA<StateError>()),
    );

    final id = notifier.requestId;
    expect(mostroService.published, isEmpty,
        reason: 'no request may be sent while the subscription is unavailable');
    expect(AbstractMostroNotifier.hasRequestTimeout(id), isFalse);
    expect(sessionNotifier.deletedRequestIds, contains(id));
  });

  test('a suspended subscription blocks publishing and cleans up', () async {
    // SubscriptionManager reports false when suspended (or unable to apply the
    // orders REQ): the request must not be published.
    when(subscriptionManager.ensureOrdersSubscription())
        .thenAnswer((_) async => false);
    final notifier = notifierFor(orderA);

    await expectLater(
      notifier.submitOrder(order(OrderType.sell)),
      throwsA(isA<PublishNotSentException>()),
    );

    final id = notifier.requestId;
    expect(mostroService.published, isEmpty);
    expect(AbstractMostroNotifier.hasRequestTimeout(id), isFalse);
    expect(sessionNotifier.deletedRequestIds, contains(id));
  });

  test('a settled attempt keeps its session when the publish later fails',
      () async {
    final notifier = notifierFor(orderA);
    mostroService.publishGate = Completer<Transport>();

    final pending = notifier.submitOrder(order(OrderType.sell));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final id = notifier.requestId;
    expect(mostroService.published, hasLength(1));

    // The node answered before the relay OK; the attempt is settled.
    await deliver(id, confirmation(id, id: 'mostro-fast'));
    expect(notifier.attempt.state, CreateOrderAttemptState.confirmed);

    // The publish future now fails (lost OK frame / timeout). The cleanup
    // must not delete the session of a confirmed attempt, and the already
    // handled outcome must not turn into a visible failure.
    mostroService.publishGate!.completeError(Exception('relay OK lost'));
    await pending;

    expect(sessionNotifier.deletedRequestIds, isNot(contains(id)),
        reason: 'a confirmed attempt keeps its session');
    expect(notifier.attempt.state, CreateOrderAttemptState.confirmed);
    expect(container.read(navigationProvider).path,
        '/order_confirmed/mostro-fast');
  });
}
