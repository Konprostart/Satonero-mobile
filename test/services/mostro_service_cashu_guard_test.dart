import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/data/models/mostro_message.dart';
import 'package:satonero_mobile/data/models/order.dart';
import 'package:satonero_mobile/data/models/session.dart';
import 'package:satonero_mobile/data/models/enums/action.dart';
import 'package:satonero_mobile/data/models/enums/order_type.dart';
import 'package:satonero_mobile/data/models/enums/role.dart';
import 'package:satonero_mobile/data/models/enums/status.dart';
import 'package:satonero_mobile/data/repositories/mostro_storage.dart';
import 'package:satonero_mobile/data/repositories/open_orders_repository.dart';
import 'package:satonero_mobile/features/key_manager/key_derivator.dart';
import 'package:satonero_mobile/features/key_manager/key_manager.dart';
import 'package:satonero_mobile/features/order/models/order_state.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/features/subscriptions/subscription_manager.dart';
import 'package:satonero_mobile/features/subscriptions/subscription_manager_provider.dart';
import 'package:satonero_mobile/services/mostro_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';
import 'package:satonero_mobile/shared/notifiers/session_notifier.dart';
import 'package:satonero_mobile/shared/providers/mostro_storage_provider.dart';
import 'package:satonero_mobile/shared/providers/nostr_service_provider.dart';
import 'package:satonero_mobile/shared/providers/order_repository_provider.dart';
import 'package:satonero_mobile/shared/providers/session_notifier_provider.dart';

import '../mocks.dart';
import '../mocks.mocks.dart';

