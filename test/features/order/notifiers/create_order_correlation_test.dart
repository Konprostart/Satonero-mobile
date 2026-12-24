import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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

  @override
  Future<Transport> submitOrder(MostroMessage order) async {
    published.add(order);
    // The Satonero node speaks v2, whose kind-14 answers carry a real
    // created_at - the create window's replay bound.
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

  test('the deadline reports an unconfirmed create, never a success', () async {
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
    expect(sessionNotifier.deletedRequestIds, contains(id));

    // A refusal after the deadline cannot reopen the reported outcome...
    await deliver(id, refusal(id));
    expect(notifier.attempt.state, CreateOrderAttemptState.timedOut);

    // ...while a real confirmation still counts: the ad does exist.
    await deliver(id, confirmation(id, id: 'mostro-late'));
    expect(notifier.attempt.state, CreateOrderAttemptState.confirmed);
  });
}