/// The Cashu trade-mode guard in `MostroService.publishOrder`.
///
/// Cashu escrow is a future optional extension: this client only settles
/// Lightning hold-invoice escrow. On a node advertising `escrow_mode=cashu`,
/// creating or taking an order must be refused before it is published, so no
/// trade is parked that can never be completed. Non-trade actions and the
/// Cashu mint wallet are untouched by the guard.
///
/// Tag parsing itself is already covered by
/// `test/features/mostro/mostro_instance_escrow_test.dart`; this file covers
/// the guard that consumes it.
void main() {
  provideDummy<Settings>(Settings(
    relays: ['wss://relay.damus.io'],
    fullPrivacyMode: false,
    mostroPublicKey:
        '6d5c471d0e88c8c688c85dd8a3d84e3c7c5e8a3b6d7a6b2c9e8c5d9a7b3e6c8a',
    defaultFiatCode: 'USD',
  ));
  provideDummy<OpenOrdersRepository>(MockOpenOrdersRepository());
  provideDummy<MostroStorage>(MockMostroStorage());
  provideDummy<NostrService>(MockNostrService());
  provideDummy<KeyManager>(MockKeyManager());
  provideDummy<OrderState>(OrderState(
    status: Status.pending,
    action: Action.newOrder,
    order: null,
  ));

  final dummyRef = MockRef();
  final dummyKeyManager = MockKeyManager();
  final dummySessionStorage = MockSessionStorage();
  final dummySettings = MockSettings();

  when(dummyRef.listen<List<Session>>(
    any,
    any,
    onError: anyNamed('onError'),
    fireImmediately: anyNamed('fireImmediately'),
  )).thenReturn(MockProviderSubscription<List<Session>>());

  final dummySessionNotifier = MockSessionNotifier(
      dummyRef, dummyKeyManager, dummySessionStorage, dummySettings);
  provideDummy<SessionNotifier>(dummySessionNotifier);

  final dummySubscriptionManager = MockSubscriptionManager(dummyRef);
  provideDummy<SubscriptionManager>(dummySubscriptionManager);

  late MostroService mostroService;
  late MockRef mockRef;
  late MockNostrService mockNostrService;
  late MockSessionNotifier mockSessionNotifier;
  late MockSubscriptionManager mockSubscriptionManager;
  late MockOpenOrdersRepository mockOrderRepo;
  late KeyDerivator keyDerivator;
  late Session session;

  const orderId = 'ede61c96-4c13-4519-bf3a-dcf7f1e9d842';

  /// Kind-38385 with every tag `MostroInstance.fromEvent` requires, plus the
  /// escrow mode under test. Mirrors the builder in
  /// `test/features/mostro/mostro_instance_escrow_test.dart`.
  NostrEvent instanceEvent({bool cashu = false}) {
    return NostrEvent(
      id: 'a' * 64,
      kind: 38385,
      content: '',
      sig: 'b' * 128,
      pubkey: 'c' * 64,
      createdAt: DateTime(2025),
      tags: [
        ['d', 'c' * 64],
        ['mostro_version', '0.20.2'],
        ['mostro_commit_hash', 'deadbeef'],
        ['max_order_amount', '1000000'],
        ['min_order_amount', '1'],
        ['expiration_hours', '24'],
        ['expiration_seconds', '900'],
        ['fee', '0.006'],
        ['pow', '0'],
        ['hold_invoice_expiration_window', '300'],
        ['hold_invoice_cltv_delta', '144'],
        ['invoice_expiration_window', '300'],
        ['lnd_version', '0.18.0'],
        ['lnd_node_pubkey', 'd' * 66],
        ['lnd_commit_hash', 'cafebabe'],
        ['lnd_node_alias', 'satonero'],
        if (cashu) ['escrow_mode', 'cashu'],
      ],
    );
  }

  setUp(() {
    mockRef = MockRef();
    mockNostrService = MockNostrService();
    keyDerivator = KeyDerivator(Config.keyDerivationPath);

    final testSettings = MockSettings();
    when(testSettings.mostroPublicKey).thenReturn(
        '9d9d0455a96871f2dc4289b8312429db2e925f167b37c77bf7b28014be235980');
    when(mockRef.read(settingsProvider)).thenReturn(testSettings);
    when(mockRef.read(mostroStorageProvider)).thenReturn(MockMostroStorage());
    when(mockRef.read(nostrServiceProvider)).thenReturn(mockNostrService);
    when(mockNostrService.publishEvent(any)).thenAnswer((_) async {});

    when(mockRef.listen<List<Session>>(
      any,
      any,
      onError: anyNamed('onError'),
      fireImmediately: anyNamed('fireImmediately'),
    )).thenReturn(MockProviderSubscription<List<Session>>());

    final keyManager = MockKeyManager();
    when(keyManager.getNextKeyIndex()).thenAnswer((_) async => 5);
    mockSessionNotifier = MockSessionNotifier(
      mockRef,
      keyManager,
      MockSessionStorage(),
      testSettings,
    );
    when(mockRef.read(sessionNotifierProvider.notifier))
        .thenReturn(mockSessionNotifier);
    when(mockRef.read(sessionNotifierProvider)).thenReturn(<Session>[]);

    final mnemonic = keyDerivator.generateMnemonic();
    final extendedPrivateKey = keyDerivator.extendedKeyFromMnemonic(mnemonic);
    final identityKeyPair = NostrKeyPairs(
      private: keyDerivator.derivePrivateKey(extendedPrivateKey, 0),
    );
    final tradeKeyPair = NostrKeyPairs(
      private: keyDerivator.derivePrivateKey(extendedPrivateKey, 1),
    );
    session = Session(
      startTime: DateTime.now(),
      masterKey: identityKeyPair,
      keyIndex: 1,
      tradeKey: tradeKeyPair,
      orderId: orderId,
      role: Role.seller,
      fullPrivacy: false,
    );
    // MockSessionNotifier is hand-written (not a Mockito mock): it exposes
    // setMockSession and serves both lookups from it.
    mockSessionNotifier.setMockSession(session);

    mockOrderRepo = MockOpenOrdersRepository();
    when(mockOrderRepo.mostroInstance).thenReturn(null);
    when(mockOrderRepo.awaitMostroInstance(timeout: anyNamed('timeout')))
        .thenAnswer((_) async => null);
    when(mockOrderRepo.awaitMostroInstance()).thenAnswer((_) async => null);
    when(mockRef.read(orderRepositoryProvider)).thenReturn(mockOrderRepo);

    mockSubscriptionManager = MockSubscriptionManager(mockRef);
    when(mockRef.read(subscriptionManagerProvider))
        .thenReturn(mockSubscriptionManager);

    mostroService = MostroService(mockRef);
  });

  tearDown(() {
    mostroService.dispose();
    mockSubscriptionManager.dispose();
  });

  void stubNode({required bool cashu}) {
    when(mockOrderRepo.awaitMostroInstance(timeout: anyNamed('timeout')))
        .thenAnswer((_) async => instanceEvent(cashu: cashu));
    when(mockOrderRepo.awaitMostroInstance())
        .thenAnswer((_) async => instanceEvent(cashu: cashu));
  }

  /// A message shaped like the ones the trade entry points publish.
  ///
  /// `requestId` is deliberately omitted. `_getSession` resolves a
  /// requestId-keyed lookup FIRST and throws when it misses, and the
  /// hand-written MockSessionNotifier only overrides the orderId lookup — so
  /// a requestId here sends every case down a dead branch before the guard
  /// is ever reached. Keying on `id` keeps all three actions on the path
  /// that is actually stubbed.
  MostroMessage<Order> tradeMessage(Action action) => MostroMessage<Order>(
        action: action,
        id: orderId,
        payload: action == Action.newOrder
            ? Order(
                kind: OrderType.sell,
                fiatCode: 'USD',
                fiatAmount: 100,
                paymentMethod: 'SEPA',
                amount: 1000,
              )
            : null,
      );

  group('Cashu trade-mode guard', () {
    for (final action in [Action.newOrder, Action.takeSell, Action.takeBuy]) {
      test('refuses ${action.name} on a Cashu-escrow node', () async {
        stubNode(cashu: true);

        await expectLater(
          mostroService.publishOrder(tradeMessage(action)),
          throwsA(isA<CashuEscrowUnsupportedException>()),
        );
      });

      /// The refusal happens before any event is signed or sent, so the relay
      /// must see nothing at all — not a rejected publish, not a half-built
      /// envelope. Asserted separately from the throw check above so a future
      /// reorder that publishes first and throws after cannot pass unnoticed.
      test('refuses ${action.name} on a Cashu-escrow node without publishing',
          () async {
        stubNode(cashu: true);

        // Swallow the refusal: the publish assertion is the subject here.
        // `setUp` gives every test a fresh mock, so nothing to clear.
        try {
          await mostroService.publishOrder(tradeMessage(action));
          fail('publishOrder must refuse a Cashu-escrow node');
        } on CashuEscrowUnsupportedException {
          // expected
        }

        verifyNever(mockNostrService.publishEvent(any));
      });
    }

    for (final action in [Action.newOrder, Action.takeSell, Action.takeBuy]) {
      test('allows ${action.name} on a Lightning-escrow node', () async {
        stubNode(cashu: false);

        await mostroService.publishOrder(tradeMessage(action));

        verify(mockNostrService.publishEvent(any)).called(1);
      });
    }

    test('allows a trade action when the node never advertised escrow_mode',
        () async {
      // A legacy Lightning daemon: a missing tag must not read as Cashu.
      stubNode(cashu: false);

      await mostroService.publishOrder(tradeMessage(Action.takeSell));

      verify(mockNostrService.publishEvent(any)).called(1);
    });

    test('a Cashu node does not block non-trade actions on a live order',
        () async {
      // Cancel, dispute, ratings and invoice replies act on a trade the user
      // is already in. Blocking them would trap funds, so only the actions
      // that open or answer a new trade are guarded.
      stubNode(cashu: true);

      await mostroService.publishOrder(
        MostroMessage(action: Action.cancel, id: orderId),
      );

      verify(mockNostrService.publishEvent(any)).called(1);
    });
  });
}
